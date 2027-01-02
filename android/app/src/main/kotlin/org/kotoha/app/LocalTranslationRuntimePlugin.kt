package org.kotoha.app

import android.app.ActivityManager
import android.content.Context
import android.os.Build
import android.os.Handler
import android.os.PowerManager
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
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicReference
import org.json.JSONArray
import org.json.JSONObject

private object LocalTranslationRuntimeLibrary {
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

/** One-job runtime caller; native teardown precedes file/store lease release. */
internal class LocalTranslationRuntimePlugin : FlutterPlugin, MethodChannel.MethodCallHandler {
    private val main = Handler(Looper.getMainLooper())
    private val operations = ConcurrentHashMap<Long, RuntimeOperation>()
    private val store = ModelPackageStore()
    private var appContext: Context? = null
    private var channel: MethodChannel? = null

    private data class PackageIdentity(
        val manifestDigest: String,
        val modelId: String,
        val termsDigest: String,
        val provenance: ModelPackageStore.Provenance,
        val weightSha256: String,
        val weightSize: Long,
    )

    private class ResidentSession(
        val identity: PackageIdentity,
        val retentionBudgetBytes: Long,
        var lease: ModelPackageStore.RuntimeWeightLease?,
    ) {
        var runtime = 0L
        var engine = 0L
    }

    // The JNI broker is process-wide, including across Flutter engine detach.
    // Job handles/asset claims are short-lived; one exact package session and
    // its verified lease may remain between jobs. Native model retention uses
    // its measured backend-buffer size and the session's configured budget.
    private class NativeOwnership(val jobId: String) {
        var session: ResidentSession? = null
        var jobLease: ModelPackageStore.RuntimeWeightLease? = null
        var job = 0L
        var asset: String? = null
    }

    private inner class RuntimeOperation(val id: Long, val result: MethodChannel.Result) :
        ModelPackageStore.Operation {
        private val job = NativeJobHandle(object : NativeJobActions {
            override fun cancel(handle: Long): Boolean =
                LocalTranslationRuntimeLibrary.isLoaded &&
                    this@LocalTranslationRuntimePlugin.nativeCancel(handle)

            override fun destroy(handle: Long): Int =
                this@LocalTranslationRuntimePlugin.nativeDestroyJob(handle)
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

    private data class SegmentRequest(
        val promptText: String,
        val sourceText: String,
        val inputSnapshot: String,
        val sourceLanguage: String,
        val targetLanguage: String,
    )

    private data class GenerationBudget(
        val maxPromptTokens: Int,
        val minimumOutputTokens: Int,
        val outputTokensPerPromptToken: Int,
    )

    private class ParsedEvent(
        val kind: String,
        val outcome: String? = null,
        val reasonCode: String? = null,
        val resultRefs: List<String> = emptyList(),
        val text: String? = null,
        val resultRef: String? = null,
        val segmentIndex: Int = -1,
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
        enqueueNativeRelease(null)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "isSupported" -> result.success(LocalTranslationRuntimeSupport.currentDevice())
            "resourceObservation" -> readResourceObservation(result)
            "resourceLifecycleSnapshot" -> readResourceLifecycleSnapshot(result)
            "translate" -> startTranslation(call, result)
            "releaseResidentModel" -> enqueueNativeRelease(result)
            "cancel" -> cancelTranslation(call, result)
            else -> result.notImplemented()
        }
    }

    private fun readResourceLifecycleSnapshot(result: MethodChannel.Result) {
        if (!BuildConfig.KOTOHA_RUNTIME_RESOURCE_PROBE) {
            result.notImplemented()
            return
        }
        loadNativeRuntime()
        val counts = nativeResourceLifecycleSnapshot()
        if (counts.size != 4 || counts.any { it < 0 }) {
            result.error("invalid_resource_lifecycle", null, null)
            return
        }
        result.success(
            mapOf(
                "modelsAcquired" to counts[0],
                "modelsReleased" to counts[1],
                "contextsAcquired" to counts[2],
                "contextsReleased" to counts[3],
            ),
        )
    }

    private fun readResourceObservation(result: MethodChannel.Result) {
        val context = appContext
        if (context == null) {
            result.success(unknownResourceObservation())
            return
        }

        val systemLowMemory = try {
            val manager = context.getSystemService(ActivityManager::class.java)
            if (manager == null) null else ActivityManager.MemoryInfo().let { memory ->
                manager.getMemoryInfo(memory)
                memory.lowMemory
            }
        } catch (_: RuntimeException) {
            null
        }
        val powerManager = context.getSystemService(PowerManager::class.java)
        val powerSaveMode = try {
            powerManager?.isPowerSaveMode
        } catch (_: RuntimeException) {
            null
        }
        val thermalStatus = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            try {
                when (powerManager?.currentThermalStatus) {
                    PowerManager.THERMAL_STATUS_NONE -> "nominal"
                    PowerManager.THERMAL_STATUS_LIGHT -> "light"
                    PowerManager.THERMAL_STATUS_MODERATE -> "moderate"
                    PowerManager.THERMAL_STATUS_SEVERE -> "severe"
                    PowerManager.THERMAL_STATUS_CRITICAL -> "critical"
                    PowerManager.THERMAL_STATUS_EMERGENCY -> "emergency"
                    PowerManager.THERMAL_STATUS_SHUTDOWN -> "shutdown"
                    else -> null
                }
            } catch (_: RuntimeException) {
                null
            }
        } else {
            null
        }
        result.success(
            mapOf(
                "systemLowMemory" to systemLowMemory,
                "powerSaveMode" to powerSaveMode,
                "thermalStatus" to thermalStatus,
            ),
        )
    }

    private fun unknownResourceObservation(): Map<String, Any?> = mapOf(
        "systemLowMemory" to null,
        "powerSaveMode" to null,
        "thermalStatus" to null,
    )

    private fun startTranslation(call: MethodCall, result: MethodChannel.Result) {
        if (!LocalTranslationRuntimeSupport.currentDevice()) {
            result.error(
                "unsupported_device",
                "Local translation is unavailable on this device.",
                null,
            )
            return
        }
        val args = call.arguments as? Map<*, *> ?: return invalid(result)
        val id = integralLong(args["jobId"])
        val manifest = args["manifestDigest"] as? String
        val model = args["modelId"] as? String
        val terms = args["termsDigest"] as? String
        val provenance = ModelPackageStore.Provenance.parse(args["provenance"] as? String)
        val modelRetentionBudgetBytes = integralLong(args["modelRetentionBudgetBytes"])
        val generationBudget = parseGenerationBudget(args["generationBudget"])
        val context = appContext
        if (context == null) {
            result.error("detached", "Local translation runtime is detached.", null)
            return
        }
        if (releaseFailed.get() || pendingReleaseRequests.get() != 0) {
            result.error(
                "native_teardown_failed",
                "The local translation model is not available.",
                null,
            )
            return
        }
        if ((args.keys != BATCH_REQUEST_KEYS &&
                args.keys != BATCH_REQUEST_KEYS_WITH_STOP_STRINGS) ||
            generationBudget == null ||
            id == null || id <= 0 ||
            manifest == null || !ModelPackageStore.HEX_SHA256.matches(manifest) ||
            model == null || !ModelPackageStore.MODEL_ID.matches(model) ||
            terms == null || !ModelPackageStore.HEX_SHA256.matches(terms) ||
            provenance == null ||
            modelRetentionBudgetBytes == null || modelRetentionBudgetBytes <= 0
        ) return invalid(result)
        val operation = RuntimeOperation(id, result)
        if (operations.putIfAbsent(id, operation) != null) return invalid(result)
        try {
            runtimeExecutor.execute {
                val resources = NativeOwnership("job-$id")
                val acquired = owner.compareAndSet(null, resources)
                var teardownFailed = false
                var terminalConsumed = false
                var failure: String? = null
                var output: List<ByteArray?>? = null
                val jobId = resources.jobId
                val runId = "run-$id"
                try {
                    operation.checkActive()
                    // Refused queued jobs own no native state and can drop their Dart pins.
                    check(acquired) { "runtime_busy" }
                    // Decode the batch off the platform thread, before opening any model.
                    val segments = checkNotNull(parseSegments(args["segments"])) { "invalid" }
                    val stopStrings = checkNotNull(parseStopStrings(args["stopStrings"])) { "invalid" }
                    operation.checkActive()
                    loadNativeRuntime()
                    operation.checkActive()
                    val opened = openResidentSession(
                        context,
                        manifest,
                        model,
                        terms,
                        checkNotNull(provenance),
                        modelRetentionBudgetBytes,
                        operation,
                        resources,
                    )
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
                    resources.asset = reference
                    operation.checkActive()
                    val request = buildRequest(
                        jobId, runId, reference, segments, stopStrings, generationBudget,
                    )
                    check(request.size <= CONTROL_MESSAGE_BUDGET_BYTES) { "request_too_large" }
                    // Verification can take time. Sample system pressure at
                    // submission, just before native model loading, on this worker.
                    val memory = ActivityManager.MemoryInfo()
                    val manager = checkNotNull(context.getSystemService(ActivityManager::class.java))
                    manager.getMemoryInfo(memory)
                    check(!memory.lowMemory) { "resource_exhausted" }
                    operation.checkActive()
                    val jobHandle = nativeSubmit(checkNotNull(resources.session).engine, request)
                    resources.job = jobHandle
                    resources.asset = null // Ownership transferred to the submitted job.
                    operation.publishJobHandle(jobHandle)
                    var sequence = 0
                    val committed = MutableList<ByteArray?>(segments.size) { null }
                    val committedRefs = mutableSetOf<String>()
                    while (!terminalConsumed) {
                        if (operation.isCancelled()) operation.cancelIfRequested()
                        val bytes = pollEvent(jobHandle) ?: continue
                        val event = try {
                            parseEvent(bytes, jobId, runId, sequence, segments)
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
                                val index = event.segmentIndex
                                val resultRef = event.resultRef
                                val text = event.text
                                if (index !in committed.indices ||
                                    committed[index] != null ||
                                    resultRef == null ||
                                    text == null
                                ) {
                                    failure = "native_failure"
                                } else {
                                    // parseEvent binds each index to one distinct result ref.
                                    committed[index] = text.toByteArray(Charsets.UTF_8)
                                    committedRefs.add(resultRef)
                                }
                            }
                            "job.terminal" -> {
                                terminalConsumed = true
                                val refs = event.resultRefs
                                val refsExact = refs.size == committedRefs.size &&
                                    refs.toSet() == committedRefs
                                val complete = committedRefs.size == segments.size
                                when (event.outcome) {
                                    "succeeded" -> {
                                        if (refsExact && complete) output = committed
                                        else failure = "native_failure"
                                    }
                                    "failed" -> {
                                        if (event.reasonCode == "output_truncated" ||
                                            event.reasonCode == "native_output_failed"
                                        ) {
                                            if (refsExact && !complete) output = committed
                                            else failure = "native_failure"
                                        } else {
                                            failure = safeReasonCode(event.reasonCode)
                                        }
                                    }
                                    "cancelled" -> failure = "cancelled"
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
                    if (acquired) {
                        try {
                            val retainOnSuccess = failure == null && output != null &&
                                !operation.isCancelled()
                            releaseNative(
                                resources,
                                operation,
                                terminalConsumed,
                                retainOnSuccess,
                            )
                            owner.set(null)
                        } catch (_: Throwable) {
                            // Never retry a possibly destroyed handle. Only process exit
                            // can confirm release after the bounded native drain failed.
                            teardownFailed = true
                            releaseFailed.set(true)
                        }
                    }
                    operations.remove(id, operation)
                }
                if (teardownFailed) {
                    failure = "native_teardown_failed"
                } else if (operation.isCancelled()) {
                    failure = "cancelled"
                }
                val value = output
                val error = failure
                main.post {
                    if (operation.replied) return@post
                    operation.replied = true
                    if (error == null && value != null) {
                        operation.result.success(value)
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
            result.error("unavailable", "Local translation runtime is unavailable.", null)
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
        segments: List<SegmentRequest>,
        stopStrings: List<String>,
        generationBudget: GenerationBudget,
    ): ByteArray {
        val request = JSONObject()
        request.put("job_id", jobId)
        request.put("run_id", runId)
        request.put("asset_reference", assetReference)
        val segmentArray = JSONArray()
        for (segment in segments) {
            val item = JSONObject()
            item.put("input_snapshot", segment.inputSnapshot)
            item.put("source_text", segment.sourceText)
            item.put("source_language", segment.sourceLanguage)
            item.put("target_language", segment.targetLanguage)
            item.put("prompt", segment.promptText)
            segmentArray.put(item)
        }
        request.put("segments", segmentArray)
        request.put(
            "generation_budget",
            JSONObject()
                .put("max_prompt_tokens", generationBudget.maxPromptTokens)
                .put("minimum_output_tokens", generationBudget.minimumOutputTokens)
                .put(
                    "output_tokens_per_prompt_token",
                    generationBudget.outputTokensPerPromptToken,
                ),
        )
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

    private fun openResidentSession(
        context: Context,
        manifestDigest: String,
        modelId: String,
        termsDigest: String,
        provenance: ModelPackageStore.Provenance,
        modelRetentionBudgetBytes: Long,
        operation: RuntimeOperation,
        resources: NativeOwnership,
    ): ModelPackageStore.RuntimeWeightLease {
        check(!releaseFailed.get()) { "native_teardown_failed" }
        val opened = try {
            store.openRuntimeWeight(
                context.noBackupFilesDir,
                manifestDigest,
                modelId,
                termsDigest,
                provenance,
                operation,
            )
        } catch (error: Throwable) {
            residentSession.get()?.let { releaseResidentSession(it) }
            if (error is Exception) {
                throw IllegalStateException("invalid_asset_reference", error)
            }
            throw error
        }
        val identity = PackageIdentity(
            opened.manifestDigest,
            opened.modelId,
            opened.termsDigest,
            opened.provenance,
            opened.weightSha256,
            opened.weightSize,
        )
        val current = residentSession.get()
        if (current != null && current.identity == identity &&
            current.retentionBudgetBytes == modelRetentionBudgetBytes) {
            resources.session = current
            resources.jobLease = opened
            return opened
        }

        resources.jobLease = opened
        if (current != null) releaseResidentSession(current)
        val created = ResidentSession(identity, modelRetentionBudgetBytes, opened)
        check(residentSession.compareAndSet(null, created)) {
            "native_teardown_failed"
        }
        resources.session = created
        created.runtime = nativeCreateRuntime(
            MAX_COMPUTE_THREADS,
            MEMORY_BUDGET_BYTES,
            CONTROL_MESSAGE_BUDGET_BYTES,
            EVENT_QUEUE_BUDGET_BYTES,
            modelRetentionBudgetBytes,
        )
        check(created.runtime != 0L) { "native_failure" }
        created.engine = nativeCreateEngine(created.runtime, ENGINE_DESCRIPTOR)
        check(created.engine != 0L) { "native_failure" }
        return opened
    }

    private fun releaseResidentSession(session: ResidentSession) {
        check(!releaseFailed.get()) { "native_teardown_failed" }
        try {
            if (session.engine != 0L) {
                check(nativeDestroyEngine(session.engine) == KOTOHA_OK) {
                    "native_teardown_failed"
                }
                session.engine = 0L
            }
            if (session.runtime != 0L) {
                check(nativeDestroyRuntime(session.runtime) == KOTOHA_OK) {
                    "native_teardown_failed"
                }
                session.runtime = 0L
            }
            session.lease?.close()
            session.lease = null
            check(residentSession.compareAndSet(session, null)) {
                "native_teardown_failed"
            }
        } catch (error: Throwable) {
            releaseFailed.set(true)
            throw IllegalStateException("native_teardown_failed", error)
        }
    }

    private fun enqueueNativeRelease(result: MethodChannel.Result?) {
        pendingReleaseRequests.incrementAndGet()
        try {
            runtimeExecutor.execute {
                var failed = false
                try {
                    check(!releaseFailed.get() && owner.get() == null) {
                        "native_teardown_failed"
                    }
                    residentSession.get()?.let { releaseResidentSession(it) }
                } catch (_: Throwable) {
                    releaseFailed.set(true)
                    failed = true
                } finally {
                    pendingReleaseRequests.decrementAndGet()
                }
                if (result != null) {
                    main.post {
                        if (failed) {
                            result.error(
                                "native_teardown_failed",
                                "The local translation model could not be released.",
                                null,
                            )
                        } else {
                            result.success(null)
                        }
                    }
                }
            }
        } catch (_: Throwable) {
            pendingReleaseRequests.decrementAndGet()
            releaseFailed.set(true)
            result?.error(
                "native_teardown_failed",
                "The local translation model could not be released.",
                null,
            )
        }
    }

    // Stop at the first uncertain release: its parents and package must stay live.
    private fun releaseNative(
        resources: NativeOwnership,
        operation: RuntimeOperation,
        terminal: Boolean,
        retainOnSuccess: Boolean,
    ) {
        check(!releaseFailed.get()) { "native_teardown_failed" }
        if (resources.job != 0L) {
            check(terminal || drainTerminal(operation, resources.job))
            check(destroyJobWhenReady(operation))
            resources.job = 0L
        }
        resources.asset?.let {
            check(nativeEnd(resources.jobId, it))
            resources.asset = null
        }
        val session = resources.session
        val jobLease = resources.jobLease
        if (jobLease != null && jobLease !== session?.lease) {
            jobLease.close()
            resources.jobLease = null
        }
        if (session != null) {
            val keepSession = retainOnSuccess && session.engine != 0L &&
                nativeHasResidentModel(session.engine)
            if (keepSession) {
                check(residentSession.get() === session) { "native_teardown_failed" }
            } else {
                releaseResidentSession(session)
                resources.session = null
                resources.jobLease = null
            }
        } else if (jobLease != null) {
            jobLease.close()
            resources.jobLease = null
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
        expectedSegments: List<SegmentRequest>,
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
                val segmentId = payload.optString("segment_id")
                val index = segmentIndex(segmentId)
                    ?: throw IllegalStateException("invalid_segment")
                val expected = expectedSegments.getOrNull(index)
                    ?: throw IllegalStateException("invalid_segment")
                check("segment-${index + 1}" == segmentId) { "invalid_segment" }
                check(payload.optString("input_snapshot") == expected.inputSnapshot) {
                    "invalid_snapshot"
                }
                check(payload.getString("source_text") == expected.sourceText) {
                    "source_mismatch"
                }
                check(payload.optString("source_language") == expected.sourceLanguage) {
                    "language_mismatch"
                }
                val outputs = payload.getJSONArray("outputs")
                check(outputs.length() >= 1) { "missing_outputs" }
                val first = outputs.getJSONObject(0)
                val resultRef = first.getString("result_ref")
                check(resultRef == "translation-${index + 1}") { "invalid_result_ref" }
                check(first.optString("language") == expected.targetLanguage) {
                    "language_mismatch"
                }
                ParsedEvent(
                    kind = kind,
                    text = first.getString("text"),
                    resultRef = resultRef,
                    segmentIndex = index,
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

    private fun segmentIndex(segmentId: String): Int? {
        val match = SEGMENT_ID.matchEntire(segmentId) ?: return null
        val number = match.groupValues[1].toIntOrNull() ?: return null
        return if (number >= 1) number - 1 else null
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
        return if (message in NATIVE_ERROR_CODES) message else "native_failure"
    }

    private fun safeReasonCode(value: String?): String {
        if (value == "native_resource_exhausted") return "resource_exhausted"
        if (value != null && value in SAFE_REASON_CODES) return value
        return "native_failure"
    }

    private fun invalid(result: MethodChannel.Result) =
        result.error("invalid", "Invalid local translation request.", null)

    private fun integralLong(value: Any?): Long? = when (value) {
        is Int -> value.toLong()
        is Long -> value
        else -> null
    }

    private fun parseGenerationBudget(value: Any?): GenerationBudget? {
        val fields = value as? Map<*, *> ?: return null
        if (fields.keys != GENERATION_BUDGET_KEYS) return null
        fun positiveInt(key: String): Int? {
            val candidate = integralLong(fields[key]) ?: return null
            if (candidate !in 1..Int.MAX_VALUE.toLong()) return null
            return candidate.toInt()
        }
        val maxPromptTokens = positiveInt("max_prompt_tokens") ?: return null
        val minimumOutputTokens = positiveInt("minimum_output_tokens") ?: return null
        val outputTokensPerPromptToken =
            positiveInt("output_tokens_per_prompt_token") ?: return null
        return GenerationBudget(
            maxPromptTokens,
            minimumOutputTokens,
            outputTokensPerPromptToken,
        )
    }

    private fun parseSegments(value: Any?): List<SegmentRequest>? {
        if (value !is List<*> || value.isEmpty()) return null
        // Bound decoding even for callers bypassing Dart. Count a lower bound
        // on JSON bytes here; check the exact serialized size before submit.
        var remaining = CONTROL_MESSAGE_BUDGET_BYTES
        val segments = mutableListOf<SegmentRequest>()
        for (entry in value) {
            if (entry !is Map<*, *> || entry.keys != SEGMENT_KEYS) return null
            val prompt = entry["promptUtf8"] as? ByteArray ?: return null
            val sourceText = entry["sourceText"] as? String ?: return null
            val inputSnapshot = entry["inputSnapshot"] as? String ?: return null
            val sourceLanguage = entry["sourceLanguage"] as? String ?: return null
            val targetLanguage = entry["targetLanguage"] as? String ?: return null
            if (prompt.isEmpty() || prompt.size > MAX_PROMPT_BYTES) return null
            if (sourceText.contains('\u0000') ||
                sourceText.length > MAX_SOURCE_BYTES ||
                sourceText.toByteArray(Charsets.UTF_8).size > MAX_SOURCE_BYTES
            ) return null
            if (!HEX_SHA256.matches(inputSnapshot) ||
                !LANGUAGE_TAG.matches(sourceLanguage) ||
                !LANGUAGE_TAG.matches(targetLanguage)
            ) return null
            remaining -= prompt.size + sourceText.length + inputSnapshot.length +
                sourceLanguage.length + targetLanguage.length
            if (remaining < 0) return null
            val promptText = decodeUtf8(prompt) ?: return null
            segments.add(
                SegmentRequest(
                    promptText = promptText,
                    sourceText = sourceText,
                    inputSnapshot = inputSnapshot,
                    sourceLanguage = sourceLanguage,
                    targetLanguage = targetLanguage,
                ),
            )
        }
        return segments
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

    private fun loadNativeRuntime() = LocalTranslationRuntimeLibrary.load()

    private external fun nativeCreateRuntime(
        maxComputeThreads: Int,
        memoryBudgetBytes: Long,
        controlMessageBudgetBytes: Long,
        eventQueueBudgetBytes: Long,
        modelRetentionBudgetBytes: Long,
    ): Long

    private external fun nativeDestroyRuntime(runtimeHandle: Long): Int

    private external fun nativeCreateEngine(
        runtimeHandle: Long,
        descriptorUtf8: ByteArray,
    ): Long

    private external fun nativeDestroyEngine(engineHandle: Long): Int

    private external fun nativeHasResidentModel(engineHandle: Long): Boolean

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

    // Native lifecycle and memory probes are compiled only for evidence-runtime instrumentation.
    private external fun nativeResourceLifecycleSnapshot(): LongArray

    private external fun nativeResourceMemoryProbePass(
        fileDescriptor: Int,
        contextTokens: Int,
        batchTokens: Int,
        noAlloc: Boolean,
    ): String

    companion object {
        private val runtimeExecutor = Executors.newSingleThreadExecutor { task ->
            Thread(task, "kotoha-local-translation")
        }
        private val owner = AtomicReference<NativeOwnership?>()
        private val residentSession = AtomicReference<ResidentSession?>()
        private val pendingReleaseRequests = AtomicInteger(0)
        private val releaseFailed = AtomicBoolean(false)
        private const val CHANNEL = "org.kotoha/local_translation_runtime"
        private const val MAX_PROMPT_BYTES = 64 * 1024
        private const val MAX_SOURCE_BYTES = 64 * 1024
        private const val MAX_STOP_STRINGS_BYTES = 64 * 1024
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
        private val BATCH_REQUEST_KEYS = setOf(
            "jobId", "manifestDigest", "modelId", "termsDigest", "provenance",
            "modelRetentionBudgetBytes", "generationBudget", "segments",
        )
        private val GENERATION_BUDGET_KEYS = setOf(
            "max_prompt_tokens", "minimum_output_tokens",
            "output_tokens_per_prompt_token",
        )
        private val BATCH_REQUEST_KEYS_WITH_STOP_STRINGS =
            BATCH_REQUEST_KEYS + "stopStrings"
        private val SEGMENT_KEYS = setOf(
            "promptUtf8", "sourceText", "inputSnapshot", "sourceLanguage",
            "targetLanguage",
        )
        private val CANCEL_KEYS = setOf("jobId")
        private val HEX_SHA256 = Regex("^[a-f0-9]{64}$")
        private val SEGMENT_ID = Regex("^segment-([1-9][0-9]*)$")
        private val LANGUAGE_TAG = Regex("^[A-Za-z0-9-]{1,128}$")
        private val NATIVE_ERROR_CODES = setOf(
            "invalid",
            "invalid_asset_reference",
            "resource_exhausted",
            "request_too_large",
            "unsupported_capability",
            "unsupported_contract",
            "busy",
            "cancelled",
            "native_teardown_failed",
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
            "request_too_large",
            "native_failure",
            "output_truncated",
            "invalid_prompt",
        )
    }
}
