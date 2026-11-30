// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI

/// Unciv MainMenuScreen: Resume, Quickstart, Start new game, Load game, Multiplayer, Map editor, Mods, Options; "?" opens the Civilopedia.
struct MainMenuView: View {
    let onStart: (GameState) -> Void
    /// A message brought back to the main menu (Unciv's ToastPopup on the MainMenuScreen a refused load goes to)
    var message: Binding<String?> = .constant(nil)
    @State private var showNewGame = false
    @State private var showLoad = false
    @State private var showOnline = false
    @State private var showEditor = false
    @State private var showMods = false
    @State private var showOptions = false
    @State private var optionsWithDebug = false
    /// The long press on Options opened it with the Debug tab; its lift is no tap (uncivLongPress)
    @State private var optionsLongPressFired = false
    @State private var showCivilopedia = false
    @State private var showAbout = false
    @State private var loadError: String? = nil
    @State private var hasAutosave = SaveManager.hasAutosave
    @State private var busy = false
    @State private var newGameSettings = GameSettings()
    @Environment(\.scenePhase) private var scenePhase

    /// The window has room for the tablet layout (Theme.isLargeWindow): read on every layout, as folding changes it
    private static var tablet: Bool { Theme.isLargeWindow }
    /// Unciv MainMenuScreen.getMenuButton: the OtherIcons image beside the text, the same for every button (Resume
    /// included - it is not singled out)
    private static func menuLabel(_ text: String, _ icon: String, _ fallback: String) -> some View {
        Label { Text(L(text)) } icon: { ArtIcon(name: icon, folder: "OtherIcons", fallback: fallback, size: 20) }
    }

    var body: some View {
        ZStack {
            // our own backdrop (MainMenuBackdrop): the drifting world holds still while a screen covers the menu or the app
            // is not in front
            MainMenuBackdrop(animating: scenePhase == .active && !coveredByScreen, buttonColumn: 300 + 16)   // the column's width and .padding()
            HStack(spacing: 20) {
                VStack(spacing: 12) {
                    HStack {
                        // Unciv MainMenuScreen.getCivilopediaRuleset: the last game setup's ruleset (base and mods), else the default base
                        Button { openCivilopedia() } label: {
                            Text("?").font(Theme.title(20)).foregroundStyle(Theme.gold).frame(width: 40, height: 40).background(Circle().fill(Theme.panelDark)).overlay(Circle().stroke(Theme.hairline, lineWidth: 1))
                        }
                        Spacer()
                    }
                    Spacer()
                    MainMenuBrandingHeader(tablet: Self.tablet, onAbout: { showAbout = true })
                    Spacer()
                    MainMenuBrandingFooter(onAbout: { showAbout = true })
                }
                .frame(maxWidth: .infinity)
                // a tablet's stage is taller than a phone's (4:3): the column stands in the middle of it, as Unciv's centred
                // menu column does, instead of at the top with the lower half empty
                GeometryReader { g in
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 8) {
                        if hasAutosave {
                            Button { resume() } label: { Self.menuLabel("Resume", "Resume", "play.fill") }.buttonStyle(ThemedButtonStyle())
                        }
                        Button { quickstart() } label: { Self.menuLabel("Quickstart", "Quickstart", "bolt.fill") }.buttonStyle(ThemedButtonStyle())
                        Button { newGameSettings = MainMenuView.setupForNewGame(); showNewGame = true } label: { Self.menuLabel("Start new game", "New", "globe.europe.africa.fill") }.buttonStyle(ThemedButtonStyle())
                        Button { showLoad = true } label: { Self.menuLabel("Load game", "Load", "tray.and.arrow.down.fill") }.buttonStyle(ThemedButtonStyle())
                        Button { showOnline = true } label: { Self.menuLabel("Multiplayer", "Multiplayer", "antenna.radiowaves.left.and.right") }.buttonStyle(ThemedButtonStyle()).comingSoon(place: "main_menu")
                        Button { showEditor = true } label: { Self.menuLabel("Map editor", "MapEditor", "paintbrush.pointed.fill") }.buttonStyle(ThemedButtonStyle())
                        Button { showMods = true } label: { Self.menuLabel("Mods", "Mods", "shippingbox.fill") }.buttonStyle(ThemedButtonStyle()).comingSoon(mods: true, place: "main_menu")
                        Button {
                            if optionsLongPressFired { optionsLongPressFired = false; return }   // the lift after a long press is no tap
                            optionsWithDebug = false; showOptions = true
                        } label: { Self.menuLabel("Options", "Options", "gearshape.fill") }.buttonStyle(ThemedButtonStyle())
                            .uncivLongPress(fired: $optionsLongPressFired) { optionsWithDebug = true; showOptions = true }   // Unciv optionsTable.onLongPress
                    }.padding(.vertical, 4)
                    .frame(minHeight: Self.tablet ? g.size.height : 0)
                }
                }
                .frame(width: 300)
            }.padding()
        }
        .overlay { if UserSettings.enableEasterEggs, let holiday = HolidayDates.holiday() { EasterEggFloatingArt(holiday: holiday).allowsHitTesting(false) } }
        .background(MainMenuKeyboardShortcuts(onResume: hasAutosave ? { resume() } : nil, onQuickstart: { quickstart() },
                                              onNewGame: { newGameSettings = MainMenuView.setupForNewGame(); showNewGame = true }, onLoad: { showLoad = true },
                                              onMultiplayer: { if !StoreBuild.onlineAndModsComingSoon { showOnline = true } }, onEditor: { showEditor = true },
                                              onMods: { if !StoreBuild.onlineAndModsComingSoon { showMods = true } },
                                              onOptions: { optionsWithDebug = false; showOptions = true },   // Unciv's Options binding: openOptionsPopup() with no Debug page
                                              onCivilopedia: { openCivilopedia() }))
        .overlay { LoadingOverlay(active: busy) }   // Unciv QuickSave.autoLoadGame: LoadingPopup
        // Unciv MainMenuScreen: what fails to start or resume is a ToastPopup (quickstartNewGame, QuickSave.autoLoadGame)
        .overlay { ToastView(text: $loadError) }
        .foregroundStyle(Theme.cream)
        // Unciv MainMenuScreen's init: SoundPlayer.initializeForMainMenu() - the sound cache checked against the mods, the
        // effects preloaded again in the background when they changed
        .onAppear { hasAutosave = SaveManager.hasAutosave; Audio.shared.initializeForMainMenu(); if let m = message.wrappedValue { loadError = m; message.wrappedValue = nil }
            // Unciv MainMenuScreen's init: ImageGetter.setNewRuleset(RulesetCache.getVanillaRuleset()) (MainMenuScreen.kt:131-133),
            // every time and not only when the mods change - the visual mods' images are loaded and the tilesets' configs
            // assembled (ImageGetter.kt:64-91), so a permanent visual mod's tileset is drawn after a restart as well. Ours
            // loads them for the active ruleset's mods, which a game's load then compares its own against
            // (Ruleset.activate, as setNewRuleset's ignoreIfModsAreEqual in UncivGame.initializeResources)
            Art.shared.reloadModRoots(mods: Ruleset.shared.mods)
            if LaunchOptions.opensNewGameScreen { newGameSettings = MainMenuView.setupForNewGame(); showNewGame = true }
            // `--screenshot-scene multiplayer / options`: the screen over the main menu (StoreShots)
            if StoreShots.request?.scene == "multiplayer" { showOnline = true }
            if StoreShots.request?.scene == "options" { showOptions = true }
            if StoreShots.request?.scene == "mods" { showMods = true }
            if StoreShots.request?.scene == "editor" { showEditor = true }
            if StoreShots.request?.scene == "loadgame" { showLoad = true }
            // `--screenshot-scene quickstart`: the Quickstart button's action, the world screen it opens snapped
            if StoreShots.request?.scene == "quickstart", !StoreShots.quickstarted { StoreShots.quickstarted = true; quickstart(); StoreShots.snapLater("quickstart"); StoreShots.reportQuickstart() } }
        .onChange(of: message.wrappedValue) { _, m in if let m { loadError = m; message.wrappedValue = nil } }
        .fullScreenCover(isPresented: $showNewGame) { NewGameScreen(initial: newGameSettings, fromSettings: true, onStart: { s in showNewGame = false; onStart(s) }, onClose: { showNewGame = false }).onStage().immersiveSystemUI() }
        .fullScreenCover(isPresented: $showLoad) { LoadGameScreen(onLoad: { s in showLoad = false; onStart(s) }, onClose: { showLoad = false }).onStage().immersiveSystemUI() }
        .fullScreenCover(isPresented: $showEditor) { MapEditorView(onClose: { showEditor = false }).onStage().immersiveSystemUI() }
        .stageSheet(isPresented: $showMods) { ModManagerView(onClose: { showMods = false }).immersiveSystemUI() }
        .stageSheet(isPresented: $showOnline) { MultiplayerView(settings: $newGameSettings, onOpen: { s in showOnline = false; onStart(s) }, onClose: { showOnline = false }).immersiveSystemUI() }
        .stageSheet(isPresented: $showOptions) { OptionsView(controller: nil, withDebug: optionsWithDebug, onLoadGame: { s in showOptions = false; onStart(s) }, onClose: { showOptions = false }).immersiveSystemUI() }
        .stageSheet(isPresented: $showCivilopedia) { CivilopediaScreen(ruleset: Ruleset.shared, onClose: { showCivilopedia = false }).immersiveSystemUI() }
        .stageSheet(isPresented: $showAbout) { AboutView(onClose: { showAbout = false }).immersiveSystemUI() }
        .screenShown("main_menu")
        // Unciv 4X's own: Game Center's sign-in sheet, if it asks for one, once in the app's life over the main menu
        .onAppear { GameCenter.mainMenu(true) }
        .onDisappear { GameCenter.mainMenu(false) }
    }

    /// A screen or sheet is open over the menu
    private var coveredByScreen: Bool {
        showNewGame || showLoad || showOnline || showEditor || showMods || showOptions || showCivilopedia || showAbout
    }

    /// Unciv MainMenuScreen.getCivilopediaRuleset: the last game setup's ruleset (base and mods), else the default base
    private func openCivilopedia() {
        if let last = UserSettings.lastGameSetup { Ruleset.activate(mods: last.mods, baseRuleset: last.baseRuleset) }
        else { Ruleset.activate(mods: [], baseRuleset: Ruleset.baseRulesetName) }
        showCivilopedia = true
    }

    /// Unciv GameSetupInfo.fromSettings: start from the remembered setup (lastGameSetup) with a fresh seed. The
    /// GameParameters.clone keeps the online flag (and the seats' player IDs, which only NewGameScreen's
    /// PlayerPickerTable wipes); the game id belongs to the game, not the parameters.
    /// Unciv 4X's guided first game (FirstGameGuide), started by the introduction's "Start with the tutorial": Unciv's fresh
    /// quickstart setup (Rectangular, wrapping, espionage on) on the easiest difficulty and a small map, offline, every
    /// selectable victory. Nil when the game cannot be started (the main menu follows).
    static func guidedFirstGame() -> GameState? {
        var s = GameSettings()
        s.difficulty = "Settler"; s.mapSizeName = "Small"
        s.mapShape = "Rectangular"; s.worldWrap = true; s.espionageEnabled = true; s.isOnline = false
        if let r = try? Ruleset(named: s.baseRuleset, mods: s.mods) {
            if !r.difficulties.contains(where: { $0.name == s.difficulty }), let first = r.difficulties.first { s.difficulty = first.name }
            s.victoryTypes = Set(r.selectableVictories.map(\.name))
        }
        guard let state = try? GameState.newGame(settings: s) else { return nil }
        GameEvents.post(.gameStarted(state, source: "guided"))
        return state
    }

    static func setupForNewGame(defaultDifficulty: String? = nil) -> GameSettings {
        guard var s = UserSettings.lastGameSetup else {
            // Unciv GameSetupInfo.fromSettings: with nothing remembered, espionage is on and the map wraps.
            var fresh = GameSettings()
            if let d = defaultDifficulty { fresh.difficulty = d }
            fresh.mapShape = "Rectangular"; fresh.worldWrap = true; fresh.espionageEnabled = true
            return fresh
        }
        s.seed = 0; s.gameId = nil
        if s.players.isEmpty { s.players = GameSettings().players }
        return s
    }

    /// Unciv MainMenuScreen.resumeGame → QuickSave.autoLoadGame: load the latest autosave; an online game is then
    /// checked against the server first (Multiplayer.downloadGame(gameInfo)) - the autosave is opened only while
    /// the server's preview has the same current player and turn (hasLatestGameState), otherwise the server's game is
    /// downloaded and opened (downloadGame(gameId): the list's preview updated when newer). A failure is the load
    /// exception's message. Ours always opened the autosave, so an online turn resumed from a stale autosave was
    /// played again and uploaded over the server's newer game.
    private func resume() {
        busy = true; loadError = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            let saved: GameState
            do { saved = try SaveManager.loadLatestAutosave() } catch {
                loadError = SaveManager.loadExceptionMessage(error, primary: "Cannot resume game!").text; busy = false; return
            }
            GameEvents.post(.gameLoaded(saved, source: "resume"))
            guard saved.settings.isOnline, let gameId = saved.settings.gameId else { busy = false; onStart(saved); return }
            Task {
                do {
                    let preview = try await Multiplayer.downloadPreview(gameId)
                    if Multiplayer.hasLatestGameState(saved, preview) { busy = false; onStart(saved); return }
                    let latest = try await MultiplayerHelpers.downloadGame(gameId)
                    busy = false; onStart(latest)
                } catch {
                    loadError = SaveManager.loadExceptionMessage(error).text; busy = false
                }
            }
        }
    }

    /// Unciv MainMenuScreen.quickstartNewGame: a "Working..." ToastPopup, then last setup, difficulty Chieftain, random
    /// nation, start at once; a failure is another ToastPopup after it - an UncivShowableException worded by
    /// LoadGameScreen.getLoadExceptionMessage, anything else "Cannot start game with the default new game parameters!"
    /// (MainMenuScreen.kt:338-378). No LoadingPopup.
    private func quickstart() {
        loadError = L("Working...")
        let errorText = L("Cannot start game with the default new game parameters!")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            // Unciv MainMenuScreen.quickstartNewGame passes Chieftain as the *default* difficulty, which
            // fromSettings applies only when there is no remembered setup - a remembered Immortal stays Immortal.
            var s = MainMenuView.setupForNewGame(defaultDifficulty: "Chieftain")
            // Unciv quickstartNewGame keeps the remembered setup's online flag (GameSetupInfo.fromSettings copies lastGameSetup
            // whole, GameSetupInfo.kt:34-36) and only loads the game GameStarter made: nothing is uploaded, so the world screen
            // waits for a server state that never comes - a game locked for good ("Waiting for [our civ]..."). A deliberate
            // deviation (decided 19 Oct): Quickstart always starts an offline game; an online game is started from New game.
            s.isOnline = false
            // Unciv has no step making a seat human: with none, GameStarter's GameInfo.setTransients throws on
            // `civilizations.first { it.isHuman() }` (GameInfo.kt:779-783) and quickstartNewGame shows its toast - ours made
            // the first seat human and started
            if !s.players.isEmpty, !s.players.contains(where: { $0.isHuman }) {
                loadError = errorText; return
            }
            // A remembered custom-map setup cannot be quickstarted in Unciv: fromSettings copies it through
            // GameSetupInfo(setup), which leaves the @Transient mapFile null while mapParameters.name keeps the map's name,
            // so GameStarter's `MapSaver.loadMap(gameSetupInfo.mapFile!!)` throws and quickstartNewGame shows its toast -
            // ours loaded the remembered map again and started on it. The name is what counts (`if (mapParameters.name != "")`,
            // GameStarter.kt:78): the map editor keeps it beside a generated type after a game on a map file
            if s.mapMainType == "Custom" || !s.mapParametersName.isEmpty {
                loadError = errorText; return
            }
            // Departure (decided 11 October 2026, MIRROR.md): a remembered type "Custom" with no map name - a Random
            // Generated game an earlier build started right after Custom - generates in Unciv as that unknown type, a map
            // of land only (MapOptionsTable.kt:35-36); ours takes the New Game list's first type, as its box shows
            if s.mapType == "Custom" { s.mapType = MapTypeInfo.generatedTypes[0] }
            // Unciv quickstartNewGame: no victory remembered - every selectable victory of the setup's ruleset
            // (RulesetCache.getComplexRuleset(gameParameters), the shared ruleset left as it is)
            if s.victoryTypes.isEmpty {
                // getComplexRuleset: a base ruleset that is not installed becomes getVanillaRuleset() (RulesetCache.kt:149-152)
                let base = Ruleset.baseRulesets.contains(s.baseRuleset) ? s.baseRuleset : "Civ V - Vanilla"
                if let r = try? Ruleset(named: base, mods: s.mods) { s.victoryTypes = Set(r.selectableVictories.map(\.name)) }
            }
            // Unciv quickstartNewGame: a start that fails (GameStarter threw) is a toast on the main menu
            let state: GameState
            do { state = try GameState.newGame(settings: s) } catch {
                loadError = SaveManager.isShowable(error) ? SaveManager.loadExceptionMessage(error).text : errorText; return
            }
            if state.settings.isOnline { state.isUpToDate = false }   // nothing downloaded or uploaded it (GameInfo.isUpToDate = false)
            // (Unciv quickstartNewGame only calls game.loadGame, which writes no autosave - the first one comes with the
            // turn's end, the menu's Main menu or the app going to the background)
            GameEvents.post(.gameStarted(state, source: "quickstart"))
            onStart(state)
        }
    }
}
