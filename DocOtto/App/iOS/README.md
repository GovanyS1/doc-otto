# Doc Otto for iOS

Open `DocOtto.xcodeproj` in Xcode. The SwiftUI app targets iOS 16 and later.
Use a compatible ELM327 adapter for generic emissions codes and live readings,
or choose BMW MHD ENET for raw engine faults. Both paths are read-only.

See the [current handoff](../../../.ai/CURRENT.md) and [device checklist](../../../.ai/VALIDATION.md).
Physical iPhone compatibility remains unverified for both paths.

## Floating tabs

Build with Xcode 26 or newer for the native Liquid Glass tab bar on iOS 26+.
The unsigned IPA workflow selects Xcode 26.3. Earlier devices and older build
toolchains use a translucent capsule with the same five destinations. Check
Scan, Live, History, Garage and Settings in both appearances. Confirm that
leaving Live stops monitoring and that each screen scrolls clear of the bar.

## Demo mode

Enable **Settings → Scanner → Demo mode** to try the app without an adapter.
Tap **Scan now** for simulated stored P0133 and pending P0420 codes, or
**Live → Start monitoring** for 16 simulated sensors. Switching modes clears
the current result and keeps your adapter settings. Practice scans do not
enter History. Demo mode turns off when the app process restarts.

## Live data with ELM327

Open **Live**, tap the connection row, and select **Universal OBD-II (ELM327)**
over Wi-Fi or a compatible BLE UART adapter. Save the connection, turn on the
ignition and tap **Start monitoring**. BMW ENET uses a separate protocol.

The app discovers the supported subset of 16 standard Mode 01 readings.
These include engine and vehicle speed, coolant, intake and oil temperatures,
control module voltage, calculated load, throttle, manifold absolute pressure,
mass airflow, fuel level, ignition timing and both fuel trims for banks 1 and 2.
Speed and temperature follow Settings. Refresh time depends on the adapter,
vehicle and number of supported readings. Missing or conflicting values and
samples older than five seconds appear as a dash.

Tap **Stop monitoring**, switch tabs or background the app to disconnect.
A fault scan and a live session cannot run together. Samples stay in memory
only. Physical ELM327 compatibility still needs verification.

### Customizable dashboard

Live shows readings as a customizable dashboard (Use Case #12). Each widget is
one of the 16 readings. Tap the slider button to customize. You can move widgets
earlier or later, make them wide or narrow, remove them, add hidden ones, or
choose the **Default** or **Minimal** preset. Then tap **Save Layout** or
**Cancel**. The last widget can't be removed, and cancelling with unsaved
changes asks first.

Each Garage vehicle keeps its own layout on the device. Switching vehicles in
Garage discards unsaved layout changes. While monitoring, a widget for an
unsupported sensor shows a dash and "Not supported by this car". The five-second
stale rule still applies. Without monitoring, the widgets show synthetic values
labeled **Sample readings · not from your vehicle**. They are never saved.
Monitoring still polls every supported sensor, including hidden widgets.

The supplied duck-and-wrench artwork is the app icon and the small logo in the
home screen header. Its App Store icon export has a white opaque background and
is built into the Xcode asset catalog, with no additional image dependencies.

## Open and run

On macOS with Xcode installed, from the repository root:

```bash
open DocOtto/App/iOS/DocOtto.xcodeproj
```

1. Select the **DocOtto** scheme.
2. Choose an installed iPhone simulator and press **Run**.
3. For a simulated fault scan, add `--demo` under **Edit Scheme → Run → Arguments**
   in a Debug configuration and relaunch. Remove it for a normal launch.
4. For a real scan, open **Settings → Connection settings** and choose an adapter.

The project uses the sibling `../Diagnostics` local Swift package. Keep the
repository directory structure intact; no third-party package download is needed.

For a physical iPhone, select the **DocOtto** app target, choose your development
team under **Signing & Capabilities**, connect/select the iPhone, and run from
Xcode. Follow Xcode's device trust and Developer Mode prompts if required.
Xcode manages development signing and provisioning locally. After installation,
if iOS has not trusted the signing developer, open **Settings > General > VPN &
Device Management** on the iPhone and trust the developer certificate for the
Apple Account used to sign this app, then launch Doc Otto again. This is separate
from Developer Mode and the computer-pairing trust prompt.

## Connect to an ELM327 adapter

1. With the vehicle parked and ignition on, open **Settings → Connection settings**.
2. For **Wi-Fi**, join the adapter network, select **Universal OBD-II (ELM327)**
   and enter the documented host and TCP port. Check the address when switching
   between Wi-Fi protocols because they currently share the saved host.
3. For **Bluetooth BLE**, tap **Search for BLE scanners**, select the device and
   use its documented FFE0/FFE1, Nordic UART or custom GATT profile. Bluetooth
   Classic serial adapters are outside this path.
4. Save, open **Scan** and tap **Scan now**. Grant the requested local network
   or Bluetooth permission. See the [diagnostic package](../Diagnostics/README.md)
   for protocol detection and request details.

## Connect to the MHD adapter

1. Park the vehicle and switch the ignition on.
2. Plug in the MHD Universal adapter and select its **ENET** mode/network.
   This prototype does not implement the adapter's CAN mode.
3. Close MHD and other diagnostic apps using the adapter.
4. In the iPhone's Wi-Fi Settings, join the adapter network with its configured
   password. This network does not need internet access.
5. In **Settings → Connection settings**, select **Wi-Fi → BMW MHD ENET (legacy)**.
   Without the multicast entitlement, disable **Find BMW gateway automatically**
   and enter a verified diagnostic gateway IP. With the entitlement, automatic
   discovery is also available. Save the connection.
6. Open **Scan**, tap **Scan now** and allow **Local Network** access when prompted.
   Keep Doc Otto in the foreground until the scan ends.
7. In **Settings → Last scan**, open **Scan log** or **Share report**.

### Automatic discovery and the Apple entitlement

Auto mode sends the six-byte HSFZ identification request `00 00 00 00 00 11`
to UDP broadcast port **6811** on the iPhone's Wi-Fi interface, waits up to
2.5 seconds for replies, validates the BMW identification frame, and opens
TCP **6801** at the responding gateway's actual IPv4 source address. It never
guesses the router address or scans IP ranges. If more than one gateway replies,
the scan stops instead of selecting an arbitrary car. Discovery is initiated
only after the user taps **Scan now**. It can be cancelled, and does
not transmit any vehicle control or write commands.

**Physical iOS restriction:** Apple requires the restricted
`com.apple.developer.networking.multicast` entitlement to send UDP broadcasts
on an iPhone. A local-network permission string alone is not sufficient. Once
Apple approves the capability for the development team, enable **Multicast
Networking** in the app target's **Signing & Capabilities** and use an updated
provisioning profile that contains it. Until that approval, automatic discovery
is implemented but may be blocked on the physical device. The Xcode project
intentionally does **not** add an unapproved entitlement because doing so could
break signing and the existing manual scanner. The app reports this limitation
and lets users switch to **Manual IP**. Simulator or macOS discovery tests do
not verify on-device entitlement or MHD firmware behavior.

Apple entitlement documentation:
<https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.developer.networking.multicast>

### Where to get the manual IP address

Use the `host` field in a JSON report from a successful run of the existing
Windows MHD reader, or another independently verified diagnostic capture.
The Wi-Fi router/configuration-page address is not necessarily the diagnostic
endpoint. No adapter IP is guessed or bundled.

The field accepts numeric private or link-local IPv4 addresses. TCP port **6801**,
tester **F4**, and engine ECU **12** match the Windows prototype. Loopback is
available only in the simulator/macOS for local tests; physical iOS requires Wi-Fi.

The read connection uses unicast TCP. The optional discovery phase uses Wi-Fi
UDP broadcast, with the Apple entitlement restriction described above. The app
does not request Bonjour, Hotspot Configuration, or location access for this
flow. Its Info.plist includes `NSLocalNetworkUsageDescription`.

## What a result means

| Outcome | Meaning |
| --- | --- |
| Complete | All requested fault categories returned usable results. Zero codes applies only to those categories. |
| Partial | Some coverage is missing. Valid codes from responding ECUs remain visible. |
| Failed or cancelled | The scan ended early. Check individual categories for completed reads and skipped requests. |

ELM327 scans cover stored, pending and permanent emissions codes. The app
distinguishes unsupported, unavailable, failed and unattempted requests.
A missing VIN does not by itself mean fault coverage was partial.

### BMW engine results

The request filter is pending **or** confirmed (`0C`). If the ECU advertises
only one of those status bits, the app shows the missing category as unknown.
It never labels unavailable status support as absence of faults.

BMW ENET displays raw three-byte UDS engine codes. The app does not translate
them into generic OBD-II codes or provide repair diagnoses. This path has no
live monitoring, full-module scans, fault clearing or vehicle controls.

A completed scan closes the connection. **Scan complete** is a result from that
time, not a persistent connected state. Each new scan creates a fresh connection.
A complete ECU rejection of VIN can still allow the code read. A timed-out,
truncated, or malformed VIN response ends this scan; retry starts a fresh session.

## Local reports

**Share report** creates `DocOtto-Scan.json` in the app's temporary report folder
and opens the standard iOS share sheet. It works for completed, failed, cancelled,
and demo scans. There is no automatic upload, account, API key, or paid service.

The report includes:

- Source (vehicle/demo), immutable scanned endpoint, start/end timestamps and outcome.
- Validated VIN and Garage match when available, including after an interruption.
- For ELM327, issued requests in `obd_modes` and per-mode outcomes in `diagnostic_modes`.
- For BMW, raw fault codes, status flags and requested, evaluated and unavailable masks.
- Errors and available diagnostic frames.
- Explicit physical-device validation status.

Trace storage is bounded to the latest 128 events. Each wire frame is capped at
512 bytes in the trace and visibly marked if truncated. The full received payload
is still parsed, within the framing size limit. Reports may contain a VIN and
local network details; sharing is an explicit user action. Scan history is saved separately on the device.

## Settings and central database demo

The **Settings** tab adds Display (appearance, keep screen awake), Units
(mph/km/h, °F/°C with a live preview), Developer, and About/reset sections.
Preferences are stored in `UserDefaults` (`AppSettings.swift`).

**Settings > Developer > Central database** is the Swift version of
`DocOtto/Prototypes/Database demo.py`. Paste the Supabase publishable key
(dashboard → **Connect**), tap **Save key**, then **Save a test row** to insert
into `public.demo` and read back the 10 newest rows. The key is stored only in
the device Keychain; alternatively set a `SUPABASE_KEY` environment variable in
a local, unshared copy of the Xcode scheme. Never commit the key.

## Installing from Windows (no Mac)

The **iOS unsigned IPA** GitHub Actions workflow builds the app on a
GitHub-hosted Mac whenever iOS code is pushed (or from **Actions → iOS unsigned
IPA → Run workflow**). Download the `DocOtto-unsigned-ipa` artifact from the
run, unzip it, and install the `.ipa` with **Sideloadly** on Windows using your
own Apple ID. Sideloadly needs Apple's iTunes and iCloud installers from Apple's
website (not the Microsoft Store versions). With a free Apple ID, enable
Developer Mode on the iPhone, trust the certificate under **Settings > General >
VPN & Device Management**, and reinstall every 7 days.

## History

In **History**, choose a view and tap **Continue**. **Chart** shows a reading
over time with its average, highest and lowest values. **Text** lists scan
sessions newest first. History keeps up to 200 sessions, including failed
and cancelled scans.
A validated VIN is matched against real Garage profiles at scan time. Changing
the active profile later leaves the saved association intact. Older records
without vehicle or coverage data are marked as legacy scans.

**Explore with sample history** supplies chart readings. Live monitoring does
not record drives yet. Sample and real sessions currently share the retention
limit, so loading examples can evict older entries ([BUG-004](../../../.ai/BUGS.md#bug-004)).

## Garage

The **Garage** tab lists local vehicle profiles, adds a vehicle by 17-character
VIN and sets the active vehicle. Open **Garage → Vehicle overview → Warranty &
Recalls** to search NHTSA by model year, make and model. For a saved VIN,
**Find recalls using saved VIN** sends partial VIN characters to NHTSA's
vPIC decoder, fills those three fields and looks up campaigns. You can enter the
fields manually if decoding is unavailable. Campaign details include the
published summary, safety risk and remedy.

The [NHTSA model-based API](https://www.nhtsa.gov/nhtsa-datasets-and-apis)
lists campaigns for a model. Use **Check VIN on NHTSA.gov** for the agency's
separate VIN-specific unrepaired-recall search. That link passes the full
saved VIN to NHTSA when opened. Warranty coverage remains labeled sample data.

Open **Garage → Vehicle overview → Service Bulletins** to search NHTSA
manufacturer communications by model year, make and model. For a saved
vehicle, the VIN lookup uses a partial VIN to fill those fields. Results
appear newest first in groups of 10. Tap **Load more** to reveal the next
group without repeating the search. Filter all results, including hidden
rows, by title, summary, component, bulletin number or NHTSA ID. The filter
runs locally and does not search document contents. Each result shows
a summary when available and links to its original
documents when NHTSA provides them. Check each bulletin for the applicable
trims and build dates.


## Implementation

| Location | Responsibility |
| --- | --- |
| `DocOtto/DocOttoApp.swift` | App entry and foreground lifecycle |
| `DocOtto/ContentView.swift` | Connection setup, scan states, codes, log and share sheet |
| `DocOtto/ScanViewModel.swift` | Scan ownership, typed progress, demo, cancellation and reports |
| `DocOtto/LiveDataView.swift` | Live connection, monitoring controls and dashboard screen |
| `DocOtto/DashboardLayout.swift` | Dashboard widget rules, value display and labeled sample readings |
| `DocOtto/DashboardViewModel.swift` | Edit mode, Save/Cancel and per-vehicle layout storage |
| `../Diagnostics/.../GenericOBD.swift` | ELM327 protocol detection, VIN and per-mode fault results |
| `../Diagnostics/.../LiveOBD.swift` | Sensor discovery, polling and decoding |
| `../Diagnostics/.../HSFZ.swift` | Endpoint validation and incremental TCP framing |
| `../Diagnostics/.../NetworkTCPByteStream.swift` | Native Network.framework connection |
| `../Diagnostics/.../ENETTransport.swift` | Serialized allowlisted reads and bounded trace |
| `../Diagnostics/.../Diagnostics.swift` | Existing shared UDS validation, parsing and orchestration |

Connections and requests have fixed deadlines. Pending ECU responses do not reset
the request deadline. A gateway ACK is not a successful read. Partial frames,
wrong addresses, duplicates, negative responses, disconnects and cancellation are
handled explicitly. Starting a new run invalidates callbacks from an old run.
Saving a different configured host clears the prior on-screen result.

Going to the background cancels a scan. Merely becoming inactive, such as while
the Local Network permission alert is visible, does not cancel it.

## Verification

Run the shared diagnostic tests from the repository root:

```bash
swift test --package-path DocOtto/App/Diagnostics
```

Run the app's state/report tests with **Product → Test** in Xcode, or:

```bash
xcodebuild -project DocOtto/App/iOS/DocOtto.xcodeproj \
  -scheme DocOtto \
  -destination 'platform=iOS Simulator,id=<installed-simulator-UDID>' \
  -derivedDataPath DocOtto/App/iOS/DerivedData \
  CODE_SIGNING_ALLOWED=NO test
```

Replace `<installed-simulator-UDID>` with an identifier from `xcrun simctl list devices available`. The test scheme
runs the application state tests; the Swift package command runs the protocol
and transport tests, including a real TCP loopback simulated gateway on macOS.

Build the device SDK without provisioning:

```bash
xcodebuild -project DocOtto/App/iOS/DocOtto.xcodeproj \
  -scheme DocOtto -destination 'generic/platform=iOS' \
  -derivedDataPath DocOtto/App/iOS/DerivedData \
  CODE_SIGNING_ALLOWED=NO build
```

An unsigned device build proves compilation; it cannot be installed on an iPhone
until Xcode signs it with your development team.

## First physical test

Use the same MHD ENET setup and endpoint that worked with the Windows reader.
Compare returned engine pending/confirmed codes and statuses with MHD, then close
MHD before running Doc Otto. Save a report, repeat the scan, and check reconnection.
A valid empty result verifies the read transaction but does not validate parsing
of a real nonempty fault list. Do not deliberately create a vehicle fault.

If a scan fails, share its report and note the adapter's model, firmware, mode,
and verified endpoint. Check **Settings → Privacy & Security → Local Network**
if permission was denied. A successful TCP connection by itself does not verify
ECU addressing or code reads.

## References

- [MHD Universal capabilities](https://mhdtuning.com/pages/mhd-wireless-adapter)
- [Apple local network privacy](https://developer.apple.com/documentation/technotes/tn3179-understanding-local-network-privacy)
- [Apple networking APIs and broadcast requirements](https://developer.apple.com/documentation/technotes/tn3151-choosing-the-right-networking-api)
- [Scapy HSFZ wire-format reference](https://github.com/secdev/scapy/blob/master/scapy/contrib/automotive/bmw/hsfz.py)

The Swift framing implementation is original; no Scapy source or proprietary
diagnostic database is bundled.
