package com.docotto.app

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.Card
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedCard
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp

private enum class GaragePage { HOME, OVERVIEW, WARRANTY_RECALLS }

@Composable
fun GarageScreen(store: GarageStore, modifier: Modifier = Modifier) {
    var page by rememberSaveable { mutableStateOf(GaragePage.HOME) }
    var showAddVehicle by rememberSaveable { mutableStateOf(false) }

    BackHandler(enabled = page != GaragePage.HOME || showAddVehicle) {
        if (showAddVehicle) showAddVehicle = false else page = GaragePage.HOME
    }

    if (showAddVehicle) {
        AddVehicleScreen(
            onCancel = { showAddVehicle = false },
            onAdd = {
                store.addVehicle(it)
                showAddVehicle = false
                page = GaragePage.OVERVIEW
            },
            modifier = modifier,
        )
        return
    }

    Column(
        modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(20.dp),
        verticalArrangement = Arrangement.spacedBy(14.dp),
    ) {
        if (page != GaragePage.HOME) {
            TextButton(onClick = { page = GaragePage.HOME }) { Text("‹ Garage") }
        }
        when (page) {
            GaragePage.HOME -> GarageHome(
                store,
                onAdd = { showAddVehicle = true },
                onSelect = {
                    store.select(it)
                    page = GaragePage.OVERVIEW
                },
            )
            GaragePage.OVERVIEW -> VehicleOverview(
                store.activeVehicle,
                onWarranty = { page = GaragePage.WARRANTY_RECALLS },
            )
            GaragePage.WARRANTY_RECALLS -> WarrantyRecallsScreen(store.activeVehicle)
        }
    }
}

@Composable
private fun GarageHome(store: GarageStore, onAdd: () -> Unit, onSelect: (VehicleProfile) -> Unit) {
    Text("Garage", style = MaterialTheme.typography.headlineMedium, fontWeight = FontWeight.Bold)
    Text("Select a vehicle to view its care information, or add one with its VIN.")
    Button(onClick = onAdd, modifier = Modifier.fillMaxWidth()) { Text("Add vehicle") }
    Text("Your vehicles", fontWeight = FontWeight.SemiBold)
    store.vehicles.forEach { vehicle ->
        OutlinedCard(
            Modifier.fillMaxWidth().clickable { onSelect(vehicle) },
        ) {
            Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Row {
                    Text(vehicle.name, fontWeight = FontWeight.SemiBold, modifier = Modifier.weight(1f))
                    if (store.activeVehicle?.id == vehicle.id) {
                        Text("ACTIVE", color = MaterialTheme.colorScheme.primary, style = MaterialTheme.typography.labelSmall)
                    }
                }
                Text("VIN: ${vehicle.vin}", style = MaterialTheme.typography.bodySmall)
                if (vehicle.sampleData) Footnote("Sample vehicle profile")
            }
        }
    }
}

@Composable
private fun AddVehicleScreen(onCancel: () -> Unit, onAdd: (String) -> Unit, modifier: Modifier) {
    var vin by rememberSaveable { mutableStateOf("") }
    var error by rememberSaveable { mutableStateOf<String?>(null) }

    Column(
        modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(20.dp),
        verticalArrangement = Arrangement.spacedBy(14.dp),
    ) {
        Text("Add vehicle", style = MaterialTheme.typography.headlineMedium, fontWeight = FontWeight.Bold)
        Text("Enter the vehicle identification number (VIN). This prototype stores it locally.")
        OutlinedTextField(
            value = vin,
            onValueChange = {
                vin = it.filter(Char::isLetterOrDigit).uppercase().take(17)
                error = null
            },
            label = { Text("17-character VIN") },
            supportingText = { Text("${vin.length}/17 characters") },
            isError = error != null,
            keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Ascii),
            singleLine = true,
            modifier = Modifier.fillMaxWidth(),
        )
        error?.let { Text(it, color = MaterialTheme.colorScheme.error) }
        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            TextButton(onClick = onCancel) { Text("Cancel") }
            Button(onClick = {
                error = when {
                    vin.length != 17 -> "Enter exactly 17 letters or numbers for the VIN."
                    vin.any { it in "IOQ" } -> "VINs cannot contain the letters I, O, or Q."
                    else -> null
                }
                if (error == null) onAdd(vin)
            }) { Text("Save vehicle") }
        }
        Footnote("Vehicle details and care information are sample data until a future data source is connected.")
    }
}

@Composable
private fun VehicleOverview(vehicle: VehicleProfile?, onWarranty: () -> Unit) {
    if (vehicle == null) {
        Text("No active vehicle", style = MaterialTheme.typography.headlineMedium, fontWeight = FontWeight.Bold)
        Text("Return to Garage and select or add a vehicle.")
        return
    }
    Text("Vehicle overview", style = MaterialTheme.typography.headlineMedium, fontWeight = FontWeight.Bold)
    Text(vehicle.name, style = MaterialTheme.typography.titleLarge)
    Text("VIN: ${vehicle.vin}", style = MaterialTheme.typography.bodySmall)
    if (vehicle.sampleData) SampleBanner()

    Card(Modifier.fillMaxWidth()) {
        Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Metric("Odometer", vehicle.odometerMiles?.let { "$it mi" } ?: "Unavailable")
            Metric("Average MPG", vehicle.averageMpg?.let { "%.1f MPG".format(it) } ?: "Unavailable")
            Metric("Adapter status", vehicle.adapterStatus ?: "Unavailable")
        }
    }

    Text("Vehicle care", fontWeight = FontWeight.SemiBold)
    Button(onClick = onWarranty, modifier = Modifier.fillMaxWidth()) { Text("Warranty & Recalls") }
    OutlinedCard(Modifier.fillMaxWidth()) {
        Column(Modifier.padding(16.dp)) {
            Text("Maintenance", fontWeight = FontWeight.SemiBold)
            Footnote("Placeholder — maintenance planning will be added later.")
        }
    }
    OutlinedCard(Modifier.fillMaxWidth()) {
        Column(Modifier.padding(16.dp)) {
            Text("Repair log", fontWeight = FontWeight.SemiBold)
            Footnote("Placeholder — repair history will be added later.")
        }
    }
}

@Composable
private fun WarrantyRecallsScreen(vehicle: VehicleProfile?) {
    Text("Warranty & Recalls", style = MaterialTheme.typography.headlineMedium, fontWeight = FontWeight.Bold)
    Text(vehicle?.name ?: "No active vehicle")
    SampleBanner()
    Text(
        "This screen contains sample information for the prototype. It is not verified manufacturer or government data and does not indicate that a recall applies to this vehicle.",
        color = MaterialTheme.colorScheme.onSurfaceVariant,
        style = MaterialTheme.typography.bodySmall,
    )

    SectionTitle("Warranty coverage")
    if (vehicle?.warrantyCoverage.isNullOrEmpty()) {
        EmptyState("No sample warranty information is available for this vehicle.")
    } else {
        vehicle?.warrantyCoverage?.forEach { item ->
            Card(Modifier.fillMaxWidth()) {
                Column(Modifier.padding(16.dp)) {
                    Text(item.title, fontWeight = FontWeight.SemiBold)
                    Footnote(item.detail)
                }
            }
        }
    }

    SectionTitle("Recall notices")
    if (vehicle?.recalls.isNullOrEmpty()) {
        EmptyState("No sample recall notices are available. This is not a recall clearance or official VIN lookup.")
    } else {
        vehicle?.recalls?.forEach { notice ->
            Card(Modifier.fillMaxWidth()) {
                Column(Modifier.padding(16.dp)) {
                    Text(notice.title, fontWeight = FontWeight.SemiBold)
                    Footnote(notice.detail)
                }
            }
        }
    }
}

@Composable
private fun Metric(label: String, value: String) {
    Row {
        Text(label, modifier = Modifier.weight(1f))
        Text(value, fontWeight = FontWeight.SemiBold)
    }
}

@Composable
private fun SectionTitle(title: String) {
    HorizontalDivider(Modifier.padding(top = 8.dp))
    Text(title, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
}

@Composable
private fun EmptyState(message: String) {
    OutlinedCard(Modifier.fillMaxWidth()) {
        Text(message, Modifier.padding(16.dp), color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

@Composable
private fun SampleBanner() {
    Text("SAMPLE DATA — visual-only prototype", color = MaterialTheme.colorScheme.primary, fontWeight = FontWeight.Bold)
}
