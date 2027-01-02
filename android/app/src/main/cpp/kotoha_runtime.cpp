#include "kotoha_api.h"
#include "kotoha_gguf_scan.h"
#include "kotoha_sha256.h"
#include "kotoha_runtime_internal.h"

#include "llama-context.h"
#include <llama.h>
#include <nlohmann/json.hpp>

#include <algorithm>
#include <atomic>
#include <chrono>
#include <condition_variable>
#include <cstddef>
#include <cstdint>
#include <cstring>
#include <deque>
#include <fcntl.h>
#include <limits>
#include <memory>
#include <mutex>
#include <new>
#include <string>
#include <string_view>
#include <sys/stat.h>
#include <thread>
#include <unistd.h>
#include <unordered_map>
#include <utility>
#include <vector>

struct kotoha_runtime {
    kotoha_runtime_config config{};
    std::mutex mutex;
    size_t live_engines = 0;
};

namespace {

#ifdef KOTOHA_RUNTIME_RESOURCE_PROBE
std::atomic<uint64_t> resource_models_acquired{0};
std::atomic<uint64_t> resource_models_released{0};
std::atomic<uint64_t> resource_contexts_acquired{0};
std::atomic<uint64_t> resource_contexts_released{0};
#endif

struct ResidentModelDeleter {
    void operator()(llama_model *model) const {
        if (model == nullptr) return;
        llama_model_free(model);
#ifdef KOTOHA_RUNTIME_RESOURCE_PROBE
        resource_models_released.fetch_add(1, std::memory_order_relaxed);
#endif
    }
};

void record_model_acquired() {
#ifdef KOTOHA_RUNTIME_RESOURCE_PROBE
    resource_models_acquired.fetch_add(1, std::memory_order_relaxed);
#endif
}

}  // namespace

struct kotoha_engine {
    kotoha_runtime *runtime = nullptr;
    std::string adapter_id;
    std::unique_ptr<llama_model, ResidentModelDeleter> resident_model;
    std::string resident_manifest_digest;
    std::string resident_model_id;
    std::string resident_terms_digest;
    std::string resident_weight_sha256;
    uint64_t resident_weight_size = 0;
    uint64_t resident_model_buffer_bytes = 0;
    bool resident_model_buffer_bytes_known = false;
    std::mutex mutex;
    size_t active_jobs = 0;
};

struct JobEvent {
    std::string json;
    bool terminal = false;
};

struct kotoha_segment {
    std::string segment_id;
    std::string input_snapshot;
    std::string source_text;
    std::string source_language;
    std::string target_language;
    std::string prompt;
    std::string result_ref;
};

struct kotoha_job {
    kotoha_engine *engine = nullptr;
    std::string job_id;
    std::string run_id;
    std::vector<kotoha_segment> segments;
    std::vector<std::string> stop_strings;
    int32_t max_output_tokens = 0;
    int32_t max_prompt_tokens = 0;
    int32_t minimum_output_tokens = 0;
    int32_t output_tokens_per_prompt_token = 0;
    uint32_t compute_threads = 1;
    std::string asset_reference;
    int asset_fd = -1;
    std::string manifest_digest;
    std::string model_id;
    std::string terms_digest;
    std::string weight_sha256;
    uint64_t weight_size = 0;

    std::mutex api_mutex;
    std::mutex mutex;
    std::condition_variable cv_event;
    std::condition_variable cv_space;
    std::deque<JobEvent> queue;
    size_t queue_bytes = 0;
    size_t event_budget = 0;
    std::atomic_bool cancelled{false};
    bool cleanup_done = false;
    bool worker_done = false;
    bool terminal_consumed = false;
    std::thread worker;
};

namespace {

constexpr size_t kMaxTextBytes = 64 * 1024;
constexpr size_t kMaxIdBytes = 128;

bool measured_model_buffer_bytes(
    const llama_context &context, uint64_t *out_bytes) {
    if (out_bytes == nullptr) return false;
    try {
        uint64_t total = 0;
        bool observed = false;
        for (const auto &[buffer_type, sizes] : context.memory_breakdown()) {
            (void)buffer_type;
            const uint64_t bytes = static_cast<uint64_t>(sizes.model);
            if (bytes > std::numeric_limits<uint64_t>::max() - total) {
                return false;
            }
            total += bytes;
            observed = observed || bytes != 0;
        }
        if (!observed || total == 0) return false;
        *out_bytes = total;
        return true;
    } catch (...) {
        // Measurement is only a retention hint. Unknown bytes must release the
        // model after the job, not turn an otherwise valid translation into a
        // failed inference.
        return false;
    }
}

void clear_resident_model(kotoha_engine *engine) {
    if (engine == nullptr) return;
    engine->resident_model.reset();
    engine->resident_manifest_digest.clear();
    engine->resident_model_id.clear();
    engine->resident_terms_digest.clear();
    engine->resident_weight_sha256.clear();
    engine->resident_weight_size = 0;
    engine->resident_model_buffer_bytes = 0;
    engine->resident_model_buffer_bytes_known = false;
}

std::once_flag backend_once;
thread_local bool model_load_nul_diagnostic = false;

void capture_model_load_log(enum ggml_log_level, const char *text, void *) {
    if (text != nullptr && std::strstr(text, "contains a NUL byte") != nullptr) {
        model_load_nul_diagnostic = true;
    }
}

// ---- Small fixed helpers -------------------------------------------------

bool valid_utf8(std::string_view input) {
    size_t pos = 0;
    while (pos < input.size()) {
        const auto byte = static_cast<unsigned char>(input[pos]);
        if (byte <= 0x7F) {
            ++pos;
            continue;
        }
        size_t length = 0;
        uint32_t code_point = 0;
        if ((byte & 0xE0) == 0xC0) {
            length = 2;
            code_point = byte & 0x1F;
        } else if ((byte & 0xF0) == 0xE0) {
            length = 3;
            code_point = byte & 0x0F;
        } else if ((byte & 0xF8) == 0xF0) {
            length = 4;
            code_point = byte & 0x07;
        } else {
            return false;
        }
        if (pos + length > input.size()) return false;
        for (size_t index = 1; index < length; ++index) {
            const auto next = static_cast<unsigned char>(input[pos + index]);
            if ((next & 0xC0) != 0x80) return false;
            code_point = (code_point << 6) | (next & 0x3F);
        }
        if ((length == 2 && code_point < 0x80) ||
            (length == 3 && code_point < 0x800) ||
            (length == 4 && code_point < 0x10000) ||
            code_point > 0x10FFFF ||
            (code_point >= 0xD800 && code_point <= 0xDFFF)) {
            return false;
        }
        pos += length;
    }
    return true;
}

bool has_nul(std::string_view value) {
    return value.find('\0') != std::string_view::npos;
}

bool is_sha256(std::string_view value) {
    if (value.size() != 64) return false;
    return std::all_of(value.begin(), value.end(), [](char c) {
        return (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f');
    });
}

bool is_lower_id(std::string_view value) {
    if (value.empty() || value.size() > kMaxIdBytes) return false;
    if (!(value.front() >= 'a' && value.front() <= 'z')) return false;
    return std::all_of(value.begin() + 1, value.end(), [](char c) {
        return (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') ||
               c == '.' || c == '_' || c == '-';
    });
}

bool is_subtag(std::string_view value, bool alpha_only) {
    if (value.empty() || value.size() > 8) return false;
    for (const char c : value) {
        const bool alpha = (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z');
        const bool digit = c >= '0' && c <= '9';
        if (alpha_only ? !alpha : !(alpha || digit)) return false;
    }
    return true;
}

// Coarse BCP 47 shape matching the engine event schema pattern.
bool is_language_tag(std::string_view value) {
    if (value.empty() || value.size() > 128) return false;
    size_t start = 0;
    size_t first_end = value.find('-');
    const std::string_view first = value.substr(
        0, first_end == std::string_view::npos ? value.size() : first_end);
    if (first_end == std::string_view::npos) {
        return is_subtag(first, true);
    }
    if (first == "x" || first == "X") {
        start = first_end + 1;
        if (start >= value.size()) return false;
        while (start <= value.size()) {
            const size_t end = value.find('-', start);
            const std::string_view part = value.substr(
                start, end == std::string_view::npos ? value.size() - start
                                                     : end - start);
            if (!is_subtag(part, false)) return false;
            if (end == std::string_view::npos) return true;
            start = end + 1;
            if (start >= value.size()) return false;
        }
        return false;
    }
    if (!is_subtag(first, true)) return false;
    start = first_end + 1;
    if (start >= value.size()) return false;
    while (start < value.size()) {
        const size_t end = value.find('-', start);
        const std::string_view part = value.substr(
            start, end == std::string_view::npos ? value.size() - start
                                                 : end - start);
        if (!is_subtag(part, false)) return false;
        if (end == std::string_view::npos) return true;
        start = end + 1;
        if (start >= value.size()) return false;
    }
    return true;
}

// ---- Broker registry -----------------------------------------------------

struct BrokerAsset {
    std::string owner_job_id;
    int file_descriptor = -1;
    std::string manifest_digest;
    std::string model_id;
    std::string terms_digest;
    uint64_t weight_size = 0;
    std::string weight_sha256;
    bool claimed = false;
};

std::mutex broker_mutex;
std::unordered_map<std::string, std::shared_ptr<BrokerAsset>> broker_assets;
std::unordered_map<std::string, std::string> broker_owners;
std::atomic<uint64_t> next_asset_id{1};

bool descriptor_is_read_only_regular(int descriptor, uint64_t weight_size) {
    struct stat stat_buffer {};
    const int flags = fcntl(descriptor, F_GETFL);
    return flags >= 0 && (flags & O_ACCMODE) == O_RDONLY &&
           fstat(descriptor, &stat_buffer) == 0 &&
           S_ISREG(stat_buffer.st_mode) &&
           stat_buffer.st_size == static_cast<off_t>(weight_size);
}

bool broker_claim(const std::string &owner_job_id,
                  const std::string &asset_reference, int &out_fd,
                  std::string &out_manifest, std::string &out_model,
                  std::string &out_terms, uint64_t &out_size,
                  std::string &out_sha256) {
    std::lock_guard<std::mutex> lock(broker_mutex);
    const auto found = broker_assets.find(asset_reference);
    if (found == broker_assets.end()) return false;
    const auto &asset = found->second;
    if (asset->claimed || asset->owner_job_id != owner_job_id) return false;
    out_manifest = asset->manifest_digest;
    out_model = asset->model_id;
    out_terms = asset->terms_digest;
    out_size = asset->weight_size;
    out_sha256 = asset->weight_sha256;
    const int duplicate = fcntl(asset->file_descriptor, F_DUPFD_CLOEXEC, 0);
    if (duplicate < 0) return false;
    asset->claimed = true;
    out_fd = duplicate;
    return true;
}

void broker_unclaim(const std::string &asset_reference) {
    std::lock_guard<std::mutex> lock(broker_mutex);
    const auto found = broker_assets.find(asset_reference);
    if (found != broker_assets.end()) found->second->claimed = false;
}

bool broker_release_claimed(const std::string &asset_reference) {
    std::lock_guard<std::mutex> lock(broker_mutex);
    const auto found = broker_assets.find(asset_reference);
    if (found == broker_assets.end() || !found->second->claimed) return false;
    const auto asset = found->second;
    broker_owners.erase(asset->owner_job_id);
    broker_assets.erase(found);
    if (asset->file_descriptor >= 0) close(asset->file_descriptor);
    return true;
}

std::string make_terminal_event(
    const kotoha_job &job, int64_t sequence, const std::string &outcome,
    const std::string &reason_code,
    const std::vector<std::string> &result_refs) {
    nlohmann::json event;
    event["job_id"] = job.job_id;
    event["run_id"] = job.run_id;
    event["sequence"] = sequence;
    event["kind"] = "job.terminal";
    nlohmann::json payload;
    payload["outcome"] = outcome;
    payload["result_refs"] = nlohmann::json::array();
    for (const auto &reference : result_refs) {
        payload["result_refs"].push_back(reference);
    }
    if (!reason_code.empty()) payload["reason_code"] = reason_code;
    event["payload"] = std::move(payload);
    return event.dump();
}

std::string make_committed_event(const kotoha_job &job,
                                 const kotoha_segment &segment,
                                 int64_t sequence,
                                 const std::string &output_text) {
    nlohmann::json event;
    event["job_id"] = job.job_id;
    event["run_id"] = job.run_id;
    event["sequence"] = sequence;
    event["kind"] = "segment.committed";
    nlohmann::json payload;
    payload["segment_id"] = segment.segment_id;
    payload["input_snapshot"] = segment.input_snapshot;
    payload["source_text"] = segment.source_text;
    payload["source_language"] = segment.source_language;
    nlohmann::json output;
    output["language"] = segment.target_language;
    output["text"] = output_text;
    output["result_ref"] = segment.result_ref;
    nlohmann::json outputs = nlohmann::json::array();
    outputs.push_back(std::move(output));
    payload["outputs"] = std::move(outputs);
    event["payload"] = std::move(payload);
    return event.dump();
}

bool enqueue_event(kotoha_job *job, std::string json, bool terminal) {
    std::unique_lock<std::mutex> lock(job->mutex);
    while (job->queue_bytes + json.size() > job->event_budget &&
           !job->queue.empty()) {
        job->cv_space.wait(lock);
    }
    if (job->queue_bytes + json.size() > job->event_budget) return false;
    job->queue_bytes += json.size();
    job->queue.push_back(JobEvent{std::move(json), terminal});
    lock.unlock();
    job->cv_event.notify_all();
    return true;
}

bool verify_asset_descriptor(int descriptor, uint64_t weight_size,
                             const std::string &weight_sha256,
                             const std::atomic_bool &cancelled) {
    if (!descriptor_is_read_only_regular(descriptor, weight_size)) return false;
    Sha256 hash;
    char buffer[8192];
    uint64_t offset = 0;
    while (offset < weight_size) {
        if (cancelled.load(std::memory_order_relaxed)) return false;
        const size_t wanted = static_cast<size_t>(std::min<uint64_t>(
            sizeof(buffer), weight_size - offset));
        const ssize_t count = pread(descriptor, buffer, wanted,
                                    static_cast<off_t>(offset));
        if (count <= 0) return false;
        hash.update(buffer, static_cast<size_t>(count));
        offset += static_cast<uint64_t>(count);
    }
    return hash.hex_digest() == weight_sha256;
}

bool abort_computation(void *user_data) {
    const auto *cancelled = static_cast<const std::atomic_bool *>(user_data);
    return cancelled == nullptr || cancelled->load(std::memory_order_relaxed);
}

bool continue_loading(float, void *user_data) {
    return !abort_computation(user_data);
}

bool set_tokens(llama_batch_ext *batch, const llama_token *tokens,
                int32_t count, llama_pos start) {
    llama_batch_ext_clear(batch);
    for (int32_t i = 0; i < count; ++i) {
        const int32_t index = llama_batch_ext_add_token(batch, 0, tokens[i]);
        if (index < 0) return false;
        const llama_pos position = start + i;
        llama_batch_ext_set_pos(batch, index, &position);
    }
    llama_batch_ext_set_output_logits(batch, count - 1, true);
    return true;
}

bool run_segment_inference(const kotoha_job &job, const kotoha_segment &segment,
                           llama_model *model, const llama_vocab *vocab,
                           llama_context *context, int32_t needed,
                           int32_t output_token_limit, std::string &output,
                           std::string &reason) {
    if (job.cancelled.load(std::memory_order_relaxed)) {
        reason = "cancelled";
        return false;
    }
    if (needed < 1 || needed > job.max_prompt_tokens) {
        reason = "invalid_prompt";
        return false;
    }
    // Segments are independent translations; clear prior segment token state.
    llama_memory_clear(llama_get_memory(context), true);
    std::vector<llama_token> tokens(static_cast<size_t>(needed));
    if (llama_tokenize(vocab, segment.prompt.data(),
                       static_cast<int32_t>(segment.prompt.size()), tokens.data(),
                       static_cast<int32_t>(tokens.size()), true,
                       true) < 0) {
        reason = "invalid_prompt";
        return false;
    }

    auto sampler_params = llama_sampler_chain_default_params();
    sampler_params.no_perf = true;
    std::unique_ptr<llama_sampler, decltype(&llama_sampler_free)> sampler(
        llama_sampler_chain_init(sampler_params), llama_sampler_free);
    if (!sampler) {
        reason = "native_sampler_failed";
        return false;
    }
    llama_sampler_chain_add(sampler.get(), llama_sampler_init_greedy());
    std::unique_ptr<llama_batch_ext, decltype(&llama_batch_ext_free)> batch(
        llama_batch_ext_init(context), llama_batch_ext_free);
    if (!batch) {
        reason = "native_batch_failed";
        return false;
    }

    if (!set_tokens(batch.get(), tokens.data(), needed, 0)) {
        reason = "native_batch_failed";
        return false;
    }
    int32_t token_count = needed;
    if (llama_model_has_encoder(model)) {
        if (llama_process(context, LLAMA_PROCESS_TYPE_ENCODE, batch.get())) {
            reason = "native_decode_failed";
            return false;
        }
        llama_token start = llama_model_decoder_start_token(model);
        if (start == LLAMA_TOKEN_NULL) start = llama_vocab_bos(vocab);
        if (!set_tokens(batch.get(), &start, 1, 0)) {
            reason = "native_batch_failed";
            return false;
        }
        token_count = 1;
    }

    // Token pieces may exceed a small fixed buffer or contain only part of a
    // UTF-8 sequence. Bound by the segment byte limit and validate at the end.
    std::vector<char> piece(kMaxTextBytes);
    bool finished = false;
    int32_t position = 0;
    for (int32_t generated = 0;
         generated < output_token_limit;
         ++generated) {
        if (job.cancelled.load(std::memory_order_relaxed)) {
            reason = "cancelled";
            return false;
        }
        if (llama_process(context, LLAMA_PROCESS_TYPE_DECODE, batch.get())) {
            reason = "native_decode_failed";
            return false;
        }
        position += token_count;
        const llama_token token = llama_sampler_sample(sampler.get(), context, -1);
        if (llama_vocab_is_eog(vocab, token)) {
            finished = true;
            break;
        }
        const int32_t count = llama_token_to_piece(
            vocab, token, piece.data(), static_cast<int32_t>(piece.size()),
            0, true);
        if (count < 0 || static_cast<size_t>(count) > kMaxTextBytes - output.size()) {
            reason = "output_truncated";
            return false;
        }
        output.append(piece.data(), static_cast<size_t>(count));
        size_t stop_length = 0;
        for (const auto &stop : job.stop_strings) {
            if (stop.size() > stop_length && output.size() >= stop.size() &&
                output.compare(output.size() - stop.size(), stop.size(), stop) ==
                    0) {
                stop_length = stop.size();
            }
        }
        if (stop_length != 0) {
            output.resize(output.size() - stop_length);
            finished = true;
            break;
        }
        if (!set_tokens(batch.get(), &token, 1, position)) {
            reason = "native_batch_failed";
            return false;
        }
        token_count = 1;
    }
    if (!finished) {
        reason = "output_truncated";
        return false;
    }
    if (!valid_utf8(output)) {
        output.clear();
        reason = "native_output_failed";
        return false;
    }
    return true;
}

enum class BatchInferenceOutcome { succeeded, failed, cancelled };

BatchInferenceOutcome run_job_inference(
    kotoha_job *job, int descriptor, std::vector<std::string> &committed_refs,
    std::string &reason) {
    if (job->cancelled.load(std::memory_order_relaxed)) {
        reason = "cancelled";
        return BatchInferenceOutcome::cancelled;
    }
    std::call_once(backend_once, [] {
        llama_backend_init();
        llama_log_set(capture_model_load_log, nullptr);
    });
    if (job->cancelled.load(std::memory_order_relaxed)) {
        reason = "cancelled";
        return BatchInferenceOutcome::cancelled;
    }
    const std::string model_path =
        "/proc/self/fd/" + std::to_string(descriptor);
    // Reject embedded NUL bytes in GGUF metadata before the model is loaded,
    // independent of how the pinned parser reports them.
    struct stat weight_stat {};
    if (fstat(descriptor, &weight_stat) == 0 &&
        S_ISREG(weight_stat.st_mode) &&
        kotoha::scan_gguf_header(
            descriptor,
            static_cast<uint64_t>(weight_stat.st_size)) ==
            kotoha::GgufScanOutcome::nul_found) {
        reason = "embedded_nul_rejected";
        return BatchInferenceOutcome::failed;
    }
    kotoha_engine *engine = job->engine;
    const bool matching_model = engine->resident_model &&
        engine->resident_manifest_digest == job->manifest_digest &&
        engine->resident_model_id == job->model_id &&
        engine->resident_terms_digest == job->terms_digest &&
        engine->resident_weight_sha256 == job->weight_sha256 &&
        engine->resident_weight_size == job->weight_size;
    if (!matching_model) clear_resident_model(engine);
    if (!engine->resident_model) {
        model_load_nul_diagnostic = false;
        llama_model_params model_params = llama_model_default_params();
        model_params.n_gpu_layers = 0;
        model_params.progress_callback = continue_loading;
        model_params.progress_callback_user_data = &job->cancelled;
        std::unique_ptr<llama_model, ResidentModelDeleter> loaded(
            llama_model_load_from_file(model_path.c_str(), model_params));
        if (loaded) record_model_acquired();
        if (!loaded) {
            if (job->cancelled.load(std::memory_order_relaxed)) {
                reason = "cancelled";
                return BatchInferenceOutcome::cancelled;
            }
            reason = model_load_nul_diagnostic ? "embedded_nul_rejected"
                                               : "native_load_failed";
            return BatchInferenceOutcome::failed;
        }
        engine->resident_model = std::move(loaded);
        engine->resident_manifest_digest = job->manifest_digest;
        engine->resident_model_id = job->model_id;
        engine->resident_terms_digest = job->terms_digest;
        engine->resident_weight_sha256 = job->weight_sha256;
        engine->resident_weight_size = job->weight_size;
    }
    llama_model *model = engine->resident_model.get();
    if (job->cancelled.load(std::memory_order_relaxed)) {
        reason = "cancelled";
        return BatchInferenceOutcome::cancelled;
    }

    const llama_vocab *vocab = llama_model_get_vocab(model);
    const int32_t model_context_tokens = llama_model_n_ctx_train(model);
    if (model_context_tokens < 1) {
        reason = "native_context_failed";
        return BatchInferenceOutcome::failed;
    }
    std::vector<int32_t> prompt_token_counts;
    std::vector<int32_t> output_token_limits;
    prompt_token_counts.reserve(job->segments.size());
    output_token_limits.reserve(job->segments.size());
    int32_t max_prompt_tokens = 0;
    int32_t context_tokens = 0;
    for (const auto &segment : job->segments) {
        if (job->cancelled.load(std::memory_order_relaxed)) {
            reason = "cancelled";
            return BatchInferenceOutcome::cancelled;
        }
        const int32_t needed = -llama_tokenize(
            vocab, segment.prompt.data(),
            static_cast<int32_t>(segment.prompt.size()), nullptr, 0, true, true);
        if (needed < 1) {
            reason = "invalid_prompt";
            return BatchInferenceOutcome::failed;
        }
        if (needed > job->max_prompt_tokens || needed >= model_context_tokens) {
            reason = "request_too_large";
            return BatchInferenceOutcome::failed;
        }
        const int32_t available_output_tokens = model_context_tokens - needed;
        int32_t output_token_limit = 0;
        if (job->max_output_tokens == 0) {
            const int64_t automatic_output_tokens = std::max<int64_t>(
                job->minimum_output_tokens,
                static_cast<int64_t>(needed) *
                    job->output_tokens_per_prompt_token);
            output_token_limit = static_cast<int32_t>(std::min<int64_t>(
                automatic_output_tokens, available_output_tokens));
        } else {
            output_token_limit =
                std::min(job->max_output_tokens, available_output_tokens);
        }
        if (output_token_limit < 1) {
            reason = "invalid_prompt";
            return BatchInferenceOutcome::failed;
        }
        prompt_token_counts.push_back(needed);
        output_token_limits.push_back(output_token_limit);
        max_prompt_tokens = std::max(max_prompt_tokens, needed);
        context_tokens = std::max(context_tokens, needed + output_token_limit);
    }
    if (job->cancelled.load(std::memory_order_relaxed)) {
        reason = "cancelled";
        return BatchInferenceOutcome::cancelled;
    }
    // Bound one reusable context by each prompt plus its selected output budget.
    llama_context_params context_params = llama_context_default_params();
    context_params.n_ctx = static_cast<uint32_t>(context_tokens);
    context_params.n_batch = static_cast<uint32_t>(max_prompt_tokens);
    context_params.n_threads = static_cast<int32_t>(job->compute_threads);
    context_params.n_threads_batch = static_cast<int32_t>(job->compute_threads);
    context_params.no_perf = true;
    // A single prompt decode may run many CPU graph nodes. The job outlives
    // this context and its worker is joined before the flag is destroyed.
    context_params.abort_callback = abort_computation;
    context_params.abort_callback_data = &job->cancelled;
#ifdef KOTOHA_RUNTIME_RESOURCE_PROBE
    auto context_deleter = [](llama_context *value) {
        if (value == nullptr) return;
        llama_free(value);
        resource_contexts_released.fetch_add(1, std::memory_order_relaxed);
    };
#else
    auto context_deleter = &llama_free;
#endif
    std::unique_ptr<llama_context, decltype(context_deleter)> context(
        llama_init_from_model(model, context_params), context_deleter);
#ifdef KOTOHA_RUNTIME_RESOURCE_PROBE
    if (context) resource_contexts_acquired.fetch_add(1, std::memory_order_relaxed);
#endif
    if (!context) {
        reason = "native_context_failed";
        return BatchInferenceOutcome::failed;
    }
    engine->resident_model_buffer_bytes_known = measured_model_buffer_bytes(
        *context, &engine->resident_model_buffer_bytes);
    if (!engine->resident_model_buffer_bytes_known) {
        engine->resident_model_buffer_bytes = 0;
    }

    std::string output_failure;
    int64_t sequence = static_cast<int64_t>(committed_refs.size());
    for (size_t segment_index = 0; segment_index < job->segments.size();
         ++segment_index) {
        const auto &segment = job->segments[segment_index];
        if (job->cancelled.load(std::memory_order_relaxed)) {
            reason = "cancelled";
            return BatchInferenceOutcome::cancelled;
        }
        std::string output;
        std::string segment_reason;
        if (run_segment_inference(
                *job, segment, model, vocab, context.get(),
                prompt_token_counts[segment_index],
                output_token_limits[segment_index], output, segment_reason)) {
            if (!enqueue_event(
                    job,
                    make_committed_event(*job, segment, sequence, output),
                    false)) {
                reason = "native_resource_exhausted";
                return BatchInferenceOutcome::failed;
            }
            committed_refs.push_back(segment.result_ref);
            ++sequence;
        } else if (job->cancelled.load(std::memory_order_relaxed)) {
            reason = "cancelled";
            return BatchInferenceOutcome::cancelled;
        } else if (segment_reason == "output_truncated" ||
                   segment_reason == "native_output_failed") {
            // Only this segment lacks usable text. Continue from a cleared
            // context and preserve committed siblings for selective retry.
            if (output_failure.empty() || segment_reason == "native_output_failed") {
                output_failure = segment_reason;
            }
        } else {
            reason = segment_reason.empty() ? "native_failure" : segment_reason;
            return BatchInferenceOutcome::failed;
        }
    }
    if (!output_failure.empty()) {
        reason = output_failure;
        return BatchInferenceOutcome::failed;
    }
    return BatchInferenceOutcome::succeeded;
}

void worker_main(kotoha_job *job) {
    std::this_thread::yield();
    std::string outcome;
    std::string reason;
    std::vector<std::string> committed_refs;
    int descriptor = job->asset_fd;
    job->asset_fd = -1;
    try {
        if (job->cancelled.load(std::memory_order_relaxed)) {
            outcome = "cancelled";
            reason = "cancelled";
        } else if (!verify_asset_descriptor(descriptor, job->weight_size,
                                            job->weight_sha256,
                                            job->cancelled)) {
            if (job->cancelled.load(std::memory_order_relaxed)) {
                outcome = "cancelled";
                reason = "cancelled";
            } else {
                outcome = "failed";
                reason = "invalid_asset_reference";
            }
        } else {
            const auto inference =
                run_job_inference(job, descriptor, committed_refs, reason);
            if (job->cancelled.load(std::memory_order_relaxed)) {
                outcome = "cancelled";
                reason = "cancelled";
            } else if (inference == BatchInferenceOutcome::succeeded) {
                outcome = "succeeded";
            } else if (inference == BatchInferenceOutcome::cancelled) {
                outcome = "cancelled";
                reason = "cancelled";
            } else {
                outcome = "failed";
                reason = reason.empty() ? "native_failure" : reason;
            }
        }
    } catch (const std::bad_alloc &) {
        outcome = job->cancelled.load(std::memory_order_relaxed)
                      ? "cancelled"
                      : "failed";
        reason = outcome == "cancelled" ? "cancelled"
                                        : "native_resource_exhausted";
    } catch (...) {
        outcome = job->cancelled.load(std::memory_order_relaxed)
                      ? "cancelled"
                      : "failed";
        reason = outcome == "cancelled" ? "cancelled" : "native_failure";
    }
    kotoha_engine *engine = job->engine;
    const bool retain_model = outcome == "succeeded" && engine != nullptr &&
        engine->runtime != nullptr &&
        engine->resident_model_buffer_bytes_known &&
        engine->resident_model_buffer_bytes <=
            engine->runtime->config.model_retention_budget_bytes;
    if (!retain_model) clear_resident_model(engine);
    if (descriptor >= 0) close(descriptor);
    {
        std::lock_guard<std::mutex> lock(job->mutex);
        job->cleanup_done = true;
    }
    job->cv_event.notify_all();
    if (job->cancelled.load(std::memory_order_relaxed)) {
        outcome = "cancelled";
        reason = "cancelled";
    }

    const int64_t terminal_sequence =
        static_cast<int64_t>(committed_refs.size());
    if (outcome == "succeeded") {
        std::vector<std::string> result_refs;
        result_refs.reserve(job->segments.size());
        for (const auto &segment : job->segments) {
            result_refs.push_back(segment.result_ref);
        }
        if (!enqueue_event(
                job,
                make_terminal_event(*job, terminal_sequence, "succeeded", "",
                                    result_refs),
                true)) {
            // The terminal event is sized below the configured budget at
            // submit time; if it still fails, preserve a failed terminal.
            enqueue_event(job,
                          make_terminal_event(*job, terminal_sequence, "failed",
                                              "native_resource_exhausted",
                                              committed_refs),
                          true);
        }
    } else {
        enqueue_event(job,
                      make_terminal_event(*job, terminal_sequence, outcome,
                                          reason, committed_refs),
                      true);
    }
    {
        std::lock_guard<std::mutex> lock(job->mutex);
        job->worker_done = true;
    }
    job->cv_event.notify_all();
}

kotoha_status validate_control_request(const kotoha_control_request *request,
                                       uint64_t budget, std::string &output) {
    if (request == nullptr || request->struct_size != sizeof(*request) ||
        request->reserved != 0 || request->json_utf8 == nullptr ||
        request->json_length == 0) {
        return KOTOHA_INVALID_ARGUMENT;
    }
    if (request->json_length > budget ||
        request->json_length > static_cast<uint64_t>(SIZE_MAX)) {
        return KOTOHA_RESOURCE_EXHAUSTED;
    }
    try {
        output.assign(reinterpret_cast<const char *>(request->json_utf8),
                      static_cast<size_t>(request->json_length));
    } catch (const std::bad_alloc &) {
        return KOTOHA_RESOURCE_EXHAUSTED;
    }
    if (!valid_utf8(output)) return KOTOHA_INVALID_ARGUMENT;
    return KOTOHA_OK;
}

bool parse_json_object(const std::string &text, nlohmann::json &out) {
    try {
        out = nlohmann::json::parse(text);
    } catch (...) {
        return false;
    }
    return out.is_object();
}

bool only_keys(const nlohmann::json &object,
               const std::vector<std::string> &allowed) {
    for (auto it = object.begin(); it != object.end(); ++it) {
        if (std::find(allowed.begin(), allowed.end(), it.key()) ==
            allowed.end()) {
            return false;
        }
    }
    return true;
}

bool get_string(const nlohmann::json &object, const char *key,
                std::string &out) {
    const auto found = object.find(key);
    if (found == object.end() || !found->is_string()) return false;
    out = found->get<std::string>();
    return true;
}

bool get_positive_int32(const nlohmann::json &object, const char *key,
                        int32_t &out) {
    const auto found = object.find(key);
    if (found == object.end() || !found->is_number_integer()) return false;
    if (found->is_number_unsigned()) {
        const uint64_t value = found->get<uint64_t>();
        if (value == 0 ||
            value > static_cast<uint64_t>(std::numeric_limits<int32_t>::max())) {
            return false;
        }
        out = static_cast<int32_t>(value);
        return true;
    }
    const int64_t value = found->get<int64_t>();
    if (value <= 0 || value > std::numeric_limits<int32_t>::max()) return false;
    out = static_cast<int32_t>(value);
    return true;
}

}  // namespace

namespace kotoha_internal {

bool engine_has_resident_model(::kotoha_engine *engine) {
    if (engine == nullptr) return false;
    std::lock_guard<std::mutex> lock(engine->mutex);
    return engine->active_jobs == 0 && engine->resident_model != nullptr;
}

#ifdef KOTOHA_RUNTIME_RESOURCE_PROBE
void resource_lifecycle_counts(uint64_t *counts) {
    if (counts == nullptr) return;
    counts[0] = resource_models_acquired.load(std::memory_order_relaxed);
    counts[1] = resource_models_released.load(std::memory_order_relaxed);
    counts[2] = resource_contexts_acquired.load(std::memory_order_relaxed);
    counts[3] = resource_contexts_released.load(std::memory_order_relaxed);
}
#endif

std::string broker_register_asset(
    const std::string &owner_job_id, int file_descriptor,
    const std::string &manifest_digest, const std::string &model_id,
    const std::string &terms_digest, uint64_t weight_size,
    const std::string &weight_sha256) {
    if (!is_lower_id(owner_job_id) || !is_sha256(manifest_digest) ||
        !is_lower_id(model_id) || !is_sha256(terms_digest) ||
        !is_sha256(weight_sha256) || weight_size == 0 ||
        !descriptor_is_read_only_regular(file_descriptor, weight_size)) {
        return {};
    }
    const int duplicate = fcntl(file_descriptor, F_DUPFD_CLOEXEC, 0);
    if (duplicate < 0) return {};
    std::lock_guard<std::mutex> lock(broker_mutex);
    if (broker_owners.find(owner_job_id) != broker_owners.end()) {
        close(duplicate);
        return {};
    }
    std::string reference;
    do {
        const uint64_t next =
            next_asset_id.fetch_add(1, std::memory_order_relaxed);
        if (next == 0) {
            close(duplicate);
            return {};
        }
        reference = "asset-" + std::to_string(next);
    } while (broker_assets.find(reference) != broker_assets.end());
    auto asset = std::make_shared<BrokerAsset>();
    asset->owner_job_id = owner_job_id;
    asset->file_descriptor = duplicate;
    asset->manifest_digest = manifest_digest;
    asset->model_id = model_id;
    asset->terms_digest = terms_digest;
    asset->weight_size = weight_size;
    asset->weight_sha256 = weight_sha256;
    broker_assets.emplace(reference, std::move(asset));
    broker_owners.emplace(owner_job_id, reference);
    return reference;
}

bool broker_release_unclaimed(const std::string &owner_job_id,
                              const std::string &asset_reference) {
    std::lock_guard<std::mutex> lock(broker_mutex);
    const auto found = broker_assets.find(asset_reference);
    if (found == broker_assets.end() || found->second->claimed ||
        found->second->owner_job_id != owner_job_id) {
        return false;
    }
    const auto asset = found->second;
    broker_owners.erase(owner_job_id);
    broker_assets.erase(found);
    if (asset->file_descriptor >= 0) close(asset->file_descriptor);
    return true;
}

}  // namespace kotoha_internal

extern "C" {

KOTOHA_API kotoha_status kotoha_runtime_create(
    const kotoha_runtime_config *config, kotoha_runtime **out_runtime) {
    if (out_runtime == nullptr) return KOTOHA_INVALID_ARGUMENT;
    *out_runtime = nullptr;
    if (config == nullptr || config->struct_size != sizeof(*config)) {
        return KOTOHA_INVALID_ARGUMENT;
    }
    for (const uint64_t reserved : config->reserved) {
        if (reserved != 0) return KOTOHA_INVALID_ARGUMENT;
    }
    if (config->max_compute_threads == 0 ||
        config->max_compute_threads > 0x7FFFFFFF ||
        config->control_message_budget_bytes == 0 ||
        config->event_queue_budget_bytes == 0) {
        return KOTOHA_INVALID_ARGUMENT;
    }
    // The pinned llama.cpp backend cannot enforce a hard memory bound; zero
    // explicitly requests no cap.
    if (config->memory_budget_bytes != 0) {
        return KOTOHA_UNSUPPORTED_CONTRACT;
    }
    try {
        auto runtime = std::make_unique<kotoha_runtime>();
        runtime->config = *config;
        *out_runtime = runtime.release();
        return KOTOHA_OK;
    } catch (const std::bad_alloc &) {
        return KOTOHA_RESOURCE_EXHAUSTED;
    } catch (...) {
        return KOTOHA_INTERNAL_ERROR;
    }
}

KOTOHA_API kotoha_status kotoha_capabilities(
    kotoha_runtime *runtime, uint8_t *output, uint64_t capacity,
    uint64_t *required_length) {
    if (runtime == nullptr || required_length == nullptr) {
        return KOTOHA_INVALID_ARGUMENT;
    }
    if (output == nullptr && capacity != 0) return KOTOHA_INVALID_ARGUMENT;
    static constexpr char kCapabilities[] =
        "{\"capabilities\":[\"translation.text\"]}";
    constexpr uint64_t kLength = sizeof(kCapabilities) - 1;
    *required_length = kLength;
    if (output == nullptr || capacity < kLength) {
        return KOTOHA_BUFFER_TOO_SMALL;
    }
    std::memcpy(output, kCapabilities, kLength);
    return KOTOHA_OK;
}

KOTOHA_API kotoha_status kotoha_engine_create(
    kotoha_runtime *runtime, const kotoha_control_request *descriptor,
    kotoha_engine **out_engine) {
    if (out_engine == nullptr) return KOTOHA_INVALID_ARGUMENT;
    *out_engine = nullptr;
    if (runtime == nullptr || descriptor == nullptr) {
        return KOTOHA_INVALID_ARGUMENT;
    }
    std::string text;
    const kotoha_status read =
        validate_control_request(descriptor,
                                 runtime->config.control_message_budget_bytes,
                                 text);
    if (read != KOTOHA_OK) return read;
    nlohmann::json object;
    if (!parse_json_object(text, object)) return KOTOHA_INVALID_ARGUMENT;
    if (!only_keys(object, {"adapter_id", "adapter",
                            "required_capabilities"})) {
        return KOTOHA_UNSUPPORTED_CONTRACT;
    }
    if (object.contains("adapter_id") && object.contains("adapter")) {
        return KOTOHA_INVALID_ARGUMENT;
    }
    std::string adapter_id;
    if (!get_string(object, "adapter_id", adapter_id) &&
        !get_string(object, "adapter", adapter_id)) {
        return KOTOHA_INVALID_ARGUMENT;
    }
    if (!is_lower_id(adapter_id)) return KOTOHA_INVALID_ARGUMENT;
    const auto capabilities = object.find("required_capabilities");
    if (capabilities == object.end() || !capabilities->is_array()) {
        return KOTOHA_INVALID_ARGUMENT;
    }
    bool requires_translation = false;
    for (const auto &entry : *capabilities) {
        if (!entry.is_string()) return KOTOHA_INVALID_ARGUMENT;
        const std::string capability = entry.get<std::string>();
        if (capability != "translation.text") {
            return KOTOHA_UNSUPPORTED_CAPABILITY;
        }
        requires_translation = true;
    }
    if (!requires_translation) return KOTOHA_UNSUPPORTED_CAPABILITY;
    try {
        auto engine = std::make_unique<kotoha_engine>();
        engine->runtime = runtime;
        engine->adapter_id = adapter_id;
        {
            std::lock_guard<std::mutex> lock(runtime->mutex);
            ++runtime->live_engines;
        }
        *out_engine = engine.release();
        return KOTOHA_OK;
    } catch (const std::bad_alloc &) {
        return KOTOHA_RESOURCE_EXHAUSTED;
    } catch (...) {
        return KOTOHA_INTERNAL_ERROR;
    }
}

KOTOHA_API kotoha_status kotoha_submit(
    kotoha_engine *engine, const kotoha_control_request *request,
    kotoha_job **out_job) {
    if (out_job == nullptr) return KOTOHA_INVALID_ARGUMENT;
    *out_job = nullptr;
    if (engine == nullptr || request == nullptr) {
        return KOTOHA_INVALID_ARGUMENT;
    }
    std::string text;
    const kotoha_status read = validate_control_request(
        request, engine->runtime->config.control_message_budget_bytes, text);
    if (read != KOTOHA_OK) return read;
    nlohmann::json object;
    if (!parse_json_object(text, object)) return KOTOHA_INVALID_ARGUMENT;
    if (!only_keys(object,
                   {"job_id", "run_id", "asset_reference", "segments",
                    "max_output_tokens", "generation_budget", "stop_strings"})) {
        return KOTOHA_INVALID_ARGUMENT;
    }

    std::string job_id;
    std::string run_id;
    if (!get_string(object, "job_id", job_id) || !is_lower_id(job_id) ||
        !get_string(object, "run_id", run_id) || !is_lower_id(run_id)) {
        return KOTOHA_INVALID_ARGUMENT;
    }
    const auto segments_entry = object.find("segments");
    if (segments_entry == object.end() || !segments_entry->is_array() ||
        segments_entry->empty()) {
        return KOTOHA_INVALID_ARGUMENT;
    }
    std::vector<kotoha_segment> segments;
    try {
        segments.reserve(segments_entry->size());
        for (size_t index = 0; index < segments_entry->size(); ++index) {
            const auto &item = (*segments_entry)[index];
            if (!item.is_object() ||
                !only_keys(item,
                           {"input_snapshot", "source_text", "source_language",
                            "target_language", "prompt"})) {
                return KOTOHA_INVALID_ARGUMENT;
            }
            std::string input_snapshot;
            std::string source_text;
            std::string source_language;
            std::string target_language;
            std::string prompt;
            if (!get_string(item, "input_snapshot", input_snapshot) ||
                !is_sha256(input_snapshot) ||
                !get_string(item, "source_text", source_text) ||
                !get_string(item, "source_language", source_language) ||
                !is_language_tag(source_language) ||
                !get_string(item, "target_language", target_language) ||
                !is_language_tag(target_language) ||
                !get_string(item, "prompt", prompt)) {
                return KOTOHA_INVALID_ARGUMENT;
            }
            if (!valid_utf8(source_text) || has_nul(source_text) ||
                source_text.size() > kMaxTextBytes) {
                return KOTOHA_INVALID_ARGUMENT;
            }
            if (!valid_utf8(prompt) || has_nul(prompt) || prompt.empty() ||
                prompt.size() > kMaxTextBytes) {
                return KOTOHA_INVALID_ARGUMENT;
            }
            kotoha_segment segment;
            segment.segment_id = "segment-" + std::to_string(index + 1);
            segment.result_ref = "translation-" + std::to_string(index + 1);
            segment.input_snapshot = std::move(input_snapshot);
            segment.source_text = std::move(source_text);
            segment.source_language = std::move(source_language);
            segment.target_language = std::move(target_language);
            segment.prompt = std::move(prompt);
            segments.push_back(std::move(segment));
        }
    } catch (const std::bad_alloc &) {
        return KOTOHA_RESOURCE_EXHAUSTED;
    } catch (...) {
        return KOTOHA_INTERNAL_ERROR;
    }

    int64_t max_output_tokens = 0;
    const auto token_entry = object.find("max_output_tokens");
    if (token_entry != object.end()) {
        if (!token_entry->is_number_integer()) return KOTOHA_INVALID_ARGUMENT;
        if (token_entry->is_number_unsigned()) {
            const uint64_t value = token_entry->get<uint64_t>();
            if (value > static_cast<uint64_t>(
                            std::numeric_limits<int32_t>::max())) {
                return KOTOHA_INVALID_ARGUMENT;
            }
            max_output_tokens = static_cast<int64_t>(value);
        } else {
            max_output_tokens = token_entry->get<int64_t>();
        }
        if (max_output_tokens < 0 ||
            max_output_tokens > std::numeric_limits<int32_t>::max()) {
            return KOTOHA_INVALID_ARGUMENT;
        }
    }

    const auto generation_budget_entry = object.find("generation_budget");
    int32_t max_prompt_tokens = 0;
    int32_t minimum_output_tokens = 0;
    int32_t output_tokens_per_prompt_token = 0;
    if (generation_budget_entry == object.end() ||
        !generation_budget_entry->is_object() ||
        !only_keys(*generation_budget_entry,
                   {"max_prompt_tokens", "minimum_output_tokens",
                    "output_tokens_per_prompt_token"}) ||
        !get_positive_int32(
            *generation_budget_entry, "max_prompt_tokens", max_prompt_tokens) ||
        !get_positive_int32(
            *generation_budget_entry, "minimum_output_tokens",
            minimum_output_tokens) ||
        !get_positive_int32(
            *generation_budget_entry, "output_tokens_per_prompt_token",
            output_tokens_per_prompt_token)) {
        return KOTOHA_INVALID_ARGUMENT;
    }

    std::vector<std::string> stop_strings;
    const auto stop_entry = object.find("stop_strings");
    if (stop_entry != object.end()) {
        if (!stop_entry->is_array()) return KOTOHA_INVALID_ARGUMENT;
        size_t stop_bytes = 0;
        for (const auto &entry : *stop_entry) {
            if (!entry.is_string()) return KOTOHA_INVALID_ARGUMENT;
            const std::string stop = entry.get<std::string>();
            if (stop.empty() || !valid_utf8(stop) || has_nul(stop)) {
                return KOTOHA_INVALID_ARGUMENT;
            }
            stop_bytes += stop.size();
            if (stop_bytes > kMaxTextBytes) return KOTOHA_INVALID_ARGUMENT;
            stop_strings.push_back(stop);
        }
    }

    const auto reference_entry = object.find("asset_reference");
    if (reference_entry == object.end()) return KOTOHA_INVALID_ASSET;
    std::string asset_reference;
    if (reference_entry->is_string()) {
        asset_reference = reference_entry->get<std::string>();
    } else if (reference_entry->is_number_unsigned()) {
        asset_reference =
            "asset-" + std::to_string(reference_entry->get<uint64_t>());
    } else if (reference_entry->is_number_integer()) {
        const int64_t number = reference_entry->get<int64_t>();
        if (number <= 0) return KOTOHA_INVALID_ASSET;
        asset_reference = "asset-" + std::to_string(number);
    } else {
        return KOTOHA_INVALID_ASSET;
    }
    if (asset_reference.empty() || asset_reference.size() > 64) {
        return KOTOHA_INVALID_ASSET;
    }

    const size_t event_budget =
        static_cast<size_t>(engine->runtime->config.event_queue_budget_bytes);
    try {
        kotoha_job sizing;
        sizing.job_id = job_id;
        sizing.run_id = run_id;
        std::vector<std::string> all_refs;
        all_refs.reserve(segments.size());
        for (const auto &segment : segments) {
            all_refs.push_back(segment.result_ref);
        }
        const int64_t max_sequence = static_cast<int64_t>(segments.size());
        const std::string failed_terminal =
            make_terminal_event(sizing, max_sequence, "failed",
                                "native_resource_exhausted", all_refs);
        const std::string cancelled_terminal =
            make_terminal_event(sizing, max_sequence, "cancelled", "cancelled",
                                all_refs);
        const std::string succeeded_terminal =
            make_terminal_event(sizing, max_sequence, "succeeded", "",
                                all_refs);
        if (event_budget < failed_terminal.size() ||
            event_budget < cancelled_terminal.size() ||
            event_budget < succeeded_terminal.size()) {
            return KOTOHA_RESOURCE_EXHAUSTED;
        }
    } catch (...) {
        return KOTOHA_INTERNAL_ERROR;
    }

    {
        std::lock_guard<std::mutex> lock(engine->mutex);
        if (engine->active_jobs != 0) return KOTOHA_BUSY;
        engine->active_jobs = 1;
    }
    const auto release_engine_slot = [engine]() {
        std::lock_guard<std::mutex> lock(engine->mutex);
        if (engine->active_jobs != 0) --engine->active_jobs;
    };

    kotoha_job *job = nullptr;
    try {
        job = new (std::nothrow) kotoha_job();
        if (job == nullptr) {
            release_engine_slot();
            return KOTOHA_RESOURCE_EXHAUSTED;
        }
        job->engine = engine;
        job->job_id = job_id;
        job->run_id = run_id;
        job->segments = std::move(segments);
        job->stop_strings = stop_strings;
        job->max_output_tokens = static_cast<int32_t>(max_output_tokens);
        job->max_prompt_tokens = max_prompt_tokens;
        job->minimum_output_tokens = minimum_output_tokens;
        job->output_tokens_per_prompt_token = output_tokens_per_prompt_token;
        job->compute_threads = engine->runtime->config.max_compute_threads;
        job->asset_reference = asset_reference;
        job->event_budget = event_budget;
        if (!broker_claim(job_id, asset_reference, job->asset_fd,
                          job->manifest_digest, job->model_id,
                          job->terms_digest, job->weight_size,
                          job->weight_sha256)) {
            delete job;
            release_engine_slot();
            return KOTOHA_INVALID_ASSET;
        }
        try {
            job->worker = std::thread([job] { worker_main(job); });
        } catch (...) {
            if (job->asset_fd >= 0) close(job->asset_fd);
            broker_unclaim(asset_reference);
            delete job;
            release_engine_slot();
            return KOTOHA_RESOURCE_EXHAUSTED;
        }
        *out_job = job;
        return KOTOHA_OK;
    } catch (...) {
        if (job != nullptr) {
            if (job->asset_fd >= 0) {
                close(job->asset_fd);
                broker_unclaim(job->asset_reference);
            }
            delete job;
        }
        release_engine_slot();
        return KOTOHA_INTERNAL_ERROR;
    }
}

KOTOHA_API kotoha_status kotoha_submit_audio(
    kotoha_job *job, const kotoha_audio_chunk *chunk) {
    (void)chunk;
    if (job == nullptr) return KOTOHA_INVALID_ARGUMENT;
    return KOTOHA_UNSUPPORTED_CAPABILITY;
}

KOTOHA_API kotoha_status kotoha_finish_input(kotoha_job *job) {
    if (job == nullptr) return KOTOHA_INVALID_ARGUMENT;
    return KOTOHA_OK;
}

KOTOHA_API kotoha_status kotoha_poll_event(
    kotoha_job *job, uint32_t timeout_ms, uint8_t *output,
    uint64_t capacity, uint64_t *required_length) {
    if (job == nullptr || required_length == nullptr) {
        return KOTOHA_INVALID_ARGUMENT;
    }
    if (output == nullptr && capacity != 0) return KOTOHA_INVALID_ARGUMENT;
    *required_length = 0;
    std::unique_lock<std::mutex> api_lock(job->api_mutex);
    std::unique_lock<std::mutex> lock(job->mutex);
    if (job->queue.empty()) {
        const auto deadline =
            std::chrono::steady_clock::now() +
            std::chrono::milliseconds(timeout_ms);
        job->cv_event.wait_until(lock, deadline,
                                 [job] { return !job->queue.empty(); });
    }
    if (job->queue.empty()) return KOTOHA_TIMEOUT;
    const std::string &event = job->queue.front().json;
    *required_length = event.size();
    if (output == nullptr || capacity < event.size()) {
        return KOTOHA_BUFFER_TOO_SMALL;
    }
    std::memcpy(output, event.data(), event.size());
    const bool terminal = job->queue.front().terminal;
    job->queue_bytes -= event.size();
    job->queue.pop_front();
    if (terminal) job->terminal_consumed = true;
    lock.unlock();
    job->cv_space.notify_all();
    return KOTOHA_OK;
}

KOTOHA_API kotoha_status kotoha_cancel(kotoha_job *job) {
    if (job == nullptr) return KOTOHA_INVALID_ARGUMENT;
    job->cancelled.store(true, std::memory_order_release);
    job->cv_event.notify_all();
    job->cv_space.notify_all();
    return KOTOHA_OK;
}

KOTOHA_API kotoha_status kotoha_job_destroy(kotoha_job *job) {
    if (job == nullptr) return KOTOHA_INVALID_ARGUMENT;
    std::unique_lock<std::mutex> api_lock(job->api_mutex, std::try_to_lock);
    if (!api_lock.owns_lock()) return KOTOHA_BUSY;
    {
        std::lock_guard<std::mutex> lock(job->mutex);
        if (!job->cleanup_done || !job->worker_done ||
            !job->terminal_consumed || !job->queue.empty()) {
            return KOTOHA_BUSY;
        }
    }
    if (job->worker.joinable()) job->worker.join();
    kotoha_engine *engine = job->engine;
    const std::string reference = job->asset_reference;
    broker_release_claimed(reference);
    delete job;
    if (engine != nullptr) {
        std::lock_guard<std::mutex> lock(engine->mutex);
        if (engine->active_jobs != 0) --engine->active_jobs;
    }
    return KOTOHA_OK;
}

KOTOHA_API kotoha_status kotoha_engine_destroy(kotoha_engine *engine) {
    if (engine == nullptr) return KOTOHA_INVALID_ARGUMENT;
    {
        std::lock_guard<std::mutex> lock(engine->mutex);
        if (engine->active_jobs != 0) return KOTOHA_BUSY;
    }
    kotoha_runtime *runtime = engine->runtime;
    delete engine;
    if (runtime != nullptr) {
        std::lock_guard<std::mutex> lock(runtime->mutex);
        if (runtime->live_engines != 0) --runtime->live_engines;
    }
    return KOTOHA_OK;
}

KOTOHA_API kotoha_status kotoha_runtime_destroy(kotoha_runtime *runtime) {
    if (runtime == nullptr) return KOTOHA_INVALID_ARGUMENT;
    {
        std::lock_guard<std::mutex> lock(runtime->mutex);
        if (runtime->live_engines != 0) return KOTOHA_BUSY;
    }
    delete runtime;
    return KOTOHA_OK;
}

}  // extern "C"
