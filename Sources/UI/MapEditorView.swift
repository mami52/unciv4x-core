// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI
import SpriteKit
import UniformTypeIdentifiers
import GameController

extension View {
    /// Unciv `addTooltip(text)` (always = false): UncivTooltip adds the tip only while a hardware keyboard is there
    /// (`if (!(always || GUI.keyboardAvailable)) return`, UncivTooltip.kt:253) - nothing on a touch-only device, a
    /// pointer's hover tooltip otherwise (as the city screen's "Move unit out of city first", see MIRROR.md)
    @ViewBuilder func keyboardTooltip(_ text: String) -> some View {
        if GCKeyboard.coalesced != nil { self.help(text) } else { self }
    }
}

/// Unciv MapEditorScreen: the map on the left, a tabbed pane (View · Generate · Edit · Load · Save · Mods · Options) on the right.
/// Presented as a full-screen cover, so everything stays in-place (no sheets or menus – they hang SwiftUI here).
struct MapEditorView: View {
    @StateObject private var controller: GameController
    let onClose: () -> Void
    @State private var tab = "View"   // Unciv MapEditorMainTabs.selectPage(0)
    /// Unciv MapEditorViewTab: the "{Natural Wonders} (n)" and "{Starting locations} (n)" ExpanderTabs, startsOutOpened = false,
    /// built again - closed - each time the tab is activated (update())
    @State private var viewWondersOpen = false
    @State private var viewStartsOpen = false
    /// The Edit tab's sub-pages shown so far: each keeps its own scroll position (TabbedPager page.scrollY)
    @State private var visitedEditSubTabs: Set<Int> = []
    @State private var mainTabTapped = false   // the next tab change came from a tap on its button (selectPage centerButton = false)
    /// Unciv MapEditorEditTab.brushHandlerType: None (nil) until a brush is picked, so a tap paints nothing.
    @State private var brush: EditorBrush? = nil
    /// The brush cell's actor: the last setBrush's brush, kept when the handler goes back to None
    @State private var shownBrush: EditorBrush? = nil
    /// Unciv MapEditorEditTab.subTabs.activePage (nil is -1)
    @State private var editSubTab: Int? = nil
    struct EditSubTabScroll: Equatable { let index: Int; let center: Bool }
    @State private var editSubTabScrollRequest: EditSubTabScroll? = nil
    /// Unciv MapEditorScreen.editTabsNeedRefresh: set by every new map holder (the editor's first included), read and
    /// cleared by the Edit tab's next activation
    @State private var editTabsNeedRefresh = true
    /// Unciv MapEditorEditTab.randomness: `MapGenerationRandomness()`, whose RNG starts as Random(42) - drawn by the
    /// strategic resource brush and the river target pick, reseeded with the map seed only when a river is painted.
    @State private var randomness = SeededRandom(seed: 42)
    /// Unciv MapEditorEditTab: 1-5 paint a hex radius of that size, 6 is flood fill.
    @State private var brushSize = 1
    /// Unciv MapEditorOptionsTab.TileMatchFuzziness, what flood fill treats as the same tile.
    @State private var matchFuzziness = "Complete match"
    /// Unciv MapEditorEditTab.tileMatchFuzziness: "Copy of same field in [MapEditorOptionsTab]", taken when the Edit tab
    /// is activated - a flood fill or a paint's revert check uses the value the Edit tab last saw
    @State private var editTileMatchFuzziness = "Complete match"
    /// Unciv tileMap.mapParameters.name: empty on a new or generated map, the file's name once saved or loaded
    @State private var mapParametersName = ""
    /// Unciv MapEditorViewTab's map parameters ExpanderTab: startsOutOpened = false
    @State private var parametersOpen = false
    @State private var starts: [StartingLocation] = []
    /// Unciv MapEditorEditStartsTab: the "Use for new game \"Select players\" button" choice new locations get.
    @State private var startUsage: StartingLocation.Usage = .player
    /// Unciv MapEditorEditStartsTab: the Usage read when the nation entry was clicked, captured by its brush
    @State private var startBrushUsage: StartingLocation.Usage = .player
    /// Unciv MapEditorEditTab.riverStartTile / riverEndTile for the "Spawn river from/to" brush.
    @State private var riverFrom: HexCoord? = nil
    @State private var riverTo: HexCoord? = nil
    /// Unciv ToastPopup(message, editorScreen[, time]): the editor's queue of short messages near the top of the stage
    @State private var toasts: [ToastItem] = []
    /// Unciv `Popup(editorScreen).addGoodSizedLabel(text).addCloseButton()`: a message that stays until "Close"
    @State private var popupMessage: String? = nil
    @State private var pendingMapDeletion: String? = nil   // Unciv MapEditorLoadTab: deleting a map is confirmed
    @State private var confirmExit = false                 // Unciv MapEditorScreen: leaving with unsaved changes is confirmed
    /// Unciv MapEditorScreen.askIfDirtyForLoad: loading another map over unsaved changes is confirmed first
    @State private var pendingLoad: (() -> Void)? = nil
    @State private var edited = false                      // Unciv MapEditorScreen.isDirty: changed since the last load, save or autosave
    // Generate tab (Unciv MapEditorGenerateTab)
    @State private var genType = "Pangaea"
    @State private var genSize = "Medium"
    @State private var genShape = "Rectangular"
    @State private var genWrap = false
    /// Unciv MapParametersTable.seedTextField - the text the "RNG Seed" field shows - and newMapParameters.seed, the value
    /// generation reads. An edit writes the field's number, 0 for none (`seedTextField.value?.toLong() ?: 0L`); reseed()
    /// and the table's rebuild (update) write the field from the value; generateMap turns a 0 value into the clock's
    /// (MapGenerator.kt:154-155) - in the editor the example map runs on newMapParameters itself, so the value is
    /// reseeded while the field keeps showing 0
    @State private var genSeed: String
    @State private var genSeedValue: UInt64
    @State private var genRandomizeSeed = true   // Unciv MapParametersTable.randomizeSeed: on by default
    @State private var genRuins = true
    @State private var genWonders = true
    @State private var genMirroring = "None"   // Unciv MapParametersTable.addMirrorSelectBox
    /// Unciv MapParametersTable(forMapEditor = true): the resource setting and the "Advanced Settings" expander's values
    /// (newMapParameters - the generator reads them on every Generate and generator step)
    @State private var genAdv = GameSettings()
    @State private var genResourceRichness = 0.1   // MapParameters.resourceRichness, a slider only in the map editor
    @State private var genAdvOpen = false         // ExpanderTab("Advanced Settings", startsOutOpened = false)
    @State private var genStep: String? = nil   // Unciv MapEditorGenerateStepsTab: the chosen generator stage
    @State private var genStepTicked: String? = nil   // the ticked box of the steps' ButtonGroup (minCheckCount 0)
    @State private var genPage = "New map"   // MapEditorGenerateTab: selectPage(0)
    /// Unciv newMapParameters.name: the last setup's (getDefaultParameters clones it) or a pasted one - a generated map
    /// keeps it as its own mapParameters.name
    @State private var genName = ""
    /// Unciv MapParametersTable.mapTypeExample: the latest example map, made when the editor opens and kept across tabs
    @State private var genExampleMap: GameMap? = nil
    /// bumped by MapParametersTable.update() - a paste rebuilds the table, which generates a new example
    @State private var genParametersUpdates = 0
    /// Unciv MapParametersTable.exampleMapGeneration: the newest job's number; an older job's map is dropped
    nonisolated(unsafe) private static var exampleMapGeneration = 0
    private static let exampleMapQueue = DispatchQueue(label: "Generate example map", qos: .userInitiated)
    /// Unciv MapParametersTable's custom size fields, starting from the map size's (Medium's) radius, width and height
    @State private var genCustomRadius = MapSizePreset.Medium.radius
    @State private var genCustomWidth = MapSizePreset.Medium.width
    @State private var genCustomHeight = MapSizePreset.Medium.height
    @State private var genSizeFieldsVersion = 0   // bumped when the fields are written from outside (fixUndesiredSizes, paste)
    // Load/Save (Unciv MapEditorLoadTab / MapEditorSaveTab, each over a MapEditorFilesScroll)
    @State private var savedMaps = MapStore.listByModification()
    @State private var selectedSaved: String? = nil   // MapEditorLoadTab.chosenMap, cleared on every activation
    @State private var saveChosen: String? = nil      // MapEditorSaveTab.chosenMap
    @State private var saveName = ""                  // MapEditorSaveTab.mapNameTextField
    @State private var saving = false                 // setSaveButton(false): "Working..."
    /// MapEditorMainTabs: `addPage("Load", ..., disabled = load.noMapsAvailable())` - decided once, as the editor opens
    @State private var loadDisabled = MapStore.list().isEmpty && Ruleset.availableMods().allSatisfy { MapStore.modMaps(mods: [$0]).isEmpty }
    // Options: the overlay image (Unciv MapEditorScreen.overlayFile / overlayAlpha)
    @State private var overlayName: String? = nil
    @State private var overlayImage: UIImage? = nil
    @State private var overlayAlpha = 0.33
    // Mods (Unciv MapEditorModsTab): the selection on the page is newMapParameters' base ruleset and mods, the map's own
    // are tileMap.mapParameters' - a new map is Gods & Kings without mods (MapEditorScreen init)
    @State private var selectedBaseRuleset = Ruleset.baseRulesetName
    @State private var activeMods: [String] = []
    @State private var mapBaseRuleset = Ruleset.baseRulesetName
    @State private var mapMods: [String] = []
    /// Unciv MapEditorScreen.modsTabNeedsRefresh: set by every new map holder (the editor's first, a load, a generation,
    /// a world wrap change), cleared by applyRuleset; the Mods tab's next activation then shows the map's own ruleset
    /// (revertControls) - until then the page keeps newMapParameters' (the last setup's at first)
    @State private var modsTabNeedsRefresh = true
    /// The map's own MapParameters (tileMap.mapParameters) beyond its name, seed and ruleset, which the fields above and
    /// below keep: a loaded map's, or the Generate tab's for a generated one (newMapParameters is the generator's latest,
    /// mapParameters the map's); nil for the blank map the editor opens with
    @State private var mapParameters: MapParameters? = nil
    @State private var newMapParameters: GameSettings? = nil
    /// Unciv MapEditorGenerateStepsTab.actualMapParameters: `tileMap.mapParameters` of the map the editor opened with, read
    /// once when the tabs are built - after a load or a generation the step's copyParameters writes to that old map's
    /// parameters, so they reach the edited map only while it is still the first one
    @State private var mapIsEditorsFirst = true
    /// Unciv MapEditorGenerateTab.setButtonsEnabled(false): "Create" and "Generate" read "Working..." while a map is made
    @State private var generating = false
    /// AskFitMapToRulesetPopup: the incompatibilities listed before "Change map to fit selected ruleset?"
    @State private var pendingFit: [String]? = nil
    /// The "Extension mods" expander's open state, ExpanderTab persistenceID "NewGameExpansionMods" (shared with New Game)
    @State private var modsExpanderOpen = ExpanderTabMemory.isOpen("NewGameExpansionMods", startsOutOpened: true)
    /// The game's ruleset when the editor opened, put back when it closes (Unciv keeps the editor's ruleset to itself)
    @State private var rulesetBeforeEditor: (base: String, mods: [String])? = nil
    // Options
    /// Unciv MapEditorScreen.descriptionTextField / TileMap.description
    @State private var description = ""
    /// Unciv tileMap.description: the description field's text reaches the map only on a save (MapEditorSaveTab.kt:90,
    /// `tileMap.description = descriptionTextField.text`) - the autosave and the map copy write the last saved or loaded
    /// one (getMapCloneForSave), not the field as it is now
    @State private var mapDescription = ""
    /// Unciv tileMap.mapParameters.seed: a new map's MapParameters default (System.currentTimeMillis()), a generated map's
    /// generation seed, a loaded map's saved one
    @State private var mapSeed = UInt64(Date().timeIntervalSince1970 * 1000)
    /// Unciv MapEditorViewTab.roundRobinIndex: "Click-locating items with several instances: round robin, for simplicity only a global one"
    @State private var roundRobinIndex = 0
    /// EditorMapHolder.blinkAction: the running blink of the last setCenterPosition(blink = true)
    @State private var blinkTask: Task<Void, Never>? = nil
    /// Unciv MapEditorScreen(map = null): the editor opened on its blank map
    private let startsBlank: Bool
    private let tabs = ["View", "Generate", "Edit", "Load", "Save", "Mods", "Options"]
    /// MapEditorMainTabs.addPage icons: OtherIcons/Search, New, Terrains, Load, Checkmark, Mods, Settings
    private static let tabIcons: [String: (String, String)] = ["View": ("Search", "magnifyingglass"), "Generate": ("New", "doc.badge.plus"),
        "Edit": ("Terrains", "paintbrush"), "Load": ("Load", "tray.and.arrow.up"), "Save": ("Checkmark", "checkmark"),
        "Mods": ("Mods", "puzzlepiece"), "Options": ("Settings", "gearshape")]

    enum EditorBrush: Equatable {
        /// Unciv MapEditorEditTerrainTab / FeaturesTab ("Remove features") / WondersTab / ResourcesTab ("Remove resource") /
        /// ImprovementsTab ("Remove improvement"; Road and Railroad are its BrushHandlerType.Road brushes)
        case terrain(String), feature(String), clearFeatures, resource(String), clearResource, wonder(String), improvement(String), removeImprovement
        /// Unciv MapEditorEditStartsTab: one brush per nation ("" is the "Any Civ" entry) plus the eraser.
        case start(String), removeStarts
        /// Unciv MapEditorEditRiversTab: the three edges a tile owns, the eraser and the two-tile spawner.
        case riverEdge(Int), removeRivers, spawnRiver
        /// Unciv BrushHandlerType.Direct / River: the brush changes the tile as it is; the Tile and Road brushes go
        /// through MapEditorEditTab.paintTile (normalize, then keep or revert).
        /// The brushes of Unciv's Rivers sub-tab
        var isRiverBrush: Bool { switch self { case .riverEdge, .removeRivers, .spawnRiver: return true; default: return false } }
        var isDirect: Bool {
            switch self {
            case .start, .removeStarts, .riverEdge, .removeRivers: return true
            default: return false
            }
        }
    }

    static let toolsWidth: CGFloat = 330
    /// Unciv MapEditorToolsDrawer.splitAmount: 1 with the tabs out, 0 with only the handle left at the screen's edge
    @State private var splitAmount: CGFloat = 1
    @State private var drawerDragStart: CGFloat? = nil
    @State private var drawerDragged = false
    /// MapEditorToolsDrawer's handle (handleWidth 25 on a phone, MapEditorToolsDrawer.kt:17-60): the skin-coloured strip
    /// on the tabs' left edge with the OtherIcons/BackArrow (20) - pointing right while open, left while closed, hidden in
    /// between. A tap (a move under clickEpsilon 0.001) slides the drawer to the other end in 0.333 s; a drag moves it with
    /// the finger and leaves it where it is let go (touchUp returns when it was dragged)
    private var drawerHandle: some View {
        ZStack {
            Rectangle().fill(Theme.panelDark)
            if splitAmount == 0 || splitAmount == 1 {
                Image(systemName: "arrowtriangle.left.fill").font(.system(size: 14, weight: .bold)).foregroundStyle(Theme.cream)
                    .rotationEffect(.degrees(splitAmount == 1 ? 180 : 0))
            }
        }
        .frame(width: 25)
        .frame(maxHeight: .infinity)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .global)
            .onChanged { g in
                if drawerDragStart == nil { drawerDragStart = splitAmount; drawerDragged = false }
                let start = drawerDragStart ?? splitAmount
                let value = min(1, max(0, start - g.translation.width / MapEditorView.toolsWidth))   // xToSplitAmount
                if abs(value - start) >= 0.001 { drawerDragged = true }
                splitAmount = value
            }
            .onEnded { _ in
                let dragged = drawerDragged
                drawerDragStart = nil; drawerDragged = false
                if dragged { return }
                withAnimation(.linear(duration: 0.333)) { splitAmount = splitAmount > 0.5 ? 0 : 1 }   // SplitAmountAction
            })
    }

    /// Unciv's editor keys: MapEditorMainTabs' Ctrl+I/N/E/L/S/D/O pages, MapEditorScreen's Ctrl+N / Ctrl+G Generate pages
    /// and BACK (closeEditor), the KeyboardPanningListener's arrows (allowWASD = false; off while Load or Save is shown),
    /// the Edit tab's t/f/w/r/i/v/s pages, 1-5 brush sizes and Ctrl+F flood fill (MapEditorEditTab.kt:124-137), and the
    /// brush's Civilopedia key (linkCivilopedia: KeyboardBinding.Civilopedia).
    /// Sounds, as Unciv's activations: a page's key activates its TabbedPager button (`onActivation { selectPage(page) }`,
    /// `keyShortcuts.add(shortcutKey)`, TabbedPager.kt:564-569) and clicks while that button is enabled - the main tabs'
    /// Ctrl+I/N/E/L/S/D/O (Load disabled without maps, MapEditorMainTabs.kt:33-54), the Generate tab's Ctrl+N / Ctrl+G
    /// (MapEditorGenerateTab.kt:48-53, only while that tab is shown; MapEditorScreen's own Ctrl+N / Ctrl+G / BACK are
    /// globalShortcuts, MapEditorScreen.kt:124-126, silent), the Edit tab's page letters (MapEditorEditTab.kt:115-116, an
    /// enabled page) - and the brush cell's F1 (`brushActor.onActivation` with `keyShortcuts.add(KeyboardBinding.Civilopedia)`,
    /// :146-149); the brush sizes and Ctrl+F (`keyShortcuts.add('1') { brushSize = 1 }` ..., :132-137) and the panning
    /// keys only run their action (KeyboardPanningListener, allowWASD off, beside the dispatcher: no popup vetoes it; the
    /// Load tab turns it off, MapEditorLoadTab.kt:82-88). KeyDispatcher entries, silent: the click is played here.
    private var editorShortcuts: some View {
        let live = !controller.showCivilopedia && popupMessage == nil
        return ZStack {
            ForEach([("View", "i"), ("Edit", "e"), ("Load", "l"), ("Save", "s"), ("Mods", "d"), ("Options", "o")], id: \.0) { t, key in
                // selectPage(centerButton = false), as a tap: the button scrolled into view, not centred
                Color.clear.onKey(KeySpec(key, .control), enabled: live) { if !(t == "Load" && loadDisabled) { Audio.shared.playButton(.click); if t != tab { mainTabTapped = true }; tab = t } }
            }
            // the Generate page's button (and, on that page, its New map button) with the global selectGeneratePage(0)
            Color.clear.onKey(KeySpec("n", .control), enabled: live) { Audio.shared.playButton(.click); tab = "Generate"; genPage = "New map" }
            // the global selectGeneratePage(1), and the Partial button where the Generate page shows it
            Color.clear.onKey(KeySpec("g", .control), enabled: live) { if tab == "Generate" { Audio.shared.playButton(.click) }; tab = "Generate"; genPage = "Partial" }
            Color.clear.onKey(KeySpec("Esc"), enabled: live) { requestClose() }
            let panning = !controller.showCivilopedia && tab != "Load" && tab != "Save"
            Color.clear.onPanKey(binding: "Pan left", enabled: panning) { controller.scene.pan(dx: -1, dy: 0) }
            Color.clear.onPanKey(binding: "Pan right", enabled: panning) { controller.scene.pan(dx: 1, dy: 0) }
            Color.clear.onPanKey(binding: "Pan up", enabled: panning) { controller.scene.pan(dx: 0, dy: 1) }
            Color.clear.onPanKey(binding: "Pan down", enabled: panning) { controller.scene.pan(dx: 0, dy: -1) }
            if tab == "Edit" {
                // keyShortcuts.add('t') { selectPage(0) } ... ('s') { selectPage(6) }; 'u' selects the missing 8th page
                ForEach(Array(MapEditorView.editSubTabs.enumerated()), id: \.offset) { i, page in
                    Color.clear.onKey(KeySpec(String(page.key)), enabled: live) { if !editSubTabDisabled(i) { Audio.shared.playButton(.click) }; selectEditSubTab(i) }
                }
                ForEach(1...5, id: \.self) { n in Color.clear.onKey(KeySpec(String(n)), enabled: live) { brushSize = n } }
                Color.clear.onKey(KeySpec("f", .control), enabled: live) { brushSize = 6 }
                // the brush cell's KeyboardBinding.Civilopedia, while the Edit tab shows it
                Color.clear.onKey(binding: "Civilopedia", enabled: live, sound: .click) { openBrushCivilopedia() }
            }
        }
        .frame(width: 0, height: 0).opacity(0).accessibilityHidden(true)
    }

    /// Unciv MapEditorScreen.closeEditor: askIfDirty("Do you want to leave without saving the recent changes?", "Leave")
    private func requestClose() { if edited { confirmExit = true } else { closeEditor() } }
    /// Unciv MapEditorScreen.closeEditor after askIfDirty: the game's own ruleset comes back.
    private func closeEditor() {
        if let r = rulesetBeforeEditor { Ruleset.activate(mods: r.mods, baseRuleset: r.base) }
        onClose()
    }

    init(map: GameMap? = nil, starts: [StartingLocation] = [], name: String = "My Map", onClose: @escaping () -> Void) {
        // Unciv MapEditorScreen(map = null): `TileMap(MapSize.Tiny.radius, ruleset, false)` with mapSize Tiny - a hexagon
        // of the first land terrain that generates naturally (MapLandmassGenerator.getInitializationTerrain)
        let m = map ?? MapEditorView.blankTinyMap()
        startsBlank = map == nil
        _controller = StateObject(wrappedValue: GameController(state: GameState.editorState(map: m)))
        _starts = State(initialValue: starts)
        // Unciv MapEditorScreen.newMapParameters = getDefaultParameters(): the last game setup's MapParameters, reseeded,
        // with the base rulesets taken out of its mods - or MapParameters() (hexagonal Pangaea, Medium) when there is none
        let d = UserSettings.lastGameSetup
        let base = GameSettings()
        let p = d ?? base
        // Unciv's newMapParameters.type stays what the last setup had - "Custom" after a game on a map file, as
        // MapOptionsTable's Custom branch sets it (MapOptionsTable.kt:35-36) - while its TranslatedSelectBox shows its
        // first entry for a value it does not list, and a Create or the example map meanwhile runs MapLandmassGenerator on
        // that unknown type: land only, no water (MapEditorScreen.kt:156-169). Departure (decided 11 October 2026,
        // MIRROR.md): ours takes the entry the box shows - the first for a last setup on Custom or a type the box lacks
        _genType = State(initialValue: MapEditorView.shownGenerationType(d?.mapMainType == "Custom" ? "Custom" : p.mapType))
        _genShape = State(initialValue: d?.mapShape ?? "Hexagonal")   // MapParameters.shape = MapShape.hexagonal
        // the world size box shows its first entry for a name it does not list, and updateWorldSizeTable (run as the
        // table is built) makes that the size (MapParametersTable.kt:236-246, 309-319)
        _genSize = State(initialValue: (NewGameScreen.worldSizeNames + ["Custom"]).contains(p.mapSizeName) ? p.mapSizeName : NewGameScreen.worldSizeNames[0])
        let fields = NewGameScreen.customSizeFields(p)
        _genCustomRadius = State(initialValue: fields.radius); _genCustomWidth = State(initialValue: fields.width); _genCustomHeight = State(initialValue: fields.height)
        _genWrap = State(initialValue: p.worldWrap)
        _genRuins = State(initialValue: p.ancientRuins); _genWonders = State(initialValue: p.naturalWonders)
        _genMirroring = State(initialValue: p.mirroring)
        _genResourceRichness = State(initialValue: p.resourceRichness)
        var adv = GameSettings()
        adv.resourceSetting = p.resourceSetting; adv.strategicBalance = p.strategicBalance; adv.legendaryStart = p.legendaryStart
        adv.elevationExponent = p.elevationExponent; adv.temperatureIntensity = p.temperatureIntensity; adv.temperatureShift = p.temperatureShift
        adv.vegetationRichness = p.vegetationRichness; adv.rareFeaturesRichness = p.rareFeaturesRichness; adv.waterThreshold = p.waterThreshold
        adv.maxCoastExtension = p.maxCoastExtension; adv.tilesPerBiomeArea = p.tilesPerBiomeArea
        _genAdv = State(initialValue: adv)
        let mapBase = p.mapParametersBaseRuleset ?? Ruleset.baseRulesetName
        _selectedBaseRuleset = State(initialValue: mapBase)
        _activeMods = State(initialValue: (p.mapParametersMods ?? []).filter { !Ruleset.baseRulesets.contains($0) })   // mods.removeAll(base rulesets)
        _genName = State(initialValue: d?.mapParametersName ?? "")
        let seed = NewGameScreen.freshSeed()   // getDefaultParameters: reseed() - MapParameters.seed = System.currentTimeMillis()
        _genSeed = State(initialValue: NewGameScreen.seedString(seed)); _genSeedValue = State(initialValue: seed)
        if map != nil { _mapParametersName = State(initialValue: name) }   // MapEditorScreen(map): the map's own mapParameters.name
        self.onClose = onClose
    }

    /// The map's MapParameters as Unciv holds them: a loaded or generated map's own, else the blank editor map's
    private var mapParametersOrBlank: MapParameters { mapParameters ?? MapEditorView.blankMapParameters() }
    /// The Generate tab's "Map Generation Type" entries (Unciv addMapTypeSelectBox: `mapTypes + MapType.empty` for the editor)
    static let generationTypes = MapTypeInfo.generatedTypes + ["Empty"]
    /// The entry the generation type box shows for a type - its first for one it does not list, as TranslatedSelectBox
    /// does - which is the type ours generates with (a departure for "Custom", see the init)
    static func shownGenerationType(_ type: String) -> String { generationTypes.contains(type) ? type : generationTypes[0] }
    /// Unciv MapEditorScreen(map = null): `TileMap(MapSize.Tiny.radius, ruleset, false).apply { mapParameters.mapSize =
    /// MapSize.Tiny }` - a fresh MapParameters (hexagonal, Pangaea, default resources and generator values) at Tiny size
    /// (MapEditorScreen.kt:102-106); ours started from GameSettings(), whose shape is Rectangular and size Medium
    static func blankMapParameters() -> MapParameters {
        var p = defaultMapParameters()
        p.mapSize = UncivMapSize(preset: .Tiny, shape: p.shape)
        return p
    }
    /// Unciv MapParameters(): hexagonal Pangaea at Medium - what a map file without mapParameters is read with
    /// (TileMap.mapParameters' initializer, MapParameters.kt:73-77)
    static func defaultMapParameters() -> MapParameters {
        var p = MapParameters()
        p.mapSize = UncivMapSize(preset: .Medium, shape: p.shape)
        return p
    }

    /// Unciv TileMap(radius = MapSize.Tiny.radius, ruleset, worldWrap = false), mapParameters.mapSize = MapSize.Tiny.
    static func blankTinyMap() -> GameMap {
        let rs = Ruleset.shared
        let land = rs.terrainOrder.compactMap { rs.terrains[$0] }.first { $0.type == .land && !$0.uniques.hasUnique("Doesn't generate naturally") }?.name ?? "Grassland"
        let radius = MapSizePreset.Tiny.radius
        var m = GameMap(uncivPositions: HexMath.hexCoordsInDistance(origin: (0, 0), distance: radius, worldWrap: false), wrapX: false, baseTerrain: land)
        m.uncivSize = UncivMapSize(preset: .Tiny, shape: "Hexagonal")   // Unciv MapParameters.shape defaults to hexagonal
        m.hexRadius = radius
        return m
    }

    var body: some View {
        ZStack {
            SpriteView(scene: controller.scene, preferredFramesPerSecond: 60).ignoresSafeArea().bleedIntoCutout()
            HStack(spacing: 0) {
                Spacer(minLength: 0)
                drawerHandle
                VStack(spacing: 6) {
                    HStack {
                        // TabbedPager.selectPage: a tapped page's button is brought fully into view, a page selected from
                        // code (loadMap's selectPage(0), Partial's selectGeneratePage) has its button centred (TabbedPager.kt:410-415)
                        ScrollViewReader { proxy in
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 4) { ForEach(tabs, id: \.self) { t in
                                    Button { if t != tab { mainTabTapped = true }; tab = t } label: {
                                        HStack(spacing: 4) { ArtIcon(name: MapEditorView.tabIcons[t]!.0, folder: "OtherIcons", fallback: MapEditorView.tabIcons[t]!.1, size: 16); Text(L(t)) }
                                    }.buttonStyle(ThemedButtonStyle(filled: tab == t, compact: true))
                                    .disabled(t == "Load" && loadDisabled).opacity(t == "Load" && loadDisabled ? 0.5 : 1)
                                    .id("mainTab" + t)
                                } }
                            }
                            .onChange(of: tab) { _, t in
                                withAnimation { proxy.scrollTo("mainTab" + t, anchor: mainTabTapped ? nil : .center) }
                                mainTabTapped = false
                            }
                        }
                        Button { requestClose() } label: { Image(systemName: "xmark").font(.system(size: 14, weight: .bold)).foregroundStyle(Theme.gold).frame(width: 30, height: 30).background(Circle().fill(Theme.panelDark)) }
                    }
                    // MapEditorLoadTab / MapEditorSaveTab.activated: `pager.setScrollDisabled(true)` - the page fills the
                    // tabs' height, its file list scrolling on its own above the buttons
                    if tab == "Load" || tab == "Save" {
                        VStack(alignment: .leading, spacing: 8) { if tab == "Load" { loadTab } else { saveTab } }
                            .frame(maxHeight: .infinity, alignment: .top)
                    } else if tab == "Edit" {
                        // MapEditorEditTab.activated: `pager.setScrollDisabled(true)` - the sub-tabs' pager scrolls its page
                        editTab.frame(maxHeight: .infinity, alignment: .top)
                    } else {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 8) {
                                switch tab {
                                case "View": viewTab
                                case "Generate": generateTab
                                case "Load": loadTab
                                case "Save": saveTab
                                case "Mods": modsTab
                                default: optionsTab
                                }
                            }
                            .padding(.trailing, 4)   // the scroll view clips at its edge: a switch reaching it lost its last points
                        }
                    }
                }
                .padding(8)
                .frame(width: MapEditorView.toolsWidth)
                .background(Theme.panelDark.opacity(0.94))
            }
            // MapEditorToolsDrawer: the handle and the tabs slide right by (1 - splitAmount) of the tabs' width
            .offset(x: (1 - splitAmount) * MapEditorView.toolsWidth)
            // Unciv newMapHolder: `if (settings.showZoomButtons)` a ZoomButtonPair ("+", then "–" 10 to its right) at
            // (10, 10), added to the stage after the tabs (MapEditorScreen.kt:235-239, ZoomButtonPair.kt)
            if UserSettings.showZoomButtons {
                VStack {
                    Spacer()
                    HStack(spacing: 10) {
                        Button { controller.zoomIn() } label: { Text("+").font(Theme.font(.xl, weight: .bold)).frame(width: 30, height: 28) }.buttonStyle(ThemedButtonStyle(compact: true))
                        Button { controller.zoomOut() } label: { Text("–").font(Theme.font(.xl, weight: .bold)).frame(width: 30, height: 28) }.buttonStyle(ThemedButtonStyle(compact: true))
                        Spacer()
                    }
                }.padding(10)
            }
            // Unciv openCivilopedia over the editor (CivilopediaScreen on getCivilopediaRuleset(), the editor's ruleset)
            if controller.showCivilopedia {
                CivilopediaScreen(controller: controller).zIndex(10)
            }
        }
        .background(editorShortcuts)
        .onChange(of: exampleMapTrigger, initial: true) { _, _ in generateExampleMap() }
        .foregroundStyle(Theme.cream)
        // Unciv ToastPopup on the editor's stage: one at a time near the top, the next when it closes
        .overlay { ToastStack(queue: $toasts).allowsHitTesting(!toasts.isEmpty) }
        .confirmPopup(popupMessage ?? "", isPresented: Binding(get: { popupMessage != nil }, set: { if !$0 { popupMessage = nil } })) {
            Button(L("Close"), role: .cancel) { popupMessage = nil }   // Popup.addCloseButton()
        }
        .onAppear {
            controller.scene.isMapEditor = true   // Unciv EditorMapHolder: plain TileGroups, not WorldTileGroups
            controller.scene.editorStartingLocations = starts   // drawn on the tiles (TileLayerMisc.updateStartingLocationIcon)
            controller.editorPaint = { hex in paint(hex) }
            controller.editorDragPaint = { hex in dragPaint(hex) }
            if rulesetBeforeEditor == nil {
                rulesetBeforeEditor = (Ruleset.currentBaseRuleset, Ruleset.shared.mods)
                // Unciv MapEditorScreen(map = null): `ruleset = RulesetCache[BaseRuleset.Civ_V_GnK.fullName]` - no mods, and
                // the blank map is laid out in it
                if startsBlank && (Ruleset.currentBaseRuleset != Ruleset.baseRulesetName || !Ruleset.shared.mods.isEmpty) {
                    Ruleset.activate(mods: [], baseRuleset: Ruleset.baseRulesetName)
                    controller.state.map = MapEditorView.blankTinyMap()
                    refreshEditorCiv()
                    controller.scene.resetTiles(); controller.scene.scrollToMiddle()   // the holder is built on this map
                }
                controller.state.map.assignContinents(.ensure)   // the View tab is the first one activated
            }
            controller.refresh()
            if let entry = StoreShots.editorEntry { screenshotScene(entry) }
        }
        // Unciv TileLayerMisc.updateStartingLocationIcon reads tileMap.startingLocationsByNation on every tile update: a
        // brush, a load or a generation that changes the starts redraws their icons
        .onChange(of: starts) { _, v in
            controller.scene.editorStartingLocations = v
            controller.refresh()
        }
        // Unciv MapEditorViewTab: deactivated hides the selection and the tile's info, activated runs update() -
        // `tileMap.assignContinents(Ensure)` first; the other tabs leave the highlights as they are (the Edit tab's
        // painted tiles stay lit on the next tab)
        .onChange(of: tab) { oldTab, newTab in
            if oldTab == "View" { controller.infoTile = nil; controller.editorHighlight = [] }
            // MapEditorLoadTab / MapEditorSaveTab.activated: mapFiles.updateMaps(), selectFile(null)
            if newTab == "Load" { savedMaps = MapStore.listByModification(); selectedSaved = nil }
            if newTab == "Save" { savedMaps = MapStore.listByModification(); selectSaveFile(nil) }
            // MapEditorModsTab.activated: `if (!editorScreen.modsTabNeedsRefresh) return; ...; revertControls()`
            if newTab == "Mods" && modsTabNeedsRefresh { modsTabNeedsRefresh = false; selectedBaseRuleset = mapBaseRuleset; activeMods = mapMods }
            if newTab == "View" { controller.state.map.assignContinents(.ensure); viewWondersOpen = false; viewStartsOpen = false }
            if newTab == "Edit" { refreshEditTabsIfNeeded(); editTileMatchFuzziness = matchFuzziness }   // MapEditorEditTab.activated
            controller.refresh(full: false)
        }
        .confirmPopup(L("Are you sure you want to delete this map?"), isPresented: Binding(get: { pendingMapDeletion != nil }, set: { if !$0 { pendingMapDeletion = nil } })) {
            Button(L("Cancel"), role: .cancel) { pendingMapDeletion = nil }
            Button(L("Delete map"), role: .destructive) {
                // `chosenMap!!.delete(); mapFiles.updateMaps()` - the choice itself stays (MapEditorLoadTab/SaveTab.deleteHandler)
                if let m = pendingMapDeletion { MapStore.delete(name: m); savedMaps = MapStore.listByModification() }
                pendingMapDeletion = nil
            }
        }
        .confirmPopup(L("Do you want to leave without saving the recent changes?"), isPresented: $confirmExit) {
            Button(L("Cancel"), role: .cancel) { }
            Button(L("Leave"), role: .destructive) { closeEditor() }
        }
        .confirmPopup(L("Do you want to load another map without saving the recent changes?"), isPresented: Binding(get: { pendingLoad != nil }, set: { if !$0 { pendingLoad = nil } })) {
            Button(L("Cancel"), role: .cancel) { pendingLoad = nil }
            Button(L("Load map"), role: .destructive) { let action = pendingLoad; pendingLoad = nil; action?() }
        }
        // Unciv MapEditorScreen.startMapAutosaveLoop: every 10 seconds a changed map is saved as "Autosave" (continents
        // reassigned on the copy) and the map counts as saved; the loop ends with the editor
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 10_000_000_000)
                if Task.isCancelled { return }
                guard edited else { continue }
                do {
                    try MapStore.save(currentCustomMap(), name: "Autosave")
                    edited = false
                } catch { /* Unciv: Log.error("Failed to autosave map") */ }
            }
        }
        .screenShown("map_editor")
    }

    /// `--screenshot-scene editor --entry <tab>[+paint|+river|+tile|+adv|+sub<n>]` (StoreShots.editorEntry)
    private func screenshotScene(_ entry: String) {
        let parts = entry.split(separator: "+").map(String.init)
        if let t = parts.first, tabs.contains(t) { tab = t }
        let tiles = controller.state.map.tiles
        guard parts.count > 1, !tiles.isEmpty else { return }
        // the tile two columns left of the map's middle, which the open drawer leaves in view
        let xs = tiles.map { $0.coord.pixelCenter.x }, ys = tiles.map { $0.coord.pixelCenter.y }
        let target = CGPoint(x: (xs.min()! + xs.max()!) / 2 - 2 * HexCoord.colStep, y: (ys.min()! + ys.max()!) / 2)
        let middle = tiles.min { hypot($0.coord.pixelCenter.x - target.x, $0.coord.pixelCenter.y - target.y) < hypot($1.coord.pixelCenter.x - target.x, $1.coord.pixelCenter.y - target.y) }!.coord
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            switch parts[1] {
            case "paint": setBrush(.terrain("Desert")); brushSize = 2; paint(middle)
            case "river": setBrush(.spawnRiver); paint(middle)
            case "tile": paint(middle)
            case "adv": genAdvOpen = true   // the Generate tab's Advanced Settings open
            // "fit": a Plains tile with Salt (Gods & Kings only), then Vanilla applied on the Mods page - AskFitMapToRulesetPopup
            case "fit":
                paintTilesWithBrush(middle, .terrain("Plains")); paintTilesWithBrush(middle, .resource("Salt")); controller.refresh()
                selectedBaseRuleset = Ruleset.vanillaRulesetName; activeMods = []; applyRulesetControls()
            // "sub<n>": the Edit tab's sub-tab n (0 Terrain ... 6 Starting locations), with its first brush picked
            case let p where p.hasPrefix("sub"):
                if let i = Int(p.dropFirst(3)) {
                    selectEditSubTab(i)
                    switch i {
                    case 3: if let r = editorResources.first(where: { $0.resourceType == "Strategic" }) { setBrush(.resource(r.name)) }
                    case 5: setBrush(.riverEdge(HexCoord.dirS))
                    case 6: pickStartingLocationBrush(editorNations.dropFirst().first ?? "")
                    default: break
                    }
                }
            default: break
            }
        }
    }
    /// Unciv `ToastPopup(text, editorScreen, time)` - 2000 ms unless given
    private func toast(_ text: String, time: UInt64 = 2000) { toasts.append(ToastItem(text: text, time: time)) }

    /// Unciv MapEditorScreen.askIfDirty("Do you want to load another map without saving the recent changes?", "Load map")
    private func askIfDirtyForLoad(_ action: @escaping () -> Void) {
        if edited { pendingLoad = action } else { action() }
    }

    /// The map as MapEditorScreen.getMapCloneForSave hands it to MapSaver: the tiles, the starting locations, the map's
    /// description (tileMap.description - the field's text as the last save wrote it), the seed and the ruleset.
    private func currentCustomMap() -> CustomMap {
        var map = controller.state.map
        var p = mapParametersOrBlank
        p.name = mapParametersName; p.seed = Int64(bitPattern: mapSeed); p.baseRuleset = mapBaseRuleset; p.mods = mapMods
        // the size and wrap the map has now (a world wrap change sets `tileMap.mapParameters.worldWrap`)
        p.mapSize = map.uncivSize; if let shape = map.uncivSize?.shape { p.shape = shape }
        p.worldWrap = map.wrapX
        map.mapParameters = p
        return CustomMap(map: map, startingLocations: starts, description: mapDescription)
    }

    /// Unciv MapEditorViewTab.updateMockCiv / EditorMapHolder's viewer: the editor's civ sees the whole map and knows
    /// every tech of the editor's ruleset.
    private func refreshEditorCiv() {
        guard let i = controller.state.civIndex(controller.state.playerId) else { return }
        controller.state.civs[i].explored = Set(controller.state.map.tiles.map { $0.coord })
        controller.state.civs[i].techs = Set(controller.state.rs.techs.keys)
    }

    // MARK: View tab (Unciv MapEditorViewTab: tile info + map statistics)
    private var viewTab: some View {
        let s = controller.state
        let map = s.map
        return VStack(alignment: .leading, spacing: 6) {
            // Unciv MapEditorViewTab.update: ExpanderTab(mapParameters.name.ifEmpty { "New map" }, startsOutOpened = false)
            // holding a WrappableLabel of mapParameters.toString() with its "\"name\" " taken out
            DisclosureGroup(isExpanded: $parametersOpen) {
                Text(L(MapEditorView.mapParametersText(map, name: mapParametersName, seed: mapSeed, parameters: mapParameters))).font(Theme.small).frame(maxWidth: .infinity, alignment: .leading)
            } label: {
                Text(L(mapParametersName.isEmpty ? "New map" : mapParametersName)).font(Theme.heading(14)).foregroundStyle(Theme.gold)
            }
            // Unciv MapEditorViewTab: "Area: [area] tiles, [water]% water, [impassable]% impassable, [n] continents/islands" -
            // tileMap.values, isWater and isImpassible() (the last terrain), `(count * 100f / area).toInt()`
            let real = map.tilesInUncivOrder()
            let area = real.count
            Text(L("Area: [\(area)] tiles, [\(percent(real.filter { $0.isWater }.count, of: area))]% water, [\(percent(real.filter { s.lastTerrainOf($0)?.impassable == true }.count, of: area))]% impassable, [\(map.continentSizes.count)] continents/islands")).font(Theme.caption).foregroundStyle(Theme.creamDim)
            // Unciv MapEditorViewTab: `add(editorScreen.descriptionTextField).growX()` under the statistics, no title;
            // descriptionTextField.onChange { isDirty = true } - typing, not a map load, marks the map changed
            TextField(L("Enter a description for the users of this map"), text: Binding(get: { description }, set: { description = $0; edited = true }))
                .textFieldStyle(.roundedBorder).font(Theme.body)
            // Unciv: "{Natural Wonders} (n)" - the wonders on the map by translated name, "{name} (count)" when several;
            // a tap scrolls round-robin to the next tile with it
            let wonders = naturalWonderCounts(real)
            if !wonders.isEmpty {
                Expander("\(L("Natural Wonders")) (\(wonders.count))", open: $viewWondersOpen, compact: true) {
                    ForEach(Array(wonders.enumerated()), id: \.offset) { _, w in
                        Button(w.count == 1 ? L(w.name) : "\(L(w.name)) (\(w.count))") { scrollToNextTile(of: real.filter { $0.naturalWonder == w.name }.map { $0.coord }) }
                            .font(Theme.small).buttonStyle(.uncivPlain)
                    }
                }
            }
            // Unciv: "{Starting locations} (nations)" - getStartingLocationSummary, city-states last, by translated name
            let byNation = startingLocationsByNation()
            if !byNation.isEmpty {
                Expander("\(L("Starting locations")) (\(byNation.count))", open: $viewStartsOpen, compact: true) {
                    ForEach(Array(startingLocationSummary(byNation).enumerated()), id: \.offset) { _, entry in
                        Button(entry.count == 1 ? L(entry.name) : "\(L(entry.name)) (\(entry.count))") { scrollToNextTile(of: byNation.first { $0.nation == entry.key }?.tiles ?? []) }
                            .font(Theme.small).buttonStyle(.uncivPlain)
                    }
                }
            }
            Divider2()
            if let t = controller.infoTile {
                // Unciv MapEditorViewTab.tileClickHandler: position, TileDescription, the yields as the all-tech mock civ
                // sees them (no city), the starting locations, the continent
                let p = map.uncivPosition(t)
                Text(L("Position: [(\(p.x),\(p.y))]")).font(Theme.small)
                // TileDescription.toMarkup's lines, each with its Civilopedia link (MarkupRenderer: `editorScreen.openCivilopedia(it)`)
                ForEach(Array(controller.tileDescriptionLines(t).enumerated()), id: \.offset) { _, line in
                    if let link = line.link {
                        Button { openCivilopedia(link) } label: { Text(line.text).font(Theme.small).foregroundStyle(line.color ?? Theme.cream) }.buttonStyle(.uncivPlain)
                    } else {
                        Text(line.text).font(Theme.small).foregroundStyle(line.color ?? Theme.cream)
                    }
                }
                if let tile = map[t] {
                    let stats = s.tileStats(tile, civId: s.playerId, city: nil)
                    if !stats.isEmpty { Text(stats.uncivText).font(Theme.small) }
                }
                let nations = tileStartingLocationSummary(t)
                if !nations.isEmpty { Text(L("Starting location(s): [\(nations)]")).font(Theme.small).foregroundStyle(Theme.gold) }
                if let tile = map[t], tile.continent >= 0 {
                    // Unciv: the line links to "continent" - editorScreen.hideSelection(), then every tile whose getContinent()
                    // matches is highlighted Color.BROWN.darken(0.5f)
                    Button(L("Continent: [\(tile.continent)] ([\(map.continentSizes[tile.continent] ?? 0)] tiles)")) {
                        controller.editorHighlight = controller.state.map.tiles.filter { $0.continent == tile.continent }.map { .init(coord: $0.coord, color: GameController.EditorHighlight.continent) }
                        controller.refresh(full: false)
                    }.font(Theme.small).buttonStyle(.uncivPlain)
                }
                // Unciv: "Resource abundance" - an UncivSlider 0..42 step 1 snapping (threshold 5) to 0-10, 12, 15, 20, 30, 40 -
                // for a resource with an amount or a strategic one; it sets tile.resourceAmount, updates the tile, isDirty
                if let tile = map[t], let r = tile.resource,
                   tile.resourceAmount > 0 || Ruleset.shared.resources[r]?.resourceType == "Strategic" {
                    Divider2()
                    // `add("Resource abundance".toLabel()).left().growX(); add(slider).right().minWidth(80f).fillX().padTop(15f)`
                    HStack(spacing: 6) {
                        Text(L("Resource abundance")).font(Theme.small)
                        Spacer(minLength: 0)
                        // `UncivSlider(0f, 42f, 1f, initial = tile.resourceAmount.toFloat())` with
                        // `setSnapToValues(threshold = 5f, 0f..10f, 12f, 15f, 20f, 30f, 40f)` (MapEditorViewTab.kt:231-238):
                        // a drag snaps and then rounds to the step, "-" / "+" walk through the snap values
                        UncivSliderView(value: Binding(get: { Double(controller.state.map[t]?.resourceAmount ?? 0) },
                                                       set: { setResourceAmount(t, $0) }),
                                        range: 0...42, step: 1, tip: { String(Int($0)) },
                                        snapValues: MapEditorView.resourceAbundanceSnapValues, snapThreshold: 5)
                            .frame(minWidth: Theme.stage(80))
                    }.padding(.top, Theme.stage(15))   // Theme.stage
                }
            }   // Unciv: tileDataCell stays empty until a tile is clicked
            Divider2()
            // MapEditorViewTab: `add("Exit map editor".toTextButton().apply { onClick(editorScreen::closeEditor) })`
            Button(L("Exit map editor")) { requestClose() }.buttonStyle(ThemedButtonStyle(compact: true)).frame(maxWidth: .infinity)
        }
    }

    /// Unciv MapEditorViewTab statistics: `(count * 100f / area).toInt()` - a Float share, truncated.
    private func percent(_ part: Int, of total: Int) -> Int { total <= 0 ? 0 : Int(Float(part) * 100 / Float(total)) }

    /// Unciv MapParameters.toString() as MapEditorViewTab shows it (the "\"name\" " part taken out): "(" the size's name
    /// unless Custom, "{World Wrap} " when wrapped, the shape and displayMapDimensions - "R"radius on a hexagonal or flat
    /// earth map, else "width"x"height", "w" when wrapped - then ")", " {Resource Setting}: {..}" unless Default,
    /// " {Strategic Balance}", " {Legendary Start}"; a named map adds a second line with its generation type (not for
    /// Custom or Empty), "{RNG Seed} " and the generator's values - the map's own parameters (CustomMap.parameters, a
    /// loaded or generated map's; Unciv's defaults for a map that has none)
    static func mapParametersText(_ map: GameMap, name: String, seed: UInt64, parameters: MapParameters?) -> String {
        let p = parameters ?? MapEditorView.blankMapParameters()
        let size = map.uncivSize ?? UncivMapSize(width: map.width, height: map.height, shape: "Rectangular")
        var out = "("
        if size.name != "Custom" { out += "{\(size.name)} " }
        if map.wrapX { out += "{World Wrap} " }
        out += "{\(size.shape)}"
        out += " " + (size.isHexagonal ? "R\(size.radius)" : "\(size.width)x\(size.height)") + (map.wrapX ? "w" : "") + ")"
        if p.mapResources != "Default" { out += " {Resource Setting}: {\(p.mapResources)}" }
        if p.strategicBalance { out += " {Strategic Balance}" }
        if p.legendaryStart { out += " {Legendary Start}" }
        if name.isEmpty { return out }
        out += "\n"
        if p.type != "Custom" && p.type != "Empty" { out += "{Map Generation Type}: {\(p.type)}, " }
        out += "{RNG Seed} \(NewGameScreen.seedString(seed))"
        out += ", {Map Elevation}=" + niceToString(p.elevationExponent, 2)
        out += ", {Temperature intensity}=" + niceToString(p.temperatureIntensity, 2)
        out += ", {Resource richness}=" + niceToString(p.resourceRichness, 3)
        out += ", {Vegetation richness}=" + niceToString(p.vegetationRichness, 2)
        out += ", {Rare features richness}=" + niceToString(p.rareFeaturesRichness, 3)
        out += ", {Max Coast extension}=\(p.maxCoastExtension)"
        out += ", {Biome size}=\(p.tilesPerBiomeArea)"
        out += ", {Water level}=" + niceToString(p.waterThreshold, 2)
        return out
    }
    /// Unciv MapParameters' private Float.niceToString: `"%.${maxPrecision}f".format(this).trimEnd('0').trimEnd('.')` -
    /// java.util.Formatter rounding the Float's shortest decimal digits HALF_UP (not the binary value half-even, as
    /// printf does) in the default locale's decimal separator, which a comma locale's trimEnd('.') then leaves ("1,")
    static func niceToString(_ value: Double, _ maxPrecision: Int, separator: String = Locale.current.decimalSeparator ?? ".") -> String {
        let posix = Locale(identifier: "en_US_POSIX")
        guard var d = Decimal(string: "\(Float(value))", locale: posix) else { return "\(value)" }
        var rounded = Decimal()
        NSDecimalRound(&rounded, &d, maxPrecision, .plain)
        var text = NSDecimalNumber(decimal: rounded).description(withLocale: posix)
        if value < 0, rounded.isZero { text = "-" + text }   // java.util.Formatter keeps the sign: "-0.00"
        var parts = text.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        if parts.count == 1 { parts.append("") }
        text = parts[0] + (maxPrecision > 0 ? separator + parts[1].padding(toLength: maxPrecision, withPad: "0", startingAt: 0) : "")
        while text.hasSuffix("0") { text.removeLast() }
        while text.hasSuffix(".") { text.removeLast() }
        return text
    }

    /// Unciv MapEditorViewTab's "Resource abundance" snap values (MapEditorViewTab.kt:238)
    static let resourceAbundanceSnapValues: [Double] = [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 12, 15, 20, 30, 40]
    /// Unciv's slider onChange: `tile.resourceAmount = it.toInt()`, editorScreen.updateTile(tile), editorScreen.isDirty = true
    private func setResourceAmount(_ t: HexCoord, _ value: Double) {
        let amount = Int(value)
        guard let current = controller.state.map[t], current.resourceAmount != amount else { return }   // a ChangeListener: only on a change
        controller.state.map[t]?.resourceAmount = amount
        // updateTile(tile) -> TileGroup.update -> layerOverlay.hideHighlight(): the tapped tile's CORAL (or its continent
        // BROWN) goes, the other tiles keep theirs (MapEditorViewTab.kt:231-236; TileGroup.kt:112)
        controller.editorHighlight.removeAll { $0.coord == t }
        edited = true
        controller.refresh()
    }

    /// Unciv MapEditorViewTab.naturalWonders: `tileMap.values.mapNotNull { it.naturalWonder }` sorted by translated name
    /// into a Counter (insertion order).
    private struct NameCount { let key: String; let name: String; var count: Int; var isCityState = false }
    private struct NationTiles { let nation: String; var tiles: [HexCoord] }
    private func naturalWonderCounts(_ tiles: [Tile]) -> [NameCount] {
        var out: [NameCount] = []
        for w in tiles.compactMap({ $0.naturalWonder }).sorted(by: { LocaleCode.compare(L($0), L($1)) == .orderedAscending }) {
            if let i = out.firstIndex(where: { $0.name == w }) { out[i].count += 1 } else { out.append(NameCount(key: w, name: w, count: 1)) }
        }
        return out
    }
    /// Unciv TileMap.startingLocationsByNation: nation -> its tiles, in the order the locations were added
    /// ("" is the Spectator entry the editor shows as "Any Civ").
    private func startingLocationsByNation() -> [NationTiles] {
        var out: [NationTiles] = []
        for sl in starts {
            if let i = out.firstIndex(where: { $0.nation == sl.nation }) { if !out[i].tiles.contains(sl.position) { out[i].tiles.append(sl.position) } }
            else { out.append(NationTiles(nation: sl.nation, tiles: [sl.position])) }
        }
        return out
    }
    /// Unciv MapEditorViewTab.getStartingLocationSummary: only nations of the ruleset, city-states last, by translated name.
    private func startingLocationSummary(_ byNation: [NationTiles]) -> [NameCount] {
        let rs = Ruleset.shared
        return byNation.compactMap { e -> NameCount? in
            let name = e.nation.isEmpty ? "Spectator" : e.nation
            guard let def = rs.nations[name] else { return nil }
            return NameCount(key: e.nation, name: name, count: e.tiles.count, isCityState: def.isCityState)
        }.sorted { a, b in a.isCityState != b.isCityState ? !a.isCityState : LocaleCode.compare(L(a.name), L(b.name)) == .orderedAscending }
    }
    /// Unciv MapEditorViewTab.getTileStartingLocationSummary: "{nation} ({usage})" for the tile's locations.
    private func tileStartingLocationSummary(_ t: HexCoord) -> String {
        let rs = Ruleset.shared
        return starts.filter { $0.position == t }.compactMap { sl -> NameCount? in
            let name = sl.nation.isEmpty ? "Spectator" : sl.nation
            guard let def = rs.nations[name] else { return nil }
            return NameCount(key: sl.usage.label, name: name, count: 1, isCityState: def.isCityState)
        }.sorted { a, b in a.isCityState != b.isCityState ? !a.isCityState : LocaleCode.compare(L(a.name), L(b.name)) == .orderedAscending }
         .map { "\(L($0.name)) (\(L($0.key)))" }.joined(separator: ", ")
    }
    /// Unciv MapEditorViewTab.scrollToNextTileOf: one global round-robin index over whatever list is clicked;
    /// `setCenterPosition(tile.position, blink = true)` - EditorMapHolder's, which selects nothing and blinks only when the
    /// map moves - then tileClickHandler(tile): its info, hideSelection() and the tile's highlight.
    private func scrollToNextTile(of tiles: [HexCoord]) {
        if tiles.isEmpty { return }
        if roundRobinIndex >= tiles.count { roundRobinIndex = 0 }
        let t = tiles[roundRobinIndex]; roundRobinIndex += 1
        // setCenterPosition(blink = true): `removeAction(blinkAction)`, then - only when scrollTo moved the map - a
        // blink of 3 x (hideHighlight, 0.3 s, showHighlight() in its default WHITE, 0.3 s) on the tile's group
        // (EditorMapHolder.kt:146-165); the scene's centre blink draws the WHITE phases. The action lives on the map
        // holder: a tab change does not stop it, a new holder (load, Create, ruleset, world wrap) does (dropBlink)
        dropBlink()
        let moved = controller.scene.center(on: t)
        controller.infoTile = t
        if moved {
            // tileClickHandler's CORAL is hidden by the blink's first step on the next frame, and its last step leaves
            // the tile WHITE on the group tileClickHandler put in highlightedTileGroups, so the next hideSelection (a
            // brush, the View tab's deactivation) takes it away as it does the CORAL
            controller.editorHighlight = []
            blinkTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 1_800_000_000)
                if Task.isCancelled { return }
                controller.editorHighlight.removeAll { $0.coord == t }
                controller.editorHighlight.append(.init(coord: t, color: .white))
                controller.refresh(full: false)
            }
        } else {
            controller.editorHighlight = [.init(coord: t, color: GameController.EditorHighlight.coral)]
        }
        controller.refresh(full: false)
    }

    private func dropBlink() { blinkTask?.cancel(); blinkTask = nil }

    // MARK: Generate tab (Unciv MapEditorGenerateTab: a TabbedPager of "New map" and "Partial", MapEditorGenerateTab.kt:38-56)
    private var generateTab: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
                // addPage("New map", ImageGetter.getImage("OtherIcons/New")) / addPage("Partial", "OtherIcons/Settings")
                ForEach([("New map", "New", "doc.badge.plus"), ("Partial", "Settings", "gearshape")], id: \.0) { page in
                    Button { genPage = page.0 } label: {
                        HStack(spacing: 4) { ArtIcon(name: page.1, folder: "OtherIcons", fallback: page.2, size: 16); Text(L(page.0)) }
                    }.buttonStyle(ThemedButtonStyle(filled: genPage == page.0, compact: true))
                }
            }
            Divider2()
            if genPage == "New map" { newMapPage } else { partialPage }
        }
    }

    /// Unciv MapEditorNewMapTab (MapEditorGenerateTab.kt:160-186): "Map Options", the clipboard buttons, the
    /// MapParametersTable(forMapEditor = true) and "Create"
    private var newMapPage: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("Map Options")).font(Theme.heading(18)).foregroundStyle(Theme.gold).frame(maxWidth: .infinity)
            HStack(spacing: 15) {
                Button(L("Copy to clipboard")) { UIPasteboard.general.string = newMapParametersJSON() }.buttonStyle(ThemedButtonStyle(compact: true))
                Button(L("Paste from clipboard")) { pasteMapParameters() }.buttonStyle(ThemedButtonStyle(compact: true))
            }.frame(maxWidth: .infinity)
            mapParametersTable
            Button(L(generating ? "Working..." : "Create")) { whileWorking { generate() } }.buttonStyle(ThemedButtonStyle(filled: true)).disabled(generating).frame(maxWidth: .infinity)
        }
    }

    /// Unciv MapParametersTable.update() for the editor: shape, generation type, world size (and the custom size fields),
    /// resource setting, the checkboxes and the world wrap warning, mirroring, advanced settings (MapParametersTable.kt:94-115)
    @ViewBuilder private var mapParametersTable: some View {
        genSelectRow("Map Shape", $genShape, NewGameScreen.mapShapes)
        // Unciv addMapTypeSelectBox: `if (forMapEditor ...) mapTypes = mapTypes + MapType.empty`
        genSelectRow("Map Generation Type", $genType, MapEditorView.generationTypes)
        // `add(mapTypeExample).colspan(2).grow().row()` - LoadMapPreview(exampleMap, maxMapSize, maxMapSize) with
        // maxMapSize (200 - 10) * 0.65 outside the New Game screen, and no "Example map" label for the editor
        if let m = genExampleMap { NewGameMapPreview(map: m, side: 124).frame(maxWidth: .infinity) }
        // addWorldSizeTable: MapSize.names() (the predefined sizes and Auto) + Custom
        genSelectRow("World Size", $genSize, NewGameScreen.worldSizeNames + ["Custom"])
        if genSize == "Custom" { genCustomSizeTable }
        // addResourceSelectBox: "This is used for painting resources, not in map generator steps:" (gold, 14, centred)
        Text(L("This is used for painting resources, not in map generator steps:")).font(Theme.caption).foregroundStyle(Theme.gold)
            .multilineTextAlignment(.center).frame(maxWidth: .infinity)
        // attachResourceSettingSync: "normally the 'new map' parameters are independent, this needs to be an exception so
        // strategic resource painting will use it" - the choice is written to the edited map's mapResources too
        genSelectRow("Resource Setting", Binding(get: { genAdv.resourceSetting }, set: { v in
            genAdv.resourceSetting = v
            var p = mapParametersOrBlank; p.mapResources = v; mapParameters = p
        }), NewGameScreen.resourceSettings)
        // addWrappedCheckBoxes (MapParametersTable.kt:426-434): one left-aligned column of boxes, centred, the warning under it.
        // Strategic Balance and Legendary Start only travel with the map's MapParameters here (no regions on the editor's path)
        VStack(alignment: .leading, spacing: 5) {
            genCheckbox("Strategic Balance", genAdv.strategicBalance) { genAdv.strategicBalance.toggle() }
            genCheckbox("Legendary Start", genAdv.legendaryStart) { genAdv.legendaryStart.toggle() }
            // the ruins and natural wonders boxes are hidden for an Empty map (mapTypeSelectBox.onChange)
            if genType != "Empty" {
                genCheckbox("No Ancient Ruins", !genRuins) { genRuins.toggle() }
                genCheckbox("No Natural Wonders", !genWonders) { genWonders.toggle() }
            }
            genCheckbox("World Wrap", genWrap) { genWrap.toggle() }
        }.frame(maxWidth: .infinity)
        Text(L("World wrap maps are very memory intensive - creating large world wrap maps on Android can lead to crashes!")).font(Theme.small).foregroundStyle(Theme.creamDim)
        // Unciv addMirrorSelectBox: "only support these, as the rest seem buggy" - None and Left-right
        genSelectRow("Mirroring Type", $genMirroring, ["None", "Left-right"])
        Expander(L("Advanced Settings"), open: $genAdvOpen, compact: true, icon: "Settings") { generateAdvanced }
    }

    /// Unciv MapParametersTable.addHexagonalSizeTable / addRectangularSizeTable / updateWorldSizeTable: "{Radius}:" for
    /// a hexagonal or flat-earth shape, "{Width}:" and "{Height}:" for a rectangular one, the large-map warning in red
    @ViewBuilder private var genCustomSizeTable: some View {
        if genShape != "Rectangular" {
            genSizeField("Radius", genCustomRadius) { genCustomRadius = $0 }
            genLargeMapWarning(tiles: NewGameScreen.tilesInHexagon(genCustomRadius))
        } else {
            genSizeField("Width", genCustomWidth) { genCustomWidth = $0 }
            genSizeField("Height", genCustomHeight) { genCustomHeight = $0 }
            genLargeMapWarning(tiles: genCustomWidth &* genCustomHeight)
        }
    }
    /// LARGE_MAP_TILES 4000, VERY_LARGE_MAP_TILES 16000 (MapParametersTable.kt:80-84, 269-307)
    @ViewBuilder private func genLargeMapWarning(tiles: Int) -> some View {
        if tiles >= 16000 { Text(L("This is a very large map - may cause Out Of Memory crashes")).font(Theme.small).foregroundStyle(Theme.danger) }
        else if tiles >= 4000 { Text(L("This is a large map - may cause latency issues")).font(Theme.small).foregroundStyle(Theme.danger) }
    }
    private func genSizeField(_ title: String, _ value: Int, onEdit: @escaping (Int) -> Void) -> some View {
        HStack {
            Text(L(title) + ":").font(Theme.body)
            Spacer()
            NewGameIntField(hint: L(title), value: value, onEdit: onEdit).id("\(title)\(genSizeFieldsVersion)")
        }
    }
    /// A "{label}:" and a TranslatedSelectBox on one row: a value the box does not list shows as its first entry, and
    /// only a pick of another entry than the one shown is a change (libGDX SelectBox fires no event for the same item)
    private func genSelectRow(_ title: String, _ value: Binding<String>, _ options: [String]) -> some View {
        let shown = Binding<String>(get: { options.contains(value.wrappedValue) ? value.wrappedValue : (options.first ?? "") },
                                    set: { v in
                                        let current = options.contains(value.wrappedValue) ? value.wrappedValue : (options.first ?? "")
                                        if v != current { value.wrappedValue = v }
                                    })
        return HStack {
            Text(L(title) + ":").font(Theme.body)
            Spacer()
            Picker(L(title), selection: shown) { ForEach(options, id: \.self) { Text(L($0)).tag($0) } }.pickerStyle(.menu).tint(Theme.gold)
        }
    }
    /// Unciv String.toCheckBox
    private func genCheckbox(_ title: String, _ on: Bool, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            HStack(spacing: 6) { Image(systemName: on ? "checkmark.square.fill" : "square").foregroundStyle(Theme.gold); Text(L(title)).font(Theme.body).foregroundStyle(Theme.cream) }
        }.buttonStyle(.uncivPlain)
    }

    /// Unciv MapEditorGenerateStepsTab (MapEditorGenerateTab.kt:234-259): "Generator steps", one checkbox per step in a
    /// ButtonGroup with no minimum (a tap on the ticked box clears the tick, the choice stays), "Generate" disabled until
    /// a step is chosen
    private var partialPage: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(L("Generator steps")).font(Theme.heading(18)).foregroundStyle(Theme.gold).frame(maxWidth: .infinity)
            VStack(alignment: .leading, spacing: 5) {
                ForEach(MapGenerator.steps, id: \.self) { step in
                    genCheckbox(step, genStepTicked == step) {
                        genStepTicked = genStepTicked == step ? nil : step
                        genStep = step
                    }
                }
            }.frame(maxWidth: .infinity)
            // generateButton.onClick { parent.generate(choice); choice.copyParameters?.invoke(newMapParameters, actualMapParameters) }
            Button(L(generating ? "Working..." : "Generate")) { if let step = genStep { whileWorking { runStep(step) } } }
                .buttonStyle(ThemedButtonStyle(filled: true)).disabled(genStep == nil || generating).frame(maxWidth: .infinity).padding(.top, 10)
        }
    }
    /// Unciv MapParametersTable.addAdvancedControls(forMapEditor = true): seed, "Randomize seed", the sliders (Resource
    /// richness only here) and "Reset to defaults" (MapParameters.resetAdvancedSettings - a new seed and the defaults)
    private var generateAdvanced: some View {
        VStack(alignment: .leading, spacing: 6) {
            // `table.add("RNG Seed".toLabel()).left(); table.add(seedTextField).fillX().padBottom(10f)`
            HStack { Text(L("RNG Seed")).font(Theme.body).frame(minWidth: 90, alignment: .leading); TextField(L("RNG Seed"), text: Binding(get: { genSeed }, set: { genSeed = $0; genSeedValue = NewGameScreen.parseSeed($0) ?? 0 })).textFieldStyle(.roundedBorder).keyboardType(.numbersAndPunctuation) }
                .padding(.bottom, Theme.stage(10))
            genCheckbox("Randomize seed", genRandomizeSeed) { genRandomizeSeed.toggle() }.frame(maxWidth: .infinity)   // addCheckBox, colspan 2
            // addSlider: the label on the left, the UncivSlider filling the row; the step (max - min) / 20 unless given
            advSlider("Map Elevation", $genAdv.elevationExponent, 0.6...0.8, 0.01)
            advSlider("Temperature intensity", $genAdv.temperatureIntensity, 0.4...0.8, 0.02)
            advSlider("Temperature shift", $genAdv.temperatureShift, -0.4...0.4, 0.1)
            advSlider("Resource richness", $genResourceRichness, 0...0.5, 0.025)
            advSlider("Vegetation richness", $genAdv.vegetationRichness, 0...1, 0.05)
            advSlider("Rare features richness", $genAdv.rareFeaturesRichness, 0...0.5, 0.025)
            // `.apply { stepSize = 1f }`, `it.toInt()`
            advSlider("Max Coast extension", Binding(get: { Double(genAdv.maxCoastExtension) }, set: { genAdv.maxCoastExtension = Int($0) }), 1...5, 1)
            advSlider("Biome size", Binding(get: { Double(genAdv.tilesPerBiomeArea) }, set: { genAdv.tilesPerBiomeArea = Int($0) }), 1...15, 1)
            advSlider("Water level", $genAdv.waterThreshold, -0.1...0.1, 0.01)
            Button(L("Reset to defaults")) {
                let d = GameSettings()
                genAdv.elevationExponent = d.elevationExponent; genAdv.temperatureIntensity = d.temperatureIntensity; genAdv.temperatureShift = d.temperatureShift
                genAdv.vegetationRichness = d.vegetationRichness; genAdv.rareFeaturesRichness = d.rareFeaturesRichness; genAdv.waterThreshold = d.waterThreshold
                genAdv.maxCoastExtension = d.maxCoastExtension; genAdv.tilesPerBiomeArea = d.tilesPerBiomeArea; genResourceRichness = 0.1
                genSeedValue = NewGameScreen.freshSeed(); genSeed = NewGameScreen.seedString(genSeedValue)   // resetAdvancedSettings: reseed(), seedTextField.value = seed
            }.buttonStyle(ThemedButtonStyle(compact: true))
        }
    }
    /// MapParametersTable.addAdvancedControls' addSlider (MapParametersTable.kt:459-470): `table.add(text.toLabel()).left()`,
    /// `table.add(slider).fillX()` - an UncivSlider with its defaults (the -/+ circles, the value tip standing on it)
    private func advSlider(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>, _ step: Double) -> some View {
        HStack(spacing: 6) {
            Text(L(title)).font(Theme.caption).foregroundStyle(Theme.cream).frame(minWidth: 90, alignment: .leading)
            UncivSliderView(value: value, range: range, step: step)
        }.padding(.top, Theme.stage(10))   // table.defaults().padTop(10f), room for the tip (Theme.stage)
    }
    /// The Generate tab's map parameters on a generator's settings (newMapParameters' advanced values and resources)
    private func applyGenerateParameters(_ s: inout GameSettings) {
        s.elevationExponent = genAdv.elevationExponent; s.temperatureIntensity = genAdv.temperatureIntensity; s.temperatureShift = genAdv.temperatureShift
        s.vegetationRichness = genAdv.vegetationRichness; s.rareFeaturesRichness = genAdv.rareFeaturesRichness; s.waterThreshold = genAdv.waterThreshold
        s.maxCoastExtension = genAdv.maxCoastExtension; s.tilesPerBiomeArea = genAdv.tilesPerBiomeArea; s.resourceSetting = genAdv.resourceSetting
        s.strategicBalance = genAdv.strategicBalance; s.legendaryStart = genAdv.legendaryStart
    }
    /// The Generate tab's MapSize: a predefined one, Auto (Medium's dimensions under its own name, MapSize.kt:83) or the
    /// custom fields' - MapSize(radius) on a hexagonal or flat-earth shape, MapSize(width, height) on a rectangular one
    private func genMapSize() -> UncivMapSize {
        if let preset = MapSizePreset(rawValue: genSize) { return UncivMapSize(preset: preset, shape: genShape) }
        if genSize == "Auto" {
            let m = MapSizePreset.Medium
            return UncivMapSize(name: "Auto", radius: m.radius, width: m.width, height: m.height, shape: genShape)
        }
        return genShape == "Rectangular" ? UncivMapSize(width: genCustomWidth, height: genCustomHeight, shape: genShape)
            : UncivMapSize(radius: genCustomRadius, shape: genShape)
    }
    /// Unciv MapEditorGenerateTab.generate(step) (MapEditorGenerateTab.kt:73-84): `mapParameters.mapSize.fixUndesiredSizes
    /// (worldWrap)` on the clone - a custom wrapped map's odd width is rounded down silently; a size too narrow for world
    /// wrap, too small, too big or too stretched gets a fitting radius (setNewRadius), the message is toasted, the fields
    /// show the new radius, width and height, and nothing is generated (MapSize.kt:107-134). nil when it stopped.
    private func genFixedMapSize() -> UncivMapSize? {
        var size = genMapSize()
        guard size.name == "Custom" else { return size }
        if genWrap && size.width % 2 != 0 { size.width -= 1 }
        let message: String
        if genWrap && size.width < 32 { message = "World wrap requires a minimum width of 32 tiles" }
        else if size.width < 3 || size.height < 3 || size.radius < 2 { message = "The provided map dimensions were too small" }
        else if size.radius > 500 { message = "The provided map dimensions were too big" }
        else if size.height &* 16 < size.width || size.width &* 16 < size.height { message = "The provided map dimensions had an unacceptable aspect ratio" }
        else { return size }
        let r = size.radius < 2 ? 2 : size.radius > 500 ? 500 : (genWrap && size.radius < 15 ? 15 : size.radius)
        let rect = HexMath.equivalentRectangularSize(r)
        genCustomRadius = r; genCustomWidth = rect.width; genCustomHeight = rect.height; genSizeFieldsVersion += 1
        toast(L(message), time: 4000)   // ToastPopup(message, editorScreen, 4000)
        return nil
    }
    /// Unciv MapEditorNewMapTab copyParametersButton: `json().toJson(editorScreen.newMapParameters)` (MapEditorGenerateTab.kt:180-183)
    /// - libGDX Json(OutputType.json): MapParameters' fields in declaration order (MapParameters.kt:73-105), each left
    /// out when it equals a fresh MapParameters' (usePrototypes) - the seed always differs, and mapSize (a new MapSize
    /// object with no equals) is always written; a whole float is written as an integer (JsonWriter.value)
    private func newMapParametersJSON() -> String {
        func str(_ v: String) -> String {
            "\"" + v.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
        }
        func num(_ v: Double) -> String {
            let f = Float(v)
            return f == f.rounded() && abs(f) < 1e15 ? String(Int64(f)) : "\(f)"
        }
        let size = genMapSize()
        var fields: [String] = []
        func put(_ key: String, _ value: String, _ isDefault: Bool) { if !isDefault { fields.append("\"\(key)\":\(value)") } }
        put("name", str(genName), genName.isEmpty)
        put("type", str(genType), genType == "Pangaea")
        put("shape", str(genShape), genShape == "Hexagonal")
        var sizeFields: [String] = []
        if !size.name.isEmpty { sizeFields.append("\"name\":" + str(size.name)) }
        if size.radius != 0 { sizeFields.append("\"radius\":\(size.radius)") }
        if size.width != 0 { sizeFields.append("\"width\":\(size.width)") }
        if size.height != 0 { sizeFields.append("\"height\":\(size.height)") }
        put("mapSize", "{" + sizeFields.joined(separator: ",") + "}", false)
        put("mapResources", str(genAdv.resourceSetting), genAdv.resourceSetting == "Default")
        put("mirroring", str(genMirroring), genMirroring == "None")
        put("noRuins", "true", genRuins)
        put("noNaturalWonders", "true", genWonders)
        put("worldWrap", "true", !genWrap)
        put("strategicBalance", "true", !genAdv.strategicBalance)
        put("legendaryStart", "true", !genAdv.legendaryStart)
        put("mods", "[" + activeMods.map(str).joined(separator: ",") + "]", activeMods.isEmpty)
        put("baseRuleset", str(selectedBaseRuleset), selectedBaseRuleset == "Civ V - Gods & Kings")
        // MapGenerator.generateMap writes `mapParameters.createdWithVersion = UncivGame.VERSION.toSerializeString()`, and
        // the editor's example map is generated on newMapParameters itself (MapParametersTable.kt:154-161) as the table
        // is built and after every update: the copy always carries it - ours names itself, as a map it writes does
        // (GameInfoSerialization's mapParameters)
        put("createdWithVersion", str("Epochs"), false)
        put("seed", String(Int64(bitPattern: genSeedValue)), false)
        put("tilesPerBiomeArea", "\(genAdv.tilesPerBiomeArea)", genAdv.tilesPerBiomeArea == 6)
        put("maxCoastExtension", "\(genAdv.maxCoastExtension)", genAdv.maxCoastExtension == 3)
        put("elevationExponent", num(genAdv.elevationExponent), Float(genAdv.elevationExponent) == 0.7)
        put("temperatureintensity", num(genAdv.temperatureIntensity), Float(genAdv.temperatureIntensity) == 0.6)
        put("vegetationRichness", num(genAdv.vegetationRichness), Float(genAdv.vegetationRichness) == 0.4)
        put("rareFeaturesRichness", num(genAdv.rareFeaturesRichness), Float(genAdv.rareFeaturesRichness) == 0.05)
        put("resourceRichness", num(genResourceRichness), Float(genResourceRichness) == 0.1)
        put("waterThreshold", num(genAdv.waterThreshold), Float(genAdv.waterThreshold) == 0)
        put("temperatureShift", num(genAdv.temperatureShift), Float(genAdv.temperatureShift) == 0)
        return "{" + fields.joined(separator: ",") + "}"
    }
    /// Unciv MapEditorNewMapTab.pasteParameters (MapEditorGenerateTab.kt:207-226): `json().readFields(newMapParameters,
    /// JsonReader().parse(clipboard.trim()))` - only the fields present are written, unknown ones ignored - then the
    /// controls are rebuilt (the Mods page included) and the edited map takes the resource setting; a malformed payload
    /// leaves every value as it was and toasts "Could not load map!". libGDX's JsonReader reads minimal JSON too
    /// (LibgdxJson), and Json.readFields converts as JsonValue does (LibgdxJson.Value's as… readers, measured on
    /// Unciv.jar): a present mapSize is a new MapSize - the fields it leaves out are "" and 0.
    private func pasteMapParameters() {
        let text = (UIPasteboard.general.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        // Json.readFields walks the parsed value's children by name (`child.name().replace(" ", "_")`): a number, string,
        // boolean, null or empty array has none - nothing is read, no toast, the controls are rebuilt all the same; an
        // array's unnamed children throw (NullPointerException), as does a text JsonReader cannot parse (null) - then the
        // backup goes back, the controls are rebuilt and "Could not load map!" shows
        let fields: [(String, LibgdxJson.Value)]
        switch LibgdxJson.parse(text) {
        case .object(let f)?: fields = f
        case .array(let a)? where a.isEmpty: fields = []
        case .array?, nil: genSeed = NewGameScreen.seedString(genSeedValue); genParametersUpdates += 1; toast(L("Could not load map!")); return
        default: fields = []
        }
        let j = Dictionary(fields, uniquingKeysWith: { _, last in last })
        typealias V = LibgdxJson.Value
        // read everything first, so a wrong type changes nothing (Unciv's backup and restore)
        func s(_ k: String) throws -> String? { try j[k].map { try $0.asString() } }
        func b(_ k: String) -> Bool? { j[k].map { $0.asBoolean() } }
        func i(_ k: String, in d: [String: V]? = nil) throws -> Int? { try (d ?? j)[k].map { Int(try $0.asLong(bits: 32)) } }
        func f(_ k: String) throws -> Double? { try j[k].map { Double(try $0.asFloat()) } }
        do {
            let name = try s("name"), type = try s("type"), shape = try s("shape"), resources = try s("mapResources"), mirroring = try s("mirroring")
            let noRuins = b("noRuins"), noWonders = b("noNaturalWonders"), wrap = b("worldWrap")
            let balance = b("strategicBalance"), legendary = b("legendaryStart"), base = try s("baseRuleset")
            var mods: [String]? = nil
            if let v = j["mods"] { guard case .array(let a) = v else { throw LibgdxJson.Failure() }; mods = try a.map { try $0.asString() } }
            var size: [String: V]? = nil
            if let v = j["mapSize"] { guard case .object(let d) = v else { throw LibgdxJson.Failure() }; size = Dictionary(d, uniquingKeysWith: { _, last in last }) }
            let sizeName = try size.map { try $0["name"]?.asString() ?? "" }
            let radius = try size.map { try i("radius", in: $0) ?? 0 }, width = try size.map { try i("width", in: $0) ?? 0 }, height = try size.map { try i("height", in: $0) ?? 0 }
            let seed = try j["seed"].map { try $0.asLong(bits: 64) }, biome = try i("tilesPerBiomeArea"), coast = try i("maxCoastExtension")
            let elevation = try f("elevationExponent"), tIntensity = try f("temperatureintensity"), vegetation = try f("vegetationRichness")
            let rare = try f("rareFeaturesRichness"), richness = try f("resourceRichness"), water = try f("waterThreshold"), tShift = try f("temperatureShift")

            if let name { genName = name }
            // a pasted type the box does not list ("Custom") becomes the entry it shows, as at the init (MIRROR.md departure)
            if let type { genType = MapEditorView.shownGenerationType(type) }
            if let shape { genShape = shape }
            // a present mapSize is a new MapSize (its missing name ""); update() rebuilds the select box on it -
            // TranslatedSelectBox picks its first entry for a name it does not list - and updateWorldSizeTable then makes
            // mapSize that entry's size unless it is Custom (MapParametersTable.kt:236-246, 309-319)
            if let sizeName { genSize = (NewGameScreen.worldSizeNames + ["Custom"]).contains(sizeName) ? sizeName : NewGameScreen.worldSizeNames[0] }
            if let radius { genCustomRadius = radius }
            if let width { genCustomWidth = width }
            if let height { genCustomHeight = height }
            if size == nil && genSize != "Custom" {
                // the rebuilt custom size fields start from mapParameters.mapSize - the chosen size's
                let m = genMapSize(); genCustomRadius = m.radius; genCustomWidth = m.width; genCustomHeight = m.height
            }
            genSizeFieldsVersion += 1
            if let resources { genAdv.resourceSetting = resources }
            if let mirroring { genMirroring = mirroring }
            if let noRuins { genRuins = !noRuins }
            if let noWonders { genWonders = !noWonders }
            if let wrap { genWrap = wrap }
            if let balance { genAdv.strategicBalance = balance }
            if let legendary { genAdv.legendaryStart = legendary }
            if let mods { activeMods = mods }
            if let base { selectedBaseRuleset = base }
            if let seed { genSeedValue = UInt64(bitPattern: seed) }
            if let biome { genAdv.tilesPerBiomeArea = biome }
            if let coast { genAdv.maxCoastExtension = coast }
            if let elevation { genAdv.elevationExponent = elevation }
            if let tIntensity { genAdv.temperatureIntensity = tIntensity }
            if let vegetation { genAdv.vegetationRichness = vegetation }
            if let rare { genAdv.rareFeaturesRichness = rare }
            if let richness { genResourceRichness = richness }
            if let water { genAdv.waterThreshold = water }
            if let tShift { genAdv.temperatureShift = tShift }
            // "Resource painting reads this setting from the active map's parameters"
            var p = mapParametersOrBlank; p.mapResources = genAdv.resourceSetting; mapParameters = p
            genSeed = NewGameScreen.seedString(genSeedValue)   // update() builds a new seedTextField on mapParameters.seed
            genParametersUpdates += 1   // updateParameterControls -> mapParametersTable.update() -> generateExampleMap
        } catch { genSeed = NewGameScreen.seedString(genSeedValue); genParametersUpdates += 1; toast(L("Could not load map!")) }
    }
    /// What makes MapParametersTable regenerate its example: the table being built (the editor opening), the shape,
    /// generation type and world size select boxes, each advanced slider (Resource richness included) and update()
    /// - not the custom size fields, the seed, the checkboxes, mirroring or the resource setting (MapParametersTable.kt
    /// 94-115, 136-144, 210-217, 242, 460)
    private var exampleMapTrigger: String {
        let a = genAdv
        return "\(genShape)|\(genType)|\(genSize)|\(a.elevationExponent)|\(a.temperatureIntensity)|\(a.temperatureShift)|\(genResourceRichness)|\(a.vegetationRichness)|\(a.rareFeaturesRichness)|\(a.maxCoastExtension)|\(a.tilesPerBiomeArea)|\(a.waterThreshold)|\(genParametersUpdates)"
    }
    /// Unciv MapParametersTable.generateExampleMap(forMapEditor = true) (MapParametersTable.kt:150-182): the earlier job
    /// is cancelled and newMapParameters itself - its seed, mirroring and every other current value - is generated in
    /// the background on RulesetCache.getVanillaRuleset() for a default GameParameters; generateMap writes a fresh seed
    /// into a 0 one (MapGenerator.kt:154-155), which the next Create then uses. Ruins are left out: the preview shows
    /// terrain only.
    private func generateExampleMap() {
        MapEditorView.exampleMapGeneration += 1
        let generation = MapEditorView.exampleMapGeneration
        // generateMap on newMapParameters itself: a 0 seed becomes the clock's in the parameters, not in the field
        if genSeedValue == 0 { genSeedValue = NewGameScreen.freshSeed() }
        let seed = genSeedValue
        var s = GameSettings()
        s.mapType = genType; s.mapShape = genShape; s.worldWrap = genWrap; s.ancientRuins = genRuins; s.naturalWonders = genWonders
        let size = genMapSize()
        s.mapSizeName = size.name; s.mapWidth = size.width; s.mapHeight = size.height
        s.seed = seed
        applyGenerateParameters(&s)
        s.resourceRichness = genResourceRichness; s.mirroring = genMirroring
        let vanilla = MapEditorView.vanillaRuleset
        let richness = Float(genResourceRichness), mirroring = genMirroring
        HexCoord.isolatingWrapWidth(on: MapEditorView.exampleMapQueue, {
            guard generation == MapEditorView.exampleMapGeneration else { return nil as GameMap? }   // cancelled before it ran
            var gen = MapGenerator(seed: seed, ruleset: vanilla)
            gen.mapType = s.mapType; gen.wrapX = s.worldWrap; gen.configure(s); gen.resourceRichness = richness
            gen.mapSize = size; gen.mirroring = mirroring
            gen.placeRuinsEnabled = false
            return try? gen.generate(width: size.width, height: size.height)
        }, done: { result in
            // `if (generation != exampleMapGeneration) return@runOnGLThread`
            guard generation == MapEditorView.exampleMapGeneration, let result else { return }
            genExampleMap = result
        })
    }
    /// Unciv RulesetCache.getVanillaRuleset(), loaded once
    private static let vanillaRuleset: Ruleset = (try? Ruleset(named: "Civ V - Vanilla")) ?? Ruleset.shared

    /// Unciv MapEditorScreen.saveDefaultParameters (MapEditorScreen.kt:156-163): the generated map's parameters become
    /// lastGameSetup's MapParameters, beside the last setup's GameParameters (a fresh GameParameters when there is none),
    /// so the next New Game screen opens with them - the generated type ("Generated" main type), shape, size, resources,
    /// checkboxes, seed and advanced values; the editor's base ruleset and mods go to the map's own fields only.
    /// `size` is the generated clone's MapSize: fixUndesiredSizes rounded a wrapped custom map's odd width down on it
    private func saveDefaultParameters(size: UncivMapSize, seed: UInt64) {
        var g = UserSettings.lastGameSetup ?? GameSettings()
        // GameSetupInfo(gameParameters, parameters) stores newMapParameters' clone as it is - in Unciv a type still
        // "Custom" reopens the New Game screen on Custom (MapOptionsTable.kt:29). Ours never generates on "Custom" (the
        // init's departure), so the type stored is always a generated one
        g.mapMainType = "Generated"; g.customMap = nil
        g.mapDescription = ""
        g.mapType = genType; g.mapShape = genShape; g.mapSizeName = genSize; g.worldWrap = genWrap
        g.ancientRuins = genRuins; g.naturalWonders = genWonders; g.mirroring = genMirroring
        applyGenerateParameters(&g)
        g.resourceRichness = genResourceRichness
        g.seed = seed   // the generated clone's: generateMap gave a 0 one the clock's
        // MapSize as the New Game screen keeps it in settings (NewGameScreen.applySize)
        if genSize == "Custom" {
            if genShape != "Rectangular" { g.mapWidth = genCustomRadius * 2 + 1; g.mapHeight = genCustomRadius * 2 + 1 }
            else { g.mapWidth = size.width; g.mapHeight = size.height }
        } else if let p = MapSizePreset(rawValue: genSize) {
            if genShape != "Rectangular" { g.mapWidth = p.radius * 2 + 1; g.mapHeight = p.radius * 2 + 1 } else { g.mapWidth = p.width; g.mapHeight = p.height }
        }
        g.mapParametersName = genName
        g.mapParametersBaseRuleset = selectedBaseRuleset; g.mapParametersMods = activeMods
        UserSettings.lastGameSetup = g   // settings.save()
    }
    /// Unciv MapEditorGenerateTab.generate: the buttons read "Working..." (disabled) while the generator runs on its job;
    /// ours runs on the main thread, so the buttons are redrawn first and the work follows
    private func whileWorking(_ work: @escaping () -> Void) {
        guard !generating else { return }
        generating = true
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 60_000_000)
            work()
            generating = false
        }
    }
    /// Unciv MapGeneratorSteps.copyParameters (MapGeneratorSteps.kt:10-37): the step's own values go from newMapParameters
    /// to actualMapParameters - only the first map's, see mapIsEditorsFirst. The background job reads the parameters
    /// after the GL thread has copied them, so the step runs with the copied values.
    private func copyStepParameters(_ step: String, seed: UInt64) {
        guard mapIsEditorsFirst else { return }
        var p = mapParametersOrBlank
        switch step {
        case "Generate landmass": p.type = genType; p.waterThreshold = genAdv.waterThreshold; mapSeed = seed   // applyLandmass
        case "Humidity and temperature": p.temperatureIntensity = genAdv.temperatureIntensity; p.temperatureShift = genAdv.temperatureShift
        case "Raise mountains and hills": p.elevationExponent = genAdv.elevationExponent
        case "Lakes and coastline": p.maxCoastExtension = genAdv.maxCoastExtension
        case "Sprout vegetation": p.vegetationRichness = genAdv.vegetationRichness
        case "Spawn rare features": p.rareFeaturesRichness = genAdv.rareFeaturesRichness
        case "Spread Resources": p.resourceRichness = genResourceRichness
        default: return
        }
        mapParameters = p
    }
    /// MapEditorGenerateTab.generate(step): "reseed visibly if the 'Randomize seed' checkbox is checked", then the seed
    private func generateSeed() -> UInt64 {
        // "reseed visibly": mapParametersTable.reseed() - the parameters and the field
        if genRandomizeSeed { genSeedValue = NewGameScreen.freshSeed(); genSeed = NewGameScreen.seedString(genSeedValue) }
        // MapGenerator.generateMap / generateSingleStep: `if (seed == 0L) seed = System.currentTimeMillis()` - on the clone
        let seed = genSeedValue
        return seed == 0 ? NewGameScreen.freshSeed() : seed
    }

    /// Unciv MapEditorGenerateTab.generate(step) for a single step. Landmass builds a NEW map from the Generate tab's
    /// parameters (type Empty, then the step with the chosen type) - "This step _could_ run on an existing tileMap, but
    /// that opens a loophole where you get hills on water"; every other step runs over the map that is already there.
    private func runStep(_ step: String) {
        // generate(step): the reseed, then fixUndesiredSizes, then the Landmass-on-Empty toast (MapEditorGenerateTab.kt:66-89)
        // the button's `choice.copyParameters` follows `parent.generate(choice)` whether or not that returned early
        let seed = generateSeed()
        guard let size = genFixedMapSize() else { copyStepParameters(step, seed: seed); return }
        if step == "Generate landmass" && genType == "Empty" {
            toast(L("Please don't use step 'Landmass' with map type 'Empty', create a new empty map instead."))
            copyStepParameters(step, seed: seed)
            return
        }
        copyStepParameters(step, seed: seed)
        if step == "Generate landmass" {
            // Unciv MapEditorGenerateTab.generate: an exception of the generator shows "It looks like we can't make a map
            // with the parameters you requested!" and leaves the map as it is - and the editor's ruleset, the new one
            // being used only by freshMapCompleted: the ruleset, map wrap and coastal lookup are put back
            do {
                let fresh: GameMap = try SaveManager.restoringGlobalsOnFailure {
                    var gen = newMapGenerator(seed: seed, size: size)
                    gen.mapType = "Empty"   // `mapParameters.type = MapType.empty; generator.generateMap(mapParameters)`
                    var fresh = try gen.generate(width: gen.mapSize?.width ?? 0, height: gen.mapSize?.height ?? 0)
                    gen.mapType = genType   // `mapParameters.type = editorScreen.newMapParameters.type`
                    HexCoord.wrapWidth = fresh.wrapX ? fresh.width : nil
                    try gen.runStep(step, &fresh)   // generator.generateSingleStep(generatedMap, step)
                    return fresh
                }
                freshMapCompleted(fresh, seed: seed, size: size)
            } catch { popupMessage = L("It looks like we can't make a map with the parameters you requested!") }
            return
        }
        // `MapGenerator(editorScreen.ruleset).generateSingleStep(editorScreen.tileMap, step)` reads the map's own
        // MapParameters - its type, shape (flat earth latitudes), climate values and resources - not the Generate tab's
        // (a new map's are Unciv's MapParameters() defaults)
        var s = GameSettings(); s.takeMapParameters(mapParametersOrBlank)
        if let shape = controller.state.map.uncivSize?.shape { s.mapShape = shape }
        s.worldWrap = controller.state.map.wrapX; s.seed = seed
        var gen = MapGenerator(seed: seed)
        gen.mapType = s.mapType; gen.wrapX = s.worldWrap; gen.configure(s); gen.resourceRichness = Float(s.resourceRichness)
        // a single step runs on the map itself (Unciv generateSingleStep(editorScreen.tileMap, step)): what it did before
        // an exception stays, as in Unciv
        mapSeed = seed   // Unciv: `editorScreen.tileMap.mapParameters.seed = mapParameters.seed`, before the step
        do { try gen.runStep(step, &controller.state.map) }
        catch {
            // Unciv: the exception goes straight to the catch's popup - stepCompleted (isDirty, updateTileGroups) is not run
            popupMessage = L("It looks like we can't make a map with the parameters you requested!"); return
        }
        edited = true   // Unciv stepCompleted: isDirty = true (the seed field is left as it is)
        // stepCompleted: mapHolder.updateTileGroups() - every TileGroup.update starts with layerOverlay.hideHighlight(),
        // so the View tab's CORAL, a river's BLUE/SKY or a continent's BROWN go (MapEditorGenerateTab.kt:101-107)
        controller.editorHighlight = []
        controller.scene.resetTiles(); controller.refresh()
    }
    /// The Generate tab's parameters (Unciv MapEditorScreen.newMapParameters) as a generator: a predefined size keeps
    /// Unciv's MapSize - fixUndesiredSizes leaves those alone, and a wrapped odd width is rounded down by the TileMap
    /// constructor (wrapAdjustedWidth), not up - and a hexagonal map takes the size's radius.
    private func newMapGenerator(seed: UInt64, size: UncivMapSize) -> MapGenerator {
        // `RulesetCache.getComplexRuleset(mapParameters)`: a new map is made in the ruleset chosen on the Mods page
        Ruleset.activate(mods: activeMods, baseRuleset: selectedBaseRuleset)
        var s = GameSettings()
        s.mapType = genType; s.mapShape = genShape; s.worldWrap = genWrap; s.ancientRuins = genRuins; s.naturalWonders = genWonders
        s.mapSizeName = size.name; s.mapWidth = size.width; s.mapHeight = size.height
        s.seed = seed
        applyGenerateParameters(&s)
        s.resourceRichness = genResourceRichness; s.mirroring = genMirroring   // newMapParameters' editor-only values
        newMapParameters = s   // the generated TileMap keeps them (`mapParameters.clone()`, loaded by freshMapCompleted)
        var gen = MapGenerator(seed: seed)
        gen.mapType = s.mapType; gen.wrapX = s.worldWrap; gen.configure(s); gen.resourceRichness = Float(genResourceRichness)
        gen.mapSize = size
        // Unciv MapEditorGenerateTab: generateMap always ends with spreadResources - MapParametersTable(forMapEditor) has no
        // switch for it, only the Resource Setting and richness above (ours offered a "Resources" toggle Unciv does not)
        gen.mirroring = genMirroring
        return gen
    }
    private func generate() {
        let seed = generateSeed()
        guard let size = genFixedMapSize() else { return }
        // a failed generation leaves the editor's ruleset, map wrap and coastal lookup as they were (Unciv's newRuleset is
        // used only by freshMapCompleted)
        guard let map = try? SaveManager.restoringGlobalsOnFailure({ () throws -> GameMap in
            var gen = newMapGenerator(seed: seed, size: size)
            return try gen.generate(width: gen.mapSize?.width ?? 0, height: gen.mapSize?.height ?? 0)
        }) else {
            popupMessage = L("It looks like we can't make a map with the parameters you requested!"); return
        }
        freshMapCompleted(map, seed: seed, size: size)
        tab = "View"   // freshMapCompleted(selectPage = 0); a Landmass step stays on the Generate tab (selectPage = 1)
        controller.state.map.assignContinents(.ensure)
    }
    /// Unciv MapEditorGenerateTab.freshMapCompleted: the new map is loaded (no starting locations) and counts as changed.
    private func freshMapCompleted(_ map: GameMap, seed: UInt64, size: UncivMapSize) {
        saveDefaultParameters(size: size, seed: seed)   // MapEditorScreen.saveDefaultParameters(mapParameters), before loadMap
        mapIsEditorsFirst = false
        controller.state.map = map
        HexCoord.wrapWidth = controller.state.map.wrapX ? controller.state.map.width : nil
        if let i = controller.state.civIndex(controller.state.playerId) { controller.state.civs[i].explored = Set(controller.state.map.tiles.map { $0.coord }) }
        starts = []; mapParametersName = genName   // the clone keeps newMapParameters.name; the seed field is left as it is
        // Unciv loadMap: the generated TileMap has the Generate tab's parameters (its seed, the chosen ruleset) and no
        // description yet
        mapSeed = seed; description = ""; mapDescription = ""
        mapParameters = newMapParameters?.mapParameters(for: map)
        mapBaseRuleset = selectedBaseRuleset; mapMods = activeMods
        modsTabNeedsRefresh = true   // newMapHolder
        refreshEditorCiv()
        editTabsNeedRefresh = true   // Unciv newMapHolder: the Edit tab's next activation resets its brush to None
        dropBlink()   // the old EditorMapHolder's blinkAction went with it
        controller.editorHighlight = []   // the new holder's tile groups carry no highlight
        controller.scene.resetTiles(); controller.scene.scrollToMiddle(); controller.refresh()   // newMapHolder: the middle of the map
        edited = true   // Unciv freshMapCompleted: loadMap (isDirty = false), then isDirty = true
    }

    // MARK: Edit tab (Unciv MapEditorEditTab: the brush table, a grey separator and a TabbedPager of seven sub-tabs)
    /// Unciv MapEditorEditTab.AllEditSubTabs (MapEditorEditTab.kt:65-75): caption, shortcut key and header icon of each
    /// page - Terrains, Star, Star, Resources, Improvements, Star, Nations (the Units page is commented out)
    static let editSubTabs: [(caption: String, key: Character, icon: String, fallback: String)] = [
        ("Terrain", "t", "Terrains", "mountain.2"), ("Features", "f", "Star", "star"), ("Wonders", "w", "Star", "star"),
        ("Resources", "r", "Resources", "cube"), ("Improvements", "i", "Improvements", "hammer"), ("Rivers", "v", "Star", "star"),
        ("Starting locations", "s", "Nations", "flag")]

    private var editTab: some View {
        VStack(alignment: .leading, spacing: 6) {
            // Unciv MapEditorEditTab.brushTable: "Brush ([size]):" (getBrushTip(abbreviate = true) - the size, or
            // "Floodfill_Abbreviation"), the brush cell - the brush's icon and name, a link to its Civilopedia entry
            // (linkCivilopedia) - and UncivSlider(1, 6, 1, getTipText = getBrushTip, tipType = Auto)
            HStack(spacing: 10) {
                Text(L("Brush ([\(brushSize == 6 ? "Floodfill_Abbreviation" : String(brushSize))]):")).font(Theme.caption.bold()).foregroundStyle(Theme.gold)
                brushCell.onTapGesture { openBrushCivilopedia() }
                UncivSliderView(value: Binding(get: { Double(brushSize) }, set: { brushSize = Int($0) }), range: 1...6, step: 1,
                                tip: { $0 <= 5 ? String(Int($0)) : L("Floodfill") }, autoTip: true)
            }.padding(.top, 8)
            Divider2()   // addSeparator(Color.GRAY)
            // subTabs header: one button per page (icon 20 + caption), the active one highlighted, disabled ones dimmed
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(Array(MapEditorView.editSubTabs.enumerated()), id: \.offset) { i, page in
                            Button { selectEditSubTab(i, centerButton: false) } label: {
                                HStack(spacing: 4) { ArtIcon(name: page.icon, folder: "OtherIcons", fallback: page.fallback, size: 16); Text(L(page.caption)) }
                            }.buttonStyle(ThemedButtonStyle(filled: editSubTab == i, compact: true))
                            .disabled(editSubTabDisabled(i)).opacity(editSubTabDisabled(i) ? 0.5 : 1)
                            .id("editSubTab\(i)")
                        }
                    }
                }
                // TabbedPager.selectPage: a page selected from code centres its button, a tapped one is brought fully into view
                .onChange(of: editSubTabScrollRequest) { _, request in
                    guard let request else { return }
                    withAnimation { proxy.scrollTo("editSubTab\(request.index)", anchor: request.center ? .center : nil) }
                    editSubTabScrollRequest = nil
                }
                .onAppear { if let i = editSubTab { proxy.scrollTo("editSubTab\(i)", anchor: nil) } }
            }
            // TabbedPager.activePage: -1 until a page is picked - the placeholders are added disabled, so the
            // constructor's selectPage(0) fails and the first visit shows no page (MapEditorEditTab.kt:113-118)
            // TabbedPager keeps each page's scrollY when another is selected and restores it on selectPage, replacePage
            // (the refresh) included (TabbedPager.kt:372-408, 511-521): every page visited stays built, hidden, in its
            // own ScrollView, which keeps its offset - SwiftUI clamps it to the content as ScrollPane does
            if let i = editSubTab {
                ZStack(alignment: .topLeading) {
                    ForEach(visitedEditSubTabs.union([i]).sorted(), id: \.self) { k in
                        ScrollView {
                            VStack(alignment: .leading, spacing: 0) { editSubTabPage(k) }
                                .padding(.trailing, 4)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .opacity(k == i ? 1 : 0).allowsHitTesting(k == i).accessibilityHidden(k != i)
                    }
                }
                .onAppear { visitedEditSubTabs.insert(i) }
                .onChange(of: i) { _, now in visitedEditSubTabs.insert(now) }
            }
        }
    }

    /// The brush cell: Unciv `FormattedLine(name, icon = icon, iconCrossed = isRemove).render(0f)` - or, for a river
    /// brush, its tile icon and name (setBrush(handlerType, name, icon: Actor, ...)); empty until a brush is picked.
    /// It keeps showing the last brush after the tab's refresh resets the handler to None (only setBrush replaces it).
    @ViewBuilder private var brushCell: some View {
        if let b = shownBrush {
            HStack(spacing: 6) {
                brushIcon(b, size: 26)
                Text(brushName).font(Theme.caption).foregroundStyle(Theme.cream).lineLimit(2)
            }
        }
    }

    /// TabbedPager.selectPage(index): nothing for the active page or a disabled one; the Rivers page's activated()
    /// sets the brush size to 1 (MapEditorEditRiversTab.activated)
    private func selectEditSubTab(_ i: Int, centerButton: Bool = true) {
        guard i >= 0, i < MapEditorView.editSubTabs.count, i != editSubTab, !editSubTabDisabled(i) else { return }
        editSubTab = i
        editSubTabScrollRequest = EditSubTabScroll(index: i, center: centerButton)
        if i == 5 { brushSize = 1 }
    }

    /// IMapEditorEditSubTabs.isDisabled: Terrain and Rivers never, the others when their list is empty
    private func editSubTabDisabled(_ i: Int) -> Bool {
        switch i {
        case 1: return editorFeatures.isEmpty
        case 2: return editorWonders.isEmpty
        case 3: return editorResources.isEmpty
        case 4: return editorImprovements.isEmpty
        case 6: return editorNations.isEmpty
        default: return false
        }
    }

    /// Unciv MapEditorEditTab.activated after newMapHolder (editTabsNeedRefresh): every page is rebuilt on the editor's
    /// ruleset and its disabled state set again - the active page stays unless it is now disabled - and the brush
    /// handler goes back to None (the brush cell keeps its actor). The pages are new instances: the Starting locations
    /// page's Usage group starts on its default, Player (MapEditorEditSubTabs.kt:327-339), and replacePage re-activates
    /// the active page (TabbedPager.kt:511-521) - an active Rivers page sets the brush size to 1 again
    private func refreshEditTabsIfNeeded() {
        guard editTabsNeedRefresh else { return }
        startUsage = .player
        if let i = editSubTab, editSubTabDisabled(i) { editSubTab = nil }
        if editSubTab == 5 { brushSize = 1 }   // MapEditorEditRiversTab.activated
        brush = nil
        editTabsNeedRefresh = false
    }

    private static let excludedFromEditor = "Excluded from map editor"
    /// Unciv `hasUnique(UniqueType.ExcludedFromMapEditor, GameContext.IgnoreConditionals)` (MapEditorEditSubTabs.kt:61, 103,
    /// 137, 183, 238): the unique excludes the object whatever conditionals it carries - not only its bare text.
    private static func excludedIgnoringConditionals(_ uniques: [String]) -> Bool { uniques.contains { Unique($0).pattern == excludedFromEditor } }
    /// MapEditorEditTerrainTab.allTerrains: base terrains (land and water) in ruleset order not excluded from the editor
    private var editorTerrains: [Terrain] { Ruleset.shared.baseTerrains.filter { !MapEditorView.excludedIgnoringConditionals($0.uniques) } }
    /// MapEditorEditFeaturesTab.allowedFeatures
    private var editorFeatures: [Terrain] { Ruleset.shared.terrainFeatures.filter { !MapEditorView.excludedIgnoringConditionals($0.uniques) } }
    /// MapEditorEditWondersTab.allowedWonders
    private var editorWonders: [Terrain] { Ruleset.shared.naturalWonders.filter { !MapEditorView.excludedIgnoringConditionals($0.uniques) } }
    /// MapEditorEditResourcesTab.allowedResources: ruleset order without the Mercantile city-state ones (CityStateOnlyResource)
    private var editorResources: [ResourceDef] {
        Ruleset.shared.resourcesInOrder.filter { r in
            !r.uniqueObjects.contains { $0.pattern == "Can only be created by Mercantile City-States" || $0.pattern == MapEditorView.excludedFromEditor }
        }
    }
    /// MapEditorEditImprovementsTab.allowedImprovements: ruleset order (Ancient ruins and City ruins included)
    private var editorImprovements: [ImprovementDef] {
        let rs = Ruleset.shared
        return rs.improvementOrder.compactMap { rs.improvements[$0] }.filter { i in !i.uniqueObjects.contains { $0.pattern == MapEditorView.excludedFromEditor } }
    }

    /// One clickable line of a sub-tab: Unciv `FormattedLine(name, link = name, icon = ..., size = 32)` rendered by
    /// MarkupRenderer with IconDisplay.NoLink - the icon, then the label; the whole line calls the page's setBrush
    private func brushLine<I: View>(_ text: String, @ViewBuilder icon: () -> I, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                icon()
                Text(text).font(Theme.body).foregroundStyle(Theme.cream).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .padding(.vertical, 5)
            .contentShape(Rectangle())
        }.buttonStyle(.uncivPlain)
    }
    /// FormattedLine(separator = true, color = "#888"): the grey line between resource types or improvement groups
    private var groupSeparator: some View { Rectangle().fill(Color(white: 0x88 / 255.0)).frame(height: 2).padding(.vertical, 4) }

    @ViewBuilder private func editSubTabPage(_ i: Int) -> some View {
        switch i {
        case 0:
            // MapEditorEditTerrainTab: `tile.baseTerrain = it; tile.naturalWonder = null`
            ForEach(editorTerrains, id: \.name) { t in
                brushLine(L(t.name), icon: { brushIcon(.terrain(t.name), size: 30) }) { setBrush(.terrain(t.name)) }
            }
        case 1:
            // MapEditorEditFeaturesTab: "Remove features" with the first feature's icon crossed, then the features
            if let first = editorFeatures.first {
                brushLine(L("Remove features"), icon: { RulesetLinkIcon(link: "Terrain/\(first.name)", size: 30, crossed: true) }) { setBrush(.clearFeatures) }
                ForEach(editorFeatures, id: \.name) { f in
                    brushLine(L(f.name), icon: { brushIcon(.feature(f.name), size: 30) }) { setBrush(.feature(f.name)) }
                }
            }
        case 2:
            ForEach(editorWonders, id: \.name) { w in
                brushLine(L(w.name), icon: { brushIcon(.wonder(w.name), size: 30) }) { setBrush(.wonder(w.name)) }
            }
        case 3:
            // MapEditorEditResourcesTab: the eraser, then the resources with a separator wherever the type changes
            // (`var lastGroup = ResourceType.Bonus`)
            if let first = editorResources.first {
                brushLine(L("Remove resource"), icon: { RulesetLinkIcon(link: "Resource/\(first.name)", size: 30, crossed: true) }) { setBrush(.clearResource) }
                let list = editorResources
                ForEach(Array(list.enumerated()), id: \.offset) { k, r in
                    if r.resourceType != (k == 0 ? "Bonus" : list[k - 1].resourceType) { groupSeparator }
                    brushLine(L(r.name), icon: { brushIcon(.resource(r.name), size: 30) }) { setBrush(.resource(r.name)) }
                }
            }
        case 4:
            // MapEditorEditImprovementsTab: the eraser, then the improvements with a separator wherever group() changes
            if let first = editorImprovements.first {
                brushLine(L("Remove improvement"), icon: { RulesetLinkIcon(link: "Improvement/\(first.name)", size: 30, crossed: true) }) { setBrush(.removeImprovement) }
                let list = editorImprovements
                ForEach(Array(list.enumerated()), id: \.offset) { k, imp in
                    if MapEditorView.improvementGroup(imp) != (k == 0 ? 0 : MapEditorView.improvementGroup(list[k - 1])) { groupSeparator }
                    brushLine(L(imp.name), icon: { brushIcon(.improvement(imp.name), size: 30) }) { setBrush(.improvement(imp.name)) }
                }
            }
        case 5:
            // MapEditorEditRiversTab: tile icons (50) with the rivers drawn, labels at font size 32
            ForEach(Array(MapEditorView.riverBrushes.enumerated()), id: \.offset) { _, b in
                Button { setBrush(b) } label: {
                    HStack(spacing: 10) {
                        brushIcon(b, size: 40)
                        Text(MapEditorView.brushName(b)).font(Theme.heading(18)).foregroundStyle(Theme.cream)
                        Spacer(minLength: 0)
                    }.padding(.vertical, 5).contentShape(Rectangle())
                }.buttonStyle(.uncivPlain)
            }
        default:
            // MapEditorEditStartsTab: the eraser (the first allowed nation's portrait crossed, size 24), the Usage
            // choice, then "[nation] starting location" for each nation - Spectator ("Any Civ") first, city-states last
            if let first = editorNationsInRulesetOrder.first {
                brushLine(L("Remove starting locations"), icon: { RulesetLinkIcon(link: "Nation/\(first)", size: 24, crossed: true) }) { setBrush(.removeStarts) }
                // addUsage: "Use for new game \"Select players\" button:" over one checkbox per Usage in a ButtonGroup
                VStack(spacing: 5) {
                    Text(L("Use for new game \"Select players\" button:")).font(Theme.caption).foregroundStyle(Theme.cream)
                    HStack(spacing: 10) {
                        ForEach(StartingLocation.Usage.allCases, id: \.self) { usage in
                            Button { startUsage = usage } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: startUsage == usage ? "checkmark.square.fill" : "square").foregroundStyle(Theme.gold)
                                    Text(L(usage.label)).font(Theme.caption).foregroundStyle(Theme.cream)
                                }
                            }.buttonStyle(.uncivPlain)
                        }
                    }
                }.frame(maxWidth: .infinity).padding(.vertical, 5)
                ForEach(editorNations, id: \.self) { n in
                    brushLine(L("[\(n.isEmpty ? "Any Civ" : n)] starting location"), icon: { RulesetLinkIcon(link: "Nation/\(n.isEmpty ? "Spectator" : n)", size: 24) }) {
                        pickStartingLocationBrush(n)
                    }
                }
            }
        }
    }

    /// The nation entry's click (MapEditorEditStartsTab.kt:255-268): the nation's theme plays
    /// (`chooseTrack(it, MusicMood.Theme, setSpecific)`), the Usage is read now - a major civ's the chosen one, any
    /// other's Normal - and setBrush captures it, so touching the same entry again after changing the Usage takes the new one
    private func pickStartingLocationBrush(_ nation: String) {
        let name = nation.isEmpty ? "Spectator" : nation
        MusicController.shared.chooseTrack(prefix: name, suffix: MusicMood.theme, flags: .setSpecific)
        // `ruleset.nations[it]?.isMajorCiv ?: false` - not a barbarian, city-state or the Spectator
        let isMajorCiv = Ruleset.shared.nations[nation].map { !$0.isBarbarian && !$0.isCityState && $0.name != "Spectator" } ?? false
        startBrushUsage = isMajorCiv ? startUsage : .normal
        setBrush(.start(nation))
    }

    /// Unciv MapEditorEditTab.setBrush: the handler type and action change, and the brush cell shows the new brush
    private func setBrush(_ b: EditorBrush) {
        brush = b
        shownBrush = b
    }

    /// MapEditorEditImprovementsTab.group(): roads 2, "Great Improvement" 3, unique to a civ 4, "Unpillagable" 5, else 0
    static func improvementGroup(_ i: ImprovementDef) -> Int {
        if i.name == "Road" || i.name == "Railroad" { return 2 }
        if i.uniques.hasUnique("Great Improvement") { return 3 }
        if i.uniqueTo != nil { return 4 }
        if i.uniques.hasUnique("Unpillagable") { return 5 }
        return 0
    }

    static let riverBrushes: [EditorBrush] = [.removeRivers, .riverEdge(HexCoord.dirSW), .riverEdge(HexCoord.dirS), .riverEdge(HexCoord.dirSE), .spawnRiver]

    /// The icon setBrush shows for a brush: the object's ruleset icon (crossed for an eraser - the first entry of its
    /// page), the river brushes' tile with the river edges drawn (getTileGroupWithRivers / getRemoveRiverIcon)
    @ViewBuilder private func brushIcon(_ b: EditorBrush, size: CGFloat) -> some View {
        switch b {
        case .terrain(let n), .feature(let n), .wonder(let n): RulesetLinkIcon(link: "Terrain/\(n)", size: size)
        case .resource(let n): RulesetLinkIcon(link: "Resource/\(n)", size: size)
        case .improvement(let n): RulesetLinkIcon(link: "Improvement/\(n)", size: size)
        case .start(let n): RulesetLinkIcon(link: "Nation/\(n.isEmpty ? "Spectator" : n)", size: size)
        case .clearFeatures: RulesetLinkIcon(link: "Terrain/\(editorFeatures.first?.name ?? "")", size: size, crossed: true)
        case .clearResource: RulesetLinkIcon(link: "Resource/\(editorResources.first?.name ?? "")", size: size, crossed: true)
        case .removeImprovement: RulesetLinkIcon(link: "Improvement/\(editorImprovements.first?.name ?? "")", size: size, crossed: true)
        case .removeStarts: RulesetLinkIcon(link: "Nation/\(editorNationsInRulesetOrder.first ?? "")", size: size, crossed: true)
        case .riverEdge(let d): RiverTileIcon(edges: [d], terrain: MapEditorView.riverIconTerrain, size: size)
        case .removeRivers: RiverTileIcon(edges: [HexCoord.dirSW, HexCoord.dirS, HexCoord.dirSE], terrain: MapEditorView.riverIconTerrain, size: size, crossed: true)
        case .spawnRiver: RiverTileIcon(edges: [HexCoord.dirSW, HexCoord.dirS, HexCoord.dirSE], terrain: MapEditorView.riverIconTerrain, size: size)
        }
    }
    /// MapEditorEditRiversTab.showOnTerrain: the flat base terrain with the best `production * 2 + food`, else Plains,
    /// else the first terrain
    static var riverIconTerrain: Terrain? {
        let rs = Ruleset.shared
        let flat = rs.terrainOrder.compactMap { rs.terrains[$0] }.filter { ($0.type == .land || $0.type == .water) && !$0.isRough }
        var best: Terrain? = nil
        for t in flat where best == nil || t.stats.production * 2 + t.stats.food > best!.stats.production * 2 + best!.stats.food { best = t }
        return best ?? rs.terrains["Plains"] ?? rs.terrainOrder.first.flatMap { rs.terrains[$0] }
    }

    // MARK: Load tab (Unciv MapEditorLoadTab: the map files, the installed mods' maps under their headers, Load and Delete)
    private var loadTab: some View {
        VStack(alignment: .leading, spacing: 6) {
            // MapEditorFilesScroll(includeMods = true): our maps newest first, then each mod's maps by name under a header
            ScrollView {
                fileList(savedMaps.map { ("", $0) } + MapEditorView.modsInRulesetCacheOrder().flatMap { mod in MapStore.modMaps(mods: [mod]).map { (mod, $0) } },
                         selected: selectedSaved, onSelect: { selectedSaved = $0 }, onDouble: { m in askIfDirtyForLoad { loadSavedMap(m) } })
            }.frame(maxHeight: .infinity).padding(.top, 10)
            // "Load map" (Enter) and "Delete map" (Del), disabled until a file is chosen; Delete SCARLET when enabled
            HStack(spacing: 10) {
                // the keys activate the buttons (MapEditorLoadTab.kt:49-53 `onActivation` + `keyShortcuts.add`): a click, as a tap
                Button(L("Load map")) { if let sel = selectedSaved { askIfDirtyForLoad { loadSavedMap(sel) } } }
                    .buttonStyle(ThemedButtonStyle(compact: true))
                    .modifier(ActivationKey(key: .return) { if let sel = selectedSaved { askIfDirtyForLoad { loadSavedMap(sel) } } }).disabled(selectedSaved == nil)
                Button(L("Delete map")) { pendingMapDeletion = selectedSaved }
                    .buttonStyle(ThemedButtonStyle(destructive: selectedSaved != nil, compact: true))
                    .modifier(ActivationKey(key: .deleteForward) { pendingMapDeletion = selectedSaved }).disabled(selectedSaved == nil)   // KeyCharAndCode.DEL: forward delete
            }.frame(maxWidth: .infinity)
        }
    }
    /// MapEditorFilesScroll.updateMaps: `for (modFolder in RulesetCache.values.mapNotNull { it.folderLocation })` - the
    /// loaded mods (the built-in rulesets have no folder) as RulesetCache, a java.util.HashMap, walks them: its buckets
    /// over the built-ins and mods, its table grown from the 4 slots the first putAll of the two built-ins left
    /// (RulesetCache.kt:44-73)
    static func modsInRulesetCacheOrder() -> [String] {
        let builtins = Ruleset.builtinBaseRulesets
        return javaHashMapOrder(builtins + Ruleset.availableMods().filter { !builtins.contains($0) }, tableLength: 4).filter { !builtins.contains($0) }
    }
    /// Unciv MapEditorFilesScroll: one row per file - a tap selects it (onChange), a double tap acts (onDoubleClick); a
    /// mod's files follow a "--- mod ---" header in light grey
    private func fileList(_ files: [(String, String)], selected: String?, onSelect: @escaping (String) -> Void, onDouble: @escaping (String) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(Array(files.enumerated()), id: \.offset) { i, file in
                let f = (mod: file.0, name: file.1)
                if !f.mod.isEmpty && (i == 0 || files[i - 1].0 != f.mod) {
                    HStack(spacing: 2) {
                        Rectangle().fill(Theme.creamDim).frame(width: 15, height: 2)
                        Text(f.mod).font(Theme.small).foregroundStyle(Theme.creamDim).padding(.horizontal, 2)
                        Rectangle().fill(Theme.creamDim).frame(height: 2)
                    }
                }
                let display = f.mod.isEmpty ? f.name : String(f.name.dropFirst(f.mod.count + 1))
                Text(display).font(Theme.body).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 8).padding(.vertical, 5)
                    .background(RoundedRectangle(cornerRadius: Theme.R.chip).fill(selected == f.name ? Theme.gold.opacity(0.25) : Color.clear))
                    .contentShape(Rectangle())
                    .onTapGesture { onSelect(f.name) }
                    .simultaneousGesture(TapGesture(count: 2).onEnded { onDouble(f.name) })
            }
        }
    }
    /// Unciv MapEditorLoadTab.loaderThread: a base ruleset still listed among the mods moves to its own field; missing
    /// mods refuse the load ("Error loading map!" with "Missing mods: [...]"); otherwise the map's ruleset is taken and
    /// anything the ruleset does not know is removed, with a "This map has errors:" toast listing it.
    private func loadSavedMap(_ name: String) {
        guard var m = MapStore.load(name: name) else { toast(L("Error loading map!")); return }
        if let modBase = m.mods.first(where: { Ruleset.baseRulesets.contains($0) }) {
            m.baseRuleset = modBase
            m.mods.removeAll { $0 == modBase }
        }
        let installed = Set(Ruleset.availableMods())
        let missingMods = ([m.baseRuleset] + m.mods).filter { !Ruleset.baseRulesets.contains($0) && !installed.contains($0) }
        if !missingMods.isEmpty {
            toast(L("Error loading map!") + "\n" + L("Missing mods: [\(missingMods.joined(separator: ", "))]"))
            return
        }
        let previousRuleset = (base: Ruleset.currentBaseRuleset, mods: Ruleset.shared.mods)
        Ruleset.activate(mods: m.mods, baseRuleset: m.baseRuleset)   // RulesetCache.getComplexRuleset(map.mapParameters)
        let incompatibilities = NewGameScreen.rulesetIncompatibilities(m)
        // MapEditorLoadTab.loaderThread's GL-thread block toasts the incompatibilities (removing them) before it calls
        // editorScreen.loadMap (MapEditorLoadTab.kt:126-143), so a map with units shows that toast before its error
        if !incompatibilities.isEmpty {
            toast(L("This map has errors:") + "\n\n" + incompatibilities.sorted().map { L($0) }.joined(separator: "\n") + "\n\n" + L("The incompatible elements have been removed."), time: 4000)
        }
        // A map file's units never load in Unciv 4.22.1's editor: MapEditorScreen.loadMap's newMapHolder runs
        // tileMap.setTransients(ruleset, false), whose MapUnit.setTransients -> updateUniques reads the unit's lateinit
        // civ (UninitializedPropertyAccessException, measured with maps of in-ruleset and missing owners), caught by the
        // same block as "Error loading map!" (ours keeps the map and the ruleset it had, see MIRROR.md)
        if !m.unitOwners.isEmpty {
            Ruleset.activate(mods: previousRuleset.mods, baseRuleset: previousRuleset.base)
            toast(L("Error loading map!")); return
        }
        // Unciv MapEditorLoadTab keeps the file's own mapParameters.name (MapSaver.loadMap sets none): a mod's map file says
        // what it was saved as, "" when nothing ("New map"); a map saved by ours has its save name (one saved before the
        // parameters kept it, the name it is listed under)
        let ownName = m.parameters.name
        apply(m.removingMissingTerrainModReferences(), name: name, parametersName: name.contains("/") || !ownName.isEmpty ? ownName : name)
    }
    /// Unciv MapEditorScreen.loadMap: the map, its description and its ruleset (the Mods tab then shows the map's own),
    /// a fresh map holder, and nothing unsaved.
    private func apply(_ m: CustomMap, name: String, parametersName: String? = nil) {
        if Ruleset.currentBaseRuleset != m.baseRuleset || Ruleset.shared.mods != m.mods.filter({ Ruleset.availableMods().contains($0) }) {
            Ruleset.activate(mods: m.mods.filter { Ruleset.availableMods().contains($0) }, baseRuleset: m.baseRuleset)
        }
        mapBaseRuleset = m.baseRuleset; mapMods = m.mods
        mapIsEditorsFirst = false   // loadMap: `tileMap = map`
        modsTabNeedsRefresh = true  // newMapHolder: the Mods page shows the map's ruleset when it is next opened
        description = m.description; mapDescription = m.description; mapSeed = m.seed   // descriptionTextField.text = map.description
        controller.state.map = m.map
        refreshEditorCiv()
        HexCoord.wrapWidth = m.map.wrapX ? m.map.width : nil
        if let i = controller.state.civIndex(controller.state.playerId) { controller.state.civs[i].explored = Set(m.map.tiles.map { $0.coord }) }
        starts = m.startingLocations; mapParametersName = parametersName ?? name
        // a map that carries no parameters was read with MapParameters()'s (CustomMap's decoder), not the blank editor map's
        mapParameters = m.parameters
        editTabsNeedRefresh = true   // Unciv newMapHolder: the Edit tab's next activation resets its brush to None
        dropBlink()   // the old EditorMapHolder's blinkAction went with it
        controller.editorHighlight = []   // the new holder's tile groups carry no highlight
        controller.scene.resetTiles(); controller.scene.scrollToMiddle(); controller.refresh()   // newMapHolder: the middle of the map
        edited = false   // Unciv MapEditorScreen.loadMap: isDirty = false
        tab = "View"     // loadMap(selectPage = 0): the View tab, whose activation ensures the continents
        controller.state.map.assignContinents(.ensure)
    }
    private func loadFromClipboard() {
        guard let text = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return }   // Unciv: pasteMapButton.isEnabled = Gdx.app.clipboard.hasContents()
        // Unciv MapEditorOptionsTab.pasteHandler: only MapSaver.mapFromSavedString - a Wesnoth map is not a saved map
        // Unciv loadMap keeps the pasted map's own mapParameters.name (an Epochs map carries none); a map with units throws
        // in MapEditorScreen.loadMap as a loaded one does (see loadSavedMap), caught as "Could not load map!"
        if let data = text.data(using: .utf8), let m = try? JSONDecoder().decode(CustomMap.self, from: data) {
            if m.unitOwners.isEmpty { apply(m, name: "") } else { toast(L("Could not load map!")) }
            return
        }
        let root = UncivSave.decodeToJSONData(text).flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
        let pastedName = ((root?["mapParameters"] as? [String: Any])?["name"] as? String) ?? ""
        do {
            let m = try UncivSave.importMap(from: text)
            if m.unitOwners.isEmpty { apply(m, name: pastedName) } else { toast(L("Could not load map!")) }
        } catch { toast(L("Could not load map!")) }
    }

    // MARK: Save tab (Unciv MapEditorSaveTab: the name field, our own maps, Save / Delete / Exit)
    private var saveTab: some View {
        VStack(alignment: .leading, spacing: 6) {
            // UncivTextField("Map Name"): at most 100 characters, '\\' and '/' filtered out
            TextField(L("Map Name"), text: Binding(get: { saveName }, set: { saveName = String($0.filter { $0 != "/" && $0 != "\\" }.prefix(100)) }))
                .textFieldStyle(.roundedBorder).font(Theme.body).padding(.vertical, 4)
                .onSubmit { saveHandler() }
            ScrollView {
                fileList(savedMaps.map { ("", $0) }, selected: saveChosen, onSelect: { selectSaveFile($0) }, onDouble: { saveHandler(file: $0) })
            }.frame(maxHeight: .infinity)
            // buttonTable: Save, Delete and Exit in one row whatever the width - a long translation ("Harita
            // düzenleyiciden çık") wraps its label onto a second line rather than being cut
            HStack(spacing: 10) { saveTabButtons }.fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity)
        }
    }
    /// MapEditorSaveTab.buttonTable: Save, Delete and Exit side by side (MapEditorSaveTab.kt:55-68)
    @ViewBuilder private var saveTabButtons: some View {
        Group {
                // saveButton (Enter): disabled for a blank name, "Working..." while saving
                // (the keys activate the buttons, MapEditorSaveTab.kt:60-67: a click, as a tap)
                Button(L(saving ? "Working..." : "Save map")) { saveHandler() }
                    .buttonStyle(ThemedButtonStyle(compact: true, multiline: true))
                    .modifier(ActivationKey(key: .return) { saveHandler() })
                    .disabled(saving || saveName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                // deleteButton (Del): only for a chosen file, SCARLET then
                Button(L("Delete map")) { pendingMapDeletion = saveChosen }
                    .buttonStyle(ThemedButtonStyle(destructive: saveChosen != nil, compact: true, multiline: true))
                    .modifier(ActivationKey(key: .deleteForward) { pendingMapDeletion = saveChosen }).disabled(saveChosen == nil)   // KeyCharAndCode.DEL: forward delete
                Button(L("Exit map editor")) { requestClose() }.buttonStyle(ThemedButtonStyle(compact: true, multiline: true))
        }
    }
    /// MapEditorSaveTab.selectFile: the chosen file's name, else the map's own name, else "My new map" (translated)
    private func selectSaveFile(_ file: String?) {
        saveChosen = file
        saveName = file ?? mapParametersName
        if saveName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { saveName = L("My new map") }
    }
    /// MapEditorSaveTab.saveHandler / saverThread: a double-tapped file gives its name; a blank name saves nothing; the
    /// map takes the name and the "Custom" type, then "Map saved successfully!" or a Popup with Close
    private func saveHandler(file: String? = nil) {
        if let file { saveName = file }
        guard !saveName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !saving else { return }
        let name = saveName
        mapParametersName = name   // tileMap.mapParameters.name = mapNameTextField.text
        mapDescription = description   // tileMap.description = descriptionTextField.text
        var p = mapParametersOrBlank; p.type = "Custom"; mapParameters = p   // type = MapGeneratedMainType.custom
        saving = true
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 60_000_000)   // the button shows "Working..." first
            do {
                try MapStore.save(currentCustomMap(), name: name)
                // (the file list: only when the Load or Save tab is activated - MapEditorSaveTab.activated, not saveHandler)
                toast(L("Map saved successfully!"))
                edited = false   // isDirty = false after a successful save
            } catch { popupMessage = L("It looks like your map can't be saved!") }
            saving = false
        }
    }

    // MARK: Mods tab (Unciv MapEditorModsTab: choose the ruleset the map uses)
    private var modsTab: some View {
        // Unciv ModCheckboxTable: the extension mods (ModCompatibility.isExtensionMod - no base-ruleset mod) meeting the base
        // requirements; none leaves the table empty, no expander
        let compatible = Ruleset.availableExtensionMods().filter { Ruleset.modMeetsBaseRequirements($0, base: selectedBaseRuleset) }
        // enableApplyButton: both buttons only while the page differs from the map's own ruleset
        let differs = Set(activeMods) != Set(mapMods) || selectedBaseRuleset != mapBaseRuleset   // LinkedHashSet equality
        return VStack(alignment: .leading, spacing: 6) {
            Text("\(L("Base Ruleset")):").font(Theme.heading(14)).foregroundStyle(Theme.gold)
            // baseRulesetSelectBox.onChange: the new base, every mod checkbox cleared (disableAllCheckboxes)
            FlowButtons(options: Ruleset.baseRulesets, selected: selectedBaseRuleset) { pick in
                if pick != selectedBaseRuleset { selectedBaseRuleset = pick; activeMods = [] }
            }
            HStack {
                // applyButton / revertButton.addTooltip (MapEditorModsTab.kt:67-71): UncivTooltip shows only while a hardware
                // keyboard is there (GUI.keyboardAvailable, UncivTooltip.kt:253) - a pointer's hover tooltip here
                Button(L("Change map ruleset")) { applyRulesetControls() }.buttonStyle(ThemedButtonStyle(filled: true, compact: true)).disabled(!differs)
                    .keyboardTooltip(L("Change the map to use the ruleset selected on this page"))
                // revertControls: the page shows the map's ruleset again
                Button(L("Revert to map ruleset")) { selectedBaseRuleset = mapBaseRuleset; activeMods = mapMods }.buttonStyle(ThemedButtonStyle(compact: true)).disabled(!differs)
                    .keyboardTooltip(L("Reset the controls to reflect the current map ruleset"))
            }
            // Unciv ModCheckboxTable.setBaseRuleset: the "Extension mods" expander, with "Search mods" over ten mods
            if !compatible.isEmpty {
                ExtensionModsExpander(mods: compatible, open: Binding(get: { modsExpanderOpen }, set: { modsExpanderOpen = $0; ExpanderTabMemory.open["NewGameExpansionMods"] = $0 })) { m in
                    let allowed = activeMods.contains(m) || Ruleset.modMeetsAllRequirements(m, selected: activeMods + [m], base: selectedBaseRuleset)   // Unciv ModCompatibility
                    Button {
                        if let i = activeMods.firstIndex(of: m) { activeMods.remove(at: i) } else { activeMods.append(m) }
                        activeMods = Ruleset.pruneModSelection(activeMods, base: selectedBaseRuleset)
                    } label: { HStack { Image(systemName: activeMods.contains(m) ? "checkmark.square.fill" : "square").foregroundStyle(Theme.gold); Text(ModManagerView.cleanModName(m)).font(Theme.body); Spacer() } }.buttonStyle(.uncivPlain)
                        .disabled(!allowed).opacity(allowed ? 1 : 0.45)
                }.comingSoon(alignment: .topTrailing, mods: true, place: "map_editor")   // the store build's mods are not open yet
            }
        }
        // Unciv AskFitMapToRulesetPopup (MapEditorModsTab.kt:136-152): a modal Popup - no click-behind close - listing the
        // incompatibilities over "Change map to fit selected ruleset?", Yes ('y') then No ('n'). Both are plain addButton
        // calls, not addOKButton / addCloseButton: no RETURN, no ESC - only their letters - so the buttons carry their own
        // style and keys instead of ConfirmPopup's (which maps RETURN / ESC by role)
        .confirmPopup(L("Change map to fit selected ruleset?"), lines: (pendingFit ?? []).map { L($0) }, clickBehindToClose: false,
                      isPresented: Binding(get: { pendingFit != nil }, set: { if !$0 { pendingFit = nil } })) {
            let yes = { pendingFit = nil; fitMapToRuleset(); applyRuleset() }
            let no = { pendingFit = nil }
            Button(L("Yes")) { yes() }.buttonStyle(ThemedButtonStyle(filled: true)).frame(maxWidth: .infinity)
                .modifier(ActivationKey(key: "y", action: yes))
            Button(L("No")) { no() }.buttonStyle(ThemedButtonStyle()).frame(maxWidth: .infinity)
                .modifier(ActivationKey(key: "n", action: no))
        }
    }

    /// Unciv MapEditorModsTab.applyControls: the selected ruleset is applied at once when every tile fits it, otherwise
    /// the player is asked whether to fit the map to it.
    private func applyRulesetControls() {
        guard let newRuleset = try? Ruleset(named: selectedBaseRuleset, mods: activeMods) else { toast(L("Could not load map!")); return }
        let incompatibilities = tileIncompatibilities(newRuleset)
        if incompatibilities.isEmpty { applyRuleset() } else { pendingFit = incompatibilities }
    }
    /// Unciv MapEditorModsTab.getIncompatibilities: Tile.getRulesetIncompatibility of every tile, "" removed, sorted.
    private func tileIncompatibilities(_ ruleset: Ruleset) -> [String] {
        var out = Set<String>()
        for t in controller.state.map.tilesInUncivOrder() {
            if ruleset.terrains[t.baseTerrain] == nil { out.insert("Base terrain [\(t.baseTerrain)] does not exist in ruleset!") }
            for f in t.features where ruleset.terrains[f] == nil { out.insert("Terrain feature [\(f)] does not exist in ruleset!") }
            if let r = t.resource, ruleset.resources[r] == nil { out.insert("Resource [\(r)] does not exist in ruleset!") }
            if let imp = t.improvement, ruleset.improvements[imp] == nil { out.insert("Improvement [\(imp)] does not exist in ruleset!") }
            if let w = t.naturalWonder, ruleset.terrains[w] == nil { out.insert("Natural Wonder [\(w)] does not exist in ruleset!") }
        }
        return out.sorted()
    }
    /// Unciv MapEditorModsTab.fitMapToRuleset: TileNormalizer.normalizeToRuleset on every tile, with the new ruleset.
    private func fitMapToRuleset() {
        Ruleset.activate(mods: activeMods, baseRuleset: selectedBaseRuleset)
        for t in controller.state.map.tilesInUncivOrder() { controller.state.normalizeTileToRuleset(t.coord) }
    }
    /// Unciv MapEditorScreen.applyRuleset: the map's parameters take the base ruleset and mods, the editor runs on that
    /// ruleset and the map holder is rebuilt (isDirty, the Edit tab's brush back to None).
    private func applyRuleset() {
        Ruleset.activate(mods: activeMods, baseRuleset: selectedBaseRuleset)
        mapBaseRuleset = selectedBaseRuleset; mapMods = activeMods
        modsTabNeedsRefresh = false   // MapEditorScreen.applyRuleset, after recreateMapHolder
        refreshEditorCiv()
        editTabsNeedRefresh = true   // recreateMapHolder -> newMapHolder: the Edit tab's next activation resets its brush
        edited = true   // newMapHolder: isDirty = true
        dropBlink()   // the old EditorMapHolder's blinkAction went with it
        controller.editorHighlight = []   // the new holder's tile groups carry no highlight
        controller.scene.resetTiles(); controller.scene.scrollToMiddle(); controller.refresh()   // newMapHolder: the middle of the map
    }

    // MARK: Options tab (Unciv MapEditorOptionsTab: matching criteria, seed, map copy and paste, the Wesnoth importer,
    // world wrap, the overlay image - each part after a grey separator, MapEditorOptionsTab.kt:56-123)
    private var optionsTab: some View {
        VStack(spacing: 10) {
            // Unciv MapEditorOptionsTab has no resource / improvement switches: the editor's plain TileGroups always draw the
            // icons (`if (tileGroup is WorldTileGroup) settings.showResourcesAndImprovements else true`, MapScene.isMapEditor)
            Text(L("Tile Matching Criteria")).font(Theme.body).foregroundStyle(Theme.gold)
            // one CheckBox per TileMatchFuzziness in a ButtonGroup (one always ticked)
            VStack(alignment: .leading, spacing: 8) {
                ForEach(MapEditorView.tileMatchFuzziness, id: \.self) { option in
                    genCheckbox(option, matchFuzziness == option) { matchFuzziness = option }
                }
            }
            Divider2()
            // MapEditorOptionsTab.activated: `seedToCopy = editorScreen.tileMap.mapParameters.seed.toString()` - the map's own
            Text(L("Current map RNG seed: [\(Int64(bitPattern: mapSeed))]")).font(Theme.body).foregroundStyle(Theme.gold)
            Button(L("Copy to clipboard")) { UIPasteboard.general.string = "\(Int64(bitPattern: mapSeed))" }.buttonStyle(ThemedButtonStyle(compact: true))
            Divider2()
            Text(L("Map copy and paste")).font(Theme.body).foregroundStyle(Theme.gold)
            HStack(spacing: 15) {
                // copyHandler (Ctrl+C): MapSaver.mapToSavedString(getMapCloneForSave()) - the map under its own name
                // (both keys activate their buttons, MapEditorOptionsTab.kt:77-80: a click, as a tap)
                Button(L("Copy to clipboard")) { UIPasteboard.general.string = UncivSave.exportMap(currentCustomMap(), name: mapParametersName, zipped: MapStore.saveZipped) }
                    .buttonStyle(ThemedButtonStyle(compact: true))
                    .modifier(ActivationKey(key: "c", mods: .control) { UIPasteboard.general.string = UncivSave.exportMap(currentCustomMap(), name: mapParametersName, zipped: MapStore.saveZipped) })
                // pasteHandler (Ctrl+V): disabled while the clipboard is empty (update(): clipboard.hasContents())
                Button(L("Load copied data")) { loadFromClipboard() }
                    .buttonStyle(ThemedButtonStyle(compact: true))
                    .modifier(ActivationKey(key: "v", mods: .control) { loadFromClipboard() }).disabled(!clipboardHasContents)
            }
            // MapEditorWesnothImporter.onImportButtonClicked: askIfDirtyForLoad, then "Choose a Wesnoth map file" (.map)
            Button(L("Import a Wesnoth map")) { askIfDirtyForLoad { pickWesnothFile() } }.buttonStyle(ThemedButtonStyle(compact: true))
            Divider2()
            // "Current map: World Wrap" CheckBox, disabled when the geometry does not allow flipping it
            genCheckbox("Current map: World Wrap", controller.state.map.wrapX) { setWorldWrap(!controller.state.map.wrapX) }
                .disabled(!canChangeWorldWrap).opacity(canChangeWorldWrap ? 1 : 0.5).frame(maxWidth: .infinity, alignment: .leading)
            Divider2()
            Text(L("Overlay image")).font(Theme.body).foregroundStyle(Theme.gold)
            // overlayFileButton: "Click to choose a file" at half alpha, or the chosen file
            Button { pickOverlayFile() } label: {
                Text(overlayName ?? L("Click to choose a file")).font(Theme.body).lineLimit(1).truncationMode(.middle)
                    .opacity(overlayName == nil ? 0.5 : 1).frame(maxWidth: .infinity)
            }.buttonStyle(ThemedButtonStyle(compact: true))
            HStack(spacing: 6) {
                Text(L("Overlay opacity:")).font(Theme.body)
                Spacer(minLength: 0)
                UncivSliderView(value: Binding(get: { overlayAlpha }, set: { overlayAlpha = $0; controller.scene.setEditorOverlayAlpha(CGFloat($0)) }), range: 0...1, step: 0.05)
                    .frame(maxWidth: 180)
            }.padding(.top, 10)
        }
        .frame(maxWidth: .infinity)
        .onAppear { clipboardHasContents = UIPasteboard.general.hasStrings }
    }
    @State private var clipboardHasContents = false

    /// Unciv MapEditorWesnothImporter.openFileDialog / startImport: the file's text, parsed in Gods & Kings (`ruleset by
    /// lazy { RulesetCache[BaseRuleset.Civ_V_GnK.fullName] }`); an UncivShowableException's message is toasted for 4 s,
    /// anything else "Could not load map!"
    private func pickWesnothFile() {
        // `filter = FileChooser.createExtensionFilter("map")`: only .map files are offered (MapEditorWesnothImporter.kt:74-79)
        DocumentPick.open(types: [UTType(filenameExtension: "map", conformingTo: .data) ?? .data]) { url in
            guard let url else { return }   // `if (!success) return@createLoadDialog`
            do {
                let text = try String(contentsOf: url, encoding: .utf8)
                let m = try WesnothImporter.parse(text, rs: try Ruleset(named: Ruleset.baseRulesetName))
                apply(m, name: "")   // editorScreen.loadMap(map): the imported map's new MapParameters, no name
            }
            catch let e as WesnothImporter.ImportError { toast(L(e.message), time: 4000) }
            catch { toast(L("Could not load map!")) }
        }
    }
    /// Unciv MapEditorOptionsTab's overlayFileButton: FileChooser "Choose an image" (png, jpg, jpeg) -> overlayFile
    private func pickOverlayFile() {
        DocumentPick.open(types: [.png, .jpeg]) { url in
            guard let url else { return }
            setOverlay(url)
        }
    }
    /// Unciv MapEditorScreen.overlayFileChanged / addOverlayToMapHolder: world wrap is turned off first ("World wrap is
    /// incompatible with an overlay and was deactivated.", 4 s), the map holder is rebuilt with the image over the map;
    /// an image that cannot be read is dropped with "Invalid overlay image" (3 s)
    private func setOverlay(_ url: URL) {
        overlayName = url.lastPathComponent
        if controller.state.map.wrapX {
            controller.state.map.wrapX = false; HexCoord.wrapWidth = nil   // setWorldWrapFixOddWidth(false)
            toast(L("World wrap is incompatible with an overlay and was deactivated."), time: 4000)
        }
        recreateMapHolder()
        guard let image = (try? Data(contentsOf: url)).flatMap({ UIImage(data: $0) }) else {
            // overlayFileChanged starts with clearOverlayImages(): the earlier image is gone too (MapEditorScreen.kt:388-397)
            overlayName = nil; overlayImage = nil
            controller.scene.setEditorOverlay(nil, alpha: CGFloat(overlayAlpha))
            toast(L("Invalid overlay image"), time: 3000)
            return
        }
        overlayImage = image
        controller.scene.setEditorOverlay(image, alpha: CGFloat(overlayAlpha))
    }
    /// Unciv MapEditorScreen.recreateMapHolder -> newMapHolder: isDirty, the Mods page and the Edit tab to refresh, the
    /// middle of the map
    private func recreateMapHolder() {
        edited = true
        modsTabNeedsRefresh = true
        editTabsNeedRefresh = true
        dropBlink()   // the old EditorMapHolder's blinkAction went with it
        controller.editorHighlight = []
        controller.scene.resetTiles(); controller.scene.scrollToMiddle(); controller.refresh()
    }

    /// Unciv MapEditorOptionsTab.canChangeWorldWrap: hexagonal maps can never flip it, a too small map neither,
    /// and turning it on needs an even width (our maps keep the width they were built with, so we only allow that).
    private var canChangeWorldWrap: Bool {
        let map = controller.state.map
        if map.hexRadius != nil { return false }
        if map.width < MapSizePreset.Tiny.width || map.height < MapSizePreset.Tiny.height { return false }
        // A grid laid out from Unciv positions whose column shift needed an extra, empty column 0 cannot close the seam
        if !map.wrapX && (0..<map.height).allSatisfy({ map.missing.contains($0 * map.width) }) { return false }
        return map.wrapX || map.width % 2 == 0
    }
    /// Unciv MapEditorScreen.setWorldWrap: the map holder is rebuilt around the new geometry.
    private func setWorldWrap(_ value: Bool) {
        guard canChangeWorldWrap, value != controller.state.map.wrapX else { return }
        if value && overlayImage != nil {
            // "An overlay image is incompatible with world wrap and was deactivated." (4 s)
            overlayImage = nil; overlayName = nil
            controller.scene.setEditorOverlay(nil, alpha: CGFloat(overlayAlpha))
            toast(L("An overlay image is incompatible with world wrap and was deactivated."), time: 4000)
        }
        controller.state.map.wrapX = value
        HexCoord.wrapWidth = value ? controller.state.map.width : nil
        edited = true
        modsTabNeedsRefresh = true   // recreateMapHolder -> newMapHolder
        editTabsNeedRefresh = true   // Unciv newMapHolder: the Edit tab's next activation resets its brush to None
        dropBlink()   // the old EditorMapHolder's blinkAction went with it
        controller.editorHighlight = []   // the new holder's tile groups carry no highlight
        controller.scene.resetTiles(); controller.scene.scrollToMiddle(); controller.refresh()   // newMapHolder: the middle of the map
    }

    /// Unciv allowedNations asks `hasUnique(UniqueType.ExcludedFromMapEditor)` with no state - GameContext.EmptyState
    /// (MapEditorEditSubTabs.kt:316-317, IHasUniques.kt:65-66): Unique.conditionalsApply passes a `<for [] turns>` unique and
    /// "other" modifiers (Unique.kt:89-98, Conditionals.kt:34-35); a conditional that reads a civ, a city or the game is false
    /// without one (checkOnCiv / checkOnCity / checkOnGameInfo), so such a unique leaves the nation in the list.
    private static func excludedInEmptyState(_ uniques: [String]) -> Bool {
        uniques.map(Unique.init).contains { u in
            u.pattern == excludedFromEditor && (u.conditionals.contains { $0.pattern == "for [] turns" }
                || u.conditionals.allSatisfy { GameState.otherModifierPatterns.contains($0.pattern) })
        }
    }
    /// Unciv MapEditorEditStartsTab.allowedNations: ruleset.nations in file order (Spectator first in the base rulesets)
    /// without those excluded from the editor (Barbarians)
    private var editorNationsInRulesetOrder: [String] {
        let rs = Ruleset.shared
        return rs.nationOrder.filter { n in rs.nations[n].map { !MapEditorView.excludedInEmptyState($0.uniques) } ?? false }
    }
    /// Unciv MapEditorEditStartsTab.getNations: `compareBy { !it.isSpectator }.thenBy { it.isCityState }.thenBy(collator)
    /// { it.name.tr(hideIcons = true) }` - the Spectator ("Any Civ", our "") first, city-states last, by translated name
    private var editorNations: [String] {
        let rs = Ruleset.shared
        return editorNationsInRulesetOrder.sorted { a, b in
            let sa = a == "Spectator", sb = b == "Spectator"
            if sa != sb { return sa }
            let ca = rs.nations[a]?.isCityState ?? false, cb = rs.nations[b]?.isCityState ?? false
            if ca != cb { return !ca }
            return LocaleCode.compare(L(a), L(b)) == .orderedAscending
        }.map { $0 == "Spectator" ? "" : $0 }
    }

    /// Unciv BaseScreen.openCivilopedia(link) on the editor's ruleset (getCivilopediaRuleset() = editorScreen.ruleset)
    private func openCivilopedia(_ link: String) {
        controller.civilopediaEntry = link.isEmpty ? nil : link
        controller.showCivilopedia = true
    }
    /// The pediaLink each setBrush call passes (MapEditorEditSubTabs.kt): the object's own entry, "Terrain/River" for every
    /// river brush, the nation's for a starting location; the erasers and "Any Civ" have none (linkCivilopedia skips "")
    private var brushPediaLink: String {
        guard let brush = shownBrush else { return "" }
        switch brush {
        case .terrain(let n), .feature(let n), .wonder(let n): return "Terrain/\(n)"
        case .resource(let n): return "Resource/\(n)"
        case .improvement(let n): return "Improvement/\(n)"
        case .start(let n): return n.isEmpty ? "" : "Nation/\(n)"
        case .riverEdge, .removeRivers, .spawnRiver: return "Terrain/River"
        case .clearFeatures, .clearResource, .removeImprovement, .removeStarts: return ""
        }
    }
    private func openBrushCivilopedia() { let link = brushPediaLink; if !link.isEmpty { openCivilopedia(link) } }

    // MARK: painting
    private var brushName: String { shownBrush.map(MapEditorView.brushName) ?? "" }   // Unciv: empty until a brush is picked
    static func brushName(_ brush: EditorBrush) -> String {
        switch brush {
        case .terrain(let n), .feature(let n), .resource(let n), .wonder(let n), .improvement(let n): return L(n)
        case .clearFeatures: return L("Remove features"); case .clearResource: return L("Remove resource")
        case .removeImprovement: return L("Remove improvement")
        case .start(let n): return n.isEmpty ? L("Any Civ") : L(n)
        // MapEditorEditStartsTab.addNations: the line reads "Remove starting locations", its setBrush names the brush "Remove"
        case .removeStarts: return L("Remove")
        case .riverEdge(let d): return d == HexCoord.dirSW ? L("Bottom left river") : (d == HexCoord.dirS ? L("Bottom river") : L("Bottom right river"))
        case .removeRivers: return L("Remove rivers")
        case .spawnRiver: return L("Spawn river from/to")
        }
    }

    /// Unciv MapEditorScreen.tileClickHandler: only the View tab (tile info) and the Edit tab (the brush) install one;
    /// on every other tab a tap on the map does nothing.
    private func paint(_ hex: HexCoord) {
        guard tab == "Edit" || tab == "View" else { return }
        // MapEditorViewTab.tileClickHandler: ends in hideSelection() and the tapped tile's highlight
        // (hideSelection, then highlightTile(tile, Color.CORAL), MapEditorViewTab.kt:236-237)
        if tab == "View" { controller.infoTile = hex; controller.editorHighlight = [.init(coord: hex, color: GameController.EditorHighlight.coral)]; controller.refresh(full: false); return }
        // Unciv MapEditorEditTab.tileClickHandler: `brushHandlerType == BrushHandlerType.None -> return`
        guard let brush else { return }
        controller.editorHighlight = []   // tileClickHandler: editorScreen.hideSelection()
        // Unciv MapEditorEditTab: BrushHandlerType.RiverFromTo takes two tiles and ignores the brush size
        if brush == .spawnRiver { selectRiverFromOrTo(hex); controller.refresh(); return }
        paintTilesWithBrush(hex, brush)
        controller.refresh()
    }

    /// Unciv EditorMapHolder's drag paint: `editorScreen.tabs.edit.paintTilesWithBrush(tile)` straight, whichever tab is
    /// showing - with no brush (None) or the river spawner (RiverFromTo) paintTilesWithBrush does nothing.
    private func dragPaint(_ hex: HexCoord) {
        // the drag listener: editorScreen!!.hideSelection() before each paint, whatever the brush - a painting drag with
        // no brush or the river spawner clears the View tab's CORAL or a river's BLUE ends too (EditorMapHolder.kt:215-221)
        if !controller.editorHighlight.isEmpty { controller.editorHighlight = []; controller.refresh(full: false) }
        guard let brush, brush != .spawnRiver else { return }
        paintTilesWithBrush(hex, brush)
        controller.refresh()
    }

    /// Unciv MapEditorEditTab.paintTilesWithBrush: the tiles within the brush radius, or everything a flood fill of
    /// similar-enough tiles reaches; Direct and River brushes paint as they are, Tile and Road brushes through paintTile.
    private func paintTilesWithBrush(_ hex: HexCoord, _ brush: EditorBrush) {
        let tiles = brushSize == 6 ? floodFill(from: hex) : controller.state.map.tilesWithin(hex, radius: brushSize - 1)
        for tileToPaint in tiles {
            if brush.isDirect { directPaintTile(tileToPaint, brush) } else { paintTile(tileToPaint, brush) }
        }
        // No highlight stays: directPaintTile and a kept paintTile end in editorScreen.highlightTile(tile) (WHITE), but
        // paintTilesWithBrush then runs editorScreen.updateTile over every painted tile and its neighbours, and
        // TileGroup.update starts with layerOverlay.hideHighlight() - the WHITE never reaches the screen
        // (MapEditorEditTab.kt:266-276, 302-305; MapEditorScreen.kt:320-322; TileGroup.kt:101-112).
        for c in tiles { refreshRiverAdjacency(around: c) }   // adjacent tiles could have changed as well, due to rivers
    }

    /// Unciv `BFS(tile) { it.isSimilarEnough(tile) }.stepToEnd()`, then `getReachedTiles().toSet()`: breadth first over
    /// Tile.neighbors, the reached tiles walked as their HashMap keeps them (JavaHash1Set over the reaching order).
    private func floodFill(from hex: HexCoord) -> [HexCoord] {
        let map = controller.state.map
        guard let origin = map[hex] else { return [] }
        var reached: Set<HexCoord> = [hex]
        var reachedInOrder = [hex]
        var tilesToCheck = [hex], head = 0
        while head < tilesToCheck.count {
            let current = tilesToCheck[head]; head += 1
            for neighbor in map.neighbors(of: current) where !reached.contains(neighbor) {   // Tile.neighbors order
                guard let t = map[neighbor], similarEnough(t, origin) else { continue }
                reached.insert(neighbor); reachedInOrder.append(neighbor); tilesToCheck.append(neighbor)
            }
        }
        return JavaHash1Set.iterationOrder(reachedInOrder)
    }

    /// Unciv MapEditorEditTab.isSimilarEnough under the chosen TileMatchFuzziness. Kotlin binds `&&` before `||`, so a
    /// different road status tells two tiles apart at every level; a natural wonder always has to match.
    private func similarEnough(_ a: Tile, _ b: Tile) -> Bool {
        let level = MapEditorView.tileMatchFuzziness.firstIndex(of: editTileMatchFuzziness) ?? 0
        func roadStatus(_ t: Tile) -> Int { t.railroad ? 2 : t.roads ? 1 : 0 }
        if (level <= 0 && a.improvement != b.improvement) || roadStatus(a) != roadStatus(b) { return false }
        if level <= 1 && a.resource != b.resource { return false }
        if level <= 2 && Set(a.features) != Set(b.features) { return false }
        if level <= 3 && a.baseTerrain != b.baseTerrain { return false }
        if level <= 4 && a.isLand != b.isLand { return false }
        return a.naturalWonder == b.naturalWonder
    }
    /// Unciv MapEditorOptionsTab.TileMatchFuzziness labels, CompleteMatch first.
    static let tileMatchFuzziness = ["Complete match", "Except improvements", "Base and terrain features", "Base terrain only", "Land or water only"]

    /// Unciv MapEditorEditTab.directPaintTile: starting locations and rivers - no temporary tile, no validation.
    private func directPaintTile(_ hex: HexCoord, _ brush: EditorBrush) {
        guard var t = controller.state.map[hex] else { return }
        switch brush {
        case .start(let nation):
            // Unciv MapEditorEditStartsTab: the brush toggles this nation's location, so a tile can hold several
            // nations and a nation several tiles, with the Usage its click captured (pickStartingLocationBrush)
            let usage = startBrushUsage
            if let i = starts.firstIndex(where: { $0.position == hex && $0.nation == nation }) { starts.remove(at: i) }
            else { starts.append(StartingLocation(position: hex, nation: nation, usage: usage)) }
        case .removeStarts:
            starts.removeAll { $0.position == hex }   // Unciv TileMap.removeStartingLocations(position)
        case .riverEdge(let d):
            // Unciv MapEditorEditRiversTab: each brush toggles exactly the one edge the tile owns
            if t.riverEdges.contains(d) { t.riverEdges.remove(d) } else { t.riverEdges.insert(d) }
            controller.state.map[hex] = t
        case .removeRivers:
            // Unciv: the user expects all six edges around the tile to be cleared, three of which neighbours own
            t.riverEdges = []
            controller.state.map[hex] = t
            for d in [HexCoord.dirN, HexCoord.dirNE, HexCoord.dirNW] { controller.state.map.setRiver(hex, dir: d, false) }
        default: return
        }
        edited = true   // Unciv MapEditorScreen.isDirty
    }

    /// Unciv MapEditorEditTab.paintTile: "Try - matches - leave or revert". The brush runs on a copy and on the tile,
    /// the tile is normalized to the ruleset, and when that changed it away from the painted copy (under the chosen
    /// fuzziness) the tile gets its old fields back.
    @discardableResult
    private func paintTile(_ hex: HexCoord, _ brush: EditorBrush) -> Bool {
        guard let savedTile = controller.state.map[hex] else { return false }
        var paintedTile = savedTile
        applyBrush(brush, to: &paintedTile)
        setTerrainTransients(&paintedTile)

        var tile = savedTile
        applyBrush(brush, to: &tile)
        setTerrainTransients(&tile)
        controller.state.map[hex] = tile
        controller.state.normalizeTileToRuleset(hex)   // TileNormalizer.normalizeToRuleset(tile, ruleset)
        guard let normalized = controller.state.map[hex] else { return false }
        if !similarEnough(paintedTile, normalized) {
            // Unciv Tile.applyFrom(savedTile): terrain, features, resource (not its amount), improvement, wonder, road, rivers
            var reverted = normalized
            reverted.baseTerrain = savedTile.baseTerrain
            reverted.features = savedTile.features
            reverted.resource = savedTile.resource
            reverted.improvement = savedTile.improvement
            reverted.naturalWonder = savedTile.naturalWonder
            reverted.roads = savedTile.roads; reverted.railroad = savedTile.railroad
            reverted.riverEdges = savedTile.riverEdges
            setTerrainTransients(&reverted)
            controller.state.map[hex] = reverted
            return false
        }
        edited = true   // Unciv MapEditorScreen.isDirty
        return true
    }

    /// The brush actions of Unciv's MapEditorEdit*Tab, applied to one tile "without validation or transient updates".
    private func applyBrush(_ brush: EditorBrush, to t: inout Tile) {
        let rs = Ruleset.shared
        switch brush {
        case .terrain(let n):
            t.baseTerrain = n; t.naturalWonder = nil
        case .feature(let f):
            if !t.features.contains(f) { t.features.append(f) }   // tile.addTerrainFeature(it) only if missing
        case .clearFeatures:
            t.features = []   // tile.removeTerrainFeatures()
        case .wonder(let w):
            // "Normally the caller would ensure compliance, but here we make an exception - place it no matter what"
            if let into = rs.terrains[w]?.turnsInto { t.baseTerrain = into }
            t.features = []
            t.naturalWonder = w
        case .resource(let r):
            guard let resource = rs.resources[r] else { return }
            if t.resource == r && resource.resourceType == "Strategic" { t.resourceAmount = min(t.resourceAmount + 1, 42) }
            else { setTileResource(&t, resource) }
        case .clearResource:
            t.resource = nil; t.resourceAmount = 0
        case .improvement(let i) where i == "Road" || i == "Railroad":
            // BrushHandlerType.Road: `setRoadStatus(if (tile.roadStatus == road) RoadStatus.None else road, null)`
            let road = i == "Railroad" ? 2 : 1
            let current = t.railroad ? 2 : t.roads ? 1 : 0
            let newStatus = current == road ? 0 : road
            t.roads = newStatus >= 1; t.railroad = newStatus >= 2; t.roadPillaged = false
        case .improvement(let i):
            // tile.setImprovement(it) without a civ (TileImprovementFunctions.setImprovement's plain branch)
            guard let improvement = rs.improvements[i] else { t.pillaged = false; t.improvement = nil; return }
            t.pillaged = false; t.improvement = improvement.name
            // "relevant when the improvement was created instantly - such as Great Improvement"
            GameState.setImprovementQueue(&t, controller.state.improvementQueue(t).filter { !(rs.improvements[$0.improvement]?.isRoad ?? false) })
            if improvement.uniques.hasUnique("Removes removable features when built") {
                // Remove terrainFeatures that a Worker can remove and that aren't explicitly allowed under the improvement
                t.features = t.features.filter { f in
                    guard let feature = rs.terrains[f] else { return true }
                    return !(rs.improvements["Remove " + f] != nil && !improvement.isAllowedOnFeature(feature))
                }
            }
        case .removeImprovement:
            t.pillaged = false; t.improvement = nil                         // tile.removeImprovement()
            t.roads = false; t.railroad = false; t.roadPillaged = false     // tile.removeRoad()
        case .start, .removeStarts, .riverEdge, .removeRivers, .spawnRiver:
            break   // Direct / River / RiverFromTo brushes never come here
        }
    }

    /// Unciv Tile.setTerrainTransients as the brush meets it: a strategic resource without an amount ("Resource amounts
    /// missing - Old save or bad mapgen?") is taken for a small deposit - setTileResource(majorDeposit = false).
    private func setTerrainTransients(_ t: inout Tile) {
        guard let r = t.resource.flatMap({ Ruleset.shared.resources[$0] }), r.resourceType == "Strategic", t.resourceAmount == 0 else { return }
        t.resourceAmount = Tile.depositAmount(r, on: t, major: false, setting: mapParameters?.mapResources ?? "Default")
    }

    /// Unciv Tile.setTileResource(newResource, rng = editTab.randomness.RNG): a strategic deposit takes the "Deposits in
    /// [] tiles always provide [] resources" amount, else one draw picks a major or minor deposit by the map's
    /// MapParameters.mapResources (Tile.kt:925-950); any other resource carries no amount.
    private func setTileResource(_ t: inout Tile, _ resource: ResourceDef) {
        t.resource = resource.name
        guard resource.resourceType == "Strategic" else { t.resourceAmount = 0; return }
        let tile = t
        if let u = resource.uniqueObjects.first(where: { $0.pattern == "Deposits in [] tiles always provide [] resources" && tile.matchesTerrainFilterForDeposits($0.param(0)) }) {
            t.resourceAmount = u.int(1)
            return
        }
        let major = randomness.nextDouble() < tile.approximateMajorDepositDistribution(Ruleset.shared)
        t.resourceAmount = Tile.depositAmount(resource, on: tile, major: major, setting: mapParameters?.mapResources ?? "Default")
    }

    /// A river lives on an edge two tiles share, so the precomputed flag is redone around every edit.
    private func refreshRiverAdjacency(around hex: HexCoord) { MapEditorView.refreshRiverAdjacency(controller.state, around: hex) }
    /// The same on any game (ScenarioSelfTests.riverAdjacency runs it on a copy).
    nonisolated static func refreshRiverAdjacency(_ state: GameState, around hex: HexCoord) {
        for c in [hex] + state.map.neighbors(of: hex) {
            // read before the write: `state.map[c]?.x = ...` holds state.map for its write while the right side runs, and
            // hasRiver reading state.map in there trips Swift's exclusivity check
            let adjacent = (0..<6).contains { d in state.map.hasRiver(between: c, c.neighbor(d)) }
            state.map[c]?.riverAdjacent = adjacent
        }
    }

    /// Unciv MapEditorEditTab.selectRiverFromOrTo: land means the river's start - painted at once when a target is
    /// already chosen, otherwise the closest water is proposed as the target; water means the target - painted at once
    /// when a start is chosen. The tapped tile, and a proposed target, are highlighted Color.BLUE.
    private func selectRiverFromOrTo(_ hex: HexCoord) {
        guard let tile = controller.state.map[hex] else { return }
        var tilesToHighlight = [hex]
        if tile.isLand {
            riverFrom = hex
            if riverTo != nil { return paintRiverFromTo() }
            // RiverGenerator(editorScreen.tileMap, randomness, ruleset).getClosestWaterTile(tile) - the editor's own RNG
            var gen = MapGenerator(seed: 42)
            gen.rng = randomness
            riverTo = gen.closestWater(controller.state.map, from: hex)
            randomness = gen.rng
            if let to = riverTo, to != hex { tilesToHighlight.append(to) }   // `tilesToHighlight += riverEndTile!!` (a set)
        } else {
            riverTo = hex
            if riverFrom != nil { return paintRiverFromTo() }
        }
        for t in tilesToHighlight { controller.editorHighlight.append(.init(coord: t, color: GameController.EditorHighlight.blue)) }
    }
    /// Unciv MapEditorEditTab.paintRiverFromTo: the editor's RNG is reseeded with the map seed, the river is spawned,
    /// and the tiles it touched convert as "Becomes [] when adjacent to [River]" asks (MapGenerator.convertTerrains).
    private func paintRiverFromTo() {
        guard let from = riverFrom, let to = riverTo else { return }
        randomness = SeededRandom(kotlinSeedLong: Int64(bitPattern: genSeedValue))   // randomness.seedRNG(newMapParameters.seed)
        var gen = MapGenerator(seed: 42)
        gen.rng = randomness
        var resultingTiles: [HexCoord] = []
        gen.spawnRiver(&controller.state.map, from: from, to: to, resultingTiles: &resultingTiles)
        gen.convertTerrains(&controller.state.map, tiles: resultingTiles)
        randomness = gen.rng
        riverFrom = nil; riverTo = nil
        edited = true
        // `for (tile in resultingTiles) editorScreen.updateAndHighlight(tile, Color.SKY)` - a set: each tile once
        var seen = Set<HexCoord>()
        for t in resultingTiles where seen.insert(t).inserted { controller.editorHighlight.append(.init(coord: t, color: GameController.EditorHighlight.sky)) }
        for i in controller.state.map.tiles.indices {
            let c = controller.state.map.tiles[i].coord
            controller.state.map.tiles[i].riverAdjacent = (0..<6).contains { d in controller.state.map.hasRiver(between: c, c.neighbor(d)) }
        }
        controller.scene.resetTiles(); controller.refresh()
    }
}

/// A row of selectable option buttons (used where Unciv would show a select box).
struct FlowButtons: View {
    let options: [String]
    let selected: String
    let onPick: (String) -> Void
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) { ForEach(options, id: \.self) { o in Button(L(o)) { onPick(o) }.buttonStyle(ThemedButtonStyle(filled: selected == o, compact: true)) } }
        }
    }
}

/// The icon a FormattedLine draws for a "Category/Name" link (CivilopediaCategories.getImage): a terrain's tile, a
/// resource's or improvement's icon, a nation's portrait; with `crossed`, ImageGetter.getCrossedImage - the red cross
/// (getRedCross(size * 0.7, alpha 0.7)) over it. Nothing when the category has no image for the name.
struct RulesetLinkIcon: View {
    let link: String
    let size: CGFloat
    var crossed = false
    var body: some View {
        let parts = link.split(separator: "/", maxSplits: 1).map(String.init)
        ZStack {
            if parts.count == 2 {
                switch parts[0] {
                case "Nation": NationBadge(nation: Ruleset.shared.nations[parts[1]], size: size)
                case "Terrain": image(parts[1], "Tiles")
                case "Resource": image(parts[1], "ResourceIcons")
                case "Improvement": image(parts[1], "ImprovementIcons")
                default: EmptyView()
                }
            }
            if crossed { RedCross(size: size * 0.7) }
        }
        .frame(width: size, height: size)
    }
    @ViewBuilder private func image(_ name: String, _ folder: String) -> some View {
        if let img = (folder == "Tiles" ? MapPicture.terrain(name) : nil) ?? Art.shared.image(name, folder: folder) { Image(uiImage: img).resizable().interpolation(.medium).scaledToFit() }
    }
}

/// ImageGetter.getRedCross: a red X at 70% opacity
struct RedCross: View {
    let size: CGFloat
    var body: some View {
        Canvas { ctx, s in
            var p = Path()
            let inset = s.width * 0.12
            p.move(to: CGPoint(x: inset, y: inset)); p.addLine(to: CGPoint(x: s.width - inset, y: s.height - inset))
            p.move(to: CGPoint(x: s.width - inset, y: inset)); p.addLine(to: CGPoint(x: inset, y: s.height - inset))
            ctx.stroke(p, with: .color(Color.red.opacity(0.7)), style: StrokeStyle(lineWidth: max(2, s.width * 0.14), lineCap: .round))
        }
        .frame(width: size, height: size)
    }
}

/// MapEditorEditRiversTab.getTileGroupWithRivers: a lone tile of the river page's terrain with the chosen edges' river
/// images (bottom left, bottom, bottom right); `crossed` is getRemoveRiverIcon's getCrossedImage
struct RiverTileIcon: View {
    let edges: [Int]
    let terrain: Terrain?
    let size: CGFloat
    var crossed = false
    var body: some View {
        ZStack {
            if let t = terrain, let img = MapPicture.terrain(t.name, rivers: edges.sorted()) { Image(uiImage: img).resizable().interpolation(.medium).scaledToFit() }
            else {
                if let t = terrain, let img = Art.shared.image(t.name, folder: "Tiles") { Image(uiImage: img).resizable().interpolation(.medium).scaledToFit() }
                ForEach(edges, id: \.self) { d in
                    let edge = d == HexCoord.dirS ? "Bottom" : d == HexCoord.dirSE ? "BottomRight" : "BottomLeft"
                    if let img = Art.shared.image("River-" + edge, folder: "Tiles") { Image(uiImage: img).resizable().interpolation(.medium).scaledToFit() }
                }
            }
            if crossed { RedCross(size: size * 0.7) }
        }
        .frame(width: size, height: size)
    }
}

/// libGDX JsonReader as Unciv reads pasted map parameters: JSON, plus libGDX's minimal JSON (OutputType.minimal) -
/// unquoted names and string values, `//` and `/* */` comments, optional commas. Measured on gdx 1.14.2: an unquoted
/// value runs to `,` `}` `]` or the line's end (a `:` stays in it, a comment ends it) with its outer spaces trimmed,
/// "true" / "false" / "null" are those values and a number-looking one a number ("12abc", "0x10" stay strings), an empty
/// one is "", single quotes are ordinary characters, and anything after the root value fails.
enum LibgdxJson {
    struct Failure: Error {}
    indirect enum Value {
        case string(String), number(String), bool(Bool), null, array([Value]), object([(String, Value)])
        /// JsonValue.asString(): a number or boolean as its text; null fails here (Unciv then trips over the null field)
        func asString() throws -> String {
            switch self {
            case .string(let s), .number(let s): return s
            case .bool(let b): return b ? "true" : "false"
            default: throw Failure()
            }
        }
        /// libGDX Json reading a Boolean field: `Boolean.valueOf(asString())` - "true" in any case, a number is false
        func asBoolean() -> Bool { ((try? asString()) ?? "").lowercased() == "true" }
        /// An Int/Long field: a number truncated ("1.9" is 1), a string parsed as Integer/Long (a fraction fails), a
        /// boolean fails
        func asLong(bits: Int) throws -> Int64 {
            switch self {
            case .number(let s):
                if let v = Int64(s) { return bits == 32 ? Int64(Int32(truncatingIfNeeded: v)) : v }
                guard let d = Double(s), d.isFinite else { throw Failure() }
                return bits == 32 ? Int64(Int32(clamping: Int64(max(min(d, 9.2e18), -9.2e18)))) : Int64(max(min(d, 9.2e18), -9.2e18))
            case .string(let s):
                guard let v = bits == 32 ? Int32(s).map(Int64.init) : Int64(s) else { throw Failure() }
                return v
            default: throw Failure()
            }
        }
        /// A Float field: a number, or a string Float.parseFloat reads
        func asFloat() throws -> Float {
            switch self {
            case .number(let s), .string(let s):
                guard let v = Float(s.trimmingCharacters(in: .whitespaces)) else { throw Failure() }
                return v
            default: throw Failure()
            }
        }
    }

    static func parse(_ text: String) -> Value? {
        var p = Parser(chars: Array(text))
        guard let v = try? p.value() else { return nil }
        guard (try? p.skipSpace()) != nil, p.i == p.chars.count else { return nil }
        return v
    }

    private struct Parser {
        let chars: [Character]
        var i = 0
        var peek: Character? { i < chars.count ? chars[i] : nil }
        func at(_ k: Int) -> Character? { i + k < chars.count ? chars[i + k] : nil }
        mutating func skipSpace() throws {
            while let c = peek {
                if c == " " || c == "\t" || c == "\n" || c == "\r" || c == "\r\n" { i += 1; continue }
                if c == "/" && at(1) == "/" { while let d = peek, d != "\n", d != "\r", d != "\r\n" { i += 1 }; continue }
                if c == "/" && at(1) == "*" {
                    i += 2
                    while peek != nil && !(peek == "*" && at(1) == "/") { i += 1 }
                    guard peek != nil else { throw Failure() }
                    i += 2; continue
                }
                if c == "/" { throw Failure() }
                return
            }
        }
        mutating func value() throws -> Value {
            try skipSpace()
            switch peek {
            case "{": return try object()
            case "[": return try array()
            case "\"": return .string(try quoted())
            case nil: throw Failure()
            default: return classify(unquoted(stopAtColon: false))
            }
        }
        mutating func object() throws -> Value {
            i += 1
            var out: [(String, Value)] = []
            while true {
                try skipSpace()
                guard let c = peek else { throw Failure() }
                if c == "}" { i += 1; return .object(out) }
                let name = c == "\"" ? try quoted() : unquoted(stopAtColon: true)
                try skipSpace()
                guard peek == ":" else { throw Failure() }
                i += 1
                out.append((name, try value()))
                try skipSpace()
                if peek == "," { i += 1 }
            }
        }
        mutating func array() throws -> Value {
            i += 1
            var out: [Value] = []
            while true {
                try skipSpace()
                guard let c = peek else { throw Failure() }
                if c == "]" { i += 1; return .array(out) }
                let before = i
                out.append(try value())
                if i == before { throw Failure() }   // a stray "}" in a list
                try skipSpace()
                if peek == "," { i += 1 }
            }
        }
        mutating func quoted() throws -> String {
            i += 1
            var out = ""
            while let c = peek {
                i += 1
                if c == "\"" { return out }
                if c == "\\" {
                    guard let e = peek else { throw Failure() }
                    i += 1
                    switch e {
                    case "n": out.append("\n"); case "t": out.append("\t"); case "r": out.append("\r")
                    case "b": out.append("\u{8}"); case "f": out.append("\u{c}")
                    case "u":
                        guard i + 4 <= chars.count, let code = UInt32(String(chars[i..<i + 4]), radix: 16), let u = Unicode.Scalar(code) else { throw Failure() }
                        out.unicodeScalars.append(u); i += 4
                    default: out.append(e)
                    }
                } else { out.append(c) }
            }
            throw Failure()
        }
        /// An unquoted name (to the `:`) or value (to `,` `}` `]`, the line's end or a comment), outer spaces trimmed
        mutating func unquoted(stopAtColon: Bool) -> String {
            var out = ""
            while let c = peek {
                if c == "," || c == "}" || c == "]" || c == "\n" || c == "\r" || c == "\r\n" || (stopAtColon && c == ":") { break }
                if c == "/" && (at(1) == "/" || at(1) == "*") { break }
                out.append(c); i += 1
            }
            return out.trimmingCharacters(in: .whitespaces)
        }
        func classify(_ s: String) -> Value {
            switch s {
            case "true": return .bool(true)
            case "false": return .bool(false)
            case "null": return .null
            default:
                let isNumber = s.range(of: "^-?[0-9]+(\\.[0-9]+)?([eE][+-]?[0-9]+)?$", options: .regularExpression) != nil
                return isNumber ? .number(s) : .string(s)
            }
        }
    }
}

/// Unciv FileChooser.createLoadDialog: the system's document picker, presented over whatever is on top (a SwiftUI
/// presentation inside the editor's full-screen cover would hang); the picked file is a copy the app may read
final class DocumentPick: NSObject, UIDocumentPickerDelegate {
    private static var current: DocumentPick?
    private let done: (URL?) -> Void
    private init(done: @escaping (URL?) -> Void) { self.done = done }
    static func open(types: [UTType], done: @escaping (URL?) -> Void) {
        let vc = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
        let picker = DocumentPick(done: done)
        current = picker
        vc.delegate = picker
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first, var top = scene.keyWindow?.rootViewController else { done(nil); return }
        while let p = top.presentedViewController { top = p }
        top.present(vc, animated: true)
    }
    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) { done(urls.first); DocumentPick.current = nil }
    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { done(nil); DocumentPick.current = nil }
}
