package io.github.sirio02.sonance.tv

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Test

class SampleRingTest {
    @Test
    fun goesRoundTheEnd() {
        val ring = SampleRing(5)
        ring.write(shortArrayOf(1, 2, 3, 4, 5, 6, 7, 8), 0, 4)
        ring.skip(3)
        ring.write(shortArrayOf(0, 0, 9, 10, 11, 12), 1, 2)
        ring.writeSilence(1)
        assertEquals(4, ring.fill)
        assertEquals(1, ring.free)
        val out = ShortArray(8) { -1 }
        ring.peek(0, out, 4)
        assertArrayEquals(shortArrayOf(7, 8, 9, 10, 11, 12, 0, 0), out)
        ring.peek(2, out, 2)
        assertArrayEquals(shortArrayOf(11, 12, 0, 0, 11, 12, 0, 0), out)
        assertEquals(4, ring.fill)
    }
}
