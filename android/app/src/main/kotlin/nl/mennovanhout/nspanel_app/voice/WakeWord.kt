package nl.mennovanhout.nspanel_app.voice

import org.tensorflow.lite.DataType
import org.tensorflow.lite.Interpreter
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.roundToInt

/**
 * ESPHome's decision rule for microWakeWord: the mean of the last
 * `sliding_window_size` probabilities above `probability_cutoff`, both from
 * the model's JSON. After a detection, and right after starting, it stays
 * deaf for [refractory] inferences so one "hey sammy" is one wake, and the
 * model's streaming state has filled before its answers count.
 */
class SlidingWindow(
    private val size: Int,
    private val cutoff: Float,
    private val refractory: Int = 30,
) {
    private val recent = ArrayDeque<Float>(size)
    private var ignore = refractory

    fun add(probability: Float): Boolean {
        if (ignore > 0) {
            ignore--
            return false
        }
        if (recent.size == size) recent.removeFirst()
        recent.addLast(probability)
        if (recent.size < size || recent.average() <= cutoff) return false
        reset()
        return true
    }

    fun reset() {
        recent.clear()
        ignore = refractory
    }
}

/** Float feature -> the integer the model's input tensor wants. */
internal fun quantize(value: Float, scale: Float, zeroPoint: Int, type: DataType): Int {
    val q = (value / scale + zeroPoint).roundToInt()
    return when (type) {
        DataType.INT8 -> q.coerceIn(-128, 127)
        DataType.UINT8 -> q.coerceIn(0, 255)
        else -> q
    }
}

/**
 * One streaming microWakeWord model in LiteRT. Its input is `stride` slices
 * of 40 features ([1, stride, 40]); it keeps the rest of its context in its
 * own resource variables, so slices go in strictly in order, once.
 */
class WakeWordModel(model: ByteBuffer) : AutoCloseable {
    private val interpreter = Interpreter(model, Interpreter.Options().setNumThreads(1))
    private val inType: DataType
    private val inScale: Float
    private val inZero: Int
    private val outType: DataType
    private val outScale: Float
    private val outZero: Int
    private val input: ByteBuffer
    private val output: ByteBuffer
    private val inputValues: Int

    init {
        interpreter.allocateTensors()
        val i = interpreter.getInputTensor(0)
        inType = i.dataType()
        inScale = i.quantizationParams().scale.takeIf { it != 0f } ?: 1f
        inZero = i.quantizationParams().zeroPoint
        inputValues = i.shape().fold(1) { a, b -> a * b }
        input = ByteBuffer.allocateDirect(i.numBytes()).order(ByteOrder.nativeOrder())
        val o = interpreter.getOutputTensor(0)
        outType = o.dataType()
        outScale = o.quantizationParams().scale.takeIf { it != 0f } ?: 1f
        outZero = o.quantizationParams().zeroPoint
        output = ByteBuffer.allocateDirect(o.numBytes()).order(ByteOrder.nativeOrder())
    }

    private var filled = 0

    /**
     * Adds one 40-value slice from [features] at [offset]. Returns the
     * wake word probability (0..1) when the input filled up and the model
     * ran, else null.
     */
    fun add(features: FloatArray, offset: Int): Float? {
        for (k in 0 until FeatureExtractor.FEATURES) {
            val v = features[offset + k]
            when (inType) {
                DataType.FLOAT32 -> input.putFloat(v)
                else -> input.put(quantize(v, inScale, inZero, inType).toByte())
            }
            filled++
        }
        if (filled < inputValues) return null
        input.rewind()
        output.rewind()
        interpreter.run(input, output)
        input.clear()
        filled = 0
        output.rewind()
        return when (outType) {
            DataType.FLOAT32 -> output.getFloat()
            DataType.UINT8 -> ((output.get().toInt() and 0xff) - outZero) * outScale
            else -> (output.get().toInt() - outZero) * outScale
        }
    }

    override fun close() = interpreter.close()
}

/** PCM in, "it heard the wake word" out. */
class WakeWordDetector(
    model: ByteBuffer,
    cutoff: Float,
    windowSize: Int,
) : AutoCloseable {
    private val frontend = FeatureExtractor()
    private val net = WakeWordModel(model)
    private val window = SlidingWindow(windowSize, cutoff)

    /** The highest probability since the last [takePeak], for logging. */
    private var peak = 0f

    fun process(pcm: ShortArray, count: Int): Boolean {
        val features = frontend.process(pcm, count)
        var heard = false
        var i = 0
        while (i + FeatureExtractor.FEATURES <= features.size) {
            val p = net.add(features, i)
            if (p != null) {
                if (p > peak) peak = p
                if (window.add(p)) heard = true
            }
            i += FeatureExtractor.FEATURES
        }
        return heard
    }

    fun takePeak(): Float = peak.also { peak = 0f }

    /** Deaf for a moment, as after a detection: used after Sammy spoke. */
    fun quiet() = window.reset()

    override fun close() {
        frontend.close()
        net.close()
    }
}
