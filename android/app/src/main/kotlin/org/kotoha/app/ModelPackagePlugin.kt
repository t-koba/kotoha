package org.kotoha.app

import android.app.Activity
import android.content.ContentResolver
import android.content.Intent
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.provider.DocumentsContract
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.PluginRegistry.ActivityResultListener
import java.io.InputStream
import java.util.concurrent.atomic.AtomicReference

/** Read-only use of temporary SAF access and explicit app-private package storage.
 * Channel, Activity and selection lifecycle live here; durable persistence
 * lives in [ModelPackageStore].
 */
class ModelPackagePlugin :
    FlutterPlugin,
    ActivityAware,
    MethodChannel.MethodCallHandler,
    ActivityResultListener {
    private var channel: MethodChannel? = null
    private var binding: ActivityPluginBinding? = null
    private var pendingSelection: SelectRequest? = null
    // One slot shared by all reads, checks and storage operations.
    private var pendingOperation: PendingOperation? = null
    // Only a volatile reference to the current non-persistable SAF selection.
    private var root: Uri? = null
    private val main = Handler(Looper.getMainLooper())
    private val store = ModelPackageStore()

    private class SelectRequest(val code: Int, var result: MethodChannel.Result?)

    private class PendingOperation(val result: MethodChannel.Result) : ModelPackageStore.Operation {
        private enum class Phase { ACTIVE, CANCELLED, COMMITTING }

        private val phase = AtomicReference(Phase.ACTIVE)
        @Volatile override var stream: InputStream? = null
        // Main thread only: the worker and, on cancellation, any pending close.
        var outstanding = 1

        override fun checkActive() = check(!isCancelled()) { "cancelled" }

        override fun isCancelled(): Boolean = phase.get() == Phase.CANCELLED

        // Once commit starts, report its actual outcome. Never hold a lock
        // needed by the main thread across rename or directory sync.
        override fun commit(move: () -> Unit) {
            check(phase.compareAndSet(Phase.ACTIVE, Phase.COMMITTING)) { "cancelled" }
            move()
        }

        fun cancel() = phase.compareAndSet(Phase.ACTIVE, Phase.CANCELLED)
    }

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel = MethodChannel(binding.binaryMessenger, CHANNEL).also {
            it.setMethodCallHandler(this)
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel?.setMethodCallHandler(null)
        channel = null
        detachActivity()
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        this.binding = binding
        binding.addActivityResultListener(this)
    }

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) =
        onAttachedToActivity(binding)

    override fun onDetachedFromActivityForConfigChanges() = detachActivity()

    override fun onDetachedFromActivity() = detachActivity()

    private fun detachActivity() {
        binding?.removeActivityResultListener(this)
        pendingSelection?.let {
            finishSelection(it, error = "detached", preserveLateResult = true)
        }
        cancelOperation("detached")
        root = null
        binding = null
    }

    override fun onActivityResult(
        requestCode: Int,
        resultCode: Int,
        data: Intent?,
    ): Boolean {
        if (SharedActivityRequestCodes.pool.consumeAbandoned(requestCode)) return true
        val request = pendingSelection ?: return false
        if (request.code != requestCode) return false

        val uri = data?.data
        val flags = data?.flags ?: 0
        val valid = resultCode == Activity.RESULT_OK &&
            uri != null &&
            uri.scheme == "content" &&
            DocumentsContract.isTreeUri(uri) &&
            // DocumentsUI also returns write and persistable flags for trees.
            // Only read via the resolver; never persist the grant.
            (flags and Intent.FLAG_GRANT_READ_URI_PERMISSION) != 0
        if (valid) {
            root = uri
            finishSelection(request, value = true)
        } else {
            root = null
            finishSelection(request, value = false)
        }
        return true
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "release" -> {
                pendingSelection?.let {
                    finishSelection(it, error = "released", preserveLateResult = true)
                }
                cancelOperation("released")
                root = null
                result.success(null)
            }
            "selectDirectory" -> selectDirectory(result)
            "readFile" -> readFile(call, result)
            "readSelectedFile" -> readSelectedFile(call, result)
            "verifyFiles" -> verifyFiles(call, result)
            "storePackage", "listStored", "readStoredFile", "deleteStored" -> stored(call, result)
            else -> result.notImplemented()
        }
    }

    private fun selectDirectory(result: MethodChannel.Result) {
        if (pendingSelection != null || pendingOperation != null) {
            result.error("busy", "A model-package operation is already active.", null)
            return
        }
        val activity = binding?.activity
        if (activity == null) {
            result.error("detached", "No active activity.", null)
            return
        }
        val code = SharedActivityRequestCodes.pool.acquire()
        if (code == null) {
            result.error("unavailable", "Activity request codes exhausted.", null)
            return
        }

        // Drop the old tree reference before asking for another temporary grant.
        root = null
        val request = SelectRequest(code, result)
        pendingSelection = request
        try {
            activity.startActivityForResult(
                Intent(Intent.ACTION_OPEN_DOCUMENT_TREE)
                    .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION),
                code,
            )
        } catch (_: Exception) {
            finishSelection(request, error = "picker_failed")
        }
    }

    private class FileReadRequest(
        val root: Uri,
        val resolver: ContentResolver,
        val path: String,
        val maxBytes: Int,
    )

    private fun parseFileReadRequest(
        call: MethodCall,
        result: MethodChannel.Result,
        errorMessage: String,
    ): FileReadRequest? {
        val args = call.arguments as? Map<*, *>
        val path = args?.get("path") as? String ?: ""
        val maxBytes = args?.get("maxBytes") as? Int ?: 0
        val selectedRoot = root
        val activity = binding?.activity
        if (args?.keys != setOf("path", "maxBytes") ||
            selectedRoot == null || activity == null ||
            maxBytes !in 1..ModelPackageStore.MAX_REQUEST_BYTES ||
            !ModelPackageStore.isSafePath(path)
        ) {
            result.error("invalid", errorMessage, null)
            return null
        }
        return FileReadRequest(selectedRoot, activity.contentResolver, path, maxBytes)
    }

    /** Bounded reads from an explicitly selected folder for a user-local import. */
    private fun readSelectedFile(call: MethodCall, result: MethodChannel.Result) {
        val file = parseFileReadRequest(
            call,
            result,
            "Invalid selected model-file read.",
        ) ?: return
        runOperation(result, "read_failed") { operation ->
            store.withSafStream(file.resolver, file.root, file.path, operation) { input ->
                store.boundedBytes(input, file.maxBytes, operation)
            }
        }
    }

    private fun readFile(call: MethodCall, result: MethodChannel.Result) {
        val file = parseFileReadRequest(call, result, "Invalid model-package read.") ?: return
        runOperation(result, "read_failed") { operation ->
            fun read(name: String, limit: Int) =
                store.withSafStream(file.resolver, file.root, name, operation) { input ->
                    store.boundedBytes(input, limit, operation)
                }
            if (file.path == ModelPackageStore.MANIFEST ||
                file.path == ModelPackageStore.SIGNATURE
            ) {
                read(
                    file.path,
                    if (file.path == ModelPackageStore.SIGNATURE) {
                        minOf(file.maxBytes, ModelPackageStore.SIGNATURE_BYTES)
                    } else {
                        file.maxBytes
                    },
                )
            } else {
                // Terms are the only other bytes a SAF review can request.
                val entry = requireNotNull(
                    store.manifestFiles(
                        read(ModelPackageStore.MANIFEST, ModelPackageStore.MAX_REQUEST_BYTES),
                    ).terms[file.path],
                )
                require(entry.size <= file.maxBytes)
                read(file.path, entry.size.toInt()).also {
                    store.checkBytes(it, entry.sha256, entry.size)
                }
            }
        }
    }

    /** Resource policy supplied by the application for one explicit check. */
    private class VerificationPolicy(
        val maxFiles: Int,
        val maxFileBytes: Long,
        val maxTotalBytes: Long,
    )

    private fun integralLong(value: Any?): Long? = when (value) {
        is Int -> value.toLong()
        is Long -> value
        else -> null
    }

    private fun parseVerificationPolicy(args: Map<*, *>): VerificationPolicy? {
        val maxFiles = integralLong(args["maxFiles"]) ?: return null
        val maxFileBytes = integralLong(args["maxFileBytes"]) ?: return null
        val maxTotalBytes = integralLong(args["maxTotalBytes"]) ?: return null
        if (maxFiles !in 1L..Int.MAX_VALUE.toLong() ||
            maxFileBytes <= 0 || maxTotalBytes <= 0
        ) {
            return null
        }
        return VerificationPolicy(maxFiles.toInt(), maxFileBytes, maxTotalBytes)
    }

    /** Metadata-only argument validation; no file bytes cross this boundary. */
    private fun parseDeclarations(
        args: Map<*, *>,
        policy: VerificationPolicy,
        exactKeys: Boolean = false,
    ): List<ModelPackageStore.Declaration>? {
        val entries = args["files"] as? List<*> ?: return null
        if (entries.isEmpty() || entries.size > policy.maxFiles) return null
        val declarations = mutableListOf<ModelPackageStore.Declaration>()
        val paths = mutableSetOf<String>()
        var total = 0L
        var metadataRemaining = ModelPackageStore.MAX_REQUEST_BYTES
        for (item in entries) {
            if (item !is Map<*, *> || (exactKeys && item.keys != DECLARATION_KEYS)) return null
            val path = item["path"] as? String ?: return null
            val size = integralLong(item["sizeBytes"]) ?: return null
            val sha256 = item["sha256"] as? String ?: return null
            if (exactKeys) {
                // These strings alone must fit in the bounded manifest.
                if (path.length > metadataRemaining - 64) return null
                metadataRemaining -= path.length + 64
            }
            if (!ModelPackageStore.isSafePath(path) || size < 1 || size > policy.maxFileBytes ||
                !ModelPackageStore.HEX_SHA256.matches(sha256) || !paths.add(path)) return null
            if (total > policy.maxTotalBytes - size) return null
            total += size
            declarations.add(ModelPackageStore.Declaration(path, size, sha256))
        }
        return declarations
    }

    /**
     * Explicit integrity check: declared files are streamed in place and only
     * a boolean is returned. No bytes, text, or URIs leave this process.
     */
    private fun verifyFiles(call: MethodCall, result: MethodChannel.Result) {
        val selectedRoot = root
        val activity = binding?.activity
        if (activity == null) {
            result.error("detached", "No active activity.", null)
            return
        }
        if (selectedRoot == null) {
            result.error("cancelled", "No model package is selected for this session.", null)
            return
        }
        if (pendingOperation != null || pendingSelection != null) {
            result.error("busy", "A model-package operation is already active.", null)
            return
        }
        val args = call.arguments as? Map<*, *>
        val policy = args?.let(::parseVerificationPolicy)
        val declarations = if (args != null && policy != null) parseDeclarations(args, policy) else null
        if (declarations == null) {
            result.error("invalid", "Invalid model-file declarations or resource policy.", null)
            return
        }
        val resolver = activity.contentResolver
        runOperation(result, "verify_failed") { request ->
            try {
                declarations.all { declaration ->
                    store.withSafStream(resolver, selectedRoot, declaration.path, request) { input ->
                        store.hashCopy(input, null, declaration.size, declaration.size, request) ==
                            declaration.sha256
                    }
                }
            } catch (_: ModelPackageStore.IntegrityMismatch) {
                false
            }
        }
    }

    private fun runOperation(
        result: MethodChannel.Result,
        failure: String,
        operation: (PendingOperation) -> Any?,
    ) {
        if (pendingOperation != null || pendingSelection != null) {
            result.error("busy", "A model-package operation is already active.", null)
            return
        }
        val request = PendingOperation(result)
        pendingOperation = request
        Thread({
            try {
                val value = operation(request)
                main.post { completeOperation(request, value = value) }
            } catch (_: ModelPackageStore.AssetInUse) {
                main.post { completeOperation(request, error = "busy") }
            } catch (_: ModelPackageStore.UnsupportedStoreFormat) {
                main.post { completeOperation(request, error = "unsupported_store_format") }
            } catch (_: Exception) {
                main.post { completeOperation(request, error = failure) }
            }
        }, "kotoha-model-package").start()
    }

    private fun invalid(result: MethodChannel.Result) =
        result.error("invalid", "Invalid model-package storage request.", null)

    // storePackage uses the verifyFiles policy and exact declarations, including
    // terms. listStored returns a digest-ordered page; to continue, pass its last
    // manifestDigest as afterManifestDigest. Read/delete require manifestDigest.
    private fun stored(call: MethodCall, result: MethodChannel.Result) {
        val activity = binding?.activity ?: run {
            result.error("detached", "No active activity.", null)
            return
        }
        val baseDir = activity.noBackupFilesDir
        val args = when (val value = call.arguments) {
            null -> emptyMap<String, Any>()
            is Map<*, *> -> value
            else -> return invalid(result)
        }
        val digest = args["manifestDigest"] as? String
        if (call.method != "listStored" &&
            (digest == null || !ModelPackageStore.HEX_SHA256.matches(digest))
        ) {
            return invalid(result)
        }
        when (call.method) {
            "storePackage" -> {
                val selected = root ?: run {
                    result.error("cancelled", "No model package is selected for this session.", null)
                    return
                }
                val provenance = ModelPackageStore.Provenance.parse(
                    args["provenance"] as? String,
                ) ?: return invalid(result)
                val modelId = args["modelId"] as? String ?: return invalid(result)
                val signature = args["signatureSha256"]
                val signatureSha256 = when (provenance) {
                    ModelPackageStore.Provenance.DEPLOYMENT_SIGNED ->
                        signature as? String ?: return invalid(result)
                    ModelPackageStore.Provenance.USER_LOCAL -> {
                        if (signature != null) return invalid(result)
                        null
                    }
                }
                val terms = args["termsDigest"] as? String ?: return invalid(result)
                val localManifestBytes = args["manifestBytes"] as? ByteArray
                val keysValid = when (provenance) {
                    ModelPackageStore.Provenance.DEPLOYMENT_SIGNED ->
                        args.keys == STORE_KEYS
                    ModelPackageStore.Provenance.USER_LOCAL ->
                        args.keys == LOCAL_STORE_KEYS &&
                            localManifestBytes != null &&
                            localManifestBytes.isNotEmpty() &&
                            localManifestBytes.size <= ModelPackageStore.MAX_REQUEST_BYTES
                }
                if (!keysValid ||
                    modelId.length > ModelPackageStore.MAX_REQUEST_BYTES ||
                    !ModelPackageStore.MODEL_ID.matches(modelId) ||
                    !ModelPackageStore.HEX_SHA256.matches(terms) ||
                    (signatureSha256 != null &&
                        !ModelPackageStore.HEX_SHA256.matches(signatureSha256))
                ) return invalid(result)
                val policy = parseVerificationPolicy(args) ?: return invalid(result)
                val declarations = parseDeclarations(args, policy, exactKeys = true) ?: return invalid(result)
                if (!store.uniqueStoragePaths(declarations)) return invalid(result)
                val metadata = ModelPackageStore.StoredMetadata(
                    requireNotNull(digest), modelId, signatureSha256, terms, provenance,
                )
                val resolver = activity.contentResolver
                runOperation(result, "store_failed") { request ->
                    store.storePackage(
                        baseDir, metadata, declarations, resolver, selected, request,
                        localManifestBytes,
                    )
                    true
                }
            }
            "listStored" -> {
                val after = args["afterManifestDigest"] as? String
                if (args.isNotEmpty() && (args.keys != setOf("afterManifestDigest") ||
                        after == null || !ModelPackageStore.HEX_SHA256.matches(after))) return invalid(result)
                runOperation(result, "list_failed") { request ->
                    store.listPackages(baseDir, after.orEmpty(), request).record()
                }
            }
            "readStoredFile" -> {
                val path = args["path"] as? String ?: return invalid(result)
                val limit = integralLong(args["maxBytes"]) ?: return invalid(result)
                if (args.keys != setOf("manifestDigest", "path", "maxBytes") ||
                    !ModelPackageStore.isSafePath(path) ||
                    limit !in 1L..ModelPackageStore.MAX_REQUEST_BYTES.toLong()
                ) return invalid(result)
                runOperation(result, "read_failed") { request ->
                    store.readStoredFile(baseDir, requireNotNull(digest), path, limit.toInt(), request)
                }
            }
            "deleteStored" -> {
                if (args.keys != setOf("manifestDigest")) return invalid(result)
                runOperation(result, "delete_failed") { request ->
                    store.deletePackage(baseDir, requireNotNull(digest), request)
                }
            }
        }
    }

    private fun completeOperation(
        request: PendingOperation,
        value: Any? = null,
        error: String? = null,
    ) {
        if (pendingOperation !== request) return
        if (--request.outstanding != 0) return
        pendingOperation = null
        if (request.isCancelled()) return
        if (error == null) request.result.success(value)
        else request.result.error(error, "Could not safely access the model package.", null)
    }

    private fun cancelOperation(error: String) {
        val request = pendingOperation ?: return
        if (!request.cancel()) return
        request.stream?.let { stream ->
            // Try to interrupt a blocked provider read without blocking the
            // platform thread. The worker still closes the stream in use().
            request.outstanding++
            Thread({
                try {
                    stream.close()
                } catch (_: Exception) {
                    // Best effort; cancellation already prevents commit.
                } finally {
                    main.post { completeOperation(request) }
                }
            }, "kotoha-model-close").start()
        }
        request.result.error(error, "Model-package operation was cancelled.", null)
    }

    private fun finishSelection(
        request: SelectRequest,
        value: Boolean? = null,
        error: String? = null,
        preserveLateResult: Boolean = false,
    ) {
        if (pendingSelection !== request) return
        pendingSelection = null
        if (preserveLateResult) SharedActivityRequestCodes.pool.abandon(request.code)
        else SharedActivityRequestCodes.pool.release(request.code)
        val reply = request.result
        request.result = null
        if (error == null) reply?.success(value)
        else reply?.error(error, "Could not select a model package.", null)
    }

    companion object {
        private val DECLARATION_KEYS = setOf("path", "sizeBytes", "sha256")
        private val STORE_KEYS = setOf("manifestDigest", "modelId", "signatureSha256", "termsDigest",
            "provenance", "files", "maxFiles", "maxFileBytes", "maxTotalBytes")
        private val LOCAL_STORE_KEYS =
            STORE_KEYS - "signatureSha256" + "manifestBytes"
        private const val CHANNEL = "org.kotoha/model_package"
    }
}
