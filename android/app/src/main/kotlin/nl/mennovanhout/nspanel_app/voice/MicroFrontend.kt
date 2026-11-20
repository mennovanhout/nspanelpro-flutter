package nl.mennovanhout.nspanel_app.voice

/** The JNI side of libnspanel_voice (android/app/src/main/cpp). */
internal object MicroFrontend {
    init {
        System.loadLibrary("nspanel_voice")
    }

    @JvmStatic external fun nativeCreate(): Long
    @JvmStatic external fun nativeDestroy(handle: Long)
    @JvmStatic external fun nativeProcess(handle: Long, samples: ShortArray, count: Int): FloatArray
}

/**
 * 16 kHz PCM in, microWakeWord features out: one 40-float slice per 10 ms.
 * Keeps its own state (noise estimate, gain), so one instance per stream.
 */
class FeatureExtractor : AutoCloseable {
    private var handle = MicroFrontend.nativeCreate().also {
        check(it != 0L) { "micro_frontend failed to initialise" }
    }

    /** Flattened slices, 40 floats each; empty until a 30 ms window is full. */
    fun process(samples: ShortArray, count: Int = samples.size): FloatArray {
        check(handle != 0L) { "closed" }
        return MicroFrontend.nativeProcess(handle, samples, count)
    }

    override fun close() {
        if (handle != 0L) {
            MicroFrontend.nativeDestroy(handle)
            handle = 0L
        }
    }

    companion object {
        const val FEATURES = 40
    }
}
