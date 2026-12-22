package co.timekettle.translation.sample

import android.app.Application
import android.os.Handler
import android.os.Looper
import androidx.lifecycle.ViewModel
import co.timekettle.translation.Cancelable
import co.timekettle.translation.TmkAtomicAsr
import co.timekettle.translation.TmkAtomicMt
import co.timekettle.translation.TmkAtomicRequest
import co.timekettle.translation.TmkAtomicTts
import co.timekettle.translation.TmkRecognitionCallback
import co.timekettle.translation.TmkTranslationChannel
import co.timekettle.translation.TmkTranslationException
import co.timekettle.translation.config.*
import co.timekettle.translation.core.AbstractChannelEngine
import co.timekettle.translation.enums.*
import co.timekettle.translation.listener.*
import co.timekettle.translation.model.*
import co.timekettle.translation.model.Result
import co.timekettle.translation.offlinemodel.*
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow

/** UI and app-owned audio only. Channel owns the individual native resources. */
internal class AtomicDemoViewModel(
    private val application: Application,
    val mode: TmkAtomicMode,
    source: String,
    target: String,
    private val useRoom: Boolean = false,
    private val environment: AtomicDemoEnvironment = SdkAtomicDemoEnvironment(application),
) : ViewModel(), TmkTranslationListener {
    private val main = Handler(Looper.getMainLooper())
    private val mutableState =
        MutableStateFlow(
            AtomicDemoViewState(source, target, AtomicDemoPolicy.objects(mode.name, source, target))
        )
    val state = mutableState.asStateFlow()
    private val generation = AtomicDemoGeneration()
    private var channel: TmkTranslationChannel? = null
    private var room: TmkTranslationRoom? = null
    private var creation: Cancelable? = null
    private var roomCreation: Cancelable? = null
    private var languageUpdate: Cancelable? = null
    private val asrObjects = mutableMapOf<String, TmkAtomicAsr>()
    private val mtObjects = mutableMapOf<String, TmkAtomicMt>()
    private val ttsObjects = mutableMapOf<String, TmkAtomicTts>()
    private var recognition: TmkAtomicRequest? = null
    private var recognitionObject: TmkAtomicAsr? = null
    private var recognitionKey: String? = null
    private var translation: TmkAtomicRequest? = null
    private var translationKey: String? = null
    private var synthesis: TmkAtomicRequest? = null
    private var synthesisObject: TmkAtomicTts? = null
    private var synthesisKey: String? = null
    private var synthesisPcmFormat: AtomicDemoPcmFormat? = null

    private val recorder = DemoPcmRecorder()
    private val playback =
        DemoTtsPlaybackCoordinator(
            "AtomicDemo",
            DemoTtsScene.LISTEN,
            DemoTtsRuntime.OFFLINE,
            dropOldFrames = false,
            spoolDirectory = application.cacheDir,
            onPlaybackError = { error ->
                stopSpeech()
                fail("音频播放失败：${error.message}")
            },
        )
    @Volatile private var closed = false
    private var wantsRecording = false
    private var sdkInitialized = false
    // Environment operations have their own epoch; preparing/downloading must not invalidate
    // speech.
    @Volatile private var environmentEpoch = 0L
    @Volatile private var modelRefreshID = 0L
    private var preparationKeys: List<String> = emptyList()
    private var preparationRows: List<AtomicDemoObject> = emptyList()
    private var downloadStarted = false
    private var downloadCompleting = false
    private var downloadMapper: AtomicDemoModelProgressMapper? = null
    private var downloadPackageKeys: Set<String> = emptySet()
    private var downloadRowKeys: Set<String> = emptySet()

    private fun acceptsEnvironment(token: Long) = !closed && token == environmentEpoch

    private fun endEnvironment() {
        environmentEpoch++
        preparationKeys = emptyList()
        downloadStarted = false
        downloadCompleting = false
        update { it.copy(preparing = false, settingUp = false, downloading = false) }
    }

    private fun initializeEnvironment(): Boolean {
        if (sdkInitialized) return true
        return runCatching { environment.initialize() }
            .fold(
                onSuccess = {
                    sdkInitialized = true
                    true
                },
                onFailure = {
                    endEnvironment()
                    fail(SampleSdkConfig.buildInitErrorMessage(it))
                    false
                },
            )
    }

    private val modelRoot
        get() = environment.modelRoot

    private fun update(block: (AtomicDemoViewState) -> AtomicDemoViewState) {
        if (!closed) mutableState.value = block(mutableState.value)
    }

    private fun fail(message: String) {
        update { it.copy(error = message, status = message) }
    }

    fun dismissError() = update { it.copy(error = null) }

    fun capabilityAvailable(capability: String) = AtomicDemoPolicy.supports(mode.name, capability)

    fun setSourceText(text: String) {
        if (!state.value.requestsBusy && !state.value.recognitionActive)
            update { it.copy(sourceText = text, mtInputRejected = false,
                status = if (it.mtInputRejected) "原文已更新，可重试翻译" else it.status) }
    }

    fun setStream(value: Boolean) {
        if (!state.value.synthesisUi.busy) update { it.copy(stream = value) }
    }

    fun selectObject(key: String, selected: Boolean) {
        if (closed || state.value.setupBusy) return
        update {
            it.copy(
                objects =
                    it.objects.map { row ->
                        if (row.key == key) row.copy(selected = selected) else row
                    }
            )
        }
    }

    private fun phase(key: String?, value: String) {
        update {
            it.copy(
                objects =
                    it.objects.map { row -> if (row.key == key) row.copy(phase = value) else row }
            )
        }
    }

    fun invalidateModelStatusRefresh() {
        modelRefreshID++
    }

    /** Local inspection on opening object management; never authorizes or creates SDK resources. */
    fun refreshModelStatuses() {
        if (closed || state.value.setupBusy) return
        val refresh = ++modelRefreshID
        val environmentToken = environmentEpoch
        val requestToken = generation.current
        val initial = state.value
        val rows = initial.objects.toList()
        val keys = rows.map { it.key }
        fun acceptsRefresh(): Boolean =
            !closed &&
                refresh == modelRefreshID &&
                environmentToken == environmentEpoch &&
                generation.accepts(requestToken) &&
                !state.value.setupBusy &&
                state.value.sourceLanguage == initial.sourceLanguage &&
                state.value.targetLanguage == initial.targetLanguage &&
                state.value.objects.map { it.key } == keys

        if (!sdkInitialized) {
            runCatching { environment.initialize() }
                .onSuccess { sdkInitialized = true }
                .onFailure {
                    if (acceptsRefresh())
                        fail("本地模型检查失败：${SampleSdkConfig.buildInitErrorMessage(it)}")
                    return
                }
        }
        AtomicDemoExecutionContext.preparation.execute {
            if (closed || refresh != modelRefreshID || environmentToken != environmentEpoch)
                return@execute
            val result = runCatching {
                rows.associate { row -> row.key to environment.packages(atomicScope(listOf(row))) }
            }
            main.post {
                if (!acceptsRefresh()) return@post
                result
                    .onSuccess { packagesByRow ->
                        // A new disk snapshot replaces historical download failures/cancellation.
                        val progress = AtomicDemoModelProgressMapper(packagesByRow).progress()
                        update { it.copy(modelProgress = progress) }
                    }
                    .onFailure { fail("本地模型检查失败：${it.message.orEmpty()}") }
            }
        }
    }

    fun readySelected() =
        prepareObjects(state.value.objects.filter { it.selected }, createObjects = true)

    /** Compatibility entry point; normal UI prepares the environment with the first create. */
    fun prepare() =
        prepareObjects(state.value.objects.filter { it.selected }, createObjects = false)

    private fun prepareObjects(rows: List<AtomicDemoObject>, createObjects: Boolean) {
        if (closed || state.value.setupBusy) return
        val scope =
            runCatching { atomicScope(rows) }
                .getOrElse {
                    fail(it.message.orEmpty())
                    return
                }
        val token = ++environmentEpoch
        preparationRows = rows
        preparationKeys = if (createObjects) rows.map { it.key } else emptyList()
        update {
            it.copy(preparing = true, settingUp = createObjects, error = null, status = "正在验证对象授权…")
        }
        if (!initializeEnvironment()) return
        runCatching {
                environment.verify(
                    scope,
                    object : AuthCallback {
                        override fun onSuccess() {
                            if (acceptsEnvironment(token)) checkModels(scope, token)
                        }

                        override fun onError(errorId: Int, e: Exception) {
                            if (!acceptsEnvironment(token)) return
                            endEnvironment()
                            fail(e.message.orEmpty())
                        }
                    },
                )
            }
            .onFailure {
                if (acceptsEnvironment(token)) {
                    endEnvironment()
                    fail(it.message.orEmpty())
                }
            }
    }

    /**
     * Captured object keys survive asynchronous authorization without changing the UI selection.
     */
    private fun finishPreparation(token: Long) {
        if (!acceptsEnvironment(token)) return
        update { it.copy(preparing = false, status = "运行环境已就绪，请创建需要的对象") }
        if (!state.value.settingUp) {
            endEnvironment()
            return
        }
        val parent = channel ?: return
        val keys = preparationKeys
        fun next(index: Int) {
            if (!acceptsEnvironment(token) || channel !== parent) return
            if (index == keys.size) {
                val ready =
                    state.value.objects.count { it.key in keys && it.phase in listOf("可用", "使用中") }
                endEnvironment()
                update {
                    it.copy(
                        status =
                            if (ready == keys.size) "$ready/${keys.size} 项已可用，可独立测试"
                            else "$ready/${keys.size} 项可用；失败项可单独重试"
                    )
                }
                return
            }
            val row = state.value.objects.first { it.key == keys[index] }
            if (row.phase in listOf("可用", "使用中")) {
                next(index + 1)
                return
            }
            update { it.copy(status = "正在创建 ${row.label}（${index + 1}/${keys.size}）") }
            createObjectInternal(row.key) { next(index + 1) }
        }
        next(0)
    }

    private fun checkModels(scope: TmkOfflineCapabilityScope, token: Long) {
        AtomicDemoExecutionContext.preparation.execute {
            if (!acceptsEnvironment(token)) return@execute
            val result = runCatching { environment.packages(scope) }
            main.post {
                if (!acceptsEnvironment(token)) return@post
                result
                    .onSuccess { packages ->
                        if (
                            packages.isNotEmpty() &&
                                packages.all { it.state == TmkOfflineModelPackageState.READY }
                        ) {
                            update {
                                it.copy(
                                    modelProgress =
                                        it.modelProgress +
                                            preparationRows.associate { row ->
                                                row.key to
                                                    AtomicModelProgress(AtomicModelPhase.READY, 1f)
                                            }
                                )
                            }
                            if (channel != null) finishPreparation(token)
                            else if (useRoom && room == null) createRoom(token)
                            else createChannel(token)
                        } else {
                            update {
                                it.copy(
                                    modelProgress =
                                        it.modelProgress -
                                            preparationRows.map { row -> row.key }.toSet()
                                )
                            }
                            endEnvironment()
                            update { it.copy(status = "此对象缺少模型，请下载所选模型后重试创建") }
                        }
                    }
                    .onFailure {
                        endEnvironment()
                        fail(it.message.orEmpty())
                    }
            }
        }
    }

    fun downloadModels() {
        if (closed || state.value.setupBusy) return
        val rows = state.value.objects.toList()
        val scope =
            runCatching { atomicScope(rows.filter { it.selected }) }
                .getOrElse {
                    fail(it.message.orEmpty())
                    return
                }
        val token = ++environmentEpoch
        downloadMapper = null
        downloadPackageKeys = emptySet()
        downloadRowKeys = rows.filter { it.selected }.map { it.key }.toSet()
        update {
            it.copy(
                downloading = true,
                error = null,
                modelProgress = it.modelProgress - downloadRowKeys,
                status = "正在验证所选模型授权…",
            )
        }
        if (!initializeEnvironment()) return
        runCatching {
                environment.verify(
                    scope,
                    object : AuthCallback {
                        override fun onSuccess() {
                            if (!acceptsEnvironment(token)) return
                            AtomicDemoExecutionContext.preparation.execute {
                                if (!acceptsEnvironment(token)) return@execute
                                // Resolve each displayed row once, before downloading. No disk
                                // queries in progress callbacks.
                                val result = runCatching {
                                    rows.associate {
                                        it.key to environment.packages(atomicScope(listOf(it)))
                                    }
                                }
                                main.post {
                                    if (!acceptsEnvironment(token)) return@post
                                    result
                                        .onSuccess { packagesByRow ->
                                            downloadMapper =
                                                AtomicDemoModelProgressMapper(packagesByRow)
                                            downloadPackageKeys =
                                                rows
                                                    .filter { it.selected }
                                                    .flatMap { packagesByRow.getValue(it.key) }
                                                    .map { it.packageKey }
                                                    .toSet()
                                            updateModelProgress()
                                            download(scope, token)
                                        }
                                        .onFailure {
                                            finishDownloadFailure(0, it.message.orEmpty())
                                        }
                                }
                            }
                        }

                        override fun onError(errorId: Int, e: Exception) {
                            if (acceptsEnvironment(token))
                                finishDownloadFailure(errorId, e.message.orEmpty())
                        }
                    },
                )
            }
            .onFailure {
                if (acceptsEnvironment(token)) finishDownloadFailure(0, it.message.orEmpty())
            }
    }

    private fun updateModelProgress() {
        downloadMapper?.let { mapper -> update { it.copy(modelProgress = mapper.progress()) } }
    }

    private fun finishDownloadFailure(code: Int, message: String) {
        val cancelled = code == TmkTranslationException.ErrorCodes.REQUEST_CANCELLED
        val phase = if (cancelled) AtomicModelPhase.CANCELLED else AtomicModelPhase.FAILED
        if (downloadMapper == null) {
            update {
                it.copy(
                    modelProgress =
                        it.modelProgress +
                            downloadRowKeys.associateWith { AtomicModelProgress(phase, null) }
                )
            }
        } else {
            downloadMapper?.finish(downloadPackageKeys, phase)
            updateModelProgress()
        }
        endEnvironment()
        if (cancelled) update { it.copy(status = "模型下载已取消，可重试") } else fail(message)
    }

    fun cancelDownload() {
        if (!state.value.downloading || closed) return
        val started = downloadStarted
        finishDownloadFailure(TmkTranslationException.ErrorCodes.REQUEST_CANCELLED, "模型下载已取消")
        if (started) environment.cancelDownload()
    }

    private fun download(scope: TmkOfflineCapabilityScope, token: Long) {
        downloadStarted = true
        update { it.copy(status = "正在下载所选模型，进度见各对象") }
        runCatching {
                environment.download(
                    scope,
                    object : TmkOfflineModelDownloadListener {
                        override fun onOfflineModelEvent(name: String, args: Any?) {
                            if (
                                name == "offline_model_cancelled" &&
                                    acceptsEnvironment(token) &&
                                    !downloadCompleting
                            ) {
                                finishDownloadFailure(
                                    TmkTranslationException.ErrorCodes.REQUEST_CANCELLED,
                                    "模型下载已取消",
                                )
                            }
                        }

                        override fun onOfflineModelPackageInfosChanged(
                            packages: List<TmkOfflineModelPackageInfo>
                        ) {
                            if (!acceptsEnvironment(token) || downloadCompleting) return
                            downloadMapper?.merge(packages)
                            updateModelProgress()
                        }

                        override fun onOfflineModelReady() {
                            if (!acceptsEnvironment(token) || downloadCompleting) return
                            // SDK ownership ended before our asynchronous disk verification.
                            // Cancelling this
                            // page must not cancel a later download owned by another SDK consumer.
                            downloadStarted = false
                            downloadCompleting = true
                            AtomicDemoExecutionContext.preparation.execute {
                                if (!acceptsEnvironment(token)) return@execute
                                val result = runCatching { environment.packages(scope) }
                                main.post {
                                    if (!acceptsEnvironment(token)) return@post
                                    result
                                        .onSuccess { packages ->
                                            downloadMapper?.merge(packages)
                                            updateModelProgress()
                                            if (
                                                packages.isNotEmpty() &&
                                                    packages.all {
                                                        it.state ==
                                                            TmkOfflineModelPackageState.READY
                                                    }
                                            ) {
                                                endEnvironment()
                                                update { it.copy(status = "所选模型已就绪，可创建对象") }
                                            } else finishDownloadFailure(0, "模型尚未就绪，请重试下载")
                                        }
                                        .onFailure {
                                            finishDownloadFailure(0, it.message.orEmpty())
                                        }
                                }
                            }
                        }

                        override fun onOfflineModelError(code: Int, message: String) {
                            if (acceptsEnvironment(token) && !downloadCompleting)
                                finishDownloadFailure(code, message)
                        }
                    },
                )
            }
            .onFailure {
                if (acceptsEnvironment(token)) finishDownloadFailure(0, it.message.orEmpty())
            }
    }

    private fun createRoom(token: Long) {
        val s = state.value
        val options =
            TmkTranslationRoomConfig.Builder()
                .setMode(TranslationMode.OFFLINE)
                .setChannelScenario(Scenario.ATOMIC)
                .setSourceLang(s.sourceLanguage)
                .setTargetLang(s.targetLanguage)
                .build()
        roomCreation =
            environment.createRoom(
                options,
                object : CreateRoomCallback {
                    override fun onSuccess(room: TmkTranslationRoom) {
                        if (acceptsEnvironment(token)) {
                            this@AtomicDemoViewModel.room = room
                            createChannel(token)
                        }
                    }

                    override fun onError(errorId: Int, e: Exception) {
                        if (acceptsEnvironment(token)) {
                            endEnvironment()
                            fail(e.message.orEmpty())
                        }
                    }
                },
            )
    }

    private fun createChannel(token: Long) {
        val s = state.value
        val builder =
            TmkTransChannelConfig.Builder()
                .setMode(TranslationMode.OFFLINE)
                .setScenario(Scenario.ATOMIC)
                .setSourceLang(s.sourceLanguage)
                .setTargetLang(s.targetLanguage)
                .setAtomicConfig(TmkAtomicConfig(mode))
                .setAtomicExecutionContext(AtomicDemoExecutionContext)
                .setModelRootDirectory(modelRoot)
                .setSampleRate(16000)
                .setChannelNum(1)
        room?.let { builder.setRoom(it) }
        creation =
            environment.createChannel(
                builder.build(),
                this,
                object : CreateChannelCallback {
                    override fun onSuccess(channel: TmkTranslationChannel) {
                        if (!acceptsEnvironment(token)) {
                            channel.destroy()
                            return
                        }
                        this@AtomicDemoViewModel.channel = channel
                        creation = null
                        update { it.copy(ready = true, status = "Channel 已就绪") }
                        finishPreparation(token)
                    }

                    override fun onError(errorId: Int, e: Exception) {
                        if (acceptsEnvironment(token)) {
                            endEnvironment()
                            fail(e.message.orEmpty())
                        }
                    }
                },
            )
    }

    fun createObject(key: String) {
        if (closed || state.value.setupBusy) return
        val row = state.value.objects.firstOrNull { it.key == key } ?: return
        if (row.phase in listOf("创建中", "可用", "使用中")) return
        prepareObjects(listOf(row), createObjects = true)
    }

    private fun createObjectInternal(key: String, completion: (() -> Unit)? = null) {
        val parent =
            channel
                ?: run {
                    fail("请先准备所选模型并创建 Channel")
                    return
                }
        val row = state.value.objects.firstOrNull { it.key == key } ?: return
        if (row.phase == "创建中" || row.phase == "可用" || row.phase == "使用中") return
        val token = generation.current
        phase(key, "创建中")
        AtomicDemoExecutionContext.preparation.execute {
            if (closed || !generation.accepts(token)) return@execute
            val result = runCatching {
                when (row.capability) {
                    "ASR" -> parent.createAsr(row.source)
                    "MT" -> parent.createMt(row.source, row.target)
                    else -> parent.createTts(row.source)
                }
            }
            main.post {
                if (!generation.accepts(token) || channel !== parent) return@post
                result
                    .onSuccess { value ->
                        when (value) {
                            is TmkAtomicAsr -> asrObjects[key] = value
                            is TmkAtomicMt -> mtObjects[key] = value
                            is TmkAtomicTts -> ttsObjects[key] = value
                        }
                        phase(key, "可用")
                    }
                    .onFailure {
                        phase(key, "失败")
                        fail(it.message.orEmpty())
                    }
                completion?.invoke()
            }
        }
    }

    fun destroyObject(key: String) {
        if (closed || state.value.setupBusy) return
        val parent = channel ?: return
        val row = state.value.objects.firstOrNull { it.key == key } ?: return
        runCatching {
                when (row.capability) {
                    "ASR" -> {
                        if (recognitionKey == key) cancelRecognition()
                        parent.destroyAsr(row.source)
                        asrObjects.remove(key)
                    }
                    "MT" -> {
                        if (translationKey == key) translation?.cancel()
                        parent.destroyMt(row.source, row.target)
                        mtObjects.remove(key)
                    }
                    else -> {
                        if (synthesisKey == key) stopSpeech()
                        parent.destroyTts(row.source)
                        ttsObjects.remove(key)
                    }
                }
            }
            .onSuccess { phase(key, "已停用") }
            .onFailure { fail(it.message.orEmpty()) }
    }

    fun swapLanguages() {
        if (closed || state.value.setupBusy) return
        val parent =
            channel
                ?: run {
                    fail("请先创建 Channel")
                    return
                }
        generation.invalidate()
        val token = generation.current
        cancelRecognition()
        translation?.cancel()
        stopSpeech()
        val previous = state.value
        update { it.copy(updating = true, status = "正在中断任务并交换语向…") }
        languageUpdate =
            parent.updateLanguages(
                previous.targetLanguage,
                previous.sourceLanguage,
                object : ActionCallback {
                    override fun onSuccess(result: Result<Unit>) {
                        if (!generation.accepts(token) || channel !== parent) return
                        // SDK 已确认旧语向工作退出；解绑旧请求，拒绝迟到终态覆盖新语向。
                        restorePhase(recognitionKey)
                        restorePhase(translationKey)
                        restorePhase(synthesisKey)
                        recognition = null
                        recognitionObject = null
                        recognitionKey = null
                        translation = null
                        translationKey = null
                        synthesis = null
                        synthesisObject = null
                        synthesisKey = null
                        synthesisPcmFormat = null
                        update {
                            it.copy(
                                updating = false,
                                sourceLanguage = previous.targetLanguage,
                                targetLanguage = previous.sourceLanguage,
                                sourceText = previous.translatedText,
                                mtInputRejected = false,
                                translatedText = previous.sourceText,
                                status = "语向已更新；新对象请手动准备和创建",
                                synthesisProgress = null,
                                synthesisTerminal = null,
                                synthesisUi = AtomicDemoRequestState(),
                                translationUi = AtomicDemoRequestState(),
                                recording = false,
                                preparingRecognition = false,
                                recognitionActive = false,
                                synthesisSource = false,
                                objects = it.objects.map { row -> row.afterLanguageUpdate() },
                            )
                        }
                    }

                    override fun onError(errorId: Int, e: Exception) {
                        if (generation.accepts(token)) {
                            update {
                                it.copy(
                                    updating = false,
                                    objects = it.objects.map { row -> row.afterLanguageUpdate() },
                                )
                            }
                            fail(e.message.orEmpty())
                        }
                    }
                },
            )
    }

    fun toggleRecognition() {
        when (state.value.microphoneAction) {
            AtomicDemoRecognitionAction.START -> startRecognition()
            AtomicDemoRecognitionAction.STOP ->
                if (state.value.preparingRecognition) cancelRecognition() else stopRecognition()
            else -> Unit
        }
    }

    fun startRecognition() {
        if (!capabilityAvailable("ASR")) {
            fail(AtomicDemoPolicy.unavailableMessage)
            return
        }
        if (closed || state.value.setupBusy || recognition != null) return
        val key = "ASR:${state.value.sourceLanguage}"
        val target =
            asrObjects[key]
                ?: run {
                    fail("请先创建该语言 ASR 对象")
                    return
                }
        wantsRecording = true
        recognitionObject = target
        recognitionKey = key
        update { it.copy(sourceText = "", mtInputRejected = false, preparingRecognition = true, recognitionActive = true) }
        phase(key, "使用中")
        recognition =
            target.startRecognition(
                object : TmkRecognitionCallback {
                    override fun onReady(requestId: String) {
                        if (closed || !wantsRecording || recognitionObject !== target) {
                            target.cancelRecognition(requestId)
                            return
                        }
                        recorder.start(
                            { pcm -> pushAudioFrameData(target, requestId, pcm) },
                            { message ->
                                main.post {
                                    if (recognition?.requestId == requestId) {
                                        cancelRecognition()
                                        fail(message)
                                    }
                                }
                            },
                        )
                        update {
                            it.copy(recording = true, preparingRecognition = false, status = "正在识别")
                        }
                    }

                    override fun onError(requestId: String, code: Int, message: String) {
                        if (!closed && recognition?.requestId == requestId) fail(message)
                    }
                }
            )
    }

    private fun pushAudioFrameData(target: TmkAtomicAsr, requestId: String, pcm: ByteArray) =
        target.pushStreamAudioData(requestId, pcm)

    fun stopRecognition() {
        wantsRecording = false
        recorder.stop()
        val id = recognition?.requestId ?: return
        recognitionObject?.stopRecognition(id)
        update { it.copy(recording = false, preparingRecognition = false, status = "正在获取最终识别结果…") }
    }

    fun cancelRecognition() {
        wantsRecording = false
        recorder.stop()
        recognition?.let { recognitionObject?.cancelRecognition(it.requestId) }
        update { it.copy(recording = false, preparingRecognition = false, status = "正在取消识别…") }
    }

    fun translate() {
        if (!capabilityAvailable("MT")) {
            fail(AtomicDemoPolicy.unavailableMessage)
            return
        }
        if (closed || state.value.setupBusy || translation != null) return
        val s = state.value
        val key = "MT:${s.sourceLanguage}:${s.targetLanguage}"
        val target =
            mtObjects[key]
                ?: run {
                    fail("请先创建该语向 MT 对象")
                    return
                }
        if (s.sourceText.isBlank()) {
            fail("请输入原文")
            return
        }
        val request = target.translateText(s.sourceText)
        translationKey = key
        translation = request
        phase(key, "使用中")
        update { it.copy(translationUi = it.translationUi.submitted(request.requestId)) }
    }

    fun speak(source: Boolean) {
        if (!capabilityAvailable("TTS")) {
            fail(AtomicDemoPolicy.unavailableMessage)
            return
        }
        if (closed || state.value.setupBusy || synthesis != null) return
        val s = state.value
        val key = "TTS:${if(source)s.sourceLanguage else s.targetLanguage}"
        val target =
            ttsObjects[key]
                ?: run {
                    fail("请先创建该语言 TTS 对象")
                    return
                }
        val text = if (source) s.sourceText else s.translatedText
        if (text.isBlank()) {
            fail("没有可朗读文本")
            return
        }
        playback.release()
        playback.setActive(true)
        synthesisObject = target
        synthesisKey = key
        synthesisPcmFormat = null
        val request = target.startSynthesize(text, stream = s.stream)
        synthesis = request
        phase(key, "使用中")
        update {
            it.copy(
                synthesisUi = it.synthesisUi.submitted(request.requestId),
                synthesisSource = source,
                synthesisProgress = null,
                synthesisTerminal = null,
            )
        }
    }

    fun stopSpeech() {
        synthesis?.let { synthesisObject?.stopSynthesize(it.requestId) }
        playback.release()
        update { it.copy(synthesisUi = it.synthesisUi.stop()) }
    }

    override fun onRecognized(
        fromEngine: AbstractChannelEngine?,
        r: Result<String>?,
        isFinal: Boolean,
    ) {
        if (
            closed ||
                state.value.updating ||
                r?.extraData?.get("request_id") != recognition?.requestId ||
                recognition == null
        )
            return
        update { it.copy(sourceText = r?.data.orEmpty(), mtInputRejected = false) }
    }

    override fun onTranslate(
        fromEngine: AbstractChannelEngine?,
        r: Result<String>?,
        isFinal: Boolean,
    ) {
        val id = r?.extraData?.get("request_id") as? String
        if (closed || state.value.updating || !state.value.translationUi.acceptsResult(id)) return
        update {
            it.copy(
                translatedText = r?.data.orEmpty(),
                translationUi = it.translationUi.delivered(id),
            )
        }
    }

    override fun onAudioDataReceive(
        fromEngine: AbstractChannelEngine?,
        r: Result<String>?,
        data: ByteArray,
        channelCount: Int,
    ) {
        val id = r?.extraData?.get("request_id") as? String
        val admitted = !closed && !state.value.updating && state.value.synthesisUi.acceptsAudio(id)
        if (!admitted) return
        // Existing AudioTrack queue drains by itself; isLast closes input without clearing queued
        // PCM.
        if (data.isNotEmpty()) {
            val metadata = r?.extraData
            val format =
                AtomicDemoPolicy.pcmFormat(
                    metadata?.get("pcm_encoding") as? String,
                    (metadata?.get("sample_rate") as? Number)?.toInt(),
                    channelCount,
                    data.size,
                )
            val declaredChannels = (metadata?.get("channel_count") as? Number)?.toInt()
            if (
                format == null ||
                    declaredChannels != channelCount ||
                    (synthesisPcmFormat != null && synthesisPcmFormat != format)
            ) {
                stopSpeech()
                fail("不支持或发生变化的 PCM 格式")
                return
            }
            synthesisPcmFormat = format
            try {
                playback.handleAudioData(r, data, channelCount)
            } catch (error: java.io.IOException) {
                stopSpeech()
                fail("音频临时存储失败：${error.message}")
                return
            }
        }
        if (r?.isLast == true) playback.finishInput()
        val progress =
            (r?.extraData?.get("tts_progress") as? Number)?.toFloat()?.takeIf {
                it.isFinite() && it in 0f..1f
            }
        update {
            it.copy(
                synthesisUi = it.synthesisUi.audio(id, r?.isLast == true),
                synthesisProgress = progress ?: it.synthesisProgress,
                status = if (r?.isLast == true) "音频输入结束，播放器继续排空" else "正在播放",
            )
        }
    }

    override fun onEvent(eventName: String, args: Any?) {
        if (eventName != "offline_atomic_request") return
        val event = args as? Map<*, *> ?: return
        if (event["phase"] != "terminal") return
        val id = event["request_id"] as? String ?: return
        if (closed) return
        var matched = false
        var mtInputTooLong = false
        if (id == recognition?.requestId) {
            matched = true
            recorder.stop()
            wantsRecording = false
            recognition = null
            recognitionObject = null
            restorePhase(recognitionKey)
            recognitionKey = null
            update {
                it.copy(recording = false, preparingRecognition = false, recognitionActive = false)
            }
        }
        if (id == translation?.requestId) {
            matched = true
            translation = null
            restorePhase(translationKey)
            translationKey = null
            mtInputTooLong = event["status"] == "failed" &&
                (event["code"] as? Number)?.toInt() == co.timekettle.translation.TmkTranslationException.ErrorCodes.MT_INPUT_TOO_LONG
            update { it.copy(translationUi = it.translationUi.terminal(id), mtInputRejected = mtInputTooLong) }
            if (mtInputTooLong) update { it.copy(status = it.mtInputHint.orEmpty()) }
        }
        if (id == synthesis?.requestId) {
            matched = true
            if (event["status"] != "succeeded") playback.release()
            synthesis = null
            synthesisObject = null
            restorePhase(synthesisKey)
            synthesisKey = null
            update {
                it.copy(
                    synthesisUi = it.synthesisUi.terminal(id),
                    synthesisTerminal = event["status"] as? String,
                )
            }
        }
        if (matched && !mtInputTooLong && event["status"] in listOf("failed", "timed_out"))
            fail(event["message"]?.toString().orEmpty())
    }

    private fun restorePhase(key: String?) {
        update {
            it.copy(
                objects = it.objects.map { row -> if (row.key == key) row.afterTerminal() else row }
            )
        }
    }

    override fun onError(code: Int, msg: String) {
        // MT validation is rendered from the correlated terminal event beside the input.
        if (!closed && code != co.timekettle.translation.TmkTranslationException.ErrorCodes.MT_INPUT_TOO_LONG) fail(msg)
    }

    override fun onStateChanged(
        fromEngine: AbstractChannelEngine?,
        snapshot: TmkTranslationChannelStateSnapshot,
    ) = Unit

    fun close() {
        if (closed) return
        closed = true
        environmentEpoch++
        if (downloadStarted) environment.cancelDownload()
        downloadStarted = false
        generation.close()
        wantsRecording = false
        roomCreation?.cancel()
        creation?.cancel()
        languageUpdate?.cancel()
        recorder.stop()
        playback.release()
        channel?.destroy()
        asrObjects.clear()
        mtObjects.clear()
        ttsObjects.clear()
        recognition = null
        translation = null
        synthesis = null
        recognitionObject = null
        synthesisObject = null
        channel = null
        room = null
    }

    override fun onCleared() {
        close()
        super.onCleared()
    }
}
