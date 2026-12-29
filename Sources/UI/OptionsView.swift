// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI
import GameController

/// Unciv OptionsPopup: About, Display, Gameplay, Automation, Language, Sound, Multiplayer, Keys, Advanced, Locate mod errors
/// and Debug, in that order (OptionsPopupPages), opening on Gameplay. Works from the main menu (controller nil) and in-game.
struct OptionsView: View {
    let controller: GameController?
    /// Unciv openOptionsPopup(withDebug): the main menu's Options button, long pressed, adds the Debug tab
    var withDebug = false
    /// Unciv DebugTab.loadAsHotseatFromClipboard's `game.loadGame(loadedGame, callFromLoadScreen = true)`: the screen that
    /// opened the options starts the game. With nil the clipboard's game is still read but not started, and the options
    /// close - only the Mods screen's options pass nil, and they have no Debug page
    var onLoadGame: ((GameState) -> Void)? = nil
    /// Unciv OptionsPopup(screen, selectPage, subSelect): the page it opens on, and for "Locate mod errors" the text its
    /// search field starts with (ModCheckTab.subSelect) - the mod manager's "Check [name]"
    var initialTab: String? = nil
    var modSubSelect: String? = nil
    let onClose: () -> Void
    @State private var tab = "Gameplay"   // Unciv OptionsPopup.defaultPage
    @Environment(\.stageWidth) private var envStageWidth
    /// Unciv OptionsPopup init: `rightWidgetMinWidth = if (stage.width < 600f) 200f else 240f` (OptionsPopup.kt:50), the
    /// least width of a slider or select box at a row's right (OptionsPopupHelpers addSlider / addSelectBox) - stage units,
    /// so the stage width in our points is held against Theme.stage(600) and the widths are Theme.stage's
    private var rightWidgetMinWidth: CGFloat { Theme.stage((envStageWidth > 0 ? envStageWidth : Theme.canvasWidth) < Theme.stage(600) ? 200 : 240) }
    /// Unciv `stage.width` in our points
    private var stageWidthPoints: CGFloat { envStageWidth > 0 ? envStageWidth : Theme.canvasWidth }
    @State private var tick = 0
    @State private var keysTutorialOpen = false   // the Keys tab's "Please see the Tutorial." Civilopedia, over the options
    /// Unciv addTurnCheckerOptions reopens the options on the checkbox (reopenOptions) to show or hide the delay
    @State private var turnCheckerShown = TurnChecker.enabled
    /// Unciv OptionsPopupPages.visible: Keys only with a hardware keyboard (GUI.keyboardAvailable), "Locate mod errors" only
    /// once a mod is installed (RulesetCache.size > BaseRuleset.entries.size), Debug only for openOptionsPopup(withDebug).
    /// Unciv OptionsPopupPages.iconPath: each page's icon beside its caption in the TabbedPager header (About's Unciv
    /// logo and Language's flag have no image here)
    static let pageIcons: [String: (String, String)] = [
        "Display": ("PromotionIcons", "Scouting"), "Gameplay": ("OtherIcons", "Options"), "Automation": ("OtherIcons", "NationSwap"),
        "Sound": ("OtherIcons", "Speaker"), "Multiplayer": ("OtherIcons", "Multiplayer"), "Keys": ("OtherIcons", "Keyboard"),
        "Advanced": ("OtherIcons", "Settings"), "Locate mod errors": ("OtherIcons", "Mods"), "Debug": ("OtherIcons", "SecretOptions"),
    ]
    static let pageSymbols: [String: String] = ["About": "info.circle", "Language": "globe"]
    /// Language's flag (Unciv FlagIcons/<language>): the flag emoji of a country the language is spoken in - nil for
    /// the languages with no country's flag (Catalan, Esperanto, Galician, Navajo, Rusyn, Toki Pona), which keep the globe
    static let languageRegions: [String: String] = [
        "Afrikaans": "ZA", "Bangla": "BD", "Belarusian": "BY", "Bosnian": "BA", "Brazilian_Portuguese": "BR", "Bulgarian": "BG",
        "Croatian": "HR", "Czech": "CZ", "Dutch": "NL", "English": "GB", "Filipino": "PH", "Finnish": "FI", "French": "FR",
        "German": "DE", "Greek": "GR", "Hindi": "IN", "Hungarian": "HU", "Indonesian": "ID", "Italian": "IT", "Japanese": "JP",
        "Korean": "KR", "Latin": "VA", "Lithuanian": "LT", "Malay": "MY", "Maltese": "MT", "Norwegian": "NO",
        "Persian_(Pinglish-DIN)": "IR", "Persian_(Pinglish-UN)": "IR", "Polish": "PL", "Portuguese": "PT", "Romanian": "RO",
        "Russian": "RU", "Simplified_Chinese": "CN", "Spanish": "ES", "Swedish": "SE", "Thai": "TH", "Traditional_Chinese": "TW",
        "Turkish": "TR", "Ukrainian": "UA", "Vietnamese": "VN", "Zulu": "ZA",
    ]
    static func flagEmoji(_ language: String) -> String? {
        guard let region = languageRegions[language] else { return nil }
        var s = ""
        for u in region.unicodeScalars { if let f = Unicode.Scalar(0x1F1E6 + u.value - 65) { s.unicodeScalars.append(f) } }
        return s
    }
    private var tabs: [String] {
        ["About", "Display", "Gameplay", "Automation", "Language", "Sound", "Multiplayer"]
        + (GCKeyboard.coalesced != nil ? ["Keys"] : [])
        + ["Advanced"]
        + (Ruleset.availableMods().isEmpty ? [] : ["Locate mod errors"])
        + (withDebug ? ["Debug"] : [])
    }

    /// Unciv Popup / ConfirmPopup raised from an options page: a message with "Close", or a question with "Cancel" and a confirm button.
    private struct PagePopup {
        var text: String
        var color: Color = Theme.cream
        var confirm: String? = nil
        var action: (() -> Void)? = nil
        /// false: a bare `Popup` with a label and no close button (MultiplayerTab's "Awaiting response...", :136-139, :263-266) -
        /// nothing closes it, a tap behind neither (Popup.clickBehindToClose is only set by addCloseButton, Popup.kt:353-360),
        /// until `reuseWith(text, true)` puts the answer and a close button in it
        var closable = true
        /// the text is translated already (L(_:verbatim:), an error's own message): shown as it is, not through L() again,
        /// whose digit runs would be written again ("18300" read "18,300")
        var translated = false
    }
    @State private var popup: PagePopup? = nil
    @State private var openSelect: String? = nil   // the select box whose list is open

    // Display
    @State private var tutorialsReset = false
    // Sound
    @State private var soundVolume = Double(Audio.shared.soundEffectsVolume)
    @State private var cityVolume = Double(Audio.shared.citySoundsVolume)
    @State private var musicVolume = Double(MusicController.shared.musicVolume)
    @State private var musicPausePos = OptionsView.lengthToPos(Double(MusicController.shared.pauseBetweenTracks))
    @State private var currentTrack = MusicController.shared.currentTrack
    // Multiplayer
    @State private var serverText = Multiplayer.serverURL
    @State private var serverValid: Bool? = nil
    /// the address field's red label, translated already
    @State private var serverError: String? = nil
    @State private var password = Multiplayer.password
    @State private var authStatus = "Set a password to secure your userId"
    /// Unciv MultiplayerTab reads `mpServer.getFeatureSet().authVersion` once, when the tab is laid out
    @State private var authVersion = 0
    /// Unciv AuthPopup opened over the tab, with what its answer does
    @State private var authRetry: ((Bool) -> Void)? = nil
    // Keys
    @State private var rebinding: String? = nil   // Unciv KeyCapturingButton: the binding waiting for a key
    /// Unciv KeyBindingsTab.onKeyHit: markConflict is worked out only once a key was hit or reset on the page - it opens
    /// with every button in its default or normal style (KeyBindingsTab.kt:85-110, KeyCapturingButton.kt:99-114)
    @State private var keyHit = false
    @State private var openKeyGroups: Set<String> = OptionsView.keyGroupsOpen
    nonisolated(unsafe) private static var keyGroupsOpen: Set<String> = []   // Unciv ExpanderTab persistenceID
    // Advanced
    @State private var autosaveText = "\(UserSettings.maxAutosavesStored)"
    @State private var testAreaText = "Test area"
    @State private var testAreaToken = UUID()
    /// The test area's long press has fired, so its lift is no tap (uncivLongPress)
    @State private var testAreaLongPressFired = false
    @State private var idSetLabel: (text: String, ok: Bool)? = nil
    // Locate mod errors
    /// nil errors: ModCheckTab.addDisabledPlaceholder - the mod was not checked
    @State private var modResults: [(mod: String, errors: [RulesetError]?)] = []
    @State private var modCheckBase = OptionsView.modCheckDynamicBase
    @State private var modSearch = ""
    @State private var modChecking = false
    @State private var modCheckJob: ModCheckJob? = nil
    @State private var openMods: Set<String> = []
    /// UniqueAutoUpdater's replacements per checked mod (empty: no "Autoupdate mod uniques" button)
    @State private var modReplaceable: [String: [String: String]] = [:]
    /// Unciv ModCheckTab's ToastPopup ("Uniques updated!")
    @State private var modToast: String? = nil
    /// Unciv ModCheckTab: RulesetCache.loadRulesets' error lines, a table above the results
    @State private var modLoadErrors: [String] = []
    /// The base each checked mod was checked on (baseForThisMod) - what its "Open unique builder" builds the ruleset from
    @State private var modCheckedBase: [String: String] = [:]
    /// Unciv ModCheckTab.openUniqueBuilder: the UniqueBuilderScreen pushed over the options, on that check's ruleset
    @State private var uniqueBuilderRuleset: Ruleset? = nil
    // Debug
    /// Unciv `UncivTextField.Numeric("Turn", DebugUtils.SIMULATE_UNTIL_TURN, integerOnly = true)`
    @State private var simulateTurn = "\(debugSimulateUntilTurn)"
    @State private var simulateInvalid = false
    /// StoreShots `--options-scroll`: the view the page scrolls to
    @State private var shotScroll: String? = nil
    /// Unciv AdvancedTab.addUpdateModCategories: the button's text once pressed ("Working...", then the result)

    var body: some View {
        // Unciv OptionsPopup has no title: the TabbedPager's header row is the page buttons (their icons, headerFontSize 21)
        // with the close button decorated at its right (OptionsPopup.kt:55-71)
        ThemedSheet("", scrollTarget: $shotScroll, onClose: onClose) {
            let _ = tick
            // Unciv 4X's minimal look (20 Oct): the settings pages in one centred column at most 640 wide, so a label and
            // its control stay near each other on a wide screen; the language grid, the keys and the mod check keep the width
            let narrow = !["Language", "Keys", "Locate mod errors"].contains(tab)
            Group {
                switch tab {
                case "Display": display
                case "Gameplay": gameplay
                case "Automation": automation
                case "Sound": sound
                case "Multiplayer": multiplayer
                case "Advanced": advanced
                case "Language": language
                case "Keys": keys
                case "Locate mod errors": modErrors
                case "Debug": debug
                default: about
                }
            }
            .frame(maxWidth: narrow ? 640 : .infinity)
            .frame(maxWidth: .infinity)
        }
        .header(
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) { ForEach(tabs, id: \.self) { t in
                    // the store build's Multiplayer and mod pages are not open yet: faded with the "Soon" badge beside them
                    if StoreBuild.onlineAndModsComingSoon && (t == "Multiplayer" || t == "Locate mod errors") {
                        HStack(spacing: 4) { Button(L(t)) {}.buttonStyle(ThemedButtonStyle(compact: true)).opacity(0.45).allowsHitTesting(false); SoonBadge() }
                            .contentShape(Rectangle()).onTapGesture { GameEvents.post(.unavailableTapped(mods: t != "Multiplayer", place: "options")) }
                    } else {
                        Button { tab = t; openSelect = nil } label: {
                            HStack(spacing: 5) {
                                if let icon = Self.pageIcons[t] { ArtIcon(name: icon.1, folder: icon.0, fallback: "gearshape", size: 18) }
                                // Unciv About's Icons/Unciv128.png and Language's FlagIcons/<language> (OptionsPopupPages.kt:15-20):
                                // About shows our own app icon, Language the selected language's flag emoji
                                else if t == "About" { Image("OptionsAppIcon").resizable().interpolation(.high).frame(width: 18, height: 18).clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous)) }
                                else if t == "Language", let flag = Self.flagEmoji(L10n.language) { Text(flag).font(Theme.font(.l)).frame(width: 18, height: 18) }
                                else if let sf = Self.pageSymbols[t] { Image(systemName: sf).font(.system(size: 18 * 0.7)).foregroundStyle(Theme.gold).frame(width: 18, height: 18) }
                                Text(L(t))
                            }
                        }.buttonStyle(ThemedButtonStyle(filled: tab == t, compact: true))
                    }
                } }
            }
        )
        .overlay { popupOverlay }
        .overlay { ToastView(text: $modToast) }
        // Unciv `UncivGame.Current.pushScreen { UniqueBuilderScreen(combinedRuleset) }` (ModCheckTab.kt:311-313): over the
        // options, which stay as they were under it
        .overlay {
            if let rs = uniqueBuilderRuleset {
                UniqueBuilderScreen(ruleset: rs, onClose: { uniqueBuilderRuleset = nil }).background(Theme.bg.ignoresSafeArea())
            }
        }
        .overlay { if let retry = authRetry { AuthPopupView { ok in authRetry = nil; retry(ok) } } }
        // Unciv OptionsPopup init: `settings.addCompletedTutorialTask("Open the options table")` for every OptionsPopup -
        // the main menu's, the world screen's, with or without the Debug page, from a button or a key; the tasks are global
        .onAppear { if let c = controller { c.completeTask("options") } else { Tutorial.complete("options") } }
        .onAppear { if let t = initialTab ?? StoreShots.optionsTab, tabs.contains(t) { tab = t }; if let m = modSubSelect { modSearch = m } }
        .onAppear {
            if let sel = StoreShots.optionsSelect { openSelect = sel }
            if let id = StoreShots.optionsScroll { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { shotScroll = id } }
            if let text = StoreShots.optionsServerText { DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { serverText = text } }
            if StoreShots.optionsCheckConnection { DispatchQueue.main.asyncAfter(deadline: .now() + 3) { checkConnection() } }
        }
        .screenShown("options")
        .onChange(of: tab) { _, t in GameEvents.post(.screen("options_" + (t))) }
    }

    private func refresh() { tick += 1; controller?.refresh(full: false) }

    // MARK: helpers (Unciv OptionsPopupHelpers)

    /// Unciv OptionsPopupHelpers.addCheckbox.
    func check(_ title: String, _ get: @escaping () -> Bool, _ set: @escaping (Bool) -> Void) -> some View {
        Button { set(!get()); refresh() } label: {
            HStack(spacing: 8) { Image(systemName: get() ? "checkmark.square.fill" : "square").font(.system(size: 15)).foregroundStyle(get() ? Theme.gold : Theme.creamDim); Text(title).font(Theme.font(.m)).foregroundStyle(Theme.cream).multilineTextAlignment(.leading); Spacer() }
                .padding(.vertical, 2)
        }.buttonStyle(.uncivPlain)
    }

    /// Unciv OptionsPopupHelpers.addHeader: a separator (unless first) and a centered heading.
    private func groupHeader(_ title: String, first: Bool = false) -> some View {
        // (Unciv 4X's minimal look: left-aligned dim small caps with a hairline, where Unciv centres a gold heading under a
        // separator)
        HStack(spacing: 8) {
            Text(L(title).uppercased()).font(Theme.font(.xs, weight: .semibold)).tracking(1.1).foregroundStyle(Theme.creamDim).fixedSize()
            Rectangle().fill(Color.white.opacity(0.08)).frame(height: 0.5)
        }.padding(.top, first ? 0 : 12).padding(.bottom, 2)
    }

    /// Unciv OptionsPopupHelpers.addSlider: label left, slider right; the tip shows the value (precision from the step) or a custom text.
    /// `ownWidth`: MusicControls.addMusicControls' `add(pauseLengthSlider).pad(5f)` (MusicControls.kt:95) - no minWidth and no
    /// padTop(10f): the slider at its own width, centred (a Cell's default alignment) in the column the other sliders'
    /// rightWidgetMinWidth makes, 5 above it
    private func sliderRow(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, step: Double, tip: ((Double) -> String)? = nil, snapValues: [Double] = [], snapThreshold: Double = 0, sound: String? = "slider", ownWidth: Bool = false) -> some View {
        // Unciv OptionsPopupHelpers.addSlider: the label left (fillX), then the UncivSlider with its defaults - "-" and "+"
        // buttons, the value (getTipText, else the step's format) as a permanent tip on its top - right, at least
        // rightWidgetMinWidth wide, pad 5 and padTop 10 - its own width (UncivSlider's 200: the 140 of a libGDX Slider, the
        // two 20 circles, the 5 paddings) is under 200, so it is that minimum, right-aligned in the column
        HStack(spacing: 8) {
            Text(title).font(Theme.font(.m)).foregroundStyle(Theme.cream).multilineTextAlignment(.leading)
            Spacer(minLength: 8)
            UncivSliderView(value: value, range: range, step: step, tip: tip, snapValues: snapValues, snapThreshold: snapThreshold, sound: sound)
                .frame(width: ownWidth ? UncivSliderView.ownWidth : max(rightWidgetMinWidth, UncivSliderView.ownWidth))
                .frame(width: max(rightWidgetMinWidth, UncivSliderView.ownWidth))
        }.padding(.top, Theme.stage(ownWidth ? 5 : 10))
    }

    /// Unciv OptionsPopupHelpers.addSelectBox / addTranslatedSelectBox: label left, the chosen value right; the list opens in place.
    private func selectBox(_ title: String, _ options: [String], selected: String, display: @escaping (String) -> String = { L($0) }, onPick: @escaping (String) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(L(title)).font(Theme.font(.m)).foregroundStyle(Theme.cream).multilineTextAlignment(.leading)
                Spacer()
                // `add(select).pad(10f).minWidth(rightWidgetMinWidth).right()`: the box at least that wide (less our button's 12 + 12 padding)
                Button { openSelect = openSelect == title ? nil : title } label: {
                    HStack(spacing: 4) { Text(display(selected)).lineLimit(1); Spacer(minLength: 0); Image(systemName: openSelect == title ? "chevron.up" : "chevron.down") }
                        .frame(minWidth: rightWidgetMinWidth - 24)
                }.buttonStyle(ThemedButtonStyle(compact: true)).fixedSize()
            }
            if openSelect == title {
                let list = VStack(spacing: 0) {
                    ForEach(options, id: \.self) { o in
                        Button { onPick(o); openSelect = nil; refresh() } label: {
                            HStack { Image(systemName: o == selected ? "checkmark.circle.fill" : "circle").foregroundStyle(o == selected ? Theme.gold : Theme.creamDim); Text(display(o)).font(Theme.font(.m)).foregroundStyle(Theme.cream); Spacer() }
                                .padding(.vertical, 5).contentShape(Rectangle())
                        }.buttonStyle(.uncivPlain)
                    }
                }.padding(8)
                Group {
                    if options.count > 10 { ScrollView { list }.frame(maxHeight: 240) } else { list }
                }.background(RoundedRectangle(cornerRadius: Theme.R.row).fill(Color.black.opacity(0.35)))
            }
        }
    }

    private var popupOverlay: some View {
        ZStack {
            if let p = popup {
                Color.black.opacity(0.45).ignoresSafeArea().bleedIntoCutout().onTapGesture { if p.closable && !UserSettings.neverCloseByTapOutside { popup = nil } }
                Panel(highlighted: true) {
                    VStack(spacing: 12) {
                        Text(p.translated ? p.text : L(p.text)).font(Theme.body).foregroundStyle(p.color).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 10) {
                            if let c = p.confirm {
                                Button(L("Cancel")) { popup = nil }.buttonStyle(ThemedButtonStyle(compact: true))
                                Button(L(c)) { popup = nil; p.action?(); refresh() }.buttonStyle(ThemedButtonStyle(filled: true, compact: true))
                            } else if p.closable {
                                Button(L("Close")) { popup = nil }.buttonStyle(ThemedButtonStyle(compact: true))
                            }
                        }
                    }
                }.frame(maxWidth: 420).padding(24)
            }
        }
    }

    // MARK: About

    /// Unciv AboutTab: banner, version, "See online Readme", "Visit repository", "Visit the wiki" (Epochs' own name and version).
    private var about: some View {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = info?["CFBundleVersion"] as? String ?? "1"
        return Panel {
            VStack(spacing: 10) {
                Text("Unciv 4X").font(Theme.title(28)).foregroundStyle(Theme.gold)
                Text(L("Epochs is built on the open-source Unciv ruleset (MPL-2.0); see UNCIV_CREDITS.md. All art and sound in Epochs are original."))
                    .font(Theme.caption).foregroundStyle(Theme.creamDim).multilineTextAlignment(.center)
                Text("\(L("Version")): \(L("[\(version)] (Build [\(build)])"))").font(Theme.body)
                Link(L("See online Readme"), destination: URL(string: "https://github.com/yairm210/Unciv/blob/master/README.md#unciv---foss-civ-v-for-androiddesktop")!).font(Theme.body).foregroundStyle(Theme.accent)
                Link(L("Visit repository"), destination: URL(string: "https://github.com/yairm210/Unciv/")!).font(Theme.body).foregroundStyle(Theme.accent)
                Link(L("Visit the wiki"), destination: URL(string: "https://yairm210.github.io/Unciv/")!).font(Theme.body).foregroundStyle(Theme.accent)
                // Unciv 4X's own: where to get help and send reports (App Store Guideline 1.2's contact information)
                SupportContactLinks(font: Theme.body).padding(.top, 6)
            }.frame(maxWidth: .infinity)
        }
    }

    // MARK: Display

    /// Unciv DisplayTab.addPediaUnitArtSizeSlider: setSnapToValues(threshold = 60f, 0, 32, 48, 64, 96, 120, 180, 240, 360).
    private static let pediaArtSnaps: [Double] = [0, 32, 48, 64, 96, 120, 180, 240, 360]

    /// Unciv DisplayTab: Screen, Graphics, UI, Visual Hints, Performance and Experimental.
    /// On a phone Unciv (Android) has no mouse auto-scroll or panning speed (Desktop only) and no UI skin choice beyond the default.
    private var display: some View {
        Panel {
            VStack(alignment: .leading, spacing: 10) {
                groupHeader("Screen", first: true)
                // Unciv DisplayTab.addScreenSizeSelectBox
                selectBox("UI Scale", Theme.ScreenSize.allCases.map(\.rawValue), selected: UserSettings.screenSize) { UserSettings.screenSize = $0; controller?.refresh() }

                groupHeader("Graphics")
                // Unciv DisplayTab.addTileSetSelectBox: the unit set follows the tileset while both are the same and a unit set of that name exists
                // OptionsPopupHelpers.addSelectBox: `select.selected = property.get()` before onChange - a set no loaded mod has
                // shows the first one (SelectBox.setSelected), the setting left as it is; choosing the shown one again is no change
                let tileSets = Art.shared.availableSets(), shownTileSet = tileSets.contains(Art.shared.tileSet) ? Art.shared.tileSet : tileSets.first ?? Art.shared.tileSet
                selectBox("Tileset", tileSets, selected: shownTileSet, display: { $0 }) { new in
                    guard new != shownTileSet else { return }
                    let old = Art.shared.tileSet
                    Art.shared.tileSet = new
                    if old == Art.shared.unitSet && Art.shared.availableSets(units: true).contains(new) { Art.shared.unitSet = new }
                    controller?.overlaysChanged()
                }
                // Unciv DisplayTab.addUnitSetSelectBox: "None" (settings.unitSet = null - the units drawn as flags only) first,
                // then the loaded sets; a set no loaded mod has shows the first one, "None"
                let noUnitSet = "None"
                let unitSets = [noUnitSet] + Art.shared.availableSets(units: true)
                let shownUnitSet = Art.shared.unitSet.flatMap { unitSets.contains($0) ? $0 : nil } ?? noUnitSet
                selectBox("Unitset", unitSets, selected: shownUnitSet, display: { $0 == noUnitSet ? L(noUnitSet) : $0 }) { new in
                    guard new != shownUnitSet else { return }
                    Art.shared.unitSet = new == noUnitSet ? nil : new; controller?.overlaysChanged()
                }
                // the map is always Epochs' painted 2.5D art (UserSettings.map25D): no switch for it or the sharp art beneath

                groupHeader("UI")
                // Unciv DisplayTab.addNotificationScrollSelect: NotificationsScroll.UserSetting entries
                selectBox("Notifications on world screen", ["Disabled", "Hidden", "Visible", "Permanent"], selected: UserSettings.notificationScroll) { UserSettings.notificationScroll = $0 }
                check(L("Show minimap"), { UserSettings.showMinimap }, { UserSettings.showMinimap = $0; controller?.showMinimap = $0 })
                // Unciv DisplayTab: "Show tutorials" and "Reset tutorials" (ConfirmPopup, then "Done!") share a row
                HStack {
                    check(L("Show tutorials"), { Tutorial.enabled }, { on in Tutorial.enabled = on; if !on { controller?.currentTip = nil; controller?.currentTask = nil } })
                    Button(L(tutorialsReset ? "Done!" : "Reset tutorials")) {
                        popup = PagePopup(text: "Do you want to reset completed tutorials?", confirm: "Reset") { Tutorial.reset(); Tutorial.tasksDone = []; tutorialsReset = true }
                    }.buttonStyle(ThemedButtonStyle(compact: true)).disabled(tutorialsReset)
                }
                check(L("Show long-press indicators"), { UserSettings.showLongPressIndicators }, { UserSettings.showLongPressIndicators = $0 })
                check(L("Show zoom buttons in world screen"), { UserSettings.showZoomButtons }, { UserSettings.showZoomButtons = $0 })
                check(L("Never close popups by clicking outside"), { UserSettings.neverCloseByTapOutside }, { UserSettings.neverCloseByTapOutside = $0 })
                check(L("Use circles to indicate movable tiles"), { UserSettings.useCirclesToIndicateMovableTiles }, { UserSettings.useCirclesToIndicateMovableTiles = $0; controller?.refresh() })
                // Unciv DisplayTab.addPediaUnitArtSizeSlider: 0..360 (step 1), setSnapToValues(threshold = 60f, ...)
                sliderRow(L("Size of Unitset art in Civilopedia"), value: Binding(get: { UserSettings.civilopediaUnitArtSize }, set: { v in
                    UserSettings.civilopediaUnitArtSize = v; tick += 1
                }), range: 0...360, step: 1, snapValues: OptionsView.pediaArtSnaps, snapThreshold: 60)

                groupHeader("Visual Hints")
                check(L("Show unit movement arrows"), { UserSettings.showUnitMovements }, { UserSettings.showUnitMovements = $0; controller?.refresh(full: false) })
                check(L("Show suggested city locations for units that can found cities"), { UserSettings.showSettlersSuggestedCityLocations }, { UserSettings.showSettlersSuggestedCityLocations = $0; controller?.refresh() })
                check(L("Show tile yields"), { UserSettings.showTileYields }, { UserSettings.showTileYields = $0; controller?.overlaysChanged() })
                // Epochs' own, off by default
                check(L("Show natural wonder names on the map"), { UserSettings.showPlaceNames }, { UserSettings.showPlaceNames = $0; controller?.scene.resetTiles(); controller?.overlaysChanged() })
                check(L("Show worked tiles"), { UserSettings.showWorkedTiles }, { UserSettings.showWorkedTiles = $0; controller?.overlaysChanged() })
                check(L("Show resources and improvements"), { UserSettings.showResourcesAndImprovements }, { UserSettings.showResourcesAndImprovements = $0; controller?.overlaysChanged() })
                check(L("Show pixel improvements"), { UserSettings.showPixelImprovements }, { UserSettings.showPixelImprovements = $0; controller?.overlaysChanged() })
                // Unciv DisplayTab.addUnitIconAlphaSlider: 0..1 step 0.1, tip in percent
                sliderRow(L("Unit icon opacity"), value: Binding(get: { UserSettings.unitIconOpacity }, set: { UserSettings.unitIconOpacity = $0; tick += 1; controller?.refresh() }),
                          range: 0...1, step: 0.1, tip: { String(format: "%.0f", $0 * 100) + "%" })

                groupHeader("Performance")
                check(L("Continuous rendering"), { UserSettings.continuousRendering }, { UserSettings.continuousRendering = $0; controller?.refresh() })
                Text(L("When disabled, saves battery life but certain animations will be suspended")).font(Theme.small).foregroundStyle(Color(red: 1, green: 0.8, blue: 0.5)).frame(maxWidth: .infinity)

                groupHeader("Experimental")
                check(L("Animate Unit movement button"), { UserSettings.animateUnitMovementButton }, { UserSettings.animateUnitMovementButton = $0 })
                check(L("Animate Unit actions menu"), { UserSettings.animateUnitActionsMenu }, { UserSettings.animateUnitActionsMenu = $0 })
            }
        }
    }

    // MARK: Gameplay

    /// Unciv GameplayTab.lateInitialize, in its order.
    private var gameplay: some View {
        Panel {
            VStack(alignment: .leading, spacing: 10) {
                check(L("Check for idle units"), { UserSettings.checkForDueUnits }, { UserSettings.checkForDueUnits = $0 })
                check(L("'Next unit' button cycles idle units"), { UserSettings.checkForDueUnitsCycles }, { UserSettings.checkForDueUnitsCycles = $0 })
                check(L("Show Small Skip/Cycle Unit Button"), { UserSettings.showSmallUnitButton }, { UserSettings.showSmallUnitButton = $0 })
                check(L("Auto Unit Cycle"), { UserSettings.autoUnitCycle }, { UserSettings.autoUnitCycle = $0 })
                check(L("Cycle idle units by distance"), { UserSettings.cycleIdleUnitsByDistance }, { UserSettings.cycleIdleUnitsByDistance = $0 })
                check(L("Move units with a single tap"), { UserSettings.singleTapMove }, { UserSettings.singleTapMove = $0 })
                check(L("Move units with a long tap"), { UserSettings.longTapMove }, { UserSettings.longTapMove = $0 })
                check(L("Order trade offers by amount"), { UserSettings.orderTradeOffersByAmount }, { UserSettings.orderTradeOffersByAmount = $0 })
                check(L("Ask for confirmation when pressing next turn"), { UserSettings.confirmNextTurn }, { UserSettings.confirmNextTurn = $0 })
                sliderRow(L("Notifications log max turns"), value: Binding(get: { Double(UserSettings.notificationsLogMaxTurns) }, set: { UserSettings.notificationsLogMaxTurns = Int($0); tick += 1 }), range: 3...15, step: 1)
            }
        }
    }

    // MARK: Automation

    /// Unciv AutomationTab: "Automation" and "AutoPlay" headers; the per-domain AutoPlay switches are commented out there.
    private var automation: some View {
        Panel {
            VStack(alignment: .leading, spacing: 10) {
                groupHeader("Automation", first: true)
                // Unciv AutomationTab.allCitiesChooseNextConstruction
                check(L("Auto-assign city production"), { UserSettings.autoAssignCityProduction }, { on in
                    UserSettings.autoAssignCityProduction = on
                    if on, let c = controller, c.isMyTurn {
                        // every city: chooseNextConstruction itself keeps a real construction or a perpetual the player set
                        for city in c.state.cities(of: c.state.playerId) { c.state.chooseNextConstruction(cityId: city.id) }
                        c.refresh(full: false)
                    }
                })
                check(L("Auto-build roads"), { UserSettings.autoBuildRoads }, { UserSettings.autoBuildRoads = $0 })
                check(L("Automated workers replace improvements"), { UserSettings.automatedWorkersReplaceImprovements }, { UserSettings.automatedWorkersReplaceImprovements = $0 })
                check(L("Stop automated workers from removing vegetation terrain"), { !UserSettings.automatedWorkersRemoveVegetation }, { UserSettings.automatedWorkersRemoveVegetation = !$0 })
                check(L("Automated units move on turn start"), { UserSettings.automatedUnitsMoveOnTurnStart }, { UserSettings.automatedUnitsMoveOnTurnStart = $0 })
                check(L("Automated units can upgrade"), { UserSettings.automatedUnitsCanUpgrade }, { UserSettings.automatedUnitsCanUpgrade = $0 })
                // Unciv 4.22.16 AutomationTab: `addSelectBox("Automatically choose promotions", settings::automaticPromotions, AutomaticPromotions.entries)`
                selectBox("Automatically choose promotions", UserSettings.automaticPromotionsOptions, selected: UserSettings.automaticPromotions,
                          display: { L(UserSettings.automaticPromotionsLabels[$0] ?? $0) }) { UserSettings.automaticPromotions = $0 }
                check(L("Cities auto-bombard at end of turn"), { UserSettings.citiesAutoBombardAtEndOfTurn }, { UserSettings.citiesAutoBombardAtEndOfTurn = $0 })
                check(L("Auto-assign specialists in new cities"), { UserSettings.autoAssignSpecialistsInNewCities }, { UserSettings.autoAssignSpecialistsInNewCities = $0 })

                groupHeader("AutoPlay")
                check(L("Show AutoPlay button"), { UserSettings.showAutoPlayButton }, { UserSettings.showAutoPlayButton = $0; controller?.stopAutoPlay() })
                check(L("AutoPlay until victory"), { UserSettings.autoPlayUntilEnd }, { UserSettings.autoPlayUntilEnd = $0 })
                if !UserSettings.autoPlayUntilEnd {
                    sliderRow(L("Multi-turn AutoPlay amount"), value: Binding(get: { Double(UserSettings.autoPlayMaxTurns) }, set: { UserSettings.autoPlayMaxTurns = Int($0); tick += 1 }), range: 1...200, step: 1)
                }
            }
        }
    }

    // MARK: Language

    /// Unciv LanguageTab + LanguageTable.addLanguageTables: the disclaimer, then English, the system language and the rest by completion
    /// (L10n.languageTables, shared with the first-launch picker); a tap selects the language at once.
    private var language: some View {
        let tables = L10n.languageTables()
        let chosen = L10n.language
        return Panel {
            VStack(alignment: .leading, spacing: 6) {
                LanguageDisclaimer()   // Unciv LanguageTable translationDisclaimer
                ForEach(tables, id: \.language) { row in
                    let lang = row.language
                    // Unciv LanguageTab has no lock: a choice made while a turn runs on its clone waits for the turn to end
                    // (the turn's thread reads the translations the reload replaces) - GameController.pendingLanguage
                    Button { selectLanguage(lang) } label: {
                        LanguageRowLabel(language: lang, percent: row.percent).foregroundStyle(Theme.cream)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 12).padding(.vertical, 9)
                            .background(RoundedRectangle(cornerRadius: Theme.R.row).fill(chosen == lang ? Theme.panelLight : Theme.panelDark))
                            .contentShape(Rectangle())
                    }.buttonStyle(.uncivPlain)
                }
            }
            .background { languageKeyShortcuts(tables.map(\.language), chosen: chosen) }
        }
    }
    private func selectLanguage(_ lang: String) {
        if lang != L10n.language { if let c = controller, c.isProcessing { c.pendingLanguage = lang } else { L10n.override = lang; GameEvents.post(.languageChanged(lang, source: nil)); controller?.refresh() } }
        tick += 1
    }
    /// Unciv LanguageTable.addLanguageKeyShortcuts: a letter key selects the next language starting with that letter
    /// (after the selected one, wrapping round; the first one when the selection starts with another letter)
    @ViewBuilder private func languageKeyShortcuts(_ languages: [String], chosen: String) -> some View {
        let letters = languages.compactMap(\.first).reduce(into: [Character]()) { if !$0.contains($1) { $0.append($1) } }
        ForEach(letters, id: \.self) { letter in
            Color.clear.frame(width: 0, height: 0).modifier(ActivationKey(key: KeyEquivalent(Character(letter.lowercased()))) {
                let candidates = languages.filter { $0.first == letter }
                let current = candidates.firstIndex(of: chosen) ?? -1
                selectLanguage(candidates[(current + 1) % candidates.count])
            })
        }
    }

    // MARK: Sound

    /// Unciv MusicControls.addMusicPauseSlider: slider positions 0..30 map to 0-1-2..10-12-14..30-35-40..60-75-90-105-120 seconds.
    static func posToLength(_ pos: Double) -> Double {
        switch pos {
        case 0...10: return pos
        case 11...20: return pos * 2 - 10
        case 21...26: return pos * 5 - 70
        default: return pos * 15 - 330
        }
    }
    static func lengthToPos(_ length: Double) -> Double {
        switch length {
        case 0...10: return floor(length)
        case 11...30: return floor((length + 10) / 2)
        case 31...60: return floor((length + 10) / 5)
        default: return floor((length + 330) / 15)
        }
    }

    /// Unciv SoundTab: effect and city ambience volumes, then (with music available) MusicControls.addMusicControls. Unciv's
    /// "Download music" (a third-party track from Dropbox) is left out: the app plays only its own music and the player's.
    /// Leader voices only appear when voice files exist (music.isVoicesAvailable), which Epochs has none of.
    private var sound: some View {
        let music = MusicController.shared
        return Panel {
            VStack(alignment: .leading, spacing: 10) {
                VolumeRow(title: L("Sound effects volume"), value: $soundVolume) { Audio.shared.soundEffectsVolume = Float($0) }   // the slider's own Slider sound, at the new volume
                VolumeRow(title: L("City ambient sound volume"), value: $cityVolume) { Audio.shared.citySoundsVolume = Float($0) }
                if music.isMusicAvailable {
                    // Unciv MusicControls.addMusicVolumeSlider: silent slider, starts a track when nothing plays
                    VolumeRow(title: L("Music volume"), value: $musicVolume, silent: true) { v in
                        music.musicVolume = Float(v)
                        if !music.isPlaying { music.chooseTrack(flags: .setPlayDefault) }
                    }
                    sliderRow(L("Pause between tracks"), value: $musicPausePos, range: 0...30, step: 1, tip: { String(format: "%.0f", OptionsView.posToLength($0)) }, sound: nil, ownWidth: true)   // UncivSound.Silent (MusicControls.kt:89)
                        .onChange(of: musicPausePos) { _, v in music.pauseBetweenTracks = Int(OptionsView.posToLength(v)) }
                    // Unciv MusicControls.addMusicCurrentlyPlaying
                    Text(L("Currently playing: [\(currentTrack.display)]")).font(Theme.body).foregroundStyle(Color(red: 1.0, green: 0.816, blue: 0.686)).padding(.top, 10)
                    // Unciv MusicControls.addSimplePlayerControls: pause, resume, next track
                    HStack(spacing: 25) {
                        Button { music.pause(speedFactor: 0.5) } label: { Image(systemName: "pause.fill").foregroundStyle(Theme.gold) }
                        Button { music.resume(speedFactor: 0.5) } label: { Image(systemName: "play.fill").foregroundStyle(Theme.good) }
                        Button { music.skip() } label: { Image(systemName: "arrow.triangle.2.circlepath").foregroundStyle(Theme.gold) }
                    }.buttonStyle(ThemedButtonStyle(compact: true)).frame(maxWidth: .infinity)
                }
            }
        }
        .onAppear { music.onChange = { t in currentTrack = t } }
        .onDisappear { music.onChange = nil }   // Unciv: the popup's close listener clears music.onChange
    }

    // MARK: Multiplayer

    /// Unciv IMediaFinder.LabeledSounds: the prettified names first (also their order), the other bundled UncivSounds title-cased,
    /// then the Gods & Kings ruleset's unit attack sounds (`RulesetCache[BaseRuleset.Civ_V_GnK.fullName]`, whatever ruleset
    /// is played), then (cacheMods) every mod's own: the running game's mods, then the permanent audiovisual mods - each one's
    /// "sounds" folder, its ruleset's unit attack sounds as "<mod>: {[unit] Attack Sound}" and its sound files as
    /// "<mod>: <Name> {}", a sound already listed keeping its label; "nuke", "fire" and "slider" are left out.
    private static func labeledSounds(gameMods: [String]) -> [(sound: String, label: String)] {
        var out: [(String, String)] = [("", "None"), ("notification1", "Notification [1]"), ("notification2", "Notification [2]"), ("coin", "Buy"),
                                      ("construction", "Create"), ("paper", "Pick a tech"), ("policy", "Adopt policy"), ("setup", "Set up"), ("swap", "Swap units")]
        func put(_ s: String, _ label: String) { if let i = out.firstIndex(where: { $0.0 == s }) { out[i].1 = label } else { out.append((s, label)) } }
        for s in ["bombard", "chimes", "choir", "click", "coin", "construction", "fire", "fortify", "notification1", "notification2", "paper", "policy", "promote", "setup", "", "slider", "swap", "upgrade", "whoosh"]
            where !out.contains(where: { $0.0 == s }) { out.append((s, s.prefix(1).uppercased() + s.dropFirst())) }
        var seen = Set<String>()
        let gnk = gnkRuleset
        for name in gnk.unitOrder {
            guard let s = gnk.units[name]?.attackSound, seen.insert(s).inserted else { continue }
            put(s, "[\(name)] Attack Sound")
        }
        // IMediaFinder.listModFolders: `getRuleset()?.mods` (the game's; none without a game), then settings.visualMods -
        // each mod's "sounds" folder that exists
        let fm = FileManager.default
        for mod in gameMods + UserSettings.visualMods {
            let folder = Ruleset.modsDirectory.appendingPathComponent(mod).appendingPathComponent("sounds")
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: folder.path, isDirectory: &isDir), isDir.boolValue else { continue }
            let short = String(mod.prefix(32))
            if let rs = modSoundRuleset(mod) {
                for name in rs.unitOrder {
                    guard let snd = rs.units[name]?.attackSound, !out.contains(where: { $0.0 == snd }) else { continue }
                    out.append((snd, "\(short): {[\(name)] Attack Sound}"))
                }
            }
            for file in ((try? fm.contentsOfDirectory(atPath: folder.path)) ?? []).sorted() where !file.hasPrefix(".") {
                let snd = (file as NSString).deletingPathExtension
                guard !out.contains(where: { $0.0 == snd }) else { continue }
                out.append((snd, "\(short): \(snd.prefix(1).uppercased() + snd.dropFirst()) {}"))
            }
        }
        return out.filter { !["nuke", "fire", "slider"].contains($0.0) }
    }
    /// RulesetCache[mod]: the mod's ruleset, read once per mod (nil when it does not load)
    nonisolated(unsafe) private static var modSoundRulesets: [String: Ruleset?] = [:]
    private static func modSoundRuleset(_ mod: String) -> Ruleset? {
        if let r = modSoundRulesets[mod] { return r }
        let r = Ruleset.builtinBaseRulesets.contains(mod) || Ruleset.isBaseRulesetMod(mod) ? try? Ruleset(named: mod) : try? Ruleset(named: mod, alone: true)
        modSoundRulesets[mod] = r
        return r
    }

    nonisolated(unsafe) private static var gnkCache: Ruleset? = nil
    /// RulesetCache[BaseRuleset.Civ_V_GnK.fullName], loaded once (the played one when it is G&K without mods)
    private static var gnkRuleset: Ruleset {
        if let r = gnkCache { return r }
        let r = Ruleset.currentBaseRuleset == Ruleset.baseRulesetName && Ruleset.shared.mods.isEmpty ? Ruleset.shared : ((try? Ruleset(named: Ruleset.baseRulesetName)) ?? Ruleset.shared)
        gnkCache = r
        return r
    }

    /// Unciv Duration.format for a refresh delay: "[n] Minutes", "[n] Seconds", joined by ", " when both are there.
    static func refreshDelayLabel(_ seconds: Int) -> String {
        var parts: [String] = []
        if seconds / 60 > 0 { parts.append(L("[\(seconds / 60)] Minutes")) }
        if seconds % 60 > 0 { parts.append(L("[\(seconds % 60)] Seconds")) }
        return parts.joined(separator: ", ")
    }

    /// Unciv MultiplayerTab: status button, the two refresh intervals, turn notification sounds, then the server options.
    /// The out-of-game turn checker ("Enable out-of-game turn notifications" …), Android only in Unciv, is TurnChecker.
    private var multiplayer: some View {
        let sounds = OptionsView.labeledSounds(gameMods: controller.map { _ in Ruleset.shared.mods } ?? [])
        let soundLabel = { (s: String) in L(sounds.first { $0.sound == s }?.label ?? s) }
        return Panel {
            VStack(alignment: .leading, spacing: 10) {
                check(L("Enable multiplayer status button in singleplayer games"), { UserSettings.multiplayerStatusInSingleplayer }, { UserSettings.multiplayerStatusInSingleplayer = $0 })
                // Unciv 4X's own (App Store Guideline 1.2): the chat's offensive-word filter, on by default
                check(L("Filter offensive words in chat"), { ChatFilter.enabled }, { ChatFilter.enabled = $0 })
                blockedPlayers
                hiddenMods
                Divider2()
                // Unciv MultiplayerTab: two RefreshSelectOptions, each offering its extraCustomServerOptions ahead of the Dropbox
                // ones when Multiplayer.usesCustomServer() - always, as ours never talks to Dropbox.
                // currentGameRefreshDelay: SECONDS 3, 5 + SECONDS 10, 20, 30, 60; the poll reads it afresh each round
                selectBox("Update status of currently played game every:", ["3", "5", "10", "20", "30", "60"], selected: "\(Multiplayer.currentGameRefreshSeconds)", display: { OptionsView.refreshDelayLabel(Int($0) ?? 0) }) { Multiplayer.currentGameRefreshSeconds = Int($0) ?? 10 }
                // allGameRefreshDelay: SECONDS 15, 30 + MINUTES 1, 2, 5, 15
                selectBox("In-game, update status of all games every:", ["15", "30", "60", "120", "300", "900"], selected: "\(Multiplayer.allGameRefreshSeconds)", display: { OptionsView.refreshDelayLabel(Int($0) ?? 0) }) { Multiplayer.allGameRefreshSeconds = Int($0) ?? 300 }
                Divider2()
                // Unciv MultiplayerTab.addTurnCheckerOptions (Android there; iOS here, through a background refresh task):
                // the checkbox, and while it is on the delay - SECONDS 30 + MINUTES 1, 2, 5, 15 - then a separator. Unciv's
                // "Show persistent notification for turn notifier service" has no iOS counterpart.
                check(L("Enable out-of-game turn notifications"), { TurnChecker.enabled }, { TurnChecker.enabled = $0; turnCheckerShown = $0 })
                if turnCheckerShown {
                    selectBox("Out-of-game, update status of all games every:", ["30", "60", "120", "300", "900"], selected: "\(TurnChecker.delaySeconds)", display: { OptionsView.refreshDelayLabel(Int($0) ?? 0) }) { TurnChecker.delaySeconds = Int($0) ?? 300 }
                    Divider2()
                }
                selectBox("Sound notification for when it's your turn in your currently open game:", sounds.map(\.sound), selected: Multiplayer.currentGameTurnNotificationSound, display: soundLabel) { s in
                    Multiplayer.currentGameTurnNotificationSound = s; if !s.isEmpty { Audio.shared.play(s) }
                }
                selectBox("Sound notification for when it's your turn in any other game:", sounds.map(\.sound), selected: Multiplayer.otherGameTurnNotificationSound, display: soundLabel) { s in
                    Multiplayer.otherGameTurnNotificationSound = s; if !s.isEmpty { Audio.shared.play(s) }
                }
                Divider2()
                serverOptions
            }
        }
    }

    /// Unciv 4X's own (App Store Guideline 1.2): the players blocked from the chat, each with "Unblock"
    @ViewBuilder private var blockedPlayers: some View {
        let blocked = Moderation.blockedPlayers.sorted { $0.value.localizedCaseInsensitiveCompare($1.value) == .orderedAscending }
        Text(L("Blocked players")).font(Theme.heading(16)).foregroundStyle(Theme.gold).padding(.top, 4)
        if blocked.isEmpty { Text(L("No blocked players")).font(Theme.caption).foregroundStyle(Theme.creamDim) }
        ForEach(blocked, id: \.key) { entry in
            HStack {
                Text(entry.value).font(Theme.body).foregroundStyle(Theme.cream).lineLimit(1)
                Spacer()
                Button(L("Unblock")) { Moderation.unblock(entry.key); refresh() }.buttonStyle(ThemedButtonStyle(compact: true))
            }
        }
    }

    /// Unciv 4X's own (App Store Guideline 1.2): the mods and mod authors hidden from the mod manager's online list
    @ViewBuilder private var hiddenMods: some View {
        let hidden = Moderation.hiddenMods.sorted { $0.value.localizedCaseInsensitiveCompare($1.value) == .orderedAscending }
        if !hidden.isEmpty {
            Text(L("Hidden mods")).font(Theme.heading(16)).foregroundStyle(Theme.gold).padding(.top, 4)
            ForEach(hidden, id: \.key) { entry in
                HStack {
                    Text(entry.key.hasPrefix("author:") ? L("All mods by [\(entry.value)]") : entry.value).font(Theme.body).foregroundStyle(Theme.cream).lineLimit(1)
                    Spacer()
                    Button(L("Show")) { Moderation.unhideMod(entry.key); refresh() }.buttonStyle(ThemedButtonStyle(compact: true))
                }
            }
        }
    }

    /// Unciv MultiplayerTab.fixTextFieldUrlOnType + the onChange check: repeated slashes collapse (except after ':'),
    /// the address must be http(s), and only a valid address is stored. Unciv's field has `programmaticChangeEvents =
    /// true` (MultiplayerTab.kt:94), so an address put in by the clipboard label or by "Check connection" comes here too,
    /// as ours does through .onChange. The password field is left as it is: Unciv fills it once, when the tab is laid out
    /// (`mpSettings.getCurrentServerPassword()`, :164-166), and its onChange (:105-124) does not touch it.
    private func serverChanged(_ text: String) {
        // the field's filter (MultiplayerTab.kt:93: no ' ', '\r', '\n', '\t' or '\\'), which libGDX applies to a typed
        // character and to setText alike (TextField.setText → paste(text, false) checks each character against it), so the
        // clipboard label's text loses them too; ours had no filter, and a copied address with a trailing newline or space
        // was refused
        let banned: Set<Unicode.Scalar> = [" ", "\r", "\n", "\t", "\\"]
        let filtered = String(String.UnicodeScalarView(text.unicodeScalars.filter { !banned.contains($0) }))
        if filtered != text { serverText = filtered; return }
        let fixed = text.replacingOccurrences(of: "(?<!:)/{2,}", with: "/", options: .regularExpression)
        if fixed != text { serverText = fixed; return }
        var trimmed = fixed
        while trimmed.hasSuffix("/") { trimmed.removeLast() }
        // Unciv: `URI(text.trimEnd('/'))`, its own "URL must start with http:// or https://" for any other scheme, and
        // `uri.toURL().toString()` stored; a Throwable on the way is `errorTextField.setText(ex.message)`
        // (MultiplayerTab.kt:109-122). JavaNetURL runs java.net.URI's parser and URL's handler as the JVM does - every
        // URISyntaxException ('|', '<', '{', "Malformed escape pair", an unclosed IPv6 bracket ...) and the URL's own
        // failures with the JVM's message, and the address as URL.toString() writes it. Ours took Foundation's
        // URL(string:), which on iOS 17 percent-encodes what java.net.URI refuses, so such an address turned green and
        // was stored; only two of the parser's messages were shown.
        switch JavaNetURL.check(trimmed) {
        case .stored(let address):
            Multiplayer.setServer(address)   // GameSettingsMultiplayer.setServer: the chat restarts on a new address
            serverError = nil; serverValid = true
        case .notHttp:
            serverError = L("URL must start with http:// or https://"); serverValid = false
        case .failure(let f):
            serverError = f.shownMessage; serverValid = false
        }
    }

    /// Unciv MultiplayerTab's "Check connection" (MultiplayerTab.kt:134-158): "Awaiting response...", then
    /// successfullyConnectedToServer's answer
    private func checkConnection() {
        popup = PagePopup(text: "Awaiting response...", closable: false)
        Task {
            // Unciv successfullyConnectedToServer: mpServer.checkServerStatus() (the feature set too), then
            // authenticate(null) with the stored password, which it does not store again - a
            // MultiplayerAuthException makes it false, any other failure leaves it null. A failed /isalive
            // request (refused, timed out, unresolved, after UncivKtor's retries) is `action(false, false)`
            // (MultiplayerTab.kt:251-254), so it opens AuthPopup as a refused password does; only an answer
            // that is not a 2xx says "Failed!" at once. Ours said "Failed!" for both.
            var ok = false
            var authOK: Bool? = nil
            // ours only: a /auth refused for coming too soon (Multiplayer.sendAuthRequest) says so
            var rateLimited: String? = nil
            do {
                ok = try await Multiplayer.checkServerStatus()
                if ok {
                    do { authOK = try await Multiplayer.authenticate(password: nil) }
                    catch Multiplayer.MPError.auth { authOK = false }
                    catch let e as Multiplayer.MPError { if case .rateLimited = e { rateLimited = e.errorDescription } }
                    catch {}
                }
            } catch { ok = false; authOK = false }
            if let rateLimited {
                popup = PagePopup(text: rateLimited, translated: true)
            } else if authOK == false {
                // the popup closes for AuthPopup, and comes back with its answer
                popup = nil
                authRetry = { success in popup = PagePopup(text: success ? "Success!" : "Failed!") }
            } else if ok {
                popup = PagePopup(text: authOK == true ? "Success!" : "Auth rejected for unknown reasons, please try again.")
            } else {
                popup = PagePopup(text: "Failed!")
            }
            if ok { serverText = Multiplayer.serverURL }
        }
    }

    /// Unciv MultiplayerTab.addMultiplayerServerOptions: "Server address" (a tap pastes the clipboard), the address field,
    /// "Check connection", and the password block for servers with authentication.
    private var serverOptions: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { if let s = UIPasteboard.general.string { serverText = s } } label: { Text(L("Server address")).font(Theme.body).foregroundStyle(Theme.cream).frame(maxWidth: .infinity) }.buttonStyle(.uncivPlain).id("serverAddress")
            if let e = serverError { Text(e).font(Theme.caption).foregroundStyle(Theme.danger).frame(maxWidth: .infinity) }
            HStack(spacing: 8) {
                TextField(L("Server address"), text: $serverText).textFieldStyle(.roundedBorder).autocorrectionDisabled().textInputAutocapitalization(.never).font(Theme.body)
                    .foregroundStyle(serverValid == nil ? Color.primary : (serverValid! ? Theme.good : Theme.danger))
                    .onChange(of: serverText) { _, v in serverChanged(v) }
                Button(L("Check connection")) { checkConnection() }.buttonStyle(ThemedButtonStyle(compact: true))
            }
            // Unciv: the password block only `if (mpServer.getFeatureSet().authVersion > 0)`
            if authVersion > 0 {
                Text(L("Set password")).font(Theme.body).frame(maxWidth: .infinity).padding(.top, 16)
                SecureField(L("Password"), text: $password).textFieldStyle(.roundedBorder).font(Theme.body)
                HStack(spacing: 16) {
                    Text(L(authStatus)).font(Theme.caption).foregroundStyle(Theme.creamDim)
                    Button(L("Set password")) { setPassword(password) }.buttonStyle(ThemedButtonStyle(compact: true))
                }.frame(maxWidth: .infinity)
            }
        }
        .task {
            authVersion = ServerFeatures.shared.featureSet.authVersion
            if authVersion > 0 { await validateAuth() }
        }
    }

    /// Unciv MultiplayerTab (:174-196): with a password stored for the server (`getCurrentServerPassword() != null`, an empty
    /// one too) the auth status is checked against the server.
    /// Departure (MIRROR "The Multiplayer tab's untranslated texts"): Unciv puts the later texts on the label with setText(),
    /// no tr() (:179, 193), so they read English in every language; ours shows them through L() - Unciv's own translations,
    /// and ours where a language's file has none (GameData/UncivFillIns.json).
    private func validateAuth() async {
        guard Multiplayer.currentServerPassword != nil else { authStatus = "Set a password to secure your userId"; return }
        authStatus = "Validating your authentication status..."
        switch await Multiplayer.checkAuthStatus() {
        case .unauthorized: authStatus = "Your current password was rejected from the server"
        case .unregistered: authStatus = "You userId is unregistered! Set password to secure your userId"
        case .verified: authStatus = "Your current password has been succesfully verified"
        case .unknown: authStatus = "Your authentication status could not be determined"
        case .rateLimited(let s): authStatus = "Server limit reached! Please wait for [\(s)] seconds"   // ours: Multiplayer.AuthRequestPacer
        }
    }

    /// Unciv MultiplayerTab.setPassword: blank does nothing, fewer than 6 characters is refused, a server without
    /// authentication says so, otherwise the server is asked. A MultiplayerAuthException opens AuthPopup: authenticated,
    /// the popup closes and the same password is set again; refused, "Failed to set password!". Unciv's
    /// FileStorageRateLimitReached message (Dropbox's) comes up here for a /auth request the server refused for coming too
    /// soon (ours only: Multiplayer.AuthRequestPacer, MIRROR "/auth is paced").
    private func setPassword(_ newPassword: String) {
        guard !newPassword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        popup = PagePopup(text: "Awaiting response...", closable: false)
        guard newPassword.utf16.count >= 6 else { popup = PagePopup(text: "Password must be at least 6 characters long"); return }
        guard ServerFeatures.shared.featureSet.authVersion != 0 else { popup = PagePopup(text: "This server does not support authentication"); return }
        Task {
            do {
                let ok = try await Multiplayer.setPassword(newPassword)
                popup = ok ? PagePopup(text: L("Password set successfully for server [serverURL]", verbatim: Multiplayer.serverURL), translated: true)
                    : PagePopup(text: "Failed to set password!")
            } catch Multiplayer.MPError.auth {
                authRetry = { authSuccess in
                    if authSuccess { popup = nil; setPassword(newPassword) } else { popup = PagePopup(text: "Failed to set password!") }
                }
            } catch Multiplayer.MPError.rateLimited(let s) {
                // Unciv's FileStorageRateLimitReached branch (MultiplayerTab.kt:299), reached here by a /auth refused for
                // coming too soon (Multiplayer.AuthRequestPacer)
                popup = PagePopup(text: Multiplayer.rateLimitMessage(seconds: s), translated: true)
            } catch { popup = PagePopup(text: "Failed to set password!") }
        }
    }

    // MARK: Keys

    /// Unciv KeyboardBinding.Category.checkConflictsIn: World screen keys clash with panning and unit action keys, panning with World screen,
    /// unit actions only with World screen (not among themselves); every other category only within itself.
    private static let conflictScopes: [String: [String]] = [
        "World screen": ["World screen", "Map panning", "Unit actions"], "Map panning": ["Map panning", "World screen"], "Unit actions": ["World screen"],
    ]
    /// Unciv KeyBindingsTab.onKeyHit: the bindings whose key is used twice within their conflict scope.
    private func keyConflicts() -> Set<String> {
        let groups = Dictionary(KeyBindings.groups.map { ($0.0, $0.1.map { $0.0 }) }, uniquingKeysWith: { a, _ in a })
        var out = Set<String>()
        for (category, names) in groups {
            var used = Set<String>(), conflicting = Set<String>()
            for scopeCategory in OptionsView.conflictScopes[category] ?? [category] {
                for n in groups[scopeCategory] ?? [] {
                    let key = KeyBindings.spec(n).stored
                    if used.contains(key) || scopeCategory != category { conflicting.insert(key) } else { used.insert(key) }
                }
            }
            for n in names where conflicting.contains(KeyBindings.spec(n).stored) { out.insert(n) }
        }
        return out
    }

    /// Unciv KeyBindingsTab: the work-in-progress disclaimer with the tutorial link, then one collapsed expander per category
    /// (categories and bindings sorted by translated label). A KeyCapturingButton shows the key grey while it is the default and
    /// red on a conflict; tap it and hit the key, double tap resets it to the default.
    private var keys: some View {
        let conflicts = keyHit ? keyConflicts() : []
        let groups = KeyBindings.groups
            .map { g in (g.0, g.1.map { $0.0 }.sorted { LocaleCode.compare(L(KeyBindings.label($0)), L(KeyBindings.label($1))) == .orderedAscending }) }
            .sorted { LocaleCode.compare(L($0.0), L($1.0)) == .orderedAscending }
        return Panel {
            VStack(alignment: .leading, spacing: 6) {
                VStack(spacing: 6) {
                    Text(L("This is a work in progress.")).font(Theme.body).foregroundStyle(Color(red: 0.7, green: 0.13, blue: 0.13))
                    // FormattedLine("Please see the Tutorial.", link = "Tutorial/Keyboard Bindings") → GUI.openCivilopedia(link):
                    // the screen under the options pushes the Civilopedia; the options popup stays on that screen's stage and
                    // is there again when it pops - in a game and in the main menu alike
                    Button(L("Please see the Tutorial.")) { keysTutorialOpen = true }
                        .buttonStyle(.uncivPlain).font(Theme.body).foregroundStyle(Theme.accent)
                        .stageSheet(isPresented: $keysTutorialOpen) {
                            CivilopediaScreen(ruleset: controller?.state.rs ?? Ruleset.shared, state: controller?.state, link: "Tutorial/Keyboard Bindings",
                                              onClose: { keysTutorialOpen = false }).immersiveSystemUI()
                        }
                    Divider2()
                }.frame(maxWidth: .infinity)
                ForEach(groups, id: \.0) { group, names in
                    Button {
                        if openKeyGroups.contains(group) { openKeyGroups.remove(group) } else { openKeyGroups.insert(group) }
                        OptionsView.keyGroupsOpen = openKeyGroups
                    } label: {
                        HStack { Text(L(KeyBindings.groupLabel(group))).font(Theme.heading(14)).foregroundStyle(Theme.gold); Spacer(); Image(systemName: openKeyGroups.contains(group) ? "chevron.up" : "chevron.down").foregroundStyle(Theme.gold) }
                            .padding(.vertical, 5).contentShape(Rectangle())
                    }.buttonStyle(.uncivPlain)
                    if openKeyGroups.contains(group) {
                        ForEach(names, id: \.self) { name in keyRow(name, conflict: conflicts.contains(name)) }
                    }
                }
            }
            // Unciv KeyCapturingButton: while a binding waits for its key every key goes to it (KeyDispatcher.capture) -
            // handleKey: `if (control) ctrlFromCode(code) else KeyCharAndCode(code)`, Ctrl the only modifier a binding
            // keeps (Shift, Alt and Cmd are not stored), ESC stored as BACK
            .onChange(of: rebinding) { _, name in
                KeyDispatcher.capture = name == nil ? nil : { stroke in
                    guard let name = rebinding else { return }
                    KeyBindings.set(name, stroke.spec); rebinding = nil; keyHit = true; refresh()
                }
            }
            .onDisappear { KeyDispatcher.capture = nil }
        }
    }

    private func keyRow(_ name: String, conflict: Bool) -> some View {
        let spec = KeyBindings.spec(name)
        let isDefault = !KeyBindings.isChanged(name)
        let capturing = rebinding == name
        return VStack(alignment: .trailing, spacing: 2) {
            HStack {
                Text(L(KeyBindings.label(name))).font(Theme.body).foregroundStyle(Theme.cream)
                Spacer()
                HStack(spacing: 6) {
                    Image(systemName: "keyboard").foregroundStyle(capturing ? Theme.good : Theme.creamDim)
                    Text(spec.key == "Esc" ? "ESC/Back" : spec.label).font(Theme.caption.bold())
                        .foregroundStyle(conflict ? Theme.danger : (isDefault ? Theme.creamDim : Theme.cream))
                        .frame(minWidth: 90)
                }
                .padding(.horizontal, 8).padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: Theme.R.chip).fill(capturing ? Theme.fillStrong : Theme.fill))
                .contentShape(Rectangle())
                .gesture(TapGesture(count: 2).onEnded { KeyBindings.set(name, nil); rebinding = nil; keyHit = true; refresh() }
                    .exclusively(before: TapGesture().onEnded { rebinding = capturing ? nil : name }))
            }
            if capturing { Text(L("Hit the desired key now")).font(Theme.small).foregroundStyle(Theme.creamDim) }
        }
    }

    // MARK: Advanced

    /// Unciv Display.hasCutout on a phone: the screen has a notch or island intruding into the safe area.
    private static var hasCutout: Bool {
        let window = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first?.keyWindow
        let insets = window?.safeAreaInsets ?? .zero
        return max(insets.left, insets.right) > 0 || insets.top > 24
    }

    /// Unciv AdvancedTab.autosaveFieldEnterClicked: 0 is refused, 200 or more is stored with a warning.
    private func autosaveEnter() {
        guard let n = Int(autosaveText) else { return }
        if n <= 0 { popup = PagePopup(text: "Autosave turns must be larger than 0!", color: Theme.danger); return }
        UserSettings.maxAutosavesStored = n
        if n >= 200 { popup = PagePopup(text: "Autosave turns over 200 may take a lot of space on your device.", color: .orange) }
        tick += 1
    }

    /// Unciv AdvancedTab.addGestureControls: the test area names the gesture it saw, and reverts after 3 seconds.
    private func testArea(_ text: String) {
        testAreaText = text
        let token = UUID(); testAreaToken = token
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { if testAreaToken == token { testAreaText = "Test area" } }
    }

    /// Unciv AdvancedTab.lateInitialize, in its order. "Generate translation files" is Desktop only; "Enable experimental A* pathing"
    /// and "Generate screenshots" have no Epochs counterpart.
    private var advanced: some View {
        Panel {
            VStack(alignment: .leading, spacing: 10) {
                // Unciv AdvancedTab.addAutosaveField
                HStack {
                    Text(L("Number of autosave files stored")).font(Theme.body)
                    Spacer()
                    // `addWrapped { field; "Enter".padLeft(5) }` in a cell `minWidth(rightWidgetMinWidth).right()`
                    HStack(spacing: 5) {
                        TextField("", text: $autosaveText).keyboardType(.numberPad).textFieldStyle(.roundedBorder).font(Theme.body).frame(width: 90)
                            .onChange(of: autosaveText) { _, v in let f = String(v.filter(\.isNumber).prefix(8)); if f != v { autosaveText = f } }
                        Button(L("Enter")) { autosaveEnter() }.buttonStyle(ThemedButtonStyle(compact: true)).disabled(Int(autosaveText) == UserSettings.maxAutosavesStored)
                    }.frame(minWidth: rightWidgetMinWidth, alignment: .trailing)
                }
                selectBox("Turns between autosaves", ["1", "2", "5", "10", "20", "50", "100", "1000"], selected: "\(UserSettings.turnsBetweenAutosaves)", display: { $0 }) { UserSettings.turnsBetweenAutosaves = Int($0) ?? 1 }
                Divider2()
                if OptionsView.hasCutout {
                    check(L("Enable using display cutout areas"), { UserSettings.useDisplayCutout }, { UserSettings.useDisplayCutout = $0; controller?.refresh(full: false) })
                }
                check(L("Hide system status and navigation bars"), { UserSettings.hideSystemBars }, { UserSettings.hideSystemBars = $0 })
                // Unciv AdvancedTab.addFontFamilySelect: the default font, the mods' fonts ("<file> (<mod>)"), then the system fonts
                fontFamilySelect
                sliderRow(L("Font size multiplier"), value: Binding(get: { UserSettings.fontSizeMultiplier }, set: { UserSettings.fontSizeMultiplier = $0; tick += 1 }), range: 0.7...1.5, step: 0.05)
                Divider2()
                // Unciv AdvancedTab.addGestureControls
                sliderRow(L("Long press delay"), value: Binding(get: { Double(UserSettings.longPressDelay) / 1000 }, set: { UserSettings.longPressDelay = Int(($0 * 1000).rounded()); tick += 1 }), range: 0.2...4, step: 0.1)
                    .padding(.top, 20)
                sliderRow(L("Double tap interval"), value: Binding(get: { UserSettings.multiTapInterval }, set: { UserSettings.multiTapInterval = $0; tick += 1 }), range: 0.15...1, step: 0.05)
                Text(L(testAreaText)).font(Theme.body).frame(minWidth: 240).padding(.vertical, 10)
                    .background(RoundedRectangle(cornerRadius: Theme.R.control).fill(Theme.fillStrong))
                    .contentShape(Rectangle())
                    // Unciv AdvancedTab.addGestureControls: the test button's onActivation(Tap / Doubletap / Longpress) goes through
                    // the same ActivationListener as every other actor, so it answers the two sliders above - Tap at once,
                    // Doubletap within multiTapInterval, no tap after a long press
                    .uncivTaps(longPressFired: $testAreaLongPressFired, onTap: { testArea("Single tap") }, onDoubleTap: { testArea("Double-click") })
                    .uncivLongPress(fired: $testAreaLongPressFired) { testArea("Long press") }
                    .frame(maxWidth: .infinity)
                Divider2()
                // Unciv AdvancedTab.addMaxZoomSlider: 2..6 step 1
                sliderRow(L("Max zoom out"), value: Binding(get: { UserSettings.maxWorldZoomOut }, set: { UserSettings.maxWorldZoomOut = $0; tick += 1 }), range: 2...6, step: 1)
                    .padding(.top, 20)
                check(L("Enable Easter Eggs"), { UserSettings.enableEasterEggs }, { UserSettings.enableEasterEggs = $0 })
                check(L("Enlarge selected notifications"), { UserSettings.enlargeSelectedNotifications }, { UserSettings.enlargeSelectedNotifications = $0 })
                Divider2()
                privacySection
                Divider2()
                // Unciv AdvancedTab.addSetUserId
                VStack(spacing: 4) {
                    Button(L("Take user ID from clipboard")) {
                        if let id = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines), UUID(uuidString: id) != nil {
                            popup = PagePopup(text: "Doing this will reset your current user ID to the clipboard contents - are you sure?", confirm: "Take user ID from clipboard") {
                                Multiplayer.setUserId(id); idSetLabel = ("ID successfully set!", true)
                            }
                        } else { idSetLabel = ("Invalid ID!", false) }
                    }.buttonStyle(ThemedButtonStyle(compact: true))
                    if let l = idSetLabel { Text(L(l.text)).font(Theme.caption).foregroundStyle(l.ok ? Theme.cream : Theme.danger) }
                }.frame(maxWidth: .infinity).padding(5)
                // Unciv 5.0.1 (fd9786cc6): "Update Mod categories" left the Advanced tab for the Debug tab, where it is
                // added only `if (Gdx.app.type == Application.ApplicationType.Desktop)` - a phone shows it nowhere
            }
        }
    }

    /// Unciv AdvancedTab.addFontFamilySelect → addAsyncSelectBox("Font family", settings::fontFamilyData, ::loadFonts):
    /// FontFamilyData.default, then each mod's fonts/ files (ModFonts), then Fonts.getSystemFonts(). A mod font is kept as
    /// its file (fontFamilyFile) and its invariantName, the file name. FontFamilyData equality is the invariantName alone.
    private var fontFamilySelect: some View {
        let modFonts = ModFonts.list()
        let modKey = { (e: ModFonts.Entry) in "file:" + e.relativePath }
        let file = UserSettings.fontFamilyFile, family = UserSettings.fontFamily
        let selected = file.isEmpty ? family : (modFonts.first { $0.relativePath == file }.map(modKey) ?? family)
        return selectBox("Font family", [""] + modFonts.map(modKey) + UIFont.familyNames.sorted(), selected: selected, display: { key in
            if key.isEmpty { return L("Default Font") }
            if key.hasPrefix("file:") { return L(modFonts.first { modKey($0) == key }?.label ?? key) }
            return key
        }) { key in
            if key.hasPrefix("file:"), let e = modFonts.first(where: { modKey($0) == key }) {
                UserSettings.fontFamilyFile = e.relativePath; UserSettings.fontFamily = e.invariantName
            } else {
                UserSettings.fontFamilyFile = ""; UserSettings.fontFamily = key
            }
        }
    }

    // MARK: Locate mod errors

    static let modCheckWithoutBase = "-none-"                       // ModCheckTab MOD_CHECK_WITHOUT_BASE
    static let modCheckDynamicBase = "-declared requirements-"      // MOD_CHECK_DYNAMIC_BASE

    /// Unciv ModCheckTab.runModChecker: re-read the mods and check every ruleset RulesetCache holds - the shipped base
    /// rulesets as well as the installed mods - opened expanders first, then by name. With the default
    /// "-declared requirements-" each one is checked against the base it declares (getBaseForMod); one that declares none
    /// shows greyed out, unchecked. A chosen base checks every mod that fits it and leaves the others out.
    /// As Unciv's (ModCheckTab.kt:130-200): a check still running is cancelled (cancelJob), the results cleared, the mods
    /// re-read and their loading errors shown on the main thread; the checks then run on a job of their own
    /// (`Concurrency.run("ModChecker")`), each mod's result handed to the main thread as it is done (`launchOnGLThread {
    /// addModResult }`), and the spinner hidden when all are (endJob). addModResult asks UniqueAutoUpdater for the
    /// "Autoupdate mod uniques" replacements, on the ruleset the check read; ours works them out on the job, as reading the
    /// mod on its own again would hold the main thread, and only hands them over there. Which mods to check against which base reads
    /// ModOptions only and is taken before the job starts, so the job reads only what it was given.
    private func runModCheck() {
        cancelModCheck()
        modChecking = true
        let base = modCheckBase
        Ruleset.clearModOptionsCache()
        // Unciv: `val loadingErrors = RulesetCache.loadRulesets()` - shown above the results; a mod that failed to load
        // is not in RulesetCache, so it is not checked
        let loading = Self.modLoadingErrors()
        modLoadErrors = loading.lines
        modResults = []
        modReplaceable = [:]
        modCheckedBase = [:]
        let opened = openMods
        let job = ModCheckJob()
        modCheckJob = job
        let noProblems = L("No problems found.")
        DispatchQueue.global(qos: .userInitiated).async {
            // Unciv: RulesetCache.values, which mods to check and against which base (getBaseForMod, shouldCheckMod) on the job
            let all = Set(Ruleset.builtinBaseRulesets + Ruleset.availableMods().filter { !loading.failed.contains($0) })
            var plan: [(mod: String, base: String?)] = []   // nil: the greyed placeholder (addDisabledPlaceholder)
            for mod in all.sorted(by: { a, b in opened.contains(a) != opened.contains(b) ? opened.contains(a) : a < b }) {
                let dynamic = base == Self.modCheckDynamicBase
                let baseForThisMod = dynamic ? Self.modCheckBaseFor(mod) : base
                let shouldCheck = baseForThisMod.map { Self.modCheckShould(mod, base: $0) } ?? false
                if baseForThisMod == nil || dynamic && !shouldCheck { plan.append((mod, nil)); continue }
                if !shouldCheck { continue }
                plan.append((mod, baseForThisMod))
            }
            for (mod, baseForThisMod) in plan {
                if job.cancelled { break }   // Unciv: `if (!isActive) break`
                guard let baseForThisMod else {
                    DispatchQueue.main.async { if !job.cancelled { modResults.append((mod, nil)) } }
                    continue
                }
                let checked = Self.modCheckRun(mod, base: baseForThisMod)
                if epochsModCheckDbg { print("MODCHECK checked \(mod) cancelled=\(job.cancelled)") }
                if job.cancelled { break }
                // Unciv: sorted by severity, a blank line after any results, "No problems found." when nothing is wrong
                var lines = checked.lines.sorted { $0.severity > $1.severity }
                if !lines.isEmpty { lines.append(RulesetError(text: "", severity: .OK)) }
                if RulesetValidator.finalSeverity(lines) == .OK { lines.append(RulesetError(text: noProblems, severity: .OK)) }
                let replaceable = RulesetValidator.finalSeverity(lines) != .OK && !job.cancelled
                    ? Self.modReplaceableUniques(mod, base: baseForThisMod, checked: checked.ruleset) : nil
                DispatchQueue.main.async {
                    guard !job.cancelled else { return }
                    modResults.append((mod, lines))
                    modCheckedBase[mod] = baseForThisMod
                    if let replaceable { modReplaceable[mod] = replaceable }
                    if epochsModCheckDbg { print("MODCHECK shown \(mod)") }
                }
            }
            if epochsModCheckDbg { print("MODCHECK job end cancelled=\(job.cancelled)") }
            DispatchQueue.main.async { if modCheckJob === job { modChecking = false; modCheckJob = nil } }
        }
    }
    /// ModCheckTab's runningCheck: the job of the check that is running, cancelled when another starts. Cancelled on the
    /// main thread and read on the job's, so the flag is behind a lock
    final class ModCheckJob: @unchecked Sendable {
        private let lock = NSLock()
        private var _cancelled = false
        var cancelled: Bool {
            get { lock.lock(); defer { lock.unlock() }; return _cancelled }
            set { lock.lock(); _cancelled = newValue; lock.unlock() }
        }
    }
    /// Unciv ModCheckTab.cancelJob (ModCheckTab.kt:119-128): the running check's job forgotten and the spinner hidden
    /// (endJob), then the job cancelled - it stops before the next mod, and a result it hands over after that is not
    /// shown (ours: `guard !job.cancelled`; Unciv: addModResult's `if (stage == null) return`, :256-259). Called when a
    /// check starts (runModChecker) and when the page goes away (deactivated, :115-117) - another tab chosen, or the
    /// Options closed (OptionsPopup.close selects page -1, OptionsPopup.kt:76-79, TabbedPager.selectPage :364-371).
    private func cancelModCheck() {
        guard let job = modCheckJob else { return }
        modCheckJob = nil
        modChecking = false
        job.cancelled = true
    }

    /// Unciv RulesetCache.loadSingleRuleset's error lines (RulesetCache.kt): for a mod whose Ruleset.load throws, "Exception
    /// loading mod '<folder>':", "  " + the exception's message - fromJsonFile's "Could not parse json of file <file>" - and
    /// "  " + its first cause naming a line (libGDX's "Error parsing JSON on line <n> near: <text>*ERROR*<text>", where its
    /// JsonReader stopped - GdxJsonReader runs the same machine), else its last libGDX one ("... unmatched brace."). The
    /// files are RulesetFile's in the mod's jsons folder (Ruleset.modLoadError); a value of the wrong type is not looked for.
    static func modLoadingErrors() -> (lines: [String], failed: Set<String>) {
        var lines: [String] = [], failed = Set<String>()
        for mod in Ruleset.installedModFolders() {
            guard let failure = Ruleset.modLoadError(mod) else { continue }   // Ruleset.load stops at the first file it cannot read
            lines.append("Exception loading mod '\(mod)':")
            lines.append("  Could not parse json of file \(failure.file)")
            if let cause = failure.cause { lines.append("  " + cause) }
            failed.insert(mod)
        }
        return (lines, failed)
    }

    private static func isBaseRuleset(_ mod: String) -> Bool { Ruleset.builtinBaseRulesets.contains(mod) || Ruleset.isBaseRulesetMod(mod) }
    /// Unciv ModCompatibility.isConstantsOnly: no atlas, and a jsons folder holding only ModOptions.json
    private static func isConstantsOnly(_ mod: String) -> Bool {
        let root = Ruleset.modsDirectory.appendingPathComponent(mod), fm = FileManager.default
        if ((try? fm.contentsOfDirectory(atPath: root.path)) ?? []).contains(where: { $0.hasSuffix(".atlas") }) { return false }
        guard let files = try? fm.contentsOfDirectory(atPath: root.appendingPathComponent("jsons").path) else { return false }
        return files == ["ModOptions.json"]
    }
    /// Unciv ModCheckTab.getBaseForMod
    private static func modCheckBaseFor(_ mod: String) -> String? {
        // 5.0.10: a "Mod requires [X]" that names a base ruleset goes before the audiovisual guess
        for u in Ruleset.modOptionUniques(of: mod) where u.pattern == "Mod requires []" {
            if let base = Ruleset.baseRulesets.first(where: { Ruleset.modNameFilter($0, u.param(0)) }) { return base }
        }
        if isBaseRuleset(mod) || Ruleset.isAudioVisualMod(mod) || isConstantsOnly(mod) { return modCheckWithoutBase }
        if !Ruleset.modOptionUniques(of: mod).contains(where: { $0.pattern == "Mod requires []" }) { return nil }
        return Ruleset.baseRulesets.first { meetsBaseRequirements(mod, base: $0) }
    }
    /// Unciv ModCheckTab.shouldCheckMod
    private static func modCheckShould(_ mod: String, base: String) -> Bool {
        if isBaseRuleset(mod) { return base == modCheckWithoutBase }
        if Ruleset.isAudioVisualMod(mod) { return true }
        // a ModRequires naming no ruleset there is (UniqueParameterType.ModName's error) is checked all the same
        let names = Ruleset.builtinBaseRulesets + Ruleset.availableMods()
        if Ruleset.modOptionUniques(of: mod).contains(where: { u in u.pattern == "Mod requires []" && !names.contains { Ruleset.modNameFilter($0, u.param(0)) } }) { return true }
        return meetsBaseRequirements(mod, base: base == modCheckWithoutBase ? "" : base)   // -none-: an empty Ruleset
    }
    /// Unciv ModCompatibility.meetsBaseRequirements(mod, baseRuleset): not incompatible with the base, and every
    /// ModRequires met by the base or by another extension mod
    private static func meetsBaseRequirements(_ mod: String, base: String) -> Bool {
        let uniques = Ruleset.modOptionUniques(of: mod)
        let incompatible = uniques.contains { $0.pattern == "Mod is incompatible with []" && Ruleset.modNameFilter(base, $0.param(0)) }
            || Ruleset.modOptionUniques(of: base).contains { $0.pattern == "Mod is incompatible with []" && Ruleset.modNameFilter(mod, $0.param(0)) }
        if incompatible { return false }
        let others = Ruleset.availableMods().filter { $0 != mod && !Ruleset.isBaseRulesetMod($0) }
        for u in uniques where u.pattern == "Mod requires []" {
            if Ruleset.modNameFilter(base, u.param(0)) { continue }
            if !others.contains(where: { Ruleset.modNameFilter($0, u.param(0)) }) { return false }
        }
        return true
    }
    /// Unciv: -none- checks the ruleset on its own (mod.getErrorList), a base checks the mod combined with it
    /// (RulesetCache.checkCombinedModLinks). An extension mod checked with "-none-" is read alone (`Ruleset(named:alone:)`)
    /// and checked without the ruleset-specific checks.
    static func modCheckErrors(_ mod: String, base: String) -> [RulesetError] { modCheckRun(mod, base: base).lines }
    /// modCheckErrors and the ruleset the check read (ModCheckTab's combinedRuleset: the mod itself for "-none-")
    static func modCheckRun(_ mod: String, base: String) -> (lines: [RulesetError], ruleset: Ruleset?) {
        // -none- asks for the misspelling hints (`mod.getErrorList(tryFixUnknownUniques = true)`, ModCheckTab.kt:179-180),
        // a combined check does not
        let tryFix = base == modCheckWithoutBase
        if isBaseRuleset(mod) { return RulesetValidator.check(base: mod, tryFixUnknownUniques: tryFix) }
        // -none-: the extension mod read alone and checked by the non-base RulesetValidator (getErrorList); a base: the mod
        // combined with it (checkCombinedModLinks)
        return RulesetValidator.check(mod: mod, base: tryFix ? nil : base, rulesetSpecific: !tryFix, tryFixUnknownUniques: tryFix)
    }
    /// Unciv ModCheckTab.addModResult: "Autoupdate mod uniques" when the mod has a folder (not a shipped ruleset), the check
    /// found something and UniqueAutoUpdater.getDeprecatedReplaceableUniques(mod, combinedRuleset) has replacements for it -
    /// the mod on its own and the ruleset this check ran on (the mod itself for "-none-", else the mod on `base`)
    private static func modReplaceableUniques(_ mod: String, base: String, checked: Ruleset?) -> [String: String] {
        guard !Ruleset.builtinBaseRulesets.contains(mod) else { return [:] }
        return UniqueDeprecation.modCheckReplaceable(mod: mod, base: base == modCheckWithoutBase ? nil : base, checked: checked)
    }
    /// Unciv ModCheckTab's `combinedRuleset` of a checked mod (ModCheckTab.kt:177-184), what openUniqueBuilder gives the
    /// UniqueBuilderScreen: the mod itself (RulesetCache[mod], read alone) when it was checked without a base, else the mod
    /// combined with that base (RulesetCache.checkCombinedModLinks' getComplexRuleset) - the mod alone if that fails
    static func uniqueBuilderRuleset(_ mod: String, base: String) -> Ruleset? {
        let builtin = Ruleset.builtinBaseRulesets.contains(mod)
        if base != modCheckWithoutBase && !builtin, let combined = try? Ruleset(named: base, mods: [mod]) { return combined }
        return builtin || Ruleset.isBaseRulesetMod(mod) ? try? Ruleset(named: mod) : try? Ruleset(named: mod, alone: true)
    }
    /// Unciv ModCheckTab.autoUpdateUniques: rewrite the mod's files, the toast "Uniques updated!", and the check again
    private func autoUpdateUniques(_ mod: String, _ replaceable: [String: String]) {
        UniqueDeprecation.autoupdate(modRoot: Ruleset.modsDirectory.appendingPathComponent(mod), replaceable)
        modToast = L("Uniques updated!")
        runModCheck()
    }

    /// Unciv RulesetErrorSeverity.iconName (RulesetErrorList.kt:15-24): OK the checkmark, both warnings and ErrorOptionsOnly
    /// the exclamation mark, Error the stop sign - each one our own drawing of that sign
    static func severityIconName(_ s: RulesetErrorSeverity) -> String {
        switch s { case .OK: return "ModCheckCheckmark"; case .WarningOptionsOnly, .Warning, .ErrorOptionsOnly: return "ModCheckExclamationMark"; case .Error: return "ModCheckStop" }
    }
    private static func severityColor(_ s: RulesetErrorSeverity) -> Color {
        switch s { case .OK: return .green; case .WarningOptionsOnly, .Warning: return .yellow; case .ErrorOptionsOnly: return .orange; case .Error: return .red }
    }

    /// Unciv ModCheckTab: "Reload mods", a search field once there are more than 10 rulesets, and one collapsed expander per mod
    /// headed by its severity, listing the lines in their severity colour, with "Copy to clipboard" when something is wrong.
    private var modErrors: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Spacer().frame(width: 30)
                Spacer()
                Button(L("Reload mods")) { runModCheck() }.buttonStyle(ThemedButtonStyle(compact: true))
                Spacer()
                ProgressView().tint(Color.red).opacity(modChecking ? 1 : 0).frame(width: 30)
            }
            if Ruleset.availableMods().count + 2 > 10 {   // Unciv: RulesetCache.size > 10 (the two base rulesets count)
                TextField(L("Search mods"), text: $modSearch).textFieldStyle(.roundedBorder).font(Theme.body)
            }
            // Unciv: "Check extension mods based on:" - the two special entries, then RulesetCache.getSortedBaseRulesets
            selectBox("Check extension mods based on:", [Self.modCheckWithoutBase, Self.modCheckDynamicBase] + Ruleset.baseRulesets,
                      selected: modCheckBase) { modCheckBase = $0; runModCheck() }
            // Unciv: the loading errors' table first in the results, each line a label half the stage wide
            if !modLoadErrors.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(modLoadErrors.enumerated()), id: \.offset) { _, line in
                        Text(line).font(Theme.small).foregroundStyle(Theme.cream).fixedSize(horizontal: false, vertical: true)
                            .frame(width: stageWidthPoints / 2, alignment: .leading)   // `.width(stage.width / 2)` (ModCheckTab.kt:150)
                    }
                }.frame(maxWidth: .infinity)
            }
            ForEach(modResults.filter { modSearch.isEmpty || $0.mod.localizedCaseInsensitiveContains(modSearch) }, id: \.mod) { result in
              if let errors = result.errors {
                let result = (mod: result.mod, errors: errors)
                let worst = RulesetValidator.finalSeverity(result.errors)
                Panel(padding: 8) {
                    VStack(alignment: .leading, spacing: 6) {
                        Button {
                            if openMods.contains(result.mod) { openMods.remove(result.mod) } else { openMods.insert(result.mod) }
                        } label: {
                            HStack {
                                // ModCheckTab.addModResult (ModCheckTab.kt:264-267): RulesetErrorSeverity.iconName tinted CHARCOAL,
                                // surroundWithCircle(30, color = severity.color) - the icon 0.75 of the circle (IconCircleGroup.kt:26).
                                // The marks are our own white-silhouette drawings (Assets: ModCheckCheckmark, ModCheckExclamationMark,
                                // ModCheckStop), template images tinted as Unciv tints its white OtherIcons
                                Image(OptionsView.severityIconName(worst)).renderingMode(.template).resizable().scaledToFit()
                                    .foregroundStyle(Color(red: 0x11 / 255, green: 0x11 / 255, blue: 0x11 / 255)).frame(width: 22.5, height: 22.5)
                                    .frame(width: 30, height: 30).background(Circle().fill(OptionsView.severityColor(worst)))
                                Text(result.mod).font(Theme.heading(14)).foregroundStyle(Theme.cream)
                                Spacer()
                                Image(systemName: openMods.contains(result.mod) ? "chevron.up" : "chevron.down").foregroundStyle(Theme.gold)
                            }.contentShape(Rectangle())
                        }.buttonStyle(.uncivPlain)
                        if openMods.contains(result.mod) {
                            // ModCheckTab.addModResult (:273-275): "Open unique builder" first in every checked mod's expander
                            Button(L("Open unique builder")) {
                                uniqueBuilderRuleset = Self.uniqueBuilderRuleset(result.mod, base: modCheckedBase[result.mod] ?? Self.modCheckWithoutBase)
                            }.buttonStyle(ThemedButtonStyle(compact: true))
                            if let replaceable = modReplaceable[result.mod], !replaceable.isEmpty {
                                Button(L("Autoupdate mod uniques")) { autoUpdateUniques(result.mod, replaceable) }.buttonStyle(ThemedButtonStyle(compact: true))
                            }
                            // `it.add(label).width(stage.width / 2)`, wrapped (ModCheckTab.kt:283-288)
                            ForEach(result.errors) { e in
                                Text(e.text).font(Theme.small).foregroundStyle(OptionsView.severityColor(e.severity)).fixedSize(horizontal: false, vertical: true)
                                    .frame(width: stageWidthPoints / 2, alignment: .leading)
                            }
                            if worst != .OK {
                                Button(L("Copy to clipboard")) { UIPasteboard.general.string = result.errors.map(\.text).joined(separator: "\n") }.buttonStyle(ThemedButtonStyle(compact: true))
                            }
                        }
                    }
                }
              } else {
                // Unciv addDisabledPlaceholder: greyed box, a question mark and the name, the reason as a tooltip
                HStack(spacing: 10) {
                    ArtIcon(name: "Question", folder: "OtherIcons", fallback: "questionmark", size: 33)   // OtherIcons/Question, setSize(33f)
                    Text(result.mod).font(Theme.heading(14)).foregroundStyle(Color(white: 0.75))
                    Spacer()
                }
                .padding(8)
                .background(RoundedRectangle(cornerRadius: Theme.R.row).fill(Color(white: 0.25).opacity(0.6)))
                .help(L("Requirements could not be determined.\nChoose a base to check this Mod."))
              }
            }
        }
        // Unciv ModCheckTab.activated runs the check, deactivated cancels it (ModCheckTab.kt:111-117)
        .onAppear { if let m = StoreShots.modOpen { openMods.insert(m) }; runModCheck() }
        .onDisappear { cancelModCheck() }
        .onChange(of: modChecking) { _, busy in
            // the store shots' `--unique-builder <mod>`: the builder on the mod's checked ruleset, as its button opens it
            guard !busy, uniqueBuilderRuleset == nil, let m = StoreShots.uniqueBuilder, let base = modCheckedBase[m] else { return }
            uniqueBuilderRuleset = Self.uniqueBuilderRuleset(m, base: base)
            UniqueBuilderScreen.shotModifiers = StoreShots.uniqueBuilderModifiers
        }
    }

    // MARK: Debug

    /// Unciv DebugTab.unlockAllTechs: every missing tech for the current player, without the tech popups.
    private func unlockAllTechs(_ c: GameController) {
        guard !c.isProcessing else { return }   // Unciv canChangeState: the turn is being played on a clone
        let pid = c.state.playerId
        guard let i = c.state.civIndex(pid) else { return }
        for tech in c.state.rs.techs.keys.sorted() where !c.state.civs[i].techs.contains(tech) {
            c.state.addTechnology(civId: pid, tech: tech)
            if !c.state.civs[i].popupAlerts.isEmpty { c.state.civs[i].popupAlerts.removeLast() }
        }
        c.state.updateCivResources(pid)
        c.refresh()
    }

    /// Unciv DebugTab: the simulation controls (with a game), the map overlays, god mode, and the tech / resource cheats.
    private var debug: some View {
        Panel {
            VStack(alignment: .leading, spacing: 10) {
                if let c = controller {
                    // Unciv DebugTab.addSimulationControls
                    HStack {
                        // `DebugUtils.SIMULATE_UNTIL_TURN = simulateUntilTurns`, then `GUI.getWorldScreen().nextTurn()`: the turn's
                        // walk plays every civ - the humans too - until gameInfo.turns reaches it (GameState.isSimulation)
                        Button(L("Simulate until turn:")) {
                            guard let t = Int(simulateTurn.filter { !$0.isWhitespace }) else { simulateInvalid = true; return }
                            debugSimulateUntilTurn = t
                            simulateInvalid = false
                            c.endTurn()
                            // a turn that could not start (endTurn's guard) leaves no simulation waiting for the next Next Turn
                            if !c.isProcessing { debugSimulateUntilTurn = 0 }
                        }.buttonStyle(ThemedButtonStyle(compact: true))
                        TextField(L("Turn"), text: $simulateTurn).keyboardType(.numberPad).textFieldStyle(.roundedBorder).frame(width: 90)
                    }
                    if simulateInvalid { Text(L("This is not a valid integer!")).font(Theme.caption) }
                }
                // Unciv DebugTab: addCheckbox("Supercharged", DebugUtils::SUPERCHARGED) - read by every city's next stats update
                check(L("Supercharged"), { debugSupercharged }, { debugSupercharged = $0 })
                check(L("View entire map"), { UserSettings.debugVisibleMap }, { UserSettings.debugVisibleMap = $0; controller?.revealForDebug(); controller?.scene.resetTiles(); controller?.refresh() })
                check(L("Show coordinates on tiles"), { UserSettings.debugShowTileCoords }, { UserSettings.debugShowTileCoords = $0; controller?.refresh() })
                check(L("Show settler scores on tiles"), { UserSettings.debugShowSettlerScores }, { UserSettings.debugShowSettlerScores = $0; controller?.refresh() })
                // Unciv DebugTab: addCheckbox("Show tile image locations", DebugUtils::SHOW_TILE_IMAGE_LOCATIONS, updateWorld = true)
                check(L("Show tile image locations"), { debugShowTileImageLocations }, { debugShowTileImageLocations = $0; controller?.scene.resetTiles(); controller?.refresh() })
                if let c = controller {
                    check(L("God mode (current game)"), { c.state.settings.godMode }, { if !c.isProcessing { c.state.settings.godMode = $0 }; c.refresh() })
                }
                // Unciv DebugTab: addCheckbox("Save games compressed", UncivFiles::saveZipped) and ("Save maps compressed",
                // MapSaver::saveZipped) - the Unciv files ours writes: "Save to custom location" and the map editor's copy
                check(L("Save games compressed"), { SaveManager.saveZipped }, { SaveManager.saveZipped = $0 })
                check(L("Save maps compressed"), { MapStore.saveZipped }, { MapStore.saveZipped = $0 })
                // (Unciv's addSelectBox("Gdx Scene2D debug", SceneDebugMode.entries) before it outlines libGDX's actors and
                // tables under the pointer, with StageMouseOverDebug's overlay - a tool for Scene2D layouts, which this
                // port has none of: n/a, see MIRROR)
                // Unciv DebugTab: addSelectBox("Show long-press indicators", LongPressIndicatorSetting.entries)
                selectBox("Show long-press indicators", UserSettings.longPressIndicatorSettings, selected: UserSettings.longPressIndicatorSetting) { UserSettings.longPressIndicatorSetting = $0; tick += 1 }
                // Unciv DebugTab: addSlider("Unique misspelling threshold", RulesetCache.uniqueMisspellingThreshold, 0.0, 0.5, 0.05)
                sliderRow(L("Unique misspelling threshold"), value: Binding(get: { UniqueTypeInfo.misspellingThreshold }, set: { UniqueTypeInfo.misspellingThreshold = $0; tick += 1 }),
                          range: 0...0.5, step: 0.05)
                if let c = controller {
                    Button(L("Unlock all techs")) { unlockAllTechs(c); refresh() }.buttonStyle(ThemedButtonStyle(compact: true)).frame(maxWidth: .infinity)
                    Button(L("Get all strategic resources")) { c.grantStrategicResourcesForDebug(); refresh() }.buttonStyle(ThemedButtonStyle(compact: true)).frame(maxWidth: .infinity)
                }
                // Unciv DebugTab: "Load online multiplayer game as hotseat from clipboard", colspan(2), with or without a game
                Button(L("Load online multiplayer game as hotseat from clipboard")) { loadAsHotseatFromClipboard() }
                    .buttonStyle(ThemedButtonStyle(compact: true)).frame(maxWidth: .infinity)
                // (Unciv 5.0.1, fd9786cc6: "Update Mod categories" would stand here, on Desktop only - not on a phone)
                // Unciv DebugTab: addSeparator(), the "negative" "* Crash Unciv! *" that throws
                // UncivShowableException("Intentional crash") - the stage's crash handling shows CrashScreen in place of the
                // screens (UncivGame.handleUncaughtThrowable) - colspan(2), addSeparator() (DebugTab.kt:69-73)
                Divider2()
                Button(L("* Crash Unciv! *")) { onClose(); CrashReport.handleUncaught(name: "UncivShowableException", reason: "Intentional crash") }
                    .buttonStyle(ThemedButtonStyle(destructive: true, compact: true)).frame(maxWidth: .infinity)
                Divider2()
            }
        }
    }

    /// Unciv DebugTab.loadAsHotseatFromClipboard (DebugTab.kt:118-133): the clipboard's text, trimmed, read as a game
    /// (UncivFiles.gameInfoFromString - ours SaveManager.loadFromClipboard, zipped or not), `isOnlineMultiplayer = false`,
    /// loaded as the load screen loads one, and the options close; a failure is a ToastPopup of the exception's message,
    /// else its class name
    private func loadAsHotseatFromClipboard() {
        if let c = controller, c.isProcessing { return }   // the load would rebuild the ruleset the turn's thread is reading
        do {
            let g = try SaveManager.loadFromClipboard()
            g.settings.isOnline = false
            onLoadGame?(g)
            onClose()
        } catch {
            modToast = (error as? LocalizedError)?.errorDescription ?? String(describing: type(of: error))
        }
    }
}

extension JavaNetURL.Failure {
    /// The server address field's red label. Departure (MIRROR "The Multiplayer tab's untranslated texts"): Unciv sets
    /// ex.message without tr() (MultiplayerTab.kt:121), English in every language; ours translates a URISyntaxException's
    /// reason ("<reason> at index [index]: [address]", "<reason>: [address]" for one without an index), the index and the
    /// address put in as they are (L(_:verbatim:)), where Unciv 4X's own strings have the language (English otherwise,
    /// Unciv's words). The URL handler's failures (a port Integer.parseInt refuses, "Invalid port number :-5") carry the
    /// text they were given and are shown as the JVM writes them.
    var shownMessage: String {
        if input.isEmpty { return message }
        if index > -1 { return L(reason + " at index [index]: [address]", verbatim: "\(index)", input) }
        return L(reason + ": [address]", verbatim: input)
    }
}
