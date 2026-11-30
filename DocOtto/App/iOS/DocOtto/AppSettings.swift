import SwiftUI
import Security

// MARK: - Preference options

enum AppearanceMode: String, CaseIterable, Identifiable {
    case system, light, dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return "System"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }

    /// `nil` lets iOS decide (follows the phone's Light/Dark setting).
    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

enum DistanceUnit: String, CaseIterable, Identifiable {
    case miles, kilometers

    var id: String { rawValue }
    var title: String { self == .miles ? "Miles (mph)" : "Kilometers (km/h)" }
    var speedSuffix: String { self == .miles ? "mph" : "km/h" }
}

enum TemperatureUnit: String, CaseIterable, Identifiable {
    case fahrenheit, celsius

    var id: String { rawValue }
    var title: String { self == .fahrenheit ? "Fahrenheit (°F)" : "Celsius (°C)" }
}

// MARK: - Settings store

/// App-wide user preferences (Use Case 6: Settings).
///
/// Ordinary preferences live in `UserDefaults`. The central database key is a
/// credential, so it is kept in the iOS Keychain instead and never committed.
@MainActor
final class AppSettings: ObservableObject {
    enum Keys {
        static let appearance = "settings.appearance"
        static let distanceUnit = "settings.distanceUnit"
        static let temperatureUnit = "settings.temperatureUnit"
        static let keepScreenAwake = "settings.keepScreenAwake"
        static let databaseKeyAccount = "supabase.publishableKey"
    }

    @Published var appearance: AppearanceMode {
        didSet { defaults.set(appearance.rawValue, forKey: Keys.appearance) }
    }
    @Published var distanceUnit: DistanceUnit {
        didSet { defaults.set(distanceUnit.rawValue, forKey: Keys.distanceUnit) }
    }
    @Published var temperatureUnit: TemperatureUnit {
        didSet { defaults.set(temperatureUnit.rawValue, forKey: Keys.temperatureUnit) }
    }
    /// Stops the iPhone from auto-locking while Doc Otto is open (useful during scans).
    @Published var keepScreenAwake: Bool {
        didSet {
            defaults.set(keepScreenAwake, forKey: Keys.keepScreenAwake)
            applyScreenAwake()
        }
    }
    @Published private(set) var hasDatabaseKey: Bool

    private let defaults: UserDefaults
    private let keychain: KeychainStore

    init(defaults: UserDefaults = .standard, keychain: KeychainStore = KeychainStore()) {
        self.defaults = defaults
        self.keychain = keychain
        appearance = AppearanceMode(rawValue: defaults.string(forKey: Keys.appearance) ?? "") ?? .system
        distanceUnit = DistanceUnit(rawValue: defaults.string(forKey: Keys.distanceUnit) ?? "") ?? .miles
        temperatureUnit = TemperatureUnit(rawValue: defaults.string(forKey: Keys.temperatureUnit) ?? "") ?? .fahrenheit
        keepScreenAwake = defaults.bool(forKey: Keys.keepScreenAwake)
        hasDatabaseKey = keychain.read(account: Keys.databaseKeyAccount) != nil
    }

    // MARK: Formatting helpers for other screens (Live data, History)

    /// OBD-II reports speed in km/h; convert to the user's preferred unit.
    func formatSpeed(kmh: Double) -> String {
        let value = distanceUnit == .miles ? kmh * 0.621371 : kmh
        return "\(Int(value.rounded())) \(distanceUnit.speedSuffix)"
    }

    /// OBD-II reports temperatures in °C; convert to the user's preferred unit.
    func formatTemperature(celsius: Double) -> String {
        switch temperatureUnit {
        case .celsius: return "\(Int(celsius.rounded()))°C"
        case .fahrenheit: return "\(Int((celsius * 9 / 5 + 32).rounded()))°F"
        }
    }

    // MARK: Database key (Keychain)

    var databaseKey: String? {
        if let stored = keychain.read(account: Keys.databaseKeyAccount) { return stored }
        // Developer fallback: an Xcode scheme environment variable (not committed).
        let env = ProcessInfo.processInfo.environment["SUPABASE_KEY"]?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return (env?.isEmpty == false) ? env : nil
    }

    func saveDatabaseKey(_ key: String) {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            keychain.delete(account: Keys.databaseKeyAccount)
        } else {
            keychain.save(trimmed, account: Keys.databaseKeyAccount)
        }
        hasDatabaseKey = keychain.read(account: Keys.databaseKeyAccount) != nil
    }

    // MARK: Reset

    func resetToDefaults() {
        appearance = .system
        distanceUnit = .miles
        temperatureUnit = .fahrenheit
        keepScreenAwake = false
    }

    func applyScreenAwake() {
        UIApplication.shared.isIdleTimerDisabled = keepScreenAwake
    }
}

// MARK: - Keychain

/// Minimal generic-password Keychain wrapper. `service` is injectable for tests.
struct KeychainStore {
    var service = "com.docotto.app"

    func save(_ value: String, account: String) {
        let data = Data(value.utf8)
        let query = baseQuery(account: account)
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var add = query
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            SecItemAdd(add as CFDictionary, nil)
        }
    }

    func read(account: String) -> String? {
        var query = baseQuery(account: account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    func delete(account: String) {
        SecItemDelete(baseQuery(account: account) as CFDictionary)
    }

    private func baseQuery(account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }
}
