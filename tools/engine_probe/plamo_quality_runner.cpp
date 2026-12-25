#include "kotoha_api.h"
#include "kotoha_runtime_internal.h"

#include <nlohmann/json.hpp>

#include <array>
#include <chrono>
#include <cstdint>
#include <fcntl.h>
#include <iostream>
#include <string>
#include <thread>
#include <vector>
#include <sys/stat.h>
#include <unistd.h>

namespace {

using nlohmann::json;

constexpr char kManifestDigest[] =
    "30510e6fe71622564e46a68eb008e53ca7c197ec61cc802cbe4fd1f09a2f7f49";
constexpr char kModelId[] = "plamo-3-translate-0.8b";
constexpr char kTermsDigest[] =
    "0a91796807d0f1641a0543f2ace9a973190d3acd71a6336251988af410d6c2f7";
constexpr char kModelDigest[] =
    "70891ec70dc7ab4205745a38307867c2881b99239f20327927633abfe4bc9ec6";
constexpr uint64_t kModelSize = 573126848;
constexpr uint64_t kControlBudget = 1024 * 1024;
constexpr uint64_t kEventBudget = 1024 * 1024;
constexpr uint64_t kMaxInputBytes = 8 * 1024 * 1024;
constexpr uint64_t kMaxEventBytes = 1024 * 1024;
constexpr int32_t kMaxSegments = 4096;

bool read_input(std::string &input) {
    input.reserve(256 * 1024);
    std::array<char, 8192> block{};
    while (std::cin) {
        std::cin.read(block.data(), static_cast<std::streamsize>(block.size()));
        const std::streamsize count = std::cin.gcount();
        if (count > 0) {
            if (input.size() + static_cast<size_t>(count) > kMaxInputBytes) {
                return false;
            }
            input.append(block.data(), static_cast<size_t>(count));
        }
    }
    return !input.empty();
}

void print_result(const json &value) {
    std::cout << value.dump() << '\n' << std::flush;
}

bool set_control_request(const std::string &text, kotoha_control_request &request) {
    if (text.empty() || text.size() > kControlBudget) return false;
    request.struct_size = sizeof(request);
    request.reserved = 0;
    request.json_utf8 = reinterpret_cast<const uint8_t *>(text.data());
    request.json_length = text.size();
    return true;
}

bool poll_event(kotoha_job *job, json &event) {
    std::vector<uint8_t> bytes(64 * 1024);
    uint64_t required = 0;
    for (;;) {
        const kotoha_status status = kotoha_poll_event(
            job, 1000, bytes.data(), bytes.size(), &required);
        if (status == KOTOHA_TIMEOUT) continue;
        if (status == KOTOHA_BUFFER_TOO_SMALL) {
            if (required == 0 || required > kMaxEventBytes) return false;
            bytes.resize(static_cast<size_t>(required));
            continue;
        }
        if (status != KOTOHA_OK || required == 0 || required > bytes.size()) {
            return false;
        }
        try {
            event = json::parse(bytes.begin(), bytes.begin() + required);
        } catch (const json::exception &) {
            return false;
        }
        return true;
    }
}

bool destroy_job(kotoha_job *job) {
    const auto deadline = std::chrono::steady_clock::now() +
                          std::chrono::seconds(30);
    for (;;) {
        const kotoha_status status = kotoha_job_destroy(job);
        if (status == KOTOHA_OK) return true;
        if (status != KOTOHA_BUSY || std::chrono::steady_clock::now() >= deadline) {
            return false;
        }
        std::this_thread::sleep_for(std::chrono::milliseconds(10));
    }
}

int run(const char *model_path, const json &input) {
    if (!input.is_object() || !input.contains("segments") ||
        !input.contains("generation_budget") ||
        !input["segments"].is_array() || input["segments"].empty() ||
        input["segments"].size() > static_cast<size_t>(kMaxSegments)) {
        return 2;
    }
    json segments = input["segments"];
    for (const auto &segment : segments) {
        if (!segment.is_object() ||
            segment.size() != 5 ||
            !segment.contains("input_snapshot") ||
            !segment.contains("source_text") ||
            !segment.contains("source_language") ||
            !segment.contains("target_language") ||
            !segment.contains("prompt") ||
            !segment["input_snapshot"].is_string() ||
            !segment["source_text"].is_string() ||
            !segment["source_language"].is_string() ||
            !segment["target_language"].is_string() ||
            !segment["prompt"].is_string()) {
            return 2;
        }
    }

    const int descriptor = open(model_path, O_RDONLY | O_CLOEXEC);
    if (descriptor < 0) return 3;
    struct stat info {};
    if (fstat(descriptor, &info) != 0 || !S_ISREG(info.st_mode) ||
        static_cast<uint64_t>(info.st_size) != kModelSize) {
        close(descriptor);
        return 3;
    }

    const std::string job_id = "plamo-quality";
    const std::string reference = kotoha_internal::broker_register_asset(
        job_id, descriptor, kManifestDigest, kModelId, kTermsDigest,
        kModelSize, kModelDigest);
    close(descriptor);
    if (reference.empty()) return 3;

    kotoha_runtime_config config{};
    config.struct_size = sizeof(config);
    config.max_compute_threads = 1;
    config.memory_budget_bytes = 0;
    config.control_message_budget_bytes = kControlBudget;
    config.event_queue_budget_bytes = kEventBudget;
    kotoha_runtime *runtime = nullptr;
    kotoha_engine *engine = nullptr;
    kotoha_job *job = nullptr;
    bool asset_claimed = false;
    bool terminal = false;
    int result = 2;

    if (kotoha_runtime_create(&config, &runtime) != KOTOHA_OK) goto cleanup;
    {
        const std::string descriptor_json =
            R"({"adapter_id":"llama.cpp","required_capabilities":["translation.text"]})";
        kotoha_control_request request{};
        if (!set_control_request(descriptor_json, request) ||
            kotoha_engine_create(runtime, &request, &engine) != KOTOHA_OK) {
            goto cleanup;
        }
    }
    {
        json request_json = {
            {"job_id", job_id},
            {"run_id", "plamo-quality-run"},
            {"asset_reference", reference},
            {"segments", segments},
            {"generation_budget", input["generation_budget"]},
            {"stop_strings", {"<|plamo:tag|>", "<|plamo:bos|>"}},
        };
        const std::string serialized = request_json.dump();
        kotoha_control_request request{};
        if (!set_control_request(serialized, request)) goto cleanup;
        if (kotoha_submit(engine, &request, &job) != KOTOHA_OK) goto cleanup;
        asset_claimed = true;
    }

    result = 0;
    while (!terminal) {
        json event;
        if (!poll_event(job, event) || !event.is_object() ||
            !event.contains("kind") || !event["kind"].is_string() ||
            !event.contains("payload") || !event["payload"].is_object()) {
            result = 4;
            break;
        }
        const std::string kind = event["kind"].get<std::string>();
        const json &payload = event["payload"];
        if (kind == "segment.committed") {
            if (!payload.contains("input_snapshot") ||
                !payload["input_snapshot"].is_string() ||
                !payload.contains("outputs") || !payload["outputs"].is_array() ||
                payload["outputs"].empty() ||
                !payload["outputs"][0].contains("text") ||
                !payload["outputs"][0]["text"].is_string()) {
                result = 4;
                break;
            }
            print_result({
                {"kind", "segment"},
                {"input_snapshot", payload["input_snapshot"]},
                {"text", payload["outputs"][0]["text"]},
            });
        } else if (kind == "job.terminal") {
            json terminal_result = {
                {"kind", "terminal"},
                {"outcome", payload.value("outcome", std::string("unknown"))},
            };
            if (payload.contains("reason_code") &&
                payload["reason_code"].is_string()) {
                terminal_result["reason_code"] = payload["reason_code"];
            }
            print_result(terminal_result);
            terminal = true;
        }
    }

cleanup:
    if (job != nullptr) {
        if (!terminal) kotoha_cancel(job);
        if (!destroy_job(job)) result = 4;
    } else if (!asset_claimed) {
        kotoha_internal::broker_release_unclaimed(job_id, reference);
    }
    if (engine != nullptr && kotoha_engine_destroy(engine) != KOTOHA_OK) result = 4;
    if (runtime != nullptr && kotoha_runtime_destroy(runtime) != KOTOHA_OK) result = 4;
    return result;
}

}  // namespace

int main(int argc, char **argv) {
    if (argc != 2) return 2;
    std::string input_text;
    if (!read_input(input_text)) return 2;
    try {
        const json input = json::parse(input_text);
        return run(argv[1], input);
    } catch (const json::exception &) {
        return 2;
    } catch (const std::exception &) {
        return 4;
    } catch (...) {
        return 4;
    }
}
