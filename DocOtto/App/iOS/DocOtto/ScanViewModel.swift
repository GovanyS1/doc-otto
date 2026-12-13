import Foundation
import Combine
import DocOttoDiagnostics

struct ScanLogEntry: Identifiable {
    let id = UUID()
    let time: Date
    let direction: String
    let message: String
    let hex: String?
}

enum ConnectionMedium: String, CaseIterable, Identifiable {
    case wifi = "Wi-Fi"
    case bluetooth = "Bluetooth BLE"
    var id: String { rawValue }
}

enum WiFiScannerProtocol: String, CaseIterable, Identifiable {
    case standard = "Universal OBD-II (ELM327)"
    case bmwENET = "BMW MHD ENET (legacy)"
    var id: String { rawValue }
}

enum BLEUARTPreset: String, CaseIterable, Identifiable {
    case ffe0 = "FFE0 / FFE1 UART"
    case nordic = "Nordic UART"
    case custom = "Custom GATT UUIDs"
    var id: String { rawValue }

    func profile(id: UUID, service: String, write: String, notify: String,
                 withResponse: Bool) throws -> BLEAdapterProfile {
        switch self {
        case .ffe0:
            return try BLEAdapterProfile(peripheralID: id, serviceUUID: "FFE0", writeUUID: "FFE1",
                                         notifyUUID: "FFE1", writeMode: .withoutResponse)
        case .nordic:
            return try BLEAdapterProfile(peripheralID: id,
                                         serviceUUID: "6E400001-B5A3-F393-E0A9-E50E24DCCA9E",
                                         writeUUID: "6E400002-B5A3-F393-E0A9-E50E24DCCA9E",
                                         notifyUUID: "6E400003-B5A3-F393-E0A9-E50E24DCCA9E",
                                         writeMode: .withoutResponse)
        case .custom:
            return try BLEAdapterProfile(peripheralID: id, serviceUUID: service,
                                         writeUUID: write, notifyUUID: notify,
                                         writeMode: withResponse ? .withResponse : .withoutResponse)
        }
    }
}
/// Foreground UI state. Every run owns a fresh transport and an immutable endpoint.
@MainActor
final class ScanViewModel: ObservableObject {
    typealias Phase = ScanPhase

    let garage: GarageStore
    let history: ScanHistoryStore
    @Published private(set) var scanDetails: ScanDetails?
    private var selectedAtStart: VehicleProfile?
    private var scanningENET = false
    private var enetFaultsRequested = false
    private static let obdCommands = ["0100", "0902", "03", "07", "0A"]
    private var modeResults: [String: OBDModeResult] = [:]
    private var inFlightMode: String?

    typealias TransportFactory = @MainActor (
        ENETConfiguration, @escaping (WireEvent) -> Void
    ) throws -> any DMETransport
    typealias GatewayDiscovery = @MainActor () async throws -> [ENETGateway]
    enum GenericConnection {
        case wifi(TCPAdapterConfiguration)
        case ble(BLEAdapterProfile)
    }
    typealias ChannelFactory = @MainActor (GenericConnection) throws -> any AdapterCommandChannel

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var result: EngineScan?
    @Published private(set) var genericResult: GenericOBDScan?
    @Published private(set) var errorMessage: String?
    // Session-only preference. isDemo describes the last scan, including --demo.
    @Published private(set) var demoMode = false
    @Published private(set) var isDemo = false
    @Published private(set) var events: [ScanLogEntry] = []
    @Published private(set) var startedAt: Date?
    @Published private(set) var finishedAt: Date?
    @Published private(set) var endpointHost: String?
    @Published private(set) var endpointPort: UInt16?
    @Published private(set) var selectedConnection: String?
    @Published private(set) var scannedProtocol: String?

    @Published var host: String {
        didSet { defaults.set(host, forKey: Self.hostKey) }
    }
    @Published var portString: String { didSet { defaults.set(portString, forKey: "docotto.wifi.port") } }
    @Published var medium: ConnectionMedium {
        didSet { defaults.set(medium.rawValue, forKey: "docotto.medium") }
    }
    @Published var wifiProtocol: WiFiScannerProtocol {
        didSet { defaults.set(wifiProtocol.rawValue, forKey: "docotto.wifi.protocol") }
    }
    @Published var autoDiscoverENET: Bool {
        didSet { defaults.set(autoDiscoverENET, forKey: "docotto.enet.autoDiscover") }
    }
    @Published var peripheralID: UUID? {
        didSet { defaults.set(peripheralID?.uuidString, forKey: "docotto.ble.id") }
    }
    @Published var peripheralName: String {
        didSet { defaults.set(peripheralName, forKey: "docotto.ble.name") }
    }
    @Published var blePreset: BLEUARTPreset {
        didSet { defaults.set(blePreset.rawValue, forKey: "docotto.ble.preset") }
    }
    @Published var customService: String { didSet { defaults.set(customService, forKey: "docotto.ble.service") } }
    @Published var customWrite: String { didSet { defaults.set(customWrite, forKey: "docotto.ble.write") } }
    @Published var customNotify: String { didSet { defaults.set(customNotify, forKey: "docotto.ble.notify") } }
    @Published var customWithResponse: Bool { didSet { defaults.set(customWithResponse, forKey: "docotto.ble.withResponse") } }

    var isScanning: Bool { phase.isActive }
    var canExport: Bool { startedAt != nil && !isScanning }
    var hasConnection: Bool {
        if medium == .bluetooth { return peripheralID != nil }
        return wifiProtocol == .bmwENET && autoDiscoverENET || !host.isEmpty
    }
    var hasResult: Bool { result != nil || genericResult != nil }
    var totalCodeCount: Int? { genericResult?.codes.count ?? result?.faultRead.faults.count }
    // A verified identity belongs to the scan, not to a completed fault response.
    @Published private(set) var scannedVIN: String?
    var connectionSummary: String {
        if medium == .bluetooth { return peripheralName.isEmpty ? "Select a BLE adapter" : peripheralName }
        if wifiProtocol == .bmwENET && autoDiscoverENET {
            return endpointHost.map { "Discovered ENET gateway at \($0):6801" }
                ?? "Automatic ENET gateway discovery"
        }
        if host.isEmpty { return "Set up your adapter connection" }
        return "\(host):\(wifiProtocol == .bmwENET ? "6801" : portString)"
    }

    private static let hostKey = "docotto.enet.host"
    private let defaults: UserDefaults
    private let transportFactory: TransportFactory
    private let gatewayDiscovery: GatewayDiscovery
    private let channelFactory: ChannelFactory
    private let demoDelayNanoseconds: UInt64
    private var activeRun: UUID?
    private var scanTask: Task<Void, Never>?
    private var activeTransport: (any DMETransport)?
    private var activeChannel: (any AdapterCommandChannel)?

    init(
        defaults: UserDefaults = .standard,
        demoDelayNanoseconds: UInt64 = 350_000_000,
        transportFactory: @escaping TransportFactory = { configuration, onEvent in
            ENETTransport(configuration: configuration, onEvent: onEvent)
        },
        gatewayDiscovery: @escaping GatewayDiscovery = { try await ENETDiscovery().discover() },
        channelFactory: @escaping ChannelFactory = { connection in
            let stream: any AdapterByteStream
            switch connection {
            case .wifi(let configuration):
                stream = NetworkTCPByteStream(configuration: configuration)
            case .ble(let profile):
                stream = try CoreBluetoothByteStream(profile: profile)
            }
            return try PromptCommandChannel(stream: stream, timeout: 12)
        }
    ) {
        self.defaults = defaults
        garage = GarageStore(defaults: defaults)
        history = ScanHistoryStore(defaults: defaults)
        self.transportFactory = transportFactory
        self.gatewayDiscovery = gatewayDiscovery
        self.channelFactory = channelFactory
        self.demoDelayNanoseconds = demoDelayNanoseconds
        self.host = defaults.string(forKey: Self.hostKey) ?? ""
        self.portString = defaults.string(forKey: "docotto.wifi.port") ?? "35000"
        self.medium = ConnectionMedium(rawValue: defaults.string(forKey: "docotto.medium") ?? "") ?? .wifi
        self.wifiProtocol = WiFiScannerProtocol(rawValue: defaults.string(forKey: "docotto.wifi.protocol") ?? "") ?? .standard
        self.autoDiscoverENET = defaults.object(forKey: "docotto.enet.autoDiscover") as? Bool ?? true
        self.peripheralID = defaults.string(forKey: "docotto.ble.id").flatMap(UUID.init(uuidString:))
        self.peripheralName = defaults.string(forKey: "docotto.ble.name") ?? ""
        self.blePreset = BLEUARTPreset(rawValue: defaults.string(forKey: "docotto.ble.preset") ?? "") ?? .ffe0
        self.customService = defaults.string(forKey: "docotto.ble.service") ?? ""
        self.customWrite = defaults.string(forKey: "docotto.ble.write") ?? ""
        self.customNotify = defaults.string(forKey: "docotto.ble.notify") ?? ""
        self.customWithResponse = defaults.bool(forKey: "docotto.ble.withResponse")
    }

    /// Validate the whole choice before replacing preferences or clearing results.
    func saveConnection(medium: ConnectionMedium, wifiProtocol: WiFiScannerProtocol,
                        host: String, port: String, peripheralID: UUID?, peripheralName: String,
                        blePreset: BLEUARTPreset, service: String, write: String,
                        notify: String, withResponse: Bool, autoDiscoverENET: Bool = false) throws {
        guard !isScanning, !isLive else { throw DiagnosticError.busy }
        let host = host.trimmingCharacters(in: .whitespacesAndNewlines)
        let port = port.trimmingCharacters(in: .whitespacesAndNewlines)
        if medium == .wifi {
            if wifiProtocol == .bmwENET {
                if !autoDiscoverENET { _ = try ENETConfiguration(host: host) }
            }
            else {
                guard let number = UInt16(port), number > 0 else {
                    throw DiagnosticError.invalidConfiguration("Enter a TCP port from 1 to 65535.")
                }
                _ = try TCPAdapterConfiguration(host: host, port: number)
            }
        } else {
            guard let peripheralID else {
                throw DiagnosticError.invalidConfiguration("Select a nearby BLE scanner first.")
            }
            _ = try blePreset.profile(id: peripheralID, service: service, write: write,
                                      notify: notify, withResponse: withResponse)
        }
        reset()
        self.medium = medium
        self.wifiProtocol = wifiProtocol
        self.autoDiscoverENET = autoDiscoverENET
        self.host = host
        self.portString = port
        self.peripheralID = peripheralID
        self.peripheralName = peripheralName
        self.blePreset = blePreset
        self.customService = service
        self.customWrite = write
        self.customNotify = notify
        self.customWithResponse = withResponse
    }

    func setDemoMode(_ enabled: Bool) {
        guard enabled != demoMode, !isScanning else { return }
        reset()
        demoMode = enabled
    }

    func startScan() {
        if demoMode { return startDemo() }
        guard !isScanning, !isLive else { return }
        let run = begin(demo: false)
        do {
            switch medium {
            case .wifi:
                let enteredHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
                endpointHost = enteredHost
                selectedConnection = ConnectionMedium.wifi.rawValue
                if wifiProtocol == .bmwENET {
                    scannedProtocol = "BMW ENET / HSFZ (raw UDS)"
                    endpointPort = 6801
                    if autoDiscoverENET {
                        endpointHost = nil
                        discoverAndScanENET(run: run)
                    } else {
                        let configuration = try ENETConfiguration(host: enteredHost, port: 6801, timeout: 8)
                        let transport = try makeENETTransport(configuration: configuration, run: run)
                        execute(transport: transport, run: run, target: "BMW engine ECU")
                    }
                } else {
                    try executeELMScan(run: run)
                }
            case .bluetooth:
                try executeELMScan(run: run)
            }
        } catch {
            fail(error, run: run)
        }
    }

    func startDemo() {
        guard !isScanning, !isLive else { return }
        let run = begin(demo: true)
        append("Demo uses synthetic data. No adapter connection is made.")
        scannedProtocol = "Generic OBD-II simulated replies"
        selectedConnection = "Demo"
        executeGeneric(channel: DemoOBDChannel(delayNanoseconds: demoDelayNanoseconds),
                       run: run, target: "Demo vehicle (synthetic data)")
    }

    func cancel() {
        stop(message: "Scan cancelled. Fault-code status is unknown.")
    }

    /// Call only when the scene enters the background, not when it becomes
    /// inactive for the Local Network system permission prompt.
    func suspend() {
        stopLive()
        stop(message: "Scan stopped when the app entered the background. Run a new scan.")
    }

    func reset() {
        stopLive()
        liveError = nil
        if isScanning { cancel() }
        activeRun = nil
        selectedAtStart = nil
        scannedVIN = nil
        modeResults = [:]
        inFlightMode = nil
        scanDetails = nil
        result = nil
        genericResult = nil
        errorMessage = nil
        isDemo = false
        events = []
        startedAt = nil
        finishedAt = nil
        endpointHost = nil
        endpointPort = nil
        selectedConnection = nil
        scannedProtocol = nil
        phase = .idle
    }

    /// Explicit user action only. Interrupted scans keep confirmed per-mode replies
    /// without claiming a successful aggregate read.
    func exportReport() throws -> URL {
        guard canExport, let startedAt else {
            throw DiagnosticError.invalidConfiguration("Finish or cancel the scan before sharing its report.")
        }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var report: [String: Any] = [
            "app": "Doc Otto iOS prototype",
            "version": "0.1.0",
            "source": isDemo ? "demo" : "vehicle",
            "demo": isDemo,
            "target": isDemo ? "Demo vehicle (synthetic data)" :
                (genericResult?.targetLabel ?? result?.targetLabel ?? "OBD-II vehicle, emissions ECU only"),
            "transport": scannedProtocol ?? "Not connected",
            "adapter_connection": selectedConnection ?? "Not connected",
            "phase": phase.rawValue,
            "scan_status": phase.rawValue,
            "dtc_status": phase == .complete ? "success" : (phase == .partial ? "partial" : "unknown"),
            "unavailable_categories": scanDetails?.unavailableCategories ?? [],
            "vehicle_association": isDemo ? "demo" : "unidentified",
            "vin_mismatch": NSNull(),
            "hardware_validation": "Generic Wi-Fi/BLE and BMW ENET physical vehicle compatibility not yet validated",
            "started_utc": formatter.string(from: startedAt),
            "host": endpointHost as Any? ?? NSNull(),
            "port": endpointPort as Any? ?? NSNull(),
            "ble_peripheral_id": isDemo || selectedConnection?.hasPrefix("Bluetooth") != true ? NSNull() : (peripheralID?.uuidString as Any? ?? NSNull()),
            "finished_utc": finishedAt.map(formatter.string(from:)) as Any? ?? NSNull(),
            "errors": errorMessage.map { [$0] } ?? [],
            "vin": (isDemo ? genericResult?.vin : scannedVIN) as Any? ?? NSNull(),
            "vin_rejection": NSNull(),
            "faults": NSNull(),
            "status_availability_hex": NSNull(),
            "evaluated_status_mask_hex": NSNull(),
            "unavailable_status_mask_hex": NSNull(),
            "trace": events.map { event -> [String: Any] in
                [
                    "time_utc": formatter.string(from: event.time),
                    "direction": event.direction,
                    "message": event.message,
                    "frame_hex": event.hex as Any? ?? NSNull()
                ]
            }
        ]
        if let vehicle = scanDetails?.vehicle, vehicle.vin != nil {
            report["vehicle_association"] = vehicle.profileID == nil ? "unmatched" : "garage"
            report["vin_mismatch"] = vehicle.mismatch
        }
        if let details = scanDetails {
            report["category_status"] = Dictionary(uniqueKeysWithValues: details.categories.map { ($0.name, $0.status.rawValue) })
        }
        if let result {
            report["tester_address_hex"] = "F4"
            report["ecu_address_hex"] = "12"
            report["requested_status_mask_hex"] = "0C"
            report["vin_rejection"] = result.vinRejection as Any? ?? NSNull()
            report["status_availability_hex"] = hex(result.faultRead.statusAvailability)
            report["evaluated_status_mask_hex"] = hex(result.faultRead.evaluatedStatusMask)
            report["unavailable_status_mask_hex"] = hex(result.faultRead.unavailableStatusMask)
            report["faults"] = result.faultRead.faults.map { fault in
                [
                    "code": fault.code,
                    "status_hex": hex(fault.rawStatus),
                    "supported_status_hex": hex(fault.supportedStatus),
                    "status_flags": fault.statusLabels
                ] as [String: Any]
            }
        } else if !scanningENET {
            // Keep legacy command spacing, but only include actual vehicle requests.
            var attempted: [String] = []
            var modes: [String: [String: Any]] = [:]
            for command in Self.obdCommands {
                let mode = modeResults[command] ?? OBDModeResult(status: .notAttempted)
                if mode.status != .notAttempted {
                    attempted.append(command.count == 4 ? "\(command.prefix(2)) \(command.suffix(2))" : command)
                }
                modes[command] = [
                    "status": mode.status.rawValue,
                    "codes": mode.codes as Any? ?? NSNull(),
                    "detail": mode.detail as Any? ?? NSNull()
                ]
            }
            report["obd_modes"] = attempted
            report["diagnostic_modes"] = modes
            report["stored_codes"] = modeResults["03"]?.codes as Any? ?? NSNull()
            report["pending_codes"] = modeResults["07"]?.codes as Any? ?? NSNull()
            report["permanent_codes"] = modeResults["0A"]?.codes as Any? ?? NSNull()
            if let genericResult {
                report["faults"] = genericResult.codes.map { ["code": $0.code, "status": $0.status.rawValue] }
            }
        }
        let data = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("DocOttoReports", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("DocOtto-Scan.json")
        #if os(iOS)
        try data.write(to: url, options: [.atomic, .completeFileProtection])
        #else
        try data.write(to: url, options: .atomic)
        #endif
        return url
    }

    private func begin(demo: Bool) -> UUID {
        let run = UUID()
        activeRun = run
        scannedVIN = nil
        selectedAtStart = demo ? nil : garage.activeVehicle
        scanningENET = !demo && medium == .wifi && wifiProtocol == .bmwENET
        enetFaultsRequested = false
        modeResults = [:]
        inFlightMode = nil
        scanDetails = nil
        result = nil
        genericResult = nil
        errorMessage = nil
        isDemo = demo
        events = []
        startedAt = Date()
        finishedAt = nil
        endpointHost = nil
        endpointPort = nil
        selectedConnection = nil
        scannedProtocol = nil
        phase = .connecting
        return run
    }

    private func elmConnection() throws -> GenericConnection {
        switch medium {
        case .wifi:
            guard wifiProtocol == .standard else {
                throw DiagnosticError.invalidConfiguration("Choose Universal OBD-II (ELM327) in Connection.")
            }
            guard let port = UInt16(portString), port > 0 else {
                throw DiagnosticError.invalidConfiguration("Enter an ELM327 TCP port from 1 to 65535.")
            }
            return .wifi(try TCPAdapterConfiguration(host: host.trimmingCharacters(in: .whitespacesAndNewlines),
                                                      port: port))
        case .bluetooth:
            guard let peripheralID else {
                throw DiagnosticError.invalidConfiguration("Select a Bluetooth LE adapter in Connection.")
            }
            return .ble(try blePreset.profile(id: peripheralID, service: customService,
                                             write: customWrite, notify: customNotify,
                                             withResponse: customWithResponse))
        }
    }

    private func executeELMScan(run: UUID) throws {
        let connection = try elmConnection()
        switch connection {
        case .wifi(let config):
            endpointPort = config.port
            scannedProtocol = "Generic SAE J1979 / ELM327"
        case .ble(let profile):
            selectedConnection = "Bluetooth LE: \(peripheralName.isEmpty ? profile.peripheralID.uuidString : peripheralName)"
            scannedProtocol = "Generic SAE J1979 / ELM327 over BLE UART"
        }
        let channel = try channelFactory(connection)
        executeGeneric(channel: channel, run: run, target: "OBD-II emissions ECU")
    }

    struct Reading {
        let value: Double
        let time = Date()
    }

    @Published private(set) var isLive = false
    @Published private(set) var sensors: [LivePID] = []
    @Published private(set) var readings: [LivePID: Reading] = [:]
    @Published private(set) var liveError: String?
    private var liveRun: UUID?
    private var liveTask: Task<Void, Never>?
    private var liveChannel: (any AdapterCommandChannel)?

    func startLive() {
        guard !isScanning, !isLive else { return }
        liveError = nil
        do {
            let channel: any AdapterCommandChannel
            if demoMode {
                channel = DemoOBDChannel(delayNanoseconds: 0)
            } else {
                channel = try channelFactory(elmConnection())
            }
            let run = UUID()
            liveChannel = channel
            liveRun = run
            isLive = true
            liveTask = Task { [weak self] in
                do {
                    try await LiveOBD.monitor(channel, onDiscovery: { [weak self] found in
                        guard let self, self.liveRun == run else { return }
                        self.sensors = found
                    }, onReading: { [weak self] pid, value in
                        guard let self, self.liveRun == run else { return }
                        self.readings[pid] = value.map { Reading(value: $0) }
                    })
                } catch {
                    guard let self, self.liveRun == run else { return }
                    self.liveError = error.localizedDescription
                }
                if self?.liveRun == run { self?.stopLive() }
            }
        } catch { liveError = error.localizedDescription }
    }

    func stopLive() {
        liveRun = nil
        liveTask?.cancel()
        liveChannel?.disconnect()
        liveChannel = nil
        liveTask = nil
        isLive = false
        sensors = []
        readings = [:]
    }

    private func retainVIN(_ vin: String, run: UUID) {
        // Only the current reader's validated reply may establish real identity.
        guard activeRun == run, !isDemo else { return }
        let normalized = vin.uppercased()
        guard vin.utf8.count == 17, VINValidation.error(for: normalized) == nil,
              VINValidation.sanitize(vin) == normalized else { return }
        scannedVIN = normalized
    }

    private func trackMode(_ command: String, outcome: OBDModeResult?) {
        guard let outcome else {
            inFlightMode = command
            append("Requesting \(command).")
            return
        }
        inFlightMode = nil
        modeResults[command] = outcome
        let count = outcome.codes.map { " (\($0.count) codes)" } ?? ""
        let detail = outcome.detail.map { ". \($0)" } ?? ""
        append("\(command): \(outcome.status.rawValue)\(count)\(detail)")
    }

    private func executeGeneric(channel: any AdapterCommandChannel, run: UUID, target: String) {
        activeChannel = channel
        let reader = GenericOBDReader(makeChannel: { channel })
        scanTask = Task { [weak self] in
            do {
                let scan = try await reader.scan(targetLabel: target, onMode: { [weak self] command, outcome in
                    guard let self, self.activeRun == run else { return }
                    self.trackMode(command, outcome: outcome)
                }, onVIN: { [weak self] vin in
                    self?.retainVIN(vin, run: run)
                }, onStage: { [weak self] stage in
                    guard let self, self.activeRun == run else { return }
                    switch stage {
                    case .connecting: self.phase = .connecting
                    case .readingVIN: self.phase = .readingVIN
                    case .readingFaults: self.phase = .readingFaults
                    }
                })
                guard let self, self.activeRun == run, !Task.isCancelled else { return }
                self.genericResult = scan
                self.recordScan()
                self.append("\(self.phase.title): \(scan.codes.count) OBD-II code/status record(s).")
                self.end(run: run)
            } catch {
                guard let self, self.activeRun == run else { return }
                self.fail(error, run: run)
            }
        }
    }

    private func execute(transport: any DMETransport, run: UUID, target: String) {
        scanTask = Task { [weak self] in
            guard let self else { return }
            await self.readENET(transport: transport, run: run, target: target)
        }
    }

    private func makeENETTransport(configuration: ENETConfiguration, run: UUID) throws -> any DMETransport {
        try transportFactory(configuration) { [weak self] event in
            guard let self, self.activeRun == run else { return }
            self.append(event)
        }
    }

    private func discoverAndScanENET(run: UUID) {
        append("Searching for a BMW ENET gateway over Wi-Fi (UDP 6811)...")
        scanTask = Task { [weak self] in
            guard let self else { return }
            do {
                let gateways = try await self.gatewayDiscovery()
                try Task.checkCancellation()
                guard self.activeRun == run else { return }
                guard let gateway = gateways.first else {
                    throw DiagnosticError.adapter("No BMW ENET gateway responded. Confirm the MHD Wi-Fi network and ignition. On a physical iPhone discovery requires Apple's Multicast Networking entitlement; use Manual IP until enabled.")
                }
                guard gateways.count == 1 else {
                    throw DiagnosticError.adapter("Multiple BMW ENET gateways responded. Choose Manual IP to select your vehicle safely.")
                }
                let configuration = try ENETConfiguration(host: gateway.host, port: 6801, timeout: 8)
                let transport = try self.makeENETTransport(configuration: configuration, run: run)
                self.endpointHost = configuration.host
                self.append("Found BMW ENET gateway at \(gateway.host). Opening read-only connection.")
                await self.readENET(transport: transport, run: run, target: "BMW engine ECU")
            } catch {
                self.fail(error, run: run)
            }
        }
    }

    private func readENET(transport: any DMETransport, run: UUID, target: String) async {
        activeTransport = transport
        let tracked = ProgressDMETransport(transport: transport) { [weak self] phase in
            guard let self, self.activeRun == run else { return }
            if phase == .readingFaults { self.enetFaultsRequested = true }
            self.phase = phase
        }
        let reader = DMEReader { tracked }
        do {
            let scan = try await reader.scan(targetLabel: target, onVIN: { [weak self] vin in
                self?.retainVIN(vin, run: run)
            })
            guard activeRun == run, !Task.isCancelled else { return }
            result = scan
            recordScan()
            append("\(phase.title): \(scan.faultRead.faults.count) engine code(s).")
            end(run: run)
        } catch {
            guard activeRun == run else { return }
            fail(error, run: run)
        }
    }

    private var categories: [ScanCategory] {
        if scanningENET {
            func category(_ name: String, mask: UInt8) -> ScanCategory {
                guard let read = result?.faultRead else {
                    return ScanCategory(name: name, codes: nil, status: enetFaultsRequested ? .failed : .notAttempted)
                }
                guard read.evaluatedStatusMask & mask != 0 else {
                    return ScanCategory(name: name, codes: nil, status: .unavailable)
                }
                let codes = read.faults.filter { $0.supportedStatus & mask != 0 }.map(\.code)
                return ScanCategory(name: name, codes: codes)
            }
            return [category("Pending", mask: 0x04), category("Confirmed", mask: 0x08)]
        }
        return [("Stored", "03"), ("Pending", "07"), ("Permanent", "0A")].map { name, command in
            let mode = modeResults[command] ?? OBDModeResult(status: .notAttempted)
            return ScanCategory(name: name, codes: mode.codes, status: mode.status, detail: mode.detail)
        }
    }

    // Persist once at the terminal transition, including cancellation on backgrounding.
    // The result screen, history and report all refer to the same frozen association.
    private func recordScan(interrupted: Phase? = nil) {
        // cancel() invalidates callbacks synchronously. Close only the outstanding
        // request here; completed results survive, later commands were never sent.
        if let command = inFlightMode {
            let reason = interrupted == .cancelled ? "Cancelled while awaiting reply." : "Reply interrupted."
            trackMode(command, outcome: OBDModeResult(status: .failed, detail: reason))
        }
        if !scanningENET {
            for command in Self.obdCommands where modeResults[command] == nil {
                append("\(command): not attempted.")
            }
        }
        let categories = self.categories
        let outcome = interrupted ?? (categories.allSatisfy { $0.status == .complete } ? .complete : .partial)
        let vehicle = isDemo ? nil : garage.identify(scannedVIN: scannedVIN, selectedAtStart: selectedAtStart)
        let details = ScanDetails(phase: outcome, categories: categories, vehicle: vehicle)
        let date = genericResult?.finishedAt ?? result?.finishedAt ?? Date()
        let codes = result?.faultRead.faults.map(\.code) ?? categories.flatMap { $0.codes ?? [] }
        finishedAt = date
        scanDetails = details
        phase = outcome
        // Practice sessions must not displace saved scans in the capped history.
        guard !demoMode else { return }
        history.record(date: date, codes: codes, sample: isDemo, details: details)
    }

    private func fail(_ error: Error, run: UUID) {
        guard activeRun == run else { return }
        result = nil
        genericResult = nil
        errorMessage = error.localizedDescription
        recordScan(interrupted: error is CancellationError ? .cancelled : .failed)
        append(error.localizedDescription)
        end(run: run)
    }

    private func stop(message: String) {
        guard isScanning else { return }
        // Invalidate callbacks before closing; a delayed completion cannot mutate
        // a later run or resurrect a result after cancellation.
        activeRun = nil
        scanTask?.cancel()
        activeTransport?.close()
        activeChannel?.disconnect()
        activeTransport = nil
        activeChannel = nil
        scanTask = nil
        result = nil
        genericResult = nil
        errorMessage = message
        recordScan(interrupted: .cancelled)
        append(message)
    }

    private func end(run: UUID) {
        guard activeRun == run else { return }
        activeRun = nil
        activeTransport = nil
        activeChannel = nil
        scanTask = nil
    }

    private func append(_ message: String) {
        append(ScanLogEntry(time: Date(), direction: "info", message: message, hex: nil))
    }

    private func append(_ event: WireEvent) {
        let isFrame = event.direction == "tx" || event.direction == "rx"
        append(ScanLogEntry(
            time: event.time,
            direction: event.direction,
            message: isFrame ? (event.direction == "tx" ? "Sent diagnostic frame" : "Received gateway frame") : event.text,
            hex: isFrame ? event.text : nil
        ))
    }

    private func append(_ event: ScanLogEntry) {
        if events.count >= 128 { events.removeFirst(events.count - 127) }
        events.append(event)
    }

    private func hex(_ value: UInt8) -> String { String(format: "%02X", value) }
}

@MainActor
private final class ProgressDMETransport: DMETransport {
    private let transport: any DMETransport
    private let onPhase: (ScanViewModel.Phase) -> Void

    init(transport: any DMETransport, onPhase: @escaping (ScanViewModel.Phase) -> Void) {
        self.transport = transport
        self.onPhase = onPhase
    }

    func open() async throws {
        onPhase(.connecting)
        try await transport.open()
    }

    func request(_ request: DMERequest) async throws -> [UInt8] {
        switch request {
        case .vin: onPhase(.readingVIN)
        case .pendingAndConfirmedFaults: onPhase(.readingFaults)
        }
        return try await transport.request(request)
    }

    func close() { transport.close() }
}

@MainActor
private final class DemoOBDChannel: AdapterCommandChannel {
    private let delayNanoseconds: UInt64
    private var closed = false

    init(delayNanoseconds: UInt64) { self.delayNanoseconds = delayNanoseconds }

    func connect() async throws { try await pause() }

    func command(_ text: String) async throws -> String {
        try await pause()
        switch text {
        case "ATZ": return "ELM327 demo"
        case "ATE0", "ATL0", "ATS0", "ATH0", "ATSP0": return "OK"
        // Supported Mode 01 PIDs, including continuation bits for the next blocks.
        case "0100": return "41001FBF8001"
        case "0120": return "412000020001"
        case "0140": return "414040000010"
        case "ATDPN": return "A3" // Simulated legacy protocol.
        case "0902":
            return ([0x49, 0x02, 0x01] + Array("00000000000000001".utf8))
                .map { String(format: "%02X", $0) }.joined()
        case "03": return "4301330000"  // P0133, stored
        case "07": return "4704200000"  // P0420, pending
        case "0A": return "4A0000"       // No permanent codes in this sample
        default:
            guard text.hasPrefix("01"), let id = UInt8(text.dropFirst(2), radix: 16),
                  let pid = LivePID(rawValue: id) else {
                throw DiagnosticError.invalidConfiguration("Unknown demo request.")
            }
            return sensorReply(pid)
        }
    }

    private let started = ProcessInfo.processInfo.systemUptime

    // A repeating drive cycle. Encode raw Mode 01 bytes so the regular decoder,
    // polling interval, units and stale-reading rules all apply in demo mode.
    private func sensorReply(_ pid: LivePID) -> String {
        let seconds = ProcessInfo.processInfo.systemUptime - started
        let pace = (1 - cos(seconds / 4)) / 2
        let load = 0.15 + 0.55 * pace + 0.1 * sin(seconds / 2)
        let raw: Double
        switch pid {
        case .rpm: raw = (780 + 2200 * pace + 40 * sin(seconds)) * 4
        case .speed: raw = 92 * pace
        case .coolant: raw = 130 + 3 * sin(seconds / 9)
        case .voltage: raw = 14000 + 180 * sin(seconds)
        case .load: raw = load * 255
        case .throttle: raw = 20 + load * 160
        case .intake: raw = 72 - 5 * pace
        case .oil: raw = 138 + 4 * sin(seconds / 12)
        case .manifold: raw = 25 + 75 * load
        case .airflow: raw = 100 * (3 + 48 * pace * load)
        case .fuel: raw = 169
        case .timing: raw = 2 * (64 + 10 + 22 * pace)
        case .shortTrim1: raw = 128 + 5 * sin(seconds)
        case .longTrim1: raw = 130
        case .shortTrim2: raw = 127 + 4 * cos(seconds)
        case .longTrim2: raw = 126
        }
        let wide = pid == .rpm || pid == .voltage || pid == .airflow
        return String(format: wide ? "41%02X%04X" : "41%02X%02X", Int(pid.rawValue), Int(raw.rounded()))
    }

    func disconnect() { closed = true }

    private func pause() async throws {
        try Task.checkCancellation()
        guard !closed else { throw DiagnosticError.disconnected }
        if delayNanoseconds > 0 { try await Task.sleep(nanoseconds: delayNanoseconds) }
        try Task.checkCancellation()
        guard !closed else { throw DiagnosticError.disconnected }
    }
}
