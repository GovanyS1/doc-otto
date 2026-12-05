package com.docotto.app

import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.Card
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.docotto.diagnostics.Diagnostics
import com.docotto.diagnostics.DmeReader
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

private sealed interface ScanState {
    data object Idle : ScanState
    data object Running : ScanState
    data class Done(val scan: Diagnostics.EngineScan) : ScanState
    data class Failed(val message: String) : ScanState
}

@Composable
fun ScanScreen(history: ScanHistoryStore, garage: GarageStore, modifier: Modifier = Modifier) {
    var state by remember { mutableStateOf<ScanState>(ScanState.Idle) }
    val scope = rememberCoroutineScope()

    Column(
        modifier = modifier
            .fillMaxSize()
            .verticalScroll(rememberScrollState())
            .padding(20.dp),
        verticalArrangement = Arrangement.spacedBy(16.dp),
    ) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Image(
                painter = painterResource(R.drawable.docotto_logo),
                contentDescription = null,
                modifier = Modifier.size(56.dp),
            )
            Spacer(Modifier.width(12.dp))
            Column {
                Text("Doc Otto", style = MaterialTheme.typography.headlineMedium, fontWeight = FontWeight.Bold)
                Text("Vehicle diagnostics", color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }

        garage.activeVehicle?.let { vehicle ->
            Card(Modifier.fillMaxWidth()) {
                Column(Modifier.padding(16.dp)) {
                    Text("Active vehicle", fontWeight = FontWeight.SemiBold)
                    Text(vehicle.name)
                    Text("VIN: ${vehicle.vin}", style = MaterialTheme.typography.bodySmall)
                    Footnote("Manage vehicle details in Garage.")
                }
            }
        }

        Card(Modifier.fillMaxWidth()) {
            Text(
                "Bluetooth scanning will be enabled once the team picks a supported OBD adapter. " +
                    "Run the demo to see how results look. It uses the same diagnostic parser as a real scan.",
                modifier = Modifier.padding(16.dp),
                style = MaterialTheme.typography.bodyMedium,
            )
        }

        Button(
            onClick = {
                state = ScanState.Running
                scope.launch {
                    state = try {
                        val scan = withContext(Dispatchers.IO) {
                            DmeReader { DemoTransport() }.scan("Demo vehicle (sample data)")
                        }
                        history.record(scan, sample = true)
                        ScanState.Done(scan)
                    } catch (e: Exception) {
                        ScanState.Failed(e.message ?: e.javaClass.simpleName)
                    }
                }
            },
            enabled = state != ScanState.Running,
            modifier = Modifier.fillMaxWidth(),
        ) {
            Text(if (state is ScanState.Done) "Run demo again" else "Explore with sample data")
        }

        when (val current = state) {
            ScanState.Idle -> Unit
            ScanState.Running -> Row(verticalAlignment = Alignment.CenterVertically) {
                CircularProgressIndicator(Modifier.size(24.dp))
                Spacer(Modifier.width(12.dp))
                Text("Reading VIN and engine codes…")
            }
            is ScanState.Failed -> Text(
                "Scan failed: ${current.message}. Code status is unknown.",
                color = MaterialTheme.colorScheme.error,
            )
            is ScanState.Done -> ScanResult(current.scan)
        }
    }
}

@Composable
private fun ScanResult(scan: Diagnostics.EngineScan) {
    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Text("DEMO: sample data, not a real vehicle", color = MaterialTheme.colorScheme.primary, fontWeight = FontWeight.Bold)
        Text("VIN: ${scan.vin ?: "unavailable"}", fontFamily = FontFamily.Monospace)
        val faults = scan.faultRead.faults
        Text(
            if (faults.isEmpty()) "No engine codes reported." else "${faults.size} engine codes",
            style = MaterialTheme.typography.titleMedium,
        )
        faults.forEach { fault ->
            Card(Modifier.fillMaxWidth()) {
                Column(Modifier.padding(16.dp)) {
                    Text(fault.code, fontFamily = FontFamily.Monospace, style = MaterialTheme.typography.titleLarge)
                    Text(
                        fault.statusLabels().joinToString(" · "),
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
            }
        }
        Text(
            "Raw manufacturer codes, not generic P-codes.",
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
    }
}

@Composable
fun ComingSoonScreen(title: String, detail: String, modifier: Modifier = Modifier) {
    Column(
        modifier = modifier.fillMaxSize().padding(32.dp),
        verticalArrangement = Arrangement.Center,
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Text(title, style = MaterialTheme.typography.headlineMedium, fontWeight = FontWeight.Bold)
        Spacer(Modifier.size(8.dp))
        Text("Coming soon", color = MaterialTheme.colorScheme.primary, fontWeight = FontWeight.SemiBold)
        Spacer(Modifier.size(8.dp))
        Text(detail, color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}
