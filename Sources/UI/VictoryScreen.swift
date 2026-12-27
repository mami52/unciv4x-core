// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI

/// Unciv VictoryScreen: Our status, Global status, Rankings, Demographics, Charts.
struct VictoryScreen: View {
    @ObservedObject var controller: GameController
    /// Unciv displayWonOrLost's rightSideButton "Start new game"
    var onNewGame: (() -> Void)? = nil
    @State private var tab: String   // Unciv VictoryScreen opens on page 0, "Our status"
    /// The Replay page object's slider value, kept while this screen is open (VictoryScreenReplay lives as long as the screen)
    @State private var replayTurn: Double? = nil
    @State private var chartType = "Score"
    @State private var chartCiv: Int? = nil
    /// VictoryScreenCharts.zoomAtX, a field of the Charts page object: kept over tab changes while the screen is open
    @State private var chartZoom: ClosedRange<Int>? = nil
    /// Unciv VictoryTabs.Illustration.isHidden, asked once when the screen is built (VictoryScreen.kt:58-61, 96-100): the
    /// mods' image files are looked up here, not on every redraw
    @State private var illustrationsShown: Bool
    /// Unciv `worldScreen.stage.width` in our points (VictoryScreenOurVictory.kt:19); 0 off the virtual canvas
    @Environment(\.stageWidth) private var envStageWidth
    /// StoreShots' `victory` scene: the page `--entry` names, if any
    static var shotTab: String? = nil
    init(controller: GameController, onNewGame: (() -> Void)? = nil) {
        self.controller = controller
        self.onNewGame = onNewGame
        _tab = State(initialValue: VictoryScreen.shotTab ?? (controller.selectedCiv.isSpectator ? "Global status" : "Our status"))
        _illustrationsShown = State(initialValue: VictoryIllustrations.enablePage(VictoryScreen.enabledVictories(controller.state)))
    }
    /// Unciv VictoryScreen.playerCiv - `worldScreen.selectedGameView.civView.getCiv()` (VictoryScreen.kt:39), the civ every
    /// page is seen as (VictoryScreenOurVictory, GlobalVictory, CivRankings, Demographics, Charts' viewingCiv): the
    /// viewing civ, or for a spectator the civ whose unit or city is selected (WorldScreen.selectedCiv)
    private var viewer: Civilization { controller.selectedCiv }
    private var tabs: [String] {
        let s = controller.state, p = viewer
        let won = s.victoryData != nil   // Unciv gates the stats pages on the recorded victory, not on the game-over popup
        let stats = p.isSpectator || won || s.settings.showCivilizationStats
        var t: [String] = p.isSpectator ? [] : ["Our status"]
        t.append("Global status")
        // Unciv VictoryTabs.Illustration (VictoryScreen.kt:58-61): hidden unless a shown victory has its images
        if illustrationsShown { t.append("Illustration") }
        if stats && (p.isSpectator || s.settings.showDemographics || won) { t.append("Demographics") }
        if stats && (p.isSpectator || s.settings.showRankings || won) { t.append("Rankings") }
        // Unciv VictoryTabs.Charts.isHidden: a spectator (who records no history of its own) sees it once any civ has
        // two history rows, whatever victoryData says; anyone else needs their own two rows and the settings, or a victory
        let chartsShown = p.isSpectator
            ? s.civs.contains { $0.statsHistory.count >= 2 }
            : won || (p.statsHistory.count >= 2 && s.settings.showCivilizationStats && s.settings.showCharts)
        if chartsShown { t.append("Charts") }
        // Unciv VictoryTabs.Replay.isHidden: `!isSpectator() && victoryData == null && isAlive() && gameInfo.turns < 5`
        if s.uncivTurns >= 5 || won || p.isSpectator || s.isDefeated(p) { t.append("Replay") }
        return t
    }

    /// Unciv VictoryScreen init: displayWinner once a victory is recorded, displayWonOrLost(defeatString) for a defeated player
    private var endTexts: [String]? {
        let s = controller.state
        if let v = s.victoryData, let winner = s.civ(v.winningCiv) {
            let def = s.rs.victory(v.victoryType)
            return winner.id == viewer.id
                ? [LI("You have won a [\(v.victoryType)] Victory!"), LI(def?.victoryString ?? VictoryDef.defaultVictoryString)]
                : [LI("[\(winner.nation)] has won a [\(v.victoryType)] Victory!"), LI(def?.defeatString ?? VictoryDef.defaultDefeatString)]
        }
        if s.isDefeated(viewer) { return [LI(VictoryDef.defaultDefeatString)] }
        return nil
    }
    /// Unciv VictoryScreen init (VictoryScreen.kt:123-129, 165-181), every time the screen opens: with a recorded victory the
    /// victory's own Victory / Defeat track (prefix and suffix must match), else the nation's - Victory then Theme for the
    /// winner, Defeat for the others; a defeated player with no victory recorded, the nation's Defeat track
    private func chooseEndMusic() {
        let s = controller.state, music = MusicController.shared, nation = viewer.nation
        if let v = s.victoryData, let winner = s.civ(v.winningCiv) {
            let won = winner.id == viewer.id
            let mood = won ? MusicMood.victory : MusicMood.defeat
            if !music.chooseTrack(prefix: s.rs.victory(v.victoryType)?.name ?? "", suffix: mood, flags: [.prefixMustMatch, .suffixMustMatch]) {
                _ = music.chooseTrack(prefix: nation, suffixes: won ? [MusicMood.victory, MusicMood.theme] : [MusicMood.defeat], flags: .suffixMustMatch)
            }
        } else if s.isDefeated(viewer) {
            _ = music.chooseTrack(prefix: nation, suffix: MusicMood.defeat, flags: .suffixMustMatch)
        }
    }
    /// Unciv displayWonOrLost closeButton "One more turn...!": oneMoreTurnMode, then back to the map
    private func oneMoreTurn() {
        controller.state.oneMoreTurnMode = true
        controller.state.outcome = nil
        controller.showVictory = false
        controller.refresh()
    }

    var body: some View {
        let s = controller.state
        let end = endTexts
        VStack(spacing: 0) {
            // Unciv VictoryScreen has no title. The TabbedPager's header row carries the tabs, each its VictoryScreenIcons/<tab>
            // image before the caption (:104-114), under them its separator; "{Difficulty}: …" floats at the row's left and
            // "{Game Speed}: …" with (Time victory only) "{Max Turns}: …" stacked at its right - or, when the three would
            // overlap, they join the header's horizontal scrolling at either end of the tabs (VictoryScreen.kt:136-162)
            ThemedSheet("", onClose: { if end != nil { oneMoreTurn() } else { controller.showVictory = false } }) {
                switch tab {
                case "Our status": ourStatus(s)
                case "Global status": globalStatus(s)
                case "Illustration": VictoryIllustrationsPage(controller: controller, shown: enabledVictories)
                case "Rankings": rankings(s)
                case "Demographics": demographics(s)
                case "Replay": ReplayView(controller: controller, savedTurn: $replayTurn)
                default: charts(s)
                }
            }
            .header(ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 10) { difficultyLabel(s); Spacer(minLength: 10); tabButtons; Spacer(minLength: 10); speedPanel(s) }
                ScrollView(.horizontal) {
                    HStack(alignment: .center, spacing: 10) { difficultyLabel(s); tabButtons; speedPanel(s) }
                }
                .scrollIndicators(.visible)
            })
            // Unciv PickerScreen bottom: the description label, the close button as "One more turn...!", "Start new game"
            if let end {
                HStack(alignment: .center, spacing: 12) {
                    InlineIcons.text(end.joined(separator: "\n"), size: 12).font(Theme.caption)   // descriptionLabel.setText(it.tr()): with tr()'s icons
                        .foregroundStyle(Theme.cream).frame(maxWidth: .infinity, alignment: .leading)
                    Button(L("One more turn...!")) { oneMoreTurn() }.buttonStyle(ThemedButtonStyle(compact: true))
                    // (not while the next turn runs on its clone: the new-game screen rebuilds the shared ruleset the turn's
                    // thread reads, as the menu's Start new game waits for it)
                    Button(L("Start new game")) { onNewGame?() }.buttonStyle(ThemedButtonStyle(filled: true)).disabled(controller.isProcessing)
                }
                .padding(.horizontal, 16).padding(.vertical, 10)
                .background(Theme.panelDark)
            }
        }
        // Unciv VictoryScreen init: worldScreen.autoPlay.stopAutoPlay(), and the music of the end (chooseEndMusic)
        .onAppear { controller.stopAutoPlay(); chooseEndMusic(); VictoryScreen.shotTab = nil }   // (the shot's page is read by every init until it shows)
        .screenShown("victory")
    }

    private var tabButtons: some View {
        HStack(spacing: 6) { ForEach(tabs, id: \.self) { t in
            Button { tab = t } label: {
                // our painted HudIcons for the tabs (VictoryScreen.tabArt), the SF Symbol where one is missing
                if let img = Art.shared.image(VictoryScreen.tabArt(t), folder: "HudIcons") {
                    HStack(spacing: 6) { Image(uiImage: img).resizable().interpolation(.medium).scaledToFit().frame(width: 20, height: 20); Text(L(t)) }
                } else { Label(L(t), systemImage: VictoryScreen.tabIcon(t)) }
            }.buttonStyle(ThemedButtonStyle(filled: tab == t, compact: true))
        } }
    }
    private func difficultyLabel(_ s: GameState) -> some View {
        Text("\(L("Difficulty")): \(L(s.settings.difficulty))").font(Theme.caption).foregroundStyle(Theme.cream).fixedSize()
    }
    private func speedPanel(_ s: GameState) -> some View {
        VStack(alignment: .trailing, spacing: 5) {
            Text("\(L("Game Speed")): \(L(s.settings.speed))").font(Theme.caption).foregroundStyle(Theme.cream)
            if s.settings.victoryTypes.contains("Time") { Text("\(L("Max Turns")): \(Translations.shared.numberTr(s.settings.maxTurns))").font(Theme.caption).foregroundStyle(Theme.cream) }
        }
        .fixedSize()
    }

    /// Our painted stand-ins for Unciv's VictoryScreenIcons/<VictoryTabs.name> (HudIcons)
    static func tabArt(_ tab: String) -> String {
        switch tab {
        case "Our status": return "OurStatus"
        case "Global status": return "GlobalStatus"
        case "Demographics": return "Demographics"
        case "Rankings": return "Rankings"
        case "Charts": return "Charts"
        case "Illustration": return "Illustration"
        default: return "Replay"
        }
    }
    /// Unciv VictoryScreenIcons/<VictoryTabs.name>: we ship none of those images, so the nearest SF Symbol stands in
    static func tabIcon(_ tab: String) -> String {
        switch tab {
        case "Our status": return "flag.fill"
        case "Global status": return "globe"
        case "Demographics": return "person.3.fill"
        case "Rankings": return "list.number"
        case "Charts": return "chart.xyaxis.line"
        case "Illustration": return "photo.on.rectangle"
        default: return "play.circle"   // Replay
        }
    }

    private var enabledVictories: [VictoryDef] { VictoryScreen.enabledVictories(controller.state) }
    static func enabledVictories(_ s: GameState) -> [VictoryDef] { s.rs.victories.filter { !$0.hiddenInVictoryScreen && s.settings.victoryTypes.contains($0.name) } }

    // MARK: Our status (VictoryScreenOurVictory)
    /// Unciv VictoryScreenOurVictory: one column per victory side by side - the header row of "[x] Victory" labels
    /// with a grey separator under it, the milestone buttons top-aligned under each, then a row of the victories'
    /// victoryScreenHeader labels wrapped at a fifth of the stage (VictoryScreenOurVictory.kt:26-40)
    private func ourStatus(_ s: GameState) -> some View {
        let me = viewer
        let vs = enabledVictories
        return ScrollView(.horizontal, showsIndicators: false) {
            // `defaults().pad(10f)`: 10 around every cell, 20 between columns (VictoryScreenOurVictory.kt:27-40,
            // VictoryScreenGlobalVictory.kt:27-40), Theme.stage
            Grid(alignment: .top, horizontalSpacing: Theme.stage(20), verticalSpacing: Theme.stage(10)) {
                GridRow { ForEach(vs) { v in Text(L("[\(v.name)] Victory")).font(Theme.heading(16)).foregroundStyle(Theme.gold).fixedSize().padding(Theme.stage(10)) } }   // .pad(10f)
                Divider2()   // header.addSeparator(Color.GRAY)
                GridRow {
                    ForEach(vs) { v in
                        // Unciv VictoryScreenOurVictory.getColumn: each milestone's (done/total) header, and under the
                        // one being worked on, Milestone.getVictoryScreenButtons' buttons for its single steps - every one the
                        // same text button (getMilestoneButton), tinted when achieved, grey otherwise
                        VStack(spacing: Theme.stage(10)) {   // getColumn: `table.defaults().space(10f)`
                            ForEach(Array(MilestoneProgress.column(s, v, for: me).enumerated()), id: \.offset) { _, row in
                                Text(row.text).font(Theme.caption).foregroundStyle(row.done ? Theme.cream : Theme.creamDim).multilineTextAlignment(.center)
                                    .padding(.horizontal, 10).padding(.vertical, 6)
                                    .background(RoundedRectangle(cornerRadius: Theme.R.chip).fill(row.done ? Theme.good.opacity(0.25) : Theme.fill))
                                    .overlay(RoundedRectangle(cornerRadius: Theme.R.chip).stroke(Theme.hairline, lineWidth: 1))
                            }
                        }
                    }
                }
                GridRow {
                    ForEach(vs) { v in
                        Text(L(v.victoryScreenHeader)).font(Theme.small).foregroundStyle(Theme.creamDim).multilineTextAlignment(.center)
                            .frame(width: (envStageWidth > 0 ? envStageWidth : Theme.canvasWidth) / 5).fixedSize(horizontal: false, vertical: true)   // `width(stageWidth / 5)`
                    }
                }
            }
            .padding(Theme.stage(10))
        }
    }

    // MARK: Global status (VictoryScreenGlobalVictory)
    /// Unciv VictoryScreenGlobalVictory: the major civs `sortedWith(compareBy { it.isDefeated() }.thenBy {
    /// it.victoryManager.amountMilestonesCompleted(victory) })` - stable, defeated ones last - where
    /// VictoryManager.amountMilestonesCompleted counts the milestones in order and stops at the first one not completed
    /// (VictoryManager.kt:154-163): a civ that has a later milestone but not the first counts none. (isAlive stands in for
    /// !isDefeated(); Unciv's `victory in getAvailableVictories()` filter reads a victory's OnlyAvailable/Unavailable uniques,
    /// which no shipped ruleset gives a victory and VictoryDef does not load.)
    nonisolated static func globalRanking(_ majors: [Civilization], milestones: [String], completed: (String, Civilization) -> Bool) -> [Civilization] {
        func amountMilestonesCompleted(_ civ: Civilization) -> Int { milestones.prefix { completed($0, civ) }.count }
        return majors.enumerated()
            .map { entry in (civ: entry.element, key: (entry.element.isAlive ? 0 : 1, amountMilestonesCompleted(entry.element), entry.offset)) }
            .sorted { $0.key < $1.key }.map(\.civ)
    }
    /// Unciv VictoryScreenGlobalVictory: the victories side by side - "[x] Victory" headers over a grey separator,
    /// each column the ranked major civs (VictoryScreenGlobalVictory.kt:26-50)
    private func globalStatus(_ s: GameState) -> some View {
        let vs = enabledVictories
        return ScrollView(.horizontal, showsIndicators: false) {
            // `defaults().pad(10f)`: 10 around every cell, 20 between columns (VictoryScreenOurVictory.kt:27-40,
            // VictoryScreenGlobalVictory.kt:27-40), Theme.stage
            Grid(alignment: .top, horizontalSpacing: Theme.stage(20), verticalSpacing: Theme.stage(10)) {
                GridRow { ForEach(vs) { v in Text(L("[\(v.name)] Victory")).font(Theme.heading(16)).foregroundStyle(Theme.gold).fixedSize().padding(Theme.stage(10)) } }   // .pad(10f)
                Divider2()   // header.addSeparator(Color.GRAY)
                GridRow {
                    ForEach(vs) { v in
                        let sorted = VictoryScreen.globalRanking(s.civs.filter { $0.isMajor }, milestones: v.milestones) { s.milestoneCompleted($0, by: $1) }
                        // `defaults().pad(10f)`, each a VictoryScreenCivGroup(civ, buttonText, playerCiv) - the "\n" separator - `.fillX()`
                        VStack(spacing: Theme.stage(20)) {
                            ForEach(sorted) { c in
                                // Unciv VictoryScreenGlobalVictory: the civ's next milestone with its (done/total) progress
                                let next = v.milestones.first { !s.milestoneCompleted($0, by: c) }
                                civGroup(s, c, separator: "\n", info: next.map { MilestoneProgress.header(s, $0, for: c, completed: false) } ?? L("Done!"))
                            }
                        }
                        // no fixed width of its own: the Grid gives every cell its column's width (Unciv's equalizeColumns
                        // of header and body), and each group fills it (`.fillX()`)
                        .padding(Theme.stage(10))
                    }
                }
            }
            .padding(Theme.stage(10))
        }
    }

    /// Unciv VictoryScreen.canViewCivStats - which civs the Rankings and Charts pages list at all; it does not
    /// decide whether a listed civ's name and value show (labelKnown does).
    private func canView(_ s: GameState, _ c: Civilization) -> Bool { s.victoryData != nil || viewer.isSpectator || !s.settings.hideOtherCivilizationStats || c.id == viewer.id }
    /// Unciv VictoryScreenCivGroup labelText: the civ's name (and its value) only when the viewer knows it, is it,
    /// the civ is defeated or the viewer is - otherwise Constants.unknownNationName ("???") alone, with no value.
    /// (isAlive stands in for Unciv's !isDefeated().)
    private func labelKnown(_ s: GameState, _ c: Civilization) -> Bool {
        let me = viewer
        return me.metCivs.contains(c.id) || c.id == me.id || !c.isAlive || !me.isAlive
    }
    /// Unciv VictoryScreenCivGroup.getCivImageAndColors / LineChart.useActualColor: the nation's own portrait and
    /// colours for a spectator, a defeated civ, the viewer itself, a civ it knows, once the viewer is defeated or
    /// has won (victoryManager.hasWon) - otherwise a grey stand-in.
    private func actualColor(_ s: GameState, _ c: Civilization) -> Bool {
        let me = viewer
        return me.isSpectator || !c.isAlive || c.id == me.id || me.metCivs.contains(c.id) || !me.isAlive || s.victoryTypeAchieved(me) != nil
    }
    /// Unciv VictoryScreenCivGroup (VictoryScreenCivGroup.kt:58-97): the civ's image, then its label (padLeft 10, centred)
    /// in getCivImageAndColors' text colour, on the rounded-edge background (roundedEdgeRectangleShape) in its background
    /// colour - a defeated civ under GREYED_OUT the DisbandUnit icon, LIGHT_GRAY and CHARCOAL; a civ the viewer may see
    /// (actualColor) its portrait, the nation's outer colour and its inner one (CHARCOAL without one, Nation.kt:157);
    /// otherwise a stand-in portrait, LIGHT_GRAY and CHARCOAL. The label is the civ's translated name, followed by the
    /// separator and the additional info when there is some, or Constants.unknownNationName (labelKnown). The colours are
    /// the nation's own and Unciv's, our shape.
    /// Unciv VictoryScreenCivGroup: the portrait `size(30f)`, the label `padLeft(10f)` (VictoryScreenCivGroup.kt:67-75), Theme.stage
    private func civGroup(_ s: GameState, _ c: Civilization, separator: String, info: String, greyedOut: Bool = true, size: CGFloat = Theme.stage(30)) -> some View {
        let label = labelKnown(s, c) ? (info.isEmpty ? L(c.nation) : L(c.nation) + separator + info) : "???"
        let disbanded = !c.isAlive && greyedOut
        let actual = !disbanded && actualColor(s, c)
        let nation = actual ? c.nationDef : nil
        let background = nation.map { Color(uiColor: UIColor(rgb: $0.outerColor)) } ?? Self.lightGray
        let text = nation?.innerColor.map { Color(uiColor: UIColor(rgb: $0)) } ?? Self.charcoal
        return HStack(spacing: Theme.stage(10)) {
            if disbanded { ArtIcon(name: "DisbandUnit", folder: "OtherIcons", fallback: "xmark", size: size) }
            else if let n = nation { NationBadge(nation: n, size: size) }
            else { RandomNationBadge(size: size) }   // ImageGetter.getRandomNationPortrait(30f)
            Text(label).font(Theme.caption).foregroundStyle(text).multilineTextAlignment(.center).fixedSize()   // a Label is never cut
        }
        .padding(.horizontal, 10).padding(.vertical, 5)
        .frame(maxWidth: .infinity)   // `.fillX()` in its column
        .background(RoundedRectangle(cornerRadius: size / 2 + 5, style: .continuous).fill(background))
    }
    private static let lightGray = Color(white: 0xbf / 255)   // libGDX Color.LIGHT_GRAY
    private static let charcoal = Color(red: 0x11 / 255, green: 0x11 / 255, blue: 0x11 / 255)   // ImageGetter.CHARCOAL

    // MARK: Rankings (VictoryScreenCivRankings)
    /// Unciv VictoryScreenCivRankings: one column per RankingType side by side, its header - the category's image at
    /// 0.75 of the font size and its label - in the fixed header row over a gray separator (equalizeColumns), each column
    /// the major civs canViewCivStats lets us see as VictoryScreenCivGroups, 10 apart, sorted by name then by value
    /// (a defeated civ last)
    private func rankings(_ s: GameState) -> some View {
        let civs = s.civs.filter { $0.isMajor && canView(s, $0) }
        let cats = s.shownRankingTypes
        return ScrollView(.horizontal, showsIndicators: false) {
            // `defaults().pad(10f)`, each header `pad(10f)` (VictoryScreenCivRankings.kt:22-37), Theme.stage
            Grid(alignment: .topLeading, horizontalSpacing: Theme.stage(20), verticalSpacing: Theme.stage(10)) {
                GridRow {
                    ForEach(cats, id: \.self) { cat in
                        HStack(spacing: 2) {
                            if let icon = Self.rankingIcon(cat) { ArtIcon(name: icon.name, folder: icon.folder, fallback: "circle", size: 13).foregroundStyle(cat == "Score" ? Theme.danger : Theme.cream) }
                            Text(L(cat)).font(Theme.body).foregroundStyle(Theme.cream)
                        }
                    }
                }
                Rectangle().fill(Color.gray).frame(height: 1).gridCellUnsizedAxes(.horizontal)   // header.addSeparator(Color.GRAY)
                GridRow(alignment: .top) {
                    ForEach(cats, id: \.self) { cat in
                        let rows = civs.map { ($0, s.statForRanking($0, cat)) }.sorted { a, b in
                            let av = a.0.isAlive ? a.1 : Int.min, bv = b.0.isAlive ? b.1 : Int.min
                            return av != bv ? av > bv : a.0.nation < b.0.nation
                        }
                        // `defaults().space(10f)`, VictoryScreenCivGroup(civEntry, viewer): "{name}: {value}" - civEntry.value.tr(),
                        // nothing for a defeated civ - `.fillX()`
                        VStack(alignment: .leading, spacing: Theme.stage(10)) {
                            ForEach(rows, id: \.0.id) { row in civGroup(s, row.0, separator: ": ", info: row.0.isAlive ? Translations.shared.numberTr(row.1) : "") }
                        }.fixedSize(horizontal: true, vertical: false)
                    }
                }
            }.padding(Theme.stage(10))
        }
    }
    /// Unciv RankingType.getImage (Production, Gold, Happiness and Culture take theirs from the translated label's icon)
    private static func rankingIcon(_ cat: String) -> (name: String, folder: String)? {
        switch cat {
        case "Score": return ("Score", "OtherIcons")
        case "Population": return ("Population", "StatIcons")
        case "Growth": return ("Food", "StatIcons")
        case "Production", "Gold", "Happiness", "Culture": return (cat, "StatIcons")
        case "Territory": return ("Hexagon", "OtherIcons")
        case "Force": return ("Shield", "OtherIcons")
        case "Technologies": return ("Science", "StatIcons")
        case "Tiles Explored": return ("Scouting", "PromotionIcons")
        default: return nil
        }
    }

    // MARK: Demographics (VictoryScreenDemographics)
    /// Unciv VictoryScreenDemographics: a table with the categories as columns - the header row "Demographic" and each
    /// RankingType's image (0.75 of the font size) and label, each over its separator - and a row for each of Rank,
    /// Value (none for a defeated or non-major viewer), Best, Average and Worst. The values are the turn-start snapshots
    /// (statsHistory[gameInfo.turns], else the latest one, else the live value) of the major civs alive or the viewer,
    /// stably sorted by value descending.
    private func demographics(_ s: GameState) -> some View {
        let me = viewer
        let cats = s.shownRankingTypes
        let sortedByCat: [String: [(Civilization, Int)]] = Dictionary(uniqueKeysWithValues: cats.map { cat in
            (cat, s.civs.filter { $0.isMajor && ($0.isAlive || $0.id == me.id) }.map { c -> (Civilization, Int) in
                let snapshot = c.statsHistory[s.turn - 1] ?? c.statsHistory.max(by: { $0.key < $1.key })?.value
                return (c, snapshot?[cat] ?? s.statForRanking(c, cat))
            }.enumerated().sorted { $0.element.1 != $1.element.1 ? $0.element.1 > $1.element.1 : $0.offset < $1.offset }.map(\.element))
        })
        // RankLabels.entries, Value skipped when "playerCiv is not necessarily alive nor major"
        let rankLabels = ["Rank", "Value", "Best", "Average", "Worst"].filter { $0 != "Value" || (me.isAlive && me.isMajor) }
        return Panel(padding: 8) {
            ScrollView([.horizontal, .vertical], showsIndicators: false) {
                // the table's `defaults().pad(5f)`: 10 between cells and 5 round its edge; each header a Table of its own with
                // `defaults().pad(5f)`, its label 10 over its separator, the image `padRight(2f)` (VictoryScreenDemographics.kt:21,
                // 69-86), Theme.stage
                Grid(alignment: .center, horizontalSpacing: Theme.stage(10), verticalSpacing: Theme.stage(10)) {
                    GridRow {
                        VStack(spacing: Theme.stage(10)) { Text(L("Demographic")).font(Theme.body).foregroundStyle(Theme.cream); Divider2() }.fixedSize()
                        ForEach(cats, id: \.self) { cat in
                            VStack(spacing: Theme.stage(10)) {
                                HStack(spacing: Theme.stage(2)) {
                                    if let icon = Self.rankingIcon(cat) { ArtIcon(name: icon.name, folder: icon.folder, fallback: "circle", size: 13).foregroundStyle(cat == "Score" ? Theme.danger : Theme.cream) }
                                    Text(L(cat)).font(Theme.body).foregroundStyle(Theme.cream)
                                }
                                Divider2()
                            }.fixedSize()
                        }
                    }
                    ForEach(rankLabels, id: \.self) { rankLabel in
                        GridRow {
                            Text(L(rankLabel)).font(Theme.body).foregroundStyle(Theme.cream)
                            ForEach(cats, id: \.self) { cat in
                                let sorted = sortedByCat[cat] ?? []
                                switch rankLabel {
                                // Int.toLabel() = tr(): Number.tr in the game's language; indexOfFirst + 1, 0 when we are not listed
                                case "Rank": Text(Translations.shared.numberTr((sorted.firstIndex { $0.0.id == me.id } ?? -1) + 1)).font(Theme.body)
                                case "Value": demoCell(s, sorted.first { $0.0.id == me.id })
                                case "Best": demoCell(s, sorted.first)
                                // (sumOf { value }.toFloat() / size).roundToInt() - a Float division, halves toward +infinity
                                case "Average": Text(Translations.shared.numberTr(sorted.isEmpty ? 0 : Stats.roundToInt(Double(Float(sorted.reduce(0) { $0 + $1.1 }) / Float(sorted.count))))).font(Theme.body)
                                default: demoCell(s, sorted.last)
                                }
                            }
                        }
                    }
                }.padding(Theme.stage(5))
            }
        }
    }
    /// Unciv VictoryScreenCivGroup(civEntry, playerCiv) - DefeatedPlayerStyle.GREYED_OUT: the DisbandUnit icon for a
    /// defeated civ, else the nation's portrait (a stand-in for one the viewer may not see); "{name}: {value}" for a civ
    /// labelText lets us know (the name alone for a defeated one - "Don't show a `0`"), else "???"
    private func demoCell(_ s: GameState, _ entry: (Civilization, Int)?) -> some View {
        Group {
            if let e = entry { civGroup(s, e.0, separator: ": ", info: e.0.isAlive ? Translations.shared.numberTr(e.1) : "").lineLimit(1) }   // `.fillX()` in its Table cell; VictoryScreenCivGroup's own `size(30f)`
        }
    }

    // MARK: Charts (VictoryScreenCharts + LineChart)
    /// Unciv VictoryScreenCharts: on the left the controls column - the ranking type's TranslatedSelectBox, then the major
    /// civs canViewCivStats lets us see as VictoryScreenCivGroups (DefeatedPlayerStyle.REGULAR), the selected one with
    /// the gold Star marker in the cell before it - and the line chart filling the rest.
    private func charts(_ s: GameState) -> some View {
        let civs = s.civs.filter { $0.isMajor && canView(s, $0) }
        // Unciv LineChart.useActualColor: an unknown civ's line is DARK_GRAY
        let colored = Set(civs.filter { actualColor(s, $0) }.map(\.id))
        let selected = chartCiv ?? controller.selectedCivId   // VictoryScreenCharts.selectedCiv = worldScreen.selectedCiv
        return HStack(alignment: .top, spacing: 20) {
            VStack(alignment: .trailing, spacing: 20) {
                Menu {
                    ForEach(s.shownRankingTypes, id: \.self) { t in Button(L(t)) { chartType = t } }
                } label: {
                    HStack(spacing: 6) { Text(L(chartType)).font(Theme.body); Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold)) }
                        .foregroundStyle(Theme.cream).padding(.horizontal, 10).padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: Theme.R.chip).fill(Theme.panelLight))
                }
                ScrollView(.vertical, showsIndicators: false) {
                    Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 20) {
                        // updateControls: descending by value, a defeated civ last (Int.MIN_VALUE), then by civName
                        let rows = civs.map { ($0, s.statForRanking($0, chartType)) }.sorted { a, b in
                            let av = a.0.isAlive ? a.1 : Int.min, bv = b.0.isAlive ? b.1 : Int.min
                            return av != bv ? av > bv : a.0.nation < b.0.nation
                        }
                        ForEach(rows, id: \.0.id) { row in
                            GridRow {
                                if row.0.id == selected { Image(systemName: "star.fill").font(.system(size: 20)).foregroundStyle(Color(red: 1, green: 0.84, blue: 0)) }   // OtherIcons/Star in Color.GOLD
                                else { Color.clear.frame(width: 24, height: 24) }
                                // VictoryScreenCivGroup(civEntry, viewingCiv, REGULAR): the portrait (a defeated civ's too),
                                // "{name}: {value}" - no `0` for a defeated civ - or "???" for one we do not know
                                Button { chartCiv = row.0.id } label: {
                                    civGroup(s, row.0, separator: ": ", info: row.0.isAlive ? Translations.shared.numberTr(row.1) : "", greyedOut: false)
                                }.buttonStyle(.uncivPlain)
                            }
                        }
                    }.padding(.bottom, 20)
                }
            }
            .fixedSize(horizontal: true, vertical: false)
            Panel(padding: 8) { LineChartView(state: s, civs: civs, category: chartType, selected: selected, actualColor: colored, zoomAtX: $chartZoom).frame(minHeight: 240) }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(20)
    }
}

/// Unciv Milestone.getVictoryScreenButtonHeaderText / getVictoryScreenButtons: a milestone's own
/// "(done/total)" progress line, and the checklist of single steps shown while it is the one being worked on.
enum MilestoneProgress {
    /// Unciv Victory.CompletionStatus
    enum Status { case completed, partially, incomplete }
    /// One button of Unciv's milestone column: the milestone header, or one step under it.
    struct Row {
        let text: String
        let done: Bool
        /// A step button under the milestone that is currently being worked on.
        let step: Bool
        let partial: Bool
    }

    /// Unciv VictoryScreenOurVictory.getColumn: milestones in order, the first unfinished one "Partially" done
    /// and the only one that gets its steps listed.
    static func column(_ s: GameState, _ v: VictoryDef, for civ: Civilization) -> [Row] {
        var rows: [Row] = []
        var firstIncomplete = true
        for m in v.milestones {
            let status: Status
            if s.milestoneCompleted(m, by: civ) { status = .completed }
            else if firstIncomplete { firstIncomplete = false; status = .partially }
            else { status = .incomplete }
            rows.append(Row(text: header(s, m, for: civ, completed: status == .completed), done: status == .completed, step: false, partial: status == .partially))
            guard status == .partially else { continue }   // Unciv: only the milestone in progress lists its steps
            for (text, done) in steps(s, v, m, for: civ) { rows.append(Row(text: text, done: done, step: true, partial: false)) }
        }
        return rows
    }

    /// Unciv Milestone.getVictoryScreenButtonHeaderText. GameState.milestoneText writes the milestones it can
    /// count from the game state; the two that need this screen's religion and countable helpers are counted here.
    static func header(_ s: GameState, _ milestone: String, for civ: Civilization, completed: Bool) -> String {
        let u = Unique(milestone)
        switch u.pattern {
        case "Become the world religion":
            // Unciv WorldReligion: (living major civs our religion is the majority of / every living major civ but us);
            // a pantheon alone counts as 1
            let toDo = s.majorCivs.count - 1
            let done: Int
            if completed { done = toDo }
            else if let r = civ.religionName { done = s.majorCivs.filter { isMajorityReligion(s, r, of: $0) }.count }
            else if civ.pantheonBelief != nil { done = 1 }   // Unciv: religion!!.isPantheon() -> 1
            else { done = 0 }
            return L("{\(milestone)} (\(done)/\(toDo))")
        case "Have more [] than each player's []":
            // Unciv MoreCountableThanEachPlayer: (other living majors we beat / all of them) - `completed` is not used
            let others = relevantCivs(s, civ)
            let done = others.filter { percent(s, u, civ, $0) > 100 }.count
            return s.shouldHideCivCount(civ) ? L("{\(milestone)} (\(done)/?)") : L("{\(milestone)} (\(done)/\(others.count))")
        default: return s.milestoneText(milestone, for: civ, completed: completed)
        }
    }

    /// Unciv Milestone.getVictoryScreenButtons: one button per single thing the milestone still asks for.
    static func steps(_ s: GameState, _ v: VictoryDef, _ milestone: String, for civ: Civilization) -> [(String, Bool)] {
        let u = Unique(milestone)
        switch u.pattern {
        case "Add all [] in capital":
            // Unciv: every part already in the capital, walking currentsSpaceshipParts (a Counter - the order the
            // parts were first added) and repeating each by its full count; then getIncompleteSpaceshipParts -
            // requiredSpaceshipPartsAsCounter (first-occurrence order) minus ours, where a count at or below 0 adds nothing
            var out: [(String, Bool)] = []
            for part in civ.spaceshipPartsInOrder { for _ in 0..<max(civ.spaceshipParts[part] ?? 0, 0) { out.append((L(part), true)) } }
            var requiredOrder: [String] = []
            var required: [String: Int] = [:]
            for part in v.requiredSpaceshipParts { if required[part] == nil { requiredOrder.append(part) }; required[part, default: 0] += 1 }
            for part in requiredOrder { for _ in 0..<max(required[part]! - (civ.spaceshipParts[part] ?? 0), 0) { out.append((L(part), false)) } }
            return out
        case "Destroy all players":
            // Unciv DestroyAllPlayers: with the civ count hidden, only the civs we know, then one "Destroy ? * [???]"
            let hideCivCount = s.shouldHideCivCount(civ)
            var out: [(String, Bool)] = []
            for other in s.civs where other.isMajor && other.id != civ.id {
                if hideCivCount && !civ.metCivs.contains(other.id) { continue }
                out.append((L("Destroy [\(civName(civ, other))]"), !other.isAlive))
            }
            if hideCivCount { out.append((L("Destroy ? * [???]"), false)) }   // Unciv "Destroy ? * [${Constants.unknownNationName}]"
            return out
        case "Capture all capitals":
            // Unciv CaptureAllCapitals: a civ whose original capital still stands has to be captured, one without it
            // destroyed; with the civ count hidden a capital we have not explored is left out and one
            // "Capture ? * [???]" closes the list (the "Destroy" rows are not filtered)
            var capitals: [Int: City] = [:]
            for c in s.cities where c.isOriginalCapital { if capitals[c.originalOwner] == nil { capitals[c.originalOwner] = c } }
            let hideCivCount = s.shouldHideCivCount(civ)
            var out: [(String, Bool)] = []
            for other in s.civs where other.isMajor {
                guard let city = capitals[other.id] else { out.append((L("Destroy [\(civName(civ, other))]"), !other.isAlive)); continue }
                let known = civ.explored.contains(city.coord)   // Unciv civInfo.hasExplored(city.getCenterTile())
                if hideCivCount && !known { continue }
                out.append((L("Capture [\(known ? city.name : "???")]"), city.civId == civ.id))   // Constants.unknownCityName
            }
            if hideCivCount { out.append((L("Capture ? * [???]"), false)) }   // Unciv "Capture ? * [${Constants.unknownCityName}]"
            return out
        case "Complete [] Policy branches":
            // Unciv: the finisher policy of every branch
            return s.rs.policyBranches.map { b in
                let finisher = b.completion?.name ?? b.policies.last?.name ?? b.name
                return (L(finisher), civ.policies.contains(finisher))
            }
        case "Become the world religion":
            // Unciv WorldReligion (Victory.kt:370-384): the living majors; with the civ count hidden only the known ones,
            // then "Majority religion of ? * [???]"
            let hideCivCount = s.shouldHideCivCount(civ)
            var out: [(String, Bool)] = []
            for other in s.majorCivs {
                if hideCivCount && !(civ.metCivs.contains(other.id) && other.id != civ.id) { continue }
                // `civReligion != null && (!civReligion.isPantheon() || civInfo == civ) && isMajorityReligionForCiv(civReligion)`:
                // a pantheon (religionManager.religion until a religion is founded) counts in our own cities only
                let met: Bool
                if let r = civ.religionName { met = isMajorityReligion(s, r, of: other) }
                else if let pantheon = civ.pantheonBelief { met = other.id == civ.id && isMajorityReligion(s, pantheon, of: other) }
                else { met = false }
                out.append((L("Majority religion of [\(civName(civ, other, defeatedShown: false))]"), met))
            }
            if hideCivCount { out.append((L("Majority religion of ? * [???]"), false)) }
            return out
        case "Have more [] than each player's []":
            // Unciv MoreCountableThanEachPlayer: with the civ count hidden, only the civs we know, then one "[???]"
            let hideCivCount = s.shouldHideCivCount(civ)
            var out: [(String, Bool)] = []
            for other in relevantCivs(s, civ) {
                if hideCivCount && !civ.metCivs.contains(other.id) { continue }
                let pct = percent(s, u, civ, other)
                let name = civName(civ, other, defeatedShown: false)
                // Unciv hides the percentage when it is zero or already double, like BNW's "Dominant" influence
                out.append((pct < 1 || pct >= 200 ? L("[\(name)]") : L("[\(name)] [\(Int(pct))]%"), pct > 100))
            }
            if hideCivCount { out.append((L("[???]"), false)) }   // Unciv "[${Constants.unknownNationName}]"
            return out
        default: return []   // Unciv: Built/BuiltGlobally, diplomatic vote and score need no extra buttons
        }
    }

    /// Unciv Milestone.getMoreCountableThanOtherCivRelevant: the other living major civs.
    static func relevantCivs(_ s: GameState, _ civ: Civilization) -> [Civilization] {
        s.civs.filter { $0.isMajor && $0.isAlive && $0.id != civ.id }
    }
    /// Unciv Milestone.getMoreCountableThanOtherCivPercent (>100 means "more than"): our params[0] against
    /// their params[1], in Float.
    static func percent(_ s: GameState, _ u: Unique, _ civ: Civilization, _ other: Civilization) -> Float {
        let countable1 = s.countable(u.param(0), GameState.UniqueContext(civId: civ.id)) ?? 0
        let countable2 = s.countable(u.param(1), GameState.UniqueContext(civId: other.id)) ?? 0
        guard countable2 > 0 else { return countable1 > countable2 ? 100.1 : 0 }   // Unciv: the extra .1 makes it qualify as >100%
        return Float(countable1) / Float(countable2) * 100
    }
    /// Unciv ReligionManager.isMajorityReligionForCiv: the majority religion in more than half of that civ's cities.
    static func isMajorityReligion(_ s: GameState, _ religion: String, of civ: Civilization) -> Bool {
        let owned = s.cities(of: civ.id)
        return owned.filter { s.majorityReligion(of: $0) == religion }.count > owned.count / 2
    }
    /// Unciv Victory.getMilestoneButtons: a civ we do not know is Constants.unknownNationName "???" - for the Destroy lines
    /// until it is defeated (`knows(civ) || isDefeated()`, Victory.kt:316-318, 340-342), for the religion and countable lines
    /// whatever happened to it (:361, 376-378). Civilization.knows is the diplomacy map, which never holds the civ itself.
    private static func civName(_ civ: Civilization, _ other: Civilization, defeatedShown: Bool = true) -> String {
        civ.metCivs.contains(other.id) && other.id != civ.id || defeatedShown && !other.isAlive ? other.nation : "???"
    }
}

/// Unciv LineChart (LineChart.kt) with VictoryScreenCharts.getLineChartData: the data points of every civ shown - its
/// statsHistory entries for the category (within the zoomed turns), plus the live value at `gameInfo.turns` for each
/// of them not defeated - with the labels of generateLabels on both axes (at most 10 steps, multiples of a power of
/// ten), WHITE axes (2) and LIGHT_GRAY orientation lines (1), each civ's line (3) simplified by Douglas-Peucker (1 pt)
/// in its outer colour (DARK_GRAY for one the viewer may not see), drawn by its last value with the selected civ last
/// over a background line three times as wide in its inner colour (LIGHT_GRAY) and its portrait on its last point.
/// A tap zooms on the turns around the tapped one (getTurnAt), a second tap zooms out.
struct LineChartView: View {
    let state: GameState
    let civs: [Civilization]
    let category: String
    let selected: Int
    /// Unciv LineChart.useActualColor: the civs drawn in their nation's colour; any other line is DARK_GRAY.
    let actualColor: Set<Int>
    /// VictoryScreenCharts.zoomAtX: the turns shown, nil for all of them
    @Binding var zoomAtX: ClosedRange<Int>?

    struct Point { let x: Int; let y: Int; let civ: Int }
    private static let axisLineWidth: CGFloat = 2, axisToLabelPadding: CGFloat = 5, chartLineWidth: CGFloat = 3, orientationLineWidth: CGFloat = 1
    private static let maxLabels = 10
    private static let font = UIFont.systemFont(ofSize: 11)
    private static func labelSize(_ t: String) -> CGSize { (t as NSString).size(withAttributes: [.font: font]) }

    /// VictoryScreenCharts.getLineChartData
    private var dataPoints: [Point] {
        var points: [Point] = []
        for c in civs {
            for (turn, row) in c.statsHistory where zoomAtX.map({ $0.contains(turn) }) ?? true {
                if let v = row[category] { points.append(Point(x: turn, y: v, civ: c.id)) }
            }
        }
        // "Historical data is recorded at the end of each turn, so we append the live stat for the current turn"
        let currentTurn = state.uncivTurns
        if zoomAtX.map({ $0.contains(currentTurn) }) ?? true {
            var seen = Set<Int>()
            for p in points where seen.insert(p.civ).inserted {
                if let c = state.civ(p.civ), c.isAlive { points.append(Point(x: currentTurn, y: state.statForRanking(c, category), civ: c.id)) }
            }
        }
        return points
    }

    /// LineChart.getNextNumberDivisibleByPowOfTen / getPrevNumberDivisibleByPowOfTen: 10s for two digits, 100s above
    private static func nextPow(_ v: Int) -> Int {
        if v == 0 { return 0 }
        let digits = min(3, max(2, Int(ceil(log10(Double(abs(v)))))))
        let one = pow(10.0, Double(digits - 1))
        return Int(ceil(Double(v) / one) * one)
    }
    private static func prevPow(_ v: Int) -> Int {
        if v == 0 { return 0 }
        let digits = min(3, max(2, Int(ceil(log10(Double(abs(v)))))))
        let one = pow(10.0, Double(digits - 1))
        return Int(floor(Double(v) / one) * one)
    }
    /// LineChart.generateLabels
    static func generateLabels(_ values: [Int]) -> [Int] {
        guard let lo = values.min(), let hi = values.max() else { return [0] }
        let minLabel = prevPow(lo), maxLabel = nextPow(hi)
        var stepPositive = Int(ceil(Float(maxLabel) / Float(maxLabels)))
        if minLabel < 0 {
            var stepNegative = Int(ceil(Float(-minLabel) / Float(maxLabels)))
            let maxStep = max(stepPositive, stepNegative)
            let countNegative = Int(floor(Double(minLabel) / Double(maxStep)))
            stepNegative = abs(countNegative) < 2 ? abs(minLabel) : maxStep
            let countPositive = Int(ceil(Double(maxLabel) / Double(maxStep)))
            stepPositive = abs(countPositive) < 2 ? abs(maxLabel) : maxStep
            return (countNegative..<0).map { $0 * stepNegative } + (maxLabel != 0 ? (0..<(countPositive + 1)).map { $0 * stepPositive } : [0])
        }
        if maxLabel != 0 {
            if minLabel < stepPositive { return (0...maxLabels).map { $0 * stepPositive } }
            stepPositive = Int(ceil(Float(maxLabel - minLabel) / Float(maxLabels)))
            return (0...maxLabels).map { minLabel + $0 * stepPositive }
        }
        return [0, 1]   // line along 0
    }

    /// LineChart.douglasPeucker / perpendicularDistance
    private static func douglasPeucker(_ pts: [CGPoint], _ epsilon: CGFloat) -> [CGPoint] {
        if pts.count < 3 { return pts }
        func distance(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
            let c = b.x - a.x, d = b.y - a.y
            let lenSq = c * c + d * d
            let param = lenSq == 0 ? 0 : ((p.x - a.x) * c + (p.y - a.y) * d) / lenSq
            let xx = param < 0 ? a.x : param > 1 ? b.x : a.x + param * c
            let yy = param < 0 ? a.y : param > 1 ? b.y : a.y + param * d
            return ((p.x - xx) * (p.x - xx) + (p.y - yy) * (p.y - yy)).squareRoot()
        }
        var index = 0, maxDistance: CGFloat = 0
        for i in 1..<(pts.count - 1) {
            let dd = distance(pts[i], pts[0], pts[pts.count - 1])
            if dd > maxDistance { index = i; maxDistance = dd }
        }
        if maxDistance > epsilon {
            let a = douglasPeucker(Array(pts[0...index]), epsilon), b = douglasPeucker(Array(pts[index...]), epsilon)
            return Array(a.dropLast()) + b
        }
        return [pts[0], pts[pts.count - 1]]
    }

    private func color(_ rgb: [Int]?) -> Color { Color(uiColor: UIColor(rgb: rgb ?? [200, 200, 200])) }

    var body: some View {
        let points = dataPoints
        let xLabels = LineChartView.generateLabels(points.map(\.x)), yLabels = LineChartView.generateLabels(points.map(\.y))
        let xTexts = xLabels.map { Translations.shared.numberTr($0) }, yTexts = yLabels.map { Translations.shared.numberTr($0) }
        let labelHeight = LineChartView.labelSize("0").height
        let widestY = yTexts.map { LineChartView.labelSize($0).width }.max() ?? 0
        let lastXWidth = xTexts.last.map { LineChartView.labelSize($0).width } ?? 0
        GeometryReader { geo in
            let W = geo.size.width, H = geo.size.height
            let pad = LineChartView.axisToLabelPadding, axisW = LineChartView.axisLineWidth
            // Unciv's y grows upwards: screen y = H - y
            let yAxisLabelMinY = labelHeight + pad + axisW / 2 - labelHeight / 2
            let yAxisLabelRange = (H - labelHeight) - yAxisLabelMinY
            let yPositions = yLabels.indices.map { yAxisLabelMinY + CGFloat($0) * (yAxisLabelRange / CGFloat(max(1, yLabels.count - 1))) }
            let zeroAxisY = yLabels.firstIndex(of: 0).map { yPositions[$0] + labelHeight / 2 } ?? 0
            let xAxisLabelMinX = widestY + pad + axisW / 2, xAxisLabelMaxX = W - lastXWidth / 2
            let xPositions = xLabels.indices.map { xAxisLabelMinX + CGFloat($0) * ((xAxisLabelMaxX - xAxisLabelMinX) / CGFloat(max(1, xLabels.count - 1))) }
            let linesMinX = widestY + pad + axisW, linesMaxX = W - lastXWidth / 2
            // yAxisLowestOrientationLinePosition starts at 0 and only ever takes min() with positive positions
            let linesMinY = labelHeight + pad + axisW, linesMaxY = H - labelHeight / 2
            let minXLabel = xLabels.min() ?? 0, minYLabel = yLabels.min() ?? 0
            let scaleX = (linesMaxX - linesMinX) / CGFloat(max(1, (xLabels.max() ?? 1) - minXLabel))
            let scaleY = (linesMaxY - linesMinY) / CGFloat(max(1, (yLabels.max() ?? 1) - minYLabel))
            let negativeScaleY = ((yAxisLabelMinY + labelHeight / 2) - zeroAxisY) / CGFloat(minYLabel < 0 ? minYLabel : 1)
            let byCiv = Dictionary(grouping: points.sorted { $0.x < $1.x }, by: \.civ)
            let lastPoint = byCiv.mapValues { $0.max { $0.x < $1.x }! }
            // "By default the players with the highest points will be drawn last", the selected civ after all of them
            // `pointsByCiv.keys.sortedBy { lastTurnDataPoints[it]!!.y }` (LineChart.kt:228-234): stable over groupBy's keys,
            // which come in the order the civs first appear in the points sorted by turn - the civilizations' order
            let firstSeen: [Int: Int] = {
                var f: [Int: Int] = [:]
                for (i, p) in points.sorted(by: { $0.x < $1.x }).enumerated() where f[p.civ] == nil { f[p.civ] = i }
                return f
            }()
            let order: [Int] = {
                var o = byCiv.keys.sorted { (lastPoint[$0]?.y ?? 0, firstSeen[$0] ?? 0) < (lastPoint[$1]?.y ?? 0, firstSeen[$1] ?? 0) }
                if let i = o.firstIndex(of: selected) { o.remove(at: i); o.append(selected) }
                return o
            }()
            let scaled: [Int: [CGPoint]] = byCiv.mapValues { pts in
                LineChartView.douglasPeucker(pts.map { p in
                    let y = p.y >= 0 ? linesMinY + CGFloat(p.y - minYLabel) * scaleY : zeroAxisY + CGFloat(p.y) * negativeScaleY
                    return CGPoint(x: linesMinX + CGFloat(p.x - minXLabel) * scaleX, y: H - y)
                }, 1)
            }
            ZStack(alignment: .topLeading) {
                Canvas { ctx, _ in
                    func line(_ a: CGPoint, _ b: CGPoint, _ c: Color, _ w: CGFloat) {
                        var path = Path(); path.move(to: a); path.addLine(to: b)
                        ctx.stroke(path, with: .color(c), lineWidth: w)
                        ctx.fill(Path(ellipseIn: CGRect(x: a.x - w / 2, y: a.y - w / 2, width: w, height: w)), with: .color(c))   // edgeRounding
                    }
                    for (i, v) in yLabels.enumerated() {
                        let y = H - (yPositions[i] + labelHeight / 2)
                        line(CGPoint(x: widestY + pad + axisW, y: y), CGPoint(x: W, y: y), v == 0 ? .white : Color(white: 0.75), v == 0 ? axisW : LineChartView.orientationLineWidth)
                        ctx.draw(Text(yTexts[i]).font(Font(LineChartView.font)).foregroundStyle(.white), at: CGPoint(x: widestY / 2, y: H - yPositions[i] - labelHeight / 2), anchor: .center)
                    }
                    for (i, x) in xPositions.enumerated() {
                        line(CGPoint(x: x, y: H - (labelHeight + pad + axisW)), CGPoint(x: x, y: 0), i > 0 ? Color(white: 0.75) : .white, i > 0 ? LineChartView.orientationLineWidth : axisW)
                        ctx.draw(Text(xTexts[i]).font(Font(LineChartView.font)).foregroundStyle(.white), at: CGPoint(x: x, y: H - labelHeight / 2), anchor: .center)
                    }
                    for civId in order {
                        guard let pts = scaled[civId], pts.count > 1, let civ = state.civ(civId) else { continue }
                        let actual = actualColor.contains(civId)
                        if civId == selected {
                            for i in 1..<pts.count { line(pts[i - 1], pts[i], actual ? color(civ.nationDef?.innerColor ?? [17, 17, 17]) : Color(white: 0.75), LineChartView.chartLineWidth * 3) }
                        }
                        for i in 1..<pts.count { line(pts[i - 1], pts[i], actual ? color(civ.nationDef?.outerColor) : Color(white: 0.25), LineChartView.chartLineWidth) }
                    }
                }
                // the selected civ's portrait (getCivImageAndColors, REGULAR) on its last point
                if let pts = scaled[selected], pts.count > 1, let civ = state.civ(selected), let last = pts.last {
                    NationBadge(nation: actualColor.contains(selected) ? civ.nationDef : nil, size: 24).position(last)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { location in
                // VictoryScreenCharts' OnClickListener: zoomAtX = if (zoomAtX == null) lineChart.getTurnAt(x) else null
                if zoomAtX != nil { zoomAtX = nil; return }
                guard !xLabels.isEmpty, let first = xLabels.first, let last = xLabels.last else { return }
                if linesMinX == linesMaxX { zoomAtX = first...last; return }
                let ratio = (location.x - linesMinX) / (linesMaxX - linesMinX)
                let turn = max(1, Int(Float(first) + Float(ratio) * Float(last - first)))   // lerp(...).toInt().coerceAtLeast(1)
                let lo = LineChartView.prevPow(turn - 1), hi = LineChartView.nextPow(turn + 1)
                zoomAtX = lo <= hi ? lo...hi : nil
            }
        }
        .frame(minWidth: CGFloat(LineChartView.maxLabels) * (21 + LineChartView.axisToLabelPadding) * 0.6,
               minHeight: CGFloat(LineChartView.maxLabels) * (18 + LineChartView.axisToLabelPadding) * 0.6)
    }
}

