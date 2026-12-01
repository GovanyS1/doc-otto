package com.docotto.app

import com.docotto.diagnostics.DmeReader
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class UnitFormatTest {
    @Test
    fun speedConvertsKilometersToMiles() {
        assertEquals("62 mph", UnitFormat.speed(100.0, DistanceUnit.MILES))
        assertEquals("100 km/h", UnitFormat.speed(100.0, DistanceUnit.KILOMETERS))
    }

    @Test
    fun temperatureConvertsCelsiusToFahrenheit() {
        assertEquals("194°F", UnitFormat.temperature(90.0, TemperatureUnit.FAHRENHEIT))
        assertEquals("90°C", UnitFormat.temperature(90.0, TemperatureUnit.CELSIUS))
    }

    @Test
    fun supabaseUrlsMatchPythonDemo() {
        val client = SupabaseDemoClient(apiKey = "sb_publishable_test")
        assertEquals(
            "https://uvzzitjxbgkgzwoibbnj.supabase.co/rest/v1/demo?select=id,created_at",
            client.insertUrl(),
        )
        assertTrue(client.recentUrl(10).endsWith("order=created_at.desc&limit=10"))
    }

    @Test
    fun demoScanRunsThroughSharedParser() {
        val scan = DmeReader { DemoTransport() }.scan("demo")
        assertEquals(DemoTransport.DEMO_VIN, scan.vin)
        assertEquals(listOf("123456", "2ABC01"), scan.faultRead.faults.map { it.code })
    }
}
