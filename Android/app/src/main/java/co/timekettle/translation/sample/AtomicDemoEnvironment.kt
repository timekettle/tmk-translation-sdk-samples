package co.timekettle.translation.sample

import android.app.Application
import co.timekettle.translation.Cancelable
import co.timekettle.translation.TmkAuthVerifyMode
import co.timekettle.translation.TmkTranslationSDK
import co.timekettle.translation.config.TmkTransChannelConfig
import co.timekettle.translation.config.TmkTranslationRoomConfig
import co.timekettle.translation.listener.AuthCallback
import co.timekettle.translation.listener.CreateChannelCallback
import co.timekettle.translation.listener.CreateRoomCallback
import co.timekettle.translation.listener.TmkTranslationListener
import co.timekettle.translation.model.TmkOfflineCapabilityScope
import co.timekettle.translation.offlinemodel.TmkOfflineModelDownloadListener
import co.timekettle.translation.offlinemodel.TmkOfflineModelPackageInfo

/** SDK boundary only; the ViewModel owns operation scopes, sequencing and lifetime. */
internal interface AtomicDemoEnvironment {
    val modelRoot: String

    fun initialize()

    fun verify(scope: TmkOfflineCapabilityScope, callback: AuthCallback)

    fun packages(scope: TmkOfflineCapabilityScope): List<TmkOfflineModelPackageInfo>

    fun download(scope: TmkOfflineCapabilityScope, listener: TmkOfflineModelDownloadListener)

    fun cancelDownload()

    fun createRoom(config: TmkTranslationRoomConfig, callback: CreateRoomCallback): Cancelable

    fun createChannel(
        config: TmkTransChannelConfig,
        listener: TmkTranslationListener,
        callback: CreateChannelCallback,
    ): Cancelable
}

internal class SdkAtomicDemoEnvironment(private val application: Application) :
    AtomicDemoEnvironment {
    override val modelRoot
        get() = TmkTranslationSDK.defaultOfflineModelRootDirectory(application)

    override fun initialize() =
        TmkTranslationSDK.sdkInit(application, SampleSdkConfig.globalConfig(application))

    override fun verify(scope: TmkOfflineCapabilityScope, callback: AuthCallback) =
        TmkTranslationSDK.verifyAuth(TmkAuthVerifyMode.OFFLINE, scope, callback)

    override fun packages(scope: TmkOfflineCapabilityScope) =
        TmkTranslationSDK.getOfflineModelPackageInfos(scope, modelRoot)

    override fun download(
        scope: TmkOfflineCapabilityScope,
        listener: TmkOfflineModelDownloadListener,
    ) = TmkTranslationSDK.downloadOfflineModels(scope, modelRoot, listener)

    override fun cancelDownload() = TmkTranslationSDK.cancelOfflineModelDownload()

    override fun createRoom(config: TmkTranslationRoomConfig, callback: CreateRoomCallback) =
        TmkTranslationSDK.createTmkTranslationRoom(config, callback)

    override fun createChannel(
        config: TmkTransChannelConfig,
        listener: TmkTranslationListener,
        callback: CreateChannelCallback,
    ) = TmkTranslationSDK.createTranslationChannel(application, config, listener, callback)
}
