package co.timekettle.translation.sample


import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaRecorder
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicReference

/** Business audio input, independent of SDK session state. A page owns one recorder. */
internal class DemoPcmRecorder {
    private class Session {
        val running = AtomicBoolean(true)
        @Volatile var recorder: AudioRecord? = null
    }

    private val active = AtomicReference<Session?>()

    fun start(onFrame: (ByteArray) -> Boolean, onError: (String) -> Unit) {
        val session = Session()
        if (!active.compareAndSet(null, session)) return
        AtomicDemoExecutionContext.capture.execute {
            var audio: AudioRecord? = null
            try {
                if (!session.running.get()) return@execute
                val min =
                    AudioRecord.getMinBufferSize(
                        16000,
                        AudioFormat.CHANNEL_IN_MONO,
                        AudioFormat.ENCODING_PCM_16BIT,
                    )
                check(min > 0) { "设备不支持 16kHz 单声道录音" }
                audio =
                    AudioRecord(
                        MediaRecorder.AudioSource.MIC,
                        16000,
                        AudioFormat.CHANNEL_IN_MONO,
                        AudioFormat.ENCODING_PCM_16BIT,
                        maxOf(min, 4096),
                    )
                check(audio.state == AudioRecord.STATE_INITIALIZED) { "麦克风初始化失败" }
                session.recorder = audio
                if (!session.running.get()) return@execute
                audio.startRecording()
                val buffer = ByteArray(640)
                while (session.running.get()) {
                    val count = audio.read(buffer, 0, buffer.size)
                    if (count < 0) error("麦克风读取失败：$count")
                    if (count > 0 && !onFrame(buffer.copyOf(count))) error("音频输入未被受理，请重新开始")
                }
            } catch (error: Exception) {
                if (session.running.get() && active.get() === session)
                    onError(error.message ?: "录音失败")
            } finally {
                session.running.set(false)
                session.recorder = null
                active.compareAndSet(session, null)
                runCatching { audio?.stop() }
                audio?.release()
            }
        }
    }

    fun stop() {
        val session = active.getAndSet(null) ?: return
        session.running.set(false)
        runCatching { session.recorder?.stop() }
    }
}
