# Doc Otto bug tracker

**7 open · 4 closed · 0 open critical** as of 2026-12-12. Start with [BUG-004](#bug-004) to protect real scan history.

Preserve the sample Garage, demo scans, sample history and manual gateway entry.

## Team workflow

- Keep IDs stable. Add an assignee and a work packet or pull request link when picking up an issue.
- Move from **Open** to **In Progress**, then **Under Review** when the fix and regression tests are ready. An independent reviewer marks it **Verified** before acceptance and **Closed** afterward.
- Keep closed entries with the root cause, resolution and test evidence. Use **Reopened** if the issue returns.
- Independent software review passed 85 Swift diagnostics tests and 48 app-model tests in a Linux harness. Native iOS and vehicle checks remain on the [validation checklist](VALIDATION.md).

## Index

| ID | Severity | Status | Finding |
| --- | --- | --- | --- |
| [BUG-001](#bug-001) | Critical | Closed | CAN fault-code replies fail and a truncated reply passes |
| [BUG-002](#bug-002) | Critical | Closed | Partial scans can appear clean |
| [BUG-003](#bug-003) | Critical | Closed | Results can appear under the wrong vehicle |
| [BUG-004](#bug-004) | High | Open | Sample sessions can displace genuine scan history |
| [BUG-005](#bug-005) | High | Open | A single malformed sensor reply stops Live |
| [BUG-006](#bug-006) | High | Open | Live readings slow down as more sensors are detected |
| [BUG-007](#bug-007) | High | Open | Saving one Wi-Fi adapter overwrites the other address |
| [BUG-008](#bug-008) | Medium | Closed | User-added Garage vehicles are labeled as samples |
| [BUG-009](#bug-009) | Medium | Open | Garage adapter status is hardcoded |
| [BUG-010](#bug-010) | Medium | Open | Live readings never reach History charts |
| [BUG-011](#bug-011) | Medium | Open | Garage does not reuse available VIN decoding |

## Critical bugs

### BUG-001

**CAN fault-code replies fail and a truncated reply passes**

- **Severity** Critical
- **Status** Closed
- **Closed on** 2026-12-12
- **Work packet** [Critical scan correctness](work/critical-scan-correctness.md)
- **Reported by** Govany
- **Discovered** 2026-12-12
- **Code** `GenericOBD.swift` · `parseDTCs`

**Observation**

Reproduced with the compiled Swift parser. Mode 03 rejects `43 01 01 33` and `43 00`, but accepts a lone `43` as an empty list. The parser assumes code pairs start immediately after the service byte.

**Acceptance criteria**

Decode `43 01 01 33` and legacy `43 01 33 00 00 00 00` as P0133. Accept `43 00` as an empty CAN reply. Reject `43` and inconsistent counts such as `43 02 01 33`. Cover Modes 03, 07 and 0A, multiple ECUs, padding and `NO DATA` in regression tests. See the [ELM327 data sheet, page 35](https://www.elmelectronics.com/wp-content/uploads/2017/01/ELM327DS.pdf#page=35).

**Local fix and evidence**

Modes 03, 07 and 0A now decode legacy code pairs and CAN count-prefixed replies. The parser checks declared lengths, padding and multiple ECU replies. A zero count is a valid empty read; `NO DATA` is unavailable. All 66 Swift diagnostic tests passed on Linux, including the requested byte examples. A short, unnumbered reply can still be ambiguous without evidence of the protocol. Validate on physical ELM327 CAN and legacy adapters.

**Revision 2 review findings (2026-12-12)**

With VIN unavailable and no protocol hint, an independently reproduced truncated CAN reply `43 01 01` was interpreted as legacy `P0101`. Mixed replies `47 01 03 00` + `7F 07 12` discarded a valid pending `P0300`; `43 01 01 33` + `7F 03 12` discarded stored `P0133` and failed the scan. Resolve wire-format ambiguity and preserve valid codes with partial ECU coverage.

**Revision 2 fix and evidence**

After protocol detection with `0100`, the generic fault scan reads the active ELM protocol with `ATDPN`. Known legacy and ISO 15765-4 replies use their respective layouts. If protocol reporting is unavailable or malformed, explicit numbered CAN framing is required before interpreting positive replies. Truncated CAN `43 01 01` now yields no code, and independently valid ECU replies survive rejected or malformed companion payloads with partial coverage. Reproduced all three cases before the fix and verified the corrected outcomes afterward. The Swift diagnostics suite passed 77 tests; hardware review is pending.

**Revision 3 review finding**

With `ATDPN` unsupported and VIN unavailable, `002` followed by `0:4300` incorrectly established CAN evidence and reported a clean scan. The payload fits in a single frame; the numbered response has no valid continuation.

**Revision 3 fix and evidence**

Numbered CAN responses now require a real ISO-TP multi-frame length, segment widths and ordered continuations. Unsupported `ATDPN` can fall back to valid numbered CAN evidence only. Reproduced the false clean `002` / `0:4300` result before the fix; afterward the same reply is unavailable. The Swift diagnostics suite passed 85 tests. Physical adapter checks remain pending.

**Closure evidence**

Independent tests rejected invalid numbered replies for both two-byte and four-byte payloads. Valid CAN and legacy replies still decode, and mixed ECU replies retain valid codes with partial coverage.

### BUG-002

**Partial scans can appear clean**

- **Severity** Critical
- **Status** Closed
- **Closed on** 2026-12-12
- **Work packet** [Critical scan correctness](work/critical-scan-correctness.md)
- **Reported by** Govany
- **Discovered** 2026-12-12
- **Code** `ContentView.swift` · `ScanViewModel.swift` · `HistoryData.swift` · `HistoryView.swift`

**Observation**

Return zero stored codes and no reliable pending or permanent response. The generic results flatten unavailable categories into an empty list. History shows “No codes”. BMW results can also claim both statuses were checked when the ECU supports only one.

**Acceptance criteria**

Show which categories were checked and which were unavailable. Retain any codes found. Preserve complete, partial, failed and cancelled outcomes wherever displayed or saved. Test generic missing categories and BMW single-status masks in the UI model, history and exports.

**Local fix and evidence**

The Scan screen, history and JSON export preserve complete, partial, failed and cancelled outcomes. Available categories keep their codes. Unavailable categories stay distinct from a valid zero, including BMW pending and confirmed availability. The Linux app-model harness passed the generic partial-result and BMW single-status regression tests. Native Xcode and device checks remain pending.

**Revision 2 fix and evidence**

Each category can now be complete, partial, unsupported, unavailable, failed or not attempted. A partial category can retain real codes. The Scan screen, history, JSON and logs use the same outcomes. A Mode 07 timeout is failed; Mode 0A is not attempted if the connection became unusable, and the legacy `obd_modes` list does not include the skipped request. Cancellation preserves completed results while marking an interrupted request failed. The Linux app harness passed 40 scan/Garage/history tests and 4 recall tests; native Xcode and device checks are pending.

**Closure evidence**

Independent model tests confirmed partial results, BMW status masks and accurate reporting of failed and skipped requests in history and JSON.

### BUG-003

**Results can appear under the wrong vehicle**

- **Severity** Critical
- **Status** Closed
- **Closed on** 2026-12-12
- **Work packet** [Critical scan correctness](work/critical-scan-correctness.md)
- **Reported by** Govany
- **Discovered** 2026-12-12
- **Code** `GarageData.swift` · `ContentView.swift` · `DocOttoApp.swift` · `HistoryData.swift`

**Observation**

Select vehicle A and scan vehicle B, or switch Garage profiles after a scan. The card follows the selected vehicle independently of the returned VIN. History stores no vehicle identifier. A sample Civic is selected by default on first launch.

**Acceptance criteria**

Match verified VINs to profiles, surface mismatches and keep unknown or missing VINs unassigned unless confirmed. Store the association with the scan. Test a profile switch, missing VIN, unknown VIN, sample profile and legacy history. Never silently attach a real scan to a demo vehicle.

**Local fix and evidence**

The scan compares the returned VIN with the Garage selection at scan start. A known VIN uses its matching real profile and flags a mismatch with the selection. Unknown or missing VINs remain unassigned, and real scans never attach to a sample vehicle. History keeps the original association and still opens legacy records. Matching, mismatch, missing/unknown VIN and profile-switch regression tests passed in the Linux app-model harness. Verify on an iPhone with real adapter data.

**Revision 3 review finding**

Cancelling after VIN `1HGCM82633A004352` and stored `P0133` arrive, while Mode 07 is pending, preserves the code but drops the already-validated VIN and Garage association. The JSON VIN is null because it depends on a scan result that was never finalized.

**Revision 3 fix and evidence**

The ELM327 and BMW ENET readers publish the validated VIN before fault reads finish. The app retains it only for the active run and reuses it for history and JSON if that scan is cancelled, backgrounded or fails later. New scans and resets clear it; demo data stays separate. The exact Mode 07 cancellation case now retains the VIN, matched Garage profile and stored code. All 48 app-model harness tests passed; Xcode and hardware review are pending.

**Closure evidence**

Independent model tests confirmed VIN retention during interrupted ELM327 and BMW scans. An additional test verified persisted Garage identity and JSON after malformed replies and backgrounding.

## High priority

### BUG-004

**Sample sessions can displace genuine scan history**

- **Severity** High
- **Status** Open
- **Reported by** Govany
- **Discovered** 2026-12-12
- **Code** `HistoryData.swift` · `ScanHistoryStore`

**Observation**

Seed 200 real sessions older than the demo dates, then reload sample history. The combined list is sorted and capped at 200, so recent samples can permanently displace older real sessions.

**Acceptance criteria**

Keep sample sessions outside the real-session retention budget. Verify that loading, reloading and removing samples preserves every real session after relaunch.

### BUG-005

**A single malformed sensor reply stops Live**

- **Severity** High
- **Status** Open
- **Reported by** Govany
- **Discovered** 2026-12-12
- **Code** `LiveOBD.swift` · `monitor` · `ScanViewModel.swift`

**Observation**

Simulate a complete ELM prompt containing a truncated RPM payload while other sensors respond normally. The decode error escapes the polling loop and disconnects the channel.

**Acceptance criteria**

Mark an isolated invalid reading unavailable and continue other sensors when framing is reliable. Test bounded retries and recovery. Keep transport timeouts, lost synchronization, disconnects and cancellation separate from individual sensor failures.

### BUG-006

**Live readings slow down as more sensors are detected**

- **Severity** High
- **Status** Open
- **Reported by** Govany
- **Discovered** 2026-12-12
- **Code** `LiveOBD.swift` · `monitor` · `DocOttoApp.swift`

**Observation**

The loop waits 80 ms after every request. With 16 sensors the waits alone total 1.28 seconds per round. If replies average 250 ms, a round takes about 5.28 seconds and crosses the five-second stale threshold. This is a timing estimate, not a hardware measurement.

**Acceptance criteria**

Test with simulated fast and slow adapters. Prioritize rapidly changing readings, keep slower sensors scheduled, preserve a single outstanding request and communicate stale values accurately. Record measured refresh intervals.

### BUG-007

**Saving one Wi-Fi adapter overwrites the other address**

- **Severity** High
- **Status** Open
- **Reported by** Govany
- **Discovered** 2026-12-12
- **Code** `ScanViewModel.swift` · `ContentView.swift` · `ConnectionView`

**Observation**

Save a manual BMW ENET gateway, save a different ELM327 Wi-Fi host, then switch back. Both protocols share the `docotto.enet.host` preference and the same host field.

**Acceptance criteria**

Restore separate addresses after switching and relaunching. Preserve the existing address for the previously selected protocol during migration. Verify the ELM port, BMW manual fallback and discovery preference.

## Garage display issues

### BUG-008

**User-added Garage vehicles are labeled as samples**

- **Severity** Medium
- **Status** Closed
- **Closed on** 2026-12-12
- **Reported by** Govany
- **Discovered** 2026-12-12
- **Code** `GarageData.swift` · `GarageSampleData.userVehicle` · `GarageView.swift`

**Observation**

Add a real VIN. The profile receives `sampleData: true`, so the Garage shows the prototype banner for a user-created profile.

**Acceptance criteria**

Separate profile origin from placeholder fields. Verify that saved and newly added user vehicles retain their identity while demo vehicles and sample warranty data remain labeled.

**Closure evidence**

User-created profiles now set sampleData to false. Garage model tests confirmed that real profiles remain distinct from the built-in sample Civic.

### BUG-009

**Garage adapter status is hardcoded**

- **Severity** Medium
- **Status** Open
- **Reported by** Govany
- **Discovered** 2026-12-12
- **Code** `GarageData.swift` · `GarageView.swift`

**Observation**

The sample Civic always says “Connected” and user vehicles always say “Not connected”, independently of the adapter session.

**Acceptance criteria**

Label simulated status explicitly. Show verified connection state for real profiles only when it can be attributed to the vehicle. Otherwise show an unknown or unavailable state. Test connection and disconnect transitions.

## Prototype integration gaps

### BUG-010

**Live readings never reach History charts**

- **Severity** Medium
- **Status** Open
- **Reported by** Govany
- **Discovered** 2026-12-12
- **Code** `ScanViewModel.swift` · `HistoryData.swift` · `HistoryView.swift`

**Observation**

Monitor real sensors, stop, then open History. Live clears its readings and the fault-scan recorder always saves an empty readings dictionary. Only sample sessions supply chart values. This is an integration gap in the current prototype.

**Acceptance criteria**

When recording is implemented, save explicitly recorded readings with timestamps and vehicle association. Verify real charts after relaunch and keep demo data distinct. Preserve the option to monitor without saving.

### BUG-011

**Garage does not reuse available VIN decoding**

- **Severity** Medium
- **Status** Open
- **Reported by** Govany
- **Discovered** 2026-12-12
- **Code** `GarageData.swift` · `NHTSARecallClient.swift`

**Observation**

New profiles use “Vehicle ending …” even though the recall flow can look up year, make and model. This is a prototype integration gap.

**Acceptance criteria**

Reuse the existing partial-VIN lookup when requested. Preserve manual entries and the current offline fallback. Test successful, unavailable and ambiguous lookups.
