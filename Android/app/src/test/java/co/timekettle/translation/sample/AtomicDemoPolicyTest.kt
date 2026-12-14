package co.timekettle.translation.sample

import org.junit.Assert.*
import org.junit.Test

class AtomicDemoPolicyTest {
    @org.junit.Test
    fun defaultEntryOpensAllCapabilities() {
        val screen = AtomicDemoScreen(source = "zh-CN", target = "en-US")
        org.junit.Assert.assertEquals(co.timekettle.translation.enums.TmkAtomicMode.ALL, screen.mode)
    }

    @Test
    fun defaultsPrepareOnlyThreeObjects() {
        val rows = AtomicDemoPolicy.objects("ALL", "zh-CN", "en-US")
        assertEquals(6, rows.size)
        assertEquals(
            listOf("ASR:zh-CN", "MT:zh-CN:en-US", "TTS:en-US"),
            rows.filter { it.selected }.map { it.key },
        )
    }

    @Test
    fun mtOnlyNeverSelectsReverseOrOtherModules() {
        val rows = AtomicDemoPolicy.objects("MT", "zh-CN", "en-US")
        assertEquals(2, rows.size)
        assertEquals(listOf("MT:zh-CN:en-US"), rows.filter { it.selected }.map { it.key })
    }

    @Test
    fun staleCreateCannotReplaceAfterSwapOrClose() {
        val gate = AtomicDemoGeneration()
        val first = gate.current
        gate.invalidate()
        assertFalse(gate.accepts(first))
        assertTrue(gate.accepts(gate.current))
        val second = gate.current
        gate.close()
        assertFalse(gate.accepts(second))
    }

    @Test
    fun emptyLastFrameEndsInputButTerminalOwnsRequestAdmission() {
        var request = AtomicDemoRequestState().submitted("tts1")
        assertFalse(request.audioFinished)
        request = request.audio("tts1", true)
        assertTrue(request.audioFinished)
        assertTrue(request.busy)
        assertEquals(request, request.terminal("old"))
        assertFalse(request.terminal("tts1").busy)
    }

    @Test
    fun stoppingFiltersLateFramesAndOldTerminal() {
        val request = AtomicDemoRequestState().submitted("one").stop()
        assertFalse(request.acceptsResult("one"))
        assertTrue(request.terminal("other").busy)
    }

    @Test
    fun destroyedObjectStaysDisabledWhenItsTerminalArrives() {
        val destroyed = AtomicDemoObject("ASR", "zh-CN", phase = "已停用")
        assertEquals("已停用", destroyed.afterTerminal().phase)
        assertEquals("可用", destroyed.copy(phase = "使用中").afterTerminal().phase)
    }

    @Test
    fun lastFrameRejectsFurtherAudioBeforeTerminal() {
        val finished = AtomicDemoRequestState().submitted("tts1").audio("tts1", true)
        assertFalse(finished.acceptsAudio("tts1"))
        assertTrue(finished.busy)
        assertEquals(finished, finished.audio("tts1", false))
    }

    @Test
    fun cancelledPermissionIntentCannotStartANewRecordingRound() {
        val intent = AtomicDemoGeneration()
        intent.invalidate()
        val first = intent.current
        intent.invalidate() // cancelled while permission dialog was pending
        intent.invalidate()
        val second = intent.current
        assertFalse(intent.accepts(first))
        assertTrue(intent.accepts(second))
        intent.close()
        assertFalse(intent.accepts(second))
    }

    @Test
    fun failedLanguageUpdateDoesNotLeaveDiscardedCreationPending() {
        val row = AtomicDemoObject("ASR", "zh-CN", phase = "创建中")
        assertEquals("未创建", row.afterLanguageUpdate().phase)
        assertEquals("可用", row.copy(phase = "可用").afterLanguageUpdate().phase)
    }

    @Test
    fun pcmFormatPreservesNativeRateAndRejectsUnknownOrMisalignedAudio() {
        assertEquals(
            AtomicDemoPcmFormat(22050, 1),
            AtomicDemoPolicy.pcmFormat("pcm_s16le", 22050, 1, 640),
        )
        assertNull(AtomicDemoPolicy.pcmFormat("float32", 22050, 1, 640))
        assertNull(AtomicDemoPolicy.pcmFormat("pcm_s16le", 0, 1, 640))
        assertNull(AtomicDemoPolicy.pcmFormat("pcm_s16le", 22050, 1, 3))
        assertNull(AtomicDemoPolicy.pcmFormat("pcm_s16le", 22050, 0, 640))
    }
}
