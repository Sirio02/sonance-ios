package io.github.sirio02.sonance.tv

import org.junit.Assert.assertEquals
import org.junit.Test

class RecordClockTest {
    private val clock = RecordClock(48_000)

    @Test
    fun aStateWaitsForItsFrame() {
        clock.add(Message.State(0, 10f, 200f, true))
        clock.add(Message.State(4_800, 350f, 200f, true))
        assertEquals(0f, clock.angle(Wire.UNKNOWN_FRAME, 1), 0.01f)
        assertEquals(10f, clock.angle(0, 2), 0.01f)
        assertEquals(20f, clock.angle(2_400, 3), 0.01f)
        assertEquals(350f, clock.angle(4_800, 4), 0.01f)
        assertEquals(10f, clock.angle(9_600, 5), 0.01f)
    }

    @Test
    fun theLastStateOfAPauseIsTakenWhenTheSoundEnds() {
        clock.add(Message.State(0, 10f, 200f, true))
        clock.add(Message.State(4_800, 30f, 0f, false))
        assertEquals(20f, clock.angle(2_400, 1), 0.01f)
        assertEquals(30f, clock.angle(Wire.UNKNOWN_FRAME, 2), 0.01f)
        clock.add(Message.State(90_000, 30f, 200f, true))
        assertEquals(30f, clock.angle(Wire.UNKNOWN_FRAME, 500_000_000), 0.01f)
    }

    @Test
    fun aHoleInTheSoundDoesNotStopTheRecord() {
        clock.add(Message.State(0, 10f, 200f, true))
        assertEquals(10f, clock.angle(0, 1_000_000_000), 0.01f)
        assertEquals(30f, clock.angle(Wire.UNKNOWN_FRAME, 1_100_000_000), 0.01f)
    }
}
