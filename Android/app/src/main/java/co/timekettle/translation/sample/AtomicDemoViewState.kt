package co.timekettle.translation.sample

import co.timekettle.translation.TmkAtomicMtLimits

/** Page rendering state; the ViewModel owns SDK calls and resource lifetimes. */
internal data class AtomicDemoViewState(
    val sourceLanguage: String,
    val targetLanguage: String,
    val objects: List<AtomicDemoObject>,
    val sourceText: String = "",
    val translatedText: String = "",
    val status: String = "先就绪对象，再独立测试",
    val ready: Boolean = false,
    val preparing: Boolean = false,
    val settingUp: Boolean = false,
    val updating: Boolean = false,
    val downloading: Boolean = false,
    val modelProgress: Map<String, AtomicModelProgress> = emptyMap(),
    val recording: Boolean = false,
    val preparingRecognition: Boolean = false,
    val recognitionActive: Boolean = false,
    val stream: Boolean = true,
    val error: String? = null,
    val mtInputRejected: Boolean = false,
    val translationUi: AtomicDemoRequestState = AtomicDemoRequestState(),
    val synthesisUi: AtomicDemoRequestState = AtomicDemoRequestState(),
    val synthesisSource: Boolean = false,
    val synthesisProgress: Float? = null,
    val synthesisTerminal: String? = null,
) {
    val mtInputCharacters: Int get() = sourceText.codePointCount(0, sourceText.length)
    val mtInputLimit: Int? get() = TmkAtomicMtLimits.maxInputCharacters(sourceLanguage)
    val mtInputCountLabel: String get() = mtInputLimit?.let { "$mtInputCharacters/$it" } ?: "$mtInputCharacters"
    val mtInputHint: String?
        get() = mtInputLimit?.takeIf { mtInputRejected || mtInputCharacters > it }
            ?.let { "原文最多${it}字符，请缩短后重试" }

    val setupBusy
        get() =
            preparing || settingUp || downloading || updating || objects.any { it.phase == "创建中" }

    val selectedCount
        get() = objects.count { it.selected }

    val selectedReadyCount
        get() = objects.count { it.selected && it.phase in listOf("可用", "使用中") }

    fun objectReady(capability: String, source: String = sourceLanguage, target: String = "") =
        objects.any {
            it.capability == capability &&
                it.source == source &&
                it.target == target &&
                it.phase in listOf("可用", "使用中")
        }

    fun objectPhase(capability: String, source: String = sourceLanguage, target: String = "") =
        objects
            .firstOrNull {
                it.capability == capability && it.source == source && it.target == target
            }
            ?.phase ?: "未配置"

    val synthesisProgressLabel: String
        get() {
            val phase =
                when (synthesisTerminal) {
                    "succeeded" -> "合成完成"
                    "cancelled" -> "已取消"
                    "failed" -> "合成失败"
                    "timed_out" -> "合成超时"
                    else ->
                        when {
                            synthesisUi.stopping -> "正在停止"
                            synthesisUi.audioFinished -> "音频输入结束"
                            synthesisUi.busy -> "合成中"
                            else -> return "尚未合成"
                        }
                }
            val progress =
                synthesisProgress?.let { "${(it * 100).toInt()}%" }
                    ?: if (synthesisUi.busy) "等待进度回调" else "未提供进度"
            return "$phase · $progress"
        }

    val requestsBusy
        get() = translationUi.busy || synthesisUi.busy

    val microphoneAction
        get() =
            AtomicDemoPolicy.microphoneAction(preparingRecognition, recording, recognitionActive)

    val microphoneLabel
        get() =
            when {
                preparingRecognition -> "准备中 · 点击取消"
                recording -> "点击停止"
                recognitionActive -> "结束中…"
                else -> "点击开始"
            }

    fun microphoneEnabled(configured: Boolean) =
        !updating && (!configured || microphoneAction != AtomicDemoRecognitionAction.WAIT)

    fun capabilityButtonEnabled(configured: Boolean) = !updating && (!configured || !requestsBusy)

    fun synthesisLoading(source: Boolean) = synthesisUi.loading && synthesisSource == source
}
