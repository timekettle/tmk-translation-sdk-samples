package co.timekettle.translation.sample

import co.timekettle.translation.offlinemodel.TmkOfflineModelPackageInfo
import co.timekettle.translation.offlinemodel.TmkOfflineModelPackageState.*
import org.junit.Assert.*
import org.junit.Test

class AtomicDemoModelProgressTest {
    private fun packageInfo(
        key: String,
        state: co.timekettle.translation.offlinemodel.TmkOfflineModelPackageState,
        bytes: Long = 0,
        total: Long = -1,
        unzip: Double = 0.0,
    ) =
        TmkOfflineModelPackageInfo(
            key,
            "model",
            key,
            state,
            downloadedBytes = bytes,
            totalBytes = total,
            unzipProgress = unzip,
            localDirectory = "",
        )

    private fun aggregate(vararg packages: TmkOfflineModelPackageInfo) =
        AtomicDemoModelProgressMapper.aggregate(packages.toList())

    @Test
    fun usesByteWeightsAndOnlyReadyCanReachOneHundred() {
        assertEquals(
            .25f,
            aggregate(
                    packageInfo("a", DOWNLOADING, 100, 100),
                    packageInfo("b", DOWNLOADING, 0, 300),
                )
                .fraction,
        )
        assertEquals("99%", aggregate(packageInfo("a", DOWNLOADING, 100, 100)).percentage)
        assertEquals("100%", aggregate(packageInfo("a", READY)).percentage)
    }

    @Test
    fun unknownNonReadySizeIsIndeterminateButReadyUnknownSizeDoesNotPoisonProgress() {
        assertNull(aggregate(packageInfo("a", DOWNLOADING, 10, 0)).fraction)
        assertNull(
            aggregate(packageInfo("a", DOWNLOADING, 10, 100), packageInfo("b", NEEDS_DOWNLOAD))
                .fraction
        )
        assertEquals(
            "50%",
            aggregate(packageInfo("a", DOWNLOADING, 50, 100), packageInfo("b", READY)).percentage,
        )
    }

    @Test
    fun unzipHasSeparatePhaseAcrossReadyAndPendingDependencies() {
        val progress =
            aggregate(packageInfo("shared", READY), packageInfo("voice", UNZIPPING, unzip = .4))
        assertEquals(AtomicModelPhase.UNZIPPING, progress.phase)
        assertEquals("70%", progress.percentage)
        assertEquals("99%", aggregate(packageInfo("a", UNZIPPING, unzip = 1.0)).percentage)
        assertEquals(
            AtomicModelPhase.DOWNLOADING,
            aggregate(packageInfo("a", DOWNLOADING, 10, 100), packageInfo("b", UNZIPPING)).phase,
        )
    }

    @Test
    fun sharedDependencyAndReadyAbsorptionUseSdkKeys() {
        val shared = packageInfo("opaque/shared", NEEDS_DOWNLOAD)
        val mapper =
            AtomicDemoModelProgressMapper(
                mapOf(
                    "source" to listOf(shared, packageInfo("opaque/first", READY)),
                    "target" to listOf(shared, packageInfo("opaque/second", READY)),
                )
            )
        mapper.merge(listOf(packageInfo("opaque/shared", DOWNLOADING, 25, 100)))
        assertEquals(listOf("25%", "25%"), mapper.progress().values.map { it.percentage })
        mapper.merge(listOf(packageInfo("opaque/shared", READY)))
        mapper.merge(listOf(packageInfo("opaque/shared", DOWNLOADING, 5, 100)))
        assertTrue(mapper.progress().values.all { it.phase == AtomicModelPhase.READY })
    }

    @Test
    fun failedBatchStopsAffectedItemsWithoutContaminatingUnrelatedRows() {
        val mapper =
            AtomicDemoModelProgressMapper(
                mapOf(
                    "ASR" to listOf(packageInfo("asr", NEEDS_DOWNLOAD)),
                    "MT" to listOf(packageInfo("mt", DOWNLOADING, 50, 100)),
                    "TTS" to listOf(packageInfo("tts", NEEDS_DOWNLOAD)),
                )
            )
        mapper.finish(setOf("mt"), AtomicModelPhase.FAILED)
        assertEquals(AtomicModelPhase.FAILED, mapper.progress().getValue("MT").phase)
        assertEquals(AtomicModelPhase.PENDING, mapper.progress().getValue("ASR").phase)
        assertEquals(AtomicModelPhase.PENDING, mapper.progress().getValue("TTS").phase)
        assertFalse(mapper.progress().getValue("MT").active)
    }

    @Test
    fun failureWinsCancellationAndCancelledDoesNotSpin() {
        assertEquals(
            AtomicModelPhase.FAILED,
            aggregate(packageInfo("a", FAILED), packageInfo("b", CANCELLED)).phase,
        )
        assertFalse(aggregate(packageInfo("a", CANCELLED)).active)
        assertEquals("—%", aggregate(packageInfo("a", CANCELLED)).percentage)
    }
}
