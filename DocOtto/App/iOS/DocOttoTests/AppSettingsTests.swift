import XCTest
@testable import DocOtto

final class AppSettingsTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suiteName: String!
    private let keychain = KeychainStore(service: "com.docotto.app.tests")

    override func setUp() {
        super.setUp()
        suiteName = "AppSettingsTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        keychain.delete(account: AppSettings.Keys.databaseKeyAccount)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        keychain.delete(account: AppSettings.Keys.databaseKeyAccount)
        super.tearDown()
    }

    @MainActor func testDefaults() {
        let settings = AppSettings(defaults: defaults, keychain: keychain)
        XCTAssertEqual(settings.appearance, .system)
        XCTAssertEqual(settings.distanceUnit, .miles)
        XCTAssertEqual(settings.temperatureUnit, .fahrenheit)
        XCTAssertFalse(settings.keepScreenAwake)
    }

    @MainActor func testPreferencesPersistAcrossInstances() {
        let first = AppSettings(defaults: defaults, keychain: keychain)
        first.appearance = .dark
        first.distanceUnit = .kilometers
        first.temperatureUnit = .celsius

        let second = AppSettings(defaults: defaults, keychain: keychain)
        XCTAssertEqual(second.appearance, .dark)
        XCTAssertEqual(second.distanceUnit, .kilometers)
        XCTAssertEqual(second.temperatureUnit, .celsius)
    }

    @MainActor func testResetRestoresDefaults() {
        let settings = AppSettings(defaults: defaults, keychain: keychain)
        settings.appearance = .light
        settings.distanceUnit = .kilometers
        settings.resetToDefaults()
        XCTAssertEqual(settings.appearance, .system)
        XCTAssertEqual(settings.distanceUnit, .miles)
    }

    @MainActor func testUnitFormatting() {
        let settings = AppSettings(defaults: defaults, keychain: keychain)
        XCTAssertEqual(settings.formatSpeed(kmh: 100), "62 mph")
        XCTAssertEqual(settings.formatTemperature(celsius: 90), "194°F")
        settings.distanceUnit = .kilometers
        settings.temperatureUnit = .celsius
        XCTAssertEqual(settings.formatSpeed(kmh: 100), "100 km/h")
        XCTAssertEqual(settings.formatTemperature(celsius: 90), "90°C")
    }

    @MainActor func testDatabaseKeyRoundTripsThroughKeychain() {
        let settings = AppSettings(defaults: defaults, keychain: keychain)
        settings.saveDatabaseKey("  sb_publishable_test  ")
        XCTAssertTrue(settings.hasDatabaseKey)
        XCTAssertEqual(keychain.read(account: AppSettings.Keys.databaseKeyAccount), "sb_publishable_test")
        settings.saveDatabaseKey("")
        XCTAssertFalse(settings.hasDatabaseKey)
    }

    func testSupabaseRequestsMatchPythonDemo() throws {
        let client = SupabaseDemoClient(apiKey: "sb_publishable_test")

        let insert = client.makeInsertRequest()
        XCTAssertEqual(insert.httpMethod, "POST")
        XCTAssertEqual(insert.url?.path, "/rest/v1/demo")
        XCTAssertEqual(insert.value(forHTTPHeaderField: "apikey"), "sb_publishable_test")
        XCTAssertEqual(insert.value(forHTTPHeaderField: "Prefer"), "return=representation")
        XCTAssertEqual(insert.httpBody, Data("{}".utf8))

        let recent = client.makeRecentRequest(limit: 10)
        let items = URLComponents(url: try XCTUnwrap(recent.url), resolvingAgainstBaseURL: false)?.queryItems ?? []
        XCTAssertEqual(recent.httpMethod, "GET")
        XCTAssertTrue(items.contains(URLQueryItem(name: "order", value: "created_at.desc")))
        XCTAssertTrue(items.contains(URLQueryItem(name: "limit", value: "10")))
    }

    func testDemoRowDecodesNumericOrUUIDIds() throws {
        let json = Data(#"[{"id":7,"created_at":"2026-11-30T22:00:00+00:00"},{"id":"a1b2","created_at":"x"}]"#.utf8)
        let rows = try JSONDecoder().decode([DemoRow].self, from: json)
        XCTAssertEqual(rows.map(\.id), ["7", "a1b2"])
    }
}
