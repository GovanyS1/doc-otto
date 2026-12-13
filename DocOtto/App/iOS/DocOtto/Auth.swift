import SwiftUI

// ===========================================================================
// Doc Otto iOS login / sign-up (port of the Android version).
//
// Written against the updated iOS project. It REUSES what is already there:
//   - AppSettings.databaseKey / saveDatabaseKey  -> the Supabase publishable key
//   - KeychainStore (in AppSettings.swift)       -> encrypted storage for the session
//   - SupabaseDemoClient.projectURL              -> the Supabase project address
//   - OttoTheme (in ContentView.swift)           -> colors
//
// Everything is in ONE file because on Windows you cannot use Xcode's
// "Add Files" button: each new file means hand-editing project.pbxproj.
//
// Sections:
//   1. AuthSession / AuthError / SignUpResult - plain data types
//   2. AuthClient     - talks to Supabase Auth over HTTPS
//   3. AuthValidation - on-device input checks
//   4. AuthStore      - what the UI watches ("who is logged in?")
//   5. AuthView       - the login / create account / reset screen
//   6. AccountSection - "Signed in as ... / Sign out" row for Settings
// ===========================================================================

// MARK: - 1. Data types

/// Everything we remember about a signed-in user. Codable so it can be saved as JSON.
struct AuthSession: Codable, Equatable {
    var accessToken: String     // short-lived proof of login (about 1 hour)
    var refreshToken: String    // long-lived; swapped for a new access token
    var expiresAt: TimeInterval // seconds since 1970 when accessToken stops working
    var userId: String
    var email: String

    /// True if the access token is expired or about to expire (60 s safety margin).
    func needsRefresh(now: Date = Date()) -> Bool {
        now.timeIntervalSince1970 >= expiresAt - 60
    }
}

/// The SERVER answered and said no (wrong password, email taken...).
/// Network failures arrive as URLError instead, which must NOT log the user out.
struct AuthError: LocalizedError {
    let message: String
    let status: Int
    var errorDescription: String? { message }
}

enum SignUpResult {
    case signedIn(AuthSession)   // "Confirm email" is OFF in Supabase
    case confirmEmail(String)    // "Confirm email" is ON: user must click the emailed link
}

// MARK: - 2. Supabase Auth client

struct AuthClient {
    let apiKey: String
    var baseURL: String = SupabaseDemoClient.projectURL.absoluteString

    /// POST /auth/v1/signup
    func signUp(email: String, password: String) async throws -> SignUpResult {
        let json = try await post("/auth/v1/signup", body: ["email": email, "password": password])
        // With email confirmation ON, Supabase returns the user but NO tokens.
        if json["access_token"] != nil {
            return .signedIn(try Self.parseSession(json))
        }
        return .confirmEmail(email)
    }

    /// POST /auth/v1/token?grant_type=password
    func signIn(email: String, password: String) async throws -> AuthSession {
        let json = try await post("/auth/v1/token?grant_type=password",
                                  body: ["email": email, "password": password])
        return try Self.parseSession(json)
    }

    /// POST /auth/v1/token?grant_type=refresh_token
    func refresh(refreshToken: String) async throws -> AuthSession {
        let json = try await post("/auth/v1/token?grant_type=refresh_token",
                                  body: ["refresh_token": refreshToken])
        return try Self.parseSession(json)
    }

    /// POST /auth/v1/recover (Supabase emails a reset link)
    func sendPasswordReset(email: String) async throws {
        _ = try await post("/auth/v1/recover", body: ["email": email])
    }

    /// POST /auth/v1/logout (invalidates this session on the server)
    func signOut(accessToken: String) async throws {
        _ = try await post("/auth/v1/logout", body: nil, bearer: accessToken)
    }

    // -- internals ----------------------------------------------------------

    private func post(_ path: String, body: [String: Any]?, bearer: String? = nil) async throws -> [String: Any] {
        guard !apiKey.isEmpty else {
            throw AuthError(message: "Add the Supabase publishable key first.", status: 0)
        }
        guard let url = URL(string: baseURL + path) else {
            throw AuthError(message: "Bad server address.", status: 0)
        }
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.httpMethod = "POST"
        request.setValue(apiKey, forHTTPHeaderField: "apikey")   // which PROJECT (not which user)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let bearer = bearer {   // only logout needs this: proves WHICH user is signing out
            request.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization")
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body ?? [:])

        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            throw AuthError(message: Self.friendlyError(status: status, data: data), status: status)
        }
        // Some endpoints (logout) return an empty body; treat that as {}.
        guard !data.isEmpty,
              let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return [:]
        }
        return object
    }

    static func parseSession(_ json: [String: Any]) throws -> AuthSession {
        guard let access = json["access_token"] as? String,
              let refresh = json["refresh_token"] as? String,
              let user = json["user"] as? [String: Any],
              let id = user["id"] as? String else {
            throw AuthError(message: "Unexpected response from the server.", status: 0)
        }
        let expiresIn = (json["expires_in"] as? Double) ?? 3600
        let expiresAt = (json["expires_at"] as? Double) ?? (Date().timeIntervalSince1970 + expiresIn)
        return AuthSession(accessToken: access,
                           refreshToken: refresh,
                           expiresAt: expiresAt,
                           userId: id,
                           email: (user["email"] as? String) ?? "")
    }

    /// Turns Supabase's error JSON into a sentence a normal person can act on.
    static func friendlyError(status: Int, data: Data) -> String {
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        let code = (json?["error_code"] as? String) ?? ""
        let message = (json?["msg"] as? String)
            ?? (json?["message"] as? String)
            ?? (json?["error_description"] as? String)
            ?? ""
        switch code {
        case "invalid_credentials":
            return "Wrong email or password."
        case "email_not_confirmed":
            return "Confirm your email first: open the link we sent you."
        case "user_already_exists", "email_exists":
            return "An account with that email already exists. Try signing in."
        case "signup_disabled":
            return "Sign-ups are turned off for this project."
        case "over_email_send_rate_limit", "over_request_rate_limit":
            return "Too many attempts. Wait a few minutes and try again."
        default:
            return message.isEmpty ? "Something went wrong (HTTP \(status))." : message
        }
    }
}

// MARK: - 3. Validation

enum AuthValidation {
    static let minPassword = 8

    static func emailError(_ email: String) -> String? {
        let trimmed = email.trimmingCharacters(in: .whitespacesAndNewlines)
        let ok = trimmed.range(of: "^[^@\\s]+@[^@\\s]+\\.[^@\\s]+$", options: .regularExpression) != nil
        return ok ? nil : "Enter a valid email address."
    }

    static func passwordError(_ password: String) -> String? {
        password.count >= minPassword ? nil : "Password must be at least \(minPassword) characters."
    }
}

// MARK: - 4. Store

/// The screen watches `session`: nil -> login screen shows, non-nil -> it goes away.
/// The session is saved in the Keychain (iOS's encrypted vault) using the same
/// KeychainStore helper AppSettings uses for the Supabase key.
@MainActor
final class AuthStore: ObservableObject {
    @Published private(set) var session: AuthSession?

    private let keychain: KeychainStore
    private static let account = "auth.session"

    init(keychain: KeychainStore = KeychainStore()) {
        self.keychain = keychain
        if let json = keychain.read(account: Self.account),
           let data = json.data(using: .utf8),
           let saved = try? JSONDecoder().decode(AuthSession.self, from: data) {
            session = saved
        }
    }

    func save(_ newSession: AuthSession) {
        session = newSession
        if let data = try? JSONEncoder().encode(newSession),
           let json = String(data: data, encoding: .utf8) {
            keychain.save(json, account: Self.account)
        }
    }

    func clear() {
        session = nil
        keychain.delete(account: Self.account)
    }

    /// Call at app launch. Trades an expired session for a fresh one.
    ///  - Server says the refresh token is bad (400/401/403) -> sign out.
    ///  - No internet -> keep the session (a garage tool must not lock you out offline).
    func refreshIfNeeded(apiKey: String?) async {
        guard let current = session, current.needsRefresh(), let apiKey = apiKey else { return }
        do {
            let fresh = try await AuthClient(apiKey: apiKey).refresh(refreshToken: current.refreshToken)
            save(fresh)
        } catch let error as AuthError {
            if [400, 401, 403].contains(error.status) { clear() }
        } catch {
            // Offline or timeout: leave the saved session alone, try again next launch.
        }
    }

    func signOut(apiKey: String?) {
        let old = session
        clear()   // local sign-out is immediate; the screen flips to login
        if let old = old, let apiKey = apiKey {
            // Tell the server too (best effort). Failure/offline is fine.
            Task.detached {
                _ = try? await AuthClient(apiKey: apiKey).signOut(accessToken: old.accessToken)
            }
        }
    }
}

// MARK: - 5. Login screen

struct AuthView: View {
    @ObservedObject var auth: AuthStore
    @ObservedObject var settings: AppSettings

    private enum Mode { case signIn, signUp, forgot }

    @State private var mode: Mode = .signIn
    @State private var email = ""
    @State private var password = ""
    @State private var confirm = ""
    @State private var showPassword = false
    @State private var working = false
    @State private var errorText: String?
    @State private var infoText: String?
    @State private var keyDraft = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    Image("DocOttoLogo")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 56, height: 56)
                        .accessibilityHidden(true)
                    Text("Doc Otto")
                        .font(.system(.largeTitle, design: .rounded).weight(.bold))
                }
                .padding(.bottom, 4)

                if mode != .forgot {
                    // Picker's selection goes through switchTo() so messages/passwords reset.
                    Picker("Mode", selection: Binding(get: { mode }, set: { switchTo($0) })) {
                        Text("Sign in").tag(Mode.signIn)
                        Text("Create account").tag(Mode.signUp)
                    }
                    .pickerStyle(.segmented)
                } else {
                    Text("Reset password").font(.title3.weight(.semibold))
                }

                TextField("Email", text: $email)
                    .textFieldStyle(.roundedBorder)
                    .keyboardType(.emailAddress)
                    .textContentType(.username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                if mode != .forgot {
                    HStack {
                        Group {
                            if showPassword {
                                TextField("Password", text: $password)
                            } else {
                                SecureField("Password", text: $password)
                            }
                        }
                        .textContentType(mode == .signUp ? .newPassword : .password)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                        Button(showPassword ? "Hide" : "Show") { showPassword.toggle() }
                            .font(.subheadline)
                    }
                    .padding(8)
                    .background(OttoTheme.card, in: RoundedRectangle(cornerRadius: 8))
                }

                if mode == .signUp {
                    SecureField("Confirm password", text: $confirm)
                        .textFieldStyle(.roundedBorder)
                        .textContentType(.newPassword)
                    Text("At least \(AuthValidation.minPassword) characters.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                if let errorText = errorText {
                    Text(errorText).foregroundStyle(.red).font(.subheadline)
                }
                if let infoText = infoText {
                    Text(infoText).foregroundStyle(OttoTheme.accent).font(.subheadline)
                }

                Button(action: submit) {
                    HStack {
                        if working { ProgressView().tint(.white) }
                        Text(buttonTitle).fontWeight(.semibold)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                }
                .buttonStyle(.borderedProminent)
                .tint(OttoTheme.accent)
                .disabled(working)

                switch mode {
                case .signIn:
                    Button("Forgot password?") { switchTo(.forgot) }
                case .signUp:
                    EmptyView()
                case .forgot:
                    Button("Back to sign in") { switchTo(.signIn) }
                }

                if !settings.hasDatabaseKey { keySection }
            }
            .padding(24)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(OttoTheme.background.ignoresSafeArea())
    }

    // The login screen shows BEFORE the user can reach Settings, so the team's
    // Supabase key (never committed to git) has to be enterable right here.
    // It is saved with the same AppSettings call the Developer screen uses.
    private var keySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider().padding(.vertical, 8)
            Text("Developer setup").font(.subheadline.weight(.semibold))
            SecureField("Supabase publishable key (sb_publishable_...)", text: $keyDraft)
                .textFieldStyle(.roundedBorder)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("Save key") {
                settings.saveDatabaseKey(keyDraft)
                keyDraft = ""
                errorText = nil
            }
            .disabled(keyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Text("Stored only in this iPhone's Keychain, never in the repository.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private var buttonTitle: String {
        switch mode {
        case .signIn: return "Sign in"
        case .signUp: return "Create account"
        case .forgot: return "Send reset link"
        }
    }

    private func switchTo(_ next: Mode) {
        mode = next
        errorText = nil
        infoText = nil
        password = ""
        confirm = ""
    }

    private func submit() {
        errorText = nil
        infoText = nil
        guard let key = settings.databaseKey else {
            errorText = "Save the Supabase key first (section below)."
            return
        }
        if let problem = AuthValidation.emailError(email) { errorText = problem; return }
        if mode != .forgot, let problem = AuthValidation.passwordError(password) {
            errorText = problem
            return
        }
        if mode == .signUp, password != confirm {
            errorText = "Passwords don't match."
            return
        }

        let client = AuthClient(apiKey: key)
        let cleanEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        let pw = password
        let currentMode = mode
        working = true

        Task { @MainActor in
            defer { working = false }
            do {
                switch currentMode {
                case .signIn:
                    let session = try await client.signIn(email: cleanEmail, password: pw)
                    auth.save(session)   // flips the app to the main screen
                case .signUp:
                    switch try await client.signUp(email: cleanEmail, password: pw) {
                    case .signedIn(let session):
                        auth.save(session)
                    case .confirmEmail(let sentTo):
                        switchTo(.signIn)
                        infoText = "Account created. Open the link we emailed to \(sentTo), then sign in."
                    }
                case .forgot:
                    try await client.sendPasswordReset(email: cleanEmail)
                    // Same wording whether or not the email exists, so nobody can probe for accounts.
                    infoText = "If an account exists for \(cleanEmail), a reset link is on its way."
                }
            } catch let error as AuthError {
                errorText = error.message               // the server said no
            } catch is URLError {
                errorText = "Couldn't reach the server. Check your internet connection."
            } catch {
                errorText = error.localizedDescription
            }
        }
    }
}

// MARK: - 6. Settings row

/// Drop `AccountSection()` into the Settings List. Needs `.environmentObject(auth)`
/// (and `settings`, which DocOttoApp already provides) upstream.
struct AccountSection: View {
    @EnvironmentObject private var auth: AuthStore
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        Section("Account") {
            if let email = auth.session?.email, !email.isEmpty {
                Text("Signed in as \(email)")
            }
            Button("Sign out", role: .destructive) {
                auth.signOut(apiKey: settings.databaseKey)
            }
        }
    }
}
