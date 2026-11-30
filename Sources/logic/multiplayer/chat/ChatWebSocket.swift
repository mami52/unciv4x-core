// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation

/// Unciv multiplayer chat (core/logic/multiplayer/chat/ChatWebSocket.kt + ChatStore.kt): a WebSocket to `<server>/chat`
/// authenticated with the same Basic header as the file API; JSON messages tagged by `type`: chat / join / leave,
/// responses chat / joinSuccess / error. One chat per game id, unread counts, exponential reconnect.
@MainActor
final class ChatStore: ObservableObject {
    static let shared = ChatStore()

    struct Message: Identifiable, Equatable {
        let id = UUID(); let civName: String; let message: String
        /// Unciv 4X's own (App Store Guideline 1.2): the text as it arrived, before ChatFilter, and when - for a report
        var original: String? = nil
        let time = Date()
    }
    final class Chat: ObservableObject, Identifiable {
        let gameId: String
        @Published var messages: [Message] = [Message(civName: "System", message: "Welcome to Chat!")]
        @Published var unreadCount = 0
        init(gameId: String) { self.gameId = gameId }
        var id: String { gameId }
    }

    /// Unciv ChatStore.gameIdToChat: keyed by the game id as a UUID (javaUUID's canonical text), in the order the chats
    /// were made (a LinkedHashMap) - `chatOrder`
    @Published private(set) var chats: [String: Chat] = [:]
    private var chatOrder: [String] = []
    @Published var globalMessages: [Message] = []
    @Published var hasGlobalMessage = false
    @Published private(set) var connected = false
    var openChatGameId: String? = nil           // the chat popup currently on screen
    /// Unciv `ChatStore.chatPopup?.addMessage(civName, message, suffix)`: the open popup's own line list, appended to in
    /// arrival order (a global message with the suffix "one time")
    var chatPopupAddMessage: ((Message, String?) -> Void)? = nil
    var currentGameId: String? = nil            // the online game on the world screen
    var currentPlayerCiv: String? = nil
    /// Unciv 4X's own (App Store Guideline 1.2): each online game's civs' user IDs, as the loaded game has them - who a
    /// message's civ is, for a report and a block (Moderation.userId)
    var civUserIds: [String: [String: String]] = [:]
    /// bumped by each ChatButton.triggerChatIndication (the world screen's chat button flashes on a change)
    @Published private(set) var indications = 0

    private var task: URLSessionWebSocketTask?
    private var handshake: ChatHandshakeDelegate?
    private var session: URLSession { URLSession.shared }
    private var reconnectAttempts = 0
    private var reconnectDelay: TimeInterval = 1
    private var wantsRunning = false
    /// the frames received since the handshake's 101 while the session settles (settleOpen); nil once it has
    private var opening: [URLSessionWebSocketTask.Message]? = nil
    private static let openSettle: TimeInterval = 0.25
    private var pingTimer: Timer?
    private static let maxReconnectAttempts = 100
    private static let maxReconnectDelay: TimeInterval = 64

    /// Unciv getChatByGameId(String): `getChatByGameId(UUID.fromString(gameId))` - "ABC..." and "abc..." are one chat.
    /// Unciv throws on an id that is no UUID; ours keys such an id as it is.
    func chat(for gameId: String) -> Chat {
        let key = Self.javaUUID(gameId) ?? gameId
        if let c = chats[key] { return c }
        let c = Chat(gameId: key); chats[key] = c; chatOrder.append(key)
        return c
    }
    /// Unciv ChatWebSocket.start: `ChatStore.getGameIds().union(onlineMultiplayer.games.mapNotNull { it.preview?.gameId })`
    /// - a LinkedHashSet: the chats in the order they were made, then the known games, each once
    var gameIds: [String] {
        var seen = Set<String>()
        return (chatOrder + Multiplayer.knownGames).filter { seen.insert($0).inserted }
    }

    /// Java UUID.fromString (JDK 17+ fromString1, which its 36-character fast path agrees with) as `UUID.toString()`: five
    /// '-'-separated fields, each Long.parseLong in base 16 (a sign allowed, at least one digit) masked to 32, 16, 16, 16 and
    /// 48 bits, at most 36 characters - so "1-2-3-4-5" is 00000001-0002-0003-0004-000000000005. nil where Java throws.
    static func javaUUID(_ name: String) -> String? {
        guard name.utf16.count <= 36 else { return nil }
        let parts = name.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 5 else { return nil }
        func parseLong(_ p: Substring) -> UInt64? {
            var digits = p[...], negative = false
            if let f = digits.first, f == "-" || f == "+" { negative = f == "-"; digits = digits.dropFirst() }
            guard !digits.isEmpty else { return nil }
            var v: Int64 = 0
            for ch in digits {
                guard let d = ch.hexDigitValue else { return nil }
                // Long.parseLong accumulates negatively, so Long.MIN_VALUE parses and Long.MAX_VALUE + 1 does not
                let (m, o1) = v.multipliedReportingOverflow(by: 16)
                let (n, o2) = m.subtractingReportingOverflow(Int64(d))
                guard !o1, !o2 else { return nil }
                v = n
            }
            if !negative { guard v != Int64.min else { return nil }; v = -v }
            return UInt64(bitPattern: v)
        }
        let widths = [8, 4, 4, 4, 12]
        var out: [String] = []
        for (p, w) in zip(parts, widths) {
            guard let v = parseLong(p) else { return nil }
            let masked = v & ((1 << UInt64(w * 4)) - 1)
            let hex = String(masked, radix: 16)
            out.append(String(repeating: "0", count: w - hex.count) + hex)
        }
        return out.joined(separator: "-")
    }

    // MARK: connection
    private func chatURL() -> URL? {
        var base = Multiplayer.serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !base.isEmpty else { return nil }
        if base.hasSuffix("/") { base.removeLast() }
        if base.hasPrefix("https://") { base = "wss://" + base.dropFirst(8) } else if base.hasPrefix("http://") { base = "ws://" + base.dropFirst(7) }
        return URL(string: base + "/chat")
    }

    func start() {
        wantsRunning = true
        guard task == nil, let url = chatURL() else { return }
        var req = URLRequest(url: url)
        // Unciv's chat client (HttpClient(CIO) with WebSockets, no HttpTimeout) waits for the handshake's answer as long as
        // the connection stays up: measured on the reference jar against a server that accepts and never answers, still
        // waiting after 330 s (CIO's 15 s requestTimeout does not reach a WebSocket request). URLRequest's default 60 s gave
        // up and restarted; ours now waits as long as URLSession.shared lets a task live (timeoutIntervalForResource, 7 days)
        req.timeoutInterval = 7 * 24 * 3600
        req.setValue(Multiplayer.authHeader, forHTTPHeaderField: "Authorization")
        req.setValue(Multiplayer.userAgent, forHTTPHeaderField: "User-Agent")   // Unciv ChatWebSocket.kt:173 getUserAgent
        let t = session.webSocketTask(with: req)
        // Unciv's Ktor client sends the handshake once and fails on a 401 ("Handshake exception, expected status code 101
        // but was 401"); URLSession would send it again after the WWW-Authenticate challenge (SingleAttemptAuthDelegate)
        let handshake = ChatHandshakeDelegate(onOpen: { [weak self, weak t] in
            // Unciv startSession (ChatWebSocket.kt:179-184): once `client.webSocketSession` has its session - the handshake
            // answered 101 - "Successfully connected to WebSocket server!" and resetExponentialBackoff(). Ours said so as the
            // request went out, before any answer, so a refused handshake read "Successfully connected" first; and only a
            // message received reset the backoff.
            guard let self, let t, self.task === t else { return }
            self.settleOpen(t)
        }, onComplete: { [weak self, weak t] error in
            // a handshake that failed (refused, timed out, answered other than 101): `client.webSocketSession` throws,
            // caught by startSession's `catch (e: Exception) { handleWebSocketThrowables(e) }`; later failures are the
            // receive loop's, which has restarted the socket by then
            guard let self, let t, self.task === t, let error else { return }
            self.handleError(self.sessionFailure(t, error))
        })
        t.delegate = handshake
        self.handshake = handshake
        task = t
        t.resume()
        pingTimer?.invalidate()
        pingTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            self?.task?.sendPing { err in if let err { Task { @MainActor in self?.handleError(err) } } }
        }
    }
    /// Unciv ChatWebSocket.stop (ChatWebSocket.kt:218-225): "Stops the socket and clears all type of chat from [ChatStore]" -
    /// `ChatStore.clear()`. Ours kept the chats, so an online game's messages were still there after an offline game
    /// (whose ChatButton.refreshVisibility stops the socket) had been opened.
    func stop() {
        wantsRunning = false
        clear()
        pingTimer?.invalidate(); pingTimer = nil
        task?.cancel(with: .normalClosure, reason: nil); task = nil
        opening = nil
        connected = false
        reconnectAttempts = 0; reconnectDelay = 1
    }
    func restart(dueToError: Bool = false) {
        opening = nil
        pingTimer?.invalidate(); pingTimer = nil
        task?.cancel(with: .goingAway, reason: nil); task = nil
        connected = false
        guard wantsRunning else { return }
        if dueToError {
            guard reconnectAttempts < ChatStore.maxReconnectAttempts else { return }
            reconnectAttempts += 1
            // Unciv restart: `delay(Random.nextLong(1000).milliseconds + reconnectTime)` - the exponential backoff with up
            // to a second of jitter (ChatWebSocket.kt:242-244)
            let delay = reconnectDelay + Double(Int.random(in: 0..<1000)) / 1000
            reconnectDelay = min(ChatStore.maxReconnectDelay, reconnectDelay * 2)
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.start() }
        } else {
            // Unciv restart(force = true) from GameSettings' server, user id and password setters: `else
            // resetExponentialBackoff()` (ChatWebSocket.kt:236-239) - a later error waits a second again and counts anew
            reconnectAttempts = 0; reconnectDelay = 1
            start()
        }
    }
    /// Unciv startSession's runCatching, after "Successfully connected": `sendSerialized(Message.Join(gameIds))`, then the
    /// `receiveDeserialized` loop - one after the other on the session's coroutine, so a Join that fails (the server closed
    /// the session at once: UncivServer's wrong password, measured "Channel was cancelled" before its Error frame was read)
    /// is handleWebSocketThrowables and nothing is received. Ours sent the Join and received from the start, and showed
    /// that "Error: [Authentication failed!]" Unciv never reads.
    private func sendJoin(_ t: URLSessionWebSocketTask) {
        guard let d = try? JSONSerialization.data(withJSONObject: ["type": "join", "gameIds": gameIds]), let s = String(data: d, encoding: .utf8) else { return }
        t.send(.string(s)) { [weak self, weak t] err in
            Task { @MainActor in
                guard let self, let t, self.task === t, let err else { return }
                self.handleError(self.sessionFailure(t, err))
            }
        }
    }
    /// Unciv startSession: `client.webSocketSession` returns once the handshake is answered 101, then `if (isActive)` says
    /// "Successfully connected to WebSocket server!" and resets the backoff, and the Join goes out. A server that closes the
    /// session at once - UncivServer's wrong password: its Error frame and the close right behind the 101 - has left the
    /// session inactive by then (the reference jar's session, 6 of 6 warm runs, 22 Oct): no "Successfully connected", no
    /// "Error: [Authentication failed!]", the Join's send fails ("Channel was cancelled") into handleWebSocketThrowables:
    /// one "Cause: [null]" and a growing backoff, as for a refused port. Ours said "Successfully connected", the Error and
    /// "Cause" on every attempt, each open resetting the backoff (a reconnect every 1-2 s for good). Here the session is
    /// taken as active when it is still open `openSettle` after the 101; the frames received meanwhile are handled after
    /// the Join, as Unciv's receive loop, which starts after it, reads them.
    private func settleOpen(_ t: URLSessionWebSocketTask) {
        opening = []
        receiveLoop(t)
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.openSettle) { [weak self, weak t] in
            guard let self, let t, self.task === t, let early = self.opening else { return }
            self.opening = nil
            self.connected = true
            self.relayGlobal("Successfully connected to WebSocket server!")
            self.reconnectAttempts = 0; self.reconnectDelay = 1
            self.sendJoin(t)
            for m in early { guard self.task === t, self.deliver(m) else { return } }
        }
    }
    /// The failure as Ktor reports it where the message matters: a handshake answered with anything but 101 is its
    /// WebSocketException "Handshake exception, expected status code 101 but was <code>" - whether or not the answer
    /// challenges (UncivServer.xyz's 401 for a user without a password carries no WWW-Authenticate, so URLSession raises
    /// no challenge and fails with its own "bad server response"; measured 21 Oct)
    private func sessionFailure(_ t: URLSessionWebSocketTask, _ error: Error) -> Error {
        let code = (t.response as? HTTPURLResponse)?.statusCode ?? handshake?.auth.failureResponse?.statusCode
        guard let code, code != 101 else { return error }
        return NSError(domain: "ChatWebSocket", code: code, userInfo: [NSLocalizedDescriptionKey: "Handshake exception, expected status code 101 but was \(code)"])
    }
    /// Unciv handleWebSocketThrowables: on the first failure of a series, "WebSocket connection closed. Cause: [${t.cause}]"
    /// and, when the message names a 401, the password hint. `t.cause` is the Throwable's cause, which every failure the
    /// Ktor 3.2.3 client of the reference jar gave lacks - measured with its ChatWebSocket session (CIO, the same Json
    /// converter, 21 Oct): a handshake answered 401 (local stub and UncivServer.xyz), a refused port, an unresolvable host,
    /// a connect timeout, a TLS mismatch, an untrusted certificate, the server closing at once (UncivServer's wrong
    /// password), the server stopped or killed mid-session, and a frame that is no Response - each "Cause: [null]". Ours
    /// put URLError's localized text there ("İşlem tamamlanamadı. Yuva bağlı değil").
    private func handleError(_ error: Error) {
        if reconnectAttempts == 0 {
            relayGlobal("WebSocket connection closed. Cause: [null]")
            if error.localizedDescription.contains("401") { relayGlobal("Authentication issue detected! You have to set a password to use Chat.") }
        }
        restart(dueToError: true)
    }

    private func receiveLoop(_ t: URLSessionWebSocketTask) {
        t.receive { [weak self] result in
            Task { @MainActor in
                guard let self, self.task === t else { return }
                switch result {
                case .failure(let e):
                    self.opening = nil
                    self.handleError(self.sessionFailure(t, e))
                case .success(let msg):
                    if self.opening != nil { self.opening?.append(msg); self.receiveLoop(t); return }
                    if self.deliver(msg) { self.receiveLoop(t) }
                }
            }
        }
    }
    /// One received frame handled; false when it was no Response and the session restarts
    private func deliver(_ msg: URLSessionWebSocketTask.Message) -> Bool {
        var data: Data? = nil
        if case .string(let s) = msg { data = s.data(using: .utf8) } else if case .data(let d) = msg { data = d }
        // Unciv's receiveDeserialized<Response>() (ChatWebSocket.kt:192) is kotlinx Json without ignoreUnknownKeys: a
        // frame that is not exactly a Response throws, and the session restarts as on any error (runCatching ->
        // handleWebSocketThrowables, :205) - e.g. UncivServer.xyz's (chatVersion 2) private relay `"private": true`
        guard let d = data, let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any], ChatStore.isResponse(obj) else {
            handleError(NSError(domain: "ChatWebSocket", code: 0, userInfo: [NSLocalizedDescriptionKey: "Unexpected JSON frame"]))
            return false
        }
        handle(obj)
        return true
    }
    /// Unciv's Response (ChatWebSocket.kt:57-76), decoded strictly: chat {civName, message, gameId: String? = null},
    /// joinSuccess {gameIds}, error {message}; "type" the class discriminator; no other key, no other type.
    static func isResponse(_ obj: [String: Any]) -> Bool {
        func only(_ keys: Set<String>) -> Bool { Set(obj.keys).isSubset(of: keys.union(["type"])) }
        switch obj["type"] as? String {
        case "chat": return only(["civName", "message", "gameId"]) && obj["civName"] is String && obj["message"] is String
            && (obj["gameId"] == nil || obj["gameId"] is String || obj["gameId"] is NSNull)
        case "joinSuccess": return only(["gameIds"]) && (obj["gameIds"] as? [Any])?.allSatisfy({ $0 is String }) == true
        case "error": return only(["message"]) && obj["message"] is String
        default: return false
        }
    }
    private func handle(_ obj: [String: Any]) {
        switch obj["type"] as? String {
        case "chat":
            let civ = obj["civName"] as? String ?? "?", text = obj["message"] as? String ?? ""
            if let g = obj["gameId"] as? String, !g.isEmpty { relayChat(gameId: g, civName: civ, message: text) } else { relayGlobal(text, from: civ) }
        case "error": relayGlobal("Error: [\(obj["message"] as? String ?? "")]", from: "Server")
        default: break
        }
    }
    /// `failureIgnored`: Unciv's requestMessageSend sends a chat message with `session?.runCatching { sendSerialized }`
    /// (ChatWebSocket.kt:121-130) - "Failures are mostly ignored" - while the session's Join is sent inside the session's
    /// runCatching, whose failure is handleWebSocketThrowables (:186-205)
    private func send(_ obj: [String: Any], failureIgnored: Bool = false) {
        guard let t = task, let d = try? JSONSerialization.data(withJSONObject: obj), let s = String(data: d, encoding: .utf8) else { return }
        t.send(.string(s)) { [weak self] err in if let err, !failureIgnored { Task { @MainActor in self?.handleError(err) } } }
    }

    // MARK: messages
    func requestMessageSend(gameId: String, civName: String, message: String) {
        start()
        // Unciv 4X's own (App Store Guideline 1.2): offensive words go out masked (ChatFilter)
        send(["type": "chat", "civName": civName, "message": ChatFilter.mask(message), "gameId": gameId], failureIgnored: true)
    }
    /// ChatButton.refreshVisibility: `ChatWebSocket.requestMessageSend(Message.Join(...))` - runCatching, a failure ignored
    func join(gameId: String) { _ = chat(for: gameId); if task != nil { send(["type": "join", "gameIds": [gameId]], failureIgnored: true) } }

    /// Unciv's Message.Leave (ChatWebSocket.kt:49-53): the protocol's unsubscribe, which no Unciv screen sends
    func leave(gameId: String) { send(["type": "leave", "gameIds": [gameId]]) }
    /// A WebSocket ping now, as the one ktor's pingInterval (ChatWebSocket.kt:100) sends every 30 seconds
    func ping(_ done: @escaping (Error?) -> Void) {
        guard let t = task else { done(NSError(domain: "ChatWebSocket", code: 1)); return }
        t.sendPing { err in Task { @MainActor in done(err) } }
    }

    private func relayChat(gameId: String, civName: String, message: String) {
        // Unciv ChatStore.relayChatMessage: a message whose gameId is not a UUID is discarded (ChatStore.kt:86-91)
        // (Java's UUID.fromString, which takes more than Foundation's UUID(uuidString:) does, and is not case-sensitive)
        guard let key = Self.javaUUID(gameId) else { return }
        // `val chat = chatPopup?.chat ?: getChatByGameId(gameId)`: while a chat popup is open, every game's message goes
        // into the popup's chat - shown only when it is that game's, but kept there, and the message's own game gets none
        // (no chat is made for it). Ours put each message in its own game's chat
        let c = openChatGameId.map { chat(for: $0) } ?? chat(for: key)
        // Unciv 4X's own (App Store Guideline 1.2): offensive words are masked as they arrive (ChatFilter)
        let m = Message(civName: civName, message: ChatFilter.mask(message), original: message)
        c.messages.append(m)
        // Unciv 4X's own (App Store Guideline 1.2): a blocked player's message is kept but neither shown nor counted
        if Moderation.isBlocked(gameId: key, civName: civName) { objectWillChange.send(); return }
        if openChatGameId.flatMap(Self.javaUUID) == key { chatPopupAddMessage?(m, nil) }   // UUID.equals
        if openChatGameId == nil && civName != "System" {   // `chatPopup == null && ...`
            if currentGameId.flatMap(Self.javaUUID) != key { c.unreadCount += 1 }   // `gameInfo.gameId.toUUIDOrNull()`
            else if currentPlayerCiv != civName { c.unreadCount += 1; indications += 1 }
        }
        objectWillChange.send()
    }
    #if DEBUG
    /// The StoreShots "chat" scene: a message as if the server had sent it
    func debugRelay(gameId: String, civName: String, message: String) { relayChat(gameId: gameId, civName: civName, message: message) }
    #endif
    /// Unciv relayGlobalMessage: only a message not from "System" lights the chat button's "+" and flashes it, and
    /// only while no chat popup is open; an open popup gets the message at once ("one time"), else it is queued.
    private func relayGlobal(_ message: String, from civName: String = "System") {
        if Moderation.isBlocked(gameId: "", civName: civName) { return }   // Unciv 4X's own: a blocked player's global message
        if civName != "System" {
            hasGlobalMessage = chatPopupAddMessage == nil
            if hasGlobalMessage { indications += 1 }
        }
        let m = Message(civName: civName, message: civName == "System" ? message : ChatFilter.mask(message), original: message)
        if let add = chatPopupAddMessage { add(m, "one time") } else { globalMessages.append(m) }
    }
    /// Unciv pollGlobalMessages: hand the queued global messages to the popup being opened (the "+" is the chat
    /// button's to clear)
    func pollGlobalMessages(_ action: (Message) -> Void) {
        for m in globalMessages { action(m) }
        globalMessages.removeAll()
    }
    /// Unciv ChatStore.clear (ChatStore.kt:67-73): the chats and the queued global messages; hasGlobalMessage stays
    func clear() { chats = [:]; chatOrder = []; globalMessages = [] }
}

/// The chat socket's task delegate: SingleAttemptAuthDelegate's one handshake request, the moment the handshake is
/// answered with 101 (URLSessionWebSocketDelegate's didOpen) - when Unciv's `client.webSocketSession` returns a session -
/// and the task's end (didCompleteWithError), which is how a handshake that never opened reports.
final class ChatHandshakeDelegate: NSObject, URLSessionWebSocketDelegate, @unchecked Sendable {
    let auth = SingleAttemptAuthDelegate()
    private let onOpen: @MainActor () -> Void
    private let onComplete: @MainActor (Error?) -> Void
    init(onOpen: @escaping @MainActor () -> Void, onComplete: @escaping @MainActor (Error?) -> Void) { self.onOpen = onOpen; self.onComplete = onComplete }
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let complete = onComplete
        Task { @MainActor in complete(error) }
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        auth.urlSession(session, task: task, didReceive: challenge, completionHandler: completionHandler)
    }
    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didOpenWithProtocol protocol: String?) {
        let open = onOpen
        Task { @MainActor in open() }
    }
}
