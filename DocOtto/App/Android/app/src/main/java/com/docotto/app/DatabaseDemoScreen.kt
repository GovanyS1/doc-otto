package com.docotto.app

import androidx.activity.compose.BackHandler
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
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.Card
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/**
 * Settings > Developer > Central database.
 * Demonstrates saving to and retrieving from the team's Supabase database.
 */
@Composable
fun DatabaseDemoScreen(settings: AppSettings, onBack: () -> Unit, modifier: Modifier = Modifier) {
    BackHandler(onBack = onBack)

    var keyDraft by remember { mutableStateOf("") }
    var rows by remember { mutableStateOf<List<DemoRow>>(emptyList()) }
    var lastInserted by remember { mutableStateOf<DemoRow?>(null) }
    var status by remember { mutableStateOf("Not connected yet.") }
    var working by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    val scope = rememberCoroutineScope()

    fun launchDb(label: String, block: suspend (SupabaseDemoClient) -> Unit) {
        val key = settings.databaseKey ?: return
        working = true
        error = null
        status = label
        scope.launch {
            try {
                block(SupabaseDemoClient(key))
            } catch (e: Exception) {
                status = "Failed."
                error = e.message ?: e.javaClass.simpleName
            } finally {
                working = false
            }
        }
    }

    Column(
        modifier
            .fillMaxSize()
            .verticalScroll(rememberScrollState())
            .padding(20.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        TextButton(onClick = onBack) { Text("‹ Settings") }
        Text("Central database", style = MaterialTheme.typography.headlineSmall, fontWeight = FontWeight.Bold)

        Card(Modifier.fillMaxWidth()) {
            Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text("Project: uvzzitjxbgkgzwoibbnj.supabase.co", style = MaterialTheme.typography.bodySmall)
                Text("Table: public.${SupabaseDemoClient.TABLE}", style = MaterialTheme.typography.bodySmall)
                Text(
                    "Key: ${if (settings.databaseKey == null) "Not set" else "Saved on this phone"}",
                    style = MaterialTheme.typography.bodySmall,
                )
            }
        }

        OutlinedTextField(
            value = keyDraft,
            onValueChange = { keyDraft = it },
            label = { Text("Supabase publishable key") },
            placeholder = { Text("sb_publishable_…") },
            singleLine = true,
            visualTransformation = PasswordVisualTransformation(),
            keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password),
            modifier = Modifier.fillMaxWidth(),
        )
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Button(
                onClick = {
                    settings.saveDatabaseKey(keyDraft)
                    keyDraft = ""
                    status = "Key saved."
                },
                enabled = keyDraft.isNotBlank(),
            ) { Text("Save key") }
            if (settings.databaseKey != null) {
                OutlinedButton(onClick = {
                    settings.saveDatabaseKey("")
                    status = "Key removed."
                }) { Text("Remove key") }
            }
        }
        Footnote("Supabase dashboard → Connect → copy the publishable key. It is stored only on this phone, never in the repository.")

        val canRun = !working && settings.databaseKey != null
        Button(
            onClick = {
                launchDb("Saving…") { client ->
                    val inserted = withContext(Dispatchers.IO) { client.insertDemoRow() }
                    lastInserted = inserted.firstOrNull()
                    rows = withContext(Dispatchers.IO) { client.fetchRecent() }
                    status = "Saved row ${lastInserted?.id ?: "?"} and retrieved ${rows.size} rows."
                }
            },
            enabled = canRun,
            modifier = Modifier.fillMaxWidth(),
        ) { Text("Save a test row") }
        OutlinedButton(
            onClick = {
                launchDb("Loading…") { client ->
                    rows = withContext(Dispatchers.IO) { client.fetchRecent() }
                    status = "Retrieved ${rows.size} rows."
                }
            },
            enabled = canRun,
            modifier = Modifier.fillMaxWidth(),
        ) { Text("Load recent rows") }

        Row(verticalAlignment = Alignment.CenterVertically) {
            if (working) {
                CircularProgressIndicator(Modifier.size(18.dp))
                Spacer(Modifier.width(8.dp))
            }
            Footnote(status)
        }
        error?.let { Text(it, color = MaterialTheme.colorScheme.error) }

        lastInserted?.let {
            Text("Just saved", style = MaterialTheme.typography.titleSmall)
            RowCard(it)
        }
        if (rows.isNotEmpty()) {
            Text("Most recent rows (${rows.size})", style = MaterialTheme.typography.titleSmall)
            rows.forEach { RowCard(it) }
        }
    }
}

@Composable
private fun RowCard(row: DemoRow) {
    Card(Modifier.fillMaxWidth()) {
        Column(Modifier.padding(12.dp)) {
            Text("id = ${row.id}", fontFamily = FontFamily.Monospace)
            Footnote(row.createdAt)
        }
    }
}
