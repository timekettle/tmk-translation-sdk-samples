package co.timekettle.translation.sample

import org.junit.Assert.assertEquals
import org.junit.Test

class SettingsVersionLabelTest {
    @Test
    fun sdkVersionLabel_usesSdkReportedVersion() {
        assertEquals(
            "TmkTranslationSDK v1.4.1-runtime",
            settingsSdkVersionLabel("1.4.1-runtime")
        )
    }
}
