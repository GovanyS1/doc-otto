# Doc Otto iOS validation

These checks remain pending after the 2026-12-12 software review. Record the build, device, adapter, vehicle protocol and outcome for each run. Omit full VINs from shared notes. Reopen the linked [bug](BUGS.md) if the behavior returns.

## Native iOS

- [ ] Build in Xcode and run the simulator test target.
- [ ] In Demo mode, start live monitoring, scroll through the readings and enter Customize Dashboard. Confirm the pinned Stop monitoring button remains visible. Tap it and verify monitoring stops without leaving Demo mode or discarding layout edits. Exit the editor, then start monitoring again.
- [ ] Verify that Garage labels the sample Civic and displays user-added vehicles correctly after relaunch ([BUG-008](BUGS.md#bug-008)).
- [ ] Live dashboard: customize, save, relaunch and confirm the layout persists for each Garage vehicle. Confirm Cancel asks before discarding, the last widget can't be removed, sample readings stay labeled, and widgets clear the floating tab bar in both appearances.

## Stationary vehicle checks

- [ ] Test ELM327 Wi-Fi and BLE on CAN and a supported legacy setup where available. Compare stored, pending and permanent codes against a trusted scanner without clearing or inducing faults. Check numbered VIN and fault responses ([BUG-001](BUGS.md#bug-001)).
- [ ] Verify that incomplete ELM327 and BMW ENET coverage is visible in Scan, History and JSON. Check that skipped requests remain distinct from failed ones ([BUG-002](BUGS.md#bug-002)).
- [ ] For ELM327 and BMW ENET, interrupt a scan after VIN retrieval. Confirm the correct Garage association in History and JSON. Switch profiles and start a new scan to check that identity cannot carry over ([BUG-003](BUGS.md#bug-003)).
