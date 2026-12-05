package com.docotto.app

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.DateRange
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalView

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        val settings = AppSettings(applicationContext)
        val history = ScanHistoryStore(applicationContext)
        val garage = GarageStore(applicationContext)
        setContent {
            DocOttoTheme(settings.appearance) {
                DocOttoApp(settings, history, garage)
            }
        }
    }
}

/** Doc Otto brand cyan (#00CCFF), same as iOS. */
val OttoAccent = Color(0xFF00CCFF)

@Composable
fun DocOttoTheme(appearance: AppearanceMode, content: @Composable () -> Unit) {
    val dark = when (appearance) {
        AppearanceMode.SYSTEM -> isSystemInDarkTheme()
        AppearanceMode.LIGHT -> false
        AppearanceMode.DARK -> true
    }
    val colors = if (dark) {
        darkColorScheme(primary = OttoAccent, onPrimary = Color.Black, secondary = OttoAccent)
    } else {
        // Darker cyan in light mode so text on buttons stays readable.
        lightColorScheme(primary = Color(0xFF00677F), onPrimary = Color.White, secondary = Color(0xFF00677F))
    }
    MaterialTheme(colorScheme = colors, content = content)
}

private enum class AppTab(val label: String, val icon: ImageVector) {
    SCAN("Scan", Icons.Filled.Search),
    LIVE("Live", Icons.Filled.PlayArrow),
    HISTORY("History", Icons.Filled.DateRange),
    GARAGE("Garage", Icons.Filled.PlayArrow),
    SETTINGS("Settings", Icons.Filled.Settings),
}

@Composable
fun DocOttoApp(settings: AppSettings, history: ScanHistoryStore, garage: GarageStore) {
    var selected by rememberSaveable { mutableStateOf(AppTab.SCAN.name) }

    // Settings > Keep screen awake
    val view = LocalView.current
    val keepAwake = settings.keepScreenAwake
    SideEffect { view.keepScreenOn = keepAwake }

    Scaffold(
        bottomBar = {
            NavigationBar {
                AppTab.entries.forEach { tab ->
                    NavigationBarItem(
                        selected = selected == tab.name,
                        onClick = { selected = tab.name },
                        icon = { Icon(tab.icon, contentDescription = null) },
                        label = { Text(tab.label) },
                    )
                }
            }
        },
    ) { padding ->
        val modifier = Modifier.padding(padding)
        when (AppTab.valueOf(selected)) {
            AppTab.SCAN -> ScanScreen(history, garage, modifier)
            AppTab.LIVE -> ComingSoonScreen(
                title = "Live Data",
                detail = "Live vehicle gauges and sensor readings will appear here.",
                modifier = modifier,
            )
            AppTab.HISTORY -> HistoryScreen(history, modifier)
            AppTab.GARAGE -> GarageScreen(garage, modifier)
            AppTab.SETTINGS -> SettingsScreen(settings, modifier)
        }
    }
}
