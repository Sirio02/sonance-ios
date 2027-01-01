package io.github.sirio02.sonance.tv

import org.junit.Assert.assertEquals
import org.junit.Test

class FrameMapTest {
    @Test
    fun followsRunsSilenceAndJumps() {
        val map = FrameMap()
        map.append(Wire.UNKNOWN_FRAME, 10)
        map.append(100, 5)
        map.append(105, 5) // goes on
        map.append(118, 4) // 8 frames dropped
        assertEquals(Wire.UNKNOWN_FRAME, map.frameAt(9))
        assertEquals(100L, map.frameAt(10))
        assertEquals(109L, map.frameAt(19))
        assertEquals(118L, map.frameAt(20))
        assertEquals(Wire.UNKNOWN_FRAME, map.frameAt(24))
        assertEquals(Wire.UNKNOWN_FRAME, map.frameAt(-1))
        assertEquals(10L, map.runAt(10))
        assertEquals(1L, map.runAt(23))
        assertEquals(0L, map.runAt(24))
    }

    @Test
    fun forgetsTheOldest() {
        val map = FrameMap(slots = 4)
        for (run in 0 until 10) map.append(run * 1_000L, 10)
        assertEquals(Wire.UNKNOWN_FRAME, map.frameAt(59))
        assertEquals(6_000L, map.frameAt(60))
        assertEquals(9_009L, map.frameAt(99))
    }
}
