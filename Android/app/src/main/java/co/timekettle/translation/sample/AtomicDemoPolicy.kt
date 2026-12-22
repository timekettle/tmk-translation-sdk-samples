package co.timekettle.translation.sample

internal data class AtomicDemoObject(
    val capability: String,
    val source: String,
    val target: String = "",
    val selected: Boolean = false,
    val phase: String = "未创建",
) {
    val key
        get() = if (target.isEmpty()) "$capability:$source" else "$capability:$source:$target"

    fun afterLanguageUpdate() = if (phase == "创建中") copy(phase = "未创建") else this

    fun afterTerminal() = if (phase == "使用中") copy(phase = "可用") else this

    val label
        get() = if (target.isEmpty()) "$capability · $source" else "$capability · $source → $target"
}

internal data class AtomicDemoPcmFormat(val sampleRate: Int, val channels: Int)

internal object AtomicDemoPolicy {
    fun pcmFormat(
        encoding: String?,
        sampleRate: Int?,
        channels: Int,
        byteCount: Int,
    ): AtomicDemoPcmFormat? {
        if (
            encoding != "pcm_s16le" ||
                sampleRate == null ||
                sampleRate <= 0 ||
                channels !in 1..2 ||
                byteCount % (channels * 2) != 0
        )
            return null
        return AtomicDemoPcmFormat(sampleRate, channels)
    }

    const val unavailableMessage = "暂未配置此能力"

    fun supports(mode: String, capability: String) = mode == "ALL" || mode == capability

    fun objects(mode: String, source: String, target: String): List<AtomicDemoObject> =
        listOf(
                AtomicDemoObject("ASR", source, selected = true),
                AtomicDemoObject("ASR", target),
                AtomicDemoObject("MT", source, target, true),
                AtomicDemoObject("MT", target, source),
                AtomicDemoObject("TTS", source),
                AtomicDemoObject("TTS", target, selected = true),
            )
            .filter { supports(mode, it.capability) }
            .distinctBy { it.key }

    fun microphoneAction(preparing: Boolean, recording: Boolean, hasRequest: Boolean) =
        when {
            preparing || recording -> AtomicDemoRecognitionAction.STOP
            hasRequest -> AtomicDemoRecognitionAction.WAIT
            else -> AtomicDemoRecognitionAction.START
        }
}

/**
 * Main-thread operation epoch. SDK owns obsolete native resources; UI never destroys by stale code.
 */
internal class AtomicDemoGeneration {
    var current = 0L
        private set

    private var closed = false

    fun invalidate() {
        current++
    }

    fun accepts(value: Long) = !closed && current == value

    fun close() {
        closed = true
        invalidate()
    }
}

internal enum class AtomicDemoRecognitionAction {
    START,
    STOP,
    WAIT,
}

internal data class AtomicDemoRequestState(
    val requestId: String? = null,
    val loading: Boolean = false,
    val stopping: Boolean = false,
    val audioFinished: Boolean = false,
) {
    val busy
        get() = requestId != null

    fun submitted(id: String) = if (busy) this else AtomicDemoRequestState(id, true)

    fun matches(id: String?) = id != null && id == requestId

    fun acceptsResult(id: String?) = matches(id) && !stopping

    fun acceptsAudio(id: String?) = acceptsResult(id) && !audioFinished

    fun delivered(id: String?) = if (acceptsResult(id)) copy(loading = false) else this

    fun audio(id: String?, isLast: Boolean) =
        if (acceptsAudio(id)) copy(loading = false, audioFinished = audioFinished || isLast)
        else this

    fun stop() = if (busy) copy(loading = false, stopping = true) else this

    fun terminal(id: String?) = if (matches(id)) AtomicDemoRequestState() else this
}
