package com.docotto.app

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.Card
import androidx.compose.material3.FilterChip
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedCard
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale

private enum class HistoryPage { HOME, CHART_OPTIONS, REPORT, SESSIONS }
private enum class ViewFormat { CHART, TEXT }

private val dayFormat = DateTimeFormatter.ofPattern("EEE, MMM d · h:mm a", Locale.US)
private val shortFormat = DateTimeFormatter.ofPattern("MMM d", Locale.US)
private fun Long.format(f: DateTimeFormatter) = Instant.ofEpochMilli(this).atZone(ZoneId.systemDefault()).format(f)
private fun Double.oneDecimal() = String.format(Locale.US, if (this >= 100) "%.0f" else "%.1f", this)

/** History tab: choose Chart or Text, then view a reading report or the scan sessions. */
@Composable
fun HistoryScreen(history: ScanHistoryStore, modifier: Modifier = Modifier) {
    var page by rememberSaveable { mutableStateOf(HistoryPage.HOME) }
    var format by rememberSaveable { mutableStateOf(ViewFormat.CHART) }
    var reading by rememberSaveable { mutableStateOf(ReadingType.COOLANT_TEMP) }
    var frame by rememberSaveable { mutableStateOf(TimeFrame.D30) }

    BackHandler(enabled = page != HistoryPage.HOME) {
        page = if (page == HistoryPage.REPORT) HistoryPage.CHART_OPTIONS else HistoryPage.HOME
    }

    Column(
        modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(20.dp),
        verticalArrangement = Arrangement.spacedBy(14.dp),
    ) {
        if (page != HistoryPage.HOME) {
            TextButton(onClick = {
                page = if (page == HistoryPage.REPORT) HistoryPage.CHART_OPTIONS else HistoryPage.HOME
            }) { Text("‹ Back") }
        }
        val now = System.currentTimeMillis()
        when (page) {
            HistoryPage.HOME -> Home(history, format, onFormat = { format = it }) {
                page = if (format == ViewFormat.CHART) HistoryPage.CHART_OPTIONS else HistoryPage.SESSIONS
            }
            HistoryPage.CHART_OPTIONS -> ChartOptions(reading, frame, { reading = it }, { frame = it }) {
                page = HistoryPage.REPORT
            }
            HistoryPage.REPORT -> Report(HistoryAnalytics.report(history.sessions, reading, frame, now), reading, frame)
            HistoryPage.SESSIONS -> Sessions(HistoryAnalytics.inTimeFrame(history.sessions, frame, now), frame) { frame = it }
        }
    }
}

@Composable
private fun Title(title: String, subtitle: String) {
    Column {
        Text(title, style = MaterialTheme.typography.headlineMedium, fontWeight = FontWeight.Bold)
        Footnote(subtitle)
    }
}

@Composable
private fun Home(history: ScanHistoryStore, format: ViewFormat, onFormat: (ViewFormat) -> Unit, onContinue: () -> Unit) {
    Title("History", "Review past scans and spot trends over time.")

    if (history.sessions.isEmpty()) {
        Text("No scans yet. Run a scan from the Scan tab first.")
        Button(onClick = { history.loadSampleHistory() }) { Text("Explore with sample history") }
        return
    }

    Text("How do you want to view your data?", fontWeight = FontWeight.SemiBold)
    Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        FormatCard("Chart", "One reading over time", format == ViewFormat.CHART, Modifier.weight(1f)) { onFormat(ViewFormat.CHART) }
        FormatCard("Text", "Each scan session", format == ViewFormat.TEXT, Modifier.weight(1f)) { onFormat(ViewFormat.TEXT) }
    }

    Text("Recent scans", fontWeight = FontWeight.SemiBold)
    history.sessions.take(3).forEach { SessionCard(it) }

    Button(onClick = onContinue, modifier = Modifier.fillMaxWidth()) { Text("Continue") }
    Row {
        TextButton(onClick = { history.loadSampleHistory() }) { Text("Reload sample history") }
        TextButton(onClick = { history.clear() }) { Text("Clear history", color = MaterialTheme.colorScheme.error) }
    }
}

@Composable
private fun FormatCard(title: String, detail: String, selected: Boolean, modifier: Modifier, onClick: () -> Unit) {
    OutlinedCard(
        modifier.clickable(onClick = onClick),
        border = BorderStroke(if (selected) 2.dp else 1.dp,
            if (selected) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.outlineVariant),
    ) {
        Column(Modifier.padding(14.dp)) {
            Text(title, fontWeight = FontWeight.SemiBold)
            Footnote(detail)
        }
    }
}

@Composable
private fun ChartOptions(
    reading: ReadingType, frame: TimeFrame,
    onReading: (ReadingType) -> Unit, onFrame: (TimeFrame) -> Unit, onGenerate: () -> Unit,
) {
    Title("Chart options", "Pick what to plot and how far back to look.")
    Text("1  Choose a reading", fontWeight = FontWeight.SemiBold)
    ReadingType.entries.chunked(2).forEach { row ->
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            row.forEach { FilterChip(selected = reading == it, onClick = { onReading(it) }, label = { Text(it.title) }) }
        }
    }
    Text("2  Choose a time frame", fontWeight = FontWeight.SemiBold)
    TimeFrameChips(frame, onFrame)
    Button(onClick = onGenerate, modifier = Modifier.fillMaxWidth()) { Text("Generate report") }
}

@Composable
private fun TimeFrameChips(frame: TimeFrame, onFrame: (TimeFrame) -> Unit) {
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        TimeFrame.entries.forEach { FilterChip(selected = frame == it, onClick = { onFrame(it) }, label = { Text(it.title) }) }
    }
}

@Composable
private fun Report(report: ReadingReport?, reading: ReadingType, frame: TimeFrame) {
    Title(reading.title, "Last ${frame.days} days")
    if (report == null) {
        Text("No ${reading.title.lowercase()} data in this time frame. Try a longer time frame.")
        return
    }
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Stat("Average", report.average, reading.unit, Modifier.weight(1f))
        Stat("Highest", report.highest, reading.unit, Modifier.weight(1f))
        Stat("Lowest", report.lowest, reading.unit, Modifier.weight(1f))
    }
    Card(Modifier.fillMaxWidth()) {
        Column(Modifier.padding(16.dp)) {
            LineChart(report.points.map { it.second }, reading.title)
            Row {
                Footnote(report.points.first().first.format(shortFormat), Modifier.weight(1f))
                Footnote(report.points.last().first.format(shortFormat))
            }
        }
    }
    Footnote("${report.points.size} scan sessions. Sample readings until real drives are logged.")
}

@Composable
private fun Stat(label: String, value: Double, unit: String, modifier: Modifier) {
    Card(modifier) {
        Column(Modifier.padding(12.dp)) {
            Footnote(label)
            Text("${value.oneDecimal()} $unit", style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.Bold)
        }
    }
}

@Composable
private fun LineChart(values: List<Double>, label: String) {
    val color = MaterialTheme.colorScheme.primary
    Canvas(
        Modifier.fillMaxWidth().height(160.dp)
            .semantics { contentDescription = "$label over time: ${values.joinToString { it.oneDecimal() }}" },
    ) {
        val min = values.min()
        val range = (values.max() - min).takeIf { it > 0 } ?: 1.0
        fun point(i: Int) = Offset(
            x = if (values.size == 1) size.width / 2 else size.width * i / (values.size - 1),
            y = (size.height - (values[i] - min) / range * size.height).toFloat(),
        )
        val path = Path().apply {
            values.indices.forEach { i -> point(i).let { if (i == 0) moveTo(it.x, it.y) else lineTo(it.x, it.y) } }
        }
        drawPath(path, color, style = Stroke(width = 3.dp.toPx()))
        values.indices.forEach { drawCircle(color, 4.dp.toPx(), point(it)) }
    }
}

@Composable
private fun Sessions(sessions: List<ScanSession>, frame: TimeFrame, onFrame: (TimeFrame) -> Unit) {
    Title("Scan sessions", "Last ${frame.days} days · newest first")
    TimeFrameChips(frame, onFrame)
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Card(Modifier.weight(1f)) {
            Column(Modifier.padding(12.dp)) {
                Text("${sessions.size}", style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold)
                Footnote("Sessions")
            }
        }
        Card(Modifier.weight(1f)) {
            Column(Modifier.padding(12.dp)) {
                Text("${sessions.sumOf { it.codes.size }}", style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold)
                Footnote("Codes found")
            }
        }
    }
    if (sessions.isEmpty()) Text("No scan sessions in this time frame.")
    sessions.forEach { SessionCard(it) }
}

@Composable
private fun SessionCard(session: ScanSession) {
    Card(Modifier.fillMaxWidth()) {
        Column(Modifier.padding(14.dp)) {
            Row {
                Text(session.timeMillis.format(dayFormat), fontWeight = FontWeight.SemiBold, modifier = Modifier.weight(1f))
                if (session.sample) Text("SAMPLE", style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.primary)
            }
            Footnote(if (session.codes.isEmpty()) "No codes" else session.codes.joinToString("  "))
        }
    }
}
