package com.docotto.app

import android.content.Context
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue

data class VehicleProfile(
    val id: String,
    val name: String,
    val vin: String,
    val odometerMiles: Int?,
    val averageMpg: Double?,
    val adapterStatus: String?,
    val warrantyCoverage: List<WarrantyItem>,
    val recalls: List<RecallNotice>,
    val sampleData: Boolean,
)

data class WarrantyItem(val title: String, val detail: String)

data class RecallNotice(val title: String, val detail: String)

/**
 * Local prototype state. The repository keeps profile selection separate from Compose
 * rendering so a future VIN decoder or manufacturer data source can replace the samples.
 */
class GarageStore(context: Context) {
    private val prefs = context.getSharedPreferences("docotto_garage", Context.MODE_PRIVATE)

    private var vehicleState by mutableStateOf(loadVehicles())
    private var activeIdState by mutableStateOf(
        prefs.getString(KEY_ACTIVE_ID, null) ?: vehicleState.firstOrNull()?.id,
    )

    val vehicles: List<VehicleProfile> get() = vehicleState
    val activeVehicle: VehicleProfile?
        get() = vehicleState.firstOrNull { it.id == activeIdState } ?: vehicleState.firstOrNull()

    fun select(vehicle: VehicleProfile) {
        activeIdState = vehicle.id
        prefs.edit().putString(KEY_ACTIVE_ID, vehicle.id).apply()
    }

    fun addVehicle(vin: String) {
        val normalized = vin.trim().uppercase()
        if (vehicleState.any { it.vin == normalized }) {
            vehicleState.first { it.vin == normalized }.let(::select)
            return
        }
        val vehicle = GarageSampleData.userVehicle(normalized)
        vehicleState = vehicleState + vehicle
        val builtInIds = GarageSampleData.sampleVehicles.map { it.id }.toSet()
        prefs.edit().putStringSet(
            KEY_USER_VINS,
            vehicleState.filterNot { it.id in builtInIds }.map { it.vin }.toSet(),
        ).apply()
        select(vehicle)
    }

    private fun loadVehicles(): List<VehicleProfile> {
        val sample = GarageSampleData.sampleVehicles
        val saved = prefs.getStringSet(KEY_USER_VINS, emptySet()).orEmpty()
            .map(GarageSampleData::userVehicle)
        return sample + saved
    }

    private companion object {
        const val KEY_ACTIVE_ID = "active_vehicle_id"
        const val KEY_USER_VINS = "user_vehicle_vins"
    }
}

object GarageSampleData {
    val sampleVehicles = listOf(
        VehicleProfile(
            id = "sample-civic",
            name = "2020 Honda Civic",
            vin = "SAMPLEVIN2020CIVIC",
            odometerMiles = 48_210,
            averageMpg = 34.2,
            adapterStatus = "Connected",
            warrantyCoverage = listOf(
                WarrantyItem("Basic limited warranty", "Sample coverage through 2023 or 36,000 miles."),
                WarrantyItem("Powertrain warranty", "Sample coverage through 2025 or 60,000 miles."),
            ),
            recalls = listOf(
                RecallNotice("Example notice", "Sample recall content for layout demonstration only."),
            ),
            sampleData = true,
        ),
    )

    fun userVehicle(vin: String) = VehicleProfile(
        id = "vin-$vin",
        name = "Vehicle ending ${vin.takeLast(4)}",
        vin = vin,
        odometerMiles = null,
        averageMpg = null,
        adapterStatus = "Not connected",
        warrantyCoverage = emptyList(),
        recalls = emptyList(),
        sampleData = true,
    )
}
