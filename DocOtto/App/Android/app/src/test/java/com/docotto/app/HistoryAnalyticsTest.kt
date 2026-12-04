package com.docotto.app

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class HistoryAnalyticsTest {
    private val day = 24L * 60 * 60 * 1000
    private val now = 1_800_000_000_000L

    private fun session(daysAgo: Long, coolant: Double?) = ScanSession(
        timeMillis = now - daysAgo * day,
        codes = emptyList(),
        readings = coolant?.let { mapOf(ReadingType.COOLANT_TEMP to it) } ?: emptyMap(),
        sample = false,
    )

    @Test
    fun reportUsesOnlySessionsInTimeFrame() {
        val sessions = listOf(session(40, 300.0), session(20, 190.0), session(5, 210.0), session(1, null))
        val report = HistoryAnalytics.report(sessions, ReadingType.COOLANT_TEMP, TimeFrame.D30, now)!!
        assertEquals(listOf(190.0, 210.0), report.points.map { it.second }) // oldest first
        assertEquals(200.0, report.average, 1e-9)
        assertEquals(210.0, report.highest, 0.0)
        assertEquals(190.0, report.lowest, 0.0)
    }

    @Test
    fun reportIsNullWithoutData() {
        assertNull(HistoryAnalytics.report(listOf(session(1, null)), ReadingType.COOLANT_TEMP, TimeFrame.D7, now))
    }

    @Test
    fun sessionsAreNewestFirst() {
        val result = HistoryAnalytics.inTimeFrame(listOf(session(10, 1.0), session(2, 1.0), session(100, 1.0)), TimeFrame.D30, now)
        assertEquals(listOf(now - 2 * day, now - 10 * day), result.map { it.timeMillis })
    }
}
