# Doc Otto

Doc Otto is a read-only SwiftUI vehicle diagnostics prototype for iOS 16 and later. It can read fault codes, monitor supported sensors, save scans by vehicle and share a JSON report. Compatibility with physical iPhones, adapters and vehicles is still being tested.

## Choose a connection

| Adapter | Connection | Available readings |
| --- | --- | --- |
| ELM327-compatible | Wi-Fi TCP or Bluetooth LE UART | VIN when available, stored, pending and permanent emissions codes, and up to 16 live Mode 01 readings |
| BMW MHD Universal in ENET mode | Wi-Fi with a verified gateway IP or entitled broadcast discovery | VIN and raw pending or confirmed engine faults |

Open [the iOS project](DocOtto/App/iOS/README.md#open-and-run) in Xcode. Choose **Settings → Connection settings** and save your adapter. Use **Scan → Scan now** for codes or **Live → Start monitoring** for ELM327 readings. For a simulated fault scan, add the launch argument `--demo` to a Debug run.

**History** saves scan results on the phone, including incomplete scans. **Garage** matches validated VINs to saved profiles and supports model-level recall searches. Live readings remain in memory. The sample history supplies the chart examples.

## Project guide

- [iOS setup, results and testing](DocOtto/App/iOS/README.md)
- [Swift diagnostic package](DocOtto/App/Diagnostics/README.md)
- [Current work](.ai/CURRENT.md), [bug tracker](.ai/BUGS.md) and [device validation checklist](.ai/VALIDATION.md)
- [Development workflow](AGENTS.md) and [architecture](.ai/ARCHITECTURE.md)

## Other platforms

The [Windows MHD experiment](DocOtto/Prototypes/WindowsMhd/README.md) provided the initial VIN and raw fault-code reads on a test vehicle. The [Android diagnostic library](DocOtto/App/AndroidDiagnostics/README.md) contains a Java core and BLE integration. It has no app UI or APK.
