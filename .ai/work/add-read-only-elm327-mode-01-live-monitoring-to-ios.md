# Add read-only ELM327 Mode 01 live monitoring to iOS

Status: Implemented on the iOS branch in `f96e524`. Follow the [device checklist](../VALIDATION.md) for remaining validation.


## Intent

Add read-only ELM327 Mode 01 live monitoring to iOS

## Constraints

- Read-only ELM327 over Wi-Fi and BLE. No multicast required.

## Decisions

- Use standard Mode 01 support masks and suppress conflicting responses.

## Completed

- Implemented live monitoring and lifecycle controls. Initial validation passed 57 Swift core tests, 17 model tests in a Linux harness with simulated dependencies, Swift syntax checks, Windows prototype tests and 35 Android tests. The validation wrapper stopped at the Swift shell script on Windows. Swift and Android checks ran separately.

## Remaining

- Build with Xcode and verify physical Wi-Fi and BLE adapters and vehicle responses.

## Follow-up

See [BUG-005](../BUGS.md#bug-005) for sensor error recovery, [BUG-006](../BUGS.md#bug-006) for polling speed and [BUG-010](../BUGS.md#bug-010) for recording.

## Started

2026-12-12T10:22:37.162314-08:00
