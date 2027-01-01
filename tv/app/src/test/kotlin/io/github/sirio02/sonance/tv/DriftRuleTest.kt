package io.github.sirio02.sonance.tv

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class DriftRuleTest {
    private val rate = 48_000
    private val target = 7_200

    private fun tenSeconds(fill: (Int) -> Int): List<Int> {
        val rule = DriftRule(rate, target)
        rule.restart(target)
        return (0 until 2_000).map { rule.step(fill(it), 240) }.filter { it != 0 }
    }

    @Test
    fun leavesAnUnevenArrivalAlone() {
        assertEquals(emptyList<Int>(), tenSeconds { target - 2_000 + (it % 20) * 200 })
    }

    @Test
    fun neverMoreThanTwoMillisecondsASecond() {
        val drops = tenSeconds { target + 3_000 }
        assertTrue(drops.isNotEmpty() && drops.all { it == DriftRule.STEP })
        assertTrue(drops.sum() <= 10 * rate / 500)
        val repeats = tenSeconds { target - 3_000 }
        assertTrue(repeats.isNotEmpty() && repeats.all { it == -DriftRule.STEP })
    }

    @Test
    fun cutsOnlyWhatNeverDrains() {
        assertEquals(20_000, tenSeconds { if (it < 200) target + 20_000 else target }.max())
        assertTrue(tenSeconds { if (it % 100 == 50) target else target + 20_000 }.all { it == DriftRule.STEP })
    }
}
