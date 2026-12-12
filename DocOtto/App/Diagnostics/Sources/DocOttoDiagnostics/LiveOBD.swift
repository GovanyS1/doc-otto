import Foundation

/// SAE J1979 Mode 01. Values are in native metric units.
public enum LivePID: UInt8, CaseIterable, Sendable {
    case rpm = 0x0C, speed = 0x0D, coolant = 0x05, voltage = 0x42
    case load = 0x04, throttle = 0x11, intake = 0x0F, oil = 0x5C
    case manifold = 0x0B, airflow = 0x10, fuel = 0x2F, timing = 0x0E
    case shortTrim1 = 0x06, longTrim1 = 0x07, shortTrim2 = 0x08, longTrim2 = 0x09

    func decode(_ messages: [[UInt8]]) throws -> Double? {
        let wide = self == .rpm || self == .airflow || self == .voltage
        var values = Set<Int>()
        for reply in messages {
            if reply.count == 3 && reply.starts(with: [0x7F, 0x01]) { continue }
            guard reply.count == (wide ? 4 : 3), reply.starts(with: [0x41, rawValue]) else {
                throw DiagnosticError.malformedResponse("Unexpected Mode 01 sensor response.")
            }
            values.insert(wide ? Int(reply[2]) * 256 + Int(reply[3]) : Int(reply[2]))
        }
        // With headers off, conflicting ECU replies cannot be attributed reliably.
        guard values.count == 1, let raw = values.first else { return nil }
        let n = Double(raw)
        switch self {
        case .rpm: return n / 4
        case .speed, .manifold: return n
        case .coolant, .intake, .oil: return n - 40
        case .voltage: return n / 1000
        case .load, .throttle, .fuel: return n * 100 / 255
        case .airflow: return n / 100
        case .timing: return n / 2 - 64
        case .shortTrim1, .longTrim1, .shortTrim2, .longTrim2: return (n - 128) * 100 / 128
        }
    }
}

@MainActor public enum LiveOBD {
    private static func query(_ pid: UInt8, on channel: any AdapterCommandChannel) async throws -> [[UInt8]] {
        try Task.checkCancellation()
        let command = String(format: "01%02X", pid)
        let reply = try await channel.command(command)
        try Task.checkCancellation()
        return try GenericOBD.messages(reply, echo: command) ?? []
    }

    static func discover(_ channel: any AdapterCommandChannel) async throws -> [LivePID] {
        var replies = try await GenericOBDReader.prepare(channel)
        var supported = Set<UInt8>()
        for base: UInt8 in [0, 0x20, 0x40] {
            if base != 0 {
                guard supported.contains(base) else { break }
                replies = try await query(base, on: channel)
            }
            for bytes in replies {
                if bytes.count == 3 && bytes.starts(with: [0x7F, 1]) { continue }
                guard bytes.count == 6, bytes.starts(with: [0x41, base]) else {
                    throw DiagnosticError.malformedResponse("Invalid Mode 01 support bitmap.")
                }
                for bit in 0..<32 where bytes[2 + bit / 8] & (0x80 >> (bit % 8)) != 0 {
                    supported.insert(base + UInt8(bit + 1))
                }
            }
        }
        return LivePID.allCases.filter { supported.contains($0.rawValue) }
    }

    /// One outstanding command per adapter. Caller cancels the task to end the session.
    public static func monitor(_ channel: any AdapterCommandChannel,
                               onDiscovery: ([LivePID]) -> Void,
                               onReading: (LivePID, Double?) -> Void) async throws {
        defer { channel.disconnect() }
        let sensors = try await discover(channel)
        guard !sensors.isEmpty else {
            throw DiagnosticError.adapter("No supported live sensors found. Check the ignition and adapter.")
        }
        onDiscovery(sensors)
        var emptyRounds = 0
        while true {
            var received = false
            for pid in sensors {
                let value = try pid.decode(await query(pid.rawValue, on: channel))
                onReading(pid, value)
                if value != nil { received = true }
                try await Task.sleep(nanoseconds: 80_000_000)
            }
            emptyRounds = received ? 0 : emptyRounds + 1
            if emptyRounds >= 3 {
                throw DiagnosticError.adapter("No reliable sensor readings. Check the vehicle and reconnect.")
            }
        }
    }
}
