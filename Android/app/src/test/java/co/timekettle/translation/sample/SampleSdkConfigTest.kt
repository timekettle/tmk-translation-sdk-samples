package co.timekettle.translation.sample

import co.timekettle.translation.config.TmkTransGlobalConfig
import co.timekettle.translation.config.TmkTranslationNetworkEnvironment
import org.junit.Assert.assertEquals
import org.junit.Test

class SampleSdkConfigTest {

    @Test
    fun deviceModelMarksDemoTrafficInEveryNetworkEnvironment() {
        for (environment in TmkTranslationNetworkEnvironment.entries) {
            val config = SampleSdkConfig.globalConfig(
                networkEnvironment = environment,
                appId = "test-id",
                appSecret = "test-credential",
            )

            assertEquals(environment, config.networkEnvironment)
            assertEquals(environment.baseURL, config.resolvedNetworkBaseURL)
            assertEquals(TmkTransGlobalConfig.TEST_DEVICE_MODEL, config.deviceModel)
        }
    }

    @Test
    fun deviceModelMarksDemoTrafficWithCustomNetworkBaseURL() {
        val config = SampleSdkConfig.globalConfig(
            networkEnvironment = TmkTranslationNetworkEnvironment.PRE,
            appId = "test-id",
            appSecret = "test-credential",
            customNetworkBaseURLEnabled = true,
            customNetworkBaseURL = " https://demo.example.test/ ",
        )

        assertEquals("https://demo.example.test/", config.resolvedNetworkBaseURL)
        assertEquals(TmkTransGlobalConfig.TEST_DEVICE_MODEL, config.deviceModel)
    }
}
