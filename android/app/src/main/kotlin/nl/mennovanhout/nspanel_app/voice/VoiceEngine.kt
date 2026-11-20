package nl.mennovanhout.nspanel_app.voice

import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaRecorder
import android.util.Log
import java.io.File
import java.io.FileInputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.channels.FileChannel

/**
 * The microphone. One thread reads 16 kHz mono PCM in 40 ms chunks and,
 * depending on what Dart asked for, either listens for the wake word or
 * forwards the audio for Home Assistant's speech-to-text - never both, so a
 * wake word spoken mid-sentence does not restart the conversation.
 *
 * Every callback runs on the audio thread; MainActivity hops to the main
 * thread before touching Flutter.
 */
class VoiceEngine(
    private val onWake: () -> Unit,
    private val onAudio: (ByteArray) -> Unit,
    private val onError: (String) -> Unit,
    private val onPeak: (Float) -> Unit = {},
) {
    @Volatile private var running = false
    @Volatile var streaming = false
    @Volatile var wakeEnabled = true
    @Volatile private var quietRequested = false
    private var thread: Thread? = null

    /**
     * Starts the microphone with the model at [modelPath] (a .tflite from
     * the app's files dir). [modelPath] null = no wake word: audio only
     * flows when Dart turns [streaming] on (tap to talk).
     */
    fun start(modelPath: String?, cutoff: Float, window: Int) {
        stop()
        running = true
        thread = Thread({ loop(modelPath, cutoff, window) }, "nspanel-voice").apply {
            priority = Thread.MAX_PRIORITY - 1
            start()
        }
    }

    fun stop() {
        running = false
        thread?.join(1000)
        thread = null
        streaming = false
    }

    /** Clears the detector's recent history, e.g. after Sammy spoke. */
    fun quiet() {
        quietRequested = true
    }

    private fun loadModel(path: String): ByteBuffer =
        FileInputStream(File(path)).use { s ->
            s.channel.map(FileChannel.MapMode.READ_ONLY, 0, s.channel.size())
        }

    private fun openRecord(bytes: Int): AudioRecord? {
        // VOICE_RECOGNITION: no AGC or noise suppression from the vendor,
        // which is what both the wake word model and STT were trained on.
        // MIC when the panel's HAL does not offer it.
        for (source in intArrayOf(MediaRecorder.AudioSource.VOICE_RECOGNITION, MediaRecorder.AudioSource.MIC)) {
            try {
                val r = AudioRecord(source, RATE, AudioFormat.CHANNEL_IN_MONO,
                    AudioFormat.ENCODING_PCM_16BIT, bytes)
                if (r.state == AudioRecord.STATE_INITIALIZED) return r
                r.release()
            } catch (e: Exception) {
                Log.w(TAG, "audio source $source: ${e.message}")
            }
        }
        return null
    }

    private fun loop(modelPath: String?, cutoff: Float, window: Int) {
        val detector = try {
            modelPath?.let { WakeWordDetector(loadModel(it), cutoff, window) }
        } catch (e: Throwable) {
            onError("wake word model: ${e.message}")
            null
        }
        val min = AudioRecord.getMinBufferSize(RATE, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT)
        val record = openRecord(maxOf(min, CHUNK * 2 * 8))
        if (record == null) {
            onError("microphone unavailable (is RECORD_AUDIO granted?)")
            detector?.close()
            running = false
            return
        }
        val pcm = ShortArray(CHUNK)
        val bytes = ByteBuffer.allocate(CHUNK * 2).order(ByteOrder.LITTLE_ENDIAN)
        var chunks = 0
        try {
            record.startRecording()
            while (running) {
                val n = record.read(pcm, 0, CHUNK)
                if (n <= 0) {
                    if (n < 0) {
                        onError("microphone read failed: $n")
                        break
                    }
                    continue
                }
                if (streaming) {
                    bytes.clear()
                    for (i in 0 until n) bytes.putShort(pcm[i])
                    onAudio(bytes.array().copyOf(n * 2))
                    continue
                }
                if (detector == null || !wakeEnabled) continue
                if (quietRequested) {
                    quietRequested = false
                    detector.quiet()
                }
                if (detector.process(pcm, n)) onWake()
                // once a minute, the loudest the model got: tuning the cutoff
                // is guesswork without it
                if (++chunks % 1500 == 0) onPeak(detector.takePeak())
            }
        } catch (e: Throwable) {
            onError("voice loop: ${e.message}")
        } finally {
            try { record.stop() } catch (_: Exception) {}
            record.release()
            detector?.close()
        }
    }

    companion object {
        const val RATE = 16000
        const val CHUNK = 640 // 40 ms
        private const val TAG = "nspanel-voice"
    }
}
