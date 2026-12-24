package org.kotoha.app

import android.content.Context
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.InputStream
import java.nio.ByteBuffer
import java.nio.charset.CodingErrorAction
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import org.json.JSONArray
import org.json.JSONObject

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

internal interface NativeJobActions {
    fun cancel(handle: Long): Boolean
    fun destroy(handle: Long): Int
}

/** Serializes publication, cancellation, destruction and retirement of one job handle. */
internal class NativeJobHandle(private val actions: NativeJobActions) {
    private val lock = Any()
    private val cancelled = AtomicBoolean(false)
    private var handle = 0L
    private var retired = false

    fun isCancelled() = cancelled.get()

    fun requestCancel(): Boolean = synchronized(lock) {
        if (retired) {
            false
        } else {
            cancelled.set(true)
            cancelLocked()
            true
        }
    }

    fun cancelIfRequested() {
        synchronized(lock) {
            if (cancelled.get()) cancelLocked()
        }
    }

    fun publish(newHandle: Long) {
        synchronized(lock) {
            check(handle == 0L && !retired) { "job_handle_already_published" }
            handle = newHandle
            if (cancelled.get()) cancelLocked()
        }
    }

    fun destroyOnce(): Int = synchronized(lock) {
        if (retired) {
            KOTOHA_OK
        } else {
            val current = handle
            check(current != 0L) { "job_handle_not_published" }
            val status = actions.destroy(current)
            if (status == KOTOHA_OK) {
                handle = 0L
                retired = true
            }
            status
        }
    }

    private fun cancelLocked() {
        val current = handle
        if (current == 0L || retired) return
        try {
            actions.cancel(current)
        } catch (_: Exception) {
            // Cooperative cancellation is observed by the worker/poller.
        }
    }

    companion object {
        private const val KOTOHA_OK = 0
    }
}

/** One-job, debug-only runtime caller; native teardown precedes file/store lease release. */
internal class EvidenceModelRuntimePlugin : FlutterPlugin, MethodChannel.MethodCallHandler {
    private val main = Handler(Looper.getMainLooper())
    private val executor = Executors.newSingleThreadExecutor { task ->
        Thread(task, "kotoha-evidence-runtime")
    }
    private val operations = ConcurrentHashMap<Long, RuntimeOperation>()
    private val store = ModelPackageStore()
    private var appContext: Context? = null
    private var channel: MethodChannel? = null

    private inner class RuntimeOperation(val id: Long, val result: MethodChannel.Result) :
        ModelPackageStore.Operation {
        private val job = NativeJobHandle(object : NativeJobActions {
            override fun cancel(handle: Long): Boolean =
                EvidenceRuntimeLibrary.isLoaded &&
                    this@EvidenceModelRuntimePlugin.nativeCancel(handle)

            override fun destroy(handle: Long): Int =
                this@EvidenceModelRuntimePlugin.nativeDestroyJob(handle)
        })
        @Volatile var replied = false
        @Volatile override var stream: InputStream? = null

        fun requestCancel() = job.requestCancel()
        fun cancelIfRequested() = job.cancelIfRequested()
        fun publishJobHandle(handle: Long) = job.publish(handle)
        fun destroyJobOnce() = job.destroyOnce()

        override fun checkActive() = check(!isCancelled()) { "cancelled" }
        override fun isCancelled() = job.isCancelled()
        override fun commit(move: () -> Unit) {
            checkActive()
            move()
        }
    }

    private class ParsedEvent(
        val kind: String,
        val outcome: String? = null,
        val reasonCode: String? = null,
        val resultRefs: List<String> = emptyList(),
        val text: String? = null,
        val resultRef: String? = null,
    )

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        appContext = binding.applicationContext
        channel = MethodChannel(binding.binaryMessenger, CHANNEL).also {
            it.setMethodCallHandler(this)
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel?.setMethodCallHandler(null)
        channel = null
        operations.values.forEach { operation -> operation.requestCancel() }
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
        val sourceText = args["sourceText"] as? String
        val inputSnapshot = args["inputSnapshot"] as? String
        val sourceLanguage = args["sourceLanguage"] as? String
        val targetLanguage = args["targetLanguage"] as? String
        val stopStrings = parseStopStrings(args["stopStrings"])
        val context = appContext
        if (context == null) {
            result.error("detached", "Evidence runtime is detached.", null)
            return
        }
        if ((args.keys != REQUEST_KEYS && args.keys != REQUEST_KEYS_WITH_STOP_STRINGS) ||
            stopStrings == null || id == null || id <= 0 ||
            manifest == null || !ModelPackageStore.HEX_SHA256.matches(manifest) ||
            model == null || !ModelPackageStore.MODEL_ID.matches(model) ||
            terms == null || !ModelPackageStore.HEX_SHA256.matches(terms) ||
            prompt == null || prompt.isEmpty() || prompt.size > MAX_PROMPT_BYTES ||
            sourceText == null || sourceText.contains('\u0000') ||
            sourceText.length > MAX_SOURCE_BYTES ||
            sourceText.toByteArray(Charsets.UTF_8).size > MAX_SOURCE_BYTES ||
            inputSnapshot == null || !HEX_SHA256.matches(inputSnapshot) ||
            sourceLanguage == null || !LANGUAGE_TAG.matches(sourceLanguage) ||
            targetLanguage == null || !LANGUAGE_TAG.matches(targetLanguage)
        ) return invalid(result)
        val promptText = decodeUtf8(prompt) ?: return invalid(result)
        val operation = RuntimeOperation(id, result)
        if (operations.putIfAbsent(id, operation) != null) return invalid(result)
        val promptCopy = prompt.copyOf()
        val sourceCopy = sourceText
        val snapshotCopy = inputSnapshot
        try {
            executor.execute {
                var lease: ModelPackageStore.RuntimeWeightLease? = null
                var runtimeHandle = 0L
                var engineHandle = 0L
                var jobHandle = 0L
                var assetReference: String? = null
                var assetClaimed = false
                var nativeReleased = true
                var terminalConsumed = false
                var failure: String? = null
                var output: String? = null
                val jobId = "job-$id"
                val runId = "run-$id"
                try {
                    operation.checkActive()
                    loadNativeRuntime()
                    operation.checkActive()
                    val opened = store.openRuntimeWeight(
                        context.noBackupFilesDir, manifest, model, terms, operation,
                    )
                    lease = opened
                    operation.checkActive()
                    val reference = nativeBegin(
                        jobId,
                        opened.descriptor.fd,
                        opened.manifestDigest,
                        opened.modelId,
                        opened.termsDigest,
                        opened.weightSize,
                        opened.weightSha256,
                    )
                    checkNotNull(reference) { "invalid_asset_reference" }
                    assetReference = reference
                    nativeReleased = false
                    operation.checkActive()
                    runtimeHandle = nativeCreateRuntime(
                        MAX_COMPUTE_THREADS,
                        MEMORY_BUDGET_BYTES,
                        CONTROL_MESSAGE_BUDGET_BYTES,
                        EVENT_QUEUE_BUDGET_BYTES,
                    )
                    engineHandle = nativeCreateEngine(runtimeHandle, ENGINE_DESCRIPTOR)
                    operation.checkActive()
                    val request = buildRequest(
                        jobId, runId, reference, promptText, sourceCopy,
                        snapshotCopy, sourceLanguage, targetLanguage, stopStrings,
                    )
                    jobHandle = nativeSubmit(engineHandle, request)
                    assetClaimed = true
                    operation.publishJobHandle(jobHandle)
                    var sequence = 0
                    var committedText: String? = null
                    var committedRef: String? = null
                    while (!terminalConsumed) {
                        if (operation.isCancelled()) operation.cancelIfRequested()
                        val bytes = pollEvent(jobHandle) ?: continue
                        val event = try {
                            parseEvent(
                                bytes, jobId, runId, sequence, sourceCopy,
                                snapshotCopy,
                            )
                        } catch (_: Exception) {
                            failure = "native_failure"
                            if (eventKind(bytes) == "job.terminal") {
                                terminalConsumed = true
                            }
                            continue
                        }
                        sequence++
                        when (event.kind) {
                            "segment.committed" -> {
                                committedText = event.text
                                committedRef = event.resultRef
                            }
                            "job.terminal" -> {
                                terminalConsumed = true
                                when (event.outcome) {
                                    "succeeded" -> {
                                        if (committedText == null || committedRef == null ||
                                            committedRef !in event.resultRefs
                                        ) {
                                            failure = "native_failure"
                                        } else {
                                            output = committedText
                                        }
                                    }
                                    "cancelled" -> failure = "cancelled"
                                    "failed" -> failure = safeReasonCode(event.reasonCode)
                                    else -> failure = "native_failure"
                                }
                            }
                            else -> Unit
                        }
                    }
                    if (failure == "cancelled") output = null
                } catch (_: OutOfMemoryError) {
                    failure = if (operation.isCancelled()) "cancelled" else "resource_exhausted"
                } catch (error: IllegalStateException) {
                    failure = mapNativeError(error, operation)
                } catch (_: LinkageError) {
                    failure = if (operation.isCancelled()) "cancelled" else "native_unavailable"
                } catch (_: Exception) {
                    failure = if (operation.isCancelled()) "cancelled" else "native_failure"
                } finally {
                    try {
                        if (jobHandle != 0L) {
                            if (!terminalConsumed && drainTerminal(operation, jobHandle)) {
                                terminalConsumed = true
                            }
                            if (terminalConsumed && destroyJobWhenReady(operation)) {
                                jobHandle = 0L
                                nativeReleased = true
                            } else if (failure == null) {
                                failure = "native_teardown_failed"
                            }
                        }
                        if (!assetClaimed && assetReference != null) {
                            if (nativeEnd(jobId, assetReference)) {
                                assetReference = null
                                nativeReleased = true
                            } else if (failure == null) {
                                failure = "native_teardown_failed"
                            }
                        }
                        if (engineHandle != 0L) {
                            if (nativeDestroyEngine(engineHandle) == KOTOHA_OK) {
                                engineHandle = 0L
                            } else if (failure == null) {
                                failure = "native_teardown_failed"
                            }
                        }
                        if (runtimeHandle != 0L) {
                            if (nativeDestroyRuntime(runtimeHandle) == KOTOHA_OK) {
                                runtimeHandle = 0L
                            } else if (failure == null) {
                                failure = "native_teardown_failed"
                            }
                        }
                    } catch (_: Exception) {
                        if (failure == null) failure = "native_teardown_failed"
                    } finally {
                        try {
                            if (nativeReleased) lease?.close()
                        } catch (_: Exception) {
                            if (failure == null) failure = "native_teardown_failed"
                        }
                        operations.remove(id, operation)
                    }
                }
                if (operation.isCancelled()) failure = "cancelled"
                val value = output
                val error = failure
                main.post {
                    if (operation.replied) return@post
                    operation.replied = true
                    if (error == null && value != null) {
                        operation.result.success(value.toByteArray(Charsets.UTF_8))
                    } else {
                        operation.result.error(
                            error ?: "native_failure",
                            "The local translation job did not complete.",
                            null,
                        )
                    }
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
        result.success(operation.requestCancel())
    }

    private fun buildRequest(
        jobId: String,
        runId: String,
        assetReference: String,
        prompt: String,
        sourceText: String,
        inputSnapshot: String,
        sourceLanguage: String,
        targetLanguage: String,
        stopStrings: List<String>,
    ): ByteArray {
        val request = JSONObject()
        request.put("job_id", jobId)
        request.put("run_id", runId)
        request.put("asset_reference", assetReference)
        request.put("input_snapshot", inputSnapshot)
        request.put("source_text", sourceText)
        request.put("source_language", sourceLanguage)
        request.put("target_language", targetLanguage)
        request.put("prompt", prompt)
        request.put("max_output_tokens", MAX_OUTPUT_TOKENS)
        if (stopStrings.isNotEmpty()) {
            request.put("stop_strings", JSONArray(stopStrings))
        }
        return request.toString().toByteArray(Charsets.UTF_8)
    }

    private fun pollEvent(jobHandle: Long): ByteArray? {
        return try {
            nativePollEvent(jobHandle, POLL_TIMEOUT_MS, INITIAL_EVENT_CAPACITY)
        } catch (error: IllegalStateException) {
            val message = error.message ?: throw error
            if (!message.startsWith(BUFFER_TOO_SMALL_PREFIX)) throw error
            val required = message.removePrefix(BUFFER_TOO_SMALL_PREFIX).toIntOrNull()
                ?: throw error
            check(required in 1..EVENT_QUEUE_BUDGET_BYTES.toInt()) { "invalid_event_size" }
            nativePollEvent(jobHandle, POLL_TIMEOUT_MS, required)
        }
    }

    private fun drainTerminal(operation: RuntimeOperation, jobHandle: Long): Boolean {
        val deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(TEARDOWN_TIMEOUT_SECONDS)
        while (System.nanoTime() < deadline) {
            if (operation.isCancelled()) operation.cancelIfRequested()
            val bytes = try {
                pollEvent(jobHandle)
            } catch (_: Exception) {
                return false
            } ?: continue
            if (eventKind(bytes) == "job.terminal") return true
        }
        return false
    }

    private fun destroyJobWhenReady(operation: RuntimeOperation): Boolean {
        val deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(TEARDOWN_TIMEOUT_SECONDS)
        while (true) {
            val status = try {
                operation.destroyJobOnce()
            } catch (_: Exception) {
                return false
            }
            if (status == KOTOHA_OK) return true
            if (status != KOTOHA_BUSY || System.nanoTime() >= deadline) return false
            Thread.sleep(DESTROY_RETRY_MILLIS)
        }
    }

    private fun parseEvent(
        bytes: ByteArray,
        expectedJobId: String,
        expectedRunId: String,
        expectedSequence: Int,
        expectedSourceText: String,
        expectedInputSnapshot: String,
    ): ParsedEvent {
        val text = decodeUtf8(bytes) ?: throw IllegalStateException("invalid_event")
        val event = JSONObject(text)
        check(event.getString("job_id") == expectedJobId) { "job_mismatch" }
        check(event.getString("run_id") == expectedRunId) { "run_mismatch" }
        check(event.getInt("sequence") == expectedSequence) { "sequence_mismatch" }
        val kind = event.getString("kind")
        val payload = event.getJSONObject("payload")
        return when (kind) {
            "segment.committed" -> {
                check(payload.optString("input_snapshot") == expectedInputSnapshot) {
                    "invalid_snapshot"
                }
                check(payload.getString("source_text") == expectedSourceText) {
                    "source_mismatch"
                }
                val outputs = payload.getJSONArray("outputs")
                check(outputs.length() >= 1) { "missing_outputs" }
                val first = outputs.getJSONObject(0)
                val resultRef = first.getString("result_ref")
                check(SAFE_ID.matches(resultRef)) { "invalid_result_ref" }
                ParsedEvent(
                    kind = kind,
                    text = first.getString("text"),
                    resultRef = resultRef,
                )
            }
            "job.terminal" -> {
                val outcome = payload.getString("outcome")
                val refs = payload.optJSONArray("result_refs") ?: JSONArray()
                val resultRefs = buildList {
                    for (index in 0 until refs.length()) {
                        add(refs.getString(index))
                    }
                }
                ParsedEvent(
                    kind = kind,
                    outcome = outcome,
                    reasonCode = payload.optString("reason_code").takeIf { it.isNotEmpty() },
                    resultRefs = resultRefs,
                )
            }
            else -> ParsedEvent(kind = kind)
        }
    }

    private fun eventKind(bytes: ByteArray): String? {
        val text = decodeUtf8(bytes) ?: return null
        return try {
            JSONObject(text).optString("kind").takeIf { it.isNotEmpty() }
        } catch (_: Exception) {
            if (text.contains("\"kind\":\"job.terminal\"")) "job.terminal" else null
        }
    }

    private fun decodeUtf8(bytes: ByteArray): String? = try {
        Charsets.UTF_8.newDecoder()
            .onMalformedInput(CodingErrorAction.REPORT)
            .onUnmappableCharacter(CodingErrorAction.REPORT)
            .decode(ByteBuffer.wrap(bytes))
            .toString()
    } catch (_: Exception) {
        null
    }

    private fun mapNativeError(error: IllegalStateException, operation: RuntimeOperation): String {
        if (operation.isCancelled()) return "cancelled"
        val message = error.message ?: return "native_failure"
        return NATIVE_ERROR_CODES[message] ?: "native_failure"
    }

    private fun safeReasonCode(value: String?): String {
        if (value != null && value in SAFE_REASON_CODES) return value
        return "native_failure"
    }

    private fun invalid(result: MethodChannel.Result) =
        result.error("invalid", "Invalid evidence translation request.", null)

    private fun integralLong(value: Any?): Long? = when (value) {
        is Int -> value.toLong()
        is Long -> value
        else -> null
    }

    private fun parseStopStrings(value: Any?): List<String>? {
        if (value == null) return emptyList()
        if (value !is List<*>) return null
        val strings = mutableListOf<String>()
        var totalBytes = 0
        for (entry in value) {
            if (entry !is String || entry.isEmpty() || entry.contains('\u0000')) {
                return null
            }
            totalBytes += entry.toByteArray(Charsets.UTF_8).size
            if (totalBytes > MAX_STOP_STRINGS_BYTES) return null
            strings.add(entry)
        }
        return strings
    }

    private fun loadNativeRuntime() = EvidenceRuntimeLibrary.load()

    private external fun nativeCreateRuntime(
        maxComputeThreads: Int,
        memoryBudgetBytes: Long,
        controlMessageBudgetBytes: Long,
        eventQueueBudgetBytes: Long,
    ): Long

    private external fun nativeDestroyRuntime(runtimeHandle: Long): Int

    private external fun nativeCreateEngine(
        runtimeHandle: Long,
        descriptorUtf8: ByteArray,
    ): Long

    private external fun nativeDestroyEngine(engineHandle: Long): Int

    private external fun nativeBegin(
        jobId: String,
        fileDescriptor: Int,
        manifestDigest: String,
        modelId: String,
        termsDigest: String,
        weightSize: Long,
        weightSha256: String,
    ): String?

    private external fun nativeEnd(jobId: String, assetReference: String): Boolean

    private external fun nativeSubmit(
        engineHandle: Long,
        requestUtf8: ByteArray,
    ): Long

    private external fun nativePollEvent(
        jobHandle: Long,
        timeoutMs: Int,
        capacity: Int,
    ): ByteArray?

    private external fun nativeCancel(jobHandle: Long): Boolean

    private external fun nativeDestroyJob(jobHandle: Long): Int

    companion object {
        private const val CHANNEL = "org.kotoha/evidence_runtime"
        private const val MAX_PROMPT_BYTES = 64 * 1024
        private const val MAX_SOURCE_BYTES = 64 * 1024
        private const val MAX_STOP_STRINGS_BYTES = 64 * 1024
        private const val MAX_OUTPUT_TOKENS = 128
        private const val MAX_COMPUTE_THREADS = 1
        // Zero explicitly requests no cap; the pinned llama.cpp backend cannot
        // enforce a nonzero hard memory bound and rejects it at runtime creation.
        private const val MEMORY_BUDGET_BYTES = 0L
        private const val CONTROL_MESSAGE_BUDGET_BYTES = 1024L * 1024
        private const val EVENT_QUEUE_BUDGET_BYTES = 1024L * 1024
        private const val POLL_TIMEOUT_MS = 100
        private const val INITIAL_EVENT_CAPACITY = 4096
        private const val TEARDOWN_TIMEOUT_SECONDS = 10L
        private const val DESTROY_RETRY_MILLIS = 5L
        private const val KOTOHA_OK = 0
        private const val KOTOHA_BUSY = -6
        private const val BUFFER_TOO_SMALL_PREFIX = "buffer_too_small:"
        private val ENGINE_DESCRIPTOR =
            """{"adapter_id":"llama.cpp","required_capabilities":["translation.text"]}"""
                .toByteArray(Charsets.UTF_8)
        private val REQUEST_KEYS = setOf(
            "jobId", "manifestDigest", "modelId", "termsDigest", "promptUtf8",
            "sourceText", "inputSnapshot", "sourceLanguage", "targetLanguage",
        )
        private val REQUEST_KEYS_WITH_STOP_STRINGS = REQUEST_KEYS + "stopStrings"
        private val CANCEL_KEYS = setOf("jobId")
        private val HEX_SHA256 = Regex("^[a-f0-9]{64}$")
        private val SAFE_ID = Regex("^[a-z][a-z0-9._-]*$")
        private val LANGUAGE_TAG = Regex("^[A-Za-z0-9-]{1,128}$")
        private val NATIVE_ERROR_CODES = mapOf(
            "invalid_asset_reference" to "invalid_asset_reference",
            "resource_exhausted" to "resource_exhausted",
            "unsupported_capability" to "unsupported_capability",
            "unsupported_contract" to "unsupported_contract",
            "busy" to "busy",
            "cancelled" to "cancelled",
        )
        private val SAFE_REASON_CODES = setOf(
            "cancelled",
            "invalid_asset_reference",
            "native_load_failed",
            "embedded_nul_rejected",
            "native_context_failed",
            "native_sampler_failed",
            "native_batch_failed",
            "native_decode_failed",
            "native_output_failed",
            "native_resource_exhausted",
            "native_failure",
            "output_truncated",
            "invalid_prompt",
        )
    }
}
