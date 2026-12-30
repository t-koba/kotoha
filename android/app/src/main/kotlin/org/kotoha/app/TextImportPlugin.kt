package org.kotoha.app

import android.app.Activity
import android.content.ContentResolver
import android.content.Intent
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.provider.OpenableColumns
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.PluginRegistry.ActivityResultListener
import io.flutter.plugin.common.PluginRegistry.NewIntentListener
import java.io.ByteArrayOutputStream
import java.util.Locale

// Typed failures let the Dart restore action report a wrong file type or an
// oversized document without changing the generic, path-free error message.
private class UnsupportedDocumentException : IllegalArgumentException("Unsupported document")
private class DocumentTooLargeException : IllegalArgumentException("Size limit")

private enum class Kind { OPEN_TEXT, OPEN_BACKUP, CREATE_BACKUP }

/** One-shot, read-in-place import. No paths, copies, persisted grants or recovery state. */
class TextImportPlugin : FlutterPlugin, ActivityAware, MethodChannel.MethodCallHandler,
    ActivityResultListener, NewIntentListener {
    private var channel: MethodChannel? = null
    private var binding: ActivityPluginBinding? = null
    private class Request(
        val code: Int,
        val kind: Kind,
        val maxBytes: Int,
        val name: String?,
        val bytes: ByteArray?,
        var result: MethodChannel.Result?,
    ) {
        var reading = false
    }
    private var pending: Request? = null
    private data class SharedTextDelivery(val text: String? = null, val error: String? = null)
    private var sharedTextDelivery: SharedTextDelivery? = null
    private var capturedInitialIntent = false
    private val main = Handler(Looper.getMainLooper())

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel = MethodChannel(binding.binaryMessenger, "org.kotoha/text_import").also {
            it.setMethodCallHandler(this)
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        detachActivity(preserveShare = false)
        channel?.setMethodCallHandler(null)
        channel = null
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        this.binding = binding
        binding.addActivityResultListener(this)
        binding.addOnNewIntentListener(this)
        if (!capturedInitialIntent) {
            capturedInitialIntent = true
            acceptShareIntent(binding.activity.intent)
        }
    }
    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) =
        onAttachedToActivity(binding)
    override fun onDetachedFromActivityForConfigChanges() = detachActivity(preserveShare = true)
    override fun onDetachedFromActivity() = detachActivity(preserveShare = false)

    private fun detachActivity(preserveShare: Boolean) {
        binding?.removeActivityResultListener(this)
        binding?.removeOnNewIntentListener(this)
        binding = null
        pending?.let { finish(it, error = "detached", preserveLateResult = !it.reading) }
        if (!preserveShare) {
            sharedTextDelivery = null
            capturedInitialIntent = false
        }
    }

    override fun onNewIntent(intent: Intent): Boolean {
        acceptShareIntent(intent)
        return false
    }

    private fun acceptShareIntent(intent: Intent?) {
        if (intent?.action != Intent.ACTION_SEND || intent.type != "text/plain") return
        val text = try {
            intent.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString()
        } catch (_: Exception) {
            null
        } ?: return
        if (text.isEmpty()) return
        sharedTextDelivery = if (text.toByteArray(Charsets.UTF_8).size > MAX_SHARED_TEXT_BYTES) {
            SharedTextDelivery(error = "too_large")
        } else {
            SharedTextDelivery(text = text)
        }
        channel?.invokeMethod("sharedTextAvailable", null)
    }

    private fun takeSharedText(result: MethodChannel.Result) {
        val delivery = sharedTextDelivery
        sharedTextDelivery = null
        if (delivery == null) {
            result.success(null)
            return
        }
        val value = hashMapOf<String, Any>()
        delivery.text?.let { value["text"] = it }
        delivery.error?.let { value["error"] = it }
        result.success(value)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "open" -> open(call, result, Kind.OPEN_TEXT)
            "openBackup" -> open(call, result, Kind.OPEN_BACKUP)
            "createBackup" -> create(call, result)
            "takeSharedText" -> takeSharedText(result)
            else -> result.notImplemented()
        }
    }

    private fun open(call: MethodCall, result: MethodChannel.Result, kind: Kind) {
        val maxBytes = try { call.argument<Int>("maxBytes") } catch (_: ClassCastException) { null }
        if (maxBytes == null || maxBytes !in 1..MAX_READ_BYTES) {
            result.error("invalid_limit", "Could not import this document.", null)
            return
        }
        if (pending != null) { result.error("busy", "Import already active.", null); return }
        val activity = binding?.activity
        if (activity == null) { result.error("detached", "No active activity.", null); return }
        // Uniqueness is needed only while a result can still arrive. Completed requests
        // release their code; detached requests remain reserved as late-result tombstones.
        val code = SharedActivityRequestCodes.pool.acquire()
        if (code == null) { result.error("unavailable", "Request codes exhausted.", null); return }
        val request = Request(code, kind, maxBytes, null, null, result)
        pending = request
        try {
            activity.startActivityForResult(Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                addCategory(Intent.CATEGORY_OPENABLE)
                type = "*/*" // Provider MIME mappings for Markdown vary; names are authoritative.
                putExtra(Intent.EXTRA_ALLOW_MULTIPLE, false)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }, code)
        } catch (_: Exception) {
            finish(request, error = "picker_failed")
        }
    }

    private fun create(call: MethodCall, result: MethodChannel.Result) {
        val name = try { call.argument<String>("name") } catch (_: ClassCastException) { null }
        val bytes = try { call.argument<ByteArray>("bytes") } catch (_: ClassCastException) { null }
        if (name.isNullOrEmpty() || bytes == null || bytes.size !in 1..MAX_READ_BYTES) {
            result.error("invalid_limit", "Could not import this document.", null)
            return
        }
        if (pending != null) { result.error("busy", "Import already active.", null); return }
        val activity = binding?.activity
        if (activity == null) { result.error("detached", "No active activity.", null); return }
        // Uniqueness is needed only while a result can still arrive. Completed requests
        // release their code; detached requests remain reserved as late-result tombstones.
        val code = SharedActivityRequestCodes.pool.acquire()
        if (code == null) { result.error("unavailable", "Request codes exhausted.", null); return }
        val request = Request(code, Kind.CREATE_BACKUP, bytes.size, name, bytes, result)
        pending = request
        try {
            activity.startActivityForResult(Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                addCategory(Intent.CATEGORY_OPENABLE)
                type = "application/octet-stream"
                putExtra(Intent.EXTRA_TITLE, name)
                addFlags(Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
            }, code)
        } catch (_: Exception) {
            finish(request, error = "picker_failed")
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (SharedActivityRequestCodes.pool.consumeAbandoned(requestCode)) return true
        val request = pending ?: return false
        if (request.code != requestCode) return false
        if (request.reading) return true
        if (resultCode == Activity.RESULT_CANCELED) { finish(request); return true }
        val uri = data?.data
        val resolver = binding?.activity?.contentResolver
        val requiredFlags = if (request.kind == Kind.CREATE_BACKUP) {
            Intent.FLAG_GRANT_WRITE_URI_PERMISSION
        } else {
            Intent.FLAG_GRANT_READ_URI_PERMISSION
        }
        if (resultCode != Activity.RESULT_OK || uri?.scheme != "content" || resolver == null ||
            data?.clipData?.let { it.itemCount != 1 || it.getItemAt(0).uri != uri } == true ||
            ((data?.flags ?: 0) and requiredFlags) == 0) {
            finish(request, error = "invalid_selection")
            return true
        }
        request.reading = true
        Thread {
            try {
                val document = when (request.kind) {
                    Kind.OPEN_TEXT -> readDocument(resolver, uri, request.maxBytes)
                    Kind.OPEN_BACKUP -> readBackupDocument(resolver, uri, request.maxBytes)
                    Kind.CREATE_BACKUP -> writeBackupDocument(
                        resolver,
                        uri,
                        request.bytes ?: throw IllegalArgumentException("Missing payload"),
                        request.name ?: throw IllegalArgumentException("Missing display name"),
                    )
                }
                main.post { finish(request, document) }
            } catch (_: UnsupportedDocumentException) {
                main.post { finish(request, error = "unsupported_type") }
            } catch (_: DocumentTooLargeException) {
                main.post { finish(request, error = "too_large") }
            } catch (_: Exception) {
                main.post {
                    finish(
                        request,
                        error = if (request.kind == Kind.CREATE_BACKUP) "write_failed" else "read_failed",
                    )
                }
            }
        }.start()
        return true
    }

    private fun finish(
        request: Request,
        document: Map<String, Any>? = null,
        error: String? = null,
        preserveLateResult: Boolean = false,
    ) {
        if (pending !== request) return
        pending = null
        if (preserveLateResult) SharedActivityRequestCodes.pool.abandon(request.code) else SharedActivityRequestCodes.pool.release(request.code)
        val result = request.result
        request.result = null
        if (error == null) result?.success(document)
        else result?.error(error, "Could not import this document.", null)
    }

    companion object {
        // Native ceiling also permits the opt-in direct-reader CI profile.
        private const val MAX_READ_BYTES = 16 * 1024 * 1024
        private const val MAX_SHARED_TEXT_BYTES = 8 * 1024 * 1024
        private const val BUFFER_BYTES = 8192

        private fun queryDisplayName(resolver: ContentResolver, uri: Uri): String {
            return resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
                ?.use { cursor ->
                    val column = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                    if (column < 0 || !cursor.moveToFirst() || cursor.isNull(column)) null
                    else cursor.getString(column)
                } ?: throw IllegalArgumentException("Missing display name")
        }

        private fun readBoundedBytes(
            resolver: ContentResolver,
            uri: Uri,
            maxBytes: Int,
        ): ByteArray {
            require(maxBytes in 1..MAX_READ_BYTES) { "Invalid size limit" }
            return resolver.openInputStream(uri)?.use { stream ->
                val output = ByteArrayOutputStream(minOf(maxBytes, BUFFER_BYTES))
                val buffer = ByteArray(BUFFER_BYTES)
                while (true) {
                    val remaining = maxBytes - output.size()
                    val count = stream.read(buffer, 0, minOf(buffer.size, remaining + 1))
                    if (count < 0) break
                    if (count == 0) {
                        val byte = stream.read()
                        if (byte < 0) break
                        if (remaining <= 0) throw DocumentTooLargeException()
                        output.write(byte)
                    } else {
                        if (count > remaining) throw DocumentTooLargeException()
                        output.write(buffer, 0, count)
                    }
                }
                output.toByteArray()
            } ?: throw IllegalArgumentException("Missing stream")
        }

        @JvmStatic
        @JvmOverloads
        fun readDocument(resolver: ContentResolver, uri: Uri, maxBytes: Int = MAX_READ_BYTES): Map<String, Any> {
            val name = queryDisplayName(resolver, uri)
            if (!listOf(".txt", ".md", ".markdown", ".srt", ".vtt", ".docx", ".odt", ".ods", ".odp", ".html", ".htm", ".epub", ".pptx", ".xlsx", ".pdf", ".json", ".csv", ".tsv", ".xml").any {
                name.lowercase(Locale.ROOT).endsWith(it)
            }) throw UnsupportedDocumentException()
            return mapOf("name" to name, "bytes" to readBoundedBytes(resolver, uri, maxBytes))
        }

        @JvmStatic
        @JvmOverloads
        fun readBackupDocument(
            resolver: ContentResolver,
            uri: Uri,
            maxBytes: Int = MAX_READ_BYTES,
        ): Map<String, Any> {
            // Any display name is accepted; only its presence is required.
            val name = queryDisplayName(resolver, uri)
            return mapOf("name" to name, "bytes" to readBoundedBytes(resolver, uri, maxBytes))
        }

        @JvmStatic
        fun writeBackupDocument(
            resolver: ContentResolver,
            uri: Uri,
            bytes: ByteArray,
            name: String,
        ): Map<String, Any> {
            require(name.isNotEmpty()) { "Missing display name" }
            require(bytes.size in 1..MAX_READ_BYTES) { "Invalid payload size" }
            resolver.openOutputStream(uri, "wt")?.use { stream ->
                stream.write(bytes)
            } ?: throw IllegalArgumentException("Missing stream")
            return mapOf("name" to name)
        }
    }
}
