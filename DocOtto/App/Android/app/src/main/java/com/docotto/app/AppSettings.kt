package com.docotto.app

import android.content.Context
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlin.math.roundToInt

// Use Case 6: Settings. Android counterpart of iOS AppSettings.swift.

enum class AppearanceMode(val title: String) {
    SYSTEM("System"), LIGHT("Light"), DARK("Dark")
}

enum class DistanceUnit(val title: String, val speedSuffix: String) {
    MILES("Miles (mph)", "mph"), KILOMETERS("Kilometers (km/h)", "km/h")
}

enum class TemperatureUnit(val title: String) {
    FAHRENHEIT("Fahrenheit (°F)"), CELSIUS("Celsius (°C)")
}

/** Pure conversion helpers (OBD-II reports km/h and °C). Shared by Live data and History. */
object UnitFormat {
    fun speed(kmh: Double, unit: DistanceUnit): String {
        val value = if (unit == DistanceUnit.MILES) kmh * 0.621371 else kmh
        return "${value.roundToInt()} ${unit.speedSuffix}"
    }

    fun temperature(celsius: Double, unit: TemperatureUnit): String = when (unit) {
        TemperatureUnit.CELSIUS -> "${celsius.roundToInt()}°C"
        TemperatureUnit.FAHRENHEIT -> "${(celsius * 9 / 5 + 32).roundToInt()}°F"
    }
}

/**
 * App-wide preferences, saved in private SharedPreferences and exposed as Compose
 * state so every screen updates immediately when a setting changes.
 */
class AppSettings(context: Context) {
    private val prefs = context.getSharedPreferences("docotto_settings", Context.MODE_PRIVATE)

    private var appearanceState by mutableStateOf(loadEnum(KEY_APPEARANCE, AppearanceMode.SYSTEM))
    private var distanceState by mutableStateOf(loadEnum(KEY_DISTANCE, DistanceUnit.MILES))
    private var temperatureState by mutableStateOf(loadEnum(KEY_TEMPERATURE, TemperatureUnit.FAHRENHEIT))
    private var keepAwakeState by mutableStateOf(prefs.getBoolean(KEY_KEEP_AWAKE, false))
    private var databaseKeyState by mutableStateOf(prefs.getString(KEY_DATABASE, null))

    var appearance: AppearanceMode
        get() = appearanceState
        set(value) {
            appearanceState = value
            prefs.edit().putString(KEY_APPEARANCE, value.name).apply()
        }

    var distanceUnit: DistanceUnit
        get() = distanceState
        set(value) {
            distanceState = value
            prefs.edit().putString(KEY_DISTANCE, value.name).apply()
        }

    var temperatureUnit: TemperatureUnit
        get() = temperatureState
        set(value) {
            temperatureState = value
            prefs.edit().putString(KEY_TEMPERATURE, value.name).apply()
        }

    /** Stops the phone from sleeping while Doc Otto is open (useful during scans). */
    var keepScreenAwake: Boolean
        get() = keepAwakeState
        set(value) {
            keepAwakeState = value
            prefs.edit().putBoolean(KEY_KEEP_AWAKE, value).apply()
        }

    /**
     * Supabase publishable key. Saved only in this app's private storage on the phone,
     * never in the repository.
     */
    val databaseKey: String? get() = databaseKeyState

    fun saveDatabaseKey(key: String) {
        val trimmed = key.trim()
        databaseKeyState = trimmed.ifEmpty { null }
        prefs.edit().apply {
            if (trimmed.isEmpty()) remove(KEY_DATABASE) else putString(KEY_DATABASE, trimmed)
        }.apply()
    }

    fun formatSpeed(kmh: Double) = UnitFormat.speed(kmh, distanceUnit)
    fun formatTemperature(celsius: Double) = UnitFormat.temperature(celsius, temperatureUnit)

    /** Resets display and unit preferences. The database key is kept. */
    fun resetToDefaults() {
        appearance = AppearanceMode.SYSTEM
        distanceUnit = DistanceUnit.MILES
        temperatureUnit = TemperatureUnit.FAHRENHEIT
        keepScreenAwake = false
    }

    private inline fun <reified T : Enum<T>> loadEnum(key: String, default: T): T {
        val stored = prefs.getString(key, null) ?: return default
        return enumValues<T>().firstOrNull { it.name == stored } ?: default
    }

    private companion object {
        const val KEY_APPEARANCE = "appearance"
        const val KEY_DISTANCE = "distance_unit"
        const val KEY_TEMPERATURE = "temperature_unit"
        const val KEY_KEEP_AWAKE = "keep_screen_awake"
        const val KEY_DATABASE = "supabase_publishable_key"
    }
}
