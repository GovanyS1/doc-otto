# Add read-only ELM327 Mode 01 live monitoring to iOS

Status: Implemented, pending device verification


## Intent

Add read-only ELM327 Mode 01 live monitoring to iOS

## Constraints

- Read-only ELM327 over Wi-Fi and BLE. No multicast required.

## Decisions

- Use standard Mode 01 support masks and suppress conflicting responses.

## Completed

- Implemented live monitoring and lifecycle controls. Passed 57 Swift core tests, 17 model tests in a Linux harness with simulated dependencies, Swift syntax checks, Windows prototype tests and 35 Android tests. The validation wrapper stopped at the Swift shell script on Windows. Swift and Android checks ran separately.

## Remaining

- Build with Xcode and verify physical Wi-Fi and BLE adapters and vehicle responses.

## Needs Review

- None currently.

## Shared Coordination

GitHub shared coordination was unavailable when this task started.

GitHub CLI 'gh' is not installed.


## Started

2026-12-12T10:22:37.162314-08:00
