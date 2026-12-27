// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import Network

/// Unciv SimpleHttp.sendRequest (SimpleHttp.kt:37-46) sends one request on a bare HttpURLConnection, which has no
/// Authenticator to ask, so a 401 comes back to the caller as it is (`action(false, errorText, 401)`), and
/// UncivServerFileStorage turns it into MultiplayerAuthException (UncivServerFileStorage.kt:18, 68, 103). URLSession answers
/// a 401 that carries WWW-Authenticate with an authentication challenge and, whatever the challenge is answered with short of
/// cancelling it (default handling, rejecting the protection space, a nil credential), sends the request a second time
/// before handing over the 401 - twice the wait against UncivServer.xyz's 10 s /auth. This task delegate cancels such a
/// challenge, so one request goes out, and keeps the 401 answer the challenge carries; `Multiplayer.send` hands that answer to
/// the caller. URLSession never delivers the body of a challenged 401, so it arrives empty. Server-trust and
/// client-certificate challenges keep the default handling.
final class SingleAttemptAuthDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var response: HTTPURLResponse?
    var failureResponse: HTTPURLResponse? { lock.lock(); defer { lock.unlock() }; return response }
    func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        let method = challenge.protectionSpace.authenticationMethod
        guard method != NSURLAuthenticationMethodServerTrust, method != NSURLAuthenticationMethodClientCertificate,
              let answer = challenge.failureResponse as? HTTPURLResponse else { completionHandler(.performDefaultHandling, nil); return }
        lock.lock(); response = answer; lock.unlock()
        completionHandler(.cancelAuthenticationChallenge, nil)
    }
    /// A redirect is not URLSession's to follow: the answer comes back as it is, and Multiplayer.send follows it by the
    /// rule of the client Unciv sends that request with (Multiplayer.RedirectRule)
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

/// Asynchronous online play: the whole game state lives as a file on a simple server
/// (compatible with UncivServer's GET/PUT /files/{name} API). Players take turns by uploading the state.
enum Multiplayer {
    static var serverURL: String {
        get { UserDefaults.standard.string(forKey: "epochs.mpServer") ?? "https://uncivserver.xyz" }   // Unciv Constants.uncivXyzServer
        set { SettingsStore.set(newValue, forKey: "epochs.mpServer") }
    }
    /// Unciv GameSettingsMultiplayer.setServer (GameSettings.kt:382-387): a different address is stored and the chat
    /// restarts on it (`ChatWebSocket.restart(force = true)`, which does nothing while the chat is not started); the same
    /// address changes nothing.
    @MainActor static func setServer(_ value: String) {
        guard serverURL != value else { return }
        serverURL = value
        ChatStore.shared.restart()
    }
    /// Unciv AdvancedTab "Take user ID from clipboard": GameSettingsMultiplayer.setUserId (GameSettings.kt:351-357) - a
    /// different ID replacing one that was set restarts the chat (`ChatWebSocket.restart(force = true)`), which signs in
    /// with it. Ours restarted nothing, so the chat went on under the old ID until the next launch.
    @MainActor static func setUserId(_ id: String) {
        let old = UserDefaults.standard.string(forKey: "epochs.userId") ?? ""
        SettingsStore.set(id, forKey: "epochs.userId")
        // (stored first: ours restarts at once and reads the ID as it goes, Unciv's restart on a coroutine after the store)
        if !old.isEmpty && old != id { ChatStore.shared.restart() }
    }
    static var userId: String {
        if let id = UserDefaults.standard.string(forKey: "epochs.userId") { return id }
        let id = UUID().uuidString.lowercased()
        SettingsStore.set(id, forKey: "epochs.userId")
        return id
    }
    static var userName: String {
        get { UserDefaults.standard.string(forKey: "epochs.userName") ?? "Player" }
        set { SettingsStore.set(newValue, forKey: "epochs.userName") }
    }
    static var knownGames: [String] {
        get { UserDefaults.standard.stringArray(forKey: "epochs.mpGames") ?? [] }
        set { SettingsStore.set(newValue, forKey: "epochs.mpGames") }
    }
    /// Unciv MultiplayerGame.name: the name the player gave the game, so the list is not a column of raw ids.
    static var gameNames: [String: String] {
        get { (UserDefaults.standard.dictionary(forKey: "epochs.mpNames") as? [String: String]) ?? [:] }
        set { SettingsStore.set(newValue, forKey: "epochs.mpNames") }
    }
    static func name(of gameId: String) -> String {
        let n = gameNames[gameId] ?? ""
        return n.isEmpty ? gameId : n
    }
    static func rename(_ gameId: String, to name: String) {
        var all = gameNames
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "/", with: "")
        if trimmed.isEmpty { all[gameId] = nil } else { all[gameId] = trimmed }
        gameNames = all
    }
    /// Unciv GameList / GameDisplay.compareTo: the games where it is our turn first, then by name (Kotlin
    /// String.compareTo - by character, capitals before small letters).
    static func sortedGames(_ games: [String], previews: [String: GamePreview]) -> [String] {
        games.sorted { a, b in
            let ma = previews[a].map { isMyTurn($0) } ?? false
            let mb = previews[b].map { isMyTurn($0) } ?? false
            if ma != mb { return ma }
            return name(of: a) < name(of: b)
        }
    }

    /// Unciv GameSettingsMultiplayer.getCurrentServerPassword (GameSettings.kt:368): `passwords[server]`, nil while none was
    /// stored for the server - Options' auth status is only validated when there is one (MultiplayerTab.kt:177-196).
    static var currentServerPassword: String? { UserDefaults.standard.string(forKey: "epochs.mpPassword." + serverURL) }
    /// Unciv GameSettingsMultiplayer.getAuthHeader (GameSettings.kt:400-404): `passwords[server] ?: ""` - Basic auth for
    /// UncivServer (`/auth`, `/files`) and the chat socket.
    static var password: String { currentServerPassword ?? "" }
    /// Unciv GameSettingsMultiplayer.setCurrentServerPassword (GameSettings.kt:369-375): stored for the current server, and a
    /// different password replacing one that was stored restarts the chat (`ChatWebSocket.restart(force = true)`), as a new
    /// server does. Ours restarted nothing, so the chat kept the old password until the app's next launch.
    @MainActor static func setCurrentServerPassword(_ value: String) {
        let old = currentServerPassword
        SettingsStore.set(value, forKey: "epochs.mpPassword." + serverURL)
        if let old, old != value { ChatStore.shared.restart() }
    }
    static var authHeader: String { authHeader(password: password) }
    private static func authHeader(password: String) -> String { "Basic " + Data("\(userId):\(password)".utf8).base64EncodedString() }
    /// Unciv GameSettingsMultiplayer.currentGameTurnNotificationSound / otherGameTurnNotificationSound: both are
    /// `UncivSound.Silent` until the player picks a sound ("" here, which Audio.play does not sound).
    static var currentGameTurnNotificationSound: String {
        get { UserDefaults.standard.string(forKey: "epochs.mpSoundCurrent") ?? "" }
        set { SettingsStore.set(newValue, forKey: "epochs.mpSoundCurrent") }
    }
    static var otherGameTurnNotificationSound: String {
        get { UserDefaults.standard.string(forKey: "epochs.mpSoundOther") ?? "" }
        set { SettingsStore.set(newValue, forKey: "epochs.mpSoundOther") }
    }
    /// Unciv GameSettingsMultiplayer.currentGameRefreshDelay: `Duration.ofSeconds(10)` - how often the game on screen is
    /// fetched from the server (MultiplayerStatus.startPolling) - whoever's turn it is, since only UncivServer-style servers
    /// are used (Multiplayer.usesCustomServer()).
    static var currentGameRefreshSeconds: Int {
        get { UserDefaults.standard.object(forKey: "epochs.mpCurRefresh") as? Int ?? 10 }
        set { SettingsStore.set(newValue, forKey: "epochs.mpCurRefresh") }
    }
    /// Unciv GameSettingsMultiplayer.allGameRefreshDelay: `Duration.ofMinutes(5)` - how often the other games are fetched
    /// (MultiplayerStatus). Kept in seconds, as Unciv's list starts at 15 s; the older whole-minute setting
    /// ("epochs.mpCheckerDelay") is read as its value in seconds until a new one is picked.
    static var allGameRefreshSeconds: Int {
        get {
            if let s = UserDefaults.standard.object(forKey: "epochs.mpAllRefresh") as? Int { return s }
            if let m = UserDefaults.standard.object(forKey: "epochs.mpCheckerDelay") as? Int { return m * 60 }
            return 300
        }
        set { SettingsStore.set(newValue, forKey: "epochs.mpAllRefresh") }
    }
    /// Unciv UncivGame.getUserAgent (UncivGame.kt:510-512): "Unciv/${VERSION.toNiceString()}-GNU-Terry-Pratchett", toNiceString
    /// being `"[$text] (Build [$number])".tr()` (Versioning.kt:23) of the version Unciv writes (5.0.6, 1291): the
    /// placeholder in the selected language, each parameter through translateIndividualWord, whose digit runs are written
    /// by the language's number format (Translations.kt:450-455, Number.tr(language)) - "4.22.16 (Build 1,280)" in English,
    /// "4.22.16 (Yapı 1.280)" in Turkish. SimpleHttp sends it on every request (/files, /auth, /isalive) and ChatWebSocket on
    /// the chat; UncivServer.xyz admits only a user agent that starts with "Unciv/" and ends with "GNU-Terry-Pratchett".
    /// Unciv's HttpURLConnection writes the header in the JVM's encoding (UTF-8); URLSession writes a header value as
    /// ISO-8859-1 and cuts it at the first character outside it ("Unciv/4.22.15 (Yap"), so the value handed over carries the
    /// UTF-8 bytes one Latin-1 character each - the same bytes go out, the two ends intact.
    static var userAgent: String {
        L10n.ensureLoaded()
        let text = UncivSave.createdWith["text"] as? String ?? "", number = UncivSave.createdWith["number"] as? Int ?? -1
        let ua = "Unciv/\(Translations.shared.tr("[\(text)] (Build [\(number)])"))-GNU-Terry-Pratchett"
        return String(data: Data(ua.utf8), encoding: .isoLatin1) ?? ua
    }
    /// Unciv SimpleHttp.sendRequest (SimpleHttp.kt:37-46) opens a bare HttpURLConnection per request: useCaches keeps its
    /// default, but Unciv installs no java.net.ResponseCache (desktop or Android), so nothing is cached and no Cache-Control
    /// header goes out - every GET of a game or its _Preview reaches the server. URLSession.shared keeps a URLCache that
    /// could answer a _Preview from disk within the server's `max-age=7`; this session has no cache and always loads.
    static let http: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.urlCache = nil
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: c)
    }()
    /// One request on `http`, as Unciv's SimpleHttp sends it: a 401 the server challenges with is returned as the answer
    /// instead of being sent again (SingleAttemptAuthDelegate), and a redirect is followed by `rule` - the rule of the
    /// client Unciv sends that request with. URLSession's own rule (301, 302, 303, 307 and 308 for any method, from https to
    /// http and back, a 303 or a POST's 301/302 turned into a GET) is neither.
    static func send(_ req: URLRequest, redirects rule: RedirectRule) async throws -> (Data, URLResponse) {
        var sent = 0
        return try await send(req, redirects: rule, sent: &sent)
    }
    /// `sent`: the requests this call has sent so far - Ktor's HttpSend counts the retries of HttpRequestRetry too (ktorGet)
    static func send(_ req: URLRequest, redirects rule: RedirectRule, sent: inout Int) async throws -> (Data, URLResponse) {
        var request = req
        while true {
            // HttpURLConnection: `do { ... } while (redirects < maxRedirects)` (http.maxRedirects, 20), then a
            // ProtocolException; Ktor: HttpSend's `if (sentCount >= maxSendCount) throw SendCountExceedException` (20) -
            // both give up once the 20th answer redirects too (measured: 20 requests each, 21 Oct)
            if sent >= maxRedirects { throw RedirectError(rule: rule) }
            let (data, resp) = try await sendOnce(request)
            sent += 1
            guard let answer = resp as? HTTPURLResponse, let next = try redirect(rule, request, answer, origin: req) else { return (data, resp) }
            httpTrace?("REDIRECT \(answer.statusCode) \(request.url?.absoluteString ?? "") -> \(next.url?.absoluteString ?? "")")
            request = next
        }
    }
    private static func sendOnce(_ req: URLRequest) async throws -> (Data, URLResponse) {
        // Ktor follows a Location of any protocol (measured: foo:// and ws:// asked over plain HTTP at their host and port,
        // the answer's request.url the foo:// address; a mailto: one an UnresolvedAddressException); URLSession asks only
        // http and https, so such a hop goes out as http (wss as https) and its answer comes back under the address Ktor names
        guard let logical = req.url, let scheme = logical.scheme?.lowercased(), scheme != "http", scheme != "https" else { return try await sendHTTP(req) }
        guard let host = logical.host, !host.isEmpty else { throw URLError(.cannotFindHost) }
        var c = URLComponents(url: logical, resolvingAgainstBaseURL: false)
        c?.scheme = scheme == "wss" ? "https" : "http"
        if logical.port == nil && scheme != "ws" && scheme != "wss" { throw URLError(.cannotConnectToHost) }   // URLProtocol's default port 0
        guard let actual = c?.url else { throw URLError(.badURL) }
        var r = req; r.url = actual
        let (data, resp) = try await sendHTTP(r)
        guard let h = resp as? HTTPURLResponse,
              let back = HTTPURLResponse(url: logical, statusCode: h.statusCode, httpVersion: nil, headerFields: h.allHeaderFields as? [String: String]) else { return (data, resp) }
        return (data, back)
    }
    private static func sendHTTP(_ req: URLRequest) async throws -> (Data, URLResponse) {
        let auth = SingleAttemptAuthDelegate()
        do { return try await http.data(for: req, delegate: auth) }
        catch let e as URLError where e.code == .cancelled {
            guard let answer = auth.failureResponse else { throw e }
            return (Data(), answer)
        }
    }
    /// The client Unciv sends a request with, whose rule follows its redirects:
    /// - `httpURLConnection`: SimpleHttp.sendRequest's HttpURLConnection (`instanceFollowRedirects = true`) - /files and
    ///   /auth. sun.net.www.protocol.http.HttpURLConnection.followRedirect (OpenJDK 19, the JVM the reference jar runs on):
    ///   300-307 but 304 and 306, with a Location; an absolute Location only to the same protocol (http to http, https to
    ///   https), a relative one against the address asked; the method, the headers and the body kept (followRedirect0 turns
    ///   only a POST into a GET, and SimpleHttp sends none); the Authorization header dropped when the host or the port
    ///   changes (sameDestination). A 305 (use proxy) asks the same address again through the Location's host and port
    ///   as a proxy, the headers kept (measured: the request reaches the proxy's port with its path and Authorization). A
    ///   Location whose protocol the JVM has no handler for ("foo://", "ws://") is a MalformedURLException, `unknown
    ///   protocol: foo`, and the request fails (SimpleHttp: `action(false, t.message, responseCode)`): UnknownProtocol.
    /// - `ktor`: UncivKtor.client (CIO, `followRedirects = true`: HttpRedirect, Ktor 3.2.3) - /isalive. 301, 302, 303, 307 and
    ///   308, for a GET or HEAD only (`checkHttpMethod`); the Location (absent: the same address again) taken against the
    ///   address asked; never from an https start to an address that is not secure (`allowHttpsDowngrade = false`, checked
    ///   against the first address); the Authorization header dropped when the authority is not the first address's.
    enum RedirectRule { case httpURLConnection, ktor }
    static let maxRedirects = 20
    /// HttpURLConnection's `ProtocolException("Server redirected too many  times (20)")` (two spaces, as the JDK writes it)
    /// and Ktor's SendCountExceedException
    struct RedirectError: LocalizedError {
        let rule: RedirectRule
        var errorDescription: String? {
            switch rule {
            case .httpURLConnection: return "Server redirected too many  times (\(Multiplayer.maxRedirects))"
            case .ktor: return "Max send count \(Multiplayer.maxRedirects) exceeded. Consider increasing the property maxSendCount if more is required."
            }
        }
    }
    /// HttpURLConnection's redirect to a Location of a protocol the JVM has no handler for: `new URL(url, loc)` throws
    /// MalformedURLException("unknown protocol: <protocol>"), and SimpleHttp hands the caller that message with the
    /// redirecting answer's code
    struct UnknownProtocol: LocalizedError {
        let code: Int, message: String
        var errorDescription: String? { message }
    }
    /// The next request `rule` makes of a redirecting answer, or nil when the answer is the one handed over
    static func redirect(_ rule: RedirectRule, _ request: URLRequest, _ answer: HTTPURLResponse, origin: URLRequest) throws -> URLRequest? {
        guard let from = request.url else { return nil }
        let code = answer.statusCode
        let location = answer.value(forHTTPHeaderField: "Location")
        var next = request
        switch rule {
        case .httpURLConnection:
            guard (300...307).contains(code), code != 304, code != 306, let loc = location?.trimmingCharacters(in: .whitespaces) else { return nil }
            // `new URL(loc)`: an absolute address of a protocol the JVM knows, which must be this request's; anything
            // else (MalformedURLException) is taken as relative, `new URL(url, loc)` - where a protocol the JVM does not
            // know (java.net.URL: a leading letter, then letters, digits, '+', '-' or '.', before a ':' and any '/') throws
            let javaProtocols: Set<String> = ["http", "https", "ftp", "file", "jar", "mailto", "jrt"]
            var hasProtocol = false
            if let colon = loc.firstIndex(of: ":"), !loc[..<colon].contains("/"), let first = loc.first, first.isASCII, first.isLetter,
               loc[..<colon].allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "+-.".contains($0)) }) {
                let proto = loc[..<colon].lowercased()
                if !javaProtocols.contains(proto) { throw UnknownProtocol(code: code, message: "unknown protocol: \(proto)") }
                hasProtocol = true
            }
            let target: URL
            if hasProtocol, let abs = URL(string: loc), let scheme = abs.scheme?.lowercased(), javaProtocols.contains(scheme) {
                guard scheme == from.scheme?.lowercased() else { return nil }
                target = abs
            } else {
                // a path with a ':' in it and no protocol ("127.0.0.1:18620") is a path for java.net.URL - Foundation would
                // read a scheme there
                let spec = !hasProtocol && loc.contains(":") && !"/?#".contains(loc.first ?? "/") ? "./" + loc : loc
                guard let rel = URL(string: spec, relativeTo: from)?.absoluteURL, rel.scheme?.lowercased() == from.scheme?.lowercased() else { return nil }
                target = rel
            }
            if code == 305 {
                // HTTP_USE_PROXY: `http = HttpClient.New(url, locUrl.getHost(), locUrl.getPort(), this)` - the same request,
                // its headers kept, sent to the Location's host and port
                var c = URLComponents(url: from, resolvingAgainstBaseURL: false)
                c?.host = target.host; c?.port = target.port
                guard let proxied = c?.url else { return nil }
                next.url = proxied
                return next
            }
            next.url = target
            func port(_ u: URL) -> Int { u.port ?? (u.scheme?.lowercased() == "https" ? 443 : u.scheme?.lowercased() == "http" ? 80 : -1) }
            if from.host?.lowercased() != target.host?.lowercased() || port(from) != port(target) {
                next.setValue(nil, forHTTPHeaderField: "Authorization")
            }
        case .ktor:
            guard [301, 302, 303, 307, 308].contains(code), ["GET", "HEAD"].contains(origin.httpMethod ?? "GET") else { return nil }
            guard let target = location.map({ URL(string: $0, relativeTo: from)?.absoluteURL }) ?? from else { return nil }
            func secure(_ u: URL?) -> Bool { ["https", "wss"].contains(u?.scheme?.lowercased() ?? "") }
            if secure(origin.url) && !secure(target) { return nil }
            next.url = target
            func authority(_ u: URL?) -> String { "\(u?.user.map { $0 + "@" } ?? "")\(u?.host ?? "")\(u?.port.map { ":\($0)" } ?? "")" }
            if authority(origin.url) != authority(target) { next.setValue(nil, forHTTPHeaderField: "Authorization") }
        }
        return next
    }
    /// `rateLimited`: ours only - the server refused the request for coming too soon (sendAuthRequest), with the seconds to wait
    enum AuthStatus: Equatable { case verified, unregistered, unauthorized, unknown, rateLimited(seconds: Int) }
    private static func authURL() -> URL? { URL(string: serverURL + "/auth") }   // UncivServerFileStorage: `"$serverUrl/auth"`, a trailing '/' kept

    /// Departure (MIRROR "/auth is paced"): uncivserver.xyz's Cloudflare rule "Auth 1 request per 10 seconds" (URI /auth)
    /// answers a second /auth request within 10 s with a 429 and Cloudflare's "error code: 1015" HTML page, and Options'
    /// password flow sends up to three in a row (the tab's checkAuthStatus, Set password's PUT, an AuthPopup's GET).
    /// Unciv sends them as they come (UncivServerFileStorage's three /auth calls), so its PUT fails there and the
    /// popup says "Failed to set password!". Ours sends no /auth request to a server less than `interval` + `margin` after the
    /// last one it sent there: a request that comes sooner waits for its turn (a booking, so requests made at once go one
    /// after another), and a refusal books the server for the seconds it asked for.
    actor AuthRequestPacer {
        static let shared = AuthRequestPacer()
        static let interval: TimeInterval = 10
        /// sent this much after the 10 s, so a request's arrival never falls inside the previous one's window
        static let margin: TimeInterval = 0.5
        private var next: [String: Date] = [:]
        /// Waits until this server may be sent the next /auth request, and books the one after it; the seconds waited
        func reserve(_ server: String, now: Date = Date()) async -> TimeInterval {
            let at = max(now, next[server] ?? now)
            next[server] = at.addingTimeInterval(Self.interval + Self.margin)
            let wait = at.timeIntervalSince(now)
            if wait > 0 { try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000)) }
            return wait
        }
        /// A refusal for coming too soon: nothing goes to the server before `seconds` have passed
        func refused(_ server: String, seconds: Int) {
            next[server] = max(next[server] ?? Date(), Date().addingTimeInterval(TimeInterval(seconds)))
        }
    }
    /// The server key the pacer books /auth requests under: scheme, host and port of the /auth address
    fileprivate static func pacerKey(_ url: URL) -> String { "\(url.scheme ?? "")://\(url.host ?? "")\(url.port.map { ":\($0)" } ?? "")" }
    /// The seconds a refusal for coming too soon asks to wait - a 429 (Cloudflare's rate limiting answers 429 with its "error
    /// code: 1015" page) or that page under another status - else nil: Retry-After when it holds whole seconds, else the
    /// rule's 10 s
    static func rateLimitSeconds(code: Int, body: Data, retryAfter: String?) -> Int? {
        let limited = code == 429 || (code >= 400 && String(decoding: body.prefix(4096), as: UTF8.self).range(of: "error code: 1015", options: .caseInsensitive) != nil)
        guard limited else { return nil }
        if let s = retryAfter.flatMap({ Int($0.trimmingCharacters(in: .whitespaces)) }), s > 0 { return s }
        return Int(AuthRequestPacer.interval)
    }
    /// One /auth request (checkAuthStatus, setPassword, authenticate), paced by AuthRequestPacer; a refusal for coming too
    /// soon is MPError.rateLimited, which shows a readable message in place of Cloudflare's HTML page
    private static func sendAuthRequest(_ req: URLRequest) async throws -> (Data, Int) {
        guard let url = req.url else { throw MPError.noServer }
        let key = pacerKey(url)
        let waited = await AuthRequestPacer.shared.reserve(key)
        let (body, resp): (Data, URLResponse)
        // one request, a 401 challenge returned as it is (send); a redirect to an unknown protocol is `Exception(result)`
        // for authenticate and setPassword, UNKNOWN for checkAuthStatus (its code is no 200, 204 or 401)
        do { (body, resp) = try await send(req, redirects: .httpURLConnection) }
        catch let e as UnknownProtocol { throw MPError.failed(e.message) }
        let answer = resp as? HTTPURLResponse
        let code = answer?.statusCode ?? 0
        httpTrace?("AUTH \(req.httpMethod ?? "GET") \(url.absoluteString) \(code) waited=\(String(format: "%.1f", waited))s at=\(String(format: "%.1f", Date().timeIntervalSince1970.truncatingRemainder(dividingBy: 1000)))")
        if let s = rateLimitSeconds(code: code, body: body, retryAfter: answer?.value(forHTTPHeaderField: "Retry-After")) {
            await AuthRequestPacer.shared.refused(key, seconds: s)
            throw MPError.rateLimited(seconds: s)
        }
        return (body, code)
    }
    /// Unciv UncivServerFileStorage.checkAuthStatus: GET /auth → 200 verified, 204 unregistered, 401 unauthorized.
    static func checkAuthStatus() async -> AuthStatus {
        guard let url = authURL() else { return .unknown }
        var req = URLRequest(url: url); req.timeoutInterval = 30   // UncivServerFileStorage.timeout (SimpleHttp connectTimeout)
        req.setValue("text/plain", forHTTPHeaderField: "Content-Type")   // SimpleHttp.sendRequest sets it on every request
        req.setValue(authHeader, forHTTPHeaderField: "Authorization")
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        let code: Int
        do { code = try await sendAuthRequest(req).1 }
        catch MPError.rateLimited(let s) { return .rateLimited(seconds: s) }
        catch { return .unknown }
        switch code { case 200: return .verified; case 204: return .unregistered; case 401: return .unauthorized; default: return .unknown }
    }
    /// Unciv MultiplayerServer.setPassword: false on a server without authentication (featureSet.authVersion == 0);
    /// otherwise UncivServerFileStorage.setPassword - PUT /auth with the new password as body, authenticated with the
    /// old one, a 401 being MultiplayerAuthException - and the new password is stored for the server.
    @discardableResult
    static func setPassword(_ newPassword: String) async throws -> Bool {
        guard await ServerFeatures.shared.featureSet.authVersion > 0 else { return false }
        guard let url = authURL() else { throw MPError.noServer }
        var req = URLRequest(url: url); req.httpMethod = "PUT"; req.timeoutInterval = 30   // UncivServerFileStorage.timeout
        req.setValue("text/plain", forHTTPHeaderField: "Content-Type")   // SimpleHttp.sendRequest sets it on every request
        req.setValue(authHeader, forHTTPHeaderField: "Authorization")
        req.httpBody = Data(newPassword.utf8)
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        let (body, code) = try await sendAuthRequest(req)
        // UncivServerFileStorage.setPassword: 401 MultiplayerAuthException, any other failure `Exception(result)`
        guard code < 400 else { throw code == 401 ? MPError.auth : MPError.failed(String(decoding: body, as: UTF8.self)) }
        await MainActor.run { setCurrentServerPassword(newPassword) }
        return true
    }
    /// Unciv MultiplayerServer.authenticate (MultiplayerServer.kt:94-104): a server without authentication
    /// (featureSet.authVersion == 0) lets anyone in; otherwise GET /auth with `password ?: getCurrentServerPassword() ?: ""` -
    /// 401 is MultiplayerAuthException ("Authentication failed") - and only a password that was given (AuthPopup's
    /// Authenticate) is stored for the server when it works. Options' "Check connection" passes none (`authenticate(null)`,
    /// MultiplayerTab.kt:241): ours passed the stored one, which stored "" for a server that had none.
    static func authenticate(password newPassword: String?) async throws -> Bool {
        if await ServerFeatures.shared.featureSet.authVersion == 0 { return true }
        guard let url = authURL() else { throw MPError.noServer }
        var req = URLRequest(url: url); req.timeoutInterval = 30   // UncivServerFileStorage.timeout (SimpleHttp connectTimeout)
        req.setValue("text/plain", forHTTPHeaderField: "Content-Type")   // SimpleHttp.sendRequest sets it on every request
        req.setValue(authHeader(password: newPassword ?? password), forHTTPHeaderField: "Authorization")
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        let (body, code) = try await sendAuthRequest(req)
        // UncivServerFileStorage.authenticate: 401 MultiplayerAuthException, any other failure `Exception(result)`
        guard code < 400 else { throw code == 401 ? MPError.auth : MPError.failed(String(decoding: body, as: UTF8.self)) }
        if let newPassword { await MainActor.run { setCurrentServerPassword(newPassword) } }
        return true
    }
    static func remember(_ gameId: String) { var g = knownGames; if !g.contains(gameId) { g.append(gameId); knownGames = g } }
    static func forget(_ gameId: String) {
        knownGames = knownGames.filter { $0 != gameId }
        var f = previewFiles; f[gameId] = nil; previewFiles = f   // MultiplayerFiles.deleteGame: the preview file goes too
    }

    /// What a refusal for coming too soon reads: Unciv's own words for a storage's rate limit, FileStorageRateLimitReached's
    /// "Server limit reached! Please wait for [time] seconds" (MultiplayerTab.kt:299; translated in Unciv's files, the number as
    /// tr() writes it)
    static func rateLimitMessage(seconds: Int) -> String { L("Server limit reached! Please wait for [\(seconds)] seconds") }

    /// Unciv's MultiplayerGames/<name> preview file, as far as the list reads it from disk: when it was last written
    /// (`fileHandle.lastModified()`) and the turn and current player of the preview it holds (what update() compares the
    /// download with). Unciv writes it in Multiplayer.addGame/createGame (MultiplayerFiles.addGame), setNewPreview (an
    /// update that changed the turn or current player, and updatePreview), MultiplayerFiles.changeGameName (the preview
    /// saved under the new name) and the Android turn checker's doWork ("Save game so MultiplayerScreen gets updated");
    /// an update that changed nothing leaves it be. `server`: the preview's gameParameters.multiplayerServerUrl, which
    /// MultiplayerGamePreview.update asks when the preview comes from the file (`curPreview = preview ?: loadPreviewFromFile()`,
    /// MultiplayerGamePreview.kt:117-118) - ours asked the current server for a game read from the file.
    struct PreviewFile { var modified: Date; var uncivTurns: Int; var currentPlayer: String; var server: String? = nil }
    private static var previewFiles: [String: [String: Any]] {
        get { (UserDefaults.standard.dictionary(forKey: "epochs.mpPreviewFiles") as? [String: [String: Any]]) ?? [:] }
        set { SettingsStore.set(newValue, forKey: "epochs.mpPreviewFiles") }
    }
    static func previewFile(_ gameId: String) -> PreviewFile? {
        guard let d = previewFiles[gameId], let t = d["t"] as? Double else { return nil }
        return PreviewFile(modified: Date(timeIntervalSince1970: t), uncivTurns: (d["turns"] as? Int) ?? 0, currentPlayer: (d["cp"] as? String) ?? "",
                           server: d["srv"] as? String)
    }
    /// Unciv UncivFiles.saveMultiplayerGamePreview: the preview written, its file's time now
    static func savePreviewFile(_ gameId: String, _ preview: GamePreview, at date: Date = Date()) {
        var d: [String: Any] = ["t": date.timeIntervalSince1970, "turns": preview.uncivTurns, "cp": preview.currentPlayer]
        if let server = preview.multiplayerServerUrl { d["srv"] = server }
        var f = previewFiles; f[gameId] = d; previewFiles = f
    }
    /// MultiplayerFiles.changeGameName: the same preview written again under the new name - a new file, written now
    static func touchPreviewFile(_ gameId: String) {
        guard var d = previewFiles[gameId] else { return }
        d["t"] = Date().timeIntervalSince1970
        var f = previewFiles; f[gameId] = d; previewFiles = f
    }
    /// Unciv Multiplayer.requestUpdate: "Any games that haven't been updated in 2 weeks (!) are inactive, don't waste
    /// your time" - `Duration.between(game.fileHandle.lastModified(), now).isLargerThan(Duration.ofDays(14))`. (A game
    /// listed before Epochs kept the file's time has none and is updated, which writes it.)
    static func isInactive(_ gameId: String, now: Date = Date()) -> Bool {
        guard let f = previewFile(gameId) else { return false }
        return now.timeIntervalSince(f.modified) > 14 * 24 * 3600
    }

    enum MPError: LocalizedError {
        /// `auth`: Unciv MultiplayerAuthException, what UncivServer's 401 becomes; `notFound`: MultiplayerFileNotFoundException,
        /// its 404 on a load; `failed`: any other failure, as the Exception UncivServerFileStorage throws - "$code $result" on a
        /// save, the server's answer alone on a load; `rateLimited`: ours only, an /auth or /files request refused for coming
        /// too soon (sendAuthRequest, FileRateLimit) - Unciv's FileStorageRateLimitReached message (MultiplayerTab.kt:299)
        case noServer, failed(String), badData, auth, notFound, rateLimited(seconds: Int)
        var errorDescription: String? {
            switch self {
            case .rateLimited(let s): return Multiplayer.rateLimitMessage(seconds: s)
            case .noServer: return "No server address set."
            case .failed(let m): return m
            case .badData: return "Unreadable game data."
            case .auth: return L("Authentication failed")
            case .notFound: return L("File could not be found on the multiplayer server")
            }
        }
    }
    /// Unciv UncivGame.loadGame's UncivShowableException for a player who holds no seat in a game that allows no spectators.
    struct NotAllowedToSpectate: LocalizedError { var errorDescription: String? { L("You are not allowed to spectate!") } }
    /// Unciv UncivGame.loadGame: `isOnlineMultiplayer && anyoneCanSpectate == false && civilizations.none { it.playerId == userId }`
    /// throws "You are not allowed to spectate!" - checked on every load of an online game.
    static func checkSpectate(_ state: GameState) throws {
        if state.settings.isOnline && !state.settings.anyoneCanSpectate && !state.civs.contains(where: { $0.playerUserId == userId }) { throw NotAllowedToSpectate() }
    }

    private static func fileURL(_ gameId: String, server: String? = nil) throws -> URL {
        let base = (server ?? serverURL).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !base.isEmpty, let url = URL(string: base + "/files/\(gameId)") else { throw MPError.noServer }   // UncivServerFileStorage.fileUrl: `$serverUrl/files/$fileName`, a trailing '/' kept
        return url
    }

    /// Unciv NewGameScreen.checkConnectionToMultiplayerServer (NewGameScreen.kt:286-298): `URI(server).toURL()
    /// .openConnection()` with a 3 s connect timeout and `connect()` - the server's own address, not /isalive, and only
    /// the connection counts: HttpURLConnection.connect() opens the TCP connection to the host and port (80 or 443 when
    /// the address names none) and, for https, makes the TLS handshake (HttpsClient.afterConnect), but sends no request.
    /// Ours sent a HEAD request to that address (URLSession cannot connect without one) and wanted an HTTP answer within
    /// 3 s - a request on every start of an online game, a redirect followed, and a server that takes connections but is
    /// slow to answer refused. Now Network.framework's NWConnection makes the same connection and nothing more: TCP within
    /// 3 s (`connectionTimeout`), then the TLS handshake for https. `ready` is true; a failure, or a connection that has to
    /// wait (refused, unreachable), is false. HttpURLConnection sets no read timeout, so its TLS handshake may take as
    /// long as it takes; ours gives it 30 s more (`readyDeadline`), as no screen of ours waits for good.
    static let readyDeadline: TimeInterval = 33
    static func isAlive(server: String? = nil) async -> Bool {
        guard case .stored = JavaNetURL.check(server ?? serverURL), let base = URL(string: server ?? serverURL),
              let scheme = base.scheme, let host = base.host, !host.isEmpty else { return false }
        let tls = scheme == "https"
        guard let port = NWEndpoint.Port(rawValue: UInt16(clamping: base.port ?? (tls ? 443 : 80))) else { return false }
        let tcp = NWProtocolTCP.Options()
        tcp.connectionTimeout = 3   // con.connectTimeout = 3000
        let params = tls ? NWParameters(tls: NWProtocolTLS.Options(), tcp: tcp) : NWParameters(tls: nil, tcp: tcp)
        let connection = NWConnection(host: NWEndpoint.Host(host.hasPrefix("[") ? String(host.dropFirst().dropLast()) : host), port: port, using: params)
        final class Once: @unchecked Sendable {
            private let lock = NSLock(); private var done = false
            func take() -> Bool { lock.lock(); defer { lock.unlock() }; if done { return false }; done = true; return true }
        }
        let once = Once()
        let queue = DispatchQueue(label: "Multiplayer.isAlive")
        return await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
            let finish: @Sendable (Bool) -> Void = { ok in guard once.take() else { return }; connection.cancel(); c.resume(returning: ok) }
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready: finish(true)
                case .failed, .waiting, .cancelled: finish(false)
                default: break
                }
            }
            connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + readyDeadline) { finish(false) }
        }
    }
    /// Unciv UncivKtor.client (UncivKtor.kt:12-17), the client MultiplayerServer.checkServerStatus asks /isalive with: Ktor's
    /// CIO engine, redirects followed, and HttpRequestRetry with `maxRetries = 3` and `retryOnException()` over the
    /// configuration's own `retryOnExceptionOrServerErrors(3)` and `exponentialDelay()` (HttpRequestRetryConfig.<init>,
    /// Ktor 3.2.3, read from its bytecode). So the request goes again, up to three times, after an answer of 500-599 or a
    /// failure that is neither a timeout (`retryOnTimeout = false`) nor a cancellation; the n-th time after
    /// min(2^(n-1) s, 60 s) plus a random 0-999 ms, or the answer's Retry-After seconds when longer
    /// (`respectRetryAfterHeader`). The last failure is thrown, the last 5xx answer returned. The request's 15 s is CIO's
    /// `requestTimeout` (CIOEngineConfig); CIO's 5 s `connectTimeout` has no URLSession counterpart - URLSession's
    /// timeout covers the connection too - so a server that never answers the connection is given up on after 15 s, not 5.
    /// Ours asked /isalive once, within 8 s.
    private static func ktorGet(_ req: URLRequest, trace: String) async throws -> (Data, URLResponse) {
        var retryCount = 0
        // HttpSend's sentCount, which a retry does not reset: a redirect loop's SendCountExceedException is retried (it is
        // no timeout) and throws again at once, after each retry's delay (measured: 20 requests, thrown after ~10 s)
        var sent = 0
        while true {
            var retryAfterMs: Int64 = 0
            do {
                let (data, resp) = try await send(req, redirects: .ktor, sent: &sent)
                let answer = resp as? HTTPURLResponse
                let code = answer?.statusCode ?? 0
                httpTrace?("GET \(trace) \(req.url?.absoluteString ?? "") \(code) try=\(retryCount)")
                guard retryCount < 3, (500..<600).contains(code) else { return (data, resp) }
                // `Retry-After` read as whole seconds (`toLongOrNull() * 1000`, wrapping as a Long does)
                if let s = answer?.value(forHTTPHeaderField: "Retry-After").flatMap({ Int64($0) }) { retryAfterMs = s.multipliedReportingOverflow(by: 1000).partialValue }
            } catch {
                let urlCode = (error as? URLError)?.code
                httpTrace?("GET \(trace) \(req.url?.absoluteString ?? "") error=\(urlCode?.rawValue ?? 0) try=\(retryCount)")
                // isTimeoutException (HttpRequestTimeoutException, ConnectTimeoutException, SocketTimeoutException) and a
                // CancellationException are not retried
                guard retryCount < 3, urlCode != .timedOut, urlCode != .cancelled, !(error is CancellationError) else { throw error }
            }
            retryCount += 1
            let delayMs = max(min(Int64(pow(2.0, Double(retryCount - 1)) * 1000), 60_000) + Int64.random(in: 0..<1000), retryAfterMs)
            let ns = UInt64(delayMs).multipliedReportingOverflow(by: 1_000_000)
            try await Task.sleep(nanoseconds: ns.overflow ? .max : ns.partialValue)
        }
    }
    /// Unciv MultiplayerServer.checkServerStatus (at launch, UncivGame.kt, and from Options' "Check connection"):
    /// GET /isalive, and a 2xx answer's body is the server's feature set - one that is not a feature set reads as
    /// ServerFeatureSet() ("The server does not support server feature set - not an error!").
    /// Then "one time optimization that ensures that we are not following redirects every time" (MultiplayerServer.kt:72-82):
    /// while the server asked is still the one in the settings, the settings take the address the answer finally came
    /// from - `resp.request.url` after Ktor's followRedirects - less "/isalive" (GameSettingsMultiplayer.setServer). Ours
    /// kept the address it was given, so every request went through the redirect again. An answer from the address asked
    /// leaves it as it is (Unciv writes back the same text).
    /// A request that fails - refused, timed out, a name that does not resolve, an address no request can be made of - is
    /// thrown, not answered `false` (MultiplayerServer.kt:58-61: `UncivKtor.client.get` throws, and only an answer that is
    /// not a 2xx is `false`); the callers tell them apart: Options' "Check connection" opens AuthPopup on a throw
    /// (MultiplayerTab.kt:234-255, `action(false, false)`) and says "Failed!" on `false`, and the launch logs it
    /// (UncivGame.kt:125-131). Ours took every failure for `false`, so a dead server said "Failed!" at once.
    @discardableResult
    static func checkServerStatus() async throws -> Bool {
        let server = serverURL
        guard let base = URL(string: server + "/isalive") else { throw MPError.noServer }   // `"$server$isAliveSuffix"`, a trailing '/' kept
        var req = URLRequest(url: base); req.timeoutInterval = 15
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        let (data, resp) = try await ktorGet(req, trace: "isalive")
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { return false }
        let features = (try? JSONDecoder().decode(ServerFeatureSet.self, from: data)) ?? ServerFeatureSet()
        await ServerFeatures.shared.set(features)
        if let final = http.url, final != base {
            var redirected = final.absoluteString
            if redirected.hasSuffix("/isalive") { redirected.removeLast("/isalive".count) }
            await MainActor.run { if serverURL == server { setServer(redirected) } }
        }
        return true
    }

    /// Unciv SimpleHttp.sendRequest as UncivServerFileStorage calls it: the user agent, `Content-Type: text/plain`, the
    /// Authorization header, a body only when there is one, and its 30 s timeout. Its `success` is an answer below 400 -
    /// HttpURLConnection.getInputStream throws only from 400 on - so a redirect it does not follow (to another protocol)
    /// is a success with that answer's body, as for /auth's and /files' callers here (`code < 400`).
    private static func storageRequest(_ fileName: String, method: String, body: String? = nil, server: String? = nil) throws -> URLRequest {
        var req = URLRequest(url: try fileURL(fileName, server: server))
        req.httpMethod = method
        req.timeoutInterval = 30
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")   // UncivGame.getUserAgent
        req.setValue("text/plain", forHTTPHeaderField: "Content-Type")
        req.setValue(authHeader, forHTTPHeaderField: "Authorization")
        if let body, !body.isEmpty { req.httpBody = Data(body.utf8) }
        return req
    }
    /// Measurement only (MultiplayerSelfTest): each file request's method, name and HTTP status, never set in a game
    nonisolated(unsafe) static var httpTrace: ((String) -> Void)? = nil
    /// Departure (MIRROR "/files answers a rate limit in words"): a /files request (a game or its preview, GET or PUT) the
    /// server refuses for coming too soon - a 429, Cloudflare's rate limiting with its "error code: 1015" page, or that page
    /// under another status (rateLimitSeconds) - is Unciv's FileStorageRateLimitReached ("Server limit reached! Please wait
    /// for [time] seconds", FileStorage.kt:8) here, never the HTML page that UncivServerFileStorage's `Exception(result)`
    /// carries in Unciv; and, as Unciv's DropBox does with its own limit (`if (remainingRateLimitSeconds > 0) throw
    /// FileStorageRateLimitReached(remainingRateLimitSeconds)`, DropBox.kt:24-25, 129-139), nothing more goes to that
    /// server's /files before those seconds have passed - each request meanwhile is refused with the seconds left.
    actor FileRateLimit {
        static let shared = FileRateLimit()
        private var until: [String: Date] = [:]
        /// A request to a server still within its limit: MPError.rateLimited with the whole seconds left
        func check(_ req: URLRequest, now: Date = Date()) throws {
            guard let url = req.url, let u = until[Multiplayer.pacerKey(url)], u > now else { return }
            throw MPError.rateLimited(seconds: max(1, Int(u.timeIntervalSince(now).rounded(.up))))
        }
        /// The server's answer: a refusal for coming too soon holds the server for its seconds and is MPError.rateLimited
        func answer(_ req: URLRequest, _ resp: URLResponse, _ body: Data) throws {
            guard let url = req.url else { return }
            let http = resp as? HTTPURLResponse
            guard let s = Multiplayer.rateLimitSeconds(code: http?.statusCode ?? 0, body: body, retryAfter: http?.value(forHTTPHeaderField: "Retry-After")) else { return }
            until[Multiplayer.pacerKey(url)] = Date().addingTimeInterval(TimeInterval(s))
            throw MPError.rateLimited(seconds: s)
        }
    }

    /// Unciv UncivServerFileStorage.saveFileData: PUT /files/<fileName>; a 401 is MultiplayerAuthException, any other failure
    /// `Exception("$code $result")` - a refusal for coming too soon FileRateLimit's message.
    static func saveFileData(_ fileName: String, _ data: String) async throws {
        let req = try storageRequest(fileName, method: "PUT", body: data)
        try await FileRateLimit.shared.check(req)
        let (body, resp): (Data, URLResponse)
        do { (body, resp) = try await send(req, redirects: .httpURLConnection) }
        catch let e as UnknownProtocol { throw MPError.failed("\(e.code) \(e.message)") }
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        httpTrace?("PUT \(fileName) \(code) bytes=\(data.utf8.count)")
        try await FileRateLimit.shared.answer(req, resp, body)
        guard code < 400 else {
            if code == 401 { throw MPError.auth }
            throw MPError.failed("\(code) \(String(decoding: body, as: UTF8.self))")
        }
    }
    /// Unciv UncivServerFileStorage.loadFileData: GET /files/<fileName>; a 404 is MultiplayerFileNotFoundException, any other
    /// failure `Exception(result)` - a refusal for coming too soon FileRateLimit's message.
    static func loadFileData(_ fileName: String, server: String? = nil) async throws -> String {
        let req = try storageRequest(fileName, method: "GET", server: server)
        try await FileRateLimit.shared.check(req)
        let (body, resp): (Data, URLResponse)
        do { (body, resp) = try await send(req, redirects: .httpURLConnection) }
        catch let e as UnknownProtocol { throw MPError.failed(e.message) }
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        httpTrace?("GET \(fileName) \(code) bytes=\(body.count)")
        try await FileRateLimit.shared.answer(req, resp, body)
        let text = String(decoding: body, as: UTF8.self)
        guard code < 400 else {
            if code == 404 { throw MPError.notFound }
            throw MPError.failed(text)
        }
        return text
    }

    /// Unciv MultiplayerServer.uploadGame(gameInfo, withPreview): the game as UncivFiles.gameInfoToString(gameInfo, forceZip =
    /// true, updateChecksum = true) - Unciv's own save format, base64 of gzip - to /files/<gameId>, then its preview to
    /// /files/<gameId>_Preview: after the game, "because otherwise the following race condition will happen" - a player who
    /// sees the new preview would download the old game. Ours put the game as Epochs' own JSON and no preview at all, so no
    /// Unciv client could add, preview or open a game we had uploaded, nor we one of theirs.
    static func uploadGame(_ state: GameState, withPreview: Bool) async throws {
        guard let gameId = state.settings.gameId else { throw MPError.badData }
        let strings = UncivSave.gameAndPreviewStrings(state, forceZip: true, updateChecksum: true)
        try await saveFileData(gameId, strings.game)
        if withPreview { try await saveFileData("\(gameId)_Preview", strings.preview) }   // tryUploadGamePreview
    }
    /// Unciv Multiplayer.updateGame / createGame: `multiplayerServer.uploadGame(gameInfo, withPreview = true)`.
    static func upload(_ state: GameState) async throws { try await uploadGame(state, withPreview: true) }

    /// Unciv MultiplayerServer.tryDownloadGame: `UncivFiles.gameInfoFromString` - zipped or plain, ending in setTransients - and
    /// `gameParameters.multiplayerServerUrl` set to the server it came from. Ours is SaveManager.load, which reads the Unciv
    /// save as a local load does (the missing-mods check and the save's own ruleset, the HashSet orders, the version
    /// check, removeMissingModReferences, updateCivilizationState) - and still reads a game an older Epochs uploaded as its own JSON.
    /// Only the fetch leaves the main thread: the load activates the shared ruleset and sets the map globals, which the
    /// world screen reads as it draws (Unciv's load builds the game's own ruleset, on its download thread).
    @MainActor
    static func download(_ gameId: String) async throws -> GameState {
        let text = try await loadFileData(gameId)
        let state: GameState
        do { state = try SaveManager.load(data: Data(text.utf8)) }
        catch let e as SaveManager.MissingMods { throw e }
        catch let e as UncivSave.IncompatibleVersion { throw e }
        catch let e as SaveManager.MissingNation { throw e }   // UncivShowableException too: its own message
        catch let e as SaveManager.MissingSpeed { throw e }    // Unciv 5.0.4 (06a995e77): an online save whose speed is missing locally
        catch { throw MPError.badData }
        state.settings.multiplayerServerUrl = serverURL
        return state
    }
    /// Unciv MultiplayerServer.tryDownloadGamePreview: /files/<gameId>_Preview through UncivFiles.gameInfoPreviewFromString
    /// (FileConversions.unzip, then migrateCivID) - no ruleset is activated and no game is built, so refreshing the list never
    /// touches the game being played.
    /// `server`: MultiplayerGamePreview.update asks `MultiplayerServer(curPreview.gameParameters.multiplayerServerUrl)` - the
    /// server the listed game came from, the current one when it has none.
    static func downloadPreview(_ gameId: String, server: String? = nil) async throws -> GamePreview {
        let text = try await loadFileData("\(gameId)_Preview", server: server)
        guard let json = UncivSave.unzipOnly(text), let preview = GamePreview(uncivJSON: json) else { throw MPError.badData }
        return preview
    }

    /// Unciv Multiplayer.createGame: the new game is uploaded and added to the list - nothing else. Every human seat
    /// already carries the player ID the player picker gave it (GameStarter copies it into playerUserId); ours gave
    /// the first human seat the creator's ID over whatever the picker had put there.
    static func create(settings: GameSettings) async throws -> GameState {
        let (state, gameId) = try await newOnlineGame(settings)
        try await upload(state)
        remember(gameId)
        savePreviewFile(gameId, GamePreview(state))   // MultiplayerFiles.addGame(newGame): `files.saveMultiplayerGamePreview(preview, ...)`
        return state
    }
    /// The game itself is started on the main thread, as our offline Start game starts it (NewGameScreen.startNewGame):
    /// GameStarter activates the shared ruleset and sets the map globals, which the new game screen reads as it draws.
    /// (Unciv starts both on `runOnNonDaemonThreadPool("NewGame")`, its ruleset the new game's own; ours ran the online
    /// one on a thread of Swift's concurrency pool, writing those globals under the screen.) Only the upload leaves it.
    /// The start of a new online game threw before anything was uploaded
    struct GameStartFailure: Error, CustomStringConvertible { let description: String }
    @MainActor
    private static func newOnlineGame(_ settings: GameSettings) throws -> (GameState, String) {
        var s = settings
        s.isOnline = true
        // Unciv GameInfo.gameId = randomGameId(): `pseudoRandomUuid(SecureRandom()).toString()`, a whole lowercase UUID -
        // AddMultiplayerGameScreen refuses anything else, so ours (8 characters) could never be added on another device
        let gameId = UUID().uuidString.lowercased()
        s.gameId = gameId
        // Unciv NewGameScreen.startNewGame: GameStarter.startNewGame has its own try/catch before the upload's, so any
        // exception of it (StartingTilesError, the map generation's MapGenerationError) shows the map failure, never
        // "Could not upload game!"
        let state: GameState
        do { state = try GameState.newGame(settings: s) } catch { throw GameStartFailure(description: String(describing: error)) }
        // Epochs' display-only name, on the seat the creator actually holds (the waiting text shows it)
        if let i = state.civs.firstIndex(where: { $0.isPlayer && $0.playerUserId == userId }) { state.civs[i].playerName = userName }
        return (state, gameId)
    }

    /// Unciv Multiplayer.addGame: the game's preview is downloaded - "Game is so old that a preview could not be found",
    /// a MultiplayerFileNotFoundException, falls back to the whole game's `asPreview()` - and the game added to the list
    /// under its name; nothing is uploaded and no seat is touched. A player who holds no seat has added a game to watch
    /// (Unciv checks spectating only when the game is loaded).
    @MainActor
    static func join(gameId: String) async throws -> GamePreview {
        let preview: GamePreview
        do { preview = try await downloadPreview(gameId) }
        catch MPError.notFound { preview = GamePreview(try await download(gameId)) }
        remember(gameId)
        savePreviewFile(gameId, preview)   // MultiplayerFiles.addGame(preview, saveFileName)
        return preview
    }

    /// Unciv MultiplayerGame.durationInactive: how long the current player has been sitting on their turn.
    static func minutesInactive(_ state: GameState) -> Double { minutesInactive(since: state.currentTurnStartTime) }
    static func minutesInactive(_ preview: GamePreview) -> Double { minutesInactive(since: preview.currentTurnStartTime) }
    private static func minutesInactive(since start: Double) -> Double {
        guard start > 0 else { return 0 }
        return (Date().timeIntervalSince1970 * 1000 - start) / 60000
    }

    /// Unciv Multiplayer.hasLatestGameState: the same current player and the same turn.
    static func hasLatestGameState(_ state: GameState, _ preview: GamePreview) -> Bool {
        state.currentHuman.nation == preview.currentPlayer && state.uncivTurns == preview.uncivTurns
    }

    /// Unciv MultiplayerScreen.getOurCivNameOrPlayerId: our civ's name when we hold a seat that is not a spectator's,
    /// otherwise our player ID - who is named as having resigned or skipped someone.
    static func ourCivNameOrPlayerId(_ preview: GamePreview) -> String {
        if let ours = preview.civs.first(where: { $0.playerUserId == userId }), !ours.isSpectator { return ours.nation }
        return userId
    }

    /// Unciv Multiplayer.resignPlayer: the LATEST game is downloaded, and if its current player is no longer the one
    /// the list showed, nothing happens ("Game was out of sync with server - updated"). Otherwise the civ becomes an
    /// AI for good (playerType AI, playerId ""), a current player's turn is played on by GameInfo.nextTurn - which,
    /// the player now being an AI, skips the human end of turn and plays the civ itself as an AI this very turn before
    /// walking on to the next living human - every civ is told, and the game is uploaded.
    /// Ours only flipped the civ and uploaded: the resigning civ's turn was never played, and its leaving `humans`
    /// moved currentHumanIndex onto another human, who then played the same turn a second time.
    /// Returns the message to show ("" when it went through) and the game as it now stands (the caller's updatePreview).
    /// The server as ScenarioSelfTests.onlineThread stands in for it: resignPlayer and skipCurrentPlayerTurn take its game
    /// instead of downloading one (the download is the main thread's, which the self-test holds) and keep the game they
    /// would upload, and the game's part notes the thread it is played on and that thread's real stack size. Set only by
    /// the self-test, on the main thread, around its two calls.
    final class SelfTestServer: @unchecked Sendable {
        let game: GameState
        var uploaded: GameState? = nil
        var playedOnMain: Bool? = nil, playedStack = 0
        init(game: GameState) { self.game = game }
        func notePlay() { playedOnMain = Thread.isMainThread; playedStack = pthread_get_stacksize_np(pthread_self()) }
    }
    nonisolated(unsafe) static var selfTestServer: SelfTestServer? = nil

    static func resignPlayer(gameId: String, previewCurrentPlayer: String, playerCivName: String, responsibleCivNameOrPlayerId responsible: String) async throws -> (message: String, state: GameState) {
        // download to work with the latest game state
        let state: GameState
        if let server = selfTestServer { state = server.game } else { state = try await download(gameId) }
        if state.currentHuman.nation != previewCurrentPlayer {
            return ("Game was out of sync with server - updated", state)
        }
        guard state.civs.contains(where: { $0.nation == playerCivName }) else { throw MPError.badData }
        // Unciv runOnNonDaemonThreadPool("Resign"): the turn is played on a thread of its own (TurnThread)
        await TurnThread.run("Resign") { resignDownloaded(state, playerCivName: playerCivName, responsible: responsible) }
        if let server = selfTestServer { server.uploaded = state } else { try await upload(state) }
        return ("", state)
    }

    /// The game's part of resignPlayer, on the downloaded game: the civ becomes an AI, its turn is played on if it was
    /// the current player's, and every civ is told.
    static func resignDownloaded(_ state: GameState, playerCivName: String, responsible: String) {
        selfTestServer?.notePlay()
        guard let i = state.civs.firstIndex(where: { $0.nation == playerCivName }) else { return }
        let civId = state.civs[i].id
        let currentId = state.currentHumanId
        // Set civ info to AI
        state.civs[i].isPlayer = false
        state.civs[i].playerUserId = nil
        // Unciv 4.22.13 (#15835): resigning clears the turn time data
        state.civs[i].turnsPlayedAsHuman = 0
        state.civs[i].totalTurnTimeSeconds = 0
        // call next turn so turn gets simulated by AI
        if currentId == civId { state.nextTurnAfterResign(civId) }
        // (the current human stays current: our index into `humans` follows it past the civ that left the list)
        else { state.currentHumanIndex = state.humans.firstIndex { $0.id == currentId } ?? 0 }
        // Add notification so everyone knows what happened - for every civ, as AI players are skipped anyway
        let text = responsible == playerCivName || responsible.isEmpty
            ? "[\(playerCivName)] resigned and is now controlled by AI"
            : "[\(playerCivName)] was forcibly resigned by [\(responsible)] and is now controlled by AI"
        for c in state.civs { state.notify(c.id, text, category: .General, icons: [playerCivName]) }
    }

    /// Unciv Multiplayer.skipCurrentPlayerTurn: the latest game is downloaded (a failure is the message shown); if its
    /// current player differs from the list's the list is updated ("The game was out of sync with the server"), and
    /// if it is not the civ the button named nothing is skipped - "we always pass in the player name to ensure if the
    /// button was clicked twice we don't skip 2 turns". Then `NextTurnAutomation.automateCivMoves(playerCiv, false)` -
    /// no war, offers, policies, gold, spies or settlers for the absent player - and `gameInfo.nextTurn()`, which ends
    /// that civ's turn the way a human's ends (TurnManager.endTurn, then the walk to the next human); every civ is
    /// told, and the game is uploaded.
    /// Ours ran the civ's automation with trading and state changes on, checked nothing and told no one.
    /// Returns the message to show (nil when it went through) and the game as it now stands for the list, if any.
    static func skipCurrentPlayerTurn(gameId: String, previewCurrentPlayer: String, playerCivName: String, responsibleCivNameOrPlayerId responsible: String) async throws -> (message: String?, state: GameState?) {
        // download to work with the latest game state
        let state: GameState
        if let server = selfTestServer { state = server.game }
        else { do { state = try await download(gameId) } catch { return (error.localizedDescription, nil) } }
        if state.currentHuman.nation != previewCurrentPlayer {
            return ("The game was out of sync with the server", state)
        }
        if state.currentHuman.nation != playerCivName {
            return ("Could not skip turn - current player is [\(state.currentHuman.nation)], not [\(playerCivName)]", nil)
        }
        // Unciv runOnNonDaemonThreadPool("Skip turn"): the turn is played on a thread of its own (TurnThread)
        await TurnThread.run("Skip turn") { skipDownloaded(state, playerCivName: playerCivName, responsible: responsible) }
        if let server = selfTestServer { server.uploaded = state } else { try await upload(state) }
        return (nil, state)
    }

    /// The game's part of skipCurrentPlayerTurn, on the downloaded game whose current player is the one skipped.
    static func skipDownloaded(_ state: GameState, playerCivName: String, responsible: String) {
        selfTestServer?.notePlay()
        let civId = state.currentHumanId
        state.automateCivMoves(civId, tradeAndChangeState: false)
        state.endTurn()
        let text = responsible == playerCivName || responsible.isEmpty
            ? "[\(playerCivName)] skipped their own turn"
            : "[\(playerCivName)]'s turn was skipped by [\(responsible)]"
        for c in state.civs { state.notify(c.id, text, category: .General, icons: [playerCivName]) }
    }

    static func isMyTurn(_ state: GameState) -> Bool {
        guard state.settings.isOnline else { return true }
        return state.currentHuman.playerUserId == userId
    }
    /// Unciv GameInfoPreview.isUsersTurn: `getCivilization(currentPlayer).playerId == userId`.
    static func isMyTurn(_ preview: GamePreview) -> Bool { preview.currentHuman?.playerUserId == userId }
}

/// Where every setting the app writes goes (Multiplayer's, UserSettings, the tutorials' tasks and seen tips, the minimap,
/// key bindings, sound and music, moderation, the turn checker's bookkeeping, language, art sets): the app's own settings,
/// or - while a measurement run drives the online client (MultiplayerSelfTest.configure: --mp-client, --mp-ui-selftest,
/// --mp-deeplink-selftest) - the argument domain, in memory only. Such a run reads its server, user ID and password from
/// there, but Multiplayer.setServer (after a redirected /isalive, MultiplayerServer.kt:72-82), a password set or
/// authenticated, the games it creates, joins or renames, and GameStarter's lastGameSetup (GameStarter.kt:152-155, on
/// `create`) were written to the simulator's settings and stayed for every later launch - the local server's address among
/// them; and a run that opened the world screen still wrote the tutorials' tasks, the minimap and the rest past it. Now no
/// write of the app's own code reaches them while the run lasts, however it ends (a crash or `simctl terminate` too, which no
/// atexit survives). (Each write site calls SettingsStore.set; a direct UserDefaults.standard.set would bypass it.)
enum SettingsStore {
    nonisolated(unsafe) static var inMemory = false
    private static let lock = NSLock()
    /// `nil` removes the setting; in memory that is the run's own value going, the stored one showing again
    static func set(_ value: Any?, forKey key: String) {
        guard inMemory else { UserDefaults.standard.set(value, forKey: key); return }
        lock.lock(); defer { lock.unlock() }
        var d = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        d[key] = value
        UserDefaults.standard.setVolatileDomain(d, forName: UserDefaults.argumentDomain)
    }
}

/// Unciv ServerFeatureSet: what the server's `/isalive` body says it supports - all zeros for a server that says nothing.
struct ServerFeatureSet: Codable, Equatable {
    var authVersion = 0
    var chatVersion = 0
    init() {}
    /// libGDX Json.readValue for an Int field: a number is `asInt()` (a fraction cut off and held to the Int range, a long wrapped to 32 bits), a
    /// string is `Integer.valueOf`; anything else fails, and the caller then takes the empty set.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func int(_ key: CodingKeys) throws -> Int {
            guard c.contains(key), try !c.decodeNil(forKey: key) else { return 0 }
            if let i = try? c.decode(Int64.self, forKey: key) { return Int(Int32(truncatingIfNeeded: i)) }
            if let d = try? c.decode(Double.self, forKey: key) { return d.isNaN ? 0 : Int(max(Double(Int32.min), min(Double(Int32.max), d)).rounded(.towardZero)) }   // Java (int) of a double
            if let s = try? c.decode(String.self, forKey: key), let i = Int32(s) { return Int(i) }
            throw DecodingError.typeMismatch(Int.self, .init(codingPath: [key], debugDescription: "not an Int"))
        }
        authVersion = try int(.authVersion)
        chatVersion = try int(.chatVersion)
    }
}

/// Unciv MultiplayerServer.featureSet, observable: MultiplayerServer.setFeatureSet refreshes the chat button's visibility
/// (ChatButton.refreshVisibility) whenever the set changes.
@MainActor
final class ServerFeatures: ObservableObject {
    static let shared = ServerFeatures()
    @Published private(set) var featureSet = ServerFeatureSet()
    func set(_ value: ServerFeatureSet) { if featureSet != value { featureSet = value } }
}

/// Unciv GameInfoPreview (with CivilizationInfoPreview): what the multiplayer screens read of a game - the server's
/// <gameId>_Preview file (MultiplayerServer.tryDownloadGamePreview) or a game in hand (`gameInfo.asPreview()`).
struct GamePreview {
    struct Civ {
        var nation: String          // civName
        var civID: String
        var isPlayer: Bool          // playerType == Human
        var playerUserId: String? = nil
        var playerMinutesBeforeForceResign = 3 * 24 * 60   // Kotlin field defaults
        var totalTurnTimeSeconds = 0
        var turnsPlayedAsHuman = 0
        /// Unciv 4.22.11 CivilizationInfoPreview.isAlive: null in a preview written before it existed
        var isAlive: Bool? = nil
        var isSpectator: Bool { nation == "Spectator" }
    }
    var civs: [Civ]
    var difficulty: String
    var baseRuleset: String
    var mods: [String]
    var isOnline: Bool
    var multiplayerServerUrl: String?
    /// gameParameters.minutesUntilSkipTurn (MultiplayerScreen's "Skip turn of current player")
    var minutesUntilSkipTurn: Int
    /// Unciv GameInfoPreview.turns: zero-based
    var uncivTurns: Int
    var gameId: String
    /// Unciv GameInfoPreview.currentPlayer: the current player's civID
    var currentPlayer: String
    var currentTurnStartTime: Double

    /// The preview JSON Unciv writes (GameInfoPreview, libGDX leaving out what holds its default); migrateCivID gives a civ
    /// without a civID its name.
    init?(uncivJSON data: Data) {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        civs = (root["civilizations"] as? [[String: Any]] ?? []).map { c in
            let name = (c["civName"] as? String) ?? ""
            let id = (c["civID"] as? String) ?? ""
            let player = (c["playerId"] as? String) ?? ""
            return Civ(nation: name, civID: id.isEmpty ? name : id, isPlayer: (c["playerType"] as? String) == "Human",
                       playerUserId: player.isEmpty ? nil : player,
                       playerMinutesBeforeForceResign: (c["playerMinutesBeforeForceResign"] as? NSNumber)?.intValue ?? 3 * 24 * 60,
                       totalTurnTimeSeconds: (c["totalTurnTimeSeconds"] as? NSNumber)?.intValue ?? 0,
                       turnsPlayedAsHuman: (c["turnsPlayedAsHuman"] as? NSNumber)?.intValue ?? 0,
                       isAlive: c["isAlive"] as? Bool)
        }
        difficulty = (root["difficulty"] as? String) ?? "Chieftain"   // GameInfoPreview.difficulty's default
        let params = root["gameParameters"] as? [String: Any] ?? [:]
        baseRuleset = (params["baseRuleset"] as? String) ?? Ruleset.baseRulesetName
        mods = (params["mods"] as? [String]) ?? []
        isOnline = (params["isOnlineMultiplayer"] as? Bool) ?? false
        multiplayerServerUrl = params["multiplayerServerUrl"] as? String
        minutesUntilSkipTurn = (params["minutesUntilSkipTurn"] as? NSNumber)?.intValue ?? 60 * 24
        uncivTurns = (root["turns"] as? NSNumber)?.intValue ?? 0
        gameId = (root["gameId"] as? String) ?? ""
        currentPlayer = (root["currentPlayer"] as? String) ?? ""
        currentTurnStartTime = (root["currentTurnStartTime"] as? NSNumber)?.doubleValue ?? Date().timeIntervalSince1970 * 1000
    }
    /// Unciv GameInfo.asPreview(): the fields as the game's Unciv export writes them (UncivSave.exportJSON) - every civ the
    /// save holds, the turns counted from 0, the current human as currentPlayer.
    init(_ state: GameState) {
        civs = state.civs.filter { !$0.isSpectator || $0.isPlayer }.map { c in
            Civ(nation: c.nation, civID: c.nation, isPlayer: c.isPlayer, playerUserId: c.playerUserId,
                playerMinutesBeforeForceResign: c.playerMinutesBeforeForceResign, totalTurnTimeSeconds: c.totalTurnTimeSeconds,
                turnsPlayedAsHuman: c.turnsPlayedAsHuman, isAlive: c.isAlive)
        }
        difficulty = state.settings.difficulty
        baseRuleset = state.settings.baseRuleset
        mods = state.settings.mods
        isOnline = state.settings.isOnline
        multiplayerServerUrl = state.settings.multiplayerServerUrl
        minutesUntilSkipTurn = state.settings.minutesUntilSkipTurn
        uncivTurns = state.turn - 1
        gameId = state.settings.gameId ?? ""
        currentPlayer = state.currentHuman.nation
        currentTurnStartTime = state.currentTurnStartTime
    }
    var humans: [Civ] { civs.filter { $0.isPlayer } }
    /// Unciv GameInfoPreview.getCurrentPlayerCiv(): `getCivilization(currentPlayer)`
    var currentHuman: Civ? { civs.first { $0.civID == currentPlayer } }
}
