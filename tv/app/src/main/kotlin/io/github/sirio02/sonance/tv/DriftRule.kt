package io.github.sirio02.sonance.tv

import kotlin.math.abs

/**
 * The phone's clock and the television's drift apart by a few frames a second. When the smoothed fill of the ring is well
 * away from the target, this asks for a few frames more or less at a time, at most 2 ms of them a second.
 *
 * One more case, a lump: after a hole in the network the late sound arrives all at once and would stay as delay for
 * minutes at that pace. When the ring never goes below the target by a wide margin for a whole second, the excess is cut once.
 */
class DriftRule(private val rate: Int, private val target: Int) {
    private val band = target / 5 // 30 ms of 150: start to correct
    private val settled = target / 20 // stop
    private val lump = target * 2 / 3 // 100 ms of 150: cut
    private val interval = STEP * 500 // one step each: 1/500 of the time, 2 ms a second

    private var smoothed = target.toDouble()
    private var correcting = false
    private var sinceStep = 0
    private var lowest = Int.MAX_VALUE
    private var window = 0

    fun restart(fill: Int) {
        smoothed = fill.toDouble()
        correcting = false
        sinceStep = 0
        lowest = Int.MAX_VALUE
        window = 0
    }

    /** Called once for every [frames] frames played. More than 0: frames to drop. Less than 0: frames to repeat. */
    fun step(fill: Int, frames: Int): Int {
        lowest = minOf(lowest, fill)
        window += frames
        if (window >= rate) {
            val excess = lowest - target
            lowest = Int.MAX_VALUE
            window = 0
            if (excess > lump) {
                restart(fill - excess)
                return excess
            }
        }

        smoothed += (fill - smoothed) * minOf(1.0, frames / (SMOOTHING_SECONDS * rate))
        val error = smoothed - target
        if (abs(error) > band) correcting = true
        if (abs(error) < settled) correcting = false
        sinceStep += frames
        if (!correcting || sinceStep < interval) return 0
        sinceStep = 0
        return if (error > 0) STEP else -STEP
    }

    companion object {
        const val STEP = 8
        private const val SMOOTHING_SECONDS = 2.0
    }
}
