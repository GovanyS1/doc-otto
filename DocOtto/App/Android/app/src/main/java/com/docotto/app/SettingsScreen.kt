package com.docotto.app

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.RadioButton
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp

/** Settings tab (Use Case 6). Mirrors the iOS Settings sections. */
@Composable
fun SettingsScreen(settings: AppSettings, modifier: Modifier = Modifier) {
    var showDatabase by rememberSaveable { mutableStateOf(false) }
    if (showDatabase) {
        DatabaseDemoScreen(settings, onBack = { showDatabase = false }, modifier = modifier)
        return
    }

    var confirmingReset by rememberSaveable { mutableStateOf(false) }
    val uriHandler = LocalUriHandler.current
    val context = LocalContext.current
    val version = remember(context) {
        runCatching { context.packageManager.getPackageInfo(context.packageName, 0).versionName }
            .getOrNull() ?: "?"
    }

    Column(
        modifier
            .fillMaxSize()
            .verticalScroll(rememberScrollState())
            .padding(vertical = 8.dp),
    ) {
        Text(
            "Settings",
            style = MaterialTheme.typography.headlineMedium,
            fontWeight = FontWeight.Bold,
            modifier = Modifier.padding(horizontal = 20.dp, vertical = 12.dp),
        )

        SectionHeader("Display")
        AppearanceMode.entries.forEach { mode ->
            ChoiceRow(mode.title, selected = settings.appearance == mode) { settings.appearance = mode }
        }
        Row(
            Modifier
                .fillMaxWidth()
                .clickable { settings.keepScreenAwake = !settings.keepScreenAwake }
                .padding(horizontal = 20.dp, vertical = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Column(Modifier.weight(1f)) {
                Text("Keep screen awake")
                Footnote("Stops the phone from sleeping while Doc Otto is open, so a scan isn't interrupted.")
            }
            Switch(checked = settings.keepScreenAwake, onCheckedChange = { settings.keepScreenAwake = it })
        }

        SectionHeader("Units")
        Text("Distance & speed", Modifier.padding(horizontal = 20.dp, vertical = 4.dp), fontWeight = FontWeight.Medium)
        DistanceUnit.entries.forEach { unit ->
            ChoiceRow(unit.title, selected = settings.distanceUnit == unit) { settings.distanceUnit = unit }
        }
        Text("Temperature", Modifier.padding(horizontal = 20.dp, vertical = 4.dp), fontWeight = FontWeight.Medium)
        TemperatureUnit.entries.forEach { unit ->
            ChoiceRow(unit.title, selected = settings.temperatureUnit == unit) { settings.temperatureUnit = unit }
        }
        Text(
            "Preview: ${settings.formatSpeed(100.0)} · ${settings.formatTemperature(90.0)}",
            Modifier.padding(horizontal = 20.dp, vertical = 8.dp),
        )
        Footnote("Used by Live data and History.", Modifier.padding(horizontal = 20.dp))

        SectionHeader("Developer")
        NavRow("Central database", if (settings.databaseKey == null) "Key not set" else "Key saved") {
            showDatabase = true
        }

        SectionHeader("About")
        NavRow("Version", version) {}
        NavRow("Source on GitHub", "github.com/GovanyS1/doc-otto") {
            uriHandler.openUri("https://github.com/GovanyS1/doc-otto")
        }
        TextButton(onClick = { confirmingReset = true }, modifier = Modifier.padding(horizontal = 8.dp)) {
            Text("Reset settings to defaults", color = MaterialTheme.colorScheme.error)
        }
    }

    if (confirmingReset) {
        AlertDialog(
            onDismissRequest = { confirmingReset = false },
            title = { Text("Reset display and unit settings?") },
            text = { Text("The saved database key is not affected.") },
            confirmButton = {
                TextButton(onClick = {
                    settings.resetToDefaults()
                    confirmingReset = false
                }) { Text("Reset", color = MaterialTheme.colorScheme.error) }
            },
            dismissButton = { TextButton(onClick = { confirmingReset = false }) { Text("Cancel") } },
        )
    }
}

@Composable
private fun SectionHeader(title: String) {
    HorizontalDivider(Modifier.padding(top = 12.dp))
    Text(
        title,
        color = MaterialTheme.colorScheme.primary,
        style = MaterialTheme.typography.titleSmall,
        modifier = Modifier.padding(start = 20.dp, end = 20.dp, top = 16.dp, bottom = 4.dp),
    )
}

@Composable
private fun ChoiceRow(label: String, selected: Boolean, onSelect: () -> Unit) {
    Row(
        Modifier
            .fillMaxWidth()
            .selectable(selected = selected, onClick = onSelect, role = Role.RadioButton)
            .padding(horizontal = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        RadioButton(selected = selected, onClick = null)
        Text(label, Modifier.padding(start = 8.dp))
    }
}

@Composable
private fun NavRow(title: String, subtitle: String, onClick: () -> Unit) {
    Column(
        Modifier
            .fillMaxWidth()
            .clickable(onClick = onClick)
            .padding(horizontal = 20.dp, vertical = 12.dp),
    ) {
        Text(title)
        Footnote(subtitle)
    }
}

@Composable
fun Footnote(text: String, modifier: Modifier = Modifier) {
    Text(
        text,
        modifier = modifier,
        style = MaterialTheme.typography.bodySmall,
        color = MaterialTheme.colorScheme.onSurfaceVariant,
    )
}
