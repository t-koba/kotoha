#include "kotoha_api.h"
#include "kotoha_runtime_internal.h"

#include <jni.h>

#include <algorithm>
#include <cstdint>
#include <cstring>
#include <new>
#include <string>
#include <vector>

namespace {

void raise(JNIEnv *env, const char *message) {
    jclass type = env->FindClass("java/lang/IllegalStateException");
    if (type != nullptr) env->ThrowNew(type, message);
}

const char *status_message(kotoha_status status) {
    switch (status) {
        case KOTOHA_INVALID_ARGUMENT:
            return "invalid_argument";
        case KOTOHA_UNSUPPORTED_CONTRACT:
            return "unsupported_contract";
        case KOTOHA_UNSUPPORTED_CAPABILITY:
            return "unsupported_capability";
        case KOTOHA_INVALID_ASSET:
            return "invalid_asset_reference";
        case KOTOHA_RESOURCE_EXHAUSTED:
            return "resource_exhausted";
        case KOTOHA_BUSY:
            return "busy";
        case KOTOHA_CANCELLED:
            return "cancelled";
        case KOTOHA_INTERNAL_ERROR:
            return "internal_error";
        case KOTOHA_INVALID_STATE:
            return "invalid_state";
        default:
            return "native_failure";
    }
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

bool read_bytes(JNIEnv *env, jbyteArray value, std::vector<uint8_t> &output) {
    if (value == nullptr) return false;
    const jsize length = env->GetArrayLength(value);
    if (length <= 0) return false;
    output.resize(static_cast<size_t>(length));
    env->GetByteArrayRegion(value, 0, length,
                            reinterpret_cast<jbyte *>(output.data()));
    return !env->ExceptionCheck();
}

jlong handle_of(void *object) {
    return static_cast<jlong>(reinterpret_cast<intptr_t>(object));
}

void *object_of(jlong handle) {
    return reinterpret_cast<void *>(static_cast<intptr_t>(handle));
}

}  // namespace

extern "C" JNIEXPORT jlong JNICALL
Java_org_kotoha_app_LocalTranslationRuntimePlugin_nativeCreateRuntime(
    JNIEnv *env, jobject, jint max_compute_threads, jlong memory_budget_bytes,
    jlong control_message_budget_bytes, jlong event_queue_budget_bytes,
    jlong model_retention_budget_bytes) {
    if (max_compute_threads <= 0 || memory_budget_bytes < 0 ||
        control_message_budget_bytes < 0 || event_queue_budget_bytes < 0 ||
        model_retention_budget_bytes < 0) {
        raise(env, "invalid_argument");
        return 0;
    }
    try {
        kotoha_runtime_config config{};
        config.struct_size = sizeof(config);
        config.max_compute_threads =
            static_cast<uint32_t>(max_compute_threads);
        config.memory_budget_bytes =
            static_cast<uint64_t>(memory_budget_bytes);
        config.control_message_budget_bytes =
            static_cast<uint64_t>(control_message_budget_bytes);
        config.event_queue_budget_bytes =
            static_cast<uint64_t>(event_queue_budget_bytes);
        config.model_retention_budget_bytes =
            static_cast<uint64_t>(model_retention_budget_bytes);
        kotoha_runtime *runtime = nullptr;
        const kotoha_status status = kotoha_runtime_create(&config, &runtime);
        if (status != KOTOHA_OK) {
            raise(env, status_message(status));
            return 0;
        }
        return handle_of(runtime);
    } catch (const std::bad_alloc &) {
        raise(env, "resource_exhausted");
    } catch (...) {
        raise(env, "internal_error");
    }
    return 0;
}

#ifdef KOTOHA_RUNTIME_RESOURCE_PROBE
extern "C" JNIEXPORT jlongArray JNICALL
Java_org_kotoha_app_LocalTranslationRuntimePlugin_nativeResourceLifecycleSnapshot(
    JNIEnv *env, jobject) {
    uint64_t counts[4] = {};
    kotoha_internal::resource_lifecycle_counts(counts);
    jlong values[4] = {
        static_cast<jlong>(counts[0]),
        static_cast<jlong>(counts[1]),
        static_cast<jlong>(counts[2]),
        static_cast<jlong>(counts[3]),
    };
    jlongArray result = env->NewLongArray(4);
    if (result == nullptr) return nullptr;
    env->SetLongArrayRegion(result, 0, 4, values);
    return result;
}
#endif

extern "C" JNIEXPORT jint JNICALL
Java_org_kotoha_app_LocalTranslationRuntimePlugin_nativeDestroyRuntime(
    JNIEnv *, jobject, jlong runtime_handle) {
    if (runtime_handle == 0) return KOTOHA_INVALID_ARGUMENT;
    return kotoha_runtime_destroy(
        static_cast<kotoha_runtime *>(object_of(runtime_handle)));
}

extern "C" JNIEXPORT jlong JNICALL
Java_org_kotoha_app_LocalTranslationRuntimePlugin_nativeCreateEngine(
    JNIEnv *env, jobject, jlong runtime_handle, jbyteArray descriptor_bytes) {
    if (runtime_handle == 0) {
        raise(env, "invalid_argument");
        return 0;
    }
    try {
        std::vector<uint8_t> bytes;
        if (!read_bytes(env, descriptor_bytes, bytes)) {
            raise(env, "invalid_argument");
            return 0;
        }
        kotoha_control_request request{};
        request.struct_size = sizeof(request);
        request.json_utf8 = bytes.data();
        request.json_length = bytes.size();
        kotoha_engine *engine = nullptr;
        const kotoha_status status = kotoha_engine_create(
            static_cast<kotoha_runtime *>(object_of(runtime_handle)),
            &request, &engine);
        if (status != KOTOHA_OK) {
            raise(env, status_message(status));
            return 0;
        }
        return handle_of(engine);
    } catch (const std::bad_alloc &) {
        raise(env, "resource_exhausted");
    } catch (...) {
        raise(env, "internal_error");
    }
    return 0;
}

extern "C" JNIEXPORT jint JNICALL
Java_org_kotoha_app_LocalTranslationRuntimePlugin_nativeDestroyEngine(
    JNIEnv *, jobject, jlong engine_handle) {
    if (engine_handle == 0) return KOTOHA_INVALID_ARGUMENT;
    return kotoha_engine_destroy(
        static_cast<kotoha_engine *>(object_of(engine_handle)));
}

extern "C" JNIEXPORT jboolean JNICALL
Java_org_kotoha_app_LocalTranslationRuntimePlugin_nativeHasResidentModel(
    JNIEnv *, jobject, jlong engine_handle) {
    if (engine_handle == 0) return JNI_FALSE;
    return kotoha_internal::engine_has_resident_model(
               static_cast<kotoha_engine *>(object_of(engine_handle)))
               ? JNI_TRUE
               : JNI_FALSE;
}

extern "C" JNIEXPORT jstring JNICALL
Java_org_kotoha_app_LocalTranslationRuntimePlugin_nativeBegin(
    JNIEnv *env, jobject, jstring job_id, jint file_descriptor,
    jstring manifest_digest, jstring model_id, jstring terms_digest,
    jlong weight_size, jstring weight_sha256) {
    if (file_descriptor < 0 || weight_size <= 0) return nullptr;
    try {
        std::string owner;
        std::string manifest;
        std::string model;
        std::string terms;
        std::string sha256;
        if (!read_ascii(env, job_id, 128, owner) ||
            !read_ascii(env, manifest_digest, 64, manifest) ||
            !read_ascii(env, model_id, 128, model) ||
            !read_ascii(env, terms_digest, 64, terms) ||
            !read_ascii(env, weight_sha256, 64, sha256)) {
            return nullptr;
        }
        const std::string reference = kotoha_internal::broker_register_asset(
            owner, file_descriptor, manifest, model, terms,
            static_cast<uint64_t>(weight_size), sha256);
        if (reference.empty()) return nullptr;
        return env->NewStringUTF(reference.c_str());
    } catch (const std::bad_alloc &) {
        raise(env, "resource_exhausted");
    } catch (...) {
        raise(env, "internal_error");
    }
    return nullptr;
}

extern "C" JNIEXPORT jboolean JNICALL
Java_org_kotoha_app_LocalTranslationRuntimePlugin_nativeEnd(
    JNIEnv *env, jobject, jstring job_id, jstring asset_reference) {
    try {
        std::string owner;
        std::string reference;
        if (!read_ascii(env, job_id, 128, owner) ||
            !read_ascii(env, asset_reference, 64, reference)) {
            return JNI_FALSE;
        }
        return kotoha_internal::broker_release_unclaimed(owner, reference)
                   ? JNI_TRUE
                   : JNI_FALSE;
    } catch (...) {
        return JNI_FALSE;
    }
}

extern "C" JNIEXPORT jlong JNICALL
Java_org_kotoha_app_LocalTranslationRuntimePlugin_nativeSubmit(
    JNIEnv *env, jobject, jlong engine_handle, jbyteArray request_bytes) {
    if (engine_handle == 0) {
        raise(env, "invalid_argument");
        return 0;
    }
    try {
        std::vector<uint8_t> bytes;
        if (!read_bytes(env, request_bytes, bytes)) {
            raise(env, "invalid_argument");
            return 0;
        }
        kotoha_control_request request{};
        request.struct_size = sizeof(request);
        request.json_utf8 = bytes.data();
        request.json_length = bytes.size();
        kotoha_job *job = nullptr;
        const kotoha_status status = kotoha_submit(
            static_cast<kotoha_engine *>(object_of(engine_handle)), &request,
            &job);
        if (status != KOTOHA_OK) {
            raise(env, status_message(status));
            return 0;
        }
        return handle_of(job);
    } catch (const std::bad_alloc &) {
        raise(env, "resource_exhausted");
    } catch (...) {
        raise(env, "internal_error");
    }
    return 0;
}

extern "C" JNIEXPORT jbyteArray JNICALL
Java_org_kotoha_app_LocalTranslationRuntimePlugin_nativePollEvent(
    JNIEnv *env, jobject, jlong job_handle, jint timeout_ms, jint capacity) {
    if (job_handle == 0 || timeout_ms < 0 || capacity < 0) {
        raise(env, "invalid_argument");
        return nullptr;
    }
    try {
        std::vector<uint8_t> buffer(
            capacity > 0 ? static_cast<size_t>(capacity) : 0);
        uint64_t required = 0;
        const kotoha_status status = kotoha_poll_event(
            static_cast<kotoha_job *>(object_of(job_handle)),
            static_cast<uint32_t>(timeout_ms),
            capacity > 0 ? buffer.data() : nullptr,
            static_cast<uint64_t>(std::max(capacity, 0)), &required);
        if (status == KOTOHA_TIMEOUT) return nullptr;
        if (status == KOTOHA_BUFFER_TOO_SMALL) {
            const std::string message =
                "buffer_too_small:" + std::to_string(required);
            raise(env, message.c_str());
            return nullptr;
        }
        if (status != KOTOHA_OK) {
            raise(env, status_message(status));
            return nullptr;
        }
        if (required == 0 || required > buffer.size()) {
            raise(env, "internal_error");
            return nullptr;
        }
        jbyteArray result = env->NewByteArray(static_cast<jsize>(required));
        if (result == nullptr) return nullptr;
        env->SetByteArrayRegion(result, 0, static_cast<jsize>(required),
                                reinterpret_cast<const jbyte *>(buffer.data()));
        return result;
    } catch (const std::bad_alloc &) {
        raise(env, "resource_exhausted");
    } catch (...) {
        raise(env, "internal_error");
    }
    return nullptr;
}

extern "C" JNIEXPORT jboolean JNICALL
Java_org_kotoha_app_LocalTranslationRuntimePlugin_nativeCancel(
    JNIEnv *, jobject, jlong job_handle) {
    if (job_handle == 0) return JNI_FALSE;
    return kotoha_cancel(static_cast<kotoha_job *>(object_of(job_handle))) ==
                   KOTOHA_OK
               ? JNI_TRUE
               : JNI_FALSE;
}

extern "C" JNIEXPORT jint JNICALL
Java_org_kotoha_app_LocalTranslationRuntimePlugin_nativeDestroyJob(
    JNIEnv *, jobject, jlong job_handle) {
    if (job_handle == 0) return KOTOHA_INVALID_ARGUMENT;
    return kotoha_job_destroy(
        static_cast<kotoha_job *>(object_of(job_handle)));
}
