# Critical scan correctness (BUG-001 through BUG-003)

Status: Closed on 2026-12-12 after independent software review. See the [bug tracker](../BUGS.md) and [device validation checklist](../VALIDATION.md).

The iOS branch includes these fixes in `990526a`, merged with the earlier Live changes in `90d5f6a`. Independent review passed 85 Swift diagnostic tests and 48 iOS model tests on Linux. The revision notes below preserve the test results at each stage.

## Initial fixes

- ELM327 Modes 03, 07 and 0A accept legacy DTC pairs and ISO 15765-4 replies with a verified count. Reject contradictory framing, malformed payloads, truncated declared frames and empty/missing replies. An explicit zero count is valid; `NO DATA` is not a clean read. Preserve good results from completed modes when an optional mode is unavailable. Keep the required Mode 03 failure and cancellation behavior. See [ELM327 datasheet, pp. 14 and 35](https://www.elmelectronics.com/wp-content/uploads/2017/01/ELM327DS.pdf#page=35).
- Scan results, history and share reports distinguish complete, partial, failed and cancelled. An unavailable category stays unavailable rather than becoming zero. BMW pending and confirmed are assessed from the ECU's evaluated status mask. Keep readable codes from successful categories.
- Compare the returned VIN with the Garage selection captured at scan start. Match only a known real profile with the same VIN and flag mismatches. Missing and unknown VINs stay unassigned. History retains the original association across Garage selection changes; legacy history still loads with unknown completeness and vehicle. The sample Civic and demo are separate from real scans.

## Verification

- Linux Swift diagnostic package: 66 passed, 0 failed. Includes all requested parser examples and new framing, multiple-ECU, partial-result and cancellation tests.
- Linux iOS model harness: 32 scan, Garage and history XCTest tests plus 4 recall-client tests passed, 0 failed. Harness substitutes Apple transport and Combine surfaces; it is not the Xcode test target. Apple Keychain tests were not run in this harness.
- Windows MHD prototype tests (on Linux): 18 passed. Android diagnostic core: 35 passed. Android BLE SDK compilation was skipped because the SDK jar was not present; Android was not modified.
- Swift frontend parsed 14 changed/added Swift files in the validation copy (including retained prior Live Data work). App target remains iOS 16. Direct `git diff --check` passed. Windows `ai validate .` exited at its whitespace wrapper, flagging CRLF in untouched files; the executable suites were run separately.
- No Mac/Xcode was reachable to build and run the full iOS simulator target. An unnumbered short reply can be ambiguous if its bytes also form a valid legacy reply and there is no CAN framing evidence; the parser does not guess an unavailable protocol.

## Hardware follow-up

On an iPhone, test ELM327 BLE and Wi-Fi with a CAN car, another supported legacy protocol if available, and BMW ENET. On a stationary vehicle compare codes to a trusted scanner without clearing or inducing any codes. Verify partial and cancelled scan presentation, JSON report and history, matching and mismatch behavior with two profiles, and no binding when VIN is unavailable. Verify the Live tab still starts and stops independently.

The initial review used local changes and simulated diagnostics.

## Revision 2: BUG-001 and BUG-002 only

Revision 2 addressed BUG-001 and BUG-002. BUG-003 was revisited in Revision 3.

- Generic DTC scans ask the adapter `ATDPN` after `0100`. A bare ID is manual; prefix `A` indicates automatic selection. IDs 1–5 identify supported legacy formats, and 6–9 identify ISO 15765-4 CAN. Unknown, rejected or malformed protocol replies do not justify guessing an unnumbered payload's format. Explicit, validated numbering can establish CAN; contradictory evidence is rejected. J1939/custom protocols are not treated as generic OBD-II. See [ELM327 datasheet, pp. 17 and 35](https://www.elmelectronics.com/wp-content/uploads/2017/01/ELM327DS.pdf#page=17). Live Data does not issue the new adapter query.
- Accepted codes are deduplicated. Independently framed valid entries are kept when other responses reject or fail payload validation, with coverage marked partial and no ECU ID inferred. Ambiguous framing fails closed. A transport failure stops later requests; cancellation does not turn partial data into a clean result.
- Each category records complete, partial, unsupported, unavailable, failed or not attempted. JSON's `diagnostic_modes` includes the outcome and codes or null; `obd_modes` remains available and lists only issued vehicle commands. Logs and history carry coverage; old history remains readable. BMW masks and frozen Garage association are preserved.

| Reproduced fixture | Before Revision 2 | After Revision 2 |
| --- | --- | --- |
| CAN `43 01 01`, VIN unavailable | False `P0101` | No code; Mode 03 unavailable |
| `47 01 03 00` plus `7F 07 12` | Pending code discarded | `P0300` retained; pending partial |
| `43 01 01 33` plus `7F 03 12` | Stored reply discarded and scan failed | `P0133` retained; stored partial |

The ordinary Linux suites passed: 77 Swift diagnostics, 40 iOS model/Garage/history plus 4 recall, 18 Windows prototype and 35 Android core tests. A separate scratch probe verified the three before and after cases. Android BLE sources also compiled against the Android API 35 SDK. Swift syntax and direct Git whitespace checks passed. The Windows `ai validate` wrapper still reports CRLF in unchanged files. The iOS harness substitutes Apple transports/Combine and does not replace native Xcode; Mac Core was offline.

On stationary vehicles, compare to a trusted read-only scanner: test ELM327 Wi-Fi/BLE on ISO CAN and legacy, protocol identification on compatible and older clone adapters, mixed/unavailable replies, cancellation, and BMW ENET masks. Sweep the history and export for the same states and verify the existing VIN association. An adapter with neither a reliable protocol response nor explicit CAN framing may report valid-looking positive data as unavailable by design. Physical results remain unverified.

## Revision 3: numbered CAN validation and interrupted VIN retention

At submission, BUG-001 and BUG-003 were under review. Recorded the supplied independent software/model verification for BUG-002 and BUG-008; neither received a new implementation change.

- The false clean result came from trusting a numbered line once a declared length was met, even if the payload fit in one frame. Standard CAF numbered evidence now requires a declared length of 8–4095 bytes, six data bytes in the first frame, seven in intermediate frames, and an exact final remainder or full-width zero padding. Check all sequence slots, including wrap. A structurally valid group with an invalid/wrong-service payload cannot establish CAN for a bare ambiguous reply. Continue to honor `ATDPN`, keep independent mixed-ECU coverage, and reject contradictory framing. See [ELM327 datasheet pp. 43–45](https://www.elmelectronics.com/wp-content/uploads/2017/01/ELM327DS.pdf#page=43).
- The interrupted VIN loss came from deriving identity only from the final result object. Both readers now emit the validated VIN immediately. The iOS scan model saves it only for the current real run, freezes it for history and JSON on completion, failure, background or cancel, and clears it at an explicit reset or a new scan. A completed VIN cannot change a failed/cancelled status or promote an unavailable code category. The sample/demo remains isolated; history schema and Garage matching rules are unchanged.

| Reproduced input | Before | After |
| --- | --- | --- |
| Unknown protocol with `002` / `0:4300` | Treated as successful empty read | Numbered reply rejected; unavailable, not clean |
| Valid VIN and P0133, then cancel in Mode 07 | P0133 retained; stored VIN and Garage match missing; JSON VIN null | Cancelled and P0133 retained; validated VIN and matching profile persisted in history and report |

Added 7 generic framing tests, 1 BMW-reader timing test and 8 app-model tests, and extended the prior cancellation fixture. Coverage includes valid VIN/DTC framing, missing/duplicate/out-of-order continuations, size and padding errors, wrap, false evidence, legacy conflicts, and unchanged 03/07/0A partial coverage. VIN regressions cover cancellation timing, timeout, backgrounding, malformed results, Garage match/mismatch and unknown/invalid VINs, consecutive scans, stale callbacks, reset, demo isolation and BMW failures.

Validation: 85 Swift diagnostic tests, 48 iOS model tests using a Linux harness, 4 recall-client tests, 18 Windows prototype tests and 35 Android core tests passed. Android BLE compiled with API 35. Separately reproduced both before and after fixtures. Swift syntax parsed for the 16 changed/additional Swift files in the validation copy; direct Git whitespace checks passed. Windows `ai validate` still flags unchanged CRLF lines. Mac Core was offline, so native Xcode/simulator and physical results remain unverified.

Validate on an iPhone with a real ELM327 Wi-Fi/BLE CAN adapter, a supported legacy adapter, and BMW ENET. Compare codes without clearing or inducing faults on a stationary vehicle. Check actual numbered VIN and DTC frames, adapter-specific padding, and known/unmatched VIN retention through cancellation/disconnect and subsequent scans. Only normal-addressing CAF frame widths and unpadded or zero-padded final frames are verified here; nonstandard output fails closed. Revision 3 added no vehicle commands.
