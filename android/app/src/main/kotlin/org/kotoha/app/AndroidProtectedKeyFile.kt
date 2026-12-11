package org.kotoha.app

import android.system.ErrnoException
import android.system.Os
import android.system.OsConstants.*
import java.io.File

internal class KeyFileFailure(val code: String) : Exception(code)

/** One fixed leaf in the app data directory; neither opening nor reading creates it. */
internal class AndroidProtectedKeyFile(private val directory: File) {
    private val committed = File(directory, "db-key.android").path
    private val pending = "$committed.pending"

    companion object {
        private const val PRIVATE_MODE = 0x180 // 0600
        private val header = byteArrayOf(0x4b, 0x4b, 0x45, 0x59, 1) // KKEY v1
        private val maxBytes = header.size + AndroidKeyCipher.MAX_FRAME_BYTES

        private fun valid(bytes: ByteArray): Boolean =
            AndroidKeyCipher.validFrame(bytes, header.size) && header.indices.all { bytes[it] == header[it] }
    }

    private fun checkDirectory() {
        check(S_ISDIR(Os.lstat(directory.path).st_mode))
    }

    // Do not follow symlinks (including dangling ones), or interpret errors
    // other than ENOENT as absence. The parent is checked independently.
    private fun present(path: String): Boolean = try {
        check(S_ISREG(Os.lstat(path).st_mode))
        true
    } catch (error: ErrnoException) {
        if (error.errno != ENOENT) throw error
        checkDirectory()
        false
    }

    private fun readCommitted(): ByteArray? {
        val fd = try {
            Os.open(committed, O_RDONLY or O_CLOEXEC or O_NOFOLLOW or O_NONBLOCK, 0)
        } catch (error: ErrnoException) {
            if (error.errno != ENOENT) throw error
            checkDirectory()
            return null
        }
        try {
            check(S_ISREG(Os.fstat(fd).st_mode))
            val buffer = ByteArray(maxBytes + 1)
            var size = 0
            while (size < buffer.size) {
                val count = Os.read(fd, buffer, size, buffer.size - size)
                if (count == 0) break
                check(count > 0)
                size += count
            }
            val bytes = buffer.copyOf(size)
            if (!valid(bytes)) throw KeyFileFailure("format")
            return bytes
        } finally {
            Os.close(fd)
        }
    }

    private fun checkPending() {
        if (present(pending)) throw KeyFileFailure("creation_pending")
    }

    fun read(): ByteArray? {
        checkPending()
        val bytes = readCommitted()
        // A writer could have started after the initial check. Bytes are not
        // committed until the writer has flushed them and removed the marker.
        checkPending()
        if (bytes != null) return bytes
        // The writer might have finished between the missing read and the
        // marker check. If we get bytes on a second read, check the marker again.
        val published = readCommitted()
        checkPending()
        return published
    }

    private fun removePending() {
        // remove(3) can remove empty directories too; only remove our regular marker.
        check(S_ISREG(Os.lstat(pending).st_mode))
        Os.remove(pending)
    }

    fun create(bytes: ByteArray) {
        require(bytes.size <= maxBytes)
        val input = bytes.copyOf()
        require(valid(input))
        checkPending()
        if (present(committed)) throw KeyFileFailure("already_exists")
        val parent = Os.open(directory.path, O_RDONLY or O_CLOEXEC or O_NOFOLLOW or O_NONBLOCK, 0)
        try {
            check(S_ISDIR(Os.fstat(parent).st_mode))
            val exclusive = O_WRONLY or O_CLOEXEC or O_CREAT or O_EXCL
            val marker = try {
                Os.open(pending, exclusive, PRIVATE_MODE)
            } catch (error: ErrnoException) {
                if (error.errno == EEXIST) throw KeyFileFailure("creation_pending")
                throw error
            }
            Os.close(marker)
            Os.fsync(parent) // retain the marker before writing the destination

            val fd = try {
                Os.open(committed, exclusive, PRIVATE_MODE)
            } catch (error: ErrnoException) {
                if (error.errno != EEXIST) throw error
                removePending() // definitive conflict; this marker is still ours
                throw KeyFileFailure("already_exists")
            }
            try {
                var offset = 0
                while (offset < input.size) {
                    val count = Os.write(fd, input, offset, input.size - offset)
                    check(count > 0)
                    offset += count
                }
                Os.fsync(fd)
            } finally {
                Os.close(fd)
            }
            Os.fsync(parent)
            // Publication point. On an uncertain write, flush or close, leave
            // the marker in place. No reader accepts even a complete-looking file.
            removePending()
            Os.fsync(parent)
        } finally {
            Os.close(parent)
        }
    }
}
