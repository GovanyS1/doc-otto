import Foundation

/// One row of the team's `public.demo` table in Supabase.
struct DemoRow: Decodable, Identifiable, Equatable {
    let id: String
    let createdAt: String

    enum CodingKeys: String, CodingKey {
        case id
        case createdAt = "created_at"
    }

    init(id: String, createdAt: String) {
        self.id = id
        self.createdAt = createdAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // `id` may be a bigint identity column or a uuid; accept either.
        if let number = try? c.decode(Int64.self, forKey: .id) {
            id = String(number)
        } else {
            id = try c.decode(String.self, forKey: .id)
        }
        createdAt = try c.decode(String.self, forKey: .createdAt)
    }
}

enum SupabaseDemoError: LocalizedError {
    case missingKey
    case http(status: Int, body: String)

    var errorDescription: String? {
        switch self {
        case .missingKey:
            return "Add the Supabase publishable key first."
        case let .http(status, body):
            return "Supabase returned HTTP \(status). \(body)"
        }
    }
}

/// Saves to and reads from the central Supabase database through its REST API
/// (PostgREST). Swift port of `DocOtto/Prototypes/Database demo.py`, using only
/// URLSession so the Xcode project needs no extra package.
struct SupabaseDemoClient {
    static let projectURL = URL(string: "https://uvzzitjxbgkgzwoibbnj.supabase.co")!
    static let table = "demo"

    let baseURL: URL
    let apiKey: String
    var session: URLSession = .shared

    init(apiKey: String, baseURL: URL = SupabaseDemoClient.projectURL, session: URLSession = .shared) {
        self.apiKey = apiKey
        self.baseURL = baseURL
        self.session = session
    }

    // MARK: Requests (kept separate so tests can check them without a network)

    func makeInsertRequest() -> URLRequest {
        var request = URLRequest(url: tableURL(query: [URLQueryItem(name: "select", value: "id,created_at")]))
        request.httpMethod = "POST"
        applyHeaders(to: &request)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        // Ask PostgREST to send back the row it just created.
        request.setValue("return=representation", forHTTPHeaderField: "Prefer")
        // Empty object = use the table's column defaults (same as the Python demo).
        request.httpBody = Data("{}".utf8)
        return request
    }

    func makeRecentRequest(limit: Int = 10) -> URLRequest {
        var request = URLRequest(url: tableURL(query: [
            URLQueryItem(name: "select", value: "id,created_at"),
            URLQueryItem(name: "order", value: "created_at.desc"),
            URLQueryItem(name: "limit", value: String(limit)),
        ]))
        request.httpMethod = "GET"
        applyHeaders(to: &request)
        return request
    }

    // MARK: Calls

    /// Inserts one row and returns what the database stored.
    func insertDemoRow() async throws -> [DemoRow] {
        try await send(makeInsertRequest())
    }

    /// Fetches the most recently created rows.
    func fetchRecent(limit: Int = 10) async throws -> [DemoRow] {
        try await send(makeRecentRequest(limit: limit))
    }

    // MARK: Private

    private func tableURL(query: [URLQueryItem]) -> URL {
        var components = URLComponents(
            url: baseURL.appendingPathComponent("rest/v1/\(Self.table)"),
            resolvingAgainstBaseURL: false
        )!
        components.queryItems = query
        return components.url!
    }

    private func applyHeaders(to request: inout URLRequest) {
        request.setValue(apiKey, forHTTPHeaderField: "apikey")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 15
    }

    private func send(_ request: URLRequest) async throws -> [DemoRow] {
        guard !apiKey.isEmpty else { throw SupabaseDemoError.missingKey }
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            let body = String(data: data.prefix(300), encoding: .utf8) ?? ""
            throw SupabaseDemoError.http(status: status, body: body)
        }
        return try JSONDecoder().decode([DemoRow].self, from: data)
    }
}
