// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI

/// Unciv NewGameScreen (portrait layout): "Game Options", "Mods", "Map Options" and "Civilizations" expanders, then "Start game!" and "Reset to defaults".
struct NewGameScreen: View {
    /// Unciv 4X's own: what each Civ V difficulty (Difficulties.json) means for the player and the rivals
    static let difficultyLines: [String: String] = [
        "Settler": "Easiest. You build at half cost and stay happier; rivals grow and build more slowly.",
        "Chieftain": "Easy. You build cheaper and stay happier; rivals are a little slower.",
        "Warlord": "Relaxed. You build slightly cheaper; rivals are slightly slower.",
        "Prince": "Balanced. No bonuses for you or your rivals.",
        "King": "Challenging. Rivals grow and build faster and start with an extra unit and tech.",
        "Emperor": "Hard. Rivals grow and build much faster and start with more units and techs.",
        "Immortal": "Very hard. Rivals start far ahead and build very fast.",
        "Deity": "Hardest. Rivals start with an extra Settler and large bonuses. For experts.",
    ]
    @State var settings: GameSettings
    let onStart: (GameState) -> Void
    let onClose: () -> Void
    @State private var openMapAdvanced = false
    @State private var busy = false
    /// Unciv startGameAvoidANRs: `Gdx.input.inputProcessor = null` while getErrorMessage runs - nothing on screen answers,
    /// and no popup says so
    @State private var checking = false
    @State private var askTerms = false
    @State private var error: String? = nil
    @State private var customWidth = 44
    @State private var customHeight = 29
    @State private var customRadius = 20
    @State private var seedText = ""
    @State private var picker: OptionPicker? = nil
    // Map Options state (Unciv MapOptionsTable, MapParametersTable, MapFileSelectTable, ScenarioSelectTable)
    @State private var didAppear = false
    /// Unciv generatedMapOptionsTable.mapTypeSelectBox: restored into the map parameters when "Generated" is chosen again
    @State private var generatedMapType = "Pangaea"
    /// Unciv MultiCheckboxTable values of the "Random Generated" table: every box ticked on each new screen
    @State private var randomShapes: Set<String> = Set(NewGameScreen.mapShapes)
    @State private var randomTypes: Set<String> = Set(MapTypeInfo.generatedTypes)
    @State private var randomSizes: Set<String> = Set(NewGameScreen.worldSizeNames)
    @State private var randomResources: Set<String> = Set(NewGameScreen.resourceSettings)
    @State private var expanderOpen: [String: Bool] = ExpanderTabMemory.open
    @State private var mapEntries: [MapFileEntry] = []
    @State private var scenarioEntries: [ScenarioEntry] = []
    @State private var mapCategory: String? = nil
    @State private var preselectedMapName: String? = nil
    @State private var failedMaps: Set<String> = []
    @State private var previewMap: GameMap? = nil
    @State private var previewDescription = ""
    @State private var mapNations: [String] = []
    @State private var mapHumanPick: String? = nil
    @State private var nationsFromMapUsed = false
    @State private var scenarioChoice: String? = nil
    /// Unciv NewGameScreen(defaultGameSetupInfo = null): opened on GameSetupInfo.fromSettings, the last game setup
    private let fromSettings: Bool
    /// Unciv GameOptionsTable.update / PlayerPickerTable.update rebuild their widgets from the parameters: a new id
    /// rebuilds ours (the duration boxes back on their defaults, the player ID fields on the stored IDs)
    @State private var gameOptionsRevision = 0
    @State private var playerTableRevision = 0
    /// Unciv NewGameScreen.startNewGame: GameStarter threw - the error's text for "Copy to clipboard"
    @State private var mapFailure: String? = nil
    /// The ruleset in use when the screen opened (the running game's, or the main menu's). Unciv's NewGameScreen fills its
    /// own `ruleset` (updateRuleset: RulesetCache.getComplexRuleset) and the game reads gameInfo.ruleset; ours is the shared one
    @State private var rulesetBeforeScreen: (base: String, mods: [String])? = nil
    /// A game went out of the screen (onStart): its own ruleset is the active one and stays so
    @State private var gameStarted = false
    /// Unciv ModCheckboxTable.savedModcheckResult: the text of the last combined mod check that found at least a
    /// Warning, for "Start game!" to ask about (AcceptModErrorsPopup); cleared by every GameOptionsTable.update
    @State private var savedModcheckResult: String? = nil
    /// Unciv GameOptionsTable.baseRulesetHash: the base ruleset update() last ran the mod check for
    @State private var checkedBaseRuleset: String? = nil
    /// Unciv AcceptModErrorsPopup open, with the mod check result it shows
    @State private var acceptModErrors: String? = nil
    /// The result AcceptModErrorsPopup was opened with: its "Accept" puts it into GameParameters.acceptedModCheckErrors
    @State private var askedModCheckResult = ""
    /// Unciv ToastPopups on this screen (showWarnOrErrorToast)
    @State private var toasts: [ToastItem] = []

    init(initial: GameSettings, fromSettings: Bool = false, onStart: @escaping (GameState) -> Void, onClose: @escaping () -> Void) {
        var s = initial
        self.fromSettings = fromSettings
        // Unciv PlayerPickerTable init: "This is to stop people from getting other users' IDs and cheating with them in
        // multiplayer games" - every seat's player ID is wiped, and the shuffle box starts unticked - once per screen
        for i in s.players.indices { s.players[i].playerId = "" }
        s.shufflePlayerOrder = false
        NewGameScreen.openMapOptions(&s)
        let shownMapType = s.mapType
        // Unciv MapParameters.seed = System.currentTimeMillis() (fromSettings reseeds): the seed field always shows a seed
        if s.seed == 0 { s.seed = NewGameScreen.freshSeed() }
        s.godMode = false   // Unciv MapOptionsTable init runs updateOnMapTypeChange once
        _settings = State(initialValue: s); self.onStart = onStart; self.onClose = onClose
        let f = NewGameScreen.customSizeFields(s)
        _customWidth = State(initialValue: f.width); _customHeight = State(initialValue: f.height)
        _customRadius = State(initialValue: f.radius)
        _seedText = State(initialValue: NewGameScreen.seedString(s.seed))
        _generatedMapType = State(initialValue: shownMapType)
    }
    /// Unciv MapOptionsTable's init on the setup it is given: the main type it opens on, the map name it keeps and the
    /// generated type its box shows (ours keeps that one in `mapType`, see the departure below)
    static func openMapOptions(_ s: inout GameSettings) {
        // Unciv MapOptionsTable: mapParameters.type only ever holds a generated map type or "Custom", so a remembered
        // "Random Generated" or "Scenario" opens as "Generated" (and only "Custom" keeps a map name: the Generated branch
        // of the init's updateOnMapTypeChange sets `mapParameters.name = ""`, MapOptionsTable.kt:41-43)
        if s.mapMainType == "Random Generated" || s.mapMainType == "Scenario" { s.mapMainType = "Generated" }
        // initialMapType is mapParameters.type itself when it is "Custom" (MapOptionsTable.kt:29): a setup an earlier build
        // or a map file left with that type opens on Custom
        if s.mapType == "Custom" { s.mapMainType = "Custom" }
        if s.mapMainType != "Custom" { s.customMap = nil; s.mapParametersName = "" }
        // Unciv generatedMapOptionsTable's TranslatedSelectBox(mapTypes, mapParameters.type) shows its first entry for a
        // type the New Game list lacks - "Custom", or the editor's "Empty" - and the init's updateOnMapTypeChange puts the
        // shown entry into mapParameters.type on "Generated" (MapOptionsTable.kt:41-45, MapParametersTable.kt:207).
        // Departure (decided 11 October 2026, MIRROR.md): Unciv's Custom branch puts "Custom" itself into the type
        // (MapOptionsTable.kt:35-36), so a Random Generated chosen next with no box ticked - or a quickstart of that
        // setup - generates "Custom", which MapLandmassGenerator does not know: a map of land only. Ours keeps the type
        // the Generated box shows - its first entry here, as Unciv's box shows for "Custom" - on every main type, so
        // every generated map has its land and water
        let shownMapType = s.mapMainType == "Custom" || !MapTypeInfo.generatedTypes.contains(s.mapType) ? MapTypeInfo.generatedTypes[0] : s.mapType
        s.mapType = shownMapType
    }
    /// Unciv WorldScreen.openNewGameScreen's GameSetupInfo(gameInfo): gameParameters.clone() and
    /// gameInfo.tileMap.mapParameters.clone() (GameSetupInfo.kt:17) - the clone keeps the online flag; the game id is the
    /// game's. A game on a map file plays on the file's own MapParameters (GameStarter.kt:78-81 "Don't override the map
    /// parameters"), whose type is the one the file was generated with, so MapOptionsTable opens it on "Generated" -
    /// on "Custom" only when that type is "Custom" (MapOptionsTable.kt:29); ours reopened every such game on its map file.
    /// The clone carries the file's MapSize and world wrap too: the game's settings took them from the map when it was
    /// started on the file or imported (GameSettings.takeMapSizeAndWrap, as Unciv's game keeps the file's mapParameters),
    /// so the clone needs no map of its own
    static func setupInfo(fromGame settings: GameSettings) -> GameSettings {
        var s = settings
        s.seed = 0; s.gameId = nil
        if s.mapType == "Custom" { s.mapMainType = "Custom" } else if s.mapMainType == "Custom" { s.mapMainType = "Generated" }
        return s
    }

    private var rs: Ruleset { Ruleset.shared }

    /// One presented sheet at a time (several .sheet modifiers on a view that carries presentation modifiers lock SwiftUI into a layout loop).
    enum ActiveSheet: Identifiable, Hashable {
        case nationPicker(Int), nationsPool, options, friendPicker(UUID)
        var id: Self { self }
    }
    @State private var activeSheet: ActiveSheet? = nil
    var body: some View {
        // Pickers are drawn as an in-place overlay: a .sheet attached inside this fullScreenCover locks SwiftUI into a layout loop on iOS 26.
        ZStack {
            base
                .allowsHitTesting(!checking)
            if let which = activeSheet {
                // Unciv Popup.getBehindClickListener: forbidPopupClickBehindToClose keeps the picker open
                Color.black.opacity(0.55).ignoresSafeArea().bleedIntoCutout().onTapGesture { if !UserSettings.neverCloseByTapOutside { activeSheet = nil } }
                Group {
                    switch which {
                    case .nationPicker(let i):
                        if i < settings.players.count {
                            NationPickerSheet(current: settings.players[i].chosenCiv, taken: Set(settings.players.enumerated().filter { $0.offset != i }.map { $0.element.chosenCiv }), allowSpectator: settings.players[i].isHuman,
                                          noRandom: settings.randomNumberOfPlayers && !settings.players[i].isHuman) { pick in
                                // NationPickerPopup.returnSelected: chooseTrack(selectedNation.name, themeOrPeace, setSelectNation)
                                _ = MusicController.shared.chooseTrack(prefix: pick, suffixes: MusicMood.themeOrPeace, flags: .setSelectNation)
                                settings.players[i].chosenCiv = pick; activeSheet = nil
                                updatePlayerPicker()   // Unciv NationPickerPopup.returnSelected: playerPicker.update()
                            } onClose: { activeSheet = nil }
                        }
                    case .nationsPool: RandomNationsPoolSheet(pool: $settings.randomNationsPool, enabled: $settings.enableRandomNationsPool, onClose: { activeSheet = nil })
                    case .options: if let p = picker { OptionPickerSheet(picker: p, onClose: { activeSheet = nil }) }
                    case .friendPicker(let seat):
                        FriendSelectionPopup(friends: availableFriends(), onSelect: { id in
                            if let k = settings.players.firstIndex(where: { $0.id == seat }) { settings.players[k].playerId = id }
                            updatePlayerPicker()
                        }, onClose: { activeSheet = nil })
                    }
                }
                .padding(.top, 40).padding(.horizontal, 6)
                .transition(.move(edge: .bottom))
            }
            if let failure = mapFailure {
                // Unciv NewGameScreen.startNewGame: the "Working..." popup reused for the failure, with "Copy to clipboard"
                // (the stack trace) and a close button; "Start game!" works again
                Color.black.opacity(0.55).ignoresSafeArea().bleedIntoCutout()
                Panel(highlighted: true) {
                    VStack(spacing: 10) {
                        Text(L("It looks like we can't make a map with the parameters you requested!")).font(Theme.heading(16)).foregroundStyle(Theme.cream).multilineTextAlignment(.center)
                        Text(L("Maybe you put too many players into too small a map?")).font(Theme.caption).foregroundStyle(Theme.creamDim).multilineTextAlignment(.center)
                        HStack(spacing: 10) {
                            Button(L("Copy to clipboard")) { UIPasteboard.general.string = failure }.buttonStyle(ThemedButtonStyle(compact: true))
                            Button(L("Close")) { mapFailure = nil }.buttonStyle(ThemedButtonStyle(filled: true, compact: true))
                        }
                    }
                }
                .frame(maxWidth: 480).padding(20)
            }
        }
        .onAppear {
            // StoreShots `newgame --newgame-start`: "Start game!" pressed once the screen has settled
            // (`--newgame-set-user` first: each human seat's "Set current user", as PlayerPickerTable wiped their IDs)
            if let pick = StoreShots.newGamePick, !didAppear, let i = settings.players.firstIndex(where: \.isHuman) {
                settings.players[i].chosenCiv = "Random"; updatePlayerPicker()
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) { withAnimation { activeSheet = .nationPicker(i) }; StoreShots.log("newgame pick \(pick)") }
            }
            if StoreShots.newGameStart && !didAppear {
                DispatchQueue.main.asyncAfter(deadline: .now() + (StoreShots.newGamePick == nil ? 3 : 10)) {
                    if StoreShots.newGameFound { StoreShots.foundFirstCityWhenReady() }
                    if CommandLine.arguments.contains("--newgame-set-user") {
                        for i in settings.players.indices where settings.players[i].isHuman { settings.players[i].playerId = Multiplayer.userId }
                    }
                    StoreShots.log("newgame start online=\(settings.isOnline)"); startGame()
                }
            }
            if !didAppear {
                didAppear = true
                rulesetBeforeScreen = (Ruleset.currentBaseRuleset, Ruleset.shared.mods)
                // Unciv NewGameScreen init: a broken mod combination from the last setup falls back silently, then
                // tryUpdateRuleset builds the screen's ruleset from the setup ("must come before playerPickerTable"),
                // victory types it lacks are dropped (all of its victories when none is left), and PlayerPickerTable's
                // update fits the seats to it
                // (a mod no longer installed: RulesetCache.getComplexRuleset leaves it out and ModCheckboxTable's init
                // - setBaseRuleset's mods.clear(), then the ticked boxes it lists - drops it from the setup, silently)
                let installed = Set(Ruleset.availableMods())
                settings.mods = settings.mods.filter { installed.contains($0) }
                if fromSettings { resetIfInitialModsAreBroken() }
                tryUpdateRuleset(updateUI: false)
                // GameOptionsTable: baseRulesetHash taken, and its ModCheckboxTable's init runs setBaseRuleset's check
                checkedBaseRuleset = settings.baseRuleset
                modCheckOnBaseRuleset()
                filterVictoryTypes()
                updatePlayerPicker()
                setUpMapOptions()
            }
        }
        // the screen taken away without its close button (the world screen it was pushed over replaced by the next turn,
        // UncivGame.loadGame's screenStack.clear()) drops its ruleset all the same
        .onDisappear { NewGameExampleMap.cancelBackgroundJobs(); restoreRulesetBeforeScreen() }
        .overlay { ToastStack(queue: $toasts) }
        .screenShown("new_game")
    }
    /// Unciv NewGameScreen closeButton: `game.popScreen()` drops the screen with its own ruleset, so the rules the running
    /// game plays by never change; ours were the shared ones, so the ruleset from before the screen comes back
    /// (as MapEditorView.closeEditor). Starting a game needs no restore: GameStarter activates the new setup.
    private func close() {
        NewGameExampleMap.cancelBackgroundJobs()   // Unciv closeButton: mapOptionsTable.cancelBackgroundJobs(), then popScreen
        restoreRulesetBeforeScreen()
        onClose()
    }
    private func restoreRulesetBeforeScreen() {
        if !gameStarted, let r = rulesetBeforeScreen { Ruleset.activate(mods: r.mods, baseRuleset: r.base) }
    }
    /// onStart, with the new game's ruleset left active
    private func start(_ game: GameState) {
        gameStarted = true
        GameEvents.post(.gameStarted(game, source: settings.mapMainType == "Scenario" ? "scenario" : "new_game"))
        onStart(game)
    }
    private var base: some View {
        // Unciv NewGameScreen is a PickerScreen: no title and no X - the scrolling top table over the fixed bottom table, whose
        // Close button (closeButton.onActivation: cancelBackgroundJobs, popScreen; BACK) sits at its left, the empty
        // description in the middle and, at its right, the right side group: "Reset to defaults" (with a remembered setup)
        // then the GREEN "Start game!" in one row, the right side button removed (NewGameScreen.kt:92-127; PickerPane.kt:49-61)
        ZStack {
            Theme.background.ignoresSafeArea()
            VStack(spacing: 0) {
                // the screens' shared title bar (11 Nov): the close button here, where it stood at the bottom table's left
                ScreenHeader(L("Start new game"), onClose: { close() })
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 10) {
                    // Unciv initLandscape: Game Options | Map Options | Civilizations side by side under their heading labels - not
                    // expanders, which are its portrait layout - with a thin vertical separator between the headings
                    // (NewGameScreen.kt:242-261); the mods are the game options table's last part, the "Extension mods" expander
                    // with the Mods icon (GameOptionsTable.kt:157-158, ModCheckboxTable.kt:103-105)
                    // Unciv ModCheckboxTable: the extension mods (the base-ruleset ones are in the base ruleset box) that meet the
                    // base ruleset's requirements; incompatible or unmet ones are disabled
                    let mods = Ruleset.availableExtensionMods().filter { Ruleset.modMeetsBaseRequirements($0, base: settings.baseRuleset) }
                    HStack(spacing: 0) {
                        Text(L("Game Options")).font(Theme.heading(16)).foregroundStyle(Theme.gold).frame(maxWidth: .infinity)
                        Rectangle().fill(Theme.hairline).frame(width: 1)
                        Text(L("Map Options")).font(Theme.heading(16)).foregroundStyle(Theme.gold).frame(maxWidth: .infinity)
                        Rectangle().fill(Theme.hairline).frame(width: 1)
                        Text(L("Civilizations")).font(Theme.heading(16)).foregroundStyle(Theme.gold).frame(maxWidth: .infinity)
                    }.fixedSize(horizontal: false, vertical: true).padding(.vertical, 6)
                    HStack(alignment: .top, spacing: 10) {
                        VStack(spacing: 10) {
                            gameOptions
                            if !mods.isEmpty { ExtensionModsExpander(mods: mods, open: remembered("NewGameExpansionMods", startsOutOpened: true)) { modRow($0) }.comingSoon(alignment: .topTrailing, mods: true, place: "new_game") }
                        }.frame(maxWidth: .infinity)
                        mapOptions.frame(maxWidth: .infinity)
                        civilizations.frame(maxWidth: .infinity)
                    }
                    }.padding(14)
                }
                HStack(alignment: .center, spacing: 10) {
Color.clear.frame(width: 0, height: 0)
                        .modifier(ActivationKey(key: checking || activeSheet != nil || mapFailure != nil || error != nil || confirmReset || acceptModErrors != nil ? nil : .escape) { close() })   // BACK; none while startGameAvoidANRs checks (`Gdx.input.inputProcessor = null`): ours closed the screen on Esc and the check's Task went on to start the game
                    Spacer()
                    if UserSettings.lastGameSetup != nil {   // Unciv NewGameScreen: the reset button exists only with a remembered setup
                        Button(L("Reset to defaults")) { confirmReset = true }.buttonStyle(ThemedButtonStyle(compact: true))
                            .confirmPopup(L("Are you sure you want to reset all game options to defaults?"), isPresented: $confirmReset) { Button(L("Cancel"), role: .cancel) {}; Button(L("Reset to defaults"), role: .destructive) { resetToDefaults() } }   // Unciv NewGameScreen ConfirmPopup
                    }
                    // Unciv NewGameScreen: its own "Start game!" button (`color = Color.GREEN`), never disabled -
                    // PlayerPickerTable.update's setRightSideButtonEnabled(isValid) only reaches pickerPane.rightSideButton,
                    // which was removed; what cannot start is told by getErrorMessage (startGame below)
                    Button { startGame() } label: { Text(L("Start game!")) }.buttonStyle(ThemedButtonStyle(filled: true))   // GREEN there, our filled key here
                        .fixedSize()   // a TextButton as wide as its text, not the rest of the bottom table
                        .disabled(busy)
                        // Unciv AcceptModErrorsPopup: a ConfirmPopup with no question of its own - the heading-size
                        // question and the result with its severities coloured (Error RED, Warning GOLD, OK GREEN) -
                        // "Accept" in the negative style, no closing by a tap behind it
                        .confirmPopup(L("Are you really sure you want to play with the following known problems?"),
                                      detail: acceptModErrors.map(NewGameScreen.modErrorsMarkup), clickBehindToClose: false,
                                      isPresented: Binding(get: { acceptModErrors != nil }, set: { if !$0 { acceptModErrors = nil } })) {
                            Button(L("Cancel"), role: .cancel) {}
                            // `action`: gameParameters.acceptedModCheckErrors = modCheckResult, startGameAvoidANRs() again
                            Button(L("Accept"), role: .destructive) { settings.acceptedModCheckErrors = askedModCheckResult; startGame() }
                        }
                }
                .padding(.horizontal, 14).padding(.vertical, 10)
            }
            .foregroundStyle(Theme.cream)
            // Unciv startGameAvoidANRs: getErrorMessage's answer in a Popup with its label and a Close button
            if let e = error {
                Color.black.opacity(0.55).ignoresSafeArea().bleedIntoCutout()
                Panel(highlighted: true) {
                    VStack(spacing: 10) {
                        Text(e).font(Theme.body).foregroundStyle(Theme.cream).multilineTextAlignment(.center)
                        Button(L("Close")) { error = nil }.buttonStyle(ThemedButtonStyle(compact: true))
                            .modifier(ActivationKey(key: .escape) { error = nil })
                    }
                }
                .frame(maxWidth: 480).padding(20)
            }
            // Unciv startNewGame: a Popup with the "Working..." label while the game is made
            if busy {
                Color.black.opacity(0.55).ignoresSafeArea().bleedIntoCutout()
                Panel(highlighted: true) { Text(L("Working...")).font(Theme.body).foregroundStyle(Theme.cream) }
                    .frame(maxWidth: 480).padding(20)
            }
        }
    }

    // MARK: Game Options (Unciv GameOptionsTable)
    private var gameOptions: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Unciv GameOptionsTable.addBaseRulesetSelectBox
            if Ruleset.baseRulesets.count > 1 {
                selectRow(L("Base Ruleset"), value: settings.baseRuleset, options: Ruleset.baseRulesets) { onBaseRulesetSelected($0) }.newGameLocked(locked)
            }
            selectRow(L("Difficulty"), value: settings.difficulty, options: rs.difficulties.map { $0.name }) { settings.difficulty = $0 }.newGameLocked(locked)
            // Unciv 4X's own: one line on what the chosen Civ V difficulty means (a mod's own difficulties have none)
            if let d = Self.difficultyLines[settings.difficulty] {
                VStack(alignment: .leading, spacing: 2) {
                    if settings.difficulty == "Settler" { Text(L("Recommended for new players")).font(Theme.font(.s, weight: .semibold)).foregroundStyle(Theme.gold) }
                    Text(L(d)).font(Theme.font(.s)).foregroundStyle(Theme.creamDim).fixedSize(horizontal: false, vertical: true)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            selectRow(L("Game Speed"), value: settings.speed, options: rs.speeds.map { $0.name }) { settings.speed = $0 }.newGameLocked(locked)
            // Unciv GameOptionsTable.addEraSelectBox: "Can only start games from the starting era" hides the choice (first era forced at setup).
            if !rs.modOptionUniques.contains(where: { $0.pattern == "Can only start games from the starting era" }) {
                selectRow(L("Starting Era"), value: settings.startingEra.isEmpty ? rs.ancientEra.name : settings.startingEra, options: rs.eras.map { $0.name }) { settings.startingEra = $0 }.newGameLocked(locked)
            }
            // Unciv addMaxTurnsSlider: only when a chosen victory enablesMaxTurns (a ScoreAfterTimeOut milestone); 100-1500 in
            // steps of 5, snapping within 125 to Unciv's values
            if rs.victories.contains(where: { settings.victoryTypes.contains($0.name) && $0.milestones.contains("Have highest score after max turns") }) {
                IntSliderRow(title: L("Max Turns") + ":", value: settings.maxTurns, range: 100...1500, step: 5,
                             snapValues: [100, 150, 200, 250, 300, 350, 400, 450, 500, 550, 600, 650, 700, 750, 800, 900, 1000, 1250, 1500], snapThreshold: 125) { settings.maxTurns = $0 }.newGameLocked(locked)
            }
            // Unciv GameOptionsTable.init: under Max Turns, in the main table - not in Advanced Settings - the min/max
            // Civilizations sliders with a random number of them, and the min/max City-States sliders or else the City-States
            // one (GameOptionsTable.kt:95-105)
            // Unciv addLinkedMinMaxSliders: nothing when the maximum is below the minimum
            if settings.randomNumberOfPlayers && numberOfMajorCivs >= 2 {
                // Unciv addMinMaxPlayersSliders: 2 to numberOfMajorCivs(); the two sliders push each other, min can never exceed max
                IntSliderRow(title: L("Min number of Civilizations") + ":", value: settings.minNumberOfPlayers, range: Int(2)...Int(numberOfMajorCivs)) { settings.minNumberOfPlayers = $0; if settings.maxNumberOfPlayers < $0 { settings.maxNumberOfPlayers = $0 } }.newGameLocked(locked)
                IntSliderRow(title: L("Max number of Civilizations") + ":", value: settings.maxNumberOfPlayers, range: Int(2)...Int(numberOfMajorCivs)) { settings.maxNumberOfPlayers = $0; if settings.minNumberOfPlayers > $0 { settings.minNumberOfPlayers = $0 } }.newGameLocked(locked)
            }
            if settings.randomNumberOfCityStates {
                // Unciv addMinMaxCityStatesSliders: 0 to numberOfCityStates(); the two sliders push each other, min can never exceed max
                IntSliderRow(title: L("Min number of City-States") + ":", value: settings.minNumberOfCityStates, range: Int(0)...Int(numberOfCityStates)) { settings.minNumberOfCityStates = $0; if settings.maxNumberOfCityStates < $0 { settings.maxNumberOfCityStates = $0 } }.newGameLocked(locked)
                IntSliderRow(title: L("Max number of City-States") + ":", value: settings.maxNumberOfCityStates, range: Int(0)...Int(numberOfCityStates)) { settings.maxNumberOfCityStates = $0; if settings.minNumberOfCityStates > $0 { settings.minNumberOfCityStates = $0 } }.newGameLocked(locked)
            }
            // Unciv addCityStatesSlider: 0 to numberOfCityStates() (the city-states a new game may choose), and no slider
            // when there are none
            if !settings.randomNumberOfCityStates && numberOfCityStates > 0 {
                IntSliderRow(title: L("City-States") + ":", value: settings.cityStateCount < 0 ? min(6, numberOfCityStates) : settings.cityStateCount, range: Int(0)...Int(numberOfCityStates)) { settings.cityStateCount = $0 }.newGameLocked(locked)
            }
            Text(L("Victory Conditions")).font(Theme.heading(14)).foregroundStyle(Theme.gold)
            // Unciv addVictoryTypeCheckboxes: ticking a victory that enablesMaxTurns rebuilds the table (update)
            FlowToggles(items: rs.selectableVictories.map { v in (L(v.name), settings.victoryTypes.contains(v.name), {
                if settings.victoryTypes.contains(v.name) { settings.victoryTypes.remove(v.name) } else { settings.victoryTypes.insert(v.name) }
                if v.milestones.contains("Have highest score after max turns") { rebuildGameOptions() }
            }) }).newGameLocked(locked)
            // Unciv lockTables: "Online Multiplayer" and the online timers are not lockable
            // Unciv addIsOnlineMultiplayerCheckbox: the flag, updatePlayerPickerTable(""), then update()
            checkbox(L("Online Multiplayer"), settings.isOnline) {
                // Unciv 4X's own (App Store Guideline 1.2): turning online play on asks the terms of use first
                if !settings.isOnline && !Moderation.termsAccepted { askTerms = true; return }
                settings.isOnline.toggle(); updatePlayerPicker(); rebuildGameOptions()
            }.comingSoon(place: "new_game")
            .ugcTerms(isPresented: $askTerms, onAccept: { settings.isOnline = true; updatePlayerPicker(); rebuildGameOptions() }, onDecline: {})
            if settings.isOnline {
                checkbox(L("Allow anyone to spectate"), settings.anyoneCanSpectate) { settings.anyoneCanSpectate.toggle() }.newGameLocked(locked)
                // Unciv addDurationSelectBox(title, param, 1, 0, 0) / (3, 0, 0) / (3, 0, 0)
                DurationSelectorRow(title: L("Time until skip turn:"), defaultDays: 1, defaultHours: 0, defaultMinutes: 0, present: presentPicker) { settings.minutesUntilSkipTurn = $0 }
                DurationSelectorRow(title: L("Total time to play:"), defaultDays: 3, defaultHours: 0, defaultMinutes: 0, present: presentPicker) { settings.minutesUntilForceResign = $0 }
                DurationSelectorRow(title: L("Time recovered per turn:"), defaultDays: 3, defaultHours: 0, defaultMinutes: 0, present: presentPicker) { settings.minutesRecoveredPerTurn = $0 }
            }
            // GameOptionsTable.kt:122-127: persistenceID "GameOptionsTable.Advanced", opened at first with the random nations pool on
            Expander(L("Advanced Settings"), open: remembered("GameOptionsTable.Advanced", startsOutOpened: settings.enableRandomNationsPool), compact: true, icon: "Settings") {
                VStack(alignment: .leading, spacing: 8) {
                    FlowToggles(items: [
                        (L("No City Razing"), settings.noCityRazing, { settings.noCityRazing.toggle() }),
                        (L("No Barbarians"), !settings.barbarians, { settings.barbarians.toggle() }),
                        (L("Raging Barbarians"), settings.ragingBarbarians, { settings.ragingBarbarians.toggle() }),
                        (L("One City Challenge"), settings.oneCityChallenge, { settings.oneCityChallenge.toggle() }),
                        (L("Enable Nuclear Weapons"), settings.nuclearWeaponsEnabled, { settings.nuclearWeaponsEnabled.toggle() }),
                        (L("Enable Espionage"), settings.espionageEnabled, { settings.espionageEnabled.toggle() }),
                        (L("Disable starting bias"), settings.noStartBias, { settings.noStartBias.toggle() }),
                        (L("Random number of Civilizations"), settings.randomNumberOfPlayers, { toggleRandomPlayers() }),
                        (L("Random number of City-States"), settings.randomNumberOfCityStates, { toggleRandomCityStates() }),
                        // Unciv addRandomNationsPoolCheckbox: update() to show the chooser button
                        (L("Set available nations for random pool"), settings.enableRandomNationsPool, { settings.enableRandomNationsPool.toggle(); rebuildGameOptions() }),
                    ]).newGameLocked(locked)
                    if settings.enableRandomNationsPool {
                        Button(L("Select nations")) { activeSheet = .nationsPool }.buttonStyle(ThemedButtonStyle(compact: true))   // Unciv addNationsSelectTextButton
                    }
                    // Unciv addShowCivilizationStatsCheckbox: update() to show the stats boxes
                    checkbox(L("Show Civilization Stats"), settings.showCivilizationStats) { settings.showCivilizationStats.toggle(); settings.showCivilizationStatsSet = true; rebuildGameOptions() }.newGameLocked(locked)
                    if settings.showCivilizationStats {
                        FlowToggles(items: [
                            // GameOptionsTable.kt:143-150: Rankings, Charts, Demographics, Restrict, additional types
                            (L("Show Rankings"), settings.showRankings, { settings.showRankings.toggle() }),
                            (L("Show Charts"), settings.showCharts, { settings.showCharts.toggle() }),
                            (L("Show Demographics"), settings.showDemographics, { settings.showDemographics.toggle() }),
                            (L("Restrict to own civilization"), settings.hideOtherCivilizationStats, { settings.hideOtherCivilizationStats.toggle() }),
                            (L("Show additional stat types"), settings.showAdditionalRankingTypes, { settings.showAdditionalRankingTypes.toggle() }),
                        ]).newGameLocked(locked)
                    }
                }
            }
        }
        .id(gameOptionsRevision)   // Unciv GameOptionsTable.update: clear() and every widget built again from the parameters
    }
    /// Unciv GameOptionsTable.update
    /// Unciv GameOptionsTable.update: modCheckboxes.updateSelection() clears savedModcheckResult, and a base ruleset other
    /// than the one it last saw runs ModCheckboxTable.setBaseRuleset's check (GameOptionsTable.kt:76-85)
    private func rebuildGameOptions() {
        savedModcheckResult = nil
        if settings.baseRuleset != checkedBaseRuleset { checkedBaseRuleset = settings.baseRuleset; modCheckOnBaseRuleset() }
        gameOptionsRevision += 1
    }
    /// Unciv ModCheckboxTable.setBaseRuleset (ModCheckboxTable.kt:84-131): savedModcheckResult cleared, and with any
    /// extension mod the base ruleset allows, complexModCheckReturnsErrors (:146-156) off the main thread - the base and
    /// the ticked mods checked as one ruleset (RulesetCache.checkCombinedModLinks); at least a Warning is kept for "Start
    /// game!" and shown in a toast, anything less clears it
    private func modCheckOnBaseRuleset() {
        savedModcheckResult = nil
        guard Ruleset.availableExtensionMods().contains(where: { Ruleset.modMeetsBaseRequirements($0, base: settings.baseRuleset) }) else { return }
        RulesetValidator.validateCombinedInBackground(mods: settings.mods, base: settings.baseRuleset) { errors in
            guard RulesetValidator.isWarnUser(errors) else { savedModcheckResult = nil; return }
            savedModcheckResult = RulesetValidator.errorText(errors)
            showWarnOrErrorToast(errors)
        }
    }
    /// Unciv RulesetErrorList.showWarnOrErrorToast (NewGameModCheckHelpers.kt:16-27): with at least a Warning, the other
    /// toasts closed and a 5-second one with the header for its severity and the check's text
    private func showWarnOrErrorToast(_ errors: [RulesetError]) {
        guard RulesetValidator.isWarnUser(errors) else { return }
        let header = RulesetValidator.finalSeverity(errors) == .Error
            ? L("The mod combination you selected is «RED»incorrectly defined!«»")
            : L("{The mod combination you selected «GOLD»has problems«».}\n{You can play it, but «GOLDENROD»don't expect everything to work!«»}")
        toasts = [ToastItem(text: header + "\n\n" + RulesetValidator.errorText(errors), time: 5000)]
    }
    /// Unciv AcceptModErrorsPopup: the check's text with each severity coloured
    static func modErrorsMarkup(_ result: String) -> String {
        result.replacingOccurrences(of: "Error:", with: "«RED»Error«»:")
            .replacingOccurrences(of: "Warning:", with: "«GOLD»Warning«»:")
            .replacingOccurrences(of: "OK:", with: "«GREEN»OK«»:")
    }
    /// Unciv ModCheckboxTable.checkBoxChanged (ModCheckboxTable.kt:159-207), its checks off the main thread: a mod ticked
    /// is first checked on its own - an Error is shown in a toast and the box goes back; then the base and the mods as
    /// the box leaves them as one ruleset (complexModCheckReturnsErrors: at least a Warning kept in savedModcheckResult
    /// and toasted) - an Error puts the box back and clears the result ("we just fixed it"); else
    /// disableIncompatibleMods and onUpdate(mod) = GameOptionsTable.onChooseMod, whose update() clears the result again.
    /// Ours changes the selection only once the checks have passed, so putting the box back is leaving it as it was.
    private func modCheckboxChanged(_ mod: String) {
        let ticked = !settings.mods.contains(mod)
        var mods = settings.mods
        if ticked { mods.append(mod) } else { mods.removeAll { $0 == mod } }
        RulesetValidator.validateModToggleInBackground(mod: mod, ticked: ticked, mods: mods, base: settings.baseRuleset) { single, combined in
            if let single { showWarnOrErrorToast(single); return }
            guard let combined else { return }
            savedModcheckResult = RulesetValidator.isWarnUser(combined) ? RulesetValidator.errorText(combined) : nil
            showWarnOrErrorToast(combined)
            if RulesetValidator.finalSeverity(combined) == .Error { savedModcheckResult = nil; return }
            settings.mods = Ruleset.pruneModSelection(mods, base: settings.baseRuleset)
            chooseMod(mod)
        }
    }
    /// Unciv GameOptionsTable.onBaseRulesetSelected (GameOptionsTable.kt:421-446): the same choice does nothing; a base
    /// ruleset whose own check (`getErrorList()`) has an Error is refused with that check's toast and the box keeps the
    /// previous one; else it is taken - ModCheckboxTable.setBaseRuleset and onChooseMod - and the whole ruleset is
    /// checked: with an Error every mod box is unticked (disableAllCheckboxes: the result cleared, onUpdate("-")) and the
    /// ruleset reloaded; that check's toast at least a Warning
    private func onBaseRulesetSelected(_ chosen: String) {
        guard chosen != settings.baseRuleset else { return }
        let baseErrors = RulesetValidator.validate(base: chosen)
        if RulesetValidator.finalSeverity(baseErrors) == .Error { showWarnOrErrorToast(baseErrors); return }
        settings.baseRuleset = chosen
        chooseMod(chosen)
        let linkErrors = RulesetValidator.validateCombined(mods: settings.mods, base: chosen)
        if RulesetValidator.finalSeverity(linkErrors) == .Error {
            settings.mods = []
            savedModcheckResult = nil
            chooseMod("-")   // should match no mod
            reloadRuleset()
        }
        showWarnOrErrorToast(linkErrors)
    }
    /// The options picker overlay, for rows built outside this view (DurationSelectorRow)
    private func presentPicker(_ p: OptionPicker) { picker = p; activeSheet = .options }

    /// One of ModCheckboxTable's checkboxes: the mod's cleanModName, disabled while it conflicts with the selection.
    private func modRow(_ m: String) -> some View {
        let selected = settings.mods.contains(m)
        let allowed = selected || Ruleset.modMeetsAllRequirements(m, selected: settings.mods + [m], base: settings.baseRuleset)
        // Unciv ModCheckboxTable.checkBoxChanged
        return checkbox(ModManagerView.cleanModName(m), selected) { modCheckboxChanged(m) }
            .disabled(!allowed).opacity(allowed ? 1 : 0.45)
    }

    // MARK: Map Options (Unciv MapOptionsTable / MapParametersTable / MapFileSelectTable / ScenarioSelectTable)
    private var mapOptions: some View {
        VStack(alignment: .leading, spacing: 10) {
            selectRow(L("Map Type"), value: settings.mapMainType, options: mapMainTypes) { changeMapMainType($0) }
            switch settings.mapMainType {
            case "Custom": customMapTable
            case "Scenario": scenarioTable
            case "Random Generated": randomMapTable
            default: generatedMapTable
            }
        }
    }
    /// Unciv MapOptionsTable: "Custom" only with a map to choose, "Scenario" only with a scenario file
    private var mapMainTypes: [String] {
        var types = ["Generated", "Random Generated"]
        if !mapEntries.isEmpty { types.append("Custom") }
        if !scenarioEntries.isEmpty { types.append("Scenario") }
        return types
    }
    /// Unciv NewGameScreen.lockTables: a scenario locks the game options and the player picker
    private var locked: Bool { settings.mapMainType == "Scenario" }

    /// Unciv MapParametersTable(MapGeneratedMainType.generated)
    @ViewBuilder private var generatedMapTable: some View {
        selectRow(L("Map Shape"), value: settings.mapShape, options: NewGameScreen.mapShapes) { settings.mapShape = $0; applySize() }
        // Unciv TranslatedSelectBox(mapTypes, mapParameters.type): `items.firstOrNull { it.value == default } ?: items.first()`
        // is what the box shows; the parameter keeps its name until a pick (onChange is attached after the box is built)
        selectRow(L("Map Generation Type"), value: MapTypeInfo.generatedTypes.contains(settings.mapType) ? settings.mapType : MapTypeInfo.generatedTypes[0], options: MapTypeInfo.generatedTypes) { settings.mapType = $0; generatedMapType = $0 }
        // Unciv MapParametersTable.addMapTypeSelectBox: mapTypeExample, the row after the type box
        NewGameExampleMap(settings: settings)
        selectRow(L("World Size"), value: settings.mapSizeName, options: NewGameScreen.worldSizeNames + ["Custom"]) { settings.mapSizeName = $0; applySize() }
        if settings.mapSizeName == "Custom" { customSizeTable }
        selectRow(L("Resource Setting"), value: settings.resourceSetting == "Strategic Balance" ? "Default" : settings.resourceSetting, options: NewGameScreen.resourceSettings) { settings.resourceSetting = $0 }
        generatedCheckboxes
        mapAdvancedSettings
    }

    /// Unciv MapParametersTable.addHexagonalSizeTable / addRectangularSizeTable: free integer fields; the other
    /// shape's dimensions follow as Unciv's MapSize does (MapSize(radius) / MapSize(width, height))
    @ViewBuilder private var customSizeTable: some View {
        if settings.mapShape != "Rectangular" {
            sizeField(L("Radius"), value: customRadius) { r in
                customRadius = r; (customWidth, customHeight) = NewGameScreen.rectSize(r); applySize()
            }
            largeMapWarning(tiles: NewGameScreen.tilesInHexagon(customRadius))
        } else {
            sizeField(L("Width"), value: customWidth) { w in
                customWidth = w; customRadius = NewGameScreen.hexRadius(w, customHeight); applySize()
            }
            sizeField(L("Height"), value: customHeight) { h in
                customHeight = h; customRadius = NewGameScreen.hexRadius(customWidth, h); applySize()
            }
            largeMapWarning(tiles: customWidth &* customHeight)
        }
    }
    /// Unciv MapParametersTable.updateHexagonalWarnings / updateRectangularWarnings: LARGE_MAP_TILES 4000, VERY_LARGE_MAP_TILES 16000
    @ViewBuilder private func largeMapWarning(tiles: Int) -> some View {
        if tiles >= 16000 { Text(L("This is a very large map - may cause Out Of Memory crashes")).font(Theme.small).foregroundStyle(Theme.danger) }
        else if tiles >= 4000 { Text(L("This is a large map - may cause latency issues")).font(Theme.small).foregroundStyle(Theme.danger) }
    }
    private func sizeField(_ title: String, value: Int, onEdit: @escaping (Int) -> Void) -> some View {
        HStack {
            Text(title + ":").font(Theme.caption).foregroundStyle(Theme.creamDim)   // "{Radius}:" / "{Width}:" / "{Height}:" (MapParametersTable.kt:263, 294, 296)
            Spacer()
            NewGameIntField(hint: title, value: value, onEdit: onEdit)
        }
    }

    /// Unciv MapParametersTable(MapGeneratedMainType.randomGenerated): the prompt, one expander of ticked boxes per option
    /// (a tick change picks at random among the ticked values - all of them when none is ticked - into the map
    /// parameters), "Other Settings" and the advanced settings
    @ViewBuilder private var randomMapTable: some View {
        Text(L("Which options should be available to the random selection?")).font(Theme.caption).foregroundStyle(Theme.creamDim)
            .multilineTextAlignment(.center).frame(maxWidth: .infinity)
        randomOptions("Enabled Map Shapes", id: "NewGameMapShapes", values: NewGameScreen.mapShapes, checked: randomShapes) { v in
            NewGameScreen.flip(&randomShapes, v)
            settings.mapShape = NewGameScreen.randomPick(randomShapes, all: NewGameScreen.mapShapes) ?? settings.mapShape
            applySize()
        }
        randomOptions("Enabled Map Generation Types", id: "NewGameMapGenerationTypes", values: MapTypeInfo.generatedTypes, checked: randomTypes) { v in
            NewGameScreen.flip(&randomTypes, v)
            settings.mapType = NewGameScreen.randomPick(randomTypes, all: MapTypeInfo.generatedTypes) ?? settings.mapType
        }
        randomOptions("Enabled World Sizes", id: "NewGameWorldSizes", values: NewGameScreen.worldSizeNames, checked: randomSizes) { v in
            NewGameScreen.flip(&randomSizes, v)
            settings.mapSizeName = NewGameScreen.randomPick(randomSizes, all: NewGameScreen.worldSizeNames) ?? settings.mapSizeName
            applySize()
        }
        randomOptions("Enabled Resource Settings", id: "NewGameResourceSettings", values: NewGameScreen.resourceSettings, checked: randomResources) { v in
            NewGameScreen.flip(&randomResources, v)
            settings.resourceSetting = NewGameScreen.randomPick(randomResources, all: NewGameScreen.resourceSettings) ?? settings.resourceSetting
        }
        Expander(L("Other Settings"), open: remembered("NewGameOtherSettings"), compact: true, icon: "Settings") { generatedCheckboxes }
        mapAdvancedSettings
    }
    /// Unciv MultiCheckboxTable: the boxes in the order of the HashSet they were built from, all ticked at first
    private func randomOptions(_ title: String, id: String, values: [String], checked: Set<String>, onToggle: @escaping (String) -> Void) -> some View {
        let order = NewGameScreen.javaHashOrder(values, capacity: NewGameScreen.kotlinHashSetCapacity(values.count))
        return Expander(L(title), open: remembered(id), compact: true) {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(order, id: \.self) { v in checkbox(L(v), checked.contains(v)) { onToggle(v) } }
            }
        }
    }
    /// Unciv ExpanderTab persistenceID: the open state is remembered while the app runs
    private func remembered(_ id: String, startsOutOpened: Bool = false) -> Binding<Bool> {
        Binding(get: { expanderOpen[id] ?? startsOutOpened }, set: { expanderOpen[id] = $0; ExpanderTabMemory.open[id] = $0 })
    }

    /// Unciv MapParametersTable.addWrappedCheckBoxes: World Wrap stands with the other checkboxes on every shape and map type.
    private var generatedCheckboxes: some View {
        VStack(alignment: .leading, spacing: 6) {
            // Unciv addWrappedCheckBoxes (not for the map editor): one left-aligned column of boxes, centred in the table
            // (MapParametersTable.kt:426-433)
            VStack(alignment: .leading, spacing: 5) {
                checkbox(L("Strategic Balance"), settings.strategicBalance) { settings.strategicBalance.toggle() }
                checkbox(L("Legendary Start"), settings.legendaryStart) { settings.legendaryStart.toggle() }
                checkbox(L("No Ancient Ruins"), !settings.ancientRuins) { settings.ancientRuins.toggle() }
                checkbox(L("No Natural Wonders"), !settings.naturalWonders) { settings.naturalWonders.toggle() }
                checkbox(L("World Wrap"), settings.worldWrap) { settings.worldWrap.toggle() }   // on every shape
            }
            .frame(maxWidth: .infinity)
            // Unciv addWrappedCheckBoxes: the warning always stands under the checkboxes
            Text(L("World wrap maps are very memory intensive - creating large world wrap maps on Android can lead to crashes!")).font(Theme.small).foregroundStyle(Theme.creamDim)
        }
    }

    /// Unciv MapParametersTable.addAdvancedSettings / addAdvancedControls: the seed, then sliders whose step is a
    /// twentieth of the range unless given, and "Reset to defaults"
    private var mapAdvancedSettings: some View {
        Expander(L("Advanced Settings"), open: $openMapAdvanced, compact: true, icon: "Settings") {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(L("RNG Seed")).font(Theme.caption).foregroundStyle(Theme.creamDim)
                    TextField(L("RNG Seed"), text: $seedText).textFieldStyle(.roundedBorder).keyboardType(.numbersAndPunctuation).font(Theme.caption)
                        .onChange(of: seedText) { _, v in settings.seed = NewGameScreen.parseSeed(v) ?? 0 }
                }
                sliderRow(L("Map Elevation"), value: $settings.elevationExponent, range: 0.6...0.8, step: 0.01)
                sliderRow(L("Temperature intensity"), value: $settings.temperatureIntensity, range: 0.4...0.8, step: 0.02)
                sliderRow(L("Temperature shift"), value: $settings.temperatureShift, range: -0.4...0.4, step: 0.1)
                sliderRow(L("Vegetation richness"), value: $settings.vegetationRichness, range: 0...1, step: 0.05)
                sliderRow(L("Rare features richness"), value: $settings.rareFeaturesRichness, range: 0...0.5, step: 0.025)
                intSliderRow(L("Max Coast extension"), { settings.maxCoastExtension }, { settings.maxCoastExtension = $0 }, range: 1...5)
                intSliderRow(L("Biome size"), { settings.tilesPerBiomeArea }, { settings.tilesPerBiomeArea = $0 }, range: 1...15)
                sliderRow(L("Water level"), value: $settings.waterThreshold, range: -0.1...0.1, step: 0.01)
                Button(L("Reset to defaults")) { resetMapAdvanced() }.buttonStyle(ThemedButtonStyle(compact: true))
            }
        }
    }

    /// Unciv MapFileSelectTable: "Map Mod" and "Map file", the players button, the map's description and its preview
    @ViewBuilder private var customMapTable: some View {
        let files = mapFiles(in: mapCategory ?? "")
        let current = mapEntries.first { $0.id == settings.customMap }
        selectRow(L("Map Mod"), value: mapCategory ?? "", options: mapCategories) { pick in mapCategory = pick; categoryChanged() }
        selectRow(L("Map file"), value: current?.name ?? "", options: files.map(\.name)) { pick in
            if let e = files.first(where: { $0.name == pick }) { selectMapFile(e) }
        }
        if !mapNations.isEmpty {
            Button(L("Select players from starting locations")) { useNationsFromMap() }
                .buttonStyle(ThemedButtonStyle(compact: true)).disabled(nationsFromMapUsed)
        }
        if !previewDescription.isEmpty { Text(previewDescription).font(Theme.caption).foregroundStyle(Theme.cream) }
        if let m = previewMap { NewGameMapPreview(map: m, side: 240).frame(maxWidth: .infinity).transition(.opacity) }
    }
    /// Unciv MapFileSelectTable.addAsyncEntryToSelectBoxes: the current base ruleset first, then by name
    private var mapCategories: [String] {
        let top = settings.baseRuleset
        return Array(Set(mapEntries.map(\.category))).sorted { a, b in
            if (a == top) != (b == top) { return a == top }
            return LocaleCode.compare(a, b) == .orderedAscending
        }
    }
    /// Unciv onCategorySelectBoxChange: the category's maps by name (a map whose mods failed to load is dropped)
    private func mapFiles(in category: String) -> [MapFileEntry] {
        mapEntries.filter { $0.category == category && !failedMaps.contains($0.id) }
            .sorted { LocaleCode.compare($0.name, $1.name) == .orderedAscending }
    }

    /// Unciv ScenarioSelectTable: the scenario names sorted, no label
    private var scenarioTable: some View {
        let names = scenarioEntries.map(\.name).sorted()
        return Button {
            picker = OptionPicker(title: L("Scenario"), options: names, selected: scenarioChoice ?? "", onPick: { pick in scenarioChoice = pick; selectScenario() })
            activeSheet = .options
        } label: {
            HStack(spacing: 4) { Text(L(scenarioChoice ?? "")).font(Theme.caption.bold()).lineLimit(1); Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)) }
                .padding(.horizontal, 10).padding(.vertical, 6).background(RoundedRectangle(cornerRadius: Theme.R.row).fill(Theme.panelDark)).overlay(RoundedRectangle(cornerRadius: Theme.R.row).stroke(Theme.gold, lineWidth: 1))
        }.buttonStyle(.uncivPlain).frame(maxWidth: .infinity)
    }

    // MARK: Civilizations (Unciv PlayerPickerTable)
    /// Unciv PlayerPickerTable.getNationTable: the seat's portrait and nation name, which open the nation picker
    private func playerNationButton(_ i: Int, _ p: PlayerSetup) -> some View {
        Button { activeSheet = .nationPicker(i) } label: {
            HStack(spacing: 8) {
                // getNationPortrait(…, 40f) (PlayerPickerTable.kt:303-306), Theme.stage
                if p.chosenCiv == "Random" { Text("?").font(Theme.title(18)).foregroundStyle(Theme.gold).frame(width: Theme.stage(40), height: Theme.stage(40)).background(Circle().fill(Theme.panelDark)).overlay(Circle().stroke(Theme.hairline, lineWidth: 1)) }
                else { NationBadge(nation: rs.nations[p.chosenCiv], size: Theme.stage(40)) }
                // Unciv getNationTable: `player.chosenCiv.toLabel(hideIcons = true)` - translated
                Text(verbatim: L(p.chosenCiv)).font(Theme.heading(16)).foregroundStyle(Theme.cream).lineLimit(1).fixedSize()
            }
        }.buttonStyle(.uncivPlain)
        .disabled(locked)   // Unciv PlayerPickerTable: a locked table ignores the nation click
    }
    /// Unciv getPlayerTable: the player type button and the remove button
    @ViewBuilder private func playerSeatButtons(_ i: Int, _ p: PlayerSetup) -> some View {
        // Unciv updatePlayerTypeButtonEnabled: an AI may always become human; a human spectator, or a human Random
        // seat while the number of players is random, cannot become AI
        // only playerType changes, the playerId stays (PlayerPickerTable.kt:223-226)
        // (16 Nov: the seat's kind with its glyph in the regular button size - as a compact key it was the smallest text of the screen)
        Button { settings.players[i].isHuman.toggle(); updatePlayerPicker() } label: {
            HStack(spacing: 5) { Image(systemName: p.isHuman ? "person.fill" : "cpu").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.gold); Text(p.isHuman ? L("Human") : L("AI")).font(Theme.font(.m, weight: .semibold)) }
        }.buttonStyle(ThemedButtonStyle(compact: true))
            .disabled(p.isHuman && (p.chosenCiv == "Spectator" || (settings.randomNumberOfPlayers && p.chosenCiv == "Random")))
            .frame(width: 100)   // `playerTable.add(playerTypeTextButton).width(100f)`, the same plain text button for Human and AI (PlayerPickerTable.kt:200-201)
        if !locked {   // Unciv PlayerPickerTable: no remove button while locked
            Button { settings.players.remove(at: i); updatePlayerPicker() } label: {
                // `"-".toLabel(CHARCOAL, 30).surroundWithCircle(40f)` - a dark minus in a white circle, as the "+" below (PlayerPickerTable.kt:229-236)
                RoundGlyph(systemName: "minus", size: 36)
            }.buttonStyle(.uncivPlain)
        }
    }
    private var civilizations: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Unciv PlayerPickerTable init: the box starts unticked (the flag is cleared once, in init above) and only its
            // listener writes it afterwards
            checkbox(L("Shuffle Civ Order at Start"), settings.shufflePlayerOrder) { settings.shufflePlayerOrder.toggle() }
            ForEach(Array(settings.players.enumerated()), id: \.element.id) { i, p in
                VStack(alignment: .leading, spacing: 6) {
                // The nation (portrait and name) and the seat's buttons side by side while the name fits beside them; in a
                // narrow column (a third of a landscape phone) the buttons go under the name, which a single row had cut to "Ra…"
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { playerNationButton(i, p); Spacer(minLength: 4); playerSeatButtons(i, p) }
                    VStack(alignment: .leading, spacing: 6) { playerNationButton(i, p); HStack(spacing: 8) { Spacer(minLength: 0); playerSeatButtons(i, p) } }
                }
                // Unciv getPlayerTable: an online game's human seat gets addPlayerTableMultiplayerControls under it
                if p.isHuman && settings.isOnline {
                    PlayerIdControls(playerId: Binding(get: { settings.players.first { $0.id == p.id }?.playerId ?? "" },
                                                       set: { v in if let k = settings.players.firstIndex(where: { $0.id == p.id }) { settings.players[k].playerId = v } }),
                                     onFriends: UserSettings.friends.isEmpty ? nil : { popupFriendPicker(p.id) })
                        .id("\(p.id.uuidString)-\(playerTableRevision)")   // rebuilt with the table: the field shows the stored ID again
                }
                }
                .padding(8).background(RoundedRectangle(cornerRadius: Theme.R.row).fill(Theme.panelDark.opacity(0.6)))   // the PlayerTable background alone, no outline (PlayerPickerTable.kt:190-194)
            }
            // Unciv updateRandomNumberLabel, in gold under the players
            if settings.randomNumberOfPlayers {
                let range = settings.minNumberOfPlayers == settings.maxNumberOfPlayers ? "\(settings.minNumberOfPlayers)" : "\(settings.minNumberOfPlayers) - \(settings.maxNumberOfPlayers)"
                let explicit = settings.players.count == 1 ? L("The number of players will be adjusted") : L("These [\(settings.players.count)] players will be adjusted")
                Text(L("[\(explicit)] to [\(range)] actual players by adding random AI's or by randomly omitting AI's.")).font(Theme.small).foregroundStyle(Theme.gold).frame(maxWidth: .infinity)
            }
            // Unciv: players up to the choosable nations (majors and the spectator), and no add button while locked
            if !locked && settings.players.count < playableCivs {
                Button {
                    // Unciv PlayerPickerTable: with a random number of players, a new seat gets the first nation still free,
                    // else a human spectator; otherwise a random AI
                    if settings.randomNumberOfPlayers {
                        let taken = Set(settings.players.map { $0.chosenCiv })
                        if let civ = rs.majorNations.first(where: { !taken.contains($0.name) && !$0.uniques.hasUnique("Will not be chosen for new games") })?.name {
                            settings.players.append(PlayerSetup(chosenCiv: civ, isHuman: false))
                        } else { settings.players.append(PlayerSetup(chosenCiv: "Spectator", isHuman: true)) }
                    } else { settings.players.append(PlayerSetup()) }
                    updatePlayerPicker()
                } label: { RoundGlyph(systemName: "plus", size: 44) }.buttonStyle(.uncivPlain)
                .frame(maxWidth: .infinity)
            }
        }
    }

    // MARK: actions
    private func applySize() {
        if settings.mapSizeName == "Custom" {
            if settings.mapShape != "Rectangular" { settings.mapWidth = customRadius * 2 + 1; settings.mapHeight = customRadius * 2 + 1 }
            else { settings.mapWidth = customWidth; settings.mapHeight = customHeight }
        } else if let p = MapSizePreset(rawValue: settings.mapSizeName) {
            if settings.mapShape != "Rectangular" { settings.mapWidth = p.radius * 2 + 1; settings.mapHeight = p.radius * 2 + 1 } else { settings.mapWidth = p.width; settings.mapHeight = p.height }
        }
    }
    /// Unciv MapSize.fixUndesiredSizes, for a custom size of a generated map: an odd width is rounded down silently for
    /// world wrap; too narrow for world wrap, too small, too big or too stretched sets a fitting radius and is reported
    /// (getErrorMessage then writes the new radius, width and height back into the fields). World wrap counts on every
    /// shape, a hexagonal map's width being its MapSize(radius)'s equivalent rectangular one.
    private func fixUndesiredSizes() -> String? {
        guard settings.mapMainType != "Custom", settings.mapSizeName == "Custom" else { return nil }
        let rectangular = settings.mapShape == "Rectangular"
        let worldWrap = settings.worldWrap
        if !rectangular { (customWidth, customHeight) = NewGameScreen.rectSize(customRadius) }
        if worldWrap && customWidth % 2 != 0 { customWidth -= 1 }
        let (w, h) = (customWidth, customHeight)
        let r = rectangular ? NewGameScreen.hexRadius(customWidth, customHeight) : customRadius
        let message: String
        if worldWrap && w < 32 { message = "World wrap requires a minimum width of 32 tiles" }
        else if w < 3 || h < 3 || r < 2 { message = "The provided map dimensions were too small" }
        else if r > 500 { message = "The provided map dimensions were too big" }
        else if h &* 16 < w || w &* 16 < h { message = "The provided map dimensions had an unacceptable aspect ratio" }
        else { applySize(); return nil }
        let newRadius = r < 2 ? 2 : r > 500 ? 500 : (worldWrap && r < 15 ? 15 : r)
        customRadius = newRadius
        (customWidth, customHeight) = NewGameScreen.rectSize(newRadius)
        applySize()
        return message
    }
    /// Unciv addRandomPlayersCheckbox: switching on drops the random AI seats, switching off fills random AI seats up to
    /// the minimum number
    private func toggleRandomPlayers() {
        settings.randomNumberOfPlayers.toggle()
        if settings.randomNumberOfPlayers {
            settings.players.removeAll { !$0.isHuman && $0.chosenCiv == "Random" }
            updatePlayerPicker()
        } else {
            let additionalRandom = settings.minNumberOfPlayers - settings.players.count
            if additionalRandom > 0 {
                for _ in 0..<additionalRandom { settings.players.append(PlayerSetup()) }
                updatePlayerPicker()
            }
        }
        rebuildGameOptions()   // Unciv: update() "To see the new sliders"
    }
    /// Unciv addRandomCityStatesCheckbox: the fixed number widens the range when switching on, and is clamped into it when
    /// switching off
    private func toggleRandomCityStates() {
        settings.randomNumberOfCityStates.toggle()
        let fixed = settings.cityStateCount < 0 ? min(6, numberOfCityStates) : settings.cityStateCount
        if settings.randomNumberOfCityStates {
            if fixed > settings.maxNumberOfCityStates { settings.maxNumberOfCityStates = fixed }
            if fixed < settings.minNumberOfCityStates { settings.minNumberOfCityStates = fixed }
        } else {
            settings.cityStateCount = min(max(fixed, settings.minNumberOfCityStates), settings.maxNumberOfCityStates)
        }
        rebuildGameOptions()   // Unciv: update() "To see the changed sliders"
    }
    /// Unciv MapParameters.resetAdvancedSettings: a new seed (shown in the field) and the generator defaults
    private func resetMapAdvanced() {
        let d = GameSettings()
        settings.elevationExponent = d.elevationExponent; settings.temperatureIntensity = d.temperatureIntensity; settings.temperatureShift = d.temperatureShift
        settings.vegetationRichness = d.vegetationRichness; settings.rareFeaturesRichness = d.rareFeaturesRichness; settings.waterThreshold = d.waterThreshold
        settings.maxCoastExtension = d.maxCoastExtension; settings.tilesPerBiomeArea = d.tilesPerBiomeArea
        settings.seed = NewGameScreen.freshSeed(); seedText = NewGameScreen.seedString(settings.seed)
    }
    @State private var confirmReset = false
    /// Unciv "Reset to defaults": a fresh GameSetupInfo() with espionage on - no mods, the default base ruleset, a
    /// hexagonal Medium pangaea, six city-states and every selectable victory - in a new screen, so the map tables
    /// start over too
    private func resetToDefaults() {
        var d = GameSettings()
        d.mods = []
        d.espionageEnabled = true
        d.mapShape = "Hexagonal"
        d.mapSizeName = "Medium"
        d.cityStateCount = 6
        d.seed = NewGameScreen.freshSeed()
        // the new screen's init: tryUpdateRuleset on the defaults, then every selectable victory of that ruleset
        if d.baseRuleset != settings.baseRuleset || !settings.mods.isEmpty { Ruleset.activate(mods: [], baseRuleset: d.baseRuleset) }
        d.victoryTypes = Set(rs.selectableVictories.map(\.name))
        settings = d; seedText = NewGameScreen.seedString(d.seed)
        let f = NewGameScreen.customSizeFields(d)
        customRadius = f.radius; customWidth = f.width; customHeight = f.height
        generatedMapType = d.mapType
        randomShapes = Set(NewGameScreen.mapShapes); randomTypes = Set(MapTypeInfo.generatedTypes)
        randomSizes = Set(NewGameScreen.worldSizeNames); randomResources = Set(NewGameScreen.resourceSettings)
        mapCategory = nil; preselectedMapName = nil; failedMaps = []; previewMap = nil; previewDescription = ""
        mapNations = []; mapHumanPick = nil; nationsFromMapUsed = false
        scenarioChoice = NewGameScreen.javaHashMapFirst(scenarioEntries.map(\.name))
        applySize()
        // the new screen's ModCheckboxTable init check (savedModcheckResult starts empty), PlayerPickerTable and GameOptionsTable
        checkedBaseRuleset = settings.baseRuleset; modCheckOnBaseRuleset()
        updatePlayerPicker(); rebuildGameOptions()
    }

    private func startGame() {
        NewGameExampleMap.cancelBackgroundJobs()   // Unciv startGameAvoidANRs: mapOptionsTable.cancelBackgroundJobs() first
        error = nil
        // Unciv NewGameScreen.getErrorMessage (NewGameScreen.kt:167-216) checks an online game first - the server answers,
        // every human seat has a valid player ID, and without "Allow anyone to spectate" we must hold one of the seats -
        // and only then what every game is checked for. Ours checked the human, the victories and the map first, so an
        // online game without a server connection said "No victory conditions were selected!" where Unciv says "Couldn't
        // connect to Multiplayer Server!".
        if settings.isOnline {
            checking = true
            let s = settings
            Task {
                defer { checking = false }
                if !(await Multiplayer.isAlive()) { error = L("Couldn't connect to Multiplayer Server!"); return }
                // `IdChecker.checkAndReturnPlayerUuid(player.playerId)?.playerID?.isUUID()` for every human seat
                if s.players.contains(where: { $0.isHuman && !IdChecker.isValidPlayerId($0.playerId) }) { error = L("Invalid player ID!"); return }
                if !s.anyoneCanSpectate && !s.players.contains(where: { $0.playerId == Multiplayer.userId }) { error = L("You are not allowed to spectate!"); return }
                startCheckedGame()
            }
            return
        }
        startCheckedGame()
    }
    /// Unciv getErrorMessage's checks for every game, in its order - a human (not only a spectator online), a victory
    /// type, the map - then the game started
    private func startCheckedGame() {
        if !settings.players.contains(where: { $0.isHuman && !($0.chosenCiv == "Spectator" && settings.isOnline) }) { error = L("No human players selected!"); return }
        if settings.victoryTypes.isEmpty { error = L("No victory conditions were selected!"); return }
        if settings.mapMainType == "Custom" && settings.customMap == nil { settings.customMap = MapStore.list().first; settings.mapParametersName = settings.customMap ?? "" }
        if settings.mapMainType == "Custom" {
            let map = settings.customMap.flatMap { NewGameScreen.loadMapQuietly($0) }
            Ruleset.activate(mods: settings.mods, baseRuleset: settings.baseRuleset)   // loading an Unciv map activates its own ruleset
            guard let map else { error = L("Could not load map"); return }
            let problems = NewGameScreen.rulesetIncompatibilities(map)
            if !problems.isEmpty { error = L("Map is incompatible with the chosen ruleset!") + "\n" + problems.map { L($0) }.joined(separator: "\n"); return }
        }
        if let message = fixUndesiredSizes() { error = L(message); return }
        // Unciv startGameAvoidANRs (NewGameScreen.kt:145-160): with getErrorMessage silent, a saved mod check result is
        // taken (and cleared) and asked about in AcceptModErrorsPopup, which closes every other popup and toast first;
        // "Accept" runs startGameAvoidANRs again, "Cancel" leaves the result cleared
        if let result = savedModcheckResult {
            savedModcheckResult = nil
            toasts = []
            acceptModErrors = result
            askedModCheckResult = result
            return
        }
        if settings.mapMainType == "Scenario" { startScenario(); return }
        if settings.mapSizeName != "Custom" || settings.mapMainType != "Generated" { applySize() }
        busy = true
        var s = settings
        // Unciv: "Random Generated" only picks into the map parameters when a box is ticked; the game is generated from
        // the map parameters as they are, and they are remembered as a generated map
        if s.mapMainType == "Random Generated" { s.mapMainType = "Generated" }
        // (lastGameSetup is written by GameState.newGame once the start succeeded, as Unciv's GameStarter does)
        if s.isOnline {
            Task {
                do {
                    var online = s; online.humanPlayers = max(2, online.players.filter { $0.isHuman }.count)
                    let st = try await Multiplayer.create(settings: online)
                    try? SaveManager.save(st, name: "online-\(st.settings.gameId ?? "")")
                    // Unciv NewGameScreen.startNewGame: an online game falls through to `game.loadGame(newGame)` and
                    // `worldScreen.autoSave()` too (after its own plain requestAutoSave) - the numbered turn-0 copy included
                    SaveManager.autosave(st, nextTurn: true)
                    busy = false
                    // Unciv startNewGame after game.loadGame: "Save gameId to clipboard because you have to do it anyway",
                    // and a toast on the world screen says so
                    UIPasteboard.general.string = st.settings.gameId
                    GameController.pendingToast = "Game ID copied to clipboard!"
                    start(st)
                } catch let failure as Multiplayer.GameStartFailure {
                    mapFailure = failure.description; busy = false   // GameStarter threw before anything was uploaded
                } catch Multiplayer.MPError.rateLimited(let seconds) {
                    // Unciv NewGameScreen.kt:374-377: FileStorageRateLimitReached - `popup.reuseWith("Server limit reached!
                    // Please wait for [..] seconds")` (Unciv gets it from Dropbox only; ours from a server refusing /files for
                    // coming too soon, Multiplayer.FileRateLimit)
                    self.error = Multiplayer.rateLimitMessage(seconds: seconds); busy = false
                } catch {
                    // any other failure: "Could not upload game!" (NewGameScreen.kt:378-382)
                    self.error = L("Could not upload game!"); busy = false
                }
            }
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            // Unciv startNewGame: GameStarter throwing shows the map failure and "Start game!" works again
            let state: GameState
            do { state = try GameState.newGame(settings: s) } catch { mapFailure = String(describing: error); busy = false; return }
            // Unciv NewGameScreen.startNewGame: `game.loadGame(newGame)` then `worldScreen.autoSave()`, which is
            // `requestAutoSave(gameInfo, true)` - the numbered "Autosave-<civ>-0" and purgeOldAutosaves as after a turn
            SaveManager.autosave(state, nextTurn: true)
            busy = false
            start(state)
        }
    }

    /// Unciv NewGameScreen.startNewGame with a scenario: the saved game itself (the last game setup is not remembered)
    private func startScenario() {
        // Unciv startNewGame's catch: any failure, the scenario's loadGameFromFile among them, reuses the "Working..." popup
        // for "It looks like we can't make a map..." with the exception for "Copy to clipboard" (mapFailure)
        guard let entry = scenarioEntries.first(where: { $0.name == scenarioChoice }) else { mapFailure = "FileNotFoundException: \(scenarioChoice ?? "")"; return }
        do {
            let st = try SaveManager.load(data: Data(contentsOf: entry.url))
            assignScenarioPlayers(st)
            SaveManager.autosave(st, nextTurn: true)   // Unciv: the scenario goes through the same startNewGame tail, worldScreen.autoSave()
            start(st)
        } catch { mapFailure = "\(error)" }
    }
    /// Unciv NewGameScreen.startNewGame: the Spectator leaves the scenario and every civilization becomes AI; then the
    /// players take their type - explicit nation choices first, then each "Random" seat a random major civilization
    /// still free
    private func assignScenarioPlayers(_ st: GameState) {
        let spectators = Set(st.civs.filter { $0.isSpectator }.map(\.id))
        // `if (gameInfo.currentPlayer == Constants.spectator)`, asked after the players are assigned (the file's currentPlayer)
        let spectatorHadTheTurn = st.currentHuman.isSpectator
        st.civs.removeAll { $0.isSpectator }
        for i in st.civs.indices {
            st.civs[i].isPlayer = false
            st.civs[i].metCivs.subtract(spectators); st.civs[i].metOrder.removeAll { spectators.contains($0) }
            // `civ.popupAlerts.removeIf { it.type == AlertType.FirstContact && it.value == Constants.spectator }`
            st.civs[i].popupAlerts.removeAll { $0.type == .FirstContact && spectators.contains(Int($0.value) ?? -1) }
        }
        defer {
            // "If the Spectator was active when saved, skip it": nextTurn, then turns--
            if spectatorHadTheTurn { st.currentHumanIndex = 0; st.skipScenarioSpectatorTurn() }
        }
        var pool = st.civs.filter { $0.isMajor }.map(\.nation)
        let players = settings.players.filter { $0.chosenCiv != "Spectator" }
        for p in players where p.chosenCiv != "Random" {
            guard let i = st.civs.firstIndex(where: { $0.nation == p.chosenCiv }) else { continue }
            st.civs[i].isPlayer = p.isHuman; pool.removeAll { $0 == p.chosenCiv }
        }
        for p in players where p.chosenCiv == "Random" {
            guard let nation = pool.randomElement(), let i = st.civs.firstIndex(where: { $0.nation == nation }) else { continue }
            st.civs[i].isPlayer = p.isHuman; pool.removeAll { $0 == nation }
        }
    }

    // MARK: map options actions
    /// Unciv MapOptionsTable init: the map and scenario lists; a remembered "Custom" stays only with a map to choose
    private func setUpMapOptions() {
        mapEntries = NewGameScreen.loadMapEntries()
        scenarioEntries = NewGameScreen.loadScenarioEntries()
        // Unciv ScenarioSelectTable: the select box starts on the first key of its HashMap
        scenarioChoice = NewGameScreen.javaHashMapFirst(scenarioEntries.map(\.name))
        if settings.mapMainType == "Custom" {
            // initialMapType falls back to "Generated", whose updateOnMapTypeChange takes the type box's shown entry (MapOptionsTable.kt:29, 41-45)
            if mapEntries.isEmpty { settings.mapMainType = "Generated"; settings.customMap = nil; settings.mapParametersName = ""; settings.mapType = generatedMapType } else { activateCustomMaps() }
        }
    }
    /// Unciv MapOptionsTable.updateOnMapTypeChange
    private func changeMapMainType(_ type: String) {
        settings.mapMainType = type
        switch type {
        // Custom: Unciv sets `mapParameters.type = MapGeneratedMainType.custom` (MapOptionsTable.kt:36), so a Random
        // Generated chosen next with no box ticked generates that unknown type, a map of land only. Departure (decided
        // 11 October 2026, MIRROR.md): ours keeps the generator's type, so that map has its land and water
        case "Custom": activateCustomMaps()
        // every branch but Custom: `mapParameters.name = ""` (MapOptionsTable.kt:42, 48, 53)
        case "Scenario": settings.customMap = nil; settings.mapParametersName = ""; selectScenario()
        case "Random Generated": settings.customMap = nil; settings.mapParametersName = ""
        default: settings.customMap = nil; settings.mapParametersName = ""; settings.mapType = generatedMapType
        }
        settings.godMode = false
        updateTables()
    }
    /// Unciv NewGameScreen.updateTables: playerPickerTable.update(), then the game options table rebuilt
    private func updateTables() { updatePlayerPicker(); rebuildGameOptions() }
    /// Unciv MapFileSelectTable.activateCustomMaps: the maps are read afresh; the category is the newest map's the first
    /// time and the previous one afterwards; a map is preselected by the name chosen before (none after another type)
    private func activateCustomMaps() {
        mapEntries = NewGameScreen.loadMapEntries()
        failedMaps = []
        // Unciv `preselectedName = mapParameters.name` (MapFileSelectTable.kt:200): the name the setup carries - an imported
        // game's on "Custom" too, which has no file of ours chosen (Start new game from it preselected the first map);
        // a setup from before the name was kept, its chosen file's
        preselectedMapName = !settings.mapParametersName.isEmpty ? settings.mapParametersName
            : settings.customMap.flatMap { id in mapEntries.first { $0.id == id }?.name }
        if mapCategory == nil || !mapEntries.contains(where: { $0.category == mapCategory }) { mapCategory = mapEntries.first?.category }
        categoryChanged()
    }
    /// Unciv MapFileSelectTable.onCategorySelectBoxChange / getPreselect: the mod's "Mod preselects map [file]", else a
    /// map saved in the last quarter hour (unless all were written at once, like a mod unzip), else the map chosen
    /// before, else the first
    private func categoryChanged() {
        guard let category = mapCategory else { return }
        let files = mapFiles(in: category)
        guard let first = files.first else { return }
        var pick: MapFileEntry? = nil
        if let preset = Ruleset.modOptionUniques(of: category).first(where: { $0.pattern == "Mod preselects map []" })?.param(0) {
            pick = files.first { $0.name == preset }
        } else {
            let recent = files.filter { $0.modified > Date().addingTimeInterval(-900) }.max { $0.modified < $1.modified }
            let oldest = files.map(\.modified).min() ?? .distantPast
            if let r = recent, r.modified.timeIntervalSince(oldest) > 0.1 { pick = r } else if files.count == 1 { pick = first }
        }
        if pick == nil, let name = preselectedMapName { pick = files.first { $0.name == name } }
        selectMapFile(pick ?? first)
    }
    /// Unciv MapFileSelectTable.onFileSelectBoxChange: the map's base ruleset and mods replace the chosen ones unless
    /// those already satisfy it; its major nations with a player or human starting location offer "Select players from
    /// starting locations"; a map whose ruleset cannot be loaded resets the options and leaves the list
    private func selectMapFile(_ entry: MapFileEntry) {
        let info = NewGameScreen.mapFileInfo(entry)
        let required = info.mods.filter { !Ruleset.baseRulesets.contains($0) }
        let mapBase = info.mods.first { Ruleset.baseRulesets.contains($0) } ?? info.baseRuleset
        var success = true
        if settings.baseRuleset != mapBase || !required.allSatisfy({ settings.mods.contains($0) }) {
            settings.mods = required; settings.baseRuleset = mapBase
            success = tryUpdateRuleset()
        }
        let custom = success ? NewGameScreen.loadMapQuietly(entry.id) : nil
        Ruleset.activate(mods: settings.mods, baseRuleset: settings.baseRuleset)   // loading an Unciv map activates its own ruleset
        let majors = Set(Ruleset.shared.majorNations.map(\.name))
        let declared = (custom?.startingLocations ?? []).filter { $0.usage != .normal }
        mapNations = NewGameScreen.distinct(declared.map(\.nation)).filter { majors.contains($0) }
        mapHumanPick = NewGameScreen.distinct(declared.filter { $0.usage == .human }.map(\.nation)).filter { majors.contains($0) }.randomElement()
        nationsFromMapUsed = false
        settings.customMap = entry.id
        settings.mapParametersName = entry.name   // `mapParameters.name = mapFile.name()` (MapFileSelectTable.kt:300-301)
        updateTables()   // Unciv onFileSelectBoxChange: newGameScreen.updateTables() before the preview
        previewMap = custom?.map
        previewDescription = custom == nil ? "" : info.description
        if !success {
            failedMaps.insert(entry.id)
            if let next = mapFiles(in: entry.category).first { selectMapFile(next) }
        }
    }
    /// Unciv NewGameScreen.tryUpdateRuleset (NewGameScreen.kt:427-455): a base ruleset or mod that cannot be loaded
    /// resets them to the defaults with a 5-second toast, "«YELLOW»{Your previous options needed to be reset to
    /// defaults.}«»" and the exception's own text under it (Unciv's UncivShowableException: for a mod not installed
    /// MissingModsException's "Missing mods: [...]"), not a popup; `updateUI` then runs GameOptionsTable.updateRuleset -
    /// acceptedModCheckErrors cleared, updateSelection and setBaseRuleset, the mod check again
    @discardableResult private func tryUpdateRuleset(updateUI: Bool = true) -> Bool {
        let installed = Set(Ruleset.availableMods())
        var success = true
        if Ruleset.baseRulesets.contains(settings.baseRuleset) && settings.mods.allSatisfy({ installed.contains($0) }) {
            Ruleset.activate(mods: settings.mods, baseRuleset: settings.baseRuleset)
        } else {
            let missing = settings.mods.filter { !installed.contains($0) }
            var text = "«YELLOW»" + L("Your previous options needed to be reset to defaults.") + "«»"
            if !missing.isEmpty { text += "\n\n" + L("Missing mods: [\(missing.prefix(5).joined(separator: ", "))\(missing.count > 5 ? ", ..." : "")]") }
            toasts.append(ToastItem(text: text, time: 5000))
            settings.mods = []; settings.baseRuleset = Ruleset.baseRulesetName
            Ruleset.activate(mods: [], baseRuleset: Ruleset.baseRulesetName)
            success = false
        }
        if updateUI { settings.acceptedModCheckErrors = ""; modCheckOnBaseRuleset() }
        return success
    }
    /// Unciv NewGameScreen.resetIfInitialModsAreBroken (NewGameScreen.kt:411-418, only for a screen opened on the last
    /// game setup): when RulesetCache.checkCombinedModLinks of the setup's mods on its base ruleset has an Error, the
    /// mods are cleared and the base ruleset is Gods & Kings, silently
    private func resetIfInitialModsAreBroken() {
        if settings.mods.isEmpty { return }
        if RulesetValidator.finalSeverity(RulesetValidator.validateCombined(mods: settings.mods, base: settings.baseRuleset)) != .Error { return }
        settings.mods = []
        settings.baseRuleset = Ruleset.baseRulesetName
    }
    /// Unciv NewGameScreen init / GameOptionsTable.reloadRuleset: "remove the victory types which are not in the rule
    /// set", and every selectable victory when none is left
    private func filterVictoryTypes() {
        let names = rs.victories.map(\.name)
        settings.victoryTypes = settings.victoryTypes.filter { names.contains($0) }
        if settings.victoryTypes.isEmpty { settings.victoryTypes = Set(rs.selectableVictories.map(\.name)) }
    }
    /// Unciv GameOptionsTable.numberOfMajorCivs: the major nations without "Will not be chosen for new games"
    private var numberOfMajorCivs: Int { rs.majorNations.filter { !$0.uniques.hasUnique("Will not be chosen for new games") }.count }
    /// Unciv GameOptionsTable.numberOfCityStates: the city-states without "Will not be chosen for new games"
    private var numberOfCityStates: Int { rs.cityStateNations.filter { !$0.uniques.hasUnique("Will not be chosen for new games") }.count }
    /// Unciv PlayerPickerTable.update newRulesetPlayableCivs: the nations a seat may take - `(isMajorCiv || isSpectator)
    /// && !hasUnique(WillNotBeChosenForNewGames)`
    private var playableCivs: Int {
        numberOfMajorCivs + (rs.nations["Spectator"].map { $0.uniques.hasUnique("Will not be chosen for new games") ? 0 : 1 } ?? 0)
    }
    /// Unciv GameOptionsTable.onChooseMod (a base ruleset chosen, or a mod ticked or unticked): reloadRuleset; a mod
    /// just ticked picks one of its own major nations as the desired civ and plays its theme (else that nation's); then
    /// PlayerPickerTable.update(desiredCiv).
    private func chooseMod(_ mod: String) {
        reloadRuleset()
        var desiredCiv = ""
        // Unciv `GameContext(gameInfo = UncivGame.Current.gameInfo).stateBasedRandom("GameOptionsTable.onChooseMod",
        // mod.hashCode())`: with no game loaded the context is empty - the stream below. Once a game has been loaded its
        // GameInfo's identity hash joins the seed, which no port can reproduce.
        var rng = mapGenCivStateRandom("GameOptionsTable.onChooseMod", seed: javaStringHash(mod))
        if settings.mods.contains(mod) {
            let modNations = NewGameScreen.modMajorNations(mod)
            if !modNations.isEmpty { desiredCiv = rng.randomElement(modNations) ?? "" }
            let music = MusicController.shared
            if !music.chooseTrack(prefix: mod, suffix: MusicMood.theme, flags: .setSelectNation) && !desiredCiv.isEmpty {
                music.chooseTrack(prefix: desiredCiv, suffixes: MusicMood.themeOrPeace, flags: .setSelectNation)
            }
        }
        updatePlayerPicker(desiredCiv: desiredCiv)
    }
    /// Unciv GameOptionsTable.reloadRuleset: the ruleset rebuilt from the base ruleset and mods; victory types it lacks
    /// dropped (all of its selectable victories when none is left); "Mod choices will change the number of available
    /// civs" - the civilization and city-state counts lowered to what it can supply; then update()
    private func reloadRuleset() {
        Ruleset.activate(mods: settings.mods, baseRuleset: settings.baseRuleset)   // RulesetCache.getComplexRuleset(gameParameters)
        settings.acceptedModCheckErrors = ""
        filterVictoryTypes()
        let maxMajorCivs = numberOfMajorCivs
        if settings.maxNumberOfPlayers > maxMajorCivs { settings.maxNumberOfPlayers = maxMajorCivs }
        if settings.minNumberOfPlayers > maxMajorCivs { settings.minNumberOfPlayers = maxMajorCivs }
        let maxCityStates = numberOfCityStates
        if settings.maxNumberOfCityStates > maxCityStates { settings.maxNumberOfCityStates = maxCityStates }
        if settings.minNumberOfCityStates > maxCityStates { settings.minNumberOfCityStates = maxCityStates }
        // numberOfCityStates (ours keeps -1 for Unciv's default of 6)
        if (settings.cityStateCount < 0 ? 6 : settings.cityStateCount) > maxCityStates { settings.cityStateCount = maxCityStates }
        rebuildGameOptions()
    }
    /// Unciv PlayerPickerTable.update: reassignRemovedModReferences - a seat whose nation the ruleset lacks, is a
    /// city-state or "Will not be chosen for new games" goes back to Random; the seats past the choosable nations (the
    /// Spectator counted) are removed, whoever holds them; assignDesiredCiv - the first human Random seat takes the
    /// desired civ unless a seat already has it; the table is rebuilt
    private func updatePlayerPicker(desiredCiv: String = "") {
        for i in settings.players.indices {
            if let n = rs.nations[settings.players[i].chosenCiv], !n.isCityState, !n.uniques.hasUnique("Will not be chosen for new games") { continue }
            if settings.players[i].chosenCiv != "Random" { settings.players[i].chosenCiv = "Random" }
        }
        let playable = playableCivs
        if settings.players.count > playable { settings.players.removeSubrange(playable...) }
        if !desiredCiv.isEmpty, !settings.players.contains(where: { $0.chosenCiv == desiredCiv }),
           let i = settings.players.firstIndex(where: { $0.chosenCiv == "Random" && $0.isHuman }) {
            settings.players[i].chosenCiv = desiredCiv
        }
        playerTableRevision += 1
    }
    /// Unciv PlayerPickerTable.popupFriendPicker: FriendSelectionPopup over getAvailableFriends; the friend chosen (by
    /// name) gives the seat its ID and the table is updated. update() also runs as the popup opens.
    private func popupFriendPicker(_ seat: UUID) {
        activeSheet = .friendPicker(seat)
        updatePlayerPicker()
    }
    /// Unciv PlayerPickerTable.getAvailableFriends: the friends list less the friend (getFriendById) of every seat's ID
    private func availableFriends() -> [(name: String, id: String)] {
        let friends = UserSettings.friends
        var available = friends
        for p in settings.players {
            guard let friend = friends.first(where: { $0.id == p.playerId }),
                  let k = available.firstIndex(where: { $0.name == friend.name && $0.id == friend.id }) else { continue }
            available.remove(at: k)
        }
        return available
    }
    /// Unciv MapFileSelectTable.onUseNationsFromMap: one player per nation, the human pick first and human, the others AI
    /// by translated name; the button stays disabled until another map is chosen
    private func useNationsFromMap() {
        nationsFromMapUsed = true
        let human = mapHumanPick
        let sorted = mapNations.sorted { a, b in
            if (a == human) != (b == human) { return a == human }
            return LocaleCode.compare(L(a), L(b)) == .orderedAscending
        }
        settings.players = sorted.map { PlayerSetup(chosenCiv: $0, isHuman: $0 == human) }
        updatePlayerPicker()   // Unciv: newGameScreen.playerPickerTable.update()
    }
    /// Unciv ScenarioSelectTable.selectScenario: the scenario's players (without the Spectator), base ruleset and mods
    private func selectScenario() {
        guard let name = scenarioChoice, let entry = scenarioEntries.first(where: { $0.name == name }) else { return }
        guard let preview = NewGameScreen.scenarioPreview(entry.url) else { error = L("Scenario file [\(name)] is invalid."); return }
        settings.players = preview.players.filter { $0.chosenCiv != "Spectator" }
        settings.baseRuleset = preview.baseRuleset
        settings.mods = preview.mods
        tryUpdateRuleset()
        updatePlayerPicker()   // Unciv: newGameScreen.playerPickerTable.update()
    }

    // MARK: small controls
    /// the label ends in a colon as Unciv's "{Difficulty}:" / "{Map Shape}:" / "{Map Type}:" … (GameOptionsTable.kt:416-466,
    /// MapOptionsTable.kt:69, MapParametersTable.kt:145, 220, 247, 351, MapFileSelectTable.kt:87); the picker's title has none
    private func selectRow(_ title: String, value: String, options: [String], onPick: @escaping (String) -> Void) -> some View {
        let box = Button { picker = OptionPicker(title: title, options: options, selected: value, onPick: onPick); activeSheet = .options } label: {
            HStack(spacing: 4) { Text(L(value)).font(Theme.caption.bold()).lineLimit(1).fixedSize(horizontal: true, vertical: false); Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)) }
                .padding(.horizontal, 10).padding(.vertical, 6).background(RoundedRectangle(cornerRadius: Theme.R.row).fill(Theme.panelDark)).overlay(RoundedRectangle(cornerRadius: Theme.R.row).stroke(Theme.gold, lineWidth: 1))
        }.buttonStyle(.uncivPlain)
        // label and box side by side while both fit their column; otherwise the box goes under its label with the column's
        // whole width, where a third of a landscape phone had wrapped the label and cut the value short ("Civ V - Tanrılar...")
        return ViewThatFits(in: .horizontal) {
            HStack { Text(title + ":").font(Theme.heading(14)).lineLimit(1); Spacer(); box }
            VStack(alignment: .leading, spacing: 4) { Text(title + ":").font(Theme.heading(14)); box.frame(maxWidth: .infinity, alignment: .trailing) }
        }
    }
    /// Unciv MapParametersTable.addAdvancedControls' addSlider: `table.add(text.toLabel()).left()` then
    /// `table.add(slider).fillX().row()` - the label on the left and the UncivSlider filling the rest of the row
    /// (MapParametersTable.kt:459-470); the label column as wide as the widest label (a Table's column)
    private func sliderRow(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, step: Double) -> some View {
        HStack(spacing: 6) {
            Text(title).font(Theme.caption).foregroundStyle(Theme.cream).frame(minWidth: 90, alignment: .leading)
            UncivSliderView(value: value, range: range, step: step)
        }.padding(.top, 10)   // room for the tip standing on the slider
    }
    private func intSliderRow(_ title: String, _ get: @escaping () -> Int, _ set: @escaping (Int) -> Void, range: ClosedRange<Double>) -> some View {
        sliderRow(title, value: Binding(get: { Double(get()) }, set: { set(Int($0)) }), range: range, step: 1)   // `.apply { stepSize = 1f }`, `it.toInt()`
    }
    private func checkbox(_ title: String, _ on: Bool, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            HStack(spacing: 6) { Image(systemName: on ? "checkmark.square.fill" : "square").foregroundStyle(Theme.gold); Text(title).font(Theme.body).foregroundStyle(Theme.cream) }
        }.buttonStyle(.uncivPlain)
    }
}

/// Unciv ModCheckboxTable.setBaseRuleset's "Extension mods" ExpanderTab (Mods icon, persistenceID "NewGameExpansionMods" -
/// the new game screen's and the map editor's Mods page share it): no compatible mod, no expander; over ten, a "Search mods"
/// field first, which keeps the mods whose name contains its text, case ignored (ModCheckboxTable.kt:92-126).
struct ExtensionModsExpander<Row: View>: View {
    let mods: [String]   // the compatible ones (ModCompatibility.meetsBaseRequirements), sorted by name
    @Binding var open: Bool
    @ViewBuilder var row: (String) -> Row
    @State private var search = ""
    var body: some View {
        Expander(L("Extension mods"), open: $open, compact: true, icon: "Mods") {
            VStack(alignment: .leading, spacing: 6) {
                if mods.count > 10 {
                    TextField(L("Search mods"), text: $search).textFieldStyle(.roundedBorder).font(Theme.body)
                }
                let text = search.lowercased()
                ForEach(mods.filter { text.isEmpty || $0.lowercased().contains(text) }, id: \.self) { row($0) }
            }
        }
    }
}

/// Unciv ExpanderTab.
struct Expander<Content: View>: View {
    let title: String
    @Binding var open: Bool
    var compact = false
    /// Unciv ExpanderTab's optional icon before the title (an OtherIcons image unless iconFolder says otherwise)
    var icon: String? = nil
    var iconFolder = "OtherIcons"
    @ViewBuilder var content: () -> Content
    init(_ title: String, open: Binding<Bool>, compact: Bool = false, icon: String? = nil, iconFolder: String = "OtherIcons", @ViewBuilder content: @escaping () -> Content) { self.title = title; _open = open; self.compact = compact; self.icon = icon; self.iconFolder = iconFolder; self.content = content }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Unciv ExpanderTab: the BackArrow turns from pointing left (closed) to pointing down (open), linearly in 0.2 s
            Button { withAnimation(.linear(duration: 0.2)) { open.toggle() } } label: {
                HStack {
                    if let icon { ArtIcon(name: icon, folder: iconFolder, fallback: "gearshape", size: 20) }
                    Text(title).font(compact ? Theme.heading(14) : Theme.heading(16)).foregroundStyle(Theme.gold)
                    Spacer()
                    ArtIcon(name: "BackArrow", folder: "OtherIcons", fallback: "chevron.left", size: 18)
                        .rotationEffect(.degrees(open ? -90 : 0))
                }
            }.buttonStyle(.uncivPlain)
            if open { content() }
        }
        .padding(compact ? 8 : 12)
        .background(RoundedRectangle(cornerRadius: Theme.R.control).fill(LinearGradient(colors: [Theme.panelLight, Theme.panel], startPoint: .top, endPoint: .bottom)))
        .overlay(RoundedRectangle(cornerRadius: Theme.R.control).stroke(Theme.hairline, lineWidth: 1))
    }
}

/// Unciv NationPickerPopup: Random first, then nations sorted by name, with details on the right.
/// Unciv NationPickerPopup: the choosable nations on the left - Random (unless a random number of players leaves an AI
/// no random), Spectator for a human, then the nations nobody else took, by translated name - as a list or as icons (the
/// switch button), the highlighted one's NationTable on the right (tap: take it); a double tap or the check mark takes
/// the highlighted nation, close leaves the seat as it was.
struct NationPickerSheet: View {
    let current: String
    let taken: Set<String>
    let onPick: (String) -> Void
    let onClose: () -> Void
    let allowSpectator: Bool
    let noRandom: Bool
    @State private var selected: String?
    @State private var listMode = UserSettings.nationPickerListMode
    init(current: String, taken: Set<String>, allowSpectator: Bool = false, noRandom: Bool = false, onPick: @escaping (String) -> Void, onClose: @escaping () -> Void) {
        self.current = current; self.taken = taken; self.allowSpectator = allowSpectator; self.noRandom = noRandom; self.onPick = onPick; self.onClose = onClose; _selected = State(initialValue: current)
    }
    private var entries: [String] {
        let rs = Ruleset.shared
        let first = (noRandom ? [] : ["Random"]) + (allowSpectator && rs.nations["Spectator"] != nil ? ["Spectator"] : [])
        let nations = rs.majorNations.filter { !$0.uniques.hasUnique("Will not be chosen for new games") && ($0.name == current || !taken.contains($0.name)) }
            .map(\.name).sorted { LocaleCode.compare(L($0), L($1)) == .orderedAscending }
        return first + nations
    }
    var body: some View {
        let rs = Ruleset.shared
        ZStack {
            Theme.background
            HStack(alignment: .top, spacing: 12) {
                ScrollViewReader { proxy in
                    ScrollView {
                        if listMode == "Icons" {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 58), spacing: 5)], spacing: 5) {
                                ForEach(entries, id: \.self) { key in
                                    icon(key, rs).padding(3)
                                        .overlay(Circle().stroke(selected == key ? (rs.nations[key].map { Color(uiColor: UIColor(rgb: $0.outerColor)) } ?? Theme.gold) : .clear, lineWidth: 3))
                                        .id(key).contentShape(Rectangle())
                                        .uncivTaps(onTap: { selected = key }, onDoubleTap: { onPick(key) })
                                }
                            }.padding(.bottom, 70)
                        } else {
                            VStack(spacing: 6) {
                                ForEach(entries, id: \.self) { key in
                                    HStack(spacing: 8) {
                                        icon(key, rs)
                                        VStack(alignment: .leading, spacing: 1) { Text(L(key)).font(Theme.caption.bold()); if let l = rs.nations[key]?.leaderName { Text(L(l)).font(Theme.small) } }
                                        Spacer()
                                    }
                                    .padding(6).background(RoundedRectangle(cornerRadius: Theme.R.row).fill(selected == key ? Theme.gold.opacity(0.2) : Theme.fill))
                                    .id(key).contentShape(Rectangle())
                                    .uncivTaps(onTap: { selected = key }, onDoubleTap: { onPick(key) })
                                }
                            }.padding(.bottom, 70)
                        }
                    }
                    .onAppear {
                        if let c = selected { proxy.scrollTo(c, anchor: .center) }
                        // StoreShots `--newgame-pick`: scrolled to, chosen, then confirmed
                        if let p = StoreShots.newGamePick, entries.contains(p) {
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { withAnimation(.easeInOut(duration: 1.2)) { proxy.scrollTo(p, anchor: .center) } }
                            DispatchQueue.main.asyncAfter(deadline: .now() + 2.6) { withAnimation { selected = p } }
                            DispatchQueue.main.asyncAfter(deadline: .now() + 5.2) { onPick(p) }
                        }
                    }
                }
                .frame(maxWidth: .infinity)
                ScrollView {
                    if let key = selected { details(key, rs).contentShape(Rectangle()).onTapGesture { onPick(key) } }
                }.frame(maxWidth: .infinity)
            }
            .padding(12)
        }
        .overlay(alignment: .bottomLeading) {
            HStack(spacing: 10) {
                roundButton("xmark", Color(red: 0.7, green: 0.13, blue: 0.13)) { onClose() }
                Button { listMode = listMode == "Icons" ? "List" : "Icons"; UserSettings.nationPickerListMode = listMode } label: {
                    ArtIcon(name: "NationSwap", folder: "OtherIcons", fallback: "square.grid.2x2", size: 34).frame(width: 56, height: 56).background(Circle().fill(Color.black.opacity(0.67)))
                }.buttonStyle(.uncivPlain)
            }.padding(14)
        }
        .overlay(alignment: .bottomTrailing) { roundButton("checkmark", .green) { if let key = selected { onPick(key) } }.padding(14) }
        .foregroundStyle(Theme.cream)
    }
    private func roundButton(_ symbol: String, _ color: Color, _ act: @escaping () -> Void) -> some View {
        Button(action: act) { Image(systemName: symbol).font(.system(size: 22, weight: .bold)).foregroundStyle(color).frame(width: 56, height: 56).background(Circle().fill(Color.black.opacity(0.67))) }.buttonStyle(.uncivPlain)
    }
    @ViewBuilder private func icon(_ key: String, _ rs: Ruleset) -> some View {
        if let n = rs.nations[key] { NationBadge(nation: n, size: 46) }
        else { Text("?").font(Theme.title(22)).foregroundStyle(.black).frame(width: 46, height: 46).background(Circle().fill(Color.white)).overlay(Circle().stroke(Color.black, lineWidth: 2)) }
    }
    /// Unciv NationTable(nation, width, minHeight, ruleset): the title - Nation.getLeaderDisplayName ("[leader] of [nation]",
    /// a city-state's name; Random and Spectator their name) - over the nation's Civilopedia lines without the header-3
    /// leader line, rendered with MarkupRenderer and no link action (IconDisplay.NoLink)
    @ViewBuilder private func details(_ key: String, _ rs: Ruleset) -> some View {
        if let n = rs.nations[key] {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 10) {
                    NationBadge(nation: n, size: 50)
                    let isPlain = n.name == "Random" || n.name == "Spectator" || n.isCityState
                    Text(isPlain ? L(n.name) : L("[\(n.leaderName ?? "")] of [\(n.name)]")).font(Theme.heading(16)).fixedSize(horizontal: false, vertical: true)
                }
                ForEach(Array(ObjectDescriptions.nation(n, rs: rs, s: nil, withoutHeader3: true).enumerated()), id: \.offset) { _, l in
                    if l.text.isEmpty { Color.clear.frame(height: 6) }   // FormattedLine(): an empty line
                    else { Text(l.text).font(Theme.small).foregroundStyle(l.text.hasPrefix(" ") ? Theme.creamDim : Theme.cream).fixedSize(horizontal: false, vertical: true) }
                }
            }
            .padding(10).background(RoundedRectangle(cornerRadius: Theme.R.control).fill(Theme.fill))
        } else {
            Text(L(key)).font(Theme.heading(16)).padding(10)
        }
    }
}

/// Unciv "Set available nations for random pool" picker.
/// Unciv RandomNationPickerPopup: "Banned nations" beside "Available nations" (the pool), every selectable major nation by
/// translated name, a tap moving it across; the swap button exchanges the sides, the check mark keeps the pool (an empty
/// pool switches the option off), close keeps the old one.
struct RandomNationsPoolSheet: View {
    @Binding var pool: [String]
    @Binding var enabled: Bool
    let onClose: () -> Void
    @State private var selected: Set<String> = []
    @State private var loaded = false
    var body: some View {
        let rs = Ruleset.shared
        let nations = rs.majorNations.filter { !$0.uniques.hasUnique("Will not be chosen for new games") }
            .sorted { LocaleCode.compare(L($0.name), L($1.name)) == .orderedAscending }
        ZStack {
            Theme.background
            VStack(spacing: 10) {
                HStack(alignment: .top, spacing: 12) {
                    column(L("Banned nations"), nations.filter { !selected.contains($0.name) }) { selected.insert($0) }
                    column(L("Available nations"), nations.filter { selected.contains($0.name) }) { selected.remove($0) }
                }
                HStack {
                    Button { onClose() } label: { Image(systemName: "xmark").font(.system(size: 20, weight: .bold)).foregroundStyle(Color(red: 0.7, green: 0.13, blue: 0.13)).frame(width: 50, height: 50).background(Circle().fill(Color.black.opacity(0.67))) }.buttonStyle(.uncivPlain)
                    Spacer()
                    Button { selected = Set(nations.map(\.name)).subtracting(selected) } label: {
                        ArtIcon(name: "NationSwap", folder: "OtherIcons", fallback: "arrow.left.arrow.right", size: 34).frame(width: 50, height: 50).background(Circle().fill(Color.black.opacity(0.67)))
                    }.buttonStyle(.uncivPlain)
                    Spacer()
                    Button {
                        pool = nations.map(\.name).filter { selected.contains($0) }
                        if pool.isEmpty { enabled = false }
                        onClose()
                    } label: { Image(systemName: "checkmark").font(.system(size: 20, weight: .bold)).foregroundStyle(Theme.good).frame(width: 50, height: 50).background(Circle().fill(Color.black.opacity(0.67))) }.buttonStyle(.uncivPlain)
                }.padding(.horizontal, 20)
            }.padding(12)
        }
        .foregroundStyle(Theme.cream)
        .onAppear { if !loaded { loaded = true; selected = Set(pool).intersection(nations.map(\.name)) } }
    }

    private func column(_ title: String, _ list: [NationDef], _ tap: @escaping (String) -> Void) -> some View {
        VStack(spacing: 6) {
            Text(title).font(Theme.heading(16))
            ScrollView {
                VStack(spacing: 6) {
                    ForEach(list) { n in
                        Button { tap(n.name) } label: {
                            HStack(spacing: 8) { NationBadge(nation: n, size: 30); VStack(alignment: .leading, spacing: 1) { Text(verbatim: L(n.name)).font(Theme.caption.bold()); Text(L(n.leaderName ?? "")).font(Theme.small) }; Spacer() }
                                .padding(6).background(RoundedRectangle(cornerRadius: Theme.R.row).fill(Theme.fill))
                        }.buttonStyle(.uncivPlain)
                    }
                }
            }
        }.frame(maxWidth: .infinity)
    }
}

/// A wrapping row of on/off chips for boolean game options.
struct FlowToggles: View {
    let items: [(String, Bool, () -> Void)]
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 6)], alignment: .leading, spacing: 6) {
            ForEach(items.indices, id: \.self) { i in
                Button { items[i].2() } label: {
                    HStack(spacing: 6) { Image(systemName: items[i].1 ? "checkmark.square.fill" : "square").foregroundStyle(Theme.gold); Text(items[i].0).font(Theme.caption).lineLimit(1).foregroundStyle(Theme.cream) }
                }.buttonStyle(.uncivPlain)
            }
        }
    }
}

/// Unciv GameOptionsTable's sliders (addLinkedMinMaxSliders, addCityStatesSlider, addMaxTurnsSlider; GameOptionsTable.kt:
/// 334-399): `add("{X}:".toLabel()).left().expandX()` then `add(slider).padTop(10f).row()` - an UncivSlider with its
/// defaults ("-" / "+" and the value as a permanent tip), `isDisabled = locked`; Max Turns also calls
/// setSnapToValues(threshold = 125f, ...): a drag snaps before the step's rounding and "-" / "+" walk the snap values
/// (UncivSliderView). The label goes over the slider when the two do not fit one row. Keeps its own Double state so the
/// binding never round-trips through a transform (which loops SwiftUI's layout).
struct IntSliderRow: View {
    let title: String
    let value: Int
    let range: ClosedRange<Int>
    var step: Int = 1
    /// Unciv UncivSlider.setSnapToValues (libGDX Slider.snap): the closest snap value within the threshold wins
    var snapValues: [Int] = []
    var snapThreshold: Int = 0
    let onChange: (Int) -> Void
    @State private var local: Double = 0
    @Environment(\.isEnabled) private var isEnabled
    var body: some View {
        ViewThatFits(in: .horizontal) {
            // `add(slider).padTop(10f)` (Theme.stage), the slider its own width (UncivSliderView.ownWidth)
            HStack(spacing: 8) { label; Spacer(minLength: 8); slider.frame(minWidth: UncivSliderView.ownWidth) }.padding(.top, Theme.stage(10))
            VStack(alignment: .leading, spacing: 2) { label; slider.padding(.top, Theme.stage(10)) }
        }
        .onAppear { local = Double(min(max(value, range.lowerBound), range.upperBound)) }
        // Unciv MapParametersTable "Reset to defaults" sets the sliders' values from outside
        .onChange(of: value) { _, v in if Int(local) != v { local = Double(min(max(v, range.lowerBound), range.upperBound)) } }
        .onChange(of: local) { _, v in onChange(Int(v)) }   // `it.toInt()`
    }
    private var label: some View { Text(title).font(Theme.caption).foregroundStyle(Theme.creamDim).lineLimit(1) }
    private var slider: some View {
        UncivSliderView(value: $local, range: Double(range.lowerBound)...Double(max(range.lowerBound, range.upperBound)), step: Double(step),
                        snapValues: snapValues.map(Double.init), snapThreshold: Double(snapThreshold))
            .allowsHitTesting(isEnabled)   // slider.isDisabled = locked
    }
}

/// Unciv UncivSlider with its defaults (plusMinus = true, tipType = TipType.Permanent; UncivSlider.kt): a "-" circle, the
/// slider, a "+" circle in one row - padding 5 around the slider and outside the buttons, each button at half alpha and
/// untouchable at its end of the range (setPlusMinusEnabled) and a step away on a tap - or the next snap value when
/// there are snap values (addToValue: libGDX's setValue rounds to the step and clamps) - and the value as a LIGHT_GRAY tip standing on the slider's top centre, outside the
/// row's layout (showTip), formatted by the step (stepChanged: "%.0f" from 0.99, "%.1f" from 0.099, "%.2f" from 0.0099,
/// else "%.3f") unless `tip` formats it. Its colours are ours.
struct UncivSliderView: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    var tip: ((Double) -> String)? = nil
    /// TipType.Auto: the tip shows when the value changes and hides `hideDelay` (3 s) after the last change
    var autoTip = false
    /// UncivSlider.setSnapToValues(threshold, values): a drag snaps to them (libGDX Slider.snap) and the "-" / "+"
    /// buttons walk through them (addToValue)
    var snapValues: [Double] = []
    var snapThreshold: Double = 0
    /// UncivSlider(sound = UncivSound.Slider): a change the knob's drag makes plays it (the ChangeListener, UncivSlider.kt:62,
    /// 189-202) - nil for the silent ones (the music volume and the pause between tracks, MusicControls.kt:30, 89). A value
    /// set from outside goes through UncivSlider.value's setter, `blockListener` (:105-110): silent - the map editor's
    /// brush keys 1-5 and Ctrl+F (MapEditorEditTab.kt:52-56, 132-137) among them; and the "-" / "+" circles click as their
    /// onClick does and set the value through that setter (addToValue, :161-178, 206-230), so no slider sound with it. Ours
    /// played the slider sound on every change of the value, those too.
    var sound: String? = "slider"
    @State private var tipShown = false
    @State private var tipGeneration = 0
    static func tipFormat(_ step: Double) -> String { step > 0.99 ? "%.0f" : step > 0.099 ? "%.1f" : step > 0.0099 ? "%.2f" : "%.3f" }
    /// UncivSlider's own width (its prefWidth with no minWidth on its cell): the libGDX Slider's 140 at the rule
    /// (Theme.stage) and around it our "-" / "+" circles, kept at their touch size (Unciv's 20), with the four 5 paddings
    static let ownWidth: CGFloat = Theme.stage(140) + 2 * (20 + 5 + 5)
    var body: some View {
        HStack(spacing: 0) {
            plusMinus("-", enabled: value > range.lowerBound) { add(-step) }.padding(.leading, 5)
            // the drag's changes - the only ones that play the slider's sound
            EpochsSlider(value: Binding(get: { value }, set: { new in
                guard new != value else { return }
                value = new
                if let sound { Audio.shared.play(sound) }
            }), range: range, step: step, snapValues: snapValues, snapThreshold: snapThreshold)
                .overlay(alignment: .top) {
                    // Kotlin's String.format: the JVM's default (the device's) locale, "0,30" on a Turkish device
                    Text(tip?(value) ?? String(format: Self.tipFormat(step), locale: Locale.current, value))
                        .font(Theme.small).foregroundStyle(Theme.creamDim).fixedSize()
                        .alignmentGuide(.top) { $0[.bottom] }
                        .allowsHitTesting(false)
                        .opacity(!autoTip || tipShown ? 1 : 0)
                        .animation(.easeInOut(duration: 0.2), value: tipShown)
                }
                .onChange(of: value) { _, _ in
                    guard autoTip else { return }
                    tipShown = true; tipGeneration += 1
                    let generation = tipGeneration
                    DispatchQueue.main.asyncAfter(deadline: .now() + 3) { if tipGeneration == generation { tipShown = false } }
                }
                .padding(5)
            plusMinus("+", enabled: value < range.upperBound) { add(step) }.padding(.trailing, 5)
        }
    }
    /// UncivSlider.addToValue (UncivSlider.kt:206-230): without snap values a step away; with them the next (or previous)
    /// snap value whatever the step - counted from the one closest to the value within the threshold, the first on a tie;
    /// with none that close "+" goes to the first and "-" nowhere - and nothing past either end of the list. Either way
    /// through ProgressBar.setValue (rounded to the step, clamped).
    private func add(_ delta: Double) {
        guard !snapValues.isEmpty else { value = EpochsSlider.setValue(value + delta, range: range, step: step); return }
        let index = (EpochsSlider.snapIndex(value, snapValues, snapThreshold) ?? -1) + (delta > 0 ? 1 : delta < 0 ? -1 : 0)
        guard snapValues.indices.contains(index) else { return }
        value = EpochsSlider.setValue(snapValues[index], range: range, step: step)
    }
    /// `"-".toLabel(Color.WHITE, plusMinusFontSize).surroundWithCircle(plusMinusCircleSize = 20, true, skin color)`
    private func plusMinus(_ sign: String, enabled: Bool, _ action: @escaping () -> Void) -> some View {
        Text(sign).font(Theme.font(.l, weight: .bold)).foregroundStyle(Theme.cream)
            .frame(width: 20, height: 20)
            .background(Circle().fill(Theme.panelDark).opacity(enabled ? 1 : 0.5))
            .contentShape(Circle())
            .onTapGesture { if enabled { Audio.shared.playButton(.click); action() } }   // onClick: the Click sound
            .allowsHitTesting(enabled)
    }
}

/// Pure-SwiftUI slider (UISlider inside a presented ScrollView can lock SwiftUI into a layout loop).
struct EpochsSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    /// libGDX Slider.setSnapToValues(threshold, values)
    var snapValues: [Double] = []
    var snapThreshold: Double = 0
    var body: some View {
        GeometryReader { geo in
            let w = max(1, geo.size.width - 20)
            let span = max(0.000001, range.upperBound - range.lowerBound)
            let frac = min(1, max(0, (value - range.lowerBound) / span))
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.panelDark).frame(height: 6).padding(.horizontal, 10)
                Capsule().fill(Theme.gold).frame(width: w * frac + 10, height: 6).padding(.leading, 10)
                Circle().fill(Theme.cream).frame(width: 20, height: 20).overlay(Circle().stroke(Theme.gold, lineWidth: 1.5)).offset(x: w * frac)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { g in
                let f = min(1, max(0, (g.location.x - 10) / w))
                value = Self.dragValue(range.lowerBound + f * span, range: range, step: step, snapValues: snapValues, snapThreshold: snapThreshold)
            })
        }
        .frame(height: 24)
    }
    /// libGDX Slider.calculatePositionAndValue: `value = snap(value)` first (unless Shift is held), then setValue - the
    /// snap goes before the step's rounding, so a raw 11.2 snaps to 12 where rounding first would give 11 and then 10
    static func dragValue(_ raw: Double, range: ClosedRange<Double>, step: Double, snapValues: [Double] = [], snapThreshold: Double = 0) -> Double {
        var v = raw
        if let i = snapIndex(v, snapValues, snapThreshold) { v = snapValues[i] }
        return setValue(v, range: range, step: step)
    }
    /// libGDX ProgressBar.setValue: `clamp(round(value))`, round being `Math.round(value / stepSize) * stepSize`
    static func setValue(_ value: Double, range: ClosedRange<Double>, step: Double) -> Double {
        var v = value
        if step > 0 { v = (v / step).rounded() * step }
        return min(range.upperBound, max(range.lowerBound, v))
    }
    /// libGDX Slider.snap's search, which UncivSlider.addToValue repeats: the index of the snap value closest to `value`
    /// within the threshold, the first on a tie (`diff < bestDiff`), in Float as libGDX's; nil when none is that close
    static func snapIndex(_ value: Double, _ snapValues: [Double], _ threshold: Double) -> Int? {
        let v = Float(value), t = Float(threshold)
        var bestDiff: Float = -1, bestIndex: Int? = nil
        for (i, s) in snapValues.enumerated() {
            let diff = abs(v - Float(s))
            if diff <= t && (bestIndex == nil || diff < bestDiff) { bestDiff = diff; bestIndex = i }
        }
        return bestIndex
    }
}

/// Unciv "select box" replacement: a themed list of options (UIKit Menus inside a presented ScrollView lock SwiftUI into a layout loop).
struct OptionPicker: Identifiable {
    let id = UUID()
    let title: String
    let options: [String]
    let selected: String
    let onPick: (String) -> Void
}
struct OptionPickerSheet: View {
    let picker: OptionPicker
    let onClose: () -> Void
    var body: some View {
        ThemedSheet(picker.title, subtitle: nil, onClose: onClose) {
            Panel(padding: 6) {
                VStack(spacing: 0) {
                    ForEach(picker.options, id: \.self) { o in
                        ThemedRow(title: L(o), detail: nil, selected: o == picker.selected, action: { picker.onPick(o); onClose() }, leading: { EmptyView() }, trailing: { EmptyView() })
                    }
                }
            }
        }
    }
}

// MARK: - Map options data (Unciv MapShape / MapSize / MapResourceSetting / MapFileSelectTable / ScenarioSelectTable)
extension NewGameScreen {
    /// Unciv MapShape.allValues
    static let mapShapes = ["Rectangular", "Hexagonal", "Flat Earth Hexagonal"]
    /// Unciv MapSize.names(): the predefined sizes, then Auto
    static let worldSizeNames = MapSizePreset.allCases.map { $0.rawValue } + ["Auto"]
    /// Unciv MapResourceSetting.activeLabels()
    static let resourceSettings = ["Sparse", "Default", "Abundant"]
    /// Unciv MapParameters.reseed: System.currentTimeMillis()
    static func freshSeed() -> UInt64 { UInt64(Date().timeIntervalSince1970 * 1000) }
    /// Unciv's "RNG Seed" field (UncivTextField.Numeric(integerOnly = true)): it takes digits and the number format's
    /// symbols, and `mapParameters.seed = seedTextField.value?.toLong() ?: 0L`, where NumberFormat.parse reads the longest
    /// leading number - a minus, grouping commas skipped, nothing from a decimal point on - and fails (0) on none; a
    /// number past Long comes back a Double that toLong() clamps. MapParameters.seed is a Long: ours keeps its bits.
    static func parseSeed(_ text: String) -> UInt64? {
        var digits = "", negative = false
        for (i, c) in text.enumerated() {
            if i == 0 && c == "-" { negative = true; continue }
            if c == "," && !digits.isEmpty { continue }
            guard c.isASCII && c.isNumber else { break }
            digits.append(c)
        }
        guard !digits.isEmpty else { return nil }
        let value: Int64
        if let v = Int64((negative ? "-" : "") + digits) { value = v } else { value = negative ? Int64.min : Int64.max }
        return UInt64(bitPattern: value)
    }
    /// A seed as Unciv shows MapParameters.seed, a signed Long
    static func seedString(_ seed: UInt64) -> String { String(Int64(bitPattern: seed)) }

    /// Kotlin Float.roundToInt: Math.round, NaN is 0, clamped to Int
    static func roundToInt(_ f: Float) -> Int {
        if f.isNaN { return 0 }
        if f >= Float(Int32.max) { return Int(Int32.max) }
        if f <= Float(Int32.min) { return Int(Int32.min) }
        return Int((f + 0.5).rounded(.down))
    }
    /// Unciv HexMath.getNumberOfTilesInHexagon
    static func tilesInHexagon(_ r: Int) -> Int { r < 0 ? 0 : 1 &+ 3 &* r &* (r &+ 1) }
    /// Unciv HexMath.getEquivalentRectangularSize, ratio 0.65
    static func rectSize(_ r: Int) -> (Int, Int) {
        if r < 0 { return (0, 0) }
        let w = roundToInt((Float(tilesInHexagon(r)) / 0.65).squareRoot())
        return (w, roundToInt(Float(w) * 0.65))
    }
    /// Unciv HexMath.getEquivalentHexagonalRadius
    static func hexRadius(_ w: Int, _ h: Int) -> Int {
        let n = w &* h
        return n < 1 ? 0 : roundToInt(((12 * Float(n) - 3).squareRoot() - 3) / 6)
    }
    /// Unciv MapParametersTable: the custom size fields start from the map size's radius, width and height (Auto
    /// carries Medium's; a custom size keeps its own and the other shape's equivalent)
    static func customSizeFields(_ s: GameSettings) -> (radius: Int, width: Int, height: Int) {
        if let p = MapSizePreset(rawValue: s.mapSizeName) { return (p.radius, p.width, p.height) }
        if s.mapSizeName == "Custom" {
            if s.mapShape == "Rectangular" { return (hexRadius(s.mapWidth, s.mapHeight), s.mapWidth, s.mapHeight) }
            let r = max(0, (s.mapWidth - 1) / 2)
            let (w, h) = rectSize(r)
            return (r, w, h)
        }
        let m = MapSizePreset.Medium
        return (m.radius, m.width, m.height)
    }

    /// JVM HashMap / HashSet iteration: by bucket `(h ^ h >>> 16) & (capacity - 1)`, insertion order within a bucket
    static func javaHashOrder(_ keys: [String], capacity: Int) -> [String] {
        var buckets = [[String]](repeating: [], count: capacity)
        for k in keys {
            let h = javaStringHash(k)
            let spread = h ^ Int32(bitPattern: UInt32(bitPattern: h) >> 16)
            buckets[Int(spread & Int32(capacity - 1))].append(k)
        }
        return buckets.flatMap { $0 }
    }
    /// Kotlin toHashSet(): HashSet(mapCapacity(n)), the table the next power of two, grown past three quarters
    static func kotlinHashSetCapacity(_ n: Int) -> Int {
        let initial = n < 3 ? n + 1 : Int(Float(n) / 0.75 + 1)
        var capacity = 1
        while capacity < initial { capacity <<= 1 }
        while Float(n) > Float(capacity) * 0.75 { capacity <<= 1 }
        return capacity
    }
    /// java.util.HashMap(): 16 buckets, doubled past three quarters
    static func javaHashMapCapacity(_ n: Int) -> Int {
        var capacity = 16
        while n > capacity * 3 / 4 { capacity <<= 1 }
        return capacity
    }
    static func javaHashMapFirst(_ keys: [String]) -> String? {
        let unique = distinct(keys)
        return javaHashOrder(unique, capacity: javaHashMapCapacity(unique.count)).first
    }
    static func distinct(_ values: [String]) -> [String] {
        var seen = Set<String>()
        return values.filter { seen.insert($0).inserted }
    }
    static func flip(_ set: inout Set<String>, _ value: String) {
        if set.contains(value) { set.remove(value) } else { set.insert(value) }
    }
    /// Unciv MultiCheckboxTable onUpdate: a random ticked value, or any value when none is ticked
    static func randomPick(_ ticked: Set<String>, all: [String]) -> String? {
        ticked.isEmpty ? all.randomElement() : ticked.randomElement()
    }

    /// Unciv `RulesetCache[mod]?.nations?.values?.filter { it.isMajorCiv }`: the mod's own major nations (its Nations.json
    /// alone, not merged into a base ruleset), in its file order
    static func modMajorNations(_ mod: String) -> [String] {
        let root = Ruleset.modsDirectory.appendingPathComponent(mod)
        let candidates = [root.appendingPathComponent("jsons/Nations.json"), root.appendingPathComponent("jsons/Civ V - Vanilla/Nations.json"), root.appendingPathComponent("Nations.json")]
        guard let url = candidates.first(where: { FileManager.default.fileExists(atPath: $0.path) }), let raw = try? Data(contentsOf: url),
              let cleaned = Ruleset.cleanedModJSON(raw), let nations = try? JSONDecoder().decode([NationDef].self, from: cleaned) else { return [] }
        return NewGameScreen.distinct(nations.filter { $0.isMajor }.map(\.name))
    }

    /// Unciv MapFileSelectTable.getMapFilesSequence: the saved maps and every installed mod's maps, newest first. A mod
    /// map's category is its mod; a saved map's is its own `mapPreview.mapParameters.baseRuleset` (MapWrapper.getCategoryName,
    /// MapFileSelectTable.kt:70-74) - a map saved on Vanilla is listed under Vanilla
    static func loadMapEntries() -> [MapFileEntry] {
        var out: [MapFileEntry] = []
        for name in MapStore.list() {
            let url = MapStore.directory.appendingPathComponent("\(name).json")
            out.append(MapFileEntry(id: name, name: name, category: MapStore.baseRuleset(name: name), url: url, modified: modificationDate(url)))
        }
        for id in MapStore.modMaps(mods: Ruleset.availableMods()) {
            let parts = id.split(separator: "/", maxSplits: 1).map(String.init)
            guard parts.count == 2 else { continue }
            let url = Ruleset.modsDirectory.appendingPathComponent(parts[0]).appendingPathComponent("maps").appendingPathComponent(parts[1])
            out.append(MapFileEntry(id: id, name: parts[1], category: parts[0], url: url, modified: modificationDate(url)))
        }
        return out.sorted { $0.modified > $1.modified }
    }
    static func modificationDate(_ url: URL) -> Date {
        ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date) ?? .distantPast
    }
    /// Unciv TileMap.Preview: an Unciv map file's mods, base ruleset and description (MapParameters defaults: no mods,
    /// Gods & Kings); a map of ours records none of them
    static func mapFileInfo(_ entry: MapFileEntry) -> (mods: [String], baseRuleset: String, description: String) {
        // one of our own maps keeps Unciv's mapParameters.mods / baseRuleset and TileMap.description itself
        if !entry.id.contains("/") {
            guard let m = loadMapQuietly(entry.id) else { return ([], Ruleset.baseRulesetName, "") }
            return (m.mods, m.baseRuleset, m.description)
        }
        guard let text = try? String(contentsOf: entry.url, encoding: .utf8),
              let data = UncivSave.decodeToJSONData(text),
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return ([], Ruleset.baseRulesetName, "") }
        let params = root["mapParameters"] as? [String: Any] ?? [:]
        return ((params["mods"] as? [String]) ?? [], (params["baseRuleset"] as? String) ?? Ruleset.baseRulesetName, (root["description"] as? String) ?? "")
    }
    /// MapStore.load without its side effects on the running world: reading an Unciv map sets the wrap width and the
    /// coastal lookup of a throw-away game
    static func loadMapQuietly(_ id: String) -> CustomMap? {
        let wrap = HexCoord.wrapWidth, coastal = GameMap.coastalLandLookup
        defer { HexCoord.wrapWidth = wrap; GameMap.coastalLandLookup = coastal }
        return MapStore.load(name: id)
    }
    /// Unciv TileMap.getRulesetIncompatibility (Tile.getRulesetIncompatibility per tile, then the starting locations'
    /// nations), as the HashSet lists them. The nations are only looked at once `setTransients(ruleset)` went through,
    /// and it throws ("This can fail if the map contains a resource that isn't in the ruleset") on an unknown base
    /// terrain (Tile.setTerrainTransients), an unknown resource (Tile.tileResource) and on any unit the map carries
    /// (Tile.setUnitTransients assigns its owner from the map's lateinit gameInfo) - measured with a map of units and a
    /// starting location of a nation the ruleset lacks: no incompatibility
    static func rulesetIncompatibilities(_ custom: CustomMap) -> [String] {
        let rs = Ruleset.shared
        var out: [String] = []
        var setTransientsThrows = false
        for (i, tile) in custom.map.tiles.enumerated() where !custom.map.missing.contains(i) {
            if rs.terrains[tile.baseTerrain] == nil { out.append("Base terrain [\(tile.baseTerrain)] does not exist in ruleset!"); setTransientsThrows = true }
            for f in tile.features where rs.terrains[f] == nil { out.append("Terrain feature [\(f)] does not exist in ruleset!") }
            if let r = tile.resource, rs.resources[r] == nil { out.append("Resource [\(r)] does not exist in ruleset!"); setTransientsThrows = true }
            if let imp = tile.improvement, rs.improvements[imp] == nil { out.append("Improvement [\(imp)] does not exist in ruleset!") }
            if let w = tile.naturalWonder, rs.terrains[w] == nil { out.append("Natural Wonder [\(w)] does not exist in ruleset!") }
        }
        if !setTransientsThrows && custom.unitOwners.isEmpty {
            for sl in custom.startingLocations where !sl.nation.isEmpty && rs.nations[sl.nation] == nil {
                out.append("Nation [\(sl.nation)] does not exist in ruleset!")
            }
        }
        let unique = distinct(out)
        return javaHashOrder(unique, capacity: javaHashMapCapacity(unique.count))
    }

    /// Unciv UncivFiles.getScenarioFiles: our scenario folder, then every installed mod's "scenarios" folder; a name met
    /// again keeps its first place and takes the later file, as a HashMap put does
    static func loadScenarioEntries() -> [ScenarioEntry] {
        var out: [ScenarioEntry] = []
        func put(_ name: String, _ url: URL) {
            if let i = out.firstIndex(where: { $0.name == name }) { out[i] = ScenarioEntry(name: name, url: url) } else { out.append(ScenarioEntry(name: name, url: url)) }
        }
        for name in MapStore.listScenarios() { put(name, MapStore.scenarioDirectory.appendingPathComponent("\(name).json")) }
        for mod in Ruleset.availableMods() {
            let dir = Ruleset.modsDirectory.appendingPathComponent(mod).appendingPathComponent("scenarios")
            let files = ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).filter { !$0.hasPrefix(".") }.sorted()
            for f in files { put(f, dir.appendingPathComponent(f)) }
        }
        return out
    }
    /// Unciv GameInfoPreview of a scenario: its players, base ruleset and mods (an Unciv save's gameParameters, or ours)
    static func scenarioPreview(_ url: URL) -> (players: [PlayerSetup], baseRuleset: String, mods: [String])? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        if UncivSave.isUncivSave(data) {
            guard let text = String(data: data, encoding: .utf8), let json = UncivSave.decodeToJSONData(text),
                  let root = (try? JSONSerialization.jsonObject(with: json)) as? [String: Any] else { return nil }
            let params = root["gameParameters"] as? [String: Any] ?? [:]
            let players = ((params["players"] as? [[String: Any]]) ?? []).map { p -> PlayerSetup in
                var player = PlayerSetup(chosenCiv: p["chosenCiv"] as? String ?? "Random", isHuman: (p["playerType"] as? String) == "Human")
                player.playerId = p["playerId"] as? String ?? ""
                return player
            }
            return (players, params["baseRuleset"] as? String ?? Ruleset.baseRulesetName, params["mods"] as? [String] ?? [])
        }
        guard let peek = try? JSONDecoder().decode(NewGameScenarioPeek.self, from: data) else { return nil }
        return (peek.settings.players, peek.settings.baseRuleset, peek.settings.mods)
    }
}

/// One map of Unciv's MapFileSelectTable (MapWrapper): shown by its file name under its category.
struct MapFileEntry: Equatable {
    let id: String
    let name: String
    let category: String
    let url: URL
    let modified: Date
}
/// One scenario of Unciv's ScenarioSelectTable (ScenarioData).
struct ScenarioEntry: Equatable {
    let name: String
    let url: URL
}
private struct NewGameScenarioPeek: Decodable { let settings: GameSettings }

/// Unciv ExpanderTab.persistedStates: open states of the expanders with a persistenceID, kept while the app runs - "for
/// the duration of one app run", a companion-object HashMap never written to the settings (ExpanderTab.kt:36, 61, 83, 133)
enum ExpanderTabMemory {
    nonisolated(unsafe) static var open: [String: Bool] = [:]
    /// `isOpen = persistedStates[persistenceID] ?: startsOutOpened`
    static func isOpen(_ id: String, startsOutOpened: Bool) -> Bool { open[id] ?? startsOutOpened }
}

extension View {
    /// Unciv GameOptionsTable / PlayerPickerTable `locked`: the control is disabled (and dimmed) while a scenario is chosen.
    func newGameLocked(_ locked: Bool) -> some View { disabled(locked).opacity(locked ? 0.45 : 1) }
}

/// Unciv UncivTextField.Integer: free integer entry, an empty or unreadable field counting as 0; the value is only
/// checked when the game starts (MapSize.fixUndesiredSizes).
struct NewGameIntField: View {
    let hint: String
    let value: Int
    let onEdit: (Int) -> Void
    @State private var text = ""
    var body: some View {
        TextField(hint, text: $text).textFieldStyle(.roundedBorder).keyboardType(.numberPad).font(Theme.caption).frame(width: 90)
            .onAppear { text = String(value) }
            .onChange(of: text) { _, t in
                let v = Int32(t.trimmingCharacters(in: .whitespaces)).map { Int($0) } ?? 0
                if v != value { onEdit(v) }
            }
            .onChange(of: value) { _, v in
                if (Int32(text.trimmingCharacters(in: .whitespaces)).map { Int($0) } ?? 0) != v { text = String(v) }
            }
    }
}

/// Unciv FriendSelectionPopup (PlayerPickerTable.kt:366-408) with its FriendPickerList: a popup 700 wide, between half
/// and four fifths of the screen high, holding a PickerPane - the friends available (getAvailableFriends) as one plain
/// text button each, their names untranslated, 5 apart with 10 above and below the list; under the pane's divider
/// "Close" at the left and the right-side button, disabled with "Select friend" until a name is tapped, then
/// "Select [name]". A tap marks nothing in the list; the right-side button closes the popup and gives the seat the ID
/// of the first friend of that name (FriendList.getFriendByName). A tap behind it closes it (clickBehindToClose).
struct FriendSelectionPopup: View {
    let friends: [(name: String, id: String)]
    let onSelect: (String) -> Void
    let onClose: () -> Void
    @State private var selectedName: String? = nil
    var body: some View {
        GeometryReader { g in
            Panel(padding: 0) {
                VStack(spacing: 0) {
                    ScrollView {
                        VStack(spacing: 5) {
                            ForEach(Array(friends.enumerated()), id: \.offset) { _, f in
                                Button(f.name) { selectedName = f.name }.buttonStyle(ThemedButtonStyle(compact: true))
                            }
                        }
                        .padding(.vertical, 10).frame(maxWidth: .infinity)
                    }
                    Rectangle().fill(Theme.hairline).frame(height: 1)
                    HStack {
                        Button(L("Close")) { onClose() }.buttonStyle(ThemedButtonStyle(compact: true)).modifier(ActivationKey(key: .escape) { onClose() })
                        Spacer()
                        Button(selectedName.map { L("Select [\($0)]") } ?? L("Select friend")) {
                            onClose()
                            if let name = selectedName, let id = UserSettings.friends.first(where: { $0.name == name })?.id { onSelect(id) }
                        }
                        .buttonStyle(ThemedButtonStyle(filled: true, compact: true)).disabled(selectedName == nil)
                    }
                    .padding(10)
                }
            }
            .frame(maxWidth: min(700, g.size.width - 12))
            .frame(minHeight: g.size.height * 0.5, maxHeight: g.size.height * 0.8)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// Unciv MapParametersTable.generateExampleMap: whenever the shape, the generation type, the world size or an advanced
/// slider changes (and when the table is built), the previous job is cancelled and a map is generated in the background
/// from a copy of the parameters with seed 0 (a fresh seed each time) and no mirroring, for the default GameParameters
/// (four major civs, six city-states, for an Auto size); the newest result replaces the preview, "Example map" over its
/// top centre, 10 below the edge. Our generator places no ruins for it - they need a game around the map, and the
/// preview shows terrain alone. cancelBackgroundJobs (the screen closed or a game started) drops a job still queued or
/// running: its result is never shown (Unciv's job.cancel() - MapGenerator(ruleset) has no scope to stop in, so the
/// map is made and thrown away - and its `exampleMapGeneration++`). Unciv keeps the table, preview included, while
/// another map type is chosen; coming back to "Generated" shows that preview again, not a new map.
struct NewGameExampleMap: View {
    let settings: GameSettings
    @State private var map: GameMap? = nil
    nonisolated(unsafe) private static var latest = 0
    /// the preview the table holds and the parameters it was made for, for this screen
    nonisolated(unsafe) private static var shown: (trigger: String, map: GameMap)? = nil
    /// Unciv MapParametersTable.cancelBackgroundJobs
    static func cancelBackgroundJobs() { latest += 1; shown = nil }
    private static let queue = DispatchQueue(label: "Generate example map", qos: .userInitiated)
    private var trigger: String {
        let s = settings
        return "\(s.mapShape)|\(s.mapType)|\(s.mapSizeName)|\(s.elevationExponent)|\(s.temperatureIntensity)|\(s.temperatureShift)|\(s.vegetationRichness)|\(s.rareFeaturesRichness)|\(s.maxCoastExtension)|\(s.tilesPerBiomeArea)|\(s.waterThreshold)"
    }
    var body: some View {
        Group {
            if let m = map {
                NewGameMapPreview(map: m, side: 250)
                    .overlay(alignment: .top) { Text(L("Example map")).font(Theme.caption).foregroundStyle(Theme.cream).padding(.top, 10) }
                    .frame(maxWidth: .infinity)
            } else {
                Color.clear.frame(height: 1)   // an empty view would never see the change
            }
        }
        .onChange(of: trigger, initial: true) { _, _ in generate() }
    }
    private func generate() {
        let trigger = self.trigger
        if map == nil, let kept = Self.shown, kept.trigger == trigger { map = kept.map; return }   // the table built earlier
        Self.latest += 1
        let generation = Self.latest
        var s = settings
        s.seed = NewGameScreen.freshSeed(); s.mirroring = "None"
        HexCoord.isolatingWrapWidth(on: Self.queue, {
            guard generation == Self.latest else { return nil as GameMap? }   // cancelled by a newer job before it started
            var gen = MapGenerator(seed: s.seed)
            gen.mapType = s.mapType; gen.wrapX = s.worldWrap
            gen.configure(s)
            gen.placeRuinsEnabled = false
            guard let size = try? GameState.uncivMapSize(&s, majorCivs: 4, cityStates: 6) else { return nil }
            gen.mapSize = size
            return try? gen.generate(width: s.mapWidth, height: s.mapHeight)
        }, done: { result in
            guard generation == Self.latest, let result else { return }
            map = result; Self.shown = (trigger, result)
        })
    }
}

/// Unciv LoadMapPreview: the whole map minimap-style (each tile its terrain colour halfway to grey), fitted into a square.
struct NewGameMapPreview: View {
    let map: GameMap
    let side: CGFloat
    var body: some View {
        let cols = CGFloat(max(1, map.width)), rows = CGFloat(max(1, map.height))
        let cell = min(side / (cols * 0.75 + 0.25), side / ((rows + 0.5) * 0.866))
        Canvas { ctx, _ in
            let rs = Ruleset.shared
            for (i, tile) in map.tiles.enumerated() where !map.missing.contains(i) {
                let c = tile.coord
                let x = CGFloat(c.offsetCol) * cell * 0.75
                let y = (CGFloat(c.offsetRow) + (c.offsetCol & 1 == 1 ? 0.5 : 0)) * cell * 0.866
                var color = Color.gray
                if let t = rs.terrains[tile.baseTerrain] { color = MapPicture.color(t) }
                ctx.fill(Path(CGRect(x: x, y: y, width: cell * 0.95, height: cell * 0.85)), with: .color(color))
            }
        }
        .frame(width: cell * (cols * 0.75 + 0.25), height: cell * (rows + 0.5) * 0.866)
    }
}

/// Unciv GameOptionsTable.addDurationSelectBox / DurationSelector: the title and three select boxes - days 0-11, hours
/// 0,1,2,3,4,5,6,8,10,12,16,20, minutes 0,3,5,10,...,50 - that open on the given defaults, not on the parameter's
/// value, and write nothing until one of them changes: then 0d 0h 0m becomes 3m (preventNullTime) and the parameter
/// takes d*1440 + h*60 + m. The boxes are built anew with the options table, back on their defaults.
struct DurationSelectorRow: View {
    static let dayValues = [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11]
    static let hourValues = [0, 1, 2, 3, 4, 5, 6, 8, 10, 12, 16, 20]
    static let minuteValues = [0, 3, 5, 10, 15, 20, 25, 30, 35, 40, 45, 50]
    let title: String
    let present: (OptionPicker) -> Void
    let onChange: (Int) -> Void
    @State private var day: Int
    @State private var hour: Int
    @State private var minute: Int
    init(title: String, defaultDays: Int, defaultHours: Int, defaultMinutes: Int, present: @escaping (OptionPicker) -> Void, onChange: @escaping (Int) -> Void) {
        self.title = title; self.present = present; self.onChange = onChange
        // Unciv createTimeCell: `timeBox.selectedIndex = intValues.indexOf(initialValue)` (5.0.1, c98c2c94c; every default is in its list)
        _day = State(initialValue: Self.dayValues.firstIndex(of: defaultDays) ?? 0)
        _hour = State(initialValue: Self.hourValues.firstIndex(of: defaultHours) ?? 0)
        _minute = State(initialValue: Self.minuteValues.firstIndex(of: defaultMinutes) ?? 0)
    }
    var body: some View {
        // Unciv 5.0.1 (c98c2c94c): the title on a row of its own (`colspan(3).left().row()`), the three boxes under it -
        // their items are whole translated phrases now ("[3] Days"), too wide to share the title's row
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(Theme.caption).foregroundStyle(Theme.creamDim)
            HStack(spacing: 6) {
                box(Self.dayValues, "Days", day) { select(day: $0, hour: hour, minute: minute) }
                box(Self.hourValues, "Hours", hour) { select(day: day, hour: $0, minute: minute) }
                box(Self.minuteValues, "Minutes", minute) { select(day: day, hour: hour, minute: $0) }
                Spacer(minLength: 0)
            }
        }
    }
    /// Unciv 5.0.1 (c98c2c94c) createTimeCell: each item is `"[${intValues[it]}] $unit".tr()` - "[amount] Days",
    /// "[amount] Hours", "[amount] Minutes" in the player's language (was the bare "3d" / "0h" / "5m")
    private func box(_ values: [Int], _ unit: String, _ selected: Int, onSelect: @escaping (Int) -> Void) -> some View {
        let labels = values.map { "[\($0)] \(unit)" }   // translated where shown: here and by the picker's rows (L)
        return Button {
            present(OptionPicker(title: title, options: labels, selected: labels[selected], onPick: { pick in
                // libGDX SelectBox: a change event only when the selection changes
                guard let i = labels.firstIndex(of: pick), i != selected else { return }
                onSelect(i)
            }))
        } label: {
            HStack(spacing: 3) { Text(L(labels[selected])).font(Theme.caption.bold()).lineLimit(1); Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)) }
                .padding(.horizontal, 8).padding(.vertical, 5).background(RoundedRectangle(cornerRadius: Theme.R.row).fill(Theme.panelDark)).overlay(RoundedRectangle(cornerRadius: Theme.R.row).stroke(Theme.gold, lineWidth: 1))
        }.buttonStyle(.uncivPlain)
    }
    /// Unciv DurationSelector box.onChange: preventNullTime, then updateGameParameter
    private func select(day d: Int, hour h: Int, minute m: Int) {
        var m = m
        if Self.dayValues[d] == 0 && Self.hourValues[h] == 0 && Self.minuteValues[m] == 0 { m = Self.minuteValues.firstIndex(of: 3) ?? m }
        day = d; hour = h; minute = m
        onChange(Self.dayValues[d] * 24 * 60 + Self.hourValues[h] * 60 + Self.minuteValues[m])
    }
}

/// Unciv PlayerPickerTable.addPlayerTableMultiplayerControls: an online human seat's "Please input Player ID!" field with
/// a ✔/✘ mark (IdChecker), "Set current user", "Player ID from clipboard" and, when there are friends, "Player ID from
/// friends list". Only a valid ID is stored - the field's text trimmed; an invalid one leaves the stored ID as it was.
/// The field starts from the stored ID whenever the player table is rebuilt.
struct PlayerIdControls: View {
    @Binding var playerId: String
    let onFriends: (() -> Void)?
    @State private var text: String
    @State private var valid: Bool
    init(playerId: Binding<String>, onFriends: (() -> Void)?) {
        _playerId = playerId; self.onFriends = onFriends
        _text = State(initialValue: playerId.wrappedValue)
        _valid = State(initialValue: IdChecker.isValidPlayerId(playerId.wrappedValue))
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                TextField(L("Please input Player ID!"), text: $text).textFieldStyle(.roundedBorder).font(Theme.caption)
                    .autocorrectionDisabled().textInputAutocapitalization(.never)
                    .onChange(of: text) { _, _ in onPlayerIdTextUpdated() }
                Text(valid ? "✔" : "✘").font(Theme.heading(16)).foregroundStyle(valid ? Theme.good : Theme.danger)   // U+2714 / U+2718
            }
            HStack(spacing: 6) {
                Button(L("Set current user")) { text = Multiplayer.userId; onPlayerIdTextUpdated() }.buttonStyle(ThemedButtonStyle(compact: true))
                Button(L("Player ID from clipboard")) { text = UIPasteboard.general.string ?? ""; onPlayerIdTextUpdated() }.buttonStyle(ThemedButtonStyle(compact: true))
                if let friends = onFriends { Button(L("Player ID from friends list")) { friends() }.buttonStyle(ThemedButtonStyle(compact: true)) }
            }
        }
    }
    /// Unciv onPlayerIdTextUpdated
    private func onPlayerIdTextUpdated() {
        if IdChecker.isValidPlayerId(text) {
            playerId = text.trimmingCharacters(in: .whitespacesAndNewlines)
            valid = true
        } else { valid = false }
    }
}

extension Ruleset {
    /// Unciv Ruleset.selectableVictories: the victories offered as checkboxes in the new game options, and enabled by the
    /// "all victories" default - those without "Will not be chosen for new games"
    var selectableVictories: [VictoryDef] {
        victories.filter { v in !v.uniques.contains { Unique($0).pattern == "Will not be chosen for new games" } }
    }
}
