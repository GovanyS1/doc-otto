package com.docotto.app

import org.json.JSONArray
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL

/** One row of the team's `public.demo` table. */
data class DemoRow(val id: String, val createdAt: String)

/**
 * Saves to and reads from the central Supabase database through its REST API.
 * Kotlin port of `DocOtto/Prototypes/Database demo.py`; uses only the Android SDK.
 * Calls block, so run them off the main thread.
 */
class SupabaseDemoClient(
    private val apiKey: String,
    private val baseUrl: String = PROJECT_URL,
) {
    fun insertUrl(): String = "$baseUrl/rest/v1/$TABLE?select=id,created_at"

    fun recentUrl(limit: Int = 10): String =
        "$baseUrl/rest/v1/$TABLE?select=id,created_at&order=created_at.desc&limit=$limit"

    /** Inserts one row using the table's column defaults (same as the Python demo). */
    fun insertDemoRow(): List<DemoRow> = send("POST", insertUrl(), body = "{}")

    /** Fetches the most recently created rows. */
    fun fetchRecent(limit: Int = 10): List<DemoRow> = send("GET", recentUrl(limit), body = null)

    private fun send(method: String, url: String, body: String?): List<DemoRow> {
        if (apiKey.isBlank()) throw IOException("Add the Supabase publishable key first.")
        val connection = URL(url).openConnection() as HttpURLConnection
        try {
            connection.requestMethod = method
            connection.connectTimeout = 15_000
            connection.readTimeout = 15_000
            connection.setRequestProperty("apikey", apiKey)
            connection.setRequestProperty("Accept", "application/json")
            if (body != null) {
                connection.doOutput = true
                connection.setRequestProperty("Content-Type", "application/json")
                // Ask PostgREST to send back the row it just created.
                connection.setRequestProperty("Prefer", "return=representation")
                connection.outputStream.use { it.write(body.toByteArray()) }
            }
            val status = connection.responseCode
            val stream = if (status in 200..299) connection.inputStream else connection.errorStream
            val text = stream?.bufferedReader()?.use { it.readText() } ?: ""
            if (status !in 200..299) {
                throw IOException("Supabase returned HTTP $status. ${text.take(300)}")
            }
            return parseRows(text)
        } finally {
            connection.disconnect()
        }
    }

    companion object {
        const val PROJECT_URL = "https://uvzzitjxbgkgzwoibbnj.supabase.co"
        const val TABLE = "demo"

        fun parseRows(json: String): List<DemoRow> {
            val array = JSONArray(json)
            return (0 until array.length()).map { index ->
                val row = array.getJSONObject(index)
                // `id` may be a bigint or a uuid; toString() handles both.
                DemoRow(id = row.get("id").toString(), createdAt = row.optString("created_at"))
            }
        }
    }
}
