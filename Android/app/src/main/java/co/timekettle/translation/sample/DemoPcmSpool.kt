package co.timekettle.translation.sample

import java.io.File
import java.io.IOException
import java.io.RandomAccessFile

/** Fixed-size app-private ring spool. Capacity failure never overwrites accepted audio. */
internal class DemoPcmSpool(directory: File, private val capacity: Int = 256 * 1024 * 1024) : AutoCloseable {
    init { require(capacity > 0) }
    private val path = File.createTempFile("atomic-tts-", ".pcm", directory)
    private val file = try { RandomAccessFile(path, "rw") } catch (error: Exception) { path.delete(); throw error }
    private var readOffset = 0L
    private var writeOffset = 0L
    var pendingBytes = 0L
        private set

    fun append(pcm: ByteArray) {
        if (pcm.size.toLong() > capacity - pendingBytes) throw IOException("TTS playback storage capacity exceeded")
        val first = minOf(pcm.size, (capacity - writeOffset).toInt())
        file.seek(writeOffset)
        file.write(pcm, 0, first)
        if (first < pcm.size) {
            file.seek(0)
            file.write(pcm, first, pcm.size - first)
        }
        writeOffset = (writeOffset + pcm.size) % capacity
        pendingBytes += pcm.size
    }

    fun take(maxBytes: Int): ByteArray {
        require(maxBytes >= 0)
        val size = minOf(pendingBytes, maxBytes.toLong()).toInt()
        val pcm = ByteArray(size)
        val first = minOf(size, (capacity - readOffset).toInt())
        file.seek(readOffset)
        file.readFully(pcm, 0, first)
        if (first < size) {
            file.seek(0)
            file.readFully(pcm, first, size - first)
        }
        readOffset = (readOffset + size) % capacity
        pendingBytes -= size
        if (pendingBytes == 0L) {
            file.setLength(0)
            readOffset = 0
            writeOffset = 0
        }
        return pcm
    }

    override fun close() {
        try { file.close() } finally { path.delete() }
        pendingBytes = 0
    }
}
