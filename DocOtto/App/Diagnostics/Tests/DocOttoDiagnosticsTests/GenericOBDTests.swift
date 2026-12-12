import XCTest
@testable import DocOttoDiagnostics

final class GenericOBDTests: XCTestCase {
    func testStandardDTCEncodingAndMultipleECUs() throws {
        let messages = try XCTUnwrap(GenericOBD.messages(
            "03\r43 01 33 00 00\r43 03 00 01 33\r>", echo: "03"))
        XCTAssertEqual(try GenericOBD.parseDTCs(messages, service: 0x03, format: .legacy), ["P0133", "P0300"])
        XCTAssertEqual(try GenericOBD.parseDTCs([[0x47, 0x40, 0x01]], service: 0x07, format: .legacy), ["C0001"])
        XCTAssertEqual(try GenericOBD.parseDTCs([[0x4A, 0x80, 0x0A]], service: 0x0A, format: .legacy), ["B000A"])
        XCTAssertEqual(try GenericOBD.parseDTCs([[0x43, 0, 0, 0, 0]], service: 0x03, format: .legacy), [])
    }

    func testLegacyAndCountedCANReplies() throws {
        let cases: [(String, GenericOBD.DTCFormat, [String])] = [
            ("43 01 33 00 00 00 00", .legacy, ["P0133"]),
            ("43 01 01 33", .can, ["P0133"]),
            ("43 02 01 33 03 00", .can, ["P0133", "P0300"]),
            ("43 00", .can, [])
        ]
        for (reply, format, expected) in cases {
            let frames = try XCTUnwrap(GenericOBD.messages(reply, echo: "03"))
            XCTAssertEqual(try GenericOBD.parseDTCs(frames, service: 0x03, format: format), expected, reply)
        }
        XCTAssertNil(try GenericOBD.messages("NO DATA", echo: "03"))
    }

    func testCANCountIsValidatedSeparatelyForEveryECU() throws {
        let reply = "43 00\r00A\r0:430401330300\r1:0123D016\r43 01 01 33\r>"
        let frames = try XCTUnwrap(GenericOBD.messages(reply, echo: "03"))
        XCTAssertEqual(try GenericOBD.parseDTCs(frames, service: 0x03, format: .can),
                       ["P0123", "P0133", "P0300", "U1016"])
        XCTAssertThrowsError(try GenericOBD.parseDTCs(frames + [[0x43, 2, 1, 0x33]], service: 0x03, format: .can))
        XCTAssertThrowsError(try GenericOBD.parseDTCs(frames + [[0x43, 2, 1]], service: 0x03, format: .can))
        XCTAssertThrowsError(try GenericOBD.messages("00A\r004\r0:43010133", echo: "03"))
    }

    func testMissingInconsistentAndPaddedDTCsAreRejected() throws {
        XCTAssertThrowsError(try GenericOBD.parseDTCs([], service: 0x03, format: .can))
        XCTAssertThrowsError(try GenericOBD.parseDTCs([[]], service: 0x03, format: .can))
        for reply in ["43", "43 02 01 33", "43 00 01 33", "43 01 00 00",
                      "43 01 01 33 00 00", "43 00 00 01 33", "43 04 01 33 03 00 01 23 D0"] {
            let frames = try XCTUnwrap(GenericOBD.messages(reply, echo: "03"))
            XCTAssertThrowsError(try GenericOBD.parseDTCs(frames, service: 0x03, format: .can), reply)
        }
    }

    func testMultiFrameVINAndOptionalNoData() throws {
        let raw = "014\r0:490201303030\r1:30303030303030\r2:30303030303030\r>"
        let frames = try XCTUnwrap(GenericOBD.messages(raw, echo: "0902"))
        XCTAssertEqual(try GenericOBD.parseVIN(frames), "00000000000000000")
        XCTAssertNil(try GenericOBD.messages("0902\rNO DATA\r>", echo: "0902"))
        XCTAssertThrowsError(try GenericOBD.messages("014\r0:490201303030\r>", echo: "0902"))
        XCTAssertThrowsError(try GenericOBD.messages("430133\rNO DATA", echo: "03"))
    }

    func testInvalidFramesNeverReturnAFalseCleanResult() {
        XCTAssertThrowsError(try GenericOBD.parseDTCs([[0x43, 0x01]], service: 0x03, format: .can))
        XCTAssertThrowsError(try GenericOBD.parseDTCs([[0x47, 0x01, 0x33]], service: 0x03, format: .can))
        XCTAssertThrowsError(try GenericOBD.validateProbe([[0x41, 0x00]]))
        XCTAssertThrowsError(try GenericOBD.parseVIN([[0x49, 0x02, 0x01, 0x41]]))
    }

    @MainActor
    func testGenericScanUsesAutomaticProtocolAndReadOnlyModes() async throws {
        let fake = FakeOBDChannel()
        let reader = GenericOBDReader(makeChannel: { fake })
        var stages: [String] = []
        let scan = try await reader.scan(onStage: { stage in
            switch stage {
            case .connecting: stages.append("connecting")
            case .readingVIN: stages.append("vin")
            case .readingFaults: stages.append("codes")
            }
        })
        XCTAssertEqual(stages, ["connecting", "vin", "codes"])
        XCTAssertNil(scan.vin)
        XCTAssertEqual(scan.storedCodes, ["P0133"])
        XCTAssertEqual(scan.pendingCodes, [])
        XCTAssertNil(scan.permanentCodes)
        XCTAssertEqual(fake.commands, ["ATZ", "ATE0", "ATL0", "ATS0", "ATH0", "ATSP0", "0100", "ATDPN", "0902", "03", "07", "0A"])
        XCTAssertEqual(scan.permanentMode.status, .unavailable)
        XCTAssertTrue(fake.closed)
    }

    @MainActor
    func testCANScanPreservesStatusAcrossAllModes() async throws {
        let fake = FakeOBDChannel()
        fake.replies = ["ATDPN": "A6", "03": "43 00", "07": "47 01 03 00", "0A": "4A 01 01 33"]
        let scan = try await GenericOBDReader(makeChannel: { fake }).scan()
        XCTAssertEqual(scan.storedCodes, [])
        XCTAssertEqual(scan.codes, [OBDCode(code: "P0300", status: .pending),
                                    OBDCode(code: "P0133", status: .permanent)])
    }

    @MainActor
    func testNumberedVINPreventsTruncatedCANFromLookingLikeLegacy() async {
        let fake = FakeOBDChannel()
        fake.replies = ["ATDPN": "?", "0902": "014\r0:490201303030\r1:30303030303030\r2:30303030303030",
                        "03": "43 02 01"]
        do {
            _ = try await GenericOBDReader(makeChannel: { fake }).scan()
            XCTFail("Truncated CAN response became a legacy code")
        } catch {
            XCTAssertEqual(fake.commands.last, "03")
            XCTAssertTrue(fake.closed)
        }
    }

    @MainActor
    func testKnownCANRejectsShortLegacyShapedOptionalReply() async throws {
        let fake = FakeOBDChannel()
        fake.replies = ["ATDPN": "A6", "03": "43 00", "07": "47 02 01", "0A": "4A 00"]
        let scan = try await GenericOBDReader(makeChannel: { fake }).scan()
        XCTAssertEqual(scan.pendingMode.status, .unavailable)
        XCTAssertNil(scan.pendingCodes)
        XCTAssertEqual(scan.permanentCodes, [])
    }

    @MainActor
    func testInvalidOptionalPromptDoesNotLoseOtherCategories() async throws {
        let fake = FakeOBDChannel()
        fake.replies = ["ATDPN": "A6", "03": "43 01 01 33", "07": "47 02 03 00", "0A": "4A 01 01 33"]
        let scan = try await GenericOBDReader(makeChannel: { fake }).scan()
        XCTAssertEqual(scan.storedCodes, ["P0133"])
        XCTAssertNil(scan.pendingCodes)
        XCTAssertEqual(scan.permanentCodes, ["P0133"])
    }

    @MainActor
    func testOptionalTimeoutStopsRequestsAndRetainsCompletedCategories() async throws {
        for mode in ["07", "0A"] {
            let fake = FakeOBDChannel()
            fake.replies = ["ATDPN": "A6", "03": "43 01 01 33", "07": "47 01 03 00"]
            fake.failures[mode] = DiagnosticError.timeout
            let scan = try await GenericOBDReader(makeChannel: { fake }).scan()
            XCTAssertEqual(scan.storedCodes, ["P0133"])
            XCTAssertEqual(scan.pendingCodes, mode == "07" ? nil : ["P0300"])
            XCTAssertNil(scan.permanentCodes)
            XCTAssertEqual(scan.pendingMode.status, mode == "07" ? .failed : .complete)
            XCTAssertEqual(scan.permanentMode.status, mode == "07" ? .notAttempted : .failed)
            XCTAssertEqual(fake.commands.last, mode)
            XCTAssertTrue(fake.closed)
        }
    }

    @MainActor
    func testOptionalCancellationIsNotAPartialSuccess() async {
        let fake = FakeOBDChannel()
        fake.failures["07"] = CancellationError()
        do {
            _ = try await GenericOBDReader(makeChannel: { fake }).scan()
            XCTFail("Expected cancellation")
        } catch {
            XCTAssertTrue(error is CancellationError)
            XCTAssertEqual(fake.commands.last, "07")
            XCTAssertTrue(fake.closed)
        }
    }

    @MainActor
    func testMode03NoDataCannotBeReportedAsNoFaults() async {
        let fake = FakeOBDChannel()
        fake.storedReply = "NO DATA"
        do {
            _ = try await GenericOBDReader(makeChannel: { fake }).scan()
            XCTFail("A missing stored-code response is not a successful empty scan")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("unknown"))
            XCTAssertTrue(fake.closed)
        }
    }

    func testATDPNProtocolNumbersAndInvalidResponses() {
        for id in 1...9 {
            let expected: GenericOBD.DTCFormat = id <= 5 ? .legacy : .can
            XCTAssertEqual(GenericOBD.activeFormat("\(id)"), expected)
            XCTAssertEqual(GenericOBD.activeFormat("AT DPN\ra\(id)\r>"), expected)
        }
        for raw in ["?", "", "0", "A0", "AUTO", "A66", "66", "A6\r3", "NO DATA", "A6?"] {
            XCTAssertEqual(GenericOBD.activeFormat(raw), .unknown, raw)
        }
        for raw in ["A", "B", "C", "AA", "AB", "AC"] {
            XCTAssertEqual(GenericOBD.activeFormat(raw), .unsupported, raw)
        }
    }

    func testTruncatedCANIsNotLegacyWithoutReliableEvidence() throws {
        let frames: [[UInt8]] = [[0x43, 0x01, 0x01]]
        XCTAssertThrowsError(try GenericOBD.parseDTCs(frames, service: 0x03, format: .can))
        XCTAssertThrowsError(try GenericOBD.parseDTCs(frames, service: 0x03))
        XCTAssertEqual(try GenericOBD.parseDTCs(frames, service: 0x03, format: .legacy), ["P0101"])
        XCTAssertThrowsError(try GenericOBD.parseDTCs([[0x43, 0]], service: 0x03))
        XCTAssertThrowsError(try GenericOBD.parseDTCs([[0x43, 1, 1, 0x33]], service: 0x03, format: .legacy))
        XCTAssertThrowsError(try GenericOBD.parseDTCs([[0x43, 1, 0x33, 0, 0, 0, 0]], service: 0x03, format: .can))
    }

    @MainActor
    func testAutomaticAndManualFormatsWithUnavailableVIN() async throws {
        for (protocolID, response) in [("A6", "43 01 01 33"), ("9", "43 01 01 33"),
                                       ("A3", "43 01 33 00 00 00 00"), ("5", "43 01 33")] {
            let fake = FakeOBDChannel()
            fake.replies = ["ATDPN": protocolID, "03": response, "07": "NO DATA"]
            let scan = try await GenericOBDReader(makeChannel: { fake }).scan()
            XCTAssertNil(scan.vin)
            XCTAssertEqual(scan.storedMode.status, .complete)
            XCTAssertEqual(scan.storedCodes, ["P0133"])
            XCTAssertEqual(scan.pendingMode.status, .unavailable)
            XCTAssertNil(scan.pendingMode.codes)
        }
    }

    @MainActor
    func testUnknownOrContradictoryProtocolCannotInventStoredCodes() async {
        for (protocolID, response) in [("A6", "43 01 01"), ("7", "43 02 01 33"),
                                       ("?", "43 01 01"), ("A6A", "43 01 01"),
                                       ("?", "43 00"), ("A3", "43 01 01 33")] {
            let fake = FakeOBDChannel()
            fake.replies = ["ATDPN": protocolID, "03": response]
            var stored: OBDModeResult?
            do {
                _ = try await GenericOBDReader(makeChannel: { fake }).scan(onMode: { name, result in
                    if name == "03" { stored = result }
                })
                XCTFail("Accepted \(protocolID) / \(response)")
            } catch {
                XCTAssertEqual(stored?.status, .unavailable)
                XCTAssertNil(stored?.codes)
                XCTAssertEqual(fake.commands.last, "03")
                XCTAssertTrue(fake.closed)
            }
        }
    }

    @MainActor
    func testUnsupportedATDPNCanUseValidatedNumberedCANFrames() async throws {
        for numberedVIN in [true, false] {
            let fake = FakeOBDChannel()
            fake.replies = ["ATDPN": "?", "07": "47 00", "0A": "4A 00"]
            if numberedVIN {
                fake.replies["0902"] = "014\r0:490201303030\r1:30303030303030\r2:30303030303030"
                fake.replies["03"] = "43 01 01 33"
            } else {
                fake.replies["03"] = "008\r0:430301330300\r1:0123"
            }
            let scan = try await GenericOBDReader(makeChannel: { fake }).scan()
            XCTAssertTrue(scan.storedCodes.contains("P0133"))
            XCTAssertEqual(scan.pendingMode, OBDModeResult(status: .complete, codes: []))
        }
    }

    @MainActor
    func testATDPNTimeoutDoesNotIssueAnotherRequest() async {
        let fake = FakeOBDChannel()
        fake.failures["ATDPN"] = DiagnosticError.timeout
        do {
            _ = try await GenericOBDReader(makeChannel: { fake }).scan()
            XCTFail("Lost command framing")
        } catch {
            XCTAssertEqual(fake.commands.last, "ATDPN")
            XCTAssertTrue(fake.closed)
        }
    }

    @MainActor
    func testMixedECURejectionsRetainAllModesRegardlessOfOrder() async throws {
        for reverse in [true, false] {
            let fake = FakeOBDChannel()
            fake.replies["ATDPN"] = "A6"
            for (mode, positive) in [("03", "43 01 01 33"), ("07", "47 01 03 00"), ("0A", "4A 00")] {
                let rejection = "7F \(mode) 12"
                fake.replies[mode] = reverse ? "\(rejection)\r\(positive)" : "\(positive)\r\(rejection)"
            }
            let scan = try await GenericOBDReader(makeChannel: { fake }).scan()
            XCTAssertEqual(scan.storedCodes, ["P0133"])
            XCTAssertEqual(scan.pendingCodes, ["P0300"])
            XCTAssertEqual(scan.permanentCodes, [])
            for result in [scan.storedMode, scan.pendingMode, scan.permanentMode] {
                XCTAssertEqual(result.status, .partial)
                XCTAssertTrue(result.detail?.contains("ECU rejected") == true)
            }
        }
    }

    @MainActor
    func testNegativeOnlyAndDuplicateECURows() async throws {
        let fake = FakeOBDChannel()
        fake.replies = ["ATDPN": "6", "03": "43010133\r430203000133\r4300",
                        "07": "7F0711\r7F0712", "0A": "7F0A11\r7F0A78"]
        let scan = try await GenericOBDReader(makeChannel: { fake }).scan()
        XCTAssertEqual(scan.storedMode, OBDModeResult(status: .complete, codes: ["P0133", "P0300"]))
        XCTAssertEqual(scan.pendingMode.status, .unsupported)
        XCTAssertNil(scan.pendingCodes)
        XCTAssertEqual(scan.permanentMode.status, .unavailable)
        XCTAssertNil(scan.permanentCodes)
    }

    @MainActor
    func testMalformedECURowsNeverContributeCodesOrEraseOtherRows() async throws {
        for bad in ["43 02 03 00", "43 02 03 00 00 00", "43 01 01", "43 XX"] {
            for reply in ["\(bad)\r43010133", "43010133\r\(bad)"] {
                let fake = FakeOBDChannel()
                fake.replies = ["ATDPN": "6", "03": reply, "07": "47 00"]
                let scan = try await GenericOBDReader(makeChannel: { fake }).scan()
                XCTAssertEqual(scan.storedMode.status, .partial)
                XCTAssertEqual(scan.storedCodes, ["P0133"])
            }
        }
    }

    @MainActor
    func testBrokenNumberedFramingIsNotAnIndependentECURow() async throws {
        let fake = FakeOBDChannel()
        fake.replies = ["ATDPN": "A6", "03": "4300", "07": "47010300\r008\r0:47030133", "0A": "4A00"]
        let scan = try await GenericOBDReader(makeChannel: { fake }).scan()
        XCTAssertEqual(scan.pendingMode.status, .unavailable)
        XCTAssertNil(scan.pendingCodes)
        XCTAssertEqual(scan.permanentCodes, [])
    }

    @MainActor
    func testModeEventsTrackOnlyDispatchedRequests() async throws {
        let fake = FakeOBDChannel()
        fake.failures["07"] = DiagnosticError.timeout
        var events: [String] = []
        let scan = try await GenericOBDReader(makeChannel: { fake }).scan(onMode: { mode, result in
            events.append(mode + ":" + (result?.status.rawValue ?? "start"))
        })
        XCTAssertEqual(events, ["0100:start", "0100:complete", "0902:start", "0902:unavailable",
                                "03:start", "03:complete", "07:start", "07:failed"])
        XCTAssertEqual(scan.pendingMode.status, .failed)
        XCTAssertEqual(scan.permanentMode.status, .notAttempted)
        XCTAssertNil(scan.permanentCodes)
    }

    func testNumberedFramesRequireRealSegmentationAndValidLengths() throws {
        for reply in [
            "002\r0:4300", "004\r0:43010133", "007\r0:430201330300\r1:00",
            "1000\r0:430301330300\r1:0123", "0:430301330300\r1:0123",
            "008\r0:430301330300", "008\r0:430301330300\r2:0123",
            "008\r0:430301330300\r0:0123", "008\r1:430301330300\r0:0123",
            "008\r0:4303013303\r1:000123", "008\r0:43030133030001\r1:23",
            "00E\r0:430601330300\r1:010201030104\r2:0105",
            "00E\r0:430601330300\r1:01020103010401\r1:05",
            "009\r0:430301330300\r1:0123", "008\r0:430301330300\r1:012300",
            "008\r0:430301330300\r1:01230000000001", "008\r0:430301330300\r1:0123000000000000"
        ] {
            XCTAssertThrowsError(try GenericOBD.messages(reply, echo: "03"), reply)
        }
    }

    func testNumberedSequenceWrapsFromFToZero() throws {
        // 112 bytes = 6 + 15 * 7 + 1. The final one-byte row has index 0 again.
        var rows = ["070", "0:433701330133"]
        for index in 1...15 {
            let data = index.isMultiple(of: 2) ? "33013301330133" : "01330133013301"
            rows.append(String(index, radix: 16) + ":" + data)
        }
        let raw = rows.joined(separator: "\r")
        let frames = try XCTUnwrap(GenericOBD.messages(raw + "\r0:33", echo: "03"))
        XCTAssertEqual(try GenericOBD.parseDTCs(frames, service: 0x03, format: .can), ["P0133"])
        XCTAssertThrowsError(try GenericOBD.messages(raw + "\r1:33", echo: "03"))
    }

    @MainActor
    func testInvalidNumberingNeverEstablishesCANForUnknownAdapter() async {
        for reply in ["002\r0:4300", "004\r0:43010133", "002\r0:4300\r4300",
                      "008\r0:430201330300\r1:0123\r4300", "008\r0:470301330300\r1:0123\r4300"] {
            let fake = FakeOBDChannel()
            fake.replies = ["ATDPN": "?", "0902": "NO DATA", "03": reply]
            var stored: OBDModeResult?
            do {
                _ = try await GenericOBDReader(makeChannel: { fake }).scan(onMode: { command, result in
                    if command == "03" { stored = result }
                })
                XCTFail("Invalid CAN evidence: \(reply)")
            } catch {
                XCTAssertEqual(stored?.status, .unavailable)
                XCTAssertNil(stored?.codes)
                XCTAssertEqual(fake.commands.last, "03")
            }
        }
    }

    @MainActor
    func testNumberedDTCsWithPaddingAndMixedECUCoverage() async throws {
        let fake = FakeOBDChannel()
        fake.replies = ["ATDPN": "?", "03": "008\r0:430301330300\r1:0123",
                        "07": "008\r0:470301330300\r1:0123\r7F0712",
                        "0A": "008\r0:4A0301330300\r1:01230000000000"]
        let scan = try await GenericOBDReader(makeChannel: { fake }).scan()
        let expected = ["P0123", "P0133", "P0300"]
        XCTAssertEqual(scan.storedMode, OBDModeResult(status: .complete, codes: expected))
        XCTAssertEqual(scan.pendingMode.status, .partial)
        XCTAssertEqual(scan.pendingCodes, expected)
        XCTAssertEqual(scan.permanentMode, OBDModeResult(status: .complete, codes: expected))
    }

    @MainActor
    func testInvalidOptionalNumberingNeverBecomesCleanEvenOnKnownCAN() async throws {
        let fake = FakeOBDChannel()
        fake.replies = ["ATDPN": "A6", "03": "43010133", "07": "002\r0:4700",
                        "0A": "004\r0:4A010133"]
        let scan = try await GenericOBDReader(makeChannel: { fake }).scan()
        XCTAssertEqual(scan.storedCodes, ["P0133"])
        XCTAssertEqual(scan.pendingMode.status, .unavailable)
        XCTAssertEqual(scan.permanentMode.status, .unavailable)
        XCTAssertNil(scan.pendingCodes)
        XCTAssertNil(scan.permanentCodes)
    }

    @MainActor
    func testNumberedCANContradictsReportedLegacyProtocol() async {
        for (command, response) in [("0902", "014\r0:490201314847\r1:434D3832363333\r2:41303034333532"),
                                    ("03", "008\r0:430301330300\r1:0123")] {
            let fake = FakeOBDChannel()
            fake.replies = ["ATDPN": "A3", command: response]
            do {
                _ = try await GenericOBDReader(makeChannel: { fake }).scan(onVIN: { _ in
                    XCTFail("A contradictory VIN must not be published")
                })
                XCTFail("Legacy protocol accepted CAN framing")
            } catch {
                XCTAssertEqual(fake.commands.last, command)
            }
        }
    }

    @MainActor
    func testVINCallbackPublishesOnlyValidatedIdentityBeforeInterruption() async {
        let valid = "014\r0:490201314847\r1:434D3832363333\r2:41303034333532"
        for reply in [valid, "NO DATA", valid.replacingOccurrences(of: "314847", with: "494847")] {
            let fake = FakeOBDChannel()
            fake.replies = ["ATDPN": "A6", "0902": reply, "03": "43010133"]
            fake.failures["07"] = CancellationError()
            var received: [String] = []
            do {
                _ = try await GenericOBDReader(makeChannel: { fake }).scan(onVIN: { value in
                    XCTAssertEqual(fake.commands.last, "0902")
                    received.append(value)
                })
                XCTFail("Expected invalid VIN or interruption")
            } catch {
                XCTAssertEqual(received, reply == valid ? ["1HGCM82633A004352"] : [])
                XCTAssertEqual(fake.commands.last, reply == valid || reply == "NO DATA" ? "07" : "0902")
            }
        }
    }

    func testLiveConversionsAndAmbiguity() throws {
        XCTAssertEqual(try LivePID.rpm.decode([[65, 12, 0x1A, 0xF8]]), 1726)
        XCTAssertEqual(try LivePID.speed.decode([[65, 13, 0]]), 0)
        XCTAssertEqual(try LivePID.coolant.decode([[65, 5, 130]]), 90)
        XCTAssertEqual(try LivePID.voltage.decode([[65, 66, 0x30, 0xD4]]), 12.5)
        XCTAssertEqual(try LivePID.shortTrim1.decode([[65, 6, 96]]), -25)
        XCTAssertEqual(try LivePID.throttle.decode([[65, 17, 255]]), 100)
        XCTAssertNil(try LivePID.speed.decode([[65, 13, 15], [65, 13, 16]]))
        XCTAssertNil(try LivePID.speed.decode([[127, 1, 18]]))
        XCTAssertThrowsError(try LivePID.rpm.decode([[65, 12, 10]]))
        XCTAssertThrowsError(try LivePID.speed.decode([[65, 5, 10]]))
    }

    @MainActor
    func testLiveDiscoveryCombinesECUsAndFollowsContinuationBits() async throws {
        let fake = FakeOBDChannel()
        fake.replies = ["0100": "410000100001\r410000080000",
                        "0120": "412000020001", "0140": "414040000010"]
        let sensors = try await LiveOBD.discover(fake)
        XCTAssertEqual(sensors, [.rpm, .speed, .voltage, .oil, .fuel])
        XCTAssertEqual(Array(fake.commands.suffix(3)), ["0100", "0120", "0140"])
    }

    @MainActor
    func testLivePollsOnlySupportedSensorsAndCancels() async {
        let fake = FakeOBDChannel()
        fake.replies = ["0100": "410000080000", "010D": "410D32"]
        var readings: [Double?] = []
        let task = Task {
            try await LiveOBD.monitor(fake, onDiscovery: { XCTAssertEqual($0, [.speed]) },
                                      onReading: { pid, value in
                XCTAssertEqual(pid, .speed)
                readings.append(value)
                fake.replies["010D"] = "NO DATA"
                if readings.count == 2 { withUnsafeCurrentTask { $0?.cancel() } }
            })
        }
        do { try await task.value; XCTFail("Expected cancellation") }
        catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertEqual(readings, [50, nil])
        XCTAssertEqual(Array(fake.commands.suffix(3)), ["0100", "010D", "010D"])
        XCTAssertTrue(fake.closed)
    }

    @MainActor
    func testEmptyLiveSupportClosesChannel() async {
        let fake = FakeOBDChannel()
        fake.replies = ["0100": "410000000000"]
        do {
            try await LiveOBD.monitor(fake, onDiscovery: { _ in XCTFail() }, onReading: { _, _ in XCTFail() })
            XCTFail("Expected unsupported vehicle")
        } catch { XCTAssertTrue(fake.closed) }
    }

}

@MainActor
private final class FakeOBDChannel: AdapterCommandChannel {
    var commands: [String] = []
    var closed = false
    var replies: [String: String] = [:]
    var failures: [String: Error] = [:]
    var storedReply = "4301330000"

    func connect() async throws {}

    func command(_ text: String) async throws -> String {
        commands.append(text)
        if let error = failures[text] { throw error }
        if let reply = replies[text] { return reply }
        switch text {
        case "ATZ": return "ELM327 v1.5"
        case "ATE0", "ATL0", "ATS0", "ATH0", "ATSP0": return "OK"
        case "0100": return "SEARCHING...\r4100BE3FA813"
        case "ATDPN": return "A3"
        case "0902": return "NO DATA"
        case "03": return storedReply
        case "07": return "470000"
        case "0A": return "NO DATA"
        default: throw DiagnosticError.invalidConfiguration("Unexpected OBD command \(text)")
        }
    }

    func disconnect() { closed = true }
}
