#include <jni.h>

#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>

#include "llama-context.h"
#include "llama-model.h"

#include <nlohmann/json.hpp>

#include <cstdint>
#include <exception>
#include <fstream>
#include <limits>
#include <memory>
#include <new>
#include <string>
#include <utility>

namespace {

using json = nlohmann::json;

class ProbeFailure final : public std::exception {
public:
    explicit ProbeFailure(const char * code) : code_(code) {}
    const char * what() const noexcept override { return code_; }

private:
    const char * code_;
};

std::uint64_t current_rss_bytes() {
    std::ifstream statm("/proc/self/statm");
    std::uint64_t total_pages = 0;
    std::uint64_t resident_pages = 0;
    if (!(statm >> total_pages >> resident_pages)) {
        throw ProbeFailure("rss_unavailable");
    }
    (void) total_pages;
    const long page_size = sysconf(_SC_PAGESIZE);
    if (page_size <= 0 ||
        resident_pages > std::numeric_limits<std::uint64_t>::max() /
                             static_cast<std::uint64_t>(page_size)) {
        throw ProbeFailure("rss_unavailable");
    }
    return resident_pages * static_cast<std::uint64_t>(page_size);
}

json memory_breakdown(const llama_context & context) {
    json buffers = json::array();
    std::uint64_t model_bytes = 0;
    std::uint64_t context_bytes = 0;
    std::uint64_t compute_bytes = 0;
    for (const auto & [buffer_type, sizes] : context.memory_breakdown()) {
        const char * name = ggml_backend_buft_name(buffer_type);
        if (name == nullptr || name[0] == '\0') {
            throw ProbeFailure("buffer_type_unavailable");
        }
        model_bytes += sizes.model;
        context_bytes += sizes.context;
        compute_bytes += sizes.compute;
        buffers.push_back({
            {"buffer_type", name},
            {"model_bytes", sizes.model},
            {"context_bytes", sizes.context},
            {"compute_bytes", sizes.compute},
        });
    }
    if (buffers.empty() || model_bytes == 0) {
        throw ProbeFailure("buffer_breakdown_unavailable");
    }
    return {
        {"buffers", std::move(buffers)},
        {"totals", {
            {"model_bytes", model_bytes},
            {"context_bytes", context_bytes},
            {"compute_bytes", compute_bytes},
        }},
    };
}

json measure_pass(const std::string & model_path, std::uint32_t context_tokens,
                  std::uint32_t batch_tokens, bool no_alloc) {
    const std::uint64_t rss_before = current_rss_bytes();
    llama_model_params model_params = llama_model_default_params();
    model_params.n_gpu_layers = 0;
    model_params.no_alloc = no_alloc;
    std::unique_ptr<llama_model, decltype(&llama_model_free)> model(
        llama_model_load_from_file(model_path.c_str(), model_params),
        llama_model_free);
    if (!model) throw ProbeFailure("model_load_failed");
    const std::int32_t model_context_tokens = llama_model_n_ctx_train(model.get());
    if (model_context_tokens < 1 ||
        context_tokens > static_cast<std::uint32_t>(model_context_tokens)) {
        throw ProbeFailure("model_context_too_small");
    }

    llama_context_params context_params = llama_context_default_params();
    context_params.n_ctx = context_tokens;
    context_params.n_batch = batch_tokens;
    context_params.n_ubatch = batch_tokens;
    context_params.n_threads = 4;
    context_params.n_threads_batch = 4;
    context_params.no_perf = true;
    std::unique_ptr<llama_context, decltype(&llama_free)> context(
        llama_init_from_model(model.get(), context_params), llama_free);
    if (!context) throw ProbeFailure("context_create_failed");

    json result = memory_breakdown(*context);
    const std::uint64_t rss_with_context = current_rss_bytes();
    context.reset();
    model.reset();
    const std::uint64_t rss_after_teardown = current_rss_bytes();
    result["rss_bytes"] = {
        {"before", rss_before},
        {"with_context", rss_with_context},
        {"after_teardown", rss_after_teardown},
    };
    return result;
}

void raise_probe_error(JNIEnv * env, const char * code) {
    jclass type = env->FindClass("java/lang/IllegalStateException");
    if (type != nullptr) env->ThrowNew(type, code);
}

}  // namespace

extern "C" JNIEXPORT jstring JNICALL
Java_org_kotoha_app_LocalTranslationRuntimePlugin_nativeResourceMemoryProbe(
    JNIEnv * env, jobject, jint descriptor, jint context_tokens,
    jint batch_tokens) {
    if (descriptor < 0 || context_tokens < 1 || context_tokens > 1024 ||
        batch_tokens < 1 || batch_tokens > context_tokens) {
        raise_probe_error(env, "invalid_arguments");
        return nullptr;
    }
    struct stat weight_stat {};
    const int flags = fcntl(descriptor, F_GETFL);
    if (flags < 0 || (flags & O_ACCMODE) != O_RDONLY ||
        fstat(descriptor, &weight_stat) != 0 || !S_ISREG(weight_stat.st_mode) ||
        weight_stat.st_size <= 0) {
        raise_probe_error(env, "invalid_weight_descriptor");
        return nullptr;
    }

    try {
        const std::string model_path =
            "/proc/self/fd/" + std::to_string(descriptor);
        json actual = measure_pass(
            model_path, static_cast<std::uint32_t>(context_tokens),
            static_cast<std::uint32_t>(batch_tokens), false);
        json estimate = measure_pass(
            model_path, static_cast<std::uint32_t>(context_tokens),
            static_cast<std::uint32_t>(batch_tokens), true);
        json report = {
            {"schema_version", 1},
            {"context_tokens", context_tokens},
            {"batch_tokens", batch_tokens},
            {"actual", {
                {"no_alloc", false},
                {"buffers", actual.at("buffers")},
                {"totals", actual.at("totals")},
            }},
            {"no_alloc_estimate", {
                {"no_alloc", true},
                {"buffers", estimate.at("buffers")},
                {"totals", estimate.at("totals")},
            }},
            {"rss_bytes", {
                {"actual_before", actual.at("rss_bytes").at("before")},
                {"actual_with_context", actual.at("rss_bytes").at("with_context")},
                {"actual_after_teardown", actual.at("rss_bytes").at("after_teardown")},
                {"estimate_before", estimate.at("rss_bytes").at("before")},
                {"estimate_with_context", estimate.at("rss_bytes").at("with_context")},
                {"estimate_after_teardown", estimate.at("rss_bytes").at("after_teardown")},
            }},
        };
        const std::string encoded = report.dump();
        return env->NewStringUTF(encoded.c_str());
    } catch (const ProbeFailure & failure) {
        raise_probe_error(env, failure.what());
    } catch (const std::bad_alloc &) {
        raise_probe_error(env, "allocation_failed");
    } catch (...) {
        raise_probe_error(env, "probe_failed");
    }
    return nullptr;
}
