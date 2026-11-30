// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI

/// Unciv MultiplayerHelpers (and the pieces of Multiplayer the multiplayer screens call for loading a game).
@MainActor
enum MultiplayerHelpers {
    /// Unciv Duration.formatShort: only the largest unit that is not zero - "[n] Days", Hours, Minutes, else Seconds.
    static func formatShort(seconds total: Int) -> String {
        let days = total / 86400, hours = (total / 3600) % 24, minutes = (total / 60) % 60, seconds = total % 60
        for (part, unit) in [(days, "Days"), (hours, "Hours"), (minutes, "Minutes"), (seconds, "Seconds")] where part > 0 { return L("[\(part)] \(unit)") }
        return L("[\(seconds)] Seconds")
    }
    private static func secondsSince(_ date: Date) -> Int { Int(Date().timeIntervalSince(date).rounded(.down)) }

    /// Unciv LoadGameScreen.getLoadExceptionMessage, which every multiplayer screen uses (MultiplayerScreen.kt:94, 224, 270,
    /// AddMultiplayerGameScreen.kt:70, MultiplayerHelpers.kt:31, WorldScreen.kt:373): the primary line, then a showable
    /// exception's message, "The file data seems to be corrupted." or "Unhandled problem, [...]" - SaveManager's one text,
    /// not the error's own description under the primary line
    static func loadExceptionMessage(_ error: Error, primary: String = "Could not load game!") -> String {
        SaveManager.loadExceptionMessage(error, primary: primary).text
    }

    /// Unciv MultiplayerHelpers.buildDescriptionText: the refresh error, "Last refresh", then - with a preview - whose
    /// turn it is and for how long (with the average once they have played a turn), the time they have left before
    /// they may be forced to resign, our civ with the difficulty and the zero-based turn, the base ruleset and the mods.
    static func descriptionText(_ gameId: String, status: MultiplayerStatus = .shared) -> String {
        var lines: [String] = []
        if let e = status.refreshErrors[gameId] { lines.append(L("Error while refreshing:") + "\n" + e) }
        if let last = status.lastUpdate(gameId) { lines.append(L("Last refresh: [\(formatShort(seconds: secondsSince(last)))] ago")) }
        if let preview = status.previews[gameId], let current = preview.currentHuman {
            // "You", name of friend, or null
            let descriptor: String? = current.playerUserId == Multiplayer.userId ? "You"
                : UserSettings.friends.first { $0.id == current.playerUserId }?.name
            var playerText = "{\(preview.currentPlayer)}"
            if let d = descriptor { playerText += "{ }({\(d)})" }
            let currentTurnTime = preview.currentTurnStartTime > 0 ? Int(((Date().timeIntervalSince1970 * 1000 - preview.currentTurnStartTime) / 1000).rounded(.down)) : 0
            var line = "Current Turn: [\(playerText)] since [\(formatShort(seconds: currentTurnTime))] ago"
            if current.turnsPlayedAsHuman > 0 {
                // "+1 to include current turn and avoid div by 0" (Duration.dividedBy: whole seconds, truncated)
                let average = (current.totalTurnTimeSeconds + currentTurnTime) / (current.turnsPlayedAsHuman + 1)
                line += " (average: [\(formatShort(seconds: average))])"
            }
            lines.append(L(line))
            lines.append(L("Time to play the turn: [\(formatShort(seconds: current.playerMinutesBeforeForceResign * 60))]"))
            let playerCivName = preview.civs.first { $0.playerUserId == Multiplayer.userId }?.nation ?? "Unknown"
            lines.append(L("{\(playerCivName)}, \(L(preview.difficulty)), ⏳\(preview.uncivTurns)"))
            if let text = estimateTimeUntilOurTurn(preview, playerCivName: playerCivName) { lines.append(L(text)) }
            lines.append("\(L("Base ruleset:")) \(L(preview.baseRuleset))")
            if !preview.mods.isEmpty { lines.append(L("{Mods:} ") + Ruleset.shownModList(preview.mods)) }
        }
        return lines.joined(separator: "\n")
    }

    /// Unciv 4.22.11 buildDescriptionText.estimateTimeUntilOurTurn (9ee81aafe): with 4+ living human players (4.22.18
    /// 2a88e544f: the spectator not counted) and someone else to move, how many players are still before us - and, once
    /// each has played 5+ turns as a human, the sum of their average turn times (whole seconds, each truncated); with
    /// less data than that only the number of players (4.22.18 9f245a3db)
    static func estimateTimeUntilOurTurn(_ preview: GamePreview, playerCivName: String) -> String? {
        // ignore AIs, spectators, and defeated players
        let players = preview.civs.filter { $0.isAlive == true && $0.isPlayer && $0.civID != "Spectator" }   // Constants.spectator
        let ids = players.map(\.civID)
        let fromIndex = ids.firstIndex(of: preview.currentPlayer) ?? -1
        let untilIndex = ids.firstIndex(of: playerCivName) ?? -1
        if players.count < 4 || playerCivName == preview.currentPlayer || fromIndex == -1 || untilIndex == -1 { return nil }
        // how many players left until our turn (Math.floorMod)
        let n = players.count
        let remaining = ((untilIndex - fromIndex) % n + n) % n
        // don't show time estimate if insufficient data
        if players.contains(where: { $0.turnsPlayedAsHuman < 5 }) { return "There are [\(remaining)] players until our turn" }
        // the player civs from the current one up to us, wrapping around
        let between = Array((Array(players.dropFirst(fromIndex)) + Array(players.prefix(untilIndex))).prefix(remaining))
        let seconds = between.reduce(0) { $0 + $1.totalTurnTimeSeconds / $1.turnsPlayedAsHuman }
        return "There are [\(remaining)] players and an estimated [\(formatShort(seconds: seconds))] until our turn"
    }

    /// Unciv Multiplayer.downloadGame(gameId), what MultiplayerHelpers.loadMultiplayerGame runs behind "Loading latest
    /// game state...": the latest game from the server; the list's preview is updated when the download is newer
    /// (hasNewerGameState: more turns, or another player to move); and UncivGame.loadGame's "You are not allowed to spectate!" check.
    /// A game the list does not hold yet (a deep link to it) is added the way Multiplayer.createGame adds one: uploaded
    /// with its preview, then listed.
    static func downloadGame(_ gameId: String, status: MultiplayerStatus = .shared) async throws -> GameState {
        let state = try await Multiplayer.download(gameId)
        let preview = GamePreview(state)
        if !Multiplayer.knownGames.contains(gameId) {
            try await Multiplayer.upload(state)   // createGame(gameInfo)
            Multiplayer.remember(gameId)
            Multiplayer.savePreviewFile(gameId, preview)
            status.previews[gameId] = preview
        } else if let stored = status.previews[gameId].map({ (turns: $0.uncivTurns, player: $0.currentPlayer) })
                    ?? Multiplayer.previewFile(gameId).map({ (turns: $0.uncivTurns, player: $0.currentPlayer) }),
                  // Unciv hasNewerGameState: more turns - or, since 4.22.8 (8fc2aa6d7), the same turn with another player to move
                  preview.uncivTurns > stored.turns || (preview.uncivTurns == stored.turns && preview.currentPlayer != stored.player) {
            // `onlineGame.preview` - the list's game holds the preview its file had from the start (MultiplayerGamePreview's
            // init loadPreviewFromFile); ours held only what a refresh had fetched this launch, and skipped the update before one
            status.updatePreview(gameId, preview)
        }
        try Multiplayer.checkSpectate(state)
        return state
    }
}

/// Unciv AuthPopup: "Please enter your server password", a password field, a Close button (negative: the request
/// fails) and "Authenticate" (MultiplayerServer.authenticate; a refused password reads "Authentication failed" and
/// the popup stays).
struct AuthPopupView: View {
    let onResult: (Bool) -> Void
    @State private var password = ""
    @State private var header = "Please enter your server password"
    var body: some View {
        ZStack {
            // Unciv Popup.addCloseButton sets clickBehindToClose: a tap behind closes it with authSuccessful(false), unless
            // forbidPopupClickBehindToClose (Popup.kt:268-276, 353-360)
            Color.black.opacity(0.55).ignoresSafeArea().bleedIntoCutout()
                .onTapGesture { guard !UserSettings.neverCloseByTapOutside else { return }; onResult(false) }
            Panel(highlighted: true) {
                VStack(spacing: 12) {
                    Text(L(header)).font(Theme.heading(15)).foregroundStyle(Theme.cream).multilineTextAlignment(.center)
                    SecureField(L("Password"), text: $password).textFieldStyle(.roundedBorder).font(Theme.body)
                    HStack(spacing: 16) {
                        Button(L("Close")) { onResult(false) }.buttonStyle(ThemedButtonStyle(destructive: true, compact: true))
                        // (the button stays enabled while the request runs, as Unciv's: AuthPopup.kt:23-37)
                        Button(L("Authenticate")) {
                            let pw = password
                            Task {
                                var ok = false
                                do { ok = try await Multiplayer.authenticate(password: pw) }
                                catch Multiplayer.MPError.rateLimited(let s) {
                                    // ours only: a /auth refused for coming too soon (Multiplayer.AuthRequestPacer) says so
                                    header = "Server limit reached! Please wait for [\(s)] seconds"; return
                                } catch {}
                                if ok { onResult(true) } else { header = "Authentication failed" }   // `clear(); addComponents(...)`: the same field, its text kept
                            }
                        }.buttonStyle(ThemedButtonStyle(filled: true, compact: true))
                    }
                }
            }
            .frame(maxWidth: 420).padding(20)
        }
    }
}

/// Unciv WorldScreen's online popups: AuthPopup on a MultiplayerAuthException, the failed upload of nextTurn, and
/// loadLatestMultiplayerState's "Loading latest game state..." / "Couldn't download the latest game state!" (Retry,
/// Main menu); and startNewScreenJob's way back to the main menu when UncivGame.loadGame refuses the game.
struct OnlineWorldPopups: ViewModifier {
    @ObservedObject var controller: GameController
    let onQuit: () -> Void
    func body(content: Content) -> some View {
        content
            .overlay { if controller.authRequest != nil { AuthPopupView { controller.answerAuthentication($0) }.zIndex(13) } }
            .overlay { if let m = controller.uploadErrorPopup { MultiplayerMessagePopup(text: m, copyText: controller.uploadErrorCopyable ? m : nil, onClose: { controller.uploadErrorPopup = nil }).zIndex(13) } }
            .overlay { if controller.loadingLatestState { loadingPopup.zIndex(13) } }
            .overlay { if let e = controller.latestStateError { latestStateErrorPopup(e).zIndex(13) } }
            // Unciv loadMultiplayerGame: `loadingGamePopup.reuseWith(message, true)` - the failure, and a close button
            .overlay { if let m = controller.loadGameError { MultiplayerMessagePopup(text: m, onClose: { controller.loadGameError = nil }).zIndex(13) } }
            .onChange(of: controller.mainMenuMessage) { _, m in if m != nil { onQuit() } }
    }
    private var loadingPopup: some View {
        ZStack {
            Color.black.opacity(0.45).ignoresSafeArea().bleedIntoCutout()
            Panel(padding: 16) { HStack(spacing: 10) { ProgressView().tint(Theme.gold); Text(L("Loading latest game state...")).font(Theme.heading(14)) } }
        }
    }
    private func latestStateErrorPopup(_ e: String) -> some View {
        ZStack {
            Color.black.opacity(0.55).ignoresSafeArea().bleedIntoCutout()
            Panel(highlighted: true) {
                VStack(spacing: 12) {
                    Text(e).font(Theme.body).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 16) {
                        Button(L("Main menu")) { controller.latestStateError = nil; onQuit() }.buttonStyle(ThemedButtonStyle(compact: true))
                        Button(L("Retry")) {
                            controller.latestStateError = nil
                            if let g = controller.state.settings.gameId { Task { await controller.loadLatestMultiplayerState(g) } }
                        }.buttonStyle(ThemedButtonStyle(filled: true, compact: true))
                    }
                }
            }.frame(maxWidth: 460).padding(20)
        }
    }
}

/// Unciv Popup with a good-sized label and a Close button (and, for an upload that failed, "Copy to clipboard").
struct MultiplayerMessagePopup: View {
    let text: String
    var copyText: String? = nil
    let onClose: () -> Void
    var body: some View {
        ZStack {
            Color.black.opacity(0.55).ignoresSafeArea().bleedIntoCutout().onTapGesture { if !UserSettings.neverCloseByTapOutside { onClose() } }
            Panel(highlighted: true) {
                VStack(spacing: 12) {
                    Text(text).font(Theme.body).foregroundStyle(Theme.cream).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 16) {
                        if let c = copyText { Button(L("Copy to clipboard")) { UIPasteboard.general.string = c }.buttonStyle(ThemedButtonStyle(compact: true)) }
                        Button(L("Close")) { onClose() }.buttonStyle(ThemedButtonStyle(compact: true))
                    }
                }
            }
            .frame(maxWidth: 460).padding(20)
        }
    }
}

/// Unciv's `Popup(screen).addGoodSizedLabel(text)` while work runs (no way out until it ends), and its
/// `reuseWith(message, true)`: the message and a close button
struct MultiplayerPopupState: Equatable {
    let text: String
    let closable: Bool
}
struct MultiplayerWorkingPopup: View {
    let state: MultiplayerPopupState
    let onClose: () -> Void
    var body: some View {
        if state.closable { MultiplayerMessagePopup(text: state.text, onClose: onClose) }
        else {
            ZStack {
                Color.black.opacity(0.55).ignoresSafeArea().bleedIntoCutout()
                Panel(highlighted: true) {
                    Text(state.text).font(Theme.body).foregroundStyle(Theme.cream).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: 460).padding(20)
            }
        }
    }
}

/// Unciv Popup: its rows centred over the dimmed screen, no title of its own; a tap outside closes it unless the
/// setting forbids (Popup.getBehindClickListener)
struct MultiplayerPopup<Content: View>: View {
    let onDismiss: () -> Void
    /// false for a Popup with no close button (clickBehindToClose is set by addCloseButton only): Save is the way out
    var closesOnTapOutside = true
    @ViewBuilder var content: () -> Content
    /// the rows' own height, measured inside the scroll view
    @State private var rowsHeight: CGFloat = 0
    var body: some View {
        ZStack {
            Color.black.opacity(0.55).ignoresSafeArea().bleedIntoCutout().onTapGesture { if closesOnTapOutside && !UserSettings.neverCloseByTapOutside { onDismiss() } }
            Panel(highlighted: true) {
                // as tall as its rows; scrolled only when they do not fit the screen. (21 Oct: one scroll view capped at the
                // rows' height, where a ViewThatFits switched to its scrolled copy when the keyboard shortened the screen -
                // the text field the keyboard was for was rebuilt there, lost its focus and the keyboard closed at once)
                ScrollView {
                    VStack(spacing: 10) { content() }
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { rowsHeight = $0 }
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(maxHeight: rowsHeight > 0 ? rowsHeight : nil)
            }
            .frame(maxWidth: 520).padding(20)
        }
    }
}
