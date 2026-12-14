package co.timekettle.translation.sample

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class AtomicHomeScreenTest {
    @Test
    fun atomicScenarioIsListedAfterOneToOneWithModeIndependentTitle() {
        assertEquals(listOf("LISTEN", "ONE_TO_ONE", "ATOMIC"), ScenarioType.entries.map { it.name })
        assertEquals("原子能力", ScenarioType.ATOMIC.label)
    }

    @Test
    fun atomicSelectionForcesOfflineAndDisablesEveryOtherMode() {
        val atomic = ScenarioType.ATOMIC
        for (concurrentSupported in listOf(false, true)) {
            val allowed = homeAllowedModes(atomic, concurrentSupported)
            assertEquals(listOf(ModeId.OFFLINE), allowed)
            for (previous in listOf(ModeId.ONLINE, ModeId.OFFLINE, ModeId.CONCURRENT_ONE_TO_ONE, ModeId.AUTO, ModeId.MIX)) {
                assertEquals(ModeId.OFFLINE, resolveHomeMode(allowed, previous))
                assertEquals(previous == ModeId.OFFLINE, isHomeModeEnabled(allowed, previous))
            }
        }
        for (scenario in listOf(ScenarioType.LISTEN, ScenarioType.ONE_TO_ONE)) {
            val restored = homeAllowedModes(scenario, true)
            assertTrue(isHomeModeEnabled(restored, ModeId.ONLINE))
            assertEquals(ModeId.OFFLINE, resolveHomeMode(restored, ModeId.OFFLINE))
        }
    }

    @Test
    fun atomicStartRoutesToAllCapabilitiesWithSelectedLanguages() {
        val destination = resolveScreen(ScenarioType.ATOMIC, ModeId.OFFLINE, "zh-CN", "en-US")
        assertTrue(destination is AtomicDemoScreen)
        val atomic = destination as AtomicDemoScreen
        assertEquals(co.timekettle.translation.enums.TmkAtomicMode.ALL, atomic.mode)
        assertEquals("zh-CN", atomic.source)
        assertEquals("en-US", atomic.target)
    }
}
