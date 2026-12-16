package org.kotoha.app

import android.app.Activity
import android.content.ContentResolver
import android.content.ContentValues
import android.content.Intent
import android.database.sqlite.SQLiteDatabase
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.provider.DocumentsContract
import android.system.ErrnoException
import android.system.Os
import android.system.OsConstants
import android.util.JsonReader
import android.util.JsonToken
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.PluginRegistry.ActivityResultListener
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileOutputStream
import java.io.InputStream
import java.io.InputStreamReader
import java.io.OutputStream
import java.nio.charset.CodingErrorAction
import java.security.DigestInputStream
import java.security.MessageDigest
import java.util.ArrayDeque

/** Temporary read-only SAF access and explicit app-private package storage.
 * No persistable grants, stored provider URIs, consent, or engine authorization.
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

    private class SelectRequest(val code: Int, var result: MethodChannel.Result?)

    private class PendingOperation(val result: MethodChannel.Result) {
        @Volatile var cancelled = false
            private set
        @Volatile var stream: InputStream? = null
        var replied = false
        private var committed = false

        fun checkActive() = check(!cancelled) { "cancelled" }

        // Cancellation and the atomic rename have one ordering, even if the
        // result has not reached the main thread yet.
        @Synchronized fun commit(move: () -> Unit) {
            checkActive()
            move()
            committed = true
        }

        @Synchronized fun cancel(): Boolean {
            if (committed) return false
            cancelled = true
            return true
        }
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
            (flags and Intent.FLAG_GRANT_READ_URI_PERMISSION) != 0 &&
            (flags and Intent.FLAG_GRANT_WRITE_URI_PERMISSION) == 0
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

    private fun readFile(call: MethodCall, result: MethodChannel.Result) {
        val args = call.arguments as? Map<*, *>
        val path = args?.get("path") as? String ?: ""
        val maxBytes = args?.get("maxBytes") as? Int ?: 0
        val selectedRoot = root
        val activity = binding?.activity
        if (selectedRoot == null || activity == null ||
            maxBytes !in 1..MAX_REQUEST_BYTES || !isSafePath(path)) {
            result.error("invalid", "Invalid model-package read.", null)
            return
        }
        val resolver = activity.contentResolver
        runOperation(result, "read_failed") { request ->
            fun read(name: String, limit: Int) =
                withSafStream(resolver, selectedRoot, name, request) { input ->
                    boundedBytes(input, limit, request)
                }
            if (path == MANIFEST || path == SIGNATURE) {
                read(path, if (path == SIGNATURE) minOf(maxBytes, SIGNATURE_BYTES) else maxBytes)
            } else {
                // Terms are the only other bytes a SAF review can request.
                val file = requireNotNull(manifestFiles(read(MANIFEST, MAX_REQUEST_BYTES)).terms[path])
                require(file.size <= maxBytes)
                read(path, file.size.toInt()).also { checkBytes(it, file.sha256, file.size) }
            }
        }
    }

    private data class Declaration(
        val path: String, val size: Long, val sha256: String,
        // Standalone verifyFiles declarations have no manifest role.
        val manifestRole: String? = null,
    )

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

    /** Declared length differs from the stream: reported as success(false). */
    private class IntegrityMismatch : IllegalArgumentException("integrity mismatch")

    /** Metadata-only argument validation; no file bytes cross this boundary. */
    private fun parseDeclarations(
        args: Map<*, *>,
        policy: VerificationPolicy,
        exactKeys: Boolean = false,
    ): List<Declaration>? {
        val entries = args["files"] as? List<*> ?: return null
        if (entries.isEmpty() || entries.size > policy.maxFiles) return null
        val declarations = mutableListOf<Declaration>()
        val paths = mutableSetOf<String>()
        var total = 0L
        var metadataRemaining = MAX_REQUEST_BYTES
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
            if (!isSafePath(path) || size < 1 || size > policy.maxFileBytes ||
                !HEX_SHA256.matches(sha256) || !paths.add(path)) return null
            if (total > policy.maxTotalBytes - size) return null
            total += size
            declarations.add(Declaration(path, size, sha256))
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
                    withSafStream(resolver, selectedRoot, declaration.path, request) { input ->
                        hashCopy(input, null, declaration.size, declaration.size, request) ==
                            declaration.sha256
                    }
                }
            } catch (_: IntegrityMismatch) {
                false
            }
        }
    }

    private fun <T> withSafStream(
        resolver: ContentResolver,
        tree: Uri,
        path: String,
        request: PendingOperation,
        operation: (InputStream) -> T,
    ): T {
        val document = resolveDocument(resolver, tree, path) { request.cancelled }
        request.checkActive()
        val stream = requireNotNull(resolver.openInputStream(document))
        request.stream = stream
        try {
            return stream.use {
                request.checkActive()
                operation(it)
            }
        } finally {
            request.stream = null
        }
    }

    private fun transfer(
        input: InputStream,
        limit: Long,
        request: PendingOperation,
        consume: (ByteArray, Int) -> Unit,
    ): Long {
        val buffer = ByteArray(BUFFER_BYTES)
        var total = 0L
        while (true) {
            request.checkActive()
            val remaining = limit - total
            // Read at most one sentinel byte beyond the limit, without overflow.
            val wanted = if (remaining >= buffer.size) buffer.size else remaining.toInt() + 1
            var count = input.read(buffer, 0, wanted)
            if (count == 0) {
                request.checkActive()
                val single = input.read()
                if (single < 0) break
                buffer[0] = single.toByte()
                count = 1
            }
            if (count < 0) break
            if (count > remaining) throw IntegrityMismatch()
            request.checkActive()
            consume(buffer, count)
            total += count
        }
        return total
    }

    private fun boundedBytes(input: InputStream, limit: Int, request: PendingOperation): ByteArray {
        val output = ByteArrayOutputStream(minOf(limit, BUFFER_BYTES))
        transfer(input, limit.toLong(), request) { buffer, count -> output.write(buffer, 0, count) }
        return output.toByteArray()
    }

    private fun hashCopy(
        input: InputStream,
        output: OutputStream?,
        limit: Long,
        exactSize: Long?,
        request: PendingOperation,
    ): String {
        val digest = MessageDigest.getInstance("SHA-256")
        val size = transfer(input, limit, request) { buffer, count ->
            digest.update(buffer, 0, count)
            output?.write(buffer, 0, count)
        }
        if (exactSize != null && size != exactSize) throw IntegrityMismatch()
        return hex(digest.digest())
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
            } catch (_: Exception) {
                main.post { completeOperation(request, error = failure) }
            }
        }, "kotoha-model-package").start()
    }

    private data class StoredPage(
        val rows: List<Map<String, String>>,
        val hasMore: Boolean,
    ) {
        fun record(): Map<String, Any> = mapOf("items" to rows, "hasMore" to hasMore)
    }

    private data class StoredMetadata(
        val manifestDigest: String,
        val modelId: String,
        val signatureSha256: String,
        val termsDigest: String,
    ) {
        fun record() = mapOf(
            "manifestDigest" to manifestDigest,
            "modelId" to modelId,
            "signatureSha256" to signatureSha256,
            "termsDigest" to termsDigest,
        )

        fun encode() = "$modelId\n$signatureSha256\n$termsDigest"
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
        val args = when (val value = call.arguments) {
            null -> emptyMap<String, Any>()
            is Map<*, *> -> value
            else -> return invalid(result)
        }
        val digest = args["manifestDigest"] as? String
        if (call.method != "listStored" && (digest == null || !HEX_SHA256.matches(digest))) {
            return invalid(result)
        }
        when (call.method) {
            "storePackage" -> {
                val selected = root ?: run {
                    result.error("cancelled", "No model package is selected for this session.", null)
                    return
                }
                val modelId = args["modelId"] as? String ?: return invalid(result)
                val signature = args["signatureSha256"] as? String ?: return invalid(result)
                val terms = args["termsDigest"] as? String ?: return invalid(result)
                if (args.keys != STORE_KEYS || modelId.length > MAX_REQUEST_BYTES ||
                    !MODEL_ID.matches(modelId) || !HEX_SHA256.matches(signature) || !HEX_SHA256.matches(terms)
                ) return invalid(result)
                val policy = parseVerificationPolicy(args) ?: return invalid(result)
                val declarations = parseDeclarations(args, policy, exactKeys = true) ?: return invalid(result)
                if (!uniqueStoragePaths(declarations)) return invalid(result)
                val metadata = StoredMetadata(requireNotNull(digest), modelId, signature, terms)
                val resolver = activity.contentResolver
                runStorage(result, "store_failed", activity) { directory, database, request ->
                    store(directory, database, metadata, declarations, resolver, selected, request)
                    true
                }
            }
            "listStored" -> {
                val after = args["afterManifestDigest"] as? String
                if (args.isNotEmpty() && (args.keys != setOf("afterManifestDigest") ||
                        after == null || !HEX_SHA256.matches(after))) return invalid(result)
                runStorage(result, "list_failed", activity) { directory, database, request ->
                    list(database, after.orEmpty(), request).record()
                }
            }
            "readStoredFile" -> {
                val path = args["path"] as? String ?: return invalid(result)
                val limit = integralLong(args["maxBytes"]) ?: return invalid(result)
                if (args.keys != setOf("manifestDigest", "path", "maxBytes") ||
                    !isSafePath(path) || limit !in 1L..MAX_REQUEST_BYTES.toLong()
                ) return invalid(result)
                runStorage(result, "read_failed", activity) { directory, _, request ->
                    readStored(File(directory, requireNotNull(digest)), path, limit.toInt(), request)
                }
            }
            "deleteStored" -> {
                if (args.keys != setOf("manifestDigest")) return invalid(result)
                runStorage(result, "delete_failed", activity) { directory, database, request ->
                    delete(directory, database, requireNotNull(digest), request)
                }
            }
        }
    }

    private fun runStorage(
        result: MethodChannel.Result,
        failure: String,
        activity: Activity,
        action: (File, SQLiteDatabase, PendingOperation) -> Any?,
    ) = runOperation(result, failure) { request ->
        synchronized(STORAGE_LOCK) {
            // Reconcile the durable filesystem/index journal before every read
            // or mutation; normal listing then uses only the SQLite index.
            request.checkActive()
            val directory = prepareDirectory(File(activity.noBackupFilesDir, STORE_DIRECTORY))
            val database = openIndex(directory, request)
            try {
                recoverIndexOperation(directory, database, request)
                removeAbandoned(File(directory, STAGING))
                removeAbandoned(File(directory, TOMBSTONE))
                val journalTemp = File(directory, JOURNAL_TEMP)
                if (mode(journalTemp) != null) check(journalTemp.delete())
                request.checkActive()
                action(directory, database, request)
            } finally {
                database.close()
            }
        }
    }

    private fun prepareDirectory(directory: File): File {
        check(isDirectory(directory) || directory.mkdir())
        check(isDirectory(directory))
        return directory
    }

    private fun openIndex(directory: File, request: PendingOperation): SQLiteDatabase {
        val file = File(directory, INDEX_DATABASE)
        if (mode(file) != null) check(isRegularFile(file))
        val database = SQLiteDatabase.openOrCreateDatabase(file, null)
        try {
            initializeIndex(directory, database, request)
            return database
        } catch (error: Exception) {
            database.close()
            throw error
        }
    }

    private fun initializeIndex(
        directory: File,
        database: SQLiteDatabase,
        request: PendingOperation,
    ) {
        when (database.version) {
            INDEX_SCHEMA_VERSION -> return
            0 -> Unit
            else -> throw IllegalStateException("Unsupported package index version")
        }
        database.beginTransaction()
        try {
            database.execSQL(
                "CREATE TABLE IF NOT EXISTS $INDEX_TABLE (" +
                    "manifest_digest TEXT PRIMARY KEY NOT NULL, " +
                    "model_id TEXT NOT NULL, " +
                    "signature_sha256 TEXT NOT NULL, " +
                    "terms_digest TEXT NOT NULL)",
            )
            // One-time migration for packages written before the index existed.
            // Normal page reads never enumerate the package directory.
            val names = checkNotNull(directory.list())
            for (name in names) {
                request.checkActive()
                if (!HEX_SHA256.matches(name)) continue
                val target = File(directory, name)
                check(isDirectory(target))
                insertIndexRow(database, readMetadata(target, request))
            }
            database.version = INDEX_SCHEMA_VERSION
            database.setTransactionSuccessful()
        } finally {
            database.endTransaction()
        }
    }

    private fun recoverIndexOperation(
        directory: File,
        database: SQLiteDatabase,
        request: PendingOperation,
    ) {
        val journal = File(directory, JOURNAL)
        if (mode(journal) == null) return
        check(mode(journal)?.let(OsConstants::S_ISREG) == true)
        val text = readBounded(journal, JOURNAL_BYTES, request).toString(Charsets.UTF_8)
        val firstBreak = text.indexOf('\n')
        val secondBreak = text.indexOf('\n', firstBreak + 1)
        require(firstBreak > 0 && secondBreak == text.lastIndex &&
            text.indexOf('\n', secondBreak + 1) < 0)
        val operation = text.substring(0, firstBreak)
        val digest = text.substring(firstBreak + 1, secondBreak)
        require(HEX_SHA256.matches(digest))
        val target = File(directory, digest)
        val tombstone = File(directory, TOMBSTONE)
        when (operation) {
            JOURNAL_STORE -> {
                if (mode(target) == null) {
                    deleteIndexRow(database, digest)
                } else {
                    check(isDirectory(target))
                    insertIndexRow(database, readMetadata(target, request))
                }
            }
            JOURNAL_DELETE -> {
                val targetExists = mode(target) != null
                val tombstoneExists = mode(tombstone) != null
                require(!(targetExists && tombstoneExists))
                when {
                    tombstoneExists -> {
                        check(isDirectory(tombstone))
                        deleteIndexRow(database, digest)
                        removeAbandoned(tombstone)
                        syncDirectory(directory)
                    }
                    targetExists -> {
                        check(isDirectory(target))
                        insertIndexRow(database, readMetadata(target, request))
                    }
                    else -> deleteIndexRow(database, digest)
                }
            }
            else -> throw IllegalArgumentException("Invalid package journal")
        }
        check(journal.delete())
        syncDirectory(directory)
    }

    private fun writeJournal(
        directory: File,
        operation: String,
        digest: String,
        request: PendingOperation,
    ) {
        require(operation == JOURNAL_STORE || operation == JOURNAL_DELETE)
        require(HEX_SHA256.matches(digest))
        val temp = File(directory, JOURNAL_TEMP)
        val journal = File(directory, JOURNAL)
        check(mode(temp) == null && mode(journal) == null)
        request.checkActive()
        check(temp.createNewFile())
        temp.writeText("$operation\n$digest\n")
        syncFile(temp)
        request.checkActive()
        Os.rename(temp.path, journal.path)
        syncDirectory(directory)
        request.checkActive()
    }

    private fun finishJournal(directory: File) {
        val journal = File(directory, JOURNAL)
        check(mode(journal)?.let(OsConstants::S_ISREG) == true && journal.delete())
        syncDirectory(directory)
    }

    private fun insertIndexRow(database: SQLiteDatabase, metadata: StoredMetadata) {
        val values = ContentValues().apply {
            put("manifest_digest", metadata.manifestDigest)
            put("model_id", metadata.modelId)
            put("signature_sha256", metadata.signatureSha256)
            put("terms_digest", metadata.termsDigest)
        }
        check(
            database.insertWithOnConflict(
                INDEX_TABLE,
                null,
                values,
                SQLiteDatabase.CONFLICT_REPLACE,
            ) >= 0,
        )
    }

    private fun deleteIndexRow(database: SQLiteDatabase, digest: String) {
        database.delete(INDEX_TABLE, "manifest_digest = ?", arrayOf(digest))
    }

    private class PathNode(val name: String, val file: Boolean) {
        val children = mutableMapOf<String, PathNode>()
    }

    private fun uniqueStoragePaths(files: List<Declaration>): Boolean {
        val tree = PathNode("", false)
        for (path in sequenceOf(MANIFEST, SIGNATURE) + files.asSequence().map { it.path }) {
            if (path.any { it.code > 0x7e }) return false // Package paths are ASCII by format.
            var node = tree
            val parts = path.split('/')
            for ((index, part) in parts.withIndex()) {
                val leaf = index == parts.lastIndex
                val key = part.lowercase()
                val existing = node.children[key]
                if (existing != null && (leaf || existing.file || existing.name != part)) return false
                node = existing ?: PathNode(part, leaf).also { node.children[key] = it }
            }
        }
        return true
    }

    private data class ManifestFiles(
        val modelId: String,
        val declarations: Map<String, Declaration>,
        val terms: Map<String, Declaration>,
    )

    // Parse the storage bindings from the exact manifest bytes. Publisher trust,
    // the rest of schema validation and consent remain the reviewer's responsibility.
    // A single leading UTF-8 BOM is stripped before JSON parsing, matching Dart's
    // utf8.decode; the raw bytes (including any BOM) stay the digest identity.
    private fun manifestFiles(bytes: ByteArray): ManifestFiles {
        val content = if (bytes.size >= 3 && bytes[0] == 0xEF.toByte() &&
            bytes[1] == 0xBB.toByte() && bytes[2] == 0xBF.toByte()
        ) bytes.copyOfRange(3, bytes.size) else bytes
        val utf8 = Charsets.UTF_8.newDecoder().onMalformedInput(CodingErrorAction.REPORT)
        val manifest = JsonReader(InputStreamReader(ByteArrayInputStream(content), utf8)).use {
            val value = it.value() as? Map<*, *> ?: throw IllegalArgumentException()
            require(it.peek() == JsonToken.END_DOCUMENT)
            value
        }
        val id = manifest["id"] as? String ?: throw IllegalArgumentException()
        require(MODEL_ID.matches(id))
        val declarations = mutableMapOf<String, Declaration>()
        var total = 0L
        for (value in manifest.array("files")) {
            val entry = value as? Map<*, *> ?: throw IllegalArgumentException()
            require(entry.keys == setOf("path", "role", "size_bytes", "sha256"))
            val path = entry["path"] as? String ?: throw IllegalArgumentException()
            val role = entry["role"] as? String ?: throw IllegalArgumentException()
            val size = entry["size_bytes"] as? Long ?: throw IllegalArgumentException()
            val sha = entry["sha256"] as? String ?: throw IllegalArgumentException()
            require(isSafePath(path) && role in FILE_ROLES && size > 0 && HEX_SHA256.matches(sha))
            require(total <= Long.MAX_VALUE - size)
            total += size
            require(declarations.put(path, Declaration(path, size, sha, role)) == null)
        }
        require(declarations.isNotEmpty() && uniqueStoragePaths(declarations.values.toList()))
        require((manifest["resources"] as? Map<*, *>)?.get("storage_bytes") == total)
        val terms = mutableMapOf<String, Declaration>()
        for (value in manifest.array("terms")) {
            val entry = value as? Map<*, *> ?: throw IllegalArgumentException()
            val path = entry["text_file"] as? String ?: throw IllegalArgumentException()
            val file = requireNotNull(declarations[path])
            require(file.manifestRole == "terms" && entry["text_sha256"] == file.sha256)
            terms[path] = file
        }
        val termRoleCount = declarations.values.count { it.manifestRole == "terms" }
        require(terms.isNotEmpty() && terms.size == termRoleCount)
        return ManifestFiles(id, declarations, terms)
    }

    private fun Map<*, *>.array(key: String) = this[key] as? List<*> ?: throw IllegalArgumentException()

    private fun JsonReader.value(depth: Int = 0): Any? = when (peek()) {
        JsonToken.BEGIN_OBJECT -> {
            require(depth < MANIFEST_CONTAINER_DEPTH)
            beginObject()
            val members = mutableMapOf<String, Any?>()
            while (hasNext()) {
                val name = nextName()
                require(!members.containsKey(name))
                members[name] = value(depth + 1)
            }
            endObject()
            members
        }
        JsonToken.BEGIN_ARRAY -> {
            require(depth < MANIFEST_CONTAINER_DEPTH)
            beginArray()
            val items = mutableListOf<Any?>()
            while (hasNext()) items.add(value(depth + 1))
            endArray()
            items
        }
        JsonToken.STRING -> nextString()
        JsonToken.NUMBER -> nextString().toLongOrNull()
        JsonToken.BOOLEAN -> nextBoolean()
        JsonToken.NULL -> { nextNull(); null }
        else -> throw IllegalArgumentException()
    }

    private fun store(
        directory: File,
        database: SQLiteDatabase,
        metadata: StoredMetadata,
        files: List<Declaration>,
        resolver: ContentResolver,
        selected: Uri,
        request: PendingOperation,
    ) {
        // The store root is validated and recovered by the common storage path.
        val staging = File(directory, STAGING)
        val target = File(directory, metadata.manifestDigest)
        check(mode(target) == null) // Includes empty directories and dangling links.
        request.checkActive()
        check(staging.mkdir())
        try {
            val payload = File(staging, PAYLOAD)
            check(payload.mkdir())
            fun copy(path: String, max: Long, exact: Long?, expected: String) {
                val destination = File(payload, path)
                val parent = requireNotNull(destination.parentFile)
                check(parent.isDirectory || parent.mkdirs())
                check(destination.createNewFile())
                withSafStream(resolver, selected, path, request) { input ->
                    destination.outputStream().use { output ->
                        if (hashCopy(input, output, max, exact, request) != expected) {
                            throw IntegrityMismatch()
                        }
                    }
                }
                request.checkActive()
                syncFile(destination)
                request.checkActive()
                syncDirectoryChain(parent, payload)
                request.checkActive()
            }
            // The manifest has no independent declared length; its hash binds
            // the whole stream and EOF, subject to the metadata protocol limit.
            copy(MANIFEST, MAX_REQUEST_BYTES.toLong(), null, metadata.manifestDigest)
            val parsed = manifestFiles(readBounded(File(payload, MANIFEST), MAX_REQUEST_BYTES, request))
            require(parsed.modelId == metadata.modelId)
            require(parsed.declarations == files.associateBy { it.path })
            copy(SIGNATURE, SIGNATURE_BYTES.toLong(), SIGNATURE_BYTES.toLong(), metadata.signatureSha256)
            // Terms must fit the review read protocol. Dart's UTF-8 decoder
            // strips an initial BOM before hashing the reviewed text.
            val termsEntries = parsed.terms.toSortedMap().values.map { file ->
                require(file.size <= MAX_REQUEST_BYTES)
                copy(file.path, file.size, file.size, file.sha256)
                "${file.path}:${file.sha256}:${termsTextHash(File(payload, file.path), request)}"
            }
            require(digest(termsEntries.joinToString("\n").toByteArray(Charsets.UTF_8)) == metadata.termsDigest)
            for (file in files) if (file.path !in parsed.terms) {
                copy(file.path, file.size, file.size, file.sha256)
            }
            val metadataFile = File(staging, METADATA)
            metadataFile.writeText(metadata.encode())
            syncFile(metadataFile)
            request.checkActive()
            // Persist the staging hierarchy before publishing. fsync only
            // reduces the crash window on app-private storage; it promises no
            // media durability.
            syncDirectory(payload)
            request.checkActive()
            syncDirectory(staging)
            request.checkActive()
            writeJournal(directory, JOURNAL_STORE, metadata.manifestDigest, request)
            request.commit {
                // All writers in this app process hold STORAGE_LOCK. Both
                // names are under the same parent, so the rename is atomic on
                // one volume; syncing that parent makes the publish point as
                // durable as the app-private filesystem can provide.
                check(mode(target) == null)
                Os.rename(staging.path, target.path)
                syncDirectory(directory)
            }
            request.checkActive()
            insertIndexRow(database, metadata)
            finishJournal(directory)
        } finally {
            // On interruption the next storage operation retries the same
            // cleanup. The live digest directory is never touched.
            discardAbandoned(staging)
        }
    }

    private fun syncFile(file: File) {
        FileOutputStream(file, true).use { it.fd.sync() }
    }

    private fun syncDirectoryChain(directory: File, root: File) {
        val rootPath = root.path
        var current = directory
        while (true) {
            check(
                current.path == rootPath ||
                    current.path.startsWith(rootPath + File.separator),
            )
            syncDirectory(current)
            if (current.path == rootPath) return
            current = requireNotNull(current.parentFile)
        }
    }

    private fun syncDirectory(directory: File) {
        val fd = Os.open(directory.path, OsConstants.O_RDONLY or OsConstants.O_NONBLOCK, 0)
        try {
            check(OsConstants.S_ISDIR(Os.fstat(fd).st_mode))
            Os.fsync(fd)
        } finally {
            Os.close(fd)
        }
    }

    private fun termsTextHash(file: File, request: PendingOperation): String {
        val hash = MessageDigest.getInstance("SHA-256")
        file.inputStream().buffered(BUFFER_BYTES).use { input ->
            input.mark(3)
            if (input.read() != 0xef || input.read() != 0xbb || input.read() != 0xbf) input.reset()
            // For strict UTF-8, decode/re-encode preserves all remaining bytes.
            val decoder = Charsets.UTF_8.newDecoder().onMalformedInput(CodingErrorAction.REPORT)
            InputStreamReader(DigestInputStream(input, hash), decoder).use { reader ->
                val chars = CharArray(BUFFER_BYTES / 2)
                while (true) {
                    request.checkActive()
                    if (reader.read(chars) < 0) break
                }
            }
        }
        return hex(hash.digest())
    }

    private fun list(
        database: SQLiteDatabase,
        after: String,
        request: PendingOperation,
    ): StoredPage {
        val rows = mutableListOf<Map<String, String>>()
        var replyBytes = 0L
        var hasMore = false
        val query = "SELECT manifest_digest, model_id, signature_sha256, terms_digest " +
            "FROM $INDEX_TABLE WHERE manifest_digest > ? " +
            "ORDER BY manifest_digest LIMIT ${LIST_PAGE_ENTRIES + 1}"
        database.rawQuery(query, arrayOf(after)).use { cursor ->
            while (cursor.moveToNext()) {
                request.checkActive()
                if (rows.size == LIST_PAGE_ENTRIES) {
                    hasMore = true
                    break
                }
                val metadata = StoredMetadata(
                    cursor.getString(0),
                    cursor.getString(1),
                    cursor.getString(2),
                    cursor.getString(3),
                )
                require(HEX_SHA256.matches(metadata.manifestDigest) &&
                    HEX_SHA256.matches(metadata.signatureSha256) &&
                    HEX_SHA256.matches(metadata.termsDigest) &&
                    MODEL_ID.matches(metadata.modelId))
                val rowBytes = metadata.modelId.length.toLong() + LIST_ROW_OVERHEAD_BYTES
                require(rowBytes <= MAX_LIST_REPLY_BYTES.toLong())
                if (replyBytes + rowBytes > MAX_LIST_REPLY_BYTES.toLong()) {
                    hasMore = true
                    break
                }
                rows.add(metadata.record())
                replyBytes += rowBytes
            }
        }
        return StoredPage(rows, hasMore)
    }

    private fun readStored(target: File, path: String, limit: Int, request: PendingOperation): ByteArray {
        check(isDirectory(target))
        val payload = File(target, PAYLOAD)
        val manifest = File(payload, MANIFEST)
        if (path == MANIFEST) return readChecked(manifest, limit, target.name, null, request)
        if (path == SIGNATURE) {
            val metadata = readMetadata(target, request)
            return readChecked(File(payload, SIGNATURE), limit, metadata.signatureSha256,
                SIGNATURE_BYTES.toLong(), request)
        }
        val parsed = manifestFiles(readChecked(manifest, MAX_REQUEST_BYTES, target.name, null, request))
        val terms = requireNotNull(parsed.terms[path])
        require(terms.size <= limit)
        return readChecked(File(payload, path), limit, terms.sha256, terms.size, request)
    }

    private fun readBounded(file: File, limit: Int, request: PendingOperation): ByteArray {
        check(mode(file)?.let(OsConstants::S_ISREG) == true)
        return file.inputStream().use { boundedBytes(it, limit, request) }
    }

    private fun readChecked(
        file: File, limit: Int, expected: String, exact: Long?, request: PendingOperation,
    ): ByteArray = readBounded(file, limit, request).also { checkBytes(it, expected, exact) }

    private fun checkBytes(bytes: ByteArray, expected: String, exact: Long?) {
        if ((exact != null && bytes.size.toLong() != exact) || digest(bytes) != expected) {
            throw IntegrityMismatch()
        }
    }

    private fun readMetadata(target: File, request: PendingOperation): StoredMetadata {
        val fields = readBounded(File(target, METADATA), MAX_REQUEST_BYTES, request)
            .toString(Charsets.UTF_8).split('\n', limit = 4)
        require(fields.size == 3 && MODEL_ID.matches(fields[0]) &&
            HEX_SHA256.matches(fields[1]) && HEX_SHA256.matches(fields[2]))
        return StoredMetadata(target.name, fields[0], fields[1], fields[2])
    }

    private fun delete(
        directory: File,
        database: SQLiteDatabase,
        digest: String,
        request: PendingOperation,
    ): Boolean {
        val target = File(directory, digest)
        if (mode(target) == null) {
            deleteIndexRow(database, digest)
            return false
        }
        check(isDirectory(target))
        val tombstone = File(directory, TOMBSTONE)
        writeJournal(directory, JOURNAL_DELETE, digest, request)
        request.commit {
            check(mode(tombstone) == null)
            Os.rename(target.path, tombstone.path)
            // Make the logical deletion visible before removing bytes, so a
            // crash leaves a recoverable tombstone rather than a live entry.
            syncDirectory(directory)
        }
        request.checkActive()
        deleteIndexRow(database, digest)
        // Tombstone cleanup must propagate: retaining the journal and tombstone
        // lets recoverIndexOperation retry on the next storage operation.
        removeAbandoned(tombstone)
        syncDirectory(directory)
        finishJournal(directory)
        return true
    }

    private fun mode(file: File): Int? = try {
        Os.lstat(file.path).st_mode
    } catch (e: ErrnoException) {
        if (e.errno == OsConstants.ENOENT) null else throw e
    }

    private fun isDirectory(file: File) = mode(file)?.let(OsConstants::S_ISDIR) == true

    private fun isRegularFile(file: File) = mode(file)?.let(OsConstants::S_ISREG) == true

    private fun removeAbandoned(file: File) {
        val pending = ArrayDeque<File>()
        pending.push(file)
        while (!pending.isEmpty()) {
            val entry = pending.element()
            // lstat never follows a link while removing abandoned data.
            val mode = mode(entry)
            val children = if (mode != null && OsConstants.S_ISDIR(mode)) {
                checkNotNull(entry.listFiles())
            } else emptyArray()
            if (children.isEmpty()) {
                if (mode != null) check(entry.delete())
                pending.pop()
            } else children.forEach(pending::push)
        }
    }

    private fun discardAbandoned(file: File) {
        try { removeAbandoned(file) } catch (_: Exception) { /* Retry before reuse. */ }
    }

    private fun completeOperation(
        request: PendingOperation,
        value: Any? = null,
        error: String? = null,
    ) {
        if (pendingOperation !== request) return
        pendingOperation = null
        request.stream = null
        if (request.cancelled || request.replied) return
        request.replied = true
        if (error == null) request.result.success(value)
        else request.result.error(error, "Could not safely access the model package.", null)
    }

    private fun cancelOperation(error: String) {
        val request = pendingOperation ?: return
        if (!request.cancel()) return
        try {
            request.stream?.close()
        } catch (_: Exception) {
            // The request is already cancelled; no further provider access is allowed.
        }
        request.stream = null
        if (!request.replied) {
            request.replied = true
            request.result.error(error, "Model-package operation was cancelled.", null)
        }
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
        const val MAX_REQUEST_BYTES = 4 * 1024 * 1024
        private val HEX_SHA256 = Regex("^[0-9a-f]{64}$")
        private const val BUFFER_BYTES = 8192
        private val MODEL_ID = Regex("^[a-z][a-z0-9._-]*$")
        private val DECLARATION_KEYS = setOf("path", "sizeBytes", "sha256")
        private val STORE_KEYS = setOf("manifestDigest", "modelId", "signatureSha256", "termsDigest",
            "files", "maxFiles", "maxFileBytes", "maxTotalBytes")
        private val FILE_ROLES = setOf("weights", "tokenizer", "vocabulary", "configuration",
            "terms", "auxiliary")
        private val STORAGE_LOCK = Any()
        private const val STORE_DIRECTORY = "model-packages"
        private const val STAGING = ".staging"
        private const val TOMBSTONE = ".tombstone"
        private const val INDEX_DATABASE = "packages.db"
        private const val INDEX_TABLE = "stored_packages"
        private const val INDEX_SCHEMA_VERSION = 1
        private const val JOURNAL = ".index-operation"
        private const val JOURNAL_TEMP = ".index-operation.tmp"
        private const val JOURNAL_STORE = "store"
        private const val JOURNAL_DELETE = "delete"
        private const val JOURNAL_BYTES = 128
        private const val PAYLOAD = "package"
        private const val METADATA = "metadata"
        private const val MANIFEST = "model_manifest.json"
        private const val SIGNATURE = "model_manifest.sig"
        private const val SIGNATURE_BYTES = 64 // Raw Ed25519 detached signature.
        private const val MANIFEST_CONTAINER_DEPTH = 6 // Deepest container: tasks[].languages.routes[].
        // Scoped package path bounds: total printable-ASCII bytes, bytes per
        // slash-separated component, and component count. Printable ASCII paths make
        // String length equal byte length; enforced before traversal/storage.
        private const val MAX_PATH_BYTES = 1024
        private const val MAX_PATH_COMPONENT_BYTES = 255
        private const val MAX_PATH_COMPONENTS = 32
        private const val LIST_PAGE_ENTRIES = 64
        private const val LIST_ROW_OVERHEAD_BYTES = 256
        private const val MAX_LIST_REPLY_BYTES =
            MAX_REQUEST_BYTES + LIST_PAGE_ENTRIES * LIST_ROW_OVERHEAD_BYTES
        private const val CHANNEL = "org.kotoha/model_package"

        private fun digest(bytes: ByteArray) = hex(MessageDigest.getInstance("SHA-256").digest(bytes))

        private fun hex(bytes: ByteArray) = bytes.joinToString("") {
            (it.toInt() and 0xff).toString(16).padStart(2, '0')
        }

        @JvmStatic
        fun isSafePath(path: String): Boolean {
            if (path.isEmpty() || path.startsWith('/') || path.contains('\\')) return false
            // Package paths use printable ASCII only, so String length equals
            // UTF-8 byte length after this single character-range check.
            if (path.any { it.code !in 0x20..0x7E }) return false
            if (path.length > MAX_PATH_BYTES) return false
            if (path.any { it in "<>:\"|?*" }) return false
            val parts = path.split('/')
            if (parts.size > MAX_PATH_COMPONENTS) return false
            return parts.all { part ->
                if (part.isEmpty() || part == "." || part == ".." ||
                    part.endsWith('.') || part.endsWith(' ')) return@all false
                if (part.length > MAX_PATH_COMPONENT_BYTES) return@all false
                val base = part.substringBefore('.').lowercase()
                base !in setOf("con", "prn", "aux", "nul") &&
                    !Regex("^(com|lpt)[1-9]$").matches(base)
            }
        }

        @JvmStatic
        @JvmOverloads
        fun resolveDocument(
            resolver: ContentResolver,
            tree: Uri,
            path: String,
            cancelled: () -> Boolean = { false },
        ): Uri {
            require(isSafePath(path)) { "unsafe path" }
            require(DocumentsContract.isTreeUri(tree)) { "not a tree URI" }
            var parent = DocumentsContract.buildDocumentUriUsingTree(
                tree,
                DocumentsContract.getTreeDocumentId(tree),
            )
            val parts = path.split('/')
            for ((index, part) in parts.withIndex()) {
                val children = DocumentsContract.buildChildDocumentsUriUsingTree(
                    tree,
                    DocumentsContract.getDocumentId(parent),
                )
                var found: Pair<String, Boolean>? = null
                check(!cancelled()) { "cancelled" }
                val cursorResult = resolver.query(
                    children,
                    arrayOf(
                        DocumentsContract.Document.COLUMN_DOCUMENT_ID,
                        DocumentsContract.Document.COLUMN_DISPLAY_NAME,
                        DocumentsContract.Document.COLUMN_MIME_TYPE,
                    ),
                    null,
                    null,
                    null,
                )
                cursorResult?.use { cursor ->
                    check(!cancelled()) { "cancelled" }
                    val idColumn = cursor.getColumnIndex(
                        DocumentsContract.Document.COLUMN_DOCUMENT_ID,
                    )
                    val nameColumn = cursor.getColumnIndex(
                        DocumentsContract.Document.COLUMN_DISPLAY_NAME,
                    )
                    val mimeColumn = cursor.getColumnIndex(
                        DocumentsContract.Document.COLUMN_MIME_TYPE,
                    )
                    require(idColumn >= 0 && nameColumn >= 0 && mimeColumn >= 0) {
                        "incomplete document metadata"
                    }
                    while (cursor.moveToNext()) {
                        check(!cancelled()) { "cancelled" }
                        if (!cursor.isNull(nameColumn) && cursor.getString(nameColumn) == part) {
                            require(found == null) { "ambiguous path" }
                            found = cursor.getString(idColumn) to
                                (cursor.getString(mimeColumn) == DocumentsContract.Document.MIME_TYPE_DIR)
                        }
                    }
                } ?: run {
                    check(!cancelled()) { "cancelled" }
                    throw IllegalArgumentException("missing child listing")
                }

                val (id, isDirectory) = requireNotNull(found) { "missing path" }
                val isFinalPart = index == parts.lastIndex
                if (isDirectory == isFinalPart) {
                    throw IllegalArgumentException("unexpected directory/file node")
                }
                parent = DocumentsContract.buildDocumentUriUsingTree(tree, id)
            }
            return parent
        }
    }
}
