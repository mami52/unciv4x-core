// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI

/// Unciv ChatPopup: header, message list coloured by sender nation, text field + send; global (System) messages are polled in.
struct ChatPopup: View {
    @ObservedObject var controller: GameController
    @ObservedObject var store = ChatStore.shared
    @ObservedObject var chat: ChatStore.Chat
    let onClose: () -> Void
    @State private var text = ""
    /// Unciv ChatPopup.chatTable: the lines in the order they were added - the chat's messages and the queued global
    /// ones when it opens (populateChat), then each message as it arrives (addMessage)
    struct Line: Identifiable { let id = UUID(); let message: ChatStore.Message; let suffix: String? }
    @State private var lines: [Line] = []
    @State private var askTerms = false
    @State private var toast: String? = nil
    @State private var pendingReport: PendingReport? = nil   // "Report": the reason popup
    @State private var pendingBlock: (gameId: String, civName: String)? = nil
    @State private var blockTick = 0

    init(controller: GameController, onClose: @escaping () -> Void) {
        self.controller = controller
        self.onClose = onClose
        let id = controller.state.settings.gameId ?? ""
        self.chat = ChatStore.shared.chat(for: id)
    }

    /// Unciv `"Chat".toLabel(fontSize = 30)`'s height, which the header's icon, its paddings and the close button
    /// are sized from
    private let labelHeight: CGFloat = 26

    var body: some View {
        let s = controller.state
        // Unciv ChatPopup is a Popup (Scrollability.None): the screen dimmed behind it, no closing by a tap outside; its
        // innerTable padded 20, every cell 5. Layout:
        // |  ChatHeader | CloseButton |
        // |  ChatTable (colSpan = 2)  |   (a ScrollPane of half the stage's width and height, no frame of its own)
        // | MessageField | SendButton |
        GeometryReader { geo in
            ZStack {
                Color.black.opacity(0.55).ignoresSafeArea().bleedIntoCutout()
                Panel(padding: 20, highlighted: true) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 0) {
                            // chatHeader: OtherIcons/Chat at 1.6x the label's height, padRight h/3, padBottom h/4; "Chat"
                            HStack(spacing: labelHeight / 3) {
                                ArtIcon(name: "Chat", folder: "OtherIcons", fallback: "bubble.left.and.bubble.right.fill", size: labelHeight * 1.6)
                                    .padding(.bottom, labelHeight / 4)
                                Text(L("Chat")).font(Theme.font(.xl, weight: .semibold)).foregroundStyle(Theme.cream)
                            }
                            Spacer(minLength: 10)
                            // ImageButton(OtherIcons/Close), 1.3x the label's height
                            // (Unciv 4X's minimal look, 20 Oct: a glass disc with an x, where Unciv draws its red Close image)
                            Button(action: close) {
                                Image(systemName: "xmark").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.cream.opacity(0.9))
                                    .frame(width: 28, height: 28).background(Circle().fill(Color.white.opacity(0.08))).overlay(Circle().stroke(Color.white.opacity(0.1), lineWidth: 0.5))
                            }.buttonStyle(.uncivPlain)
                        }
                        ScrollViewReader { proxy in
                            ScrollView(.vertical) {   // setScrollingDisabled(true, false)
                                VStack(alignment: .leading, spacing: 10) {   // chatTable.defaults().growX().pad(5f).left()
                                    ForEach(lines.filter { !blocked($0) }) { l in
                                        line(l.message, suffix: l.suffix, s).id(l.id)
                                            .contextMenu { moderationMenu(l) }   // Unciv 4X's own (App Store Guideline 1.2)
                                    }
                                }.padding(5).frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .scrollIndicators(.visible)   // setFadeScrollBars(false)
                            .frame(width: geo.size.width * 0.5, height: geo.size.height * 0.5)
                            // addMessage(scroll = true) / populateChat: scrollToBottom
                            .onChange(of: lines.count) { _, _ in if let last = lines.last { withAnimation { proxy.scrollTo(last.id, anchor: .bottom) } } }
                            .onAppear { if let last = lines.last { proxy.scrollTo(last.id, anchor: .bottom) } }
                        }
                        HStack(spacing: 6) {   // the field's right pad 5, the send button's padLeft(1f)
                            TextField(L("Type something..."), text: $text).textFieldStyle(.roundedBorder).font(Theme.body).onSubmit { send() }
                                .frame(height: fieldHeight)
                            // sendButton: Button(skin) holding OtherIcons/Send, messageField.height * 1.2 by messageField.height;
                            // sendMessage ignores an empty field
                            Button { send() } label: {
                                ArtIcon(name: "Send", folder: "OtherIcons", fallback: "paperplane.fill", size: 18)
                                    .frame(width: fieldHeight * 1.2, height: fieldHeight)
                                    .background(RoundedRectangle(cornerRadius: Theme.R.control, style: .continuous).fill(Theme.fill))
                                    .overlay(RoundedRectangle(cornerRadius: Theme.R.control, style: .continuous).stroke(Theme.hairline, lineWidth: 1))
                            }.buttonStyle(.uncivPlain)
                        }
                    }
                }
                .fixedSize()
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        // Unciv 4X's own (App Store Guideline 1.2): the chat opens once the terms of use are agreed to; declining closes it
        .onAppear { if Moderation.termsAccepted { open() } else { askTerms = true } }
        .ugcTerms(isPresented: $askTerms, onAccept: open, onDecline: close)
        .onDisappear { store.openChatGameId = nil; store.chatPopupAddMessage = nil }
        .reportPopup($pendingReport) { toast = $0 }
        .overlay { ToastView(text: $toast) }
        .confirmPopup(L("Block [\(pendingBlock?.civName ?? "")]? You will no longer see their messages in any game. You can undo this in Options > Multiplayer."),
                      isPresented: Binding(get: { pendingBlock != nil }, set: { if !$0 { pendingBlock = nil } })) {
            Button(L("Cancel"), role: .cancel) { pendingBlock = nil }
            Button(L("Block"), role: .destructive) {
                if let b = pendingBlock { Moderation.block(gameId: b.gameId, civName: b.civName); blockTick += 1 }
                pendingBlock = nil
            }
        }
    }
    /// Unciv 4X's own (App Store Guideline 1.2): a long press on another player's message - "Report" e-mails it to us
    /// (ReportMail). The game's own lines (System, Server) and our own have no menu.
    @ViewBuilder private func moderationMenu(_ l: Line) -> some View {
        let m = l.message
        if m.civName != "System" && m.civName != "Server" && m.civName != controller.state.player.nation {
            let gameId = l.suffix == nil ? chat.gameId : ""
            Button { report(m, gameId: gameId) } label: { Label(L("Report"), systemImage: "exclamationmark.bubble") }
            Button(role: .destructive) { pendingBlock = (gameId, m.civName) } label: { Label(L("Block player"), systemImage: "hand.raised") }
        }
    }
    /// A blocked player's line is left out (Moderation.isBlocked); `blockTick` redraws the list after a block
    private func blocked(_ l: Line) -> Bool { _ = blockTick; return Moderation.isBlocked(gameId: l.suffix == nil ? chat.gameId : "", civName: l.message.civName) }
    private func report(_ m: ChatStore.Message, gameId: String) {
        let userId = Moderation.userId(gameId: gameId, civName: m.civName)
        pendingReport = PendingReport { ReportMail.chatBody(gameId: gameId, civName: m.civName, userId: userId, message: m.original ?? m.message,
                                                            time: m.time, reason: $0, details: $1) }
    }
    private func open() {
        // ChatButton.onClick: `chat.unreadCount = 0; ChatStore.hasGlobalMessage = false`; ChatPopup.init:
        // `ChatStore.chatPopup = this`, populateChat
        chat.unreadCount = 0
        store.hasGlobalMessage = false
        store.openChatGameId = chat.gameId
        var initial = chat.messages.map { Line(message: $0, suffix: nil) }
        store.pollGlobalMessages { initial.append(Line(message: $0, suffix: "one time")) }
        lines = initial
        store.chatPopupAddMessage = { m, suffix in lines.append(Line(message: m, suffix: suffix)) }
        store.start()
        store.join(gameId: chat.gameId)
        #if DEBUG
        // the StoreShots "chat" scene's `--entry report|block|blocked`: the long-press menu's action on the first other player's line
        if let act = Self.debugAction {
            Self.debugAction = nil
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
                guard let l = lines.last(where: { !["System", "Server", controller.state.player.nation].contains($0.message.civName) }) else { return }
                switch act {
                case "block": pendingBlock = (chat.gameId, l.message.civName)
                case "blocked": Moderation.block(gameId: chat.gameId, civName: l.message.civName); blockTick += 1   // the confirmed block
                default: report(l.message, gameId: chat.gameId)
                }
            }
        }
        #endif
    }
    #if DEBUG
    static var debugAction: String? = nil
    #endif
    private let fieldHeight: CGFloat = 34
    /// The close button: `ChatStore.chatPopup = null; close()`
    private func close() { onClose() }

    private func send() {
        // Unciv's text field sends the apostrophes and quotes as typed; iOS's smart punctuation makes them curly ("iOS’tan"
        // reached Unciv clients so). Not through UITextField.appearance(): smartQuotesType is no appearance property, and
        // iOS 27 throws NSInternalInconsistencyException on the first text field shown
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\u{2019}", with: "'").replacingOccurrences(of: "\u{2018}", with: "'")
            .replacingOccurrences(of: "\u{201C}", with: "\"").replacingOccurrences(of: "\u{201D}", with: "\"")
        guard !t.isEmpty else { return }
        store.requestMessageSend(gameId: chat.gameId, civName: controller.state.player.nation, message: t)
        text = ""
    }
    /// Unciv createChatMessageLine: one wrapped line, no bubble. System and Server: "{name} [suffix]: message" all in their
    /// colour; a civ: its name (and " ({suffix})") in the nation's colour, then ": " and the message in white
    private func line(_ m: ChatStore.Message, suffix: String?, _ s: GameState) -> some View {
        let isSystem = m.civName == "System" || m.civName == "Server"
        let text: Text = isSystem
            ? Text(L(m.civName) + (suffix.map { " [" + L($0) + "]" } ?? "") + ": " + L(m.message)).foregroundColor(color(for: m.civName, s))
            : Text(L(m.civName) + (suffix.map { " (" + L($0) + ")" } ?? "") + ":").foregroundColor(color(for: m.civName, s)) + Text(" " + m.message).foregroundColor(Theme.cream)
        return text.font(Theme.body).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)   // the skin's default label size
    }
    /// Unciv ChatPopup civChatColorsMap: "System" WHITE, "Server" LIGHT_GRAY; any other sender's name is
    /// pickNationNameColor(resolveNation(...)) - the civ of that name in the game, else the ruleset's nation of that name.
    private func color(for civName: String, _ s: GameState) -> Color {
        if civName == "System" { return .white }
        if civName == "Server" { return Color(red: 0.75, green: 0.75, blue: 0.75) }
        let nation = s.civs.first { $0.nation == civName }.flatMap { s.rs.nations[$0.nation] } ?? s.rs.nations[civName]
        let c = ChatPopup.nationNameColor(nation.map { ($0.outerColor, $0.innerColor) }, senderName: civName)
        return Color(red: Double(c.r) / 255, green: Double(c.g) / 255, blue: Double(c.b) / 255)
    }

    /// Unciv ChatPopup.pickNationNameColor (ChatPopup.kt:41-74): "Readable nation color on the dark chat panel" - the
    /// outer then the inner colour (CHARCOAL 0x111111 without one): the first not too close to white (every channel over
    /// 0.82) with a WCAG contrast of at least 3 against the panel's DARK_GRAY is brightened by 0.18; else the first not
    /// too close to white has its lightness (the largest channel) raised to 0.55; else HSV(Java hashCode of the name mod
    /// 360, 0.70, 0.95). In libGDX Floats, then as the markup's "#RRGGBB" (Color.toString: each channel `(int)(255 * c)`).
    static func nationNameColor(_ colors: ([Int], [Int]?)?, senderName: String) -> (r: Int, g: Int, b: Int) {
        typealias RGB = (r: Float, g: Float, b: Float)
        // Nation.setTransients safeColorFromRGB (Nation.kt:153): fewer than three numbers is Color.PURPLE (0xA020F0). NationDef's
        // outerColor/innerColor already come through it; the guard keeps a caller's raw list on Unciv's colour, not white.
        func rgb(_ a: [Int]) -> RGB { a.count >= 3 ? (Float(a[0]) / 255, Float(a[1]) / 255, Float(a[2]) / 255) : (Float(0xA0) / 255, Float(0x20) / 255, Float(0xF0) / 255) }
        func tooCloseToWhite(_ c: RGB) -> Bool { c.r > 0.82 && c.g > 0.82 && c.b > 0.82 }
        // Scene2dExtensions getRelativeLuminance / getContrastRatio (in Double, the channels Float)
        func luminance(_ c: RGB) -> Double {
            func channel(_ x: Float) -> Double { Double(x) < 0.03928 ? Double(x) / 12.92 : pow((Double(x) + 0.055) / 1.055, 2.4) }
            return 0.2126 * channel(c.r) + 0.7152 * channel(c.g) + 0.0722 * channel(c.b)
        }
        func contrast(_ a: RGB, _ b: RGB) -> Double {
            let la = luminance(a), lb = luminance(b)
            return la > lb ? (la + 0.05) / (lb + 0.05) : (lb + 0.05) / (la + 0.05)
        }
        // libGDX Color.mul(scalar) then clamp()
        func mul(_ c: RGB, _ k: Float) -> RGB { (min(1, max(0, c.r * k)), min(1, max(0, c.g * k)), min(1, max(0, c.b * k))) }
        func markup(_ c: RGB) -> (r: Int, g: Int, b: Int) { (Int(255 * c.r), Int(255 * c.g), Int(255 * c.b)) }
        let panel: RGB = (Float(0x3f) / 255, Float(0x3f) / 255, Float(0x3f) / 255)   // Color.DARK_GRAY
        var candidates: [RGB] = []
        if let (outer, inner) = colors { candidates = [rgb(outer), inner.map(rgb) ?? (Float(0x11) / 255, Float(0x11) / 255, Float(0x11) / 255)] }
        for c in candidates where !tooCloseToWhite(c) && contrast(panel, c) >= 3.0 {
            // Color.brighten(0.18): the ratio taking the largest channel 18% of the way to 1
            let lightness = max(c.r, c.g, c.b)
            return markup(mul(c, (lightness + 0.18 * (1 - lightness)) / lightness))
        }
        for c in candidates where !tooCloseToWhite(c) {
            // Color.coerceLightnessAtLeast(0.55)
            let lightness = max(c.r, c.g, c.b)
            return markup(lightness < 0.55 ? mul(c, 0.55 / lightness) : c)
        }
        // fallbackColorForName: Color().fromHsv(hue, 0.70f, 0.95f), then clamp()
        let hue = Float(((Int(javaStringHash(senderName)) % 360) + 360) % 360)
        let x = (hue / 60 + 6).truncatingRemainder(dividingBy: 6), i = Int(x), f = x - Float(i)
        let v: Float = 0.95, sat: Float = 0.70
        let p = v * (1 - sat), q = v * (1 - sat * f), t = v * (1 - sat * (1 - f))
        let hsv: RGB
        switch i {
        case 0: hsv = (v, t, p)
        case 1: hsv = (q, v, p)
        case 2: hsv = (p, v, t)
        case 3: hsv = (p, q, v)
        case 4: hsv = (t, p, v)
        default: hsv = (v, p, q)
        }
        return markup(mul(hsv, 1))
    }
}

/// Unciv ChatButton (ChatButton.kt): an IconTextButton "Chat" with OtherIcons/Chat at font size 23 (`iconCell.pad(3f)`,
/// width 95), only for online games on a server with chat (refreshVisibility: `isOnlineMultiplayer &&
/// featureSet.chatVersion > 0`). A badge at its top right shows unread messages (and "+" for a global message); a new
/// message flashes its icon and label orange (AlternatingStateManager, 5 s, 500 ms each state).
struct ChatButton: View {
    @ObservedObject var controller: GameController
    @ObservedObject var store = ChatStore.shared
    @ObservedObject var features = ServerFeatures.shared
    @State private var flashOn = false
    @State private var flashTask: Task<Void, Never>? = nil
    var body: some View {
        if controller.state.settings.isOnline && features.featureSet.chatVersion > 0 {
            let unread = controller.state.settings.gameId.map { store.chat(for: $0).unreadCount } ?? 0
            let badgeVisible = unread > 0 || store.hasGlobalMessage
            // flash onAlternateState: `icon?.color = Color.ORANGE; label.color = Color.ORANGE`, else fontColor (WHITE)
            let flashColor: Color? = flashOn ? .orange : nil
            Button {
                // onClick: `chat.unreadCount = 0; ChatStore.hasGlobalMessage = false; updateBadge()`, then the popup
                if let id = controller.state.settings.gameId { store.chat(for: id).unreadCount = 0 }
                store.hasGlobalMessage = false
                stopFlash()
                controller.showChat = true
            } label: {
                // IconTextButton: pad(10), the icon `size(fontSize).padRight(fontSize / 3)` (here also pad(3)), then the label
                HStack(spacing: Self.size / 3) {
                    ArtIcon(name: "Chat", folder: "OtherIcons", fallback: "bubble.left.and.bubble.right.fill", size: Self.size)
                        .colorMultiply(flashColor ?? .white)
                        .padding(3)
                    Text(L("Chat")).font(Theme.font(Self.size)).foregroundStyle(flashColor ?? Theme.cream).lineLimit(1)
                }
                .padding(8)
                .frame(minWidth: Theme.stage(95))   // `width = 95f` (Theme.stage)
                .background(RoundedRectangle(cornerRadius: Theme.R.chip).fill(Theme.panelDark))
                .overlay(RoundedRectangle(cornerRadius: Theme.R.chip).stroke(Theme.hairline, lineWidth: 1))
                .overlay(alignment: .topTrailing) {
                    // updateBadge: a disabled small TextButton a third of the button's height, at
                    // (width - badge.width / 1.5, height - badge.height / 1.5); its text unreadCount.toString(), "+" after
                    // it for a global message
                    if badgeVisible {
                        Text("\(unread)" + (store.hasGlobalMessage ? "+" : "")).font(Theme.font(.xs, weight: .black)).foregroundStyle(.white)
                            .padding(.horizontal, 4).padding(.vertical, 1)
                            .background(Capsule().fill(Theme.danger))
                            .alignmentGuide(.trailing) { $0.width / 1.5 }
                            .alignmentGuide(.top) { $0.height / 3 }
                    }
                }
            }
            .buttonStyle(.uncivPlain)
            .onChange(of: store.indications) { _, _ in startFlash() }   // triggerChatIndication: updateBadge, flash.start()
            // updateBadge: `if (badge.isVisible) ... else flash.stop()`
            .onChange(of: badgeVisible) { _, on in if !on { stopFlash() } }
            .onDisappear { flashTask?.cancel() }
        }
    }
    /// The IconTextButton's font size (23 in Unciv, scaled as our world screen's other buttons)
    private static let size: CGFloat = 18
    /// AlternatingStateManager.start(5.seconds, 500.milliseconds): ten states starting on the alternate one, then back
    private func startFlash() {
        flashTask?.cancel()
        flashTask = Task { @MainActor in
            for i in 0..<10 {
                flashOn = i % 2 == 0
                try? await Task.sleep(nanoseconds: 500_000_000)
                if Task.isCancelled { return }
            }
            flashOn = false
        }
    }
    /// AlternatingStateManager.stop(): cancel and the original state
    private func stopFlash() { flashTask?.cancel(); flashTask = nil; flashOn = false }
}

/// Unciv's multiplayer game list (MultiplayerFiles.savedGames of MultiplayerGamePreview): each known game's preview,
/// when it was last refreshed and why the last refresh failed - what MultiplayerScreen, MultiplayerStatusButton and
/// MultiplayerStatusPopup show - and Unciv Multiplayer.multiplayerGameUpdater, the one loop that refreshes the current
/// game every currentGameRefreshDelay and the others every allGameRefreshDelay (startPolling).
@MainActor
final class MultiplayerStatus: ObservableObject {
    static let shared = MultiplayerStatus()
    /// Unciv MultiplayerGamePreview.preview, per game id
    @Published var previews: [String: GamePreview] = [:]
    /// Unciv MultiplayerGamePreview.lastOnlineUpdate: the last update that went through (a failed one leaves it be)
    @Published private(set) var lastRefresh: [String: Date] = [:]
    /// Unciv MultiplayerGamePreview.error: why the last update failed, until one goes through
    @Published private(set) var refreshErrors: [String: String] = [:]
    @Published var loading = false
    /// Unciv GameDisplay.refreshIndicator: the games whose update runs now (MultiplayerGameUpdateStarted until
    /// MultiplayerGameUpdateEnded)
    @Published private(set) var updating: Set<String> = []
    /// Unciv UncivGame.isCurrentGame: the game the world screen holds (it stays so from the main menu)
    var currentGameId: String? = nil { didSet { if currentGameId != oldValue { currentGameIsOnline = false } } }
    /// Unciv Multiplayer.getCurrentGame's `gameInfo.gameParameters.isOnlineMultiplayer`: the game in hand is an online one
    /// (GameController.markCurrentOnlineGame; another game in hand clears it)
    var currentGameIsOnline = false
    /// Unciv Multiplayer.getCurrentGame (Multiplayer.kt:82-88): the game in hand when it is online and the multiplayer list
    /// holds it - asked afresh each round, so a game listed later (Next Turn's upload of an unlisted one) is found then
    var currentGame: String? {
        guard currentGameIsOnline, let g = currentGameId, Multiplayer.knownGames.contains(g) else { return nil }
        return g
    }
    /// the update loop (startPolling), its `lastCurGameRefresh` and `lastAllGamesRefresh`
    private var pollLoop: Task<Void, Never>? = nil
    private var lastCurGameRefresh: Date? = nil
    private var lastAllGamesRefresh: Date? = nil

    /// Unciv MultiplayerStatusButton.gameNamesWithCurrentTurn: seeded when the world screen's button is made with the
    /// games other than the one in hand whose preview is our turn (findGamesToBeNotifiedAbout), then kept by every
    /// MultiplayerGameUpdated - a changed preview of ANY game, the one in hand included, adds it when it is our turn
    /// and removes it otherwise
    @Published private(set) var turnIndicatorGames: Set<String> = []
    /// bumped each time an event changed turnIndicatorGames (`if (shouldUpdate) updateTurnIndicator()` - the flash)
    @Published private(set) var turnIndicatorChanges = 0
    private var turnIndicatorCurrent: String? = nil
    func seedTurnIndicator(currentGameId: String?) {
        turnIndicatorCurrent = currentGameId
        turnIndicatorGames = Set(Multiplayer.knownGames.filter { $0 != currentGameId && (previews[$0].map { Multiplayer.isMyTurn($0) } ?? false) })
    }
    /// How many MultiplayerGameUpdated each game has had (a CHANGED update or updatePreview) - GameController.syncFromServer
    /// tells from it whether its own request moved the list's preview
    private(set) var updateCount: [String: Int] = [:]
    /// Unciv's MultiplayerGameUpdated receiver in MultiplayerStatusButton
    private func gameUpdated(_ gameId: String, _ preview: GamePreview) {
        updateCount[gameId, default: 0] += 1
        let changed = Multiplayer.isMyTurn(preview) ? turnIndicatorGames.insert(gameId).inserted : turnIndicatorGames.remove(gameId) != nil
        if changed { turnIndicatorChanges += 1 }
        // the world screen's own receiver of the same event (WorldScreen.kt:221-230), whichever request sent it
        GameController.current?.multiplayerGameUpdated(gameId, preview)
    }

    /// The known games whose preview says it is our turn (Unciv GameInfoPreview.isUsersTurn)
    var gamesWithCurrentTurn: [String] { Multiplayer.knownGames.filter { previews[$0].map { Multiplayer.isMyTurn($0) } ?? false } }

    /// Unciv MultiplayerGamePreview.getLastUpdate: the later of the game file's time and lastOnlineUpdate.
    func lastUpdate(_ gameId: String) -> Date? {
        let file = Multiplayer.previewFile(gameId)?.modified
        switch (file, lastRefresh[gameId]) {
        case let (f?, l?): return max(f, l)
        case let (f?, nil): return f
        case let (nil, l): return l
        }
    }

    /// Unciv Multiplayer.multiplayerGameUpdater (Multiplayer.kt:61-78), one loop from the app's start: every 500 ms,
    /// first `throttle(lastCurGameRefresh, currentGameRefreshDelay) { currentGame.requestUpdate() }` for getCurrentGame()
    /// (every server ours talks to is an UncivServer: `usesCustomServer()`, so whoever's turn it is), then
    /// `throttle(lastAllGamesRefresh, allGameRefreshDelay) { requestUpdate(doNotUpdate = listOf(currentGame)) }` - each
    /// delay as the setting stands that round, the first round of each at once, the periods kept across screens (the
    /// current game is refreshed from the main menu too: UncivGame.gameInfo stays), and the next round only once the
    /// last one has finished. A CHANGED update of the current game reaches the world screen through its receiver
    /// (gameUpdated → GameController.multiplayerGameUpdated). Ours ran the current game in a second loop owned by the
    /// world screen, which overlapped this one and stopped with the screen. A later call only names the game in hand.
    func startPolling(currentGameId: String?) {
        self.currentGameId = currentGameId
        guard pollLoop == nil else { return }
        pollLoop = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 500_000_000)   // `delay(500)` at the top of each round
                guard let self, !Task.isCancelled else { return }
                // `throttle`: once the delay has passed since the last run began (none yet: at once)
                func due(_ last: Date?, _ seconds: Int) -> Bool { last.map { Date().timeIntervalSince($0) > TimeInterval(max(1, seconds)) } ?? true }
                let current = self.currentGame
                if let current, due(self.lastCurGameRefresh, Multiplayer.currentGameRefreshSeconds) {
                    self.lastCurGameRefresh = Date()
                    await self.requestUpdate(current)
                }
                if !Multiplayer.serverURL.isEmpty, due(self.lastAllGamesRefresh, Multiplayer.allGameRefreshSeconds) {
                    self.lastAllGamesRefresh = Date()
                    self.loading = true
                    await self.requestUpdateAll(doNotUpdate: current)
                    self.loading = false
                }
            }
        }
    }
    func stopPolling() { pollLoop?.cancel(); pollLoop = nil }
    /// Unciv Multiplayer.requestUpdate(doNotUpdate): every known game but the one given. The periodic refresh plays
    /// no sound - Unciv's MultiplayerGamePreview.update() only stores the preview; the sound is updatePreview's.
    /// (Ours downloaded every whole game, the open one included, and played the other-game sound for each game that
    /// had newly become ours.)
    func refresh(currentGameId: String?) {
        guard !Multiplayer.serverURL.isEmpty else { return }
        loading = true
        Task {
            await requestUpdateAll(doNotUpdate: currentGameId)
            loading = false
        }
    }
    /// Unciv Multiplayer.requestUpdate's loop: the listed games one after another, but `doNotUpdate` and those whose
    /// preview file is over two weeks old ("haven't been updated in 2 weeks (!) are inactive, don't waste your time").
    /// Returns the games asked for.
    @discardableResult
    func requestUpdateAll(doNotUpdate: String?) async -> [String] {
        var asked: [String] = []
        for g in Multiplayer.knownGames where g != doNotUpdate {
            if Multiplayer.isInactive(g) { continue }
            await requestUpdate(g)
            asked.append(g)
        }
        return asked
    }
    /// Unciv MultiplayerGamePreview.requestUpdate → update(): the preview is downloaded; one whose turn or current
    /// player moved replaces the stored one (setNewPreview). Either way the error is cleared and lastOnlineUpdate is
    /// now; a failure is kept as the game's error.
    @discardableResult
    func requestUpdate(_ gameId: String) async -> GamePreview? {
        updating.insert(gameId)
        defer { updating.remove(gameId) }
        // `if (forceUpdate || needsUpdate()) attemptAction(...) else throttle(lastOnlineUpdate, 1 s, onUnchanged, ...)`:
        // a game with a preview and no error, updated a second ago or less (CUSTOM_SERVER_THROTTLE_PERIOD), is not asked
        // again - UNCHANGED with the preview in hand (MultiplayerGamePreview.kt:83-89; no caller forces it)
        if let p = previews[gameId], refreshErrors[gameId] == nil, let last = lastRefresh[gameId], Date().timeIntervalSince(last) <= 1 { return p }
        do {
            // `MultiplayerServer(curPreview.gameParameters.multiplayerServerUrl)`: the preview in hand's server, else the file's
            let server = previews[gameId].map { $0.multiplayerServerUrl } ?? Multiplayer.previewFile(gameId)?.server
            let p = try await Multiplayer.downloadPreview(gameId, server: server)
            lastRefresh[gameId] = Date()
            refreshErrors[gameId] = nil
            // update(): `curPreview = preview ?: loadPreviewFromFile()` - after a relaunch the file's preview is the one compared
            let old = previews[gameId].map { ($0.uncivTurns, $0.currentPlayer) } ?? Multiplayer.previewFile(gameId).map { ($0.uncivTurns, $0.currentPlayer) }
            if let old, old.0 == p.uncivTurns && old.1 == p.currentPlayer {
                if previews[gameId] == nil {
                    // (the file's preview, which ours does not keep whole - Unciv had it from the start, so the button's
                    // initial list would have held it)
                    previews[gameId] = p
                    if gameId != turnIndicatorCurrent && Multiplayer.isMyTurn(p) { turnIndicatorGames.insert(gameId) }
                }
                return p
            }
            previews[gameId] = p
            Multiplayer.savePreviewFile(gameId, p)   // setNewPreview
            gameUpdated(gameId, p)   // MultiplayerGameUpdated (a CHANGED update)
            return p
        } catch {
            refreshErrors[gameId] = error.localizedDescription
            return nil
        }
    }
    /// Unciv MultiplayerFiles.addGame(preview, saveFileName) (MultiplayerFiles.kt:48-61): the game listed under its id with
    /// its preview saved and held, lastOnlineUpdate now - no MultiplayerGameUpdated, no sound
    func addGame(_ gameId: String, _ preview: GamePreview) {
        Multiplayer.remember(gameId)
        Multiplayer.savePreviewFile(gameId, preview)
        previews[gameId] = preview
        lastRefresh[gameId] = Date()
    }
    /// Unciv MultiplayerGamePreview.updatePreview (after our upload, a resign, a skip, or a download newer than the
    /// list's): lastOnlineUpdate now, the preview stored and its error cleared, then playMultiplayerTurnNotification -
    /// only when it is our turn and no deep-linked game is loading ("we already arrived here through a turn
    /// notification, no need to notify again"), the open game's sound or the other games' one.
    func updatePreview(_ gameId: String, _ preview: GamePreview) {
        lastRefresh[gameId] = Date()
        previews[gameId] = preview
        Multiplayer.savePreviewFile(gameId, preview)   // setNewPreview
        refreshErrors[gameId] = nil
        gameUpdated(gameId, preview)   // EventBus.send(MultiplayerGameUpdated(name, gameInfo))
        guard Multiplayer.isMyTurn(preview) else { return }
        if DeepLinkedGame.isLoading { return }   // UncivGame.isDeepLinkedGameLoading()
        Audio.shared.play(gameId == currentGameId ? Multiplayer.currentGameTurnNotificationSound : Multiplayer.otherGameTurnNotificationSound)
    }
}

/// Unciv MultiplayerStatusButton (status/MultiplayerStatusButton.kt): a Button(skin) holding the TurnIndicator cell
/// (padTop/padBottom 10) and a LoadingImage (pad 5) - OtherIcons/Multiplayer while idle, OtherIcons/Loading spinning
/// over it (the idle icon at 0.4 alpha) while the CURRENT game's update runs, shown at least 500 ms. The TurnIndicator
/// is OtherIcons/ExclamationMark, with the number of games in front from two on; it lists the games waiting for this
/// player (MultiplayerStatus.turnIndicatorGames) and flashes orange for 3 seconds each time that list changes.
struct MultiplayerStatusButton: View {
    @ObservedObject var controller: GameController
    @ObservedObject var status = MultiplayerStatus.shared
    @State private var loadingShown = false
    @State private var loadingStarted = Date.distantPast
    @State private var spin = false
    @State private var flashOn = false
    @State private var flashTask: Task<Void, Never>? = nil
    var body: some View {
        let games = status.turnIndicatorGames
        let current = controller.state.settings.gameId
        let flashColor: Color? = flashOn ? .orange : nil
        Button { controller.showMultiplayerStatus = true } label: {
            HStack(spacing: 0) {
                if !games.isEmpty {
                    HStack(spacing: 2) {
                        if games.count >= 2 { Text(Translations.shared.numberTr(games.count)).font(Theme.body).foregroundStyle(flashColor ?? Theme.cream) }
                        ArtIcon(name: "ExclamationMark", folder: "OtherIcons", fallback: "exclamationmark", size: 22)
                            .colorMultiply(flashColor ?? .white)
                    }
                    .padding(.vertical, 6)
                }
                ZStack {
                    ArtIcon(name: "Multiplayer", folder: "OtherIcons", fallback: "network", size: 22).opacity(loadingShown ? 0.4 : 1)
                    if loadingShown {
                        ArtIcon(name: "Loading", folder: "OtherIcons", fallback: "arrow.triangle.2.circlepath", size: 22)
                            .rotationEffect(.degrees(spin ? 360 : 0))
                            .onAppear { withAnimation(.linear(duration: 4).repeatForever(autoreverses: false)) { spin = true } }
                            .onDisappear { spin = false }
                            .transition(.opacity.animation(.easeInOut(duration: 0.2)))
                    }
                }
                .padding(4)
            }
            .padding(.horizontal, 3)
            .background(RoundedRectangle(cornerRadius: Theme.R.chip).fill(Theme.panelDark))
            .overlay(RoundedRectangle(cornerRadius: Theme.R.chip).stroke(Theme.hairline, lineWidth: 1))
        }
        .buttonStyle(.uncivPlain)
        // the button is made with each world screen: getInitialGamesWithCurrentTurn, then the MultiplayerGameUpdated events
        .onAppear { status.seedTurnIndicator(currentGameId: current) }
        .onChange(of: controller.worldScreenGeneration) { _, _ in status.seedTurnIndicator(currentGameId: controller.state.settings.gameId) }
        .onChange(of: status.turnIndicatorChanges) { _, _ in flash() }
        // `events.receive(MultiplayerGameUpdateStarted/Ended, curGameFilter)`: startLoading / stopLoading
        .onChange(of: current.map { status.updating.contains($0) } ?? false) { _, on in
            if on { loadingStarted = Date(); withAnimation(.easeInOut(duration: 0.2)) { loadingShown = true } }
            else {
                let wait = max(0, 0.5 - Date().timeIntervalSince(loadingStarted))   // minShowTime = 500
                DispatchQueue.main.asyncAfter(deadline: .now() + wait) { withAnimation(.easeInOut(duration: 0.2)) { loadingShown = false } }
            }
        }
        .onDisappear { flashTask?.cancel() }
    }
    /// TurnIndicator.flash.start(3.seconds): AlternatingStateManager, 500 ms each state, ending on the original
    private func flash() {
        flashTask?.cancel()
        flashTask = Task { @MainActor in
            for i in 0..<6 {
                flashOn = i % 2 == 0
                try? await Task.sleep(nanoseconds: 500_000_000)
                if Task.isCancelled { break }
            }
            flashOn = false
        }
    }
}

/// Unciv MultiplayerStatusPopup: Unciv's GameList (our turn first, then by name) in a PickerPane - a game is selected,
/// its description shown, and "Load [name]" runs MultiplayerHelpers.loadMultiplayerGame: "Loading latest game
/// state..." and the game as it is on the server NOW (Multiplayer.downloadGame), never the list's cached copy - the
/// game in hand included, which is simply downloaded again. Ours listed raw ids in the order they were added and
/// opened the copy the last refresh had kept, up to allGameRefreshDelay old.
struct MultiplayerStatusPopup: View {
    @ObservedObject var controller: GameController
    @ObservedObject var status = MultiplayerStatus.shared
    let onOpen: (GameState) -> Void
    let onClose: () -> Void
    @State private var selected: String? = nil
    var body: some View {
        ThemedSheet(L("Multiplayer"), onClose: onClose) {
            MultiplayerGameList(status: status) { selected = $0 }
            // Unciv MultiplayerStatusPopup: a PickerPane - the description of the selected game, and the right side button
            // "Load game", disabled until a game is selected and then "Load [name]" (gameSelected). No refresh button:
            // the list follows Multiplayer's own updates.
            if let sel = selected {
                Text(MultiplayerHelpers.descriptionText(sel)).font(Theme.caption).foregroundStyle(Theme.creamDim).fixedSize(horizontal: false, vertical: true)
            }
            // (not while our next turn runs on its clone: the load rebuilds the ruleset the turn's thread reads)
            Button(selected.map { L("Load [\(Multiplayer.name(of: $0))]") } ?? L("Load game")) { if let sel = selected { load(sel) } }
                .buttonStyle(ThemedButtonStyle(filled: true, compact: true)).disabled(selected == nil || controller.isProcessing || controller.loadingLatestState)
        }
    }
    /// Unciv MultiplayerStatusPopup rightSideButton: `close()`, then MultiplayerHelpers.loadMultiplayerGame - its modal
    /// "Loading latest game state..." over the world screen until the game is downloaded and opened, or the failure's
    /// message (GameController.loadMultiplayerGame). Ours kept the popup open over the download, which could be closed
    /// and a Next Turn started meanwhile - the download then rebuilt the ruleset and the map globals the turn's thread read.
    private func load(_ gameId: String) {
        guard !controller.isProcessing, !controller.loadingLatestState else { return }
        onClose()
        controller.loadMultiplayerGame(gameId, onOpen: onOpen)
    }
}
