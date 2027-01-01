package io.github.sirio02.sonance.tv

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class SoundQueueTest {
    private val rate = 48_000
    private val target = 7_200
    private val block = 240
    private val queue = SoundQueue(rate, target, block)
    private var given = 0L

    /** Every frame carries its own index, so that what comes out says where it was. */
    private fun sound(first: Long, frames: Int) = ShortArray(frames * 2) { value(first + it / 2) }

    private fun value(frame: Long) = (frame % 20_000 + 1).toInt().toShort()

    private fun take(): ShortArray = ShortArray(block * 2).also {
        queue.take(it)
        given += block
    }

    @Test
    fun waitsForTheTarget() {
        queue.push(0, sound(0, target - 1))
        assertTrue(take().all { it == 0.toShort() })
        assertEquals(Wire.UNKNOWN_FRAME, queue.streamFrameAt(0))
        queue.push(target - 1L, sound(target - 1L, 1))
        val first = take()
        assertEquals(value(0), first[0])
        assertEquals(value(239), first[479])
        assertEquals(0L, queue.streamFrameAt(240))
        assertEquals(239L, queue.streamFrameAt(479))
    }

    @Test
    fun countsAnEmptyRingOnceAndOnlyWhilePlaying() {
        queue.push(0, sound(0, target))
        repeat(32) { take() }
        assertEquals(0, queue.counts().underruns)

        queue.setPlaying(true)
        queue.push(target.toLong(), sound(target.toLong(), target))
        repeat(33) { take() }
        assertEquals(1, queue.counts().underruns)
    }

    @Test
    fun aPauseShorterThanTheTargetDoesNotHoldTheTail() {
        queue.push(0, sound(0, 480))
        repeat(29) { assertTrue(take().all { it == 0.toShort() }) }
        assertEquals(value(0), take()[0])
    }

    @Test
    fun aGapIsSilence() {
        queue.push(0, sound(0, target))
        take()
        queue.push(target + 480L, sound(target + 480L, 240))
        repeat(29) { take() }
        repeat(2) { assertTrue(take().all { it == 0.toShort() }) }
        assertEquals(target + 100L, queue.streamFrameAt(target + 100L))
        assertEquals(value(target + 480L), take()[0])
        assertEquals(target + 480L, queue.streamFrameAt(target + 480L))
    }

    @Test
    fun aGapAfterTheRingIsEmptyHasGoneByAlready() {
        queue.push(0, sound(0, target))
        repeat(31) { take() }
        queue.push(100_000, sound(100_000, target))
        val start = given
        assertEquals(value(100_000), take()[0])
        assertEquals(100_000L, queue.streamFrameAt(start))
    }

    @Test
    fun aLongGapDoesNotBecomeDelay() {
        queue.push(0, sound(0, target))
        take()
        queue.push(1_000_000, sound(1_000_000, 240))
        assertEquals(2 * target + 240, queue.counts().buffered)
    }

    @Test
    fun aFullRingDropsAndCounts() {
        queue.push(0, sound(0, rate * 2 + 100))
        assertEquals(100, queue.counts().dropped)
    }

    @Test
    fun dropsAFewFramesASecondWhenTooFull() {
        queue.setPlaying(true)
        var next = feed(0, target + 2_400)
        repeat(2_000) {
            take()
            next = feed(next, block)
        }
        val counts = queue.counts()
        assertTrue("dropped ${counts.dropped}", counts.dropped in 800..968)
        assertEquals(0, counts.inserted)
        assertEquals(0, counts.underruns)
        // Whatever was dropped, the last frame given is the one before the oldest that waits.
        assertEquals(next - counts.buffered - 1, queue.streamFrameAt(given - 1))
    }

    @Test
    fun repeatsAFewFramesASecondWhenTooEmpty() {
        queue.setPlaying(true)
        var next = feed(0, target)
        repeat(10) { take() }
        repeat(2_000) {
            take()
            next = feed(next, block)
        }
        val counts = queue.counts()
        assertTrue("inserted ${counts.inserted}", counts.inserted in 500..968)
        assertEquals(0, counts.dropped)
        assertEquals(0, counts.underruns)
    }

    @Test
    fun cutsALumpAtOnce() {
        queue.setPlaying(true)
        var next = feed(0, 24_000)
        repeat(300) {
            take()
            next = feed(next, block)
        }
        val counts = queue.counts()
        assertTrue("buffered ${counts.buffered}", counts.buffered in target - 300..target + 300)
        assertTrue("dropped ${counts.dropped}", counts.dropped > 16_000)
    }

    @Test
    fun aCorrectionIsNotHeardInASteadySound() {
        queue.setPlaying(true)
        val steady = ShortArray((target + 2_400) * 2) { 1_000 }
        queue.push(0, steady)
        var next = target + 2_400L
        repeat(400) {
            assertTrue(take().all { it == 1_000.toShort() })
            queue.push(next, ShortArray(block * 2) { 1_000 })
            next += block
        }
        assertTrue(queue.counts().dropped > 0)
    }

    private fun feed(first: Long, frames: Int): Long {
        queue.push(first, sound(first, frames))
        return first + frames
    }
}
