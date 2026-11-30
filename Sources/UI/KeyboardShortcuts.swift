// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI

/// Unciv KeyboardBinding defaults for hardware keyboards (iPad / Mac): the world screen's keys, as KeyDispatcher entries
/// on an invisible view.
struct WorldKeyboardShortcuts: View {
    @ObservedObject var controller: GameController
    var onOptions: () -> Void = {}
    var onSave: () -> Void = {}
    var onLoad: () -> Void = {}
    var onNewGame: () -> Void = {}
    var onQuickSave: () -> Void = {}
    var onQuickLoad: () -> Void = {}
    var body: some View {
        // Unciv PlayerReadyScreen is a screen of its own; an open popup or a screen over the world vetoes these keys
        // (one presented over the root - a sheet, a cover, a popup window - takes them from it in KeyDispatcher)
        let live = controller.handoffTo == nil && !controller.worldShortcutsVetoed
        // Unciv KeyboardPanningListener is the world stage's own listener: no popup vetoes it, a screen pushed over the
        // world (its own stage) does
        let panning = controller.handoffTo == nil && controller.state.outcome == nil && !controller.screenPushedOverWorld
        ZStack {
            ForEach(bindings, id: \.name) { b in Color.clear.onKey(binding: b.name, enabled: live, perform: b.action) }
            ForEach(Self.pans, id: \.name) { p in
                Color.clear.onPanKey(binding: p.name, enabled: panning) { controller.scene.pan(dx: p.dx, dy: p.dy) }
            }
        }
        .frame(width: 0, height: 0).opacity(0).accessibilityHidden(true)
    }

    /// Unciv KeyboardPanningListener: the arrows, and W A S D as alternates (allowWASD on the world screen)
    static let pans: [(name: String, dx: CGFloat, dy: CGFloat)] = [
        ("Pan up", 0, 1), ("Pan down", 0, -1), ("Pan left", -1, 0), ("Pan right", 1, 0),
        ("Pan up alternate", 0, 1), ("Pan down alternate", 0, -1), ("Pan left alternate", -1, 0), ("Pan right alternate", 1, 0),
    ]

    /// Unciv WorldScreen.addKeyboardPresses (globalShortcuts) and the bindings its buttons carry (NextTurnButton,
    /// WorldScreenTopBar, TechPolicyDiplomacyButtons, UnitTable's IdleUnitButtons, AutoPlayStatusButton); MapPanning is `pans`.
    /// The SmallUnitButton's Cycle stays on that button (GameView).
    /// Sounds: a binding a button carries activates that button (ActorKeyShortcutDispatcher: `actor.activate(Keystroke)`),
    /// which plays its UncivSound as a press does (ActivationActionMap.kt:53-54) - `click()`, or the paper of the tech and
    /// Fog of War buttons; a globalShortcuts entry (WorldScreen.kt:280-318) and MapPanning only run their action, silent.
    private var bindings: [(name: String, action: () -> Void)] {
        let click = { Audio.shared.playButton(.click) }
        var out: [(name: String, action: () -> Void)] = [
            ("Deselect then Quit", { controller.deselectOrQuit() }),                                  // DeselectOrQuit
            // Menu: WorldScreenTopBar menuButton → WorldScreenMenuPopup, whose init stops AutoPlay
            ("Menu", { click(); controller.stopAutoPlay(); controller.menuExpertMode = false; controller.showMenu = true }),
            // NextTurn / NextTurnAlternate: the NextTurnButton's own bindings, which a disabled button does not answer
            ("Next turn", { if controller.nextTurnButtonEnabled { click(); controller.performNextTurnAction() } }),
            ("Next turn alternate", { if controller.nextTurnButtonEnabled { click(); controller.performNextTurnAction() } }),
        ]
        // Unciv AutoPlayStatusButton carries its two bindings, and WorldScreen.updateAutoPlayStatusButton builds that button
        // only with settings.autoPlay.showAutoPlayButton (off by default) - the same condition as the button (GameView)
        if UserSettings.showAutoPlayButton || controller.isAutoPlaying {
            // AutoPlayMenu: the button's onActivation - stop a running AutoPlay, else the menu on the player's turn
            out.append(("Open AutoPlay menu", { click(); if controller.isAutoPlaying { controller.stopAutoPlay() } else if controller.isMyTurn { controller.showAutoPlayMenu = true } }))
            // AutoPlay: directAutoPlay (GameController.directAutoPlay - never online, only for the current player); the binding
            // runs directAutoPlay itself (`keyShortcuts.add(KeyboardBinding.AutoPlay, action = directAutoPlay)`), no sound
            out.append(("Start AutoPlay", { controller.directAutoPlay() }))
        }
        out += [
            ("Empire overview", { click(); controller.showOverview = true }),                      // EmpireOverview: overviewButton, openEmpireOverview(), the last page
            ("Music player", { controller.showMusic = true }),                                     // MusicPlayer
            ("Developer console", { controller.openDeveloperConsole() }),                          // DeveloperConsole
            ("Idle Prev", { click(); controller.idleArrow(previous: true) }),                      // PrevIdleButton (IdleUnitButton.kt:33-34)
            ("Idle Next", { click(); controller.idleArrow(previous: false) }),                     // NextIdleButton
            ("Civilopedia", { controller.showCivilopedia = true }),                                // Civilopedia: openCivilopedia()
            ("Empire Overview Trades", { openOverview("Trades") }),
            ("Empire Overview Units", { openOverview("Units") }),
            ("Empire Overview Politics", { openOverview("Politics") }),
            ("Social policies", { click(); controller.showPolicies = true }),                      // SocialPolicies: policyButtonHolder
            // TechnologyTree: Unciv binds it to the tech button and to the spectator's "Fog of War" button, only one of which is there to take it
            ("Technology tree", { Audio.shared.playButton(.paper); if controller.player.isSpectator { controller.toggleFogOfWar() } else { controller.showTech = true } }),   // both buttons' UncivSound.Paper (TechPolicyDiplomacyButtons.kt:65, 73)
            ("Empire Overview Notifications", { openOverview("Notifications") }),
            ("Victory status", { controller.showVictory = true }),                                 // VictoryScreen
            ("Empire Overview Stats", { openOverview("Stats") }),
            ("Empire Overview Resources", { openOverview("Resources") }),
            ("Quick Save", { onQuickSave() }),                                                     // QuickSave.save(gameInfo, this)
            ("Quick Load", { onQuickLoad() }),                                                     // QuickSave.load(this)
            ("View capital city", { controller.viewCapitalCity() }),                               // ViewCapitalCity
            ("Options", { onOptions() }),                                                          // Options
            ("Save game", { onSave() }),                                                           // SaveGame
            ("Load game", { onLoad() }),                                                           // LoadGame
            // The display toggles: minimapWrapper.<button>.toggle(), as the minimap's toggle buttons do
            ("Toggle resource display", { UserSettings.showResourcesAndImprovements.toggle(); controller.overlaysChanged() }),   // resourceImageButton
            ("Toggle yield display", { UserSettings.showTileYields.toggle(); controller.overlaysChanged() }),
            ("New Game", { onNewGame() }),                                                         // NewGame: openNewGameScreen()
            ("Diplomacy", { click(); controller.showDiplomacy = true }),                           // Diplomacy: diplomacyButtonHolder
        ]
        // Unciv TechPolicyDiplomacyButtons: the espionage button and its binding exist only with espionage on
        if controller.state.espionageEnabled {
            out.append(("Espionage", { click(); controller.selectedSpyId = nil; controller.showEspionage = true }))   // espionageButtonHolder
        }
        out += [
            ("Undo", { if controller.canUndo { click() }; controller.undo() }),                    // Undo: undoButton, on the stage only while canUndo
            ("Toggle UI", { controller.toggleUI() }),                                              // ToggleUI
            ("Toggle Worked Tiles Display", { UserSettings.showWorkedTiles.toggle(); controller.overlaysChanged() }),
            ("Toggle Movement Display", { UserSettings.showUnitMovements.toggle(); controller.overlaysChanged() }),
            ("Toggle Improvement Display", { UserSettings.showPixelImprovements.toggle(); controller.overlaysChanged() }),   // improvementsImageButton
            ("Zoom in", { controller.zoomIn() }),                                                  // mapHolder.zoomIn()
            ("Zoom out", { controller.zoomOut() }),                                                // mapHolder.zoomOut()
        ]
        return out
    }

    /// Unciv WorldScreen.openEmpireOverview(category): the overview on that page, selection "".
    private func openOverview(_ page: String) {
        controller.overviewPage = page; controller.overviewSelect = ""; controller.showOverview = true
    }

}

/// A key that activates an on-screen button as Unciv's ActorKeyShortcutDispatcher does (`actor.activate(Keystroke)`):
/// the button's UncivSound, then its action (ActivationActionMap.kt:53-54) - a KeyDispatcher entry on the button. `key`
/// nil, an unassigned binding and a disabled button (Unciv Actor.isActive) answer nothing.
struct ActivationKey: ViewModifier {
    let binding: String?
    let key: KeySpec?
    var sound: ButtonSound = .click
    let action: () -> Void
    /// The binding's key now (none for an unassigned binding)
    init(binding: String?, sound: ButtonSound = .click, action: @escaping () -> Void) {
        self.binding = binding; self.key = nil; self.sound = sound; self.action = action
    }
    init(key: KeyEquivalent?, mods: EventModifiers = [], sound: ButtonSound = .click, action: @escaping () -> Void) {
        self.binding = nil; self.key = key.map { KeySpec(KeyStroke.name($0), mods) }; self.sound = sound; self.action = action
    }
    func body(content: Content) -> some View {
        if let binding { content.onKey(binding: binding, sound: sound, perform: action) }
        else { content.onKey(key, sound: sound, perform: action) }
    }
}

/// Unciv KeyboardBinding.Category.CityScreen: moving between cities, the citizen controls and the focus letters.
/// Sounds: Previous / Next city are CityScreen's globalShortcuts (CityScreen.kt:167-168), which only run their action -
/// silent; Reset Citizens and Avoid Growth activate their cells (CitizenManagementTable.kt:31, 47 `onActivation(binding)`)
/// and the focus keys the mini stats' icons (CityStatsTable.kt:436, the current focus's icon carrying "Default Focus"),
/// which click as a tap does (ActivationActionMap.kt:53-54) - only while the city can be changed, as those activations
/// are only added then (`if (cityScreen.canCityBeChanged())`). A focus key for the focus the city already has is carried
/// only by the citizen management cell while that expander is open (CitizenManagementTable.kt:76-79); ours takes it as
/// the closed expander's: no sound and no action. So is "Default Focus" in a Manual city: the current focus's icon is
/// the one carrying it (CityStatsTable.kt:428-431), and Manual has no icon. Such keys have no entry here at all.
/// ESC is the "Exit city" button's: `keyShortcuts.add(KeyCharAndCode.BACK)` with `onActivation { exit() }`
/// (CityScreen.kt:100-105) - KeyShortcutListener matches ESC to BACK, a fixed key no binding names - and clicks as a tap does.
/// While a popup is open on the city screen none of these answer (GameController.cityPopupOpen, `popupOpen`), nor under
/// a sheet, cover or popover presented over the root (KeyDispatcher).
struct CityKeyboardShortcuts: View {
    @ObservedObject var controller: GameController
    /// a popup the city screen keeps itself is open: the sell and purchase ConfirmPopups, the purchase failure popup, the
    /// construction menus
    var popupOpen = false
    var body: some View {
        let live = !popupOpen && !controller.cityPopupOpen
        ZStack {
            Color.clear.onKey(KeySpec("Esc"), enabled: live, sound: .click) { controller.exitCityScreen() }   // exitCityButton (BACK)
            bind("Previous city", enabled: live, sound: .silent) { controller.cycleCity(-1) }           // PreviousCity
            bind("Next city", enabled: live, sound: .silent) { controller.cycleCity(1) }                // NextCity
            bind("Reset Citizens", enabled: live && canChange) { controller.resetCitizens() }          // ResetCitizens
            bind("Avoid growth", enabled: live && canChange) { controller.toggleAvoidGrowth() }        // AvoidGrowth
            focus("Default Focus", "NoFocus", live)   // NoFocus ("Default Focus")
            focus("Food Focus", "FoodFocus", live)
            focus("Production Focus", "ProductionFocus", live)
            focus("Gold Focus", "GoldFocus", live)
            focus("Science Focus", "ScienceFocus", live)
            focus("Culture Focus", "CultureFocus", live)
        }
        .frame(width: 0, height: 0).opacity(0).accessibilityHidden(true)
    }
    /// Unciv CityScreen.canCityBeChanged: our turn, our city, not a puppet
    private var canChange: Bool {
        guard controller.isMyTurn, let c = controller.selectedCity else { return false }
        return c.civId == controller.state.playerId && !c.isPuppet
    }
    /// a focus key: there when it changes the focus - the icon of the focus the city has carries "Default Focus"
    private func focus(_ name: String, _ focus: String, _ live: Bool) -> some View {
        let current = controller.selectedCity?.cityFocus ?? "NoFocus"
        let enabled = canChange && current != focus && !(current == "Manual" && focus == "NoFocus")
        return bind(name, enabled: live && enabled) { controller.setCityFocus(focus) }
    }
    private func bind(_ name: String, enabled: Bool, sound: ButtonSound = .click, _ action: @escaping () -> Void) -> some View {
        Color.clear.onKey(binding: name, enabled: enabled, sound: sound, perform: action)
    }
}

/// Unciv MainMenuScreen's buttons and their bindings: R resume (only with an autosave to resume), Q quickstart, N new
/// game, L load, M multiplayer, E editor, D mods, O options; the Civilopedia button's F1. Every one is a button's
/// activation - getMenuButton's `table.onActivation(binding = binding)` (MainMenuScreen.kt:113) and the Civilopedia
/// button's `onActivation` with `keyShortcuts.add(KeyboardBinding.Civilopedia)` (:220-221) - so a key clicks as a tap does
/// (ActivationActionMap.kt:53-54). A screen presented over the main menu (Unciv pushes it) has the keys.
struct MainMenuKeyboardShortcuts: View {
    var onResume: (() -> Void)? = nil
    var onQuickstart: () -> Void = {}
    var onNewGame: () -> Void = {}
    var onLoad: () -> Void = {}
    var onMultiplayer: () -> Void = {}
    var onEditor: () -> Void = {}
    var onMods: () -> Void = {}
    var onOptions: () -> Void = {}
    var onCivilopedia: () -> Void = {}
    var body: some View {
        ZStack {
            menuKey("Resume", onResume)
            menuKey("Quickstart", onQuickstart)
            menuKey("Start new game", onNewGame)
            menuKey("Main menu: Load game", onLoad)
            menuKey("Multiplayer", onMultiplayer)
            menuKey("Map editor", onEditor)
            menuKey("Mods", onMods)
            menuKey("Main menu: Options", onOptions)
            menuKey("Civilopedia", onCivilopedia)   // civilopediaButton.keyShortcuts.add(KeyboardBinding.Civilopedia) - F1
        }
        .frame(width: 0, height: 0).opacity(0).accessibilityHidden(true)
    }
    private func menuKey(_ name: String, _ action: (() -> Void)?) -> some View {
        Color.clear.onKey(binding: action == nil ? nil : name, sound: .click) { action?() }
    }
}
