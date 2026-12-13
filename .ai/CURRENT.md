# Current work

## iOS branch handoff · 2026-12-12

The iOS branch includes the ELM327 Live tab and the reviewed scanner fixes through merge `90d5f6a`. See the [iOS guide](../DocOtto/App/iOS/README.md) for setup and the [architecture notes](ARCHITECTURE.md) for transport boundaries.

- **Closed after software review** — BUG-001, BUG-002, BUG-003 and BUG-008. The [critical scan work packet](work/critical-scan-correctness.md) records the three revisions.
- **Open** — Seven [tracker entries](BUGS.md) remain, with no critical issues open. Start with [BUG-004](BUGS.md#bug-004) because loading sample history can evict real sessions. Preserve the prototype data and demo flows.
- **Verification** — The independent Linux review passed 85 Swift diagnostic tests and 48 scan, Garage and History model tests. The model harness substituted Apple-specific dependencies. Earlier simulator and signing checks covered an older build.
- **Pending** — Run the [native iOS and vehicle checklist](VALIDATION.md) on the current revision. Record results separately and reopen affected bugs if behavior regresses.

## Current behavior

ELM327 over Wi-Fi or BLE supports generic emissions scans and [foreground live monitoring](work/add-read-only-elm327-mode-01-live-monitoring-to-ios.md). Live polls the supported subset of 16 standard readings. Samples are not saved to History.

Live now presents readings as the customizable dashboard (Use Case #12). Users can reorder, resize, add and remove widgets, apply Default or Minimal presets, and save or cancel with a discard prompt. Layouts are saved on the device for each Garage vehicle. Without monitoring, the dashboard shows labeled synthetic sample readings. The dashboard was written without a macOS build. Simulator build, tests and visual review are pending. BMW ENET remains a separate Wi-Fi engine scan with a manual gateway option.

Scan results preserve per-category coverage, including partial replies. Once a real VIN is validated, the app keeps that identity for the current scan through cancellation or failure. History retains the original vehicle match. Unknown VINs stay unassigned. The demo uses synthetic data.

Garage can request NHTSA recall campaigns and manufacturer communications by year, make and model. Service Bulletins links to original documents hosted by NHTSA. Optional vPIC lookup uses a partial VIN. Opening the official VIN-specific link sends the full saved VIN. Warranty data is illustrative.

## Other platforms and open decisions

- The Windows MHD experiment returned VIN and raw codes in an earlier user test. Record the verified endpoint, firmware, mode and repeatability when comparing reports.
- Android remains a library. The work packet records 35 JVM tests and BLE source compilation against API 35. Packaging, permissions and phone tests remain pending.
- Confirm supported adapter profiles and vehicle coverage before making compatibility claims. Review Core Bluetooth delegate isolation before switching to Swift 6 language mode.
- Release sequencing, offline code-definition licensing and diagnostic-content review remain open in the [roadmap](PRODUCT.md).

Follow [AGENTS.md](../AGENTS.md) for new work. Prior delivery instructions apply only to their original tasks.
