#include <jni.h>
#include <llama.h>

#include <atomic>
#include <algorithm>
#include <fcntl.h>
#include <cstdint>
#include <memory>
#include <new>
#include <mutex>
#include <string>
#include <unordered_map>
#include <vector>
#include <sys/stat.h>
#include <unistd.h>

namespace {
constexpr int32_t kMaxPromptTokens = 2048;
constexpr int32_t kMaxOutputTokens = 128;
std::once_flag backend_once;
std::mutex jobs_mutex;
std::atomic<jlong> next_asset_reference{1};

// The package store supplies this only after exact manifest/terms/model checks
// and SHA-256 verification of the same read-only inode; Dart sees only the job.
struct NativeJob {
    jlong asset_reference = 0;
    int file_descriptor = -1;
    uint64_t weight_size = 0;
    std::string manifest_digest;
    std::string model_id;
    std::string terms_digest;
    std::string weight_sha256;
    std::atomic_bool cancelled{false};

    ~NativeJob() {
        if (file_descriptor >= 0) close(file_descriptor);
    }
};

std::unordered_map<jlong, std::shared_ptr<NativeJob>> jobs;

bool continue_loading(float, void *user_data) {
    const auto *cancelled = static_cast<const std::atomic_bool *>(user_data);
    return cancelled != nullptr && !cancelled->load(std::memory_order_relaxed);
}

void raise(JNIEnv *env, const char *message) {
    jclass type = env->FindClass("java/lang/IllegalStateException");
    if (type != nullptr) env->ThrowNew(type, message);
}

std::shared_ptr<NativeJob> find_job(jlong id) {
    std::lock_guard<std::mutex> lock(jobs_mutex);
    const auto found = jobs.find(id);
    return found == jobs.end() ? nullptr : found->second;
}

bool read_ascii(JNIEnv *env, jstring value, size_t limit, std::string &output) {
    if (value == nullptr) return false;
    const char *bytes = env->GetStringUTFChars(value, nullptr);
    if (bytes == nullptr) return false;
    const jsize length = env->GetStringUTFLength(value);
    if (length <= 0 || static_cast<size_t>(length) > limit) {
        env->ReleaseStringUTFChars(value, bytes);
        return false;
    }
    output.assign(bytes, static_cast<size_t>(length));
    env->ReleaseStringUTFChars(value, bytes);
    return !env->ExceptionCheck();
}

bool is_sha256(const std::string &value) {
    return value.size() == 64 && std::all_of(value.begin(), value.end(), [](char c) {
        return (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f');
    });
}

bool is_model_id(const std::string &value) {
    return !value.empty() && value.front() >= 'a' && value.front() <= 'z' &&
        std::all_of(value.begin() + 1, value.end(), [](char c) {
            return (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') ||
                c == '.' || c == '_' || c == '-';
        });
}

bool set_tokens(llama_batch_ext *batch, const llama_token *tokens, int32_t count, llama_pos start) {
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

bool append_piece(const llama_vocab *vocab, llama_token token, std::string &output) {
    char piece[256];
    const int32_t count = llama_token_to_piece(vocab, token, piece, sizeof(piece), 0, true);
    if (count < 0) return false;
    output.append(piece, static_cast<size_t>(count));
    return output.size() <= 64 * 1024;
}
}  // namespace

extern "C" JNIEXPORT jbyteArray JNICALL
Java_org_kotoha_app_EvidenceModelRuntimePlugin_nativeTranslate(
    JNIEnv *env, jobject, jlong job_id, jlong asset_reference,
    jbyteArray prompt_bytes, jint max_output_tokens) {
  try {
    const auto job = find_job(job_id);
    if (!job || asset_reference <= 0 || job->asset_reference != asset_reference ||
        job->file_descriptor < 0 || job->weight_size == 0 ||
        !is_sha256(job->manifest_digest) || !is_model_id(job->model_id) ||
        !is_sha256(job->terms_digest) || !is_sha256(job->weight_sha256)) {
        raise(env, "invalid_asset_reference");
        return nullptr;
    }
    const auto cancelled = [&job] {
        return job->cancelled.load(std::memory_order_relaxed);
    };
    if (prompt_bytes == nullptr || max_output_tokens < 1 ||
        max_output_tokens > kMaxOutputTokens) {
        raise(env, "invalid_request");
        return nullptr;
    }

    const jsize prompt_size = env->GetArrayLength(prompt_bytes);
    if (prompt_size <= 0 || prompt_size > 64 * 1024) {
        raise(env, "invalid_prompt");
        return nullptr;
    }
    std::string prompt(static_cast<size_t>(prompt_size), '\0');
    env->GetByteArrayRegion(prompt_bytes, 0, prompt_size,
                            reinterpret_cast<jbyte *>(prompt.data()));
    if (env->ExceptionCheck()) return nullptr;

    if (cancelled()) {
        raise(env, "cancelled");
        return nullptr;
    }
    std::call_once(backend_once, [] { llama_backend_init(); });
    if (cancelled()) {
        raise(env, "cancelled");
        return nullptr;
    }

    struct stat stat_buffer {};
    const int descriptor_flags = fcntl(job->file_descriptor, F_GETFL);
    if (descriptor_flags < 0 || (descriptor_flags & O_ACCMODE) != O_RDONLY ||
        fstat(job->file_descriptor, &stat_buffer) != 0 ||
        !S_ISREG(stat_buffer.st_mode) ||
        stat_buffer.st_size != static_cast<off_t>(job->weight_size)) {
        raise(env, "invalid_asset_reference");
        return nullptr;
    }
    const std::string model_path = "/proc/self/fd/" + std::to_string(job->file_descriptor);
    llama_model_params model_params = llama_model_default_params();
    model_params.n_gpu_layers = 0;
    model_params.progress_callback = continue_loading;
    model_params.progress_callback_user_data = &job->cancelled;
    std::unique_ptr<llama_model, decltype(&llama_model_free)> model(
        llama_model_load_from_file(model_path.c_str(), model_params), llama_model_free);
    if (!model) {
        raise(env, cancelled() ? "cancelled" : "native_load_failed");
        return nullptr;
    }
    if (cancelled()) {
        raise(env, "cancelled");
        return nullptr;
    }

    const llama_vocab *vocab = llama_model_get_vocab(model.get());
    const int32_t needed = -llama_tokenize(vocab, prompt.data(),
        static_cast<int32_t>(prompt.size()), nullptr, 0, true, true);
    if (needed < 1 || needed > kMaxPromptTokens) {
        raise(env, "invalid_prompt");
        return nullptr;
    }
    std::vector<llama_token> tokens(static_cast<size_t>(needed));
    if (llama_tokenize(vocab, prompt.data(), static_cast<int32_t>(prompt.size()),
                       tokens.data(), static_cast<int32_t>(tokens.size()), true, true) < 0) {
        raise(env, "invalid_prompt");
        return nullptr;
    }

    llama_context_params context_params = llama_context_default_params();
    context_params.n_ctx = static_cast<uint32_t>(needed + max_output_tokens);
    context_params.n_batch = static_cast<uint32_t>(needed);
    context_params.no_perf = true;
    std::unique_ptr<llama_context, decltype(&llama_free)> context(
        llama_init_from_model(model.get(), context_params), llama_free);
    if (!context) {
        raise(env, "native_context_failed");
        return nullptr;
    }

    auto sampler_params = llama_sampler_chain_default_params();
    sampler_params.no_perf = true;
    std::unique_ptr<llama_sampler, decltype(&llama_sampler_free)> sampler(
        llama_sampler_chain_init(sampler_params), llama_sampler_free);
    if (!sampler) {
        raise(env, "native_sampler_failed");
        return nullptr;
    }
    llama_sampler_chain_add(sampler.get(), llama_sampler_init_greedy());
    std::unique_ptr<llama_batch_ext, decltype(&llama_batch_ext_free)> batch(
        llama_batch_ext_init(context.get()), llama_batch_ext_free);
    if (!batch) {
        raise(env, "native_batch_failed");
        return nullptr;
    }

    if (!set_tokens(batch.get(), tokens.data(), needed, 0)) {
        raise(env, "native_batch_failed");
        return nullptr;
    }
    int32_t token_count = needed;
    if (llama_model_has_encoder(model.get())) {
        if (llama_process(context.get(), LLAMA_PROCESS_TYPE_ENCODE, batch.get())) {
            raise(env, "native_decode_failed");
            return nullptr;
        }
        llama_token start = llama_model_decoder_start_token(model.get());
        if (start == LLAMA_TOKEN_NULL) start = llama_vocab_bos(vocab);
        if (!set_tokens(batch.get(), &start, 1, 0)) {
            raise(env, "native_batch_failed");
            return nullptr;
        }
        token_count = 1;
    }

    std::string output;
    int32_t position = 0;
    for (int32_t generated = 0; generated < max_output_tokens; ++generated) {
        if (cancelled()) {
            raise(env, "cancelled");
            return nullptr;
        }
        if (llama_process(context.get(), LLAMA_PROCESS_TYPE_DECODE, batch.get())) {
            raise(env, "native_decode_failed");
            return nullptr;
        }
        position += token_count;
        const llama_token token = llama_sampler_sample(sampler.get(), context.get(), -1);
        if (llama_vocab_is_eog(vocab, token)) break;
        if (!append_piece(vocab, token, output)) {
            raise(env, "native_output_failed");
            return nullptr;
        }
        if (!set_tokens(batch.get(), &token, 1, position)) {
            raise(env, "native_batch_failed");
            return nullptr;
        }
        token_count = 1;
    }

    jbyteArray result = env->NewByteArray(static_cast<jsize>(output.size()));
    if (result == nullptr) return nullptr;
    env->SetByteArrayRegion(result, 0, static_cast<jsize>(output.size()),
                            reinterpret_cast<const jbyte *>(output.data()));
    return result;
  } catch (const std::bad_alloc &) {
    raise(env, "native_resource_exhausted");
  } catch (...) {
    raise(env, "native_failure");
  }
  return nullptr;
}

extern "C" JNIEXPORT jlong JNICALL
Java_org_kotoha_app_EvidenceModelRuntimePlugin_nativeBegin(
    JNIEnv *env, jobject, jlong job_id, jint file_descriptor,
    jstring manifest_digest, jstring model_id, jstring terms_digest,
    jlong weight_size, jstring weight_sha256) {
    if (job_id <= 0 || file_descriptor < 0 || weight_size <= 0) return 0;
    try {
        auto job = std::make_shared<NativeJob>();
        if (!read_ascii(env, manifest_digest, 64, job->manifest_digest) ||
            !read_ascii(env, model_id, 128, job->model_id) ||
            !read_ascii(env, terms_digest, 64, job->terms_digest) ||
            !read_ascii(env, weight_sha256, 64, job->weight_sha256) ||
            !is_sha256(job->manifest_digest) || !is_model_id(job->model_id) ||
            !is_sha256(job->terms_digest) || !is_sha256(job->weight_sha256)) {
            return 0;
        }
        struct stat stat_buffer {};
        const int flags = fcntl(file_descriptor, F_GETFL);
        if (flags < 0 || (flags & O_ACCMODE) != O_RDONLY ||
            fstat(file_descriptor, &stat_buffer) != 0 ||
            !S_ISREG(stat_buffer.st_mode) || stat_buffer.st_size != weight_size) {
            return 0;
        }
        job->file_descriptor = fcntl(file_descriptor, F_DUPFD_CLOEXEC, 0);
        if (job->file_descriptor < 0) return 0;
        job->weight_size = static_cast<uint64_t>(weight_size);
        job->asset_reference = next_asset_reference.fetch_add(1, std::memory_order_relaxed);
        if (job->asset_reference <= 0) return 0;
        std::lock_guard<std::mutex> lock(jobs_mutex);
        if (jobs.find(job_id) != jobs.end()) return 0;
        jobs.emplace(job_id, std::move(job));
        const auto found = jobs.find(job_id);
        return found == jobs.end() ? 0 : found->second->asset_reference;
    } catch (const std::bad_alloc &) {
        raise(env, "native_resource_exhausted");
        return 0;
    } catch (...) {
        return 0;
    }
}

extern "C" JNIEXPORT jboolean JNICALL
Java_org_kotoha_app_EvidenceModelRuntimePlugin_nativeEnd(
    JNIEnv *, jobject, jlong job_id, jlong asset_reference) {
    try {
        std::shared_ptr<NativeJob> job;
        {
            std::lock_guard<std::mutex> lock(jobs_mutex);
            const auto found = jobs.find(job_id);
            if (found == jobs.end() || found->second->asset_reference != asset_reference) {
                return JNI_FALSE;
            }
            job = std::move(found->second);
            jobs.erase(found);
        }
        return JNI_TRUE;
    } catch (...) {
        return JNI_FALSE;
    }
}

extern "C" JNIEXPORT jboolean JNICALL
Java_org_kotoha_app_EvidenceModelRuntimePlugin_nativeCancel(JNIEnv *, jobject, jlong job_id) {
    try {
        std::lock_guard<std::mutex> lock(jobs_mutex);
        const auto found = jobs.find(job_id);
        if (found == jobs.end()) return JNI_FALSE;
        found->second->cancelled.store(true, std::memory_order_relaxed);
        return JNI_TRUE;
    } catch (...) {
        return JNI_FALSE;
    }
}
