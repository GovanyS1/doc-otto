import Foundation

/// SAE J1979 emissions diagnostics. These services are not manufacturer-enhanced
/// module diagnostics; the adapter must expose an ELM327-style ASCII interface.
public enum OBDCodeStatus: String, Codable, Sendable, CaseIterable {
    case stored = "Stored"
    case pending = "Pending"
    case permanent = "Permanent"
}

public struct OBDCode: Codable, Equatable, Sendable, Identifiable {
    public let code: String
    public let status: OBDCodeStatus

    public var id: String { "\(status.rawValue):\(code)" }
}

public enum OBDModeStatus: String, Codable, Sendable {
    case complete, partial, unsupported, unavailable, failed
    case notAttempted = "not_attempted"
}

public struct OBDModeResult: Codable, Equatable, Sendable {
    public let status: OBDModeStatus
    /// Nil means no reliable result. Even an explicit empty list may have partial coverage.
    public let codes: [String]?
    public let detail: String?

    public init(status: OBDModeStatus, codes: [String]? = nil, detail: String? = nil) {
        self.status = status
        self.codes = codes
        self.detail = detail
    }

    fileprivate static func failure(_ error: Error) -> Self {
        let reason: String
        switch error {
        case is CancellationError: reason = "Request cancelled."
        case DiagnosticError.timeout: reason = "Request timed out."
        case DiagnosticError.disconnected: reason = "Adapter disconnected."
        default: reason = "Diagnostic request failed."
        }
        return Self(status: .failed, detail: reason)
    }
}

public struct GenericOBDScan: Codable, Equatable, Sendable {
    public let startedAt: Date
    public let finishedAt: Date
    public let targetLabel: String
    public let vin: String?
    /// Optional services are nil when not supported or when no reliable reply arrived.
    /// An empty list, unlike nil, is a completed reply with no codes.
    public let storedCodes: [String]
    public let pendingCodes: [String]?
    public let permanentCodes: [String]?

    // Keep the original Codable keys. Older snapshots did not record why a mode was missing.
    let modeResults: [String: OBDModeResult]?

    public var storedMode: OBDModeResult { mode("03", storedCodes) }
    public var pendingMode: OBDModeResult { mode("07", pendingCodes) }
    public var permanentMode: OBDModeResult { mode("0A", permanentCodes) }

    private func mode(_ key: String, _ codes: [String]?) -> OBDModeResult {
        modeResults?[key] ?? OBDModeResult(status: codes == nil ? .unavailable : .complete, codes: codes)
    }

    public var codes: [OBDCode] {
        storedCodes.map { OBDCode(code: $0, status: .stored) }
        + (pendingCodes ?? []).map { OBDCode(code: $0, status: .pending) }
        + (permanentCodes ?? []).map { OBDCode(code: $0, status: .permanent) }
    }
}

/// ELM327 prompt replies have varying whitespace; CAN multi-frame responses can
/// be displayed as numbered chunks with a length line (e.g. 014, 0:..., 1:...).
/// Do not turn malformed or missing data into an empty fault list.
public enum GenericOBD {
    public static func messages(_ reply: String, echo: String) throws -> [[UInt8]]? {
        try framedMessages(reply, echo: echo)?.messages
    }

    // Preserve numbered ISO-TP framing as evidence of CAN even with headers off.
    fileprivate static func framedMessages(_ reply: String, echo: String, forDTCs: Bool = false) throws
        -> (messages: [[UInt8]], numbered: [[UInt8]])? {
        var numbered: [[UInt8]] = []
        var messages: [[UInt8]] = []
        var assembling: [UInt8] = []
        var remaining: Int?
        var nextChunk = 0
        var sawNoData = false

        func hexBytes(_ text: String) throws -> [UInt8] {
            let compact = text.filter { !$0.isWhitespace }.uppercased()
            guard !compact.isEmpty, compact.count % 2 == 0,
                  compact.utf8.allSatisfy({ (48...57).contains($0) || (65...70).contains($0) }) else {
                throw DiagnosticError.malformedResponse("Unexpected ELM327 reply: \(text)")
            }
            let chars = Array(compact)
            return stride(from: 0, to: chars.count, by: 2).compactMap {
                UInt8(String(chars[$0...($0 + 1)]), radix: 16)
            }
        }

        for raw in reply.replacingOccurrences(of: ">", with: "").components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            if line.isEmpty || line.replacingOccurrences(of: " ", with: "") == echo.uppercased() { continue }
            if line == "SEARCHING..." || line.hasPrefix("BUS INIT:") { continue }
            if line == "NO DATA" { sawNoData = true; continue }
            if ["?", "STOPPED", "UNABLE TO CONNECT", "BUS ERROR", "CAN ERROR", "BUFFER FULL", "ERROR"].contains(line) {
                throw DiagnosticError.adapter(line)
            }
            let compact = line.filter { !$0.isWhitespace }
            // ELM327DSK pp. 43–45: CAF prints the 12-bit length separately.
            // Single-frame data (at most seven bytes) must never use this form.
            if !compact.contains(":"), compact.count == 3 || (compact.count == 4 && compact.first == "0") {
                guard remaining == nil, let length = Int(compact, radix: 16),
                      compact.utf8.allSatisfy({ (48...57).contains($0) || (65...70).contains($0) }),
                      (8...4095).contains(length) else {
                    throw DiagnosticError.malformedResponse("Invalid ELM multi-frame length.")
                }
                remaining = length
                continue
            }
            if compact.count >= 3, compact[compact.index(after: compact.startIndex)] == ":",
               let index = Int(String(compact.first!), radix: 16) {
                guard let needed = remaining, index == nextChunk else {
                    throw DiagnosticError.malformedResponse("Missing or out-of-order ELM multi-frame chunk.")
                }
                let bytes = try hexBytes(String(compact.dropFirst(2)))
                // Six data bytes in the first frame, seven in every continuation
                // except the last. A full-width final row may have zero padding.
                let count = assembling.isEmpty ? 6 : min(7, needed)
                guard bytes.count == count ||
                    (needed < 7 && bytes.count == 7 && bytes.dropFirst(count).allSatisfy({ $0 == 0 })) else {
                    throw DiagnosticError.malformedResponse("Invalid CAN segment size or padding.")
                }
                assembling += bytes.prefix(count)
                if count == needed {
                    numbered.append(assembling)
                    messages.append(assembling)
                    assembling = []
                    remaining = nil
                    nextChunk = 0
                } else {
                    remaining = needed - count
                    nextChunk = (nextChunk + 1) & 0x0F
                }
                continue
            }
            guard remaining == nil else {
                throw DiagnosticError.malformedResponse("Incomplete ELM multi-frame reply.")
            }
            do {
                messages.append(try hexBytes(line))
            } catch {
                // A bad independent row cannot erase another ECU's valid response.
                // An invalid segment marker, however, makes frame assembly ambiguous.
                guard forDTCs, !line.contains(":") else { throw error }
                messages.append([]) // Invalid row; never a successful empty scan.
            }
        }
        guard remaining == nil else {
            throw DiagnosticError.malformedResponse("Truncated ELM multi-frame reply.")
        }
        if sawNoData {
            guard messages.isEmpty else {
                throw DiagnosticError.malformedResponse("Conflicting ELM no-data and positive responses.")
            }
            return nil
        }
        guard !messages.isEmpty else {
            throw DiagnosticError.malformedResponse("Adapter did not provide a diagnostic reply.")
        }
        return (messages, numbered)
    }

    public static func validateProbe(_ messages: [[UInt8]]) throws {
        guard messages.contains(where: { $0.count == 6 && $0.starts(with: [0x41, 0x00]) }) else {
            throw DiagnosticError.malformedResponse("No valid OBD-II Mode 01 response. Check adapter protocol and ignition.")
        }
    }

    public enum DTCFormat: Equatable { case can, legacy, unknown, unsupported }

    // ELM327DSK pp. 17 and 26: optional auto-search prefix A, then one protocol ID.
    static func activeFormat(_ raw: String) -> DTCFormat {
        let lines = raw.uppercased().components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && $0 != ">" && $0.replacingOccurrences(of: " ", with: "") != "ATDPN" }
        guard lines.count == 1 else { return .unknown }
        var id = lines[0]
        if id.last == ">" { id.removeLast() }
        if id.count == 2 && id.first == "A" { id.removeFirst() }
        switch id {
        case "1", "2", "3", "4", "5": return .legacy
        case "6", "7", "8", "9": return .can
        case "A", "B", "C": return .unsupported // J1939 / custom CAN is not generic ISO 15765-4.
        default: return .unknown
        }
    }

    /// Array-only callers cannot express incomplete coverage, so reject incomplete reads.
    public static func parseDTCs(_ messages: [[UInt8]], service: UInt8,
                                 format: DTCFormat = .unknown) throws -> [String] {
        let result = try dtcResult(messages, service: service, format: format)
        guard result.status == .complete, let codes = result.codes else {
            throw DiagnosticError.malformedResponse(result.detail ?? "Incomplete DTC response.")
        }
        return codes
    }

    /// Each line (or assembled multi-frame message) stands on its own. Never commit
    /// a prefix from a malformed message, or infer ECU identity from line order.
    static func dtcResult(_ messages: [[UInt8]], service: UInt8, format: DTCFormat) throws -> OBDModeResult {
        guard [0x03, 0x07, 0x0A].contains(service) else {
            throw DiagnosticError.invalidConfiguration("Unsupported DTC request.")
        }
        var codes: Set<String> = []
        var positive = false
        var invalid = false
        var rejections: Set<UInt8> = []
        for message in messages {
            if message.count == 3 && message.starts(with: [0x7F, service]) {
                rejections.insert(message[2])
            } else if let valid = decodeDTCs(message, service: service, format: format) {
                positive = true
                codes.formUnion(valid)
            } else {
                invalid = true
            }
        }
        var notes: [String] = []
        if !rejections.isEmpty {
            let reasons = rejections.sorted().map { String(format: "%02X", $0) }.joined(separator: ", ")
            notes.append("An ECU rejected the request (NRC \(reasons)).")
        }
        if invalid {
            notes.append(format == .unknown ? "Active diagnostic protocol is unknown."
                         : "An invalid or contradictory diagnostic response was discarded.")
        }
        let detail = notes.isEmpty ? nil : notes.joined(separator: " ")
        if positive {
            return OBDModeResult(status: notes.isEmpty ? .complete : .partial,
                                 codes: codes.sorted(), detail: detail)
        }
        let unsupported = !invalid && !rejections.isEmpty && rejections.isSubset(of: [0x11, 0x12])
        return OBDModeResult(status: unsupported ? .unsupported : .unavailable,
                             detail: detail ?? "No diagnostic response.")
    }

    private static func decodeDTCs(_ message: [UInt8], service: UInt8, format: DTCFormat) -> [String]? {
        guard message.first == service + 0x40 else { return nil }
        // ELM327DSK p. 35: choose the format from protocol evidence, not length parity.
        let start: Int
        switch format {
        case .can:
            guard message.count >= 2, message.count == 2 + 2 * Int(message[1]) else { return nil }
            start = 2
        case .legacy:
            guard [3, 5, 7].contains(message.count) else { return nil }
            start = 1
        case .unknown, .unsupported:
            return nil
        }

        var codes: [String] = []
        var padding = false
        for index in stride(from: start, to: message.count, by: 2) {
            let high = message[index], low = message[index + 1]
            if high == 0 && low == 0 {
                guard format == .legacy else { return nil }
                padding = true
                continue
            }
            guard !padding else { return nil }
            let system = ["P", "C", "B", "U"][Int(high >> 6)]
            codes.append(String(format: "%@%01X%01X%02X", system, (high >> 4) & 0x03, high & 0x0F, low))
        }
        return codes
    }

    public static func parseVIN(_ messages: [[UInt8]]) throws -> String {
        var bytes: [UInt8] = []
        var expectedFrame: UInt8 = 1
        for message in messages {
            if message.count == 3 && message.starts(with: [0x7F, 0x09]) {
                throw DiagnosticError.negativeResponse(service: 0x09, reason: message[2])
            }
            guard message.count >= 4, message.starts(with: [0x49, 0x02]),
                  message[2] == expectedFrame else {
                throw DiagnosticError.malformedResponse("Unexpected or out-of-order OBD-II VIN reply.")
            }
            bytes += message.dropFirst(3)
            expectedFrame += 1
        }
        // Padding after the 17th character is permitted, but not missing data.
        guard bytes.count >= 17, bytes.dropFirst(17).allSatisfy({ $0 == 0 }) else {
            throw DiagnosticError.malformedResponse("VIN response does not contain 17 characters.")
        }
        let allowed = Set("0123456789ABCDEFGHJKLMNPRSTUVWXYZ".utf8)
        guard bytes.prefix(17).allSatisfy({ allowed.contains($0) }) else {
            throw DiagnosticError.malformedResponse("VIN contains invalid characters.")
        }
        return String(decoding: bytes.prefix(17), as: UTF8.self)
    }
}

/// Read-only generic OBD-II scanning via a prompt-based ELM327-compatible adapter.
/// No ECU coding, clearing, reset, or manufacturer-specific requests are issued.
@MainActor public final class GenericOBDReader {
    public enum Stage { case connecting, readingVIN, readingFaults }
    private let makeChannel: () throws -> any AdapterCommandChannel
    private var scanning = false

    public init(makeChannel: @escaping () throws -> any AdapterCommandChannel) {
        self.makeChannel = makeChannel
    }

    public func scan(targetLabel: String = "OBD-II vehicle",
                     onMode: (String, OBDModeResult?) -> Void = { _, _ in },
                     onVIN: (String) -> Void = { _ in },
                     onStage: (Stage) -> Void = { _ in }) async throws -> GenericOBDScan {
        guard !scanning else { throw DiagnosticError.busy }
        scanning = true
        defer { scanning = false }
        let start = Date()
        let channel = try makeChannel()
        defer { channel.disconnect() }
        onStage(.connecting)
        _ = try await Self.prepare(channel, onMode: onMode)
        try Task.checkCancellation()
        // Query only after 0100 has selected a protocol. Live Data shares prepare(),
        // not this adapter command. A lost prompt is not an unsupported command.
        var format = GenericOBD.activeFormat(try await channel.command("ATDPN"))
        guard format != .unsupported else {
            throw DiagnosticError.adapter("The selected protocol is not generic OBD-II.")
        }

        onStage(.readingVIN)
        var vin: String?
        _ = try await Self.request("0902", channel: channel, onMode: onMode) { raw in
            guard let reply = try GenericOBD.framedMessages(raw, echo: "0902") else {
                return OBDModeResult(status: .unavailable, detail: "VIN unavailable.")
            }
            if !reply.numbered.isEmpty && format == .legacy {
                throw DiagnosticError.malformedResponse("CAN framing conflicts with the reported protocol.")
            }
            do {
                let validated = try GenericOBD.parseVIN(reply.messages)
                if !reply.numbered.isEmpty { format = .can }
                vin = validated
                onVIN(validated)
                return OBDModeResult(status: .complete)
            } catch DiagnosticError.negativeResponse(_, let reason) {
                return OBDModeResult(status: [0x11, 0x12].contains(reason) ? .unsupported : .unavailable,
                                     detail: String(format: "An ECU rejected the VIN request (NRC %02X).", reason))
            }
        }

        onStage(.readingFaults)
        func fetch(_ service: UInt8) async throws -> OBDModeResult {
            let command = String(format: "%02X", service)
            do {
                return try await Self.request(command, channel: channel, onMode: onMode) { raw in
                    do {
                        guard let reply = try GenericOBD.framedMessages(raw, echo: command, forDTCs: true) else {
                            return OBDModeResult(status: .unavailable, detail: "No data returned.")
                        }
                        if !reply.numbered.isEmpty {
                            guard format != .legacy else {
                                return OBDModeResult(status: .unavailable, detail: "Contradictory CAN framing.")
                            }
                            // Don't use an invalid numbered payload as evidence for an
                            // otherwise ambiguous unnumbered reply from another ECU.
                            if format == .unknown,
                               try GenericOBD.dtcResult(reply.numbered, service: service, format: .can).codes != nil {
                                format = .can
                            }
                        }
                        return try GenericOBD.dtcResult(reply.messages, service: service, format: format)
                    } catch DiagnosticError.malformedResponse {
                        // The prompt arrived but message boundaries or contents are unreliable.
                        return OBDModeResult(status: .unavailable, detail: "Malformed diagnostic response.")
                    }
                }
            } catch {
                if error is CancellationError || service == 0x03 { throw error }
                // A lost prompt, disconnected stream or adapter fault ends this session.
                return .failure(error)
            }
        }
        let stored = try await fetch(0x03)
        guard let storedCodes = stored.codes else {
            throw DiagnosticError.malformedResponse("Stored DTC status is unknown. \(stored.detail ?? "")")
        }
        let pending = try await fetch(0x07)
        let permanent = pending.status == .failed ? OBDModeResult(status: .notAttempted) : try await fetch(0x0A)
        try Task.checkCancellation()
        return GenericOBDScan(startedAt: start, finishedAt: Date(), targetLabel: targetLabel,
                              vin: vin, storedCodes: storedCodes, pendingCodes: pending.codes,
                              permanentCodes: permanent.codes,
                              modeResults: ["03": stored, "07": pending, "0A": permanent])
    }

    /// Publish only vehicle modes actually dispatched. A nil event means in flight.
    private static func request(_ command: String, channel: any AdapterCommandChannel,
                                onMode: (String, OBDModeResult?) -> Void,
                                parse: (String) throws -> OBDModeResult) async throws -> OBDModeResult {
        try Task.checkCancellation()
        onMode(command, nil)
        do {
            let raw = try await channel.command(command)
            let result = try parse(raw)
            onMode(command, result)
            return result
        } catch {
            onMode(command, .failure(error))
            throw error
        }
    }

    static func prepare(_ channel: any AdapterCommandChannel,
                        onMode: (String, OBDModeResult?) -> Void = { _, _ in }) async throws -> [[UInt8]] {
        try Task.checkCancellation()
        try await channel.connect()
        let banner = try await channel.command("ATZ")
        guard !banner.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !banner.contains("?") else {
            throw DiagnosticError.adapter("The adapter did not answer the ELM327 reset command.")
        }
        for setup in ["ATE0", "ATL0", "ATS0", "ATH0", "ATSP0"] {
            try Task.checkCancellation()
            let answer = try await channel.command(setup)
            guard answer.uppercased().components(separatedBy: .newlines)
                .map({ $0.trimmingCharacters(in: .whitespaces) }).contains("OK") else {
                throw DiagnosticError.adapter("ELM327 setup \(setup) failed: \(answer)")
            }
        }
        var available: [[UInt8]] = []
        _ = try await request("0100", channel: channel, onMode: onMode) { probe in
            guard let messages = try GenericOBD.messages(probe, echo: "0100") else {
                throw DiagnosticError.malformedResponse("OBD-II vehicle did not respond to Mode 01.")
            }
            try GenericOBD.validateProbe(messages)
            available = messages
            return OBDModeResult(status: .complete)
        }
        return available
    }
}
