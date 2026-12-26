package org.kotoha.app

import android.content.ContentResolver
import android.content.ContentValues
import android.database.sqlite.SQLiteDatabase
import android.net.Uri
import android.os.ParcelFileDescriptor
import android.provider.DocumentsContract
import android.system.ErrnoException
import android.system.Os
import android.system.OsConstants
import android.util.JsonReader
import android.util.JsonToken
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileOutputStream
import java.io.Closeable
import java.io.InputStream
import java.io.InputStreamReader
import java.io.OutputStream
import java.nio.charset.CodingErrorAction
import java.security.DigestInputStream
import java.security.MessageDigest
import java.util.ArrayDeque

/**
 * App-private persistence for model packages: SQLite index, journal recovery,
 * staging/tombstone transactions and stored package file I/O.
 *
 * The channel layer owns validation/results, Activity/SAF lifecycle and
 * selection; it drives this store from a background thread through [Operation].
 */
internal class ModelPackageStore {
    /** Minimal cancellation/commit boundary; never carries a channel result. */
    internal interface Operation {
        fun checkActive()
        fun commit(move: () -> Unit)
        fun isCancelled(): Boolean
        var stream: InputStream?
    }

    internal data class Declaration(
        val path: String,
        val size: Long,
        val sha256: String,
        // Standalone verifyFiles declarations have no manifest role.
        val manifestRole: String? = null,
    )

    internal enum class Provenance(val wire: String) {
        DEPLOYMENT_SIGNED("deployment_signed"),
        USER_LOCAL("user_local");

        companion object {
            fun parse(value: String?): Provenance? =
                values().firstOrNull { it.wire == value }
        }
    }

    internal data class StoredPage(
        val rows: List<Map<String, Any?>>,
        val hasMore: Boolean,
    ) {
        fun record(): Map<String, Any> = mapOf("items" to rows, "hasMore" to hasMore)
    }

    internal data class StoredMetadata(
        val manifestDigest: String,
        val modelId: String,
        val signatureSha256: String?,
        val termsDigest: String,
        val provenance: Provenance,
    ) {
        init {
            when (provenance) {
                Provenance.DEPLOYMENT_SIGNED -> require(
                    signatureSha256 != null && ModelPackageStore.HEX_SHA256.matches(signatureSha256),
                )
                Provenance.USER_LOCAL -> require(signatureSha256 == null)
            }
        }

        fun record(): Map<String, Any?> = mapOf(
            "manifestDigest" to manifestDigest,
            "modelId" to modelId,
            "signatureSha256" to signatureSha256,
            "termsDigest" to termsDigest,
            "provenance" to provenance.wire,
        )

        fun encode() = "$modelId\n${signatureSha256.orEmpty()}\n$termsDigest\n${provenance.wire}"
    }

    /** Declared length differs from the stream. */
    internal class IntegrityMismatch : IllegalArgumentException("integrity mismatch")

    /** A stored package cannot be removed while a native job holds its file. */
    internal class AssetInUse : IllegalStateException("model package is in use")

    /** Read-only file descriptor and package pin owned until native teardown. */
    internal class RuntimeWeightLease internal constructor(
        val descriptor: ParcelFileDescriptor,
        val manifestDigest: String,
        val modelId: String,
        val termsDigest: String,
        val provenance: Provenance,
        val weightSize: Long,
        val weightSha256: String,
        private val releasePin: () -> Unit,
    ) : Closeable {
        private var closed = false

        @Synchronized
        override fun close() {
            if (closed) return
            // A failed descriptor close must not release the package pin.
            descriptor.close()
            closed = true
            releasePin()
        }
    }

    internal data class ManifestFiles(
        val modelId: String,
        val declarations: Map<String, Declaration>,
        val terms: Map<String, Declaration>,
    )

    private class PathNode(val name: String, val file: Boolean) {
        val children = mutableMapOf<String, PathNode>()
    }

    internal fun <T> withSafStream(
        resolver: ContentResolver,
        tree: Uri,
        path: String,
        request: Operation,
        operation: (InputStream) -> T,
    ): T {
        val document = resolveDocument(resolver, tree, path) { request.isCancelled() }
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

    internal fun transfer(
        input: InputStream,
        limit: Long,
        request: Operation,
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

    internal fun boundedBytes(input: InputStream, limit: Int, request: Operation): ByteArray {
        val output = ByteArrayOutputStream(minOf(limit, BUFFER_BYTES))
        transfer(input, limit.toLong(), request) { buffer, count -> output.write(buffer, 0, count) }
        return output.toByteArray()
    }

    internal fun hashCopy(
        input: InputStream,
        output: OutputStream?,
        limit: Long,
        exactSize: Long?,
        request: Operation,
    ): String {
        val digest = MessageDigest.getInstance("SHA-256")
        val size = transfer(input, limit, request) { buffer, count ->
            digest.update(buffer, 0, count)
            output?.write(buffer, 0, count)
        }
        if (exactSize != null && size != exactSize) throw IntegrityMismatch()
        return hex(digest.digest())
    }

    internal fun checkBytes(bytes: ByteArray, expected: String, exact: Long?) {
        if ((exact != null && bytes.size.toLong() != exact) || digest(bytes) != expected) {
            throw IntegrityMismatch()
        }
    }

    internal fun uniqueStoragePaths(files: List<Declaration>): Boolean {
        val tree = PathNode("", false)
        for (path in sequenceOf(MANIFEST, SIGNATURE) + files.asSequence().map { it.path }) {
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

    // Parse the storage bindings from the exact manifest bytes. Publisher trust,
    // the rest of schema validation and consent remain the reviewer's responsibility.
    // A single leading UTF-8 BOM is stripped before JSON parsing, matching Dart's
    // utf8.decode; the raw bytes (including any BOM) stay the digest identity.
    internal fun manifestFiles(bytes: ByteArray): ManifestFiles {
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

    /** Serialized durable read/mutation with journal recovery and temp cleanup. */
    private fun <T> withStorage(
        baseDir: File,
        request: Operation,
        action: (File, SQLiteDatabase, Operation) -> T,
    ): T = synchronized(STORAGE_LOCK) {
        // Reconcile the durable filesystem/index journal before every read
        // or mutation; normal listing then uses only the SQLite index.
        request.checkActive()
        val directory = prepareDirectory(File(baseDir, STORE_DIRECTORY))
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

    internal fun storePackage(
        baseDir: File,
        metadata: StoredMetadata,
        files: List<Declaration>,
        resolver: ContentResolver,
        selected: Uri,
        request: Operation,
        localManifestBytes: ByteArray? = null,
    ) {
        withStorage(baseDir, request) { directory, database, operation ->
            store(
                directory, database, metadata, files, resolver, selected, operation,
                localManifestBytes,
            )
        }
    }

    internal fun listPackages(baseDir: File, after: String, request: Operation): StoredPage {
        return withStorage(baseDir, request) { _, database, operation ->
            list(database, after, operation)
        }
    }

    internal fun readStoredFile(
        baseDir: File,
        digest: String,
        path: String,
        limit: Int,
        request: Operation,
    ): ByteArray {
        return withStorage(baseDir, request) { directory, _, operation ->
            // Stored terms can now authorize reuse. Do not establish a new
            // binding while an earlier runtime still owns this package.
            if (runtimeLeaseCounts.containsKey(digest)) throw AssetInUse()
            readStored(File(directory, digest), path, limit, operation)
        }
    }

    internal fun deletePackage(baseDir: File, digest: String, request: Operation): Boolean {
        return withStorage(baseDir, request) { directory, database, operation ->
            delete(directory, database, digest, operation)
        }
    }

    /** Opens exactly one manifest-declared weight file without exposing its path. */
    @JvmName("openRuntimeWeight")
    internal fun openRuntimeWeight(
        baseDir: File,
        digest: String,
        modelId: String,
        termsDigest: String,
        request: Operation,
    ): RuntimeWeightLease = openRuntimeWeight(
        baseDir, digest, modelId, termsDigest, Provenance.DEPLOYMENT_SIGNED, request,
    )

    @JvmName("openRuntimeWeight")
    internal fun openRuntimeWeight(
        baseDir: File,
        digest: String,
        modelId: String,
        termsDigest: String,
        provenance: Provenance,
        request: Operation,
    ): RuntimeWeightLease {
        require(HEX_SHA256.matches(digest) && MODEL_ID.matches(modelId) &&
            HEX_SHA256.matches(termsDigest))
        val (lease, declaration) = withStorage(
            baseDir,
            request,
        ) { directory, database, operation ->
            val target = File(directory, digest)
            check(isDirectory(target))
            val metadata = readMetadata(target, operation)
            require(metadata.modelId == modelId && metadata.termsDigest == termsDigest)
            require(metadata.provenance == provenance)
            database.rawQuery(
                "SELECT model_id, signature_sha256, terms_digest, provenance " +
                    "FROM $INDEX_TABLE WHERE manifest_digest = ?",
                arrayOf(digest),
            ).use { cursor ->
                require(cursor.moveToFirst())
                val indexedModelId = cursor.getString(0)
                val indexedSignature =
                    if (cursor.isNull(1)) null else cursor.getString(1)
                val indexedTermsDigest = cursor.getString(2)
                val indexedProvenance = cursor.getString(3)
                require(!cursor.moveToNext())
                require(indexedModelId == modelId &&
                    indexedSignature == metadata.signatureSha256 &&
                    indexedTermsDigest == termsDigest &&
                    indexedProvenance == metadata.provenance.wire)
            }
            val payload = File(target, PAYLOAD)
            check(isDirectory(payload))
            val manifestFile = storedFile(payload, MANIFEST)
            val manifest = readChecked(
                manifestFile, MAX_REQUEST_BYTES, digest, null, operation,
            )
            val parsed = manifestFiles(manifest)
            require(parsed.modelId == modelId)
            val weights = parsed.declarations.values.filter { it.manifestRole == "weights" }
            require(weights.size == 1)
            val declaration = weights.single()
            val file = storedFile(payload, declaration.path)
            var raw: java.io.FileDescriptor? = null
            var descriptor: ParcelFileDescriptor? = null
            var pinned = false
            try {
                operation.checkActive()
                val openedRaw = Os.open(
                    file.path,
                    OsConstants.O_RDONLY or OsConstants.O_CLOEXEC or OsConstants.O_NOFOLLOW,
                    0,
                )
                raw = openedRaw
                val stat = Os.fstat(openedRaw)
                require(OsConstants.S_ISREG(stat.st_mode) && stat.st_size == declaration.size)
                val opened = ParcelFileDescriptor.dup(openedRaw)
                descriptor = opened
                raw = null
                Os.close(openedRaw)
                val lease = RuntimeWeightLease(
                    opened,
                    digest,
                    modelId,
                    termsDigest,
                    metadata.provenance,
                    declaration.size,
                    declaration.sha256,
                ) { releaseRuntimeLease(digest) }
                runtimeLeaseCounts[digest] = (runtimeLeaseCounts[digest] ?: 0) + 1
                pinned = true
                lease to declaration
            } catch (failure: Throwable) {
                try {
                    descriptor?.close()
                } finally {
                    if (pinned) releaseRuntimeLease(digest)
                }
                throw failure
            } finally {
                raw?.let { Os.close(it) }
            }
        }
        var verified = false
        try {
            val duplicate = ParcelFileDescriptor.dup(lease.descriptor.fileDescriptor)
            ParcelFileDescriptor.AutoCloseInputStream(duplicate).use { input ->
                if (hashCopy(input, null, declaration.size, declaration.size, request) !=
                    declaration.sha256
                ) {
                    throw IntegrityMismatch()
                }
            }
            request.checkActive()
            verified = true
            return lease
        } finally {
            if (!verified) lease.close()
        }
    }

    private fun releaseRuntimeLease(digest: String) = synchronized(STORAGE_LOCK) {
        val count = checkNotNull(runtimeLeaseCounts[digest])
        if (count == 1) runtimeLeaseCounts.remove(digest) else runtimeLeaseCounts[digest] = count - 1
    }

    private fun prepareDirectory(directory: File): File {
        check(isDirectory(directory) || directory.mkdir())
        check(isDirectory(directory))
        return directory
    }

    private fun openIndex(directory: File, request: Operation): SQLiteDatabase {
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
        request: Operation,
    ) {
        when (database.version) {
            INDEX_SCHEMA_VERSION -> return
            0 -> migrateDatabase(directory, database, request, migrateFromV1 = false)
            1 -> migrateDatabase(directory, database, request, migrateFromV1 = true)
            else -> throw IllegalStateException("Unsupported package index version")
        }
    }

    private fun migrateDatabase(
        directory: File,
        database: SQLiteDatabase,
        request: Operation,
        migrateFromV1: Boolean,
    ) {
        database.beginTransaction()
        try {
            if (migrateFromV1) {
                database.execSQL(
                    "ALTER TABLE $INDEX_TABLE RENAME TO $INDEX_TABLE_V1",
                )
            }
            database.execSQL(
                "CREATE TABLE IF NOT EXISTS $INDEX_TABLE (" +
                    "manifest_digest TEXT PRIMARY KEY NOT NULL, " +
                    "model_id TEXT NOT NULL, " +
                    "signature_sha256 TEXT, " +
                    "terms_digest TEXT NOT NULL, " +
                    "provenance TEXT NOT NULL)",
            )
            if (migrateFromV1) {
                database.execSQL(
                    "INSERT INTO $INDEX_TABLE " +
                        "(manifest_digest, model_id, signature_sha256, terms_digest, provenance) " +
                        "SELECT manifest_digest, model_id, signature_sha256, terms_digest, ? " +
                        "FROM $INDEX_TABLE_V1",
                    arrayOf(Provenance.DEPLOYMENT_SIGNED.wire),
                )
                database.execSQL("DROP TABLE $INDEX_TABLE_V1")
            }
            // One-time migration for packages written before the index existed,
            // and for v1 metadata that predates explicit provenance.
            val names = checkNotNull(directory.list())
            for (name in names) {
                request.checkActive()
                if (!HEX_SHA256.matches(name)) continue
                val target = File(directory, name)
                check(isDirectory(target))
                insertIndexRow(database, migrateMetadata(target, request))
            }
            database.version = INDEX_SCHEMA_VERSION
            database.setTransactionSuccessful()
        } finally {
            database.endTransaction()
        }
    }

    private fun migrateMetadata(target: File, request: Operation): StoredMetadata {
        val fields = readBounded(File(target, METADATA), MAX_REQUEST_BYTES, request)
            .toString(Charsets.UTF_8).split('\n', limit = 5)
        if (fields.size == 4) return parseMetadata(target.name, fields)
        require(fields.size == 3 && MODEL_ID.matches(fields[0]) &&
            HEX_SHA256.matches(fields[1]) && HEX_SHA256.matches(fields[2]))
        val metadata = StoredMetadata(
            target.name,
            fields[0],
            fields[1],
            fields[2],
            Provenance.DEPLOYMENT_SIGNED,
        )
        rewriteMetadata(target, metadata, request)
        return metadata
    }

    private fun rewriteMetadata(
        target: File,
        metadata: StoredMetadata,
        request: Operation,
    ) {
        val temp = File(target, METADATA_TEMP)
        require(mode(temp)?.let(OsConstants::S_ISREG) != false)
        request.checkActive()
        FileOutputStream(temp, false).use { output ->
            output.write(metadata.encode().toByteArray(Charsets.UTF_8))
            output.fd.sync()
        }
        Os.rename(temp.path, File(target, METADATA).path)
        syncDirectory(target)
        request.checkActive()
    }

    private fun recoverIndexOperation(
        directory: File,
        database: SQLiteDatabase,
        request: Operation,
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
        request: Operation,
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
            put("provenance", metadata.provenance.wire)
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

    private fun store(
        directory: File,
        database: SQLiteDatabase,
        metadata: StoredMetadata,
        files: List<Declaration>,
        resolver: ContentResolver,
        selected: Uri,
        request: Operation,
        localManifestBytes: ByteArray?,
    ) {
        require(
            (metadata.provenance == Provenance.USER_LOCAL) ==
                (localManifestBytes != null),
        )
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
            // Publisher-signed manifests are copied from the selected package.
            // A local import passes the exact Kotoha-generated declaration; it
            // has no publisher signature and is bound by its content digest.
            val manifestBytes = if (metadata.provenance == Provenance.USER_LOCAL) {
                val bytes = requireNotNull(localManifestBytes)
                require(bytes.isNotEmpty() && bytes.size <= MAX_REQUEST_BYTES)
                checkBytes(bytes, metadata.manifestDigest, null)
                val file = File(payload, MANIFEST)
                check(file.createNewFile())
                file.writeBytes(bytes)
                syncFile(file)
                request.checkActive()
                bytes
            } else {
                require(localManifestBytes == null)
                // The manifest has no independent declared length; its hash
                // binds the whole stream and EOF within the metadata bound.
                copy(MANIFEST, MAX_REQUEST_BYTES.toLong(), null, metadata.manifestDigest)
                readBounded(File(payload, MANIFEST), MAX_REQUEST_BYTES, request)
            }
            val parsed = manifestFiles(manifestBytes)
            require(parsed.modelId == metadata.modelId)
            // Caller declarations bind bytes; the manifest supplies each file's role.
            val supplied = files.associateBy { it.path }
            require(parsed.declarations.keys == supplied.keys)
            require(parsed.declarations.all { (path, manifestFile) ->
                val suppliedFile = supplied.getValue(path)
                manifestFile.size == suppliedFile.size && manifestFile.sha256 == suppliedFile.sha256
            })
            if (metadata.provenance == Provenance.DEPLOYMENT_SIGNED) {
                copy(
                    SIGNATURE,
                    SIGNATURE_BYTES.toLong(),
                    SIGNATURE_BYTES.toLong(),
                    requireNotNull(metadata.signatureSha256),
                )
            }
            // Terms must fit the review read protocol. Dart's UTF-8 decoder
            // strips an initial BOM before hashing the reviewed text.
            val termsEntries = parsed.terms.toSortedMap().values.map { file ->
                require(file.size <= MAX_REQUEST_BYTES)
                copy(file.path, file.size, file.size, file.sha256)
                "${file.path}:${file.sha256}:${termsTextHash(File(payload, file.path), request)}"
            }
            require(
                digest(termsEntries.joinToString("\n").toByteArray(Charsets.UTF_8)) ==
                    metadata.termsDigest,
            )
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

    private fun termsTextHash(file: File, request: Operation): String {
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
        request: Operation,
    ): StoredPage {
        val rows = mutableListOf<Map<String, Any?>>()
        var replyBytes = 0L
        var hasMore = false
        val query = "SELECT manifest_digest, model_id, signature_sha256, terms_digest, provenance " +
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
                    if (cursor.isNull(2)) null else cursor.getString(2),
                    cursor.getString(3),
                    Provenance.parse(cursor.getString(4))
                        ?: throw IllegalArgumentException(),
                )
                require(HEX_SHA256.matches(metadata.manifestDigest) &&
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

    private fun storedFile(payload: File, path: String): File {
        require(isSafePath(path) && isDirectory(payload))
        var parent = payload
        val components = path.split('/')
        for (component in components.dropLast(1)) {
            parent = File(parent, component)
            check(isDirectory(parent))
        }
        return File(parent, components.last()).also { check(isRegularFile(it)) }
    }

    private fun readStored(target: File, path: String, limit: Int, request: Operation): ByteArray {
        check(isDirectory(target))
        val payload = File(target, PAYLOAD)
        val manifest = File(payload, MANIFEST)
        if (path == MANIFEST) return readChecked(manifest, limit, target.name, null, request)
        if (path == SIGNATURE) {
            val metadata = readMetadata(target, request)
            val signature = requireNotNull(metadata.signatureSha256)
            return readChecked(File(payload, SIGNATURE), limit, signature,
                SIGNATURE_BYTES.toLong(), request)
        }
        val parsed = manifestFiles(readChecked(manifest, MAX_REQUEST_BYTES, target.name, null, request))
        val terms = requireNotNull(parsed.terms[path])
        require(terms.size <= limit)
        return readChecked(File(payload, path), limit, terms.sha256, terms.size, request)
    }

    private fun readBounded(file: File, limit: Int, request: Operation): ByteArray {
        check(mode(file)?.let(OsConstants::S_ISREG) == true)
        return file.inputStream().use { boundedBytes(it, limit, request) }
    }

    private fun readChecked(
        file: File, limit: Int, expected: String, exact: Long?, request: Operation,
    ): ByteArray = readBounded(file, limit, request).also { checkBytes(it, expected, exact) }

    private fun readMetadata(target: File, request: Operation): StoredMetadata {
        val fields = readBounded(File(target, METADATA), MAX_REQUEST_BYTES, request)
            .toString(Charsets.UTF_8).split('\n', limit = 5)
        return parseMetadata(target.name, fields)
    }

    private fun parseMetadata(digest: String, fields: List<String>): StoredMetadata {
        require(fields.size == 4)
        val provenance = Provenance.parse(fields[3]) ?: throw IllegalArgumentException()
        val signature = when (provenance) {
            Provenance.DEPLOYMENT_SIGNED -> {
                require(HEX_SHA256.matches(fields[1]))
                fields[1]
            }
            Provenance.USER_LOCAL -> {
                require(fields[1].isEmpty())
                null
            }
        }
        require(MODEL_ID.matches(fields[0]) && HEX_SHA256.matches(fields[2]))
        return StoredMetadata(digest, fields[0], signature, fields[2], provenance)
    }

    private fun delete(
        directory: File,
        database: SQLiteDatabase,
        digest: String,
        request: Operation,
    ): Boolean {
        if ((runtimeLeaseCounts[digest] ?: 0) > 0) throw AssetInUse()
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

    companion object {
        const val MAX_REQUEST_BYTES = 4 * 1024 * 1024
        internal val HEX_SHA256 = Regex("^[0-9a-f]{64}$")
        private const val BUFFER_BYTES = 8192
        internal val MODEL_ID = Regex("^[a-z][a-z0-9._-]*$")
        private val FILE_ROLES = setOf("weights", "tokenizer", "vocabulary", "configuration",
            "terms", "auxiliary")
        private val STORAGE_LOCK = Any()
        private val runtimeLeaseCounts = mutableMapOf<String, Int>()
        private const val STORE_DIRECTORY = "model-packages"
        private const val STAGING = ".staging"
        private const val TOMBSTONE = ".tombstone"
        private const val INDEX_DATABASE = "packages.db"
        private const val INDEX_TABLE = "stored_packages"
        private const val INDEX_TABLE_V1 = "stored_packages_v1"
        private const val INDEX_SCHEMA_VERSION = 2
        private const val JOURNAL = ".index-operation"
        private const val JOURNAL_TEMP = ".index-operation.tmp"
        private const val JOURNAL_STORE = "store"
        private const val JOURNAL_DELETE = "delete"
        private const val JOURNAL_BYTES = 128
        private const val PAYLOAD = "package"
        private const val METADATA = "metadata"
        private const val METADATA_TEMP = ".metadata.migrating"
        internal const val MANIFEST = "model_manifest.json"
        internal const val SIGNATURE = "model_manifest.sig"
        internal const val SIGNATURE_BYTES = 64 // Raw Ed25519 detached signature.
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
