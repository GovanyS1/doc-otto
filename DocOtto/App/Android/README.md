# Doc Otto — Android app

A Kotlin + Jetpack Compose app that matches the iOS prototype's layout: **Scan**,
**Live**, **History**, **Garage**, and **Settings** tabs. It uses the shared Java diagnostic
library in `../AndroidDiagnostics` (`:core` and `:ble`) directly from source.

- **Scan:** a clearly labeled demo runs the real shared parser (`DmeReader` → `Uds`)
  against a simulated adapter (`DemoTransport.kt`). Bluetooth scanning is not wired
  up yet, because no supported adapter/GATT profile or vehicle CAN route has been chosen.
- **History (bare-minimum historical data analytics):** follows the Prototype
  document. Pick **Chart** (one reading over time) or **Text** (each scan session).
  Chart → **Chart options** (reading + 7D/30D/90D/1Y) → **Report** with average,
  highest, lowest and a line chart. Text → **Scan sessions**, newest first, with
  session and code counts. Demo scans are saved on the phone (`HistoryData.kt`). Readings
  are labeled sample data until live drives are logged. No AI analysis, export or cloud
  sync yet.
- **Live:** placeholder.
- **Garage:** local sample vehicle profiles, 17-character VIN entry, active vehicle
  selection, vehicle overview, and sample-only Warranty & Recalls content.
- **Settings (Use Case 6):** appearance (System/Light/Dark), keep screen awake,
  distance/speed and temperature units with a live preview, version, GitHub link,
  and reset to defaults. Saved in private `SharedPreferences` (`AppSettings.kt`).
- **Settings → Developer → Central database:** Kotlin version of
  `DocOtto/Prototypes/Database demo.py`. Paste the Supabase publishable key
  (dashboard → **Connect**), tap **Save key**, then **Save a test row** to insert
  into `public.demo` and read back the 10 newest rows. The key stays on the phone
  and is never committed.

Requirements: Android 8.0 (API 26) or later. Build: AGP 8.7.3, Gradle 8.9 (wrapper),
Kotlin 2.0.21, compileSdk/targetSdk 35. The `:core` module's JDK 17 toolchain is
downloaded automatically if it is not installed.

## Install on a phone without Android Studio

1. Push changes under `DocOtto/App/Android/` (or run **Actions → Android APK →
   Run workflow**). The workflow builds the debug APK and runs the unit tests.
2. Download the `DocOtto-android-apk` artifact from the run and unzip it.
3. Copy the `.apk` to the phone (USB, Google Drive, or email), tap it, and allow
   **Install unknown apps** for the app you opened it from when prompted.

Each CI run signs with a different debug key, so uninstall the previous build
before installing a newer one from CI.

## Run from Android Studio (Windows/macOS)

1. Install Android Studio and open **this folder** (`DocOtto/App/Android`), not
   the repository root. Let Gradle sync finish.
2. On the phone: **Settings → About phone →** tap **Build number** seven times,
   then **Developer options → USB debugging** on.
3. Plug the phone in, allow the debugging prompt, pick it in the device menu,
   and press **Run** (green ▶). Unit tests: right-click `app/src/test` → **Run tests**,
   or `gradlew :app:testDebugUnitTest`.

## Files

| File | Responsibility |
| --- | --- |
| `MainActivity.kt` | Theme, bottom navigation, keep-screen-awake |
| `ScanScreen.kt` | Demo scan and result cards (saved to History); Live placeholder |
| `HistoryScreen.kt` | History, Chart options, Report, Scan sessions |
| `HistoryData.kt` | Saved sessions, sample history, report math |
| `GarageData.kt` | Local vehicle profiles and sample warranty/recall data |
| `GarageScreen.kt` | Garage, vehicle overview, and Warranty & Recalls flow |
| `DemoTransport.kt` | Simulated adapter replies for the demo |
| `SettingsScreen.kt` | Settings sections and reset dialog |
| `AppSettings.kt` | Saved preferences and unit conversion |
| `DatabaseDemoScreen.kt` | Central database demo UI |
| `SupabaseDemoClient.kt` | Supabase REST insert/select (no extra libraries) |
| `app/src/test/.../UnitFormatTest.kt` | Unit conversion, request URLs, demo scan |
| `app/src/test/.../HistoryAnalyticsTest.kt` | Time frames and report average/high/low |
