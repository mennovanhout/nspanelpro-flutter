package nl.mennovanhout.nspanel_app.voice

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.tensorflow.lite.DataType

class SlidingWindowTest {
    /** Feeds [n] probabilities of [p]; true when any of them detected. */
    private fun SlidingWindow.feed(p: Float, n: Int): Boolean {
        var heard = false
        repeat(n) { if (add(p)) heard = true }
        return heard
    }

    @Test
    fun deafDuringTheRefractoryPeriodAfterStart() {
        val w = SlidingWindow(size = 3, cutoff = 0.9f, refractory = 30)
        // 30 certain answers are ignored: the model's state is still filling
        assertFalse(w.feed(1f, 30))
        // then the window needs to fill before the mean counts
        assertFalse(w.add(1f))
        assertFalse(w.add(1f))
        assertTrue(w.add(1f))
    }

    @Test
    fun detectsOnlyWhenTheMeanExceedsTheCutoff() {
        val w = SlidingWindow(size = 4, cutoff = 0.9f, refractory = 0)
        // one loud spike among quiet ones is not a wake word
        assertFalse(w.add(0.1f))
        assertFalse(w.add(0.1f))
        assertFalse(w.add(1f))
        assertFalse(w.add(0.1f))
        // a mean of exactly the cutoff is not above it
        val edge = SlidingWindow(size = 2, cutoff = 0.5f, refractory = 0)
        assertFalse(edge.add(0.5f))
        assertFalse(edge.add(0.5f))
        assertTrue(edge.add(0.6f))
    }

    @Test
    fun resetsAfterADetection() {
        val w = SlidingWindow(size = 2, cutoff = 0.5f, refractory = 5)
        w.feed(0f, 5)
        assertFalse(w.add(1f))
        assertTrue(w.add(1f))
        // one "hey sammy" is one wake: deaf again, then an empty window
        assertFalse(w.feed(1f, 5))
        assertFalse(w.add(1f))
        assertTrue(w.add(1f))
    }

    @Test
    fun resetMakesItDeafAgain() {
        val w = SlidingWindow(size = 1, cutoff = 0.5f, refractory = 3)
        w.feed(0f, 3)
        w.reset() // after Sammy spoke
        assertFalse(w.feed(1f, 3))
        assertTrue(w.add(1f))
    }
}

class QuantizeTest {
    @Test
    fun int8RoundsAndClamps() {
        assertEquals(-128 + 10, quantize(1f, 0.1f, -128, DataType.INT8))
        assertEquals(-128 + 3, quantize(0.26f, 0.1f, -128, DataType.INT8)) // 2.6 -> 3
        assertEquals(-128 + 2, quantize(0.24f, 0.1f, -128, DataType.INT8)) // 2.4 -> 2
        assertEquals(127, quantize(1000f, 0.1f, -128, DataType.INT8))
        assertEquals(-128, quantize(-5f, 0.1f, -128, DataType.INT8))
    }

    @Test
    fun uint8RoundsAndClamps() {
        assertEquals(10, quantize(1f, 0.1f, 0, DataType.UINT8))
        assertEquals(255, quantize(1000f, 0.1f, 0, DataType.UINT8))
        assertEquals(0, quantize(-1f, 0.1f, 0, DataType.UINT8))
    }
}
