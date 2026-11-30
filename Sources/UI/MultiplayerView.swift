// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI
import UniformTypeIdentifiers

/// Unciv MultiplayerScreen (a PickerScreen): createMainContent - the game list, then the game-specific actions (Copy game
/// ID, Rename, Skip turn of current player, Resign, Force current player to resign, Delete save), then the general ones
/// (Copy user ID, Add multiplayer game, Friends list, Refresh list), each a column of buttons; "Help" in the top right
/// corner; the selected game's description and "Join game" at the bottom.
struct MultiplayerView: View {
    @Binding var settings: GameSettings
    let onOpen: (GameState) -> Void
    let onClose: () -> Void
    @State private var games = Multiplayer.knownGames
    /// Unciv MultiplayerFiles' game previews, shared with the in-game status popup
    @ObservedObject private var mp = MultiplayerStatus.shared
    /// Unciv MultiplayerScreen: a MultiplayerAuthException opens AuthPopup, and the action runs again once it succeeds
    @State private var authRetry: (() -> Void)? = nil
    @State private var selected: String? = nil
    /// Unciv's `Popup(this).addGoodSizedLabel(Constants.working)` / "Loading latest game state...", and its
    /// `reuseWith(message, true)` - the message with a close button
    @State private var popup: MultiplayerPopupState? = nil
    /// Unciv ToastPopup
    @State private var toast: String? = nil
    @State private var showAdd = false
    @State private var renaming = false
    @State private var renameText = ""
    @State private var confirmResign = false
    @State private var confirmSkip = false
    @State private var confirmForce = false
    @State private var showHelp = false
    @State private var confirmDelete = false
    @State private var showFriends = false
    @State private var askTerms = false

    /// a popup without its close button blocks the screen until the work behind it ends
    private var working: Bool { popup.map { !$0.closable } ?? false }

    var body: some View {
        // Unciv MultiplayerScreen is a PickerScreen: no title, the scrolling top table over the fixed bottom table, whose
        // Close button (setDefaultCloseAction: popScreen, and BACK) sits at its left, the description in the middle and
        // the right side button at its right; "Help" floats in the stage's top right corner
        ZStack {
          Theme.background.ignoresSafeArea()
          VStack(spacing: 0) {
          // the screens' shared title bar (11 Nov): "Help" beside the close button where it floated over the content, the close
          // button here where it stood left of the description (BACK, while no screen or popup of its own lies over it)
          ScreenHeader(title: L("Multiplayer"), onClose: { if !working { onClose() } }) {
              Spacer(minLength: 0)
              Button(L("Help")) { showHelp = true }.buttonStyle(ThemedButtonStyle(compact: true))
          }
          .modifier(ActivationKey(key: showAdd || showFriends || showHelp || renaming || popup != nil || authRetry != nil ? nil : .escape) { if !working { onClose() } })
          VStack(alignment: .leading, spacing: 10) {
            // Unciv selectGame: the game-specific buttons enabled for a selected game (unselectGame disables them); Copy game
            // ID and Join game only with a preview; Resign only when the preview's current player is us; Skip turn and Force
            // resign `isVisible = false` (their cells keep their room) unless we play in the game and its current player has
            // been idle past minutesUntilSkipTurn / their own playerMinutesBeforeForceResign
            let p = selected.flatMap { mp.previews[$0] }
            let mine = p.map { Multiplayer.isMyTurn($0) } ?? false
            // Unciv selectGame: `weAreAPlayer = userId in preview.civilizations.map { it.playerId }`
            let iPlay = p?.civs.contains { $0.playerUserId == Multiplayer.userId } ?? false
            let idle = p.map { Multiplayer.minutesInactive($0) } ?? 0
            let skipVisible = p.map { !mine && iPlay && idle > Double($0.minutesUntilSkipTurn) } ?? false
            // `durationInactive > Duration.ofMinutes(currentPlayerCiv.playerMinutesBeforeForceResign)` - the current
            // player's own pool, not the game's full allowance
            let forceVisible = p.map { !mine && iPlay && idle > Double($0.currentHuman?.playerMinutesBeforeForceResign ?? 0) } ?? false
            // Unciv createMainContent: `mainTable.add(ScrollPane(gameList)).center(); add(gameSpecificActions); add(generalActions)`
            // (PickerScreen: the top table scrolls above the fixed bottom table)
            ScrollView(.vertical) {
            HStack(alignment: .center, spacing: 0) {
                MultiplayerGameList(status: mp, games: games) { selected = $0 }
                    .frame(maxWidth: .infinity)
                // getGameSpecificActionsTable: one button a row, `defaults().pad(10f)` - 20 between, 10 around (Theme.stage)
                VStack(spacing: Theme.stage(20)) {
                    Button(L("Copy game ID")) { if let sel = selected, p != nil { UIPasteboard.general.string = sel; toast = L("Game ID copied to clipboard!") } }.buttonStyle(ThemedButtonStyle(compact: true)).disabled(p == nil)
                    Button(L("Rename")) { if let sel = selected { renameText = Multiplayer.name(of: sel); renaming = true } }.buttonStyle(ThemedButtonStyle(compact: true)).disabled(selected == nil)
                    Button(L("Skip turn of current player")) { confirmSkip = true }.buttonStyle(ThemedButtonStyle(destructive: true, compact: true))
                        .opacity(skipVisible ? 1 : 0).disabled(!skipVisible)
                    Button(L("Resign")) { confirmResign = true }.buttonStyle(ThemedButtonStyle(destructive: true, compact: true)).disabled(!mine)
                    Button(L("Force current player to resign")) { confirmForce = true }.buttonStyle(ThemedButtonStyle(destructive: true, compact: true))
                        .opacity(forceVisible ? 1 : 0).disabled(!forceVisible)
                    Button(L("Delete save")) { confirmDelete = true }.buttonStyle(ThemedButtonStyle(destructive: true, compact: true)).disabled(selected == nil)
                }.padding(Theme.stage(10)).fixedSize()
                // getGeneralActionsTable: Copy user ID, Add multiplayer game, Friends list, Refresh list
                VStack(spacing: Theme.stage(20)) {   // `defaults().pad(10f)` (MultiplayerScreen.kt:102)
                    Button(L("Copy user ID")) { UIPasteboard.general.string = Multiplayer.userId; toast = L("UserID copied to clipboard") }.buttonStyle(ThemedButtonStyle(compact: true))
                    Button(L("Add multiplayer game")) { showAdd = true }.buttonStyle(ThemedButtonStyle(compact: true))
                    Button(L("Friends list")) { showFriends = true }.buttonStyle(ThemedButtonStyle(compact: true))
                    Button(L("Refresh list")) { refresh() }.buttonStyle(ThemedButtonStyle(compact: true))
                }.padding(Theme.stage(10)).fixedSize()
            }
            }
            .frame(maxHeight: .infinity)
            Rectangle().fill(Theme.hairline).frame(height: 1)   // the PickerPane's SplitPane handle
            // Unciv PickerScreen bottom: the description label (MultiplayerHelpers.buildDescriptionText, empty until a game
            // is selected) and the right side button "Join game", enabled for a selected game with a preview
            // (the description scrolls, the bottom table kept to at most about seven lines)
            HStack(alignment: .center, spacing: 10) {
                ScrollView(.vertical) {
                    InlineIcons.text(selected.map { MultiplayerHelpers.descriptionText($0) } ?? "", size: 12).font(Theme.caption).foregroundStyle(Theme.creamDim)
                        .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                }.frame(maxHeight: 96).fixedSize(horizontal: false, vertical: true)
                Button(L("Join game")) { if let sel = selected { joinGame(sel) } }.buttonStyle(ThemedButtonStyle(filled: true)).disabled(p == nil)
            }
          }
          .padding(14)
          }
          .foregroundStyle(Theme.cream)
        }
        .presentationBackground(Theme.bg)
        // Unciv 4X's own (App Store Guideline 1.2): the terms of use are agreed to before the screen talks to the server
        .onAppear { if Moderation.termsAccepted { refresh() } else { askTerms = true } }
        .ugcTerms(isPresented: $askTerms, onAccept: { refresh() }, onDecline: onClose)
        // Unciv's "Working..." and "Loading latest game state..." are popups over the screen (MultiplayerScreen.resignPlayer,
        // skipCurrentPlayerTurn, MultiplayerHelpers.loadMultiplayerGame): nothing else is reached until they close, so no
        // other game is loaded - and the shared ruleset rebuilt - while a resigned or skipped turn is played on its thread
        .interactiveDismissDisabled(working)
        // Unciv MultiplayerScreen help popup: the five lines it shows, in its order, and a Close button. Popups over the
        // screen, not sheets: this view is itself presented as a sheet, and a .sheet presented from inside it (two of them
        // here) locked SwiftUI's layout into a loop as the screen opened - the app hung at 100% CPU on the Multiplayer button.
        .overlay {
            if showHelp {
                MultiplayerPopup(onDismiss: { showHelp = false }) {
                    Text(L("To create a multiplayer game, check the 'multiplayer' toggle in the New Game screen, and for each human player insert that player's user ID.")).font(Theme.body)
                    Text(L("You can assign your own user ID there easily, and other players can copy their user IDs here and send them to you for you to include them in the game.")).font(Theme.body)
                    Text(L("Once you've created your game, the Game ID gets automatically copied to your clipboard so you can send it to the other players.")).font(Theme.body)
                    Text(L("Players can enter your game by copying the game ID to the clipboard, and clicking on the 'Add multiplayer game' button")).font(Theme.body)
                    Text(L("The symbol of your nation will appear next to the game when it's your turn")).font(Theme.body)
                    Button(L("Close")) { showHelp = false }.buttonStyle(ThemedButtonStyle(compact: true)).frame(maxWidth: .infinity)
                }
            }
        }
        // Unciv MultiplayerScreen.createRenameButton: a Popup holding only the "Game name" field (the current name, half the
        // stage wide, fileNameTextFieldFilter) and "Save" (also on Return): changeGameName, the list updated, the game
        // selected under its new name
        .overlay {
            if renaming {
                MultiplayerPopup(onDismiss: { renaming = false }, closesOnTapOutside: false) {
                    TextField(L("Game name"), text: $renameText).textFieldStyle(.roundedBorder).font(Theme.body)
                        .onChange(of: renameText) { _, n in let clean = n.filter { !"/\\:".contains($0) }; if clean != n { renameText = clean } }
                        .onSubmit(saveRename)
                    Button(L("Save"), action: saveRename).buttonStyle(ThemedButtonStyle(compact: true)).frame(maxWidth: .infinity)
                }
            }
        }
        // Unciv MultiplayerScreen: each button names the preview's current player (`preview.currentPlayer`) - Resign as
        // both the civ and who is responsible, Skip and Force resign with getOurCivNameOrPlayerId as the responsible one
        .confirmPopup(L("Are you sure you ([\(mp.previews[selected ?? ""]?.currentPlayer ?? "?")]) want to resign?"), isPresented: $confirmResign) {
            Button(L("Cancel"), role: .cancel) {}
            Button(L("Resign"), role: .destructive) { if let sel = selected, let p = mp.previews[sel] { resignPlayer(sel, preview: p, playerCiv: p.currentPlayer, responsible: p.currentPlayer) } }
        }
        .confirmPopup(L("Are you sure you want to skip the turn of [\(mp.previews[selected ?? ""]?.currentPlayer ?? "?")]?"), isPresented: $confirmSkip) {
            Button(L("Cancel"), role: .cancel) {}
            Button(L("Yes"), role: .destructive) { if let sel = selected, let p = mp.previews[sel] { skipCurrentPlayerTurn(sel, preview: p, playerToSkip: p.currentPlayer, responsible: Multiplayer.ourCivNameOrPlayerId(p)) } }
        }
        .confirmPopup(L("Are you sure you want to force the current player ([\(mp.previews[selected ?? ""]?.currentPlayer ?? "?")]) to resign?"), isPresented: $confirmForce) {
            Button(L("Cancel"), role: .cancel) {}
            Button(L("Yes"), role: .destructive) { if let sel = selected, let p = mp.previews[sel] { resignPlayer(sel, preview: p, playerCiv: p.currentPlayer, responsible: Multiplayer.ourCivNameOrPlayerId(p)) } }
        }
        // Unciv createDeleteButton: deleteGame, then onGameDeleted - the selection goes with the game, the list updates
        .confirmPopup(L("Are you sure you want to delete this save?"), isPresented: $confirmDelete) {
            Button(L("Cancel"), role: .cancel) {}
            Button(L("Delete save"), role: .destructive) { if let s = selected { Multiplayer.forget(s); SaveManager.delete(name: "online-\(s)"); games = Multiplayer.knownGames; selected = nil } }
        }
        .overlay { if showAdd { AddMultiplayerGameScreen(onAdded: { games = Multiplayer.knownGames }, onBack: { showAdd = false }) } }
        .overlay { if showFriends { FriendListPanel(onClose: { showFriends = false }) } }
        .overlay { if let pp = popup { MultiplayerWorkingPopup(state: pp, onClose: { popup = nil }) } }
        .overlay { if authRetry != nil { AuthPopupView { ok in let retry = authRetry; authRetry = nil; if ok { retry?() } } } }
        .overlay { ToastView(text: $toast) }
    }

    private func saveRename() {
        if let sel = selected { Multiplayer.rename(sel, to: renameText); Multiplayer.touchPreviewFile(sel) }   // changeGameName writes the preview anew
        games = Multiplayer.knownGames
        renaming = false
    }

    /// Unciv MultiplayerScreen "Refresh list": Multiplayer.requestUpdate() - every game's preview.
    private func refresh() {
        games = Multiplayer.knownGames
        guard !Multiplayer.serverURL.isEmpty, !games.isEmpty else { return }
        mp.refresh(currentGameId: nil)
    }

    /// Unciv MultiplayerScreen.resignPlayer: "Working...", then the message Multiplayer.resignPlayer returns (the popup
    /// closes when there is none) or LoadGameScreen.getLoadExceptionMessage; a MultiplayerAuthException opens AuthPopup
    /// instead, and a successful authentication runs the resignation again.
    private func resignPlayer(_ gameId: String, preview: GamePreview, playerCiv: String, responsible: String) {
        popup = .init(text: L("Working..."), closable: false)
        Task {
            do {
                let r = try await Multiplayer.resignPlayer(gameId: gameId, previewCurrentPlayer: preview.currentPlayer, playerCivName: playerCiv, responsibleCivNameOrPlayerId: responsible)
                mp.updatePreview(gameId, GamePreview(r.state))   // Unciv game.updatePreview, in sync or not
                popup = r.message.isEmpty ? nil : .init(text: L(r.message), closable: true)
            } catch Multiplayer.MPError.auth {
                popup = nil
                authRetry = { resignPlayer(gameId, preview: preview, playerCiv: playerCiv, responsible: responsible) }
            } catch { popup = .init(text: MultiplayerHelpers.loadExceptionMessage(error), closable: true) }
        }
    }
    /// Unciv MultiplayerScreen.skipCurrentPlayerTurn: as resignPlayer, with Multiplayer.skipCurrentPlayerTurn's message.
    private func skipCurrentPlayerTurn(_ gameId: String, preview: GamePreview, playerToSkip: String, responsible: String) {
        popup = .init(text: L("Working..."), closable: false)
        Task {
            do {
                let r = try await Multiplayer.skipCurrentPlayerTurn(gameId: gameId, previewCurrentPlayer: preview.currentPlayer, playerCivName: playerToSkip, responsibleCivNameOrPlayerId: responsible)
                if let st = r.state { mp.updatePreview(gameId, GamePreview(st)) }
                popup = r.message.map { .init(text: L($0), closable: true) }
            } catch Multiplayer.MPError.auth {
                popup = nil
                authRetry = { skipCurrentPlayerTurn(gameId, preview: preview, playerToSkip: playerToSkip, responsible: responsible) }
            } catch { popup = .init(text: MultiplayerHelpers.loadExceptionMessage(error), closable: true) }
        }
    }

    /// Unciv MultiplayerScreen.setupRightSideButton (MultiplayerScreen.kt:76-98): the preview's base ruleset and mods
    /// (GameParameters.getModsAndBaseRuleset) that this installation does not have are downloaded first
    /// (LoadGameScreen.loadMissingMods) - a toast "[name] Downloaded!" for each, then the rulesets are read again and the
    /// game is loaded; a failure is the toast of getLoadExceptionMessage. Nothing else waits on the downloads. Ours
    /// loaded at once and the load failed on the missing mods.
    private func joinGame(_ id: String) {
        guard let p = mp.previews[id] else { return }
        Task { @MainActor in await Self.joinGame(id, preview: p, toast: { toast = $0 }, open: { open(id) }) }
    }
    static func joinGame(_ id: String, preview p: GamePreview, toast: @escaping @MainActor (String) -> Void, open: @escaping @MainActor () -> Void) async {
        let missingMods = missingMods(baseRuleset: p.baseRuleset, mods: p.mods)
        if missingMods.isEmpty { return open() }
        do {
            try await ModDownloader.loadMissingMods(missingMods, onModDownloaded: { toast(L("[\($0)] Downloaded!")) },
                                                    onCompleted: { Ruleset.reloadRulesets(); open() })
        } catch { toast(MultiplayerHelpers.loadExceptionMessage(error)) }
    }
    /// Unciv `getModsAndBaseRuleset().filter { !RulesetCache.containsKey(it) }`: the base ruleset first, then the mods,
    /// each once, that are neither a shipped ruleset nor an installed mod
    static func missingMods(baseRuleset: String, mods: [String]) -> [String] {
        var names: [String] = [baseRuleset]
        for m in mods where !names.contains(m) { names.append(m) }
        let known = Set(Ruleset.builtinBaseRulesets + Ruleset.availableMods())
        return names.filter { !known.contains($0) }
    }
    /// Unciv MultiplayerHelpers.loadMultiplayerGame: a "Loading latest game state..." popup, Multiplayer.downloadGame (the
    /// newer preview, the spectate check), else the load exception in the popup with its close button.
    private func open(_ id: String) {
        popup = .init(text: L("Loading latest game state..."), closable: false)
        Task {
            do { let st = try await MultiplayerHelpers.downloadGame(id); popup = nil; onOpen(st) }
            catch { popup = .init(text: MultiplayerHelpers.loadExceptionMessage(error), closable: true) }
        }
    }
}

/// Unciv AddMultiplayerGameScreen (a PickerScreen of its own over MultiplayerScreen): "GameID", the id field with "Paste
/// gameID from clipboard" beside it, "Game name" and its field; the close button reads "Back", the right side button
/// "Save game" (always enabled, also on Return). An id that is no UUID toasts "Invalid game ID!"; otherwise "Working...",
/// Multiplayer.addGame(gameId, name.trim()), then the popup closes, the screen pops and the list updates - a failure
/// shows LoadGameScreen.getLoadExceptionMessage in the popup.
struct AddMultiplayerGameScreen: View {
    let onAdded: () -> Void
    let onBack: () -> Void
    @ObservedObject private var mp = MultiplayerStatus.shared
    @State private var gameId = ""
    @State private var gameName = ""
    @State private var popup: MultiplayerPopupState? = nil
    @State private var toast: String? = nil
    private var working: Bool { popup.map { !$0.closable } ?? false }
    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            VStack(spacing: 0) {
                ScrollView {
                    VStack(spacing: 0) {
                        Text(L("GameID")).font(Theme.body)
                        HStack(spacing: 0) {
                            TextField(L("GameID"), text: $gameId).textFieldStyle(.roundedBorder).autocorrectionDisabled().textInputAutocapitalization(.never).font(Theme.body)
                                .padding(10)
                            Button(L("Paste gameID from clipboard")) { gameId = UIPasteboard.general.string ?? "" }.buttonStyle(ThemedButtonStyle(compact: true))
                        }.padding(.bottom, 30)
                        Text(L("Game name")).font(Theme.body)
                        TextField(L("Game name"), text: $gameName).textFieldStyle(.roundedBorder).font(Theme.body).onSubmit(save)
                            .frame(maxWidth: 360).padding(10).padding(.bottom, 20)
                    }
                    .frame(maxWidth: 560).padding(.top, 20).frame(maxWidth: .infinity)
                }
                Rectangle().fill(Theme.hairline).frame(height: 1)
                // PickerPane.bottomTable: the close button, the (empty) description, the right side button
                HStack {
                    Button(L("Back")) { if !working { onBack() } }.buttonStyle(ThemedButtonStyle(compact: true))
                    Spacer()
                    Button(L("Save game"), action: save).buttonStyle(ThemedButtonStyle(filled: true, compact: true))
                }.padding(10)
            }
            .foregroundStyle(Theme.cream)
        }
        .overlay { if let pp = popup { MultiplayerWorkingPopup(state: pp, onClose: { popup = nil }) } }
        .overlay { ToastView(text: $toast) }
    }
    private func save() {
        guard !working else { return }
        guard let id = IdChecker.checkAndReturnUuiId(gameId), IdChecker.isUUID(id) else { toast = L("Invalid game ID!"); return }
        let name = gameName.trimmingCharacters(in: .whitespaces)
        popup = .init(text: L("Working..."), closable: false)
        Task {
            do {
                let preview = try await Multiplayer.join(gameId: id)
                Multiplayer.rename(id, to: name)   // Unciv addGame(gameId, gameName): saved under the name given, else the id
                mp.previews[id] = preview
                popup = nil; onAdded(); onBack()   // popup.close(), game.popScreen(), gameList.update()
            } catch { popup = .init(text: MultiplayerHelpers.loadExceptionMessage(error), closable: true) }
        }
    }
}

/// Unciv FriendList (settings.multiplayer.friendList): add checks every listed friend in order - the name first, then
/// the id - before the empty name, the empty id and our own id; edit removes the friend and appends the edited one (it
/// moves to the end); delete removes it. Friends are matched by value, as Unciv's data class Friend is.
enum FriendList {
    enum ErrorType { case noError, name, id, noName, noId, yourself }
    typealias Friend = (name: String, id: String)
    static func add(_ name: String, _ playerId: String) -> ErrorType {
        var list = UserSettings.friends
        for f in list {
            if f.name == name { return .name } else if f.id == playerId { return .id }
        }
        if name.isEmpty { return .noName } else if playerId.isEmpty { return .noId } else if playerId == Multiplayer.userId { return .yourself }
        list.append((name: name, id: playerId))
        UserSettings.friends = list
        return .noError
    }
    static func edit(_ friend: Friend, name: String, playerId: String) {
        var list = UserSettings.friends
        if let i = list.firstIndex(where: { $0.name == friend.name && $0.id == friend.id }) { list.remove(at: i) }
        list.append((name: name, id: playerId))
        UserSettings.friends = list
    }
    static func delete(_ friend: Friend) {
        var list = UserSettings.friends
        if let i = list.firstIndex(where: { $0.name == friend.name && $0.id == friend.id }) { list.remove(at: i) }
        UserSettings.friends = list
    }
    static func isNameInList(_ name: String) -> Bool { UserSettings.friends.contains { $0.name == name } }
    static func isIdInList(_ id: String) -> Bool { UserSettings.friends.contains { $0.id == id } }
}

/// Unciv ViewFriendsListScreen (a PickerScreen without its right side button): the friends' names as buttons in a
/// scroll pane two thirds of the stage high, "Add friend" and "Edit friend" (disabled until a friend is clicked, and again
/// once it opened the edit screen) beside it; "Help" in the stage's top right corner; "Close" at the bottom. A friend
/// clicked is not marked in the list. Add friend and Edit friend push AddFriendScreen / EditFriendScreen, whose way back
/// refreshes the list.
struct FriendListPanel: View {
    let onClose: () -> Void
    @State private var friends = UserSettings.friends
    @State private var selected: Int? = nil
    @State private var editEnabled = false
    @State private var showHelp = false
    @State private var adding = false
    @State private var editing: FriendList.Friend? = nil
    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            VStack(spacing: 0) {
                HStack { Spacer(); Button(L("Help")) { showHelp = true }.buttonStyle(ThemedButtonStyle(compact: true)) }.padding(10)
                HStack(alignment: .center, spacing: 0) {
                    ScrollView(.vertical) {
                        VStack(spacing: Theme.stage(10)) {   // friendsTable: `padBottom(10f)` each
                            ForEach(Array(friends.enumerated()), id: \.offset) { i, f in
                                Button(f.name) { selected = i; editEnabled = true }.buttonStyle(ThemedButtonStyle(compact: true))
                            }
                        }
                    }
                    .fixedSize(horizontal: true, vertical: false)   // the scroll pane as wide as the names, the main table centred
                    // rightSideTable: `defaults().fillX().pad(20f)`, Add friend `padBottom(10f)`, Edit friend `padBottom(30f)`
                    // (ViewFriendsListScreen.kt:52-64): each cell its own pads, which libGDX adds - 20 around the Add button but 10
                    // under it, 20 above Edit and 30 under it: 30 between the two (Theme.stage)
                    VStack(spacing: 0) {
                        Button(L("Add friend")) { adding = true }.buttonStyle(ThemedButtonStyle(compact: true)).frame(maxWidth: .infinity)
                            .padding(.top, Theme.stage(20)).padding(.bottom, Theme.stage(10))
                        Button(L("Edit friend")) {
                            if let i = selected, friends.indices.contains(i) { editing = friends[i] }
                            editEnabled = false
                        }.buttonStyle(ThemedButtonStyle(compact: true)).frame(maxWidth: .infinity).disabled(!editEnabled)
                            .padding(.top, Theme.stage(20)).padding(.bottom, Theme.stage(30))
                    }.padding(.horizontal, Theme.stage(20)).fixedSize()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                Rectangle().fill(Theme.hairline).frame(height: 1)
                HStack { Button(L("Close"), action: onClose).buttonStyle(ThemedButtonStyle(compact: true)); Spacer() }.padding(10)
            }
            .foregroundStyle(Theme.cream)
        }
        .overlay {
            if showHelp {
                MultiplayerPopup(onDismiss: { showHelp = false }) {
                    Text(L("To add a friend, ask him to send you his player ID.\nClick the 'Add friend' button.\nInsert his player ID and a name for him.\nThen click the 'Add friend' button again.\n\nAfter that you will see him in your friends list.\n\nA new button will appear when creating a new\nmultiplayer game, which allows you to select your friend.")).font(Theme.body).multilineTextAlignment(.center)
                    Button(L("Close")) { showHelp = false }.buttonStyle(ThemedButtonStyle(compact: true))
                }
            }
        }
        .overlay { if adding { FriendEditScreen(friend: nil, onBack: { adding = false; refresh() }) } }
        .overlay { if let f = editing { FriendEditScreen(friend: f, onBack: { editing = nil; refresh() }) } }
    }
    /// refreshFriendsList: the buttons made anew (the selected friend stays the one Edit friend would open)
    private func refresh() { friends = UserSettings.friends }
}

/// Unciv AddFriendScreen (friend nil) and EditFriendScreen: "Friend name" and its field (hint "Please input a name for
/// your friend!"), "Player ID" and its field with "Paste player ID from clipboard" (the edit screen's reads "Player ID
/// from clipboard") beside it, the edit screen's red "Delete" (ConfirmPopup "Are you sure you want to delete this
/// friend?" / "Delete", then back); "Back", and the right side button "Add friend" / "Save". Every refusal is a toast.
struct FriendEditScreen: View {
    let friend: FriendList.Friend?
    let onBack: () -> Void
    @State private var name: String
    @State private var playerId: String
    @State private var toast: String? = nil
    @State private var confirmDelete = false
    init(friend: FriendList.Friend?, onBack: @escaping () -> Void) {
        self.friend = friend; self.onBack = onBack
        _name = State(initialValue: friend?.name ?? ""); _playerId = State(initialValue: friend?.id ?? "")
    }
    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            VStack(spacing: 0) {
                ScrollView {
                    VStack(spacing: 0) {
                        Text(L("Friend name")).font(Theme.body)
                        TextField(L("Please input a name for your friend!"), text: $name).textFieldStyle(.roundedBorder).font(Theme.body)
                            .frame(maxWidth: 360).padding(10).padding(.bottom, 20)
                        Text(L("Player ID")).font(Theme.body)
                        HStack(spacing: 0) {
                            TextField(L("Please input a player ID for your friend!"), text: $playerId).textFieldStyle(.roundedBorder).autocorrectionDisabled().textInputAutocapitalization(.never).font(Theme.body)
                                .padding(10)
                            Button(L(friend == nil ? "Paste player ID from clipboard" : "Player ID from clipboard")) { playerId = UIPasteboard.general.string ?? "" }.buttonStyle(ThemedButtonStyle(compact: true))
                        }.padding(.bottom, 30)
                        if friend != nil {
                            Button(L("Delete")) { confirmDelete = true }.buttonStyle(ThemedButtonStyle(destructive: true, compact: true))   // `color = Color.RED`
                        }
                    }
                    .frame(maxWidth: 560).padding(.top, 20).frame(maxWidth: .infinity)
                }
                Rectangle().fill(Theme.hairline).frame(height: 1)
                HStack {
                    Button(L("Back"), action: onBack).buttonStyle(ThemedButtonStyle(compact: true))
                    Spacer()
                    Button(L(friend == nil ? "Add friend" : "Save"), action: save).buttonStyle(ThemedButtonStyle(filled: true, compact: true))
                }.padding(10)
            }
            .foregroundStyle(Theme.cream)
        }
        .overlay { ToastView(text: $toast) }
        .confirmPopup(L("Are you sure you want to delete this friend?"), isPresented: $confirmDelete) {
            Button(L("Cancel"), role: .cancel) {}
            Button(L("Delete"), role: .destructive) { if let f = friend { FriendList.delete(f) }; onBack() }
        }
    }
    private func save() {
        guard let f = friend else {
            // AddFriendScreen.rightSideButton
            guard let parsed = IdChecker.checkAndReturnPlayerUuid(playerId), IdChecker.isUUID(parsed.playerID) else { toast = L("Player ID is incorrect"); return }
            if name.isEmpty && !parsed.name.isEmpty { name = parsed.name }
            switch FriendList.add(name, playerId) {   // the field's text as it is, not the parsed id
            case .name: toast = L("Friend name is already in your friends list!")
            case .id: toast = L("Player ID is already in your friends list!")
            case .noName: toast = L("You have to write a name for your friend!")
            case .noId: toast = L("You have to write an ID for your friend!")
            case .yourself: toast = L("You cannot add your own player ID in your friend list!")
            case .noError: onBack()
            }
            return
        }
        // EditFriendScreen.rightSideButton: no edit goes back (`goBack(); return@onClick` since 4.22.17, d58c11bb9 - before
        // it the duplicate checks only toasted on the screen already left); a name and an id both already listed is "Player name already used!" (its
        // "Player ID already used!" check asks the same and is never reached); then the id check, the name taken from
        // the id's link when left empty, and FriendList.edit
        if f.name == name && f.id == playerId { onBack(); return }
        if FriendList.isNameInList(name) && FriendList.isIdInList(playerId) { toast = L("Player name already used!"); return }
        guard let parsed = IdChecker.checkAndReturnPlayerUuid(playerId), IdChecker.isUUID(parsed.playerID) else { toast = L("Player ID is incorrect"); return }
        if name.isEmpty && !parsed.name.isEmpty { name = parsed.name }
        FriendList.edit(f, name: name, playerId: playerId)
        onBack()
    }
}

/// Unciv GameList: a GameDisplay per game - games where it is our turn first, then by name (GameDisplay.compareTo) -
/// padded 10 above and below. A GameDisplay is the status indicators - the turn indicator (OtherIcons/ExclamationMark)
/// while it is our turn, the error indicator (StatIcons/Malcontent) after a failed update, the refresh indicator
/// (EmojiIcons/Turn) while one runs - then a TextButton with the game's name; a click anywhere on it selects the game.
/// The list marks no selection: the picked game shows only in the description below.
struct MultiplayerGameList: View {
    @ObservedObject var status: MultiplayerStatus
    var games: [String] = Multiplayer.knownGames
    let onSelected: (String) -> Void
    /// Unciv GameList.update: `children.sort()` only when the list is rebuilt (the screen opened, a game added, renamed or
    /// deleted); a poll's update event only changes a game's indicators, so a game whose turn came does not jump up
    @State private var order: [String]? = nil
    var body: some View {
        let shown = order.map { o in o.filter(games.contains) + games.filter { !o.contains($0) } } ?? Multiplayer.sortedGames(games, previews: status.previews)
        VStack(spacing: Theme.stage(5)) {   // GameDisplay `padBottom(5f)`
            ForEach(shown, id: \.self) { g in
                let mine = status.previews[g].map { Multiplayer.isMyTurn($0) } ?? false
                HStack(spacing: 0) {
                    // createIndicator: the image 50 x 50 in a Container with padRight(5)
                    if mine { indicator("ExclamationMark", "OtherIcons", "exclamationmark") }
                    if status.refreshErrors[g] != nil { indicator("Malcontent", "StatIcons", "exclamationmark.triangle.fill") }
                    if status.updating.contains(g) { indicator("Turn", "EmojiIcons", "hourglass") }
                    Button(Multiplayer.name(of: g)) { onSelected(g) }.buttonStyle(ThemedButtonStyle(compact: true))
                }
                .contentShape(Rectangle()).onTapGesture { onSelected(g) }
            }
        }.padding(.vertical, Theme.stage(10)).frame(maxWidth: .infinity)   // GameList `padTop(10f)`, `padBottom(10f)`
        .onAppear { order = Multiplayer.sortedGames(games, previews: status.previews) }
        .onChange(of: games) { _, g in order = Multiplayer.sortedGames(g, previews: status.previews) }
    }
    private func indicator(_ name: String, _ folder: String, _ fallback: String) -> some View {
        ArtIcon(name: name, folder: folder, fallback: fallback, size: 26).padding(.trailing, 5)
    }
}
