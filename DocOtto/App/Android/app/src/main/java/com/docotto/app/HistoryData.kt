package com.docotto.app

import android.content.Context
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.docotto.diagnostics.Diagnostics
import org.json.JSONArray
import org.json.JSONObject
import java.util.concurrent.TimeUnit

// Historical Data Analytics (bare minimum, per the DocOtto Prototype document):
// past scan sessions, plus one reading charted over a chosen time frame.

/** One saved scan session. `readings` holds one average value per reading for that drive. */
data class ScanSession(
    val timeMillis: Long,
    val codes: List<String>,
    val readings: Map<ReadingType, Double>,
    val sample: Boolean,
)

enum class ReadingType(val title: String, val unit: String) {
    COOLANT_TEMP("Coolant temp", "°F"),
    ENGINE_RPM("Engine RPM", "rpm"),
    BATTERY_VOLTAGE("Battery voltage", "V"),
    SPEED("Speed", "mph"),
}

enum class TimeFrame(val title: String, val days: Long) {
    D7("7D", 7), D30("30D", 30), D90("90D", 90), Y1("1Y", 365),
}

data class ReadingReport(
    val points: List<Pair<Long, Double>>, // oldest first
    val average: Double,
    val highest: Double,
    val lowest: Double,
)

object HistoryAnalytics {
    fun inTimeFrame(sessions: List<ScanSession>, frame: TimeFrame, nowMillis: Long): List<ScanSession> {
        val cutoff = nowMillis - TimeUnit.DAYS.toMillis(frame.days)
        return sessions.filter { it.timeMillis >= cutoff }.sortedByDescending { it.timeMillis }
    }

    /** Returns null when no session in the time frame recorded this reading. */
    fun report(sessions: List<ScanSession>, reading: ReadingType, frame: TimeFrame, nowMillis: Long): ReadingReport? {
        val points = inTimeFrame(sessions, frame, nowMillis)
            .mapNotNull { s -> s.readings[reading]?.let { s.timeMillis to it } }
            .sortedBy { it.first }
        if (points.isEmpty()) return null
        val values = points.map { it.second }
        return ReadingReport(points, values.average(), values.max(), values.min())
    }
}

/** Clearly labeled sample sessions so the screens work before real logged drives exist. */
object SampleHistory {
    fun generate(nowMillis: Long): List<ScanSession> {
        val day = TimeUnit.DAYS.toMillis(1)
        return (0 until 12).map { i ->
            val daysAgo = 2L + i * 7 // one drive a week for ~12 weeks
            ScanSession(
                timeMillis = nowMillis - daysAgo * day,
                codes = when (i) { 0 -> listOf("P0128"); 4 -> listOf("P0171", "P0300"); else -> emptyList() },
                readings = mapOf(
                    ReadingType.COOLANT_TEMP to 188.0 + (11 - i) * 2.5 + (i % 3) * 3, // slowly rising
                    ReadingType.ENGINE_RPM to 1900.0 + (i % 4) * 120,
                    ReadingType.BATTERY_VOLTAGE to 14.1 - (i % 3) * 0.2,
                    ReadingType.SPEED to 28.0 + (i % 5) * 4,
                ),
                sample = true,
            )
        }
    }
}

/** Saves scan sessions on the phone (cloud sync can replace this later). */
class ScanHistoryStore(context: Context) {
    private val prefs = context.getSharedPreferences("docotto_history", Context.MODE_PRIVATE)

    var sessions: List<ScanSession> by mutableStateOf(load())
        private set

    fun record(scan: Diagnostics.EngineScan, sample: Boolean) {
        val session = ScanSession(scan.finishedAtMillis, scan.faultRead.faults.map { it.code }, emptyMap(), sample)
        save(sessions + session)
    }

    fun loadSampleHistory() = save(SampleHistory.generate(System.currentTimeMillis()) + sessions.filterNot { it.sample })

    fun clear() = save(emptyList())

    private fun save(list: List<ScanSession>) {
        sessions = list.sortedByDescending { it.timeMillis }.take(200)
        val array = JSONArray()
        sessions.forEach { s ->
            val readings = JSONObject()
            s.readings.forEach { (type, value) -> readings.put(type.name, value) }
            array.put(
                JSONObject().put("time", s.timeMillis).put("codes", JSONArray(s.codes))
                    .put("readings", readings).put("sample", s.sample),
            )
        }
        prefs.edit().putString("sessions", array.toString()).apply()
    }

    private fun load(): List<ScanSession> = runCatching {
        val array = JSONArray(prefs.getString("sessions", "[]"))
        (0 until array.length()).map { i ->
            val o = array.getJSONObject(i)
            val codes = o.getJSONArray("codes")
            val readings = o.optJSONObject("readings") ?: JSONObject()
            ScanSession(
                timeMillis = o.getLong("time"),
                codes = (0 until codes.length()).map { codes.getString(it) },
                readings = ReadingType.entries.filter { readings.has(it.name) }
                    .associateWith { readings.getDouble(it.name) },
                sample = o.optBoolean("sample"),
            )
        }
    }.getOrDefault(emptyList())
}
