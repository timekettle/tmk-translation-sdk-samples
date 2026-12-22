package co.timekettle.translation.sample

import org.junit.Assert.*
import org.junit.Test
import java.nio.file.Files

class DemoPcmSpoolTest {
    @Test fun fastProductionStoresCompleteOrderedAudioInBoundedReadSlicesAndDeletesFile() {
        val directory = Files.createTempDirectory("pcm-spool-test").toFile()
        val spool = DemoPcmSpool(directory)
        try {
            fun block(index: Int) = ByteArray(8192) { ((it + index) % 251).toByte() }
            repeat(1000) { spool.append(block(it)) }
            assertEquals(8_192_000L, spool.pendingBytes)
            assertEquals(1, directory.listFiles()!!.size)
            repeat(1000) { assertArrayEquals(block(it), spool.take(8192)) }
            assertEquals(0L, spool.pendingBytes)
            assertEquals(0L, directory.listFiles()!!.single().length())
            spool.append(byteArrayOf(1, 2, 3, 4))
            assertArrayEquals(byteArrayOf(1, 2), spool.take(2))
            assertArrayEquals(byteArrayOf(3, 4), spool.take(8192))
        } finally { spool.close() }
        assertTrue(directory.listFiles()!!.isEmpty())
        directory.delete()
    }
    @Test fun ringWrapBoundsDiskAndRejectsOverflowWithoutChangingAcceptedAudio() {
        val directory = Files.createTempDirectory("pcm-ring-test").toFile()
        val spool = DemoPcmSpool(directory, capacity = 8)
        try {
            spool.append(byteArrayOf(1, 2, 3, 4, 5, 6))
            assertArrayEquals(byteArrayOf(1, 2, 3, 4), spool.take(4))
            spool.append(byteArrayOf(7, 8, 9, 10, 11, 12))
            try { spool.append(byteArrayOf(13)); fail("Must reject overflow") }
            catch (_: java.io.IOException) { }
            assertEquals(8L, spool.pendingBytes)
            assertTrue(directory.listFiles()!!.single().length() <= 8)
            assertArrayEquals(byteArrayOf(5, 6, 7, 8, 9, 10, 11, 12), spool.take(8))
        } finally { spool.close(); directory.delete() }
    }

}
