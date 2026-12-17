package org.kotoha.app

import android.content.Context
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.InputStream
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

private object EvidenceRuntimeLibrary {
    @Volatile
    var isLoaded = false
        private set

    @Synchronized
    fun load() {
        if (!isLoaded) {
            System.loadLibrary("kotoha_android_runtime")
            isLoaded = true
        }
    }
}

/** One-job, debug-only bridge; native teardown precedes file/store lease release. */
internal class EvidenceModelRuntimePlugin : FlutterPlugin, MethodChannel.MethodCallHandler {
    private val main = Handler(Looper.getMainLooper())
    private val executor = Executors.newSingleThreadExecutor { task ->
        Thread(task, "kotoha-evidence-runtime")
    }
    private val operations = ConcurrentHashMap<Long, RuntimeOperation>()
    private val store = ModelPackageStore()
    private var appContext: Context? = null
    private var channel: MethodChannel? = null

    private class RuntimeOperation(val id: Long, val result: MethodChannel.Result) :
        ModelPackageStore.Operation {
        val cancelled = AtomicBoolean(false)
        @Volatile var replied = false
        @Volatile override var stream: InputStream? = null

        override fun checkActive() = check(!cancelled.get()) { "cancelled" }
        override fun isCancelled() = cancelled.get()
        override fun commit(move: () -> Unit) {
            checkActive()
            move()
        }
    }

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        appContext = binding.applicationContext
        channel = MethodChannel(binding.binaryMessenger, CHANNEL).also {
            it.setMethodCallHandler(this)
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel?.setMethodCallHandler(null)
        channel = null
        operations.values.forEach { operation ->
            operation.cancelled.set(true)
            if (EvidenceRuntimeLibrary.isLoaded) nativeCancel(operation.id)
        }
        appContext = null
        executor.shutdown()
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "translate" -> startTranslation(call, result)
            "cancel" -> cancelTranslation(call, result)
            else -> result.notImplemented()
        }
    }

    private fun startTranslation(call: MethodCall, result: MethodChannel.Result) {
        val args = call.arguments as? Map<*, *> ?: return invalid(result)
        val id = integralLong(args["jobId"])
        val manifest = args["manifestDigest"] as? String
        val model = args["modelId"] as? String
        val terms = args["termsDigest"] as? String
        val prompt = args["promptUtf8"] as? ByteArray
        val context = appContext
        if (context == null) {
            result.error("detached", "Evidence runtime is detached.", null)
            return
        }
        if (args.keys != REQUEST_KEYS || id == null || id <= 0 ||
            manifest == null || !ModelPackageStore.HEX_SHA256.matches(manifest) ||
            model == null || !ModelPackageStore.MODEL_ID.matches(model) ||
            terms == null || !ModelPackageStore.HEX_SHA256.matches(terms) ||
            prompt == null || prompt.isEmpty() || prompt.size > MAX_PROMPT_BYTES
        ) return invalid(result)
        val operation = RuntimeOperation(id, result)
        if (operations.putIfAbsent(id, operation) != null) return invalid(result)
        val promptCopy = prompt.copyOf()
        try {
            executor.execute {
                var lease: ModelPackageStore.RuntimeWeightLease? = null
                var output: ByteArray? = null
                var failure: String? = null
                try {
                    operation.checkActive()
                    loadNativeRuntime()
                    operation.checkActive()
                    val opened = store.openRuntimeWeight(
                        context.noBackupFilesDir, manifest, model, terms, operation,
                    )
                    lease = opened
                    operation.checkActive()
                    val assetReference = nativeBegin(
                        id,
                        opened.descriptor.fd,
                        opened.manifestDigest,
                        opened.modelId,
                        opened.termsDigest,
                        opened.weightSize,
                        opened.weightSha256,
                    )
                    check(assetReference > 0) { "native asset registration failed" }
                    try {
                        if (operation.isCancelled()) nativeCancel(id)
                        output = nativeTranslate(id, assetReference, promptCopy, MAX_OUTPUT_TOKENS)
                    } finally {
                        check(nativeEnd(id, assetReference)) { "native asset teardown failed" }
                    }
                    operation.checkActive()
                } catch (_: OutOfMemoryError) {
                    failure = if (operation.isCancelled()) "cancelled" else "resource_exhausted"
                } catch (error: IllegalStateException) {
                    failure = when {
                        operation.isCancelled() || error.message == "cancelled" -> "cancelled"
                        error.message == "native_resource_exhausted" -> "resource_exhausted"
                        else -> "native_failure"
                    }
                } catch (_: LinkageError) {
                    failure = if (operation.isCancelled()) "cancelled" else "native_unavailable"
                } catch (_: Exception) {
                    failure = if (operation.isCancelled()) "cancelled" else "native_failure"
                } finally {
                    try {
                        lease?.close()
                    } catch (_: Exception) {
                        if (failure == null) failure = "native_teardown_failed"
                    }
                    operations.remove(id, operation)
                }
                if (operation.isCancelled()) failure = "cancelled"
                val value = output
                val error = failure
                main.post {
                    if (operation.replied) return@post
                    operation.replied = true
                    if (error == null && value != null) operation.result.success(value)
                    else operation.result.error(
                        error ?: "native_failure",
                        "The local translation job did not complete.",
                        null,
                    )
                }
            }
        } catch (_: Exception) {
            operations.remove(id, operation)
            operation.replied = true
            result.error("unavailable", "Evidence runtime is unavailable.", null)
        }
    }

    private fun cancelTranslation(call: MethodCall, result: MethodChannel.Result) {
        val args = call.arguments as? Map<*, *> ?: return invalid(result)
        val id = integralLong(args["jobId"])
        if (args.keys != CANCEL_KEYS || id == null || id <= 0) return invalid(result)
        val operation = operations[id]
        if (operation == null) {
            result.success(false)
            return
        }
        operation.cancelled.set(true)
        if (EvidenceRuntimeLibrary.isLoaded) nativeCancel(id)
        result.success(true)
    }

    private fun invalid(result: MethodChannel.Result) =
        result.error("invalid", "Invalid evidence translation request.", null)

    private fun integralLong(value: Any?): Long? = when (value) {
        is Int -> value.toLong()
        is Long -> value
        else -> null
    }

    private fun loadNativeRuntime() = EvidenceRuntimeLibrary.load()

    private external fun nativeBegin(
        jobId: Long,
        fileDescriptor: Int,
        manifestDigest: String,
        modelId: String,
        termsDigest: String,
        weightSize: Long,
        weightSha256: String,
    ): Long

    private external fun nativeEnd(jobId: Long, assetReference: Long): Boolean

    private external fun nativeTranslate(
        jobId: Long,
        assetReference: Long,
        promptUtf8: ByteArray,
        maxOutputTokens: Int,
    ): ByteArray

    private external fun nativeCancel(jobId: Long): Boolean

    companion object {
        private const val CHANNEL = "org.kotoha/evidence_runtime"
        private const val MAX_PROMPT_BYTES = 64 * 1024
        private const val MAX_OUTPUT_TOKENS = 128
        private val REQUEST_KEYS = setOf(
            "jobId", "manifestDigest", "modelId", "termsDigest", "promptUtf8",
        )
        private val CANCEL_KEYS = setOf("jobId")

    }
}
