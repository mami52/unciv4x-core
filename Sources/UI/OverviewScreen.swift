// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI

/// Unciv Int.toLabel() = this.tr().toLabel(): a number in the game language's Number.tr
fileprivate func trNum(_ n: Int) -> String { Translations.shared.numberTr(n) }

/// Empire overview: the tabbed summary Unciv shows for cities, units, resources, wonders, deals, notifications and more.
struct OverviewScreen: View {
    /// Unciv WorldScreen.canChangeState: `isPlayersTurn && !viewingCiv.isSpectator()` (and not while the turn runs here)
    private var canChangeState: Bool { controller.isMyTurn && !controller.isProcessing && !controller.state.player.isSpectator }
    @ObservedObject var controller: GameController
    @Environment(\.dismiss) private var dismiss
    /// Unciv TabbedPager.activePage: nil while no page is selected - the category asked for was disabled or hidden
    @State private var tab: String?
    @State private var didActivate = false
    @State private var highlightUnit: Int? = nil   // Unciv overviewScreen.select(EmpireOverviewCategories.Units, unitId)
    /// Unciv UnitOverviewTab.select: the scrollY that centres the selected unit's row (EmpireOverviewScreen.select → setPageScrollY)
    @State private var unitScrollTarget: String? = nil
    @State private var upgradeMenuUnit: (id: Int, target: String)? = nil   // Unciv UnitOverviewTabHelpers: the upgrade cell opens a UnitUpgradeMenu
    @State private var renameUnitId: Int? = nil      // Unciv UnitOverviewTabColumn.EditName: UnitRenamePopup over the overview
    // Unciv SortableGrid: tap a header to sort, again to flip; each grid has its own state (GameController keeps it)
    @State private var citySort: GameController.OverviewSort
    @State private var unitSort: GameController.OverviewSort
    @State private var selectedReligion: String?   // Unciv ReligionTabPersistableData.selectedReligion (GameController keeps it)
    @State private var religionCountOpen = false
    @State private var resourcesVertical = UserSettings.overviewResourcesVertical   // Unciv ResourcesTabPersistableData.vertical (with the settings)
    /// Unciv UnitSupplyTable's ExpanderTab: no persistence id - it starts open with a deficit, each time the page is built
    @State private var unitSupplyOpen: Bool? = nil
    @State private var notifRevision = 0
    /// The turn last picked in the Notifications page's turn menu (Unciv: its SelectBox's selection)
    @State private var notifSelectedTurn: Int? = nil
    /// Unciv NotificationsOverviewTable.highlightCount2, taken when the overview is built - every page is, whichever opens
    /// (EmpireOverviewScreen.kt:47-66, NotificationsOverviewTable.kt:72-78)
    @State private var notifHighlightCount2: Int? = nil
    @State private var overviewRevision = 0         // Unciv: the "Religions to be founded" expander starts closed
    /// The pages whose Unciv original has a fixed (unscrolled) part over its content that this port pins: pinnedGrid
    private static let fixedContentPages: Set<String> = ["Cities", "Units", "Religion", "Wonders"]
    /// Unciv EmpireOverviewTab.equalizeColumns: per page, the widest cell of each column of its fixed header and its rows
    @State private var columnWidths: [String: [Int: CGFloat]] = [:]
    /// Whether the page has a fixed part now: the Resources page only in its vertical layout (updateHorizontal leaves
    /// fixedContent empty), Politics only as the table (updateDiagram puts everything in the scrolled part on a phone)
    private func pinsHeader(_ page: String) -> Bool {
        switch page {
        case "Resources": return resourcesVertical
        case "Politics", "Diplomacy": return !controller.overviewShowDiagram
        default: return Self.fixedContentPages.contains(page)
        }
    }
    private let tabs = ["Cities", "Stats", "Trades", "Units", "Politics", "Resources", "Religion", "Wonders", "Projects", "Notifications"]   // Unciv EmpireOverviewCategories (espionage has its own screen)
    /// Unciv EmpireOverviewCategories.shortcutKey: a fixed letter per page, not a KeyboardBinding the player may change
    private static let tabKeys: [String: Character] = [
        "Cities": "c", "Stats": "s", "Trades": "t", "Units": "u", "Politics": "p", "Resources": "r", "Religion": "f", "Wonders": "w", "Projects": "i", "Notifications": "n",
    ]
    /// Unciv EmpireOverviewCategories.iconName (EmpireOverviewCategories.kt:21-73), as folder and name of our art
    private static let tabIcon: [String: (String, String)] = [
        "Cities": ("OtherIcons", "Cities"), "Stats": ("StatIcons", "Gold"), "Trades": ("StatIcons", "Acquire"), "Units": ("OtherIcons", "Shield"),
        "Politics": ("OtherIcons", "Politics"), "Resources": ("StatIcons", "Happiness"), "Religion": ("StatIcons", "Faith"),
        "Wonders": ("OtherIcons", "Wonders"), "Projects": ("StatIcons", "Production"), "Notifications": ("OtherIcons", "Notifications"),
    ]
    /// Unciv EmpireOverviewScreen(viewingPlayer, defaultCategory, selection)
    init(controller: GameController, initialTab: String? = nil, initialSelect: String = "") {
        self.controller = controller
        // `defaultCategory ?: persistState.last`, selected only when its page is Normal: TabbedPager.selectPage refuses a
        // disabled page and a hidden one has none - either way no page is shown
        // ("Deals" / "Diplomacy" are this port's older names of Trades / Politics, as a stored last page may still hold.)
        var want = initialTab ?? UserSettings.overviewLastPage
        want = ["Deals": "Trades", "Diplomacy": "Politics"][want] ?? want
        _tab = State(initialValue: Self.tabState(want, controller.state, controller.selectedCiv) == 0 ? want : nil)
        _citySort = State(initialValue: controller.overviewCitySort)
        _unitSort = State(initialValue: controller.overviewUnitSort)
        // `select(pageObject, selection)` for the category it opens on: ReligionOverviewTab.select stores the religion
        // (the persisted one stays otherwise), UnitOverviewTab.select marks the unit's row
        let religion = want == "Religion" && !initialSelect.isEmpty ? initialSelect : controller.overviewReligionSelection
        _selectedReligion = State(initialValue: religion)
        _highlightUnit = State(initialValue: want == "Units" ? Int(initialSelect) : nil)
    }

    var body: some View {
        let _ = UIMeasure.count("OverviewScreen.body")
        let s = controller.state
        let me = controller.selectedCiv   // Unciv EmpireOverviewScreen(worldScreen.selectedGameView.civView, ...)
        let visibleTabs = tabs.filter { Self.tabState($0, s, me) != 2 }
        // Unciv EmpireOverviewScreen has no title: the TabbedPager's header row is the page buttons - each the category's
        // icon (EmpireOverviewCategories.iconName, at Constants.defaultFontSize) before its caption - in the header's
        // ScrollPane, with the close button fixed at its right (decorateHeader(closeButton), EmpireOverviewScreen.kt:44-71)
        // Unciv TabbedPager's fixedContent (CityOverviewTab / UnitOverviewTab.getFixedContent): those pages keep their grid
        // header - the Units page its Unit Supply expander too - above the rows' own scroll (pinnedGrid), so the sheet does not
        // scroll them
        ThemedSheet("", scrollTarget: $unitScrollTarget, scrollAnchor: .center, scrolls: !pinsHeader(tab ?? ""), onClose: { close() }) {
            switch tab ?? "" {
            case "Cities": cities(s, me)
            case "Units": units(s, me)
            case "Resources": resources(s, me)
            case "Wonders": wonders(s, me)
            case "Projects": internationalProjects(s, me)
            case "Deals", "Trades": deals(s, me)
            case "Diplomacy", "Politics": politics(s, me)
            case "Religion": religion(s, me)
            case "Stats": stats(s, me)
            case "Notifications": notifications(s, me)
            default: EmptyView()   // activePage == -1
            }
        }
        .header(ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(visibleTabs, id: \.self) { t in
                    Button { select(t, s, me) } label: {
                        HStack(spacing: 5) { ArtIcon(name: Self.tabIcon[t]?.1 ?? "", folder: Self.tabIcon[t]?.0 ?? "OtherIcons", size: 18); Text(L(t)) }
                    }
                    .buttonStyle(ThemedButtonStyle(filled: tab == t, compact: true)).disabled(Self.tabState(t, s, me) == 1)
                }
            }
            // Unciv TabbedPager.addPage(shortcutKey): only pages that exist, and a disabled page's button is inactive - the key
            // buttons, hidden behind the header, in a ZStack (in the sheet's VStack each would add its spacing)
            .background {
                ZStack {
                    ForEach(visibleTabs, id: \.self) { t in
                        Color.clear.onKey(Self.tabKeys[t].map { KeySpec(String($0).lowercased()) }, enabled: Self.tabState(t, s, me) == 0, sound: .click) { select(t, s, me) }
                    }
                }
                .frame(width: 0, height: 0).opacity(0).accessibilityHidden(true)
            }
        })
        // The page opened on is activated once, as TabbedPager.selectPage does in EmpireOverviewScreen's init - which
        // saves it as persistState.last whether it came from the last one or from the caller (a stat tap, a notification,
        // the city screen). Coming back to the screen (EmpireOverviewScreen.resume) passes an empty caption and saves nothing.
        .onAppear {
            guard !didActivate else { return }
            didActivate = true
            // NotificationsOverviewTable init: highlightCount2 from the stored count of this turn (else the start-of-turn
            // count), then the current count stored - on opening the overview, on any page
            let notifCount = me.notificationItems.count
            notifHighlightCount2 = controller.overviewNotificationsLastCount.flatMap { $0.turn == s.turn ? $0.count : nil } ?? me.notificationCountAtStartTurn ?? notifCount
            controller.overviewNotificationsLastCount = (s.turn, notifCount)
            controller.overviewReturn = nil   // whatever it had pushed has been popped, or the map was reset since
            controller.overviewReligionSelection = selectedReligion
            Self.statsTabBuilt(s, me.id)
            if let t = tab { activated(t, s, me) }
            scrollToUnit(highlightUnit)
        }
        .onChange(of: selectedReligion) { _, v in controller.overviewReligionSelection = v }
        // Unciv UnitOverviewTab.select → setPageScrollY: the selected unit's row is scrolled to the middle
        .onChange(of: highlightUnit) { _, id in scrollToUnit(id) }
        // Unciv UnitOverviewTabHelpers: clicking an upgrade icon opens the UnitUpgradeMenu over the overview and
        // refreshes the grid when it closes - the screen stays put and no gold moves until a button there is pressed.
        .overlay {
            if let m = upgradeMenuUnit, let u = s.unit(m.id) {
                UnitUpgradeMenuView(controller: controller, unit: u, onClose: { upgradeMenuUnit = nil }, onlyTarget: m.target)
            }
        }
        // Unciv UnitRenamePopup(overviewScreen, unit) { update(); overviewScreen.select(Units, key) }: OK renames that unit
        // (an empty name clears it) and selects its row
        .overlay {
            if let id = renameUnitId, let u = s.unit(id) {
                RenamePopup(title: L("Choose name for [\(u.name)]"), icon: .unit(u.name), initial: u.customName ?? L(u.name), validate: { _ in true },
                            onDone: { n in if let n { controller.renameUnit(n, unitId: id); highlightUnit = id }; renameUnitId = nil })
            }
        }
        // Unciv persistState: the grids' sort survives the screen
        .onChange(of: citySort) { _, v in controller.overviewCitySort = v }
        .onChange(of: unitSort) { _, v in controller.overviewUnitSort = v }
        .screenShown("overview")
        .onChange(of: tab) { _, t in GameEvents.post(.screen("overview_" + (t ?? ""))) }
    }
    /// Scrolls to a unit's row once the Units page is laid out (the row may only now be built)
    private func scrollToUnit(_ id: Int?) {
        guard let id else { return }
        unitScrollTarget = nil
        DispatchQueue.main.async { unitScrollTarget = "unit-\(id)" }
    }
    /// Unciv TabbedPager.selectPage: nothing for the page already shown or a disabled one; otherwise the page's activated()
    private func select(_ t: String, _ s: GameState, _ me: Civilization) {
        guard Self.tabState(t, s, me) == 0, t != tab else { return }
        tab = t
        activated(t, s, me)
    }
    /// Unciv IPageExtensions.activated: StatsOverviewTab completes "See your stats breakdown", then EmpireOverviewTab
    /// remembers the page - as `EmpireOverviewCategories.entries[index]` with the PAGER's index, which skips a hidden
    /// Religion page: with religion off Wonders is remembered as Religion and Notifications as Wonders.
    private func activated(_ t: String, _ s: GameState, _ me: Civilization) {
        if t == "Stats" { controller.completeTask("stats") }
        if let i = tabs.filter({ Self.tabState($0, s, me) != 2 }).firstIndex(of: t) { UserSettings.overviewLastPage = tabs[i] }
    }

    private static func projectNames(_ s: GameState) -> [String] { javaHashMapOrder(s.rs.buildingOrder.filter { s.rs.buildings[$0]?.isInternationalProject == true }) }
    /// Unciv 5.0.7 InternationalProjectsOverviewTab: per available project its name and status, the contributions (only our
    /// own until it is completed) and the total against the cost, a notch at each reward's threshold, and the rewards
    private func internationalProjects(_ s: GameState, _ me: Civilization) -> some View {
        VStack(spacing: 14) {
            Text(L("International Projects")).font(Theme.heading(18))
            ForEach(Self.projectNames(s).filter { s.internationalProjectIsAvailable($0, civId: me.id) }, id: \.self) { name in projectCard(name, s, me) }
        }.frame(maxWidth: 750).padding(.top, 6)
    }
    @ViewBuilder private func projectCard(_ name: String, _ s: GameState, _ me: Civilization) -> some View {
        if let project = s.internationalProject(name), let b = s.rs.buildings[name] {
            let done = s.internationalProjectIsConstructed(project), cost = s.internationalProjectCost(name)
            let rows = project.contributions.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.filter { done || $0.key == me.id }
            let goals = b.uniqueObjects.flatMap { $0.conditionals }.filter { $0.pattern == "if contribution is above []%" }
                .compactMap { s.countable($0.param(0), GameState.UniqueContext(civId: me.id)) }.map { min(100, max(0, Double($0))) / 100 }
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Button { push("civilopedia"); close(); controller.civilopediaEntry = "Wonder/\(name)"; controller.showCivilopedia = true } label: {
                        HStack(spacing: 8) { ArtIcon(name: name, folder: "BuildingIcons", fallback: "globe", size: 32); Text(verbatim: L(name)).font(Theme.heading(16)) }
                    }.buttonStyle(.uncivPlain)
                    Spacer()
                    Text(L(done ? "Completed" : "In Progress")).font(Theme.caption).foregroundStyle(done ? Color.green : Color.yellow)
                }
                Divider2()
                ForEach(rows, id: \.key) { row in
                    let c = (s.civ(row.key)?.nationDef?.outerColor ?? [255, 255, 255]).map { Double($0) / 255 }
                    projectBar(L(s.civ(row.key)?.nation ?? ""), row.value, cost, Color(red: c[0], green: c[1], blue: c[2]), goals)
                }
                projectBar(L("Total"), project.totalContributions, cost, .white, [])
                if !b.uniqueObjects.isEmpty {
                    Divider2()
                    Text(L("Rewards / Effects:")).font(Theme.caption).foregroundStyle(Color(white: 0.75))
                    // FormattedLineListBuilder.addUniques: only what a player should read, a line's link opens its entry
                    ForEach(Array(ObjectDescriptions.uniqueFLines(b.uniques, rs: s.rs, s: s, leading: false).enumerated()), id: \.offset) { _, line in
                        if let link = line.link {
                            Button { push("civilopedia"); close(); controller.civilopediaEntry = link; controller.showCivilopedia = true } label: { Text("• " + line.text).font(Theme.caption).multilineTextAlignment(.leading) }.buttonStyle(.uncivPlain)
                        } else { Text("• " + line.text).font(Theme.caption) }
                    }
                }
            }.padding(12).background(Color.black.opacity(0.2), in: RoundedRectangle(cornerRadius: 8))
        }
    }
    private func projectBar(_ label: String, _ amount: Int, _ cost: Int, _ color: Color, _ goals: [Double]) -> some View {
        HStack(spacing: 12) {
            Text(verbatim: label).font(Theme.caption).frame(width: 120, alignment: .leading)
            GeometryReader { g in
                ZStack(alignment: .topLeading) {
                    Rectangle().fill(Color.black.opacity(0.6))
                    Rectangle().fill(color.opacity(0.75)).frame(width: g.size.width * (cost > 0 ? min(1, Double(amount) / Double(cost)) : 0))
                    ForEach(goals, id: \.self) { x in Rectangle().fill(Color.gray).frame(width: 3, height: 8).offset(x: g.size.width * x - 1.5) }
                }
            }.frame(height: 22).overlay { Text(verbatim: "\(trNum(amount)) / \(trNum(cost))").font(Theme.caption.weight(.semibold)).foregroundStyle(Theme.cream).shadow(color: .black, radius: 1).shadow(color: .black, radius: 1.5).shadow(color: .black, radius: 1.5) }   // 5.0.12: readable on a light bar too
        }
    }
    /// Unciv EmpireOverviewTabState: 0 Normal, 1 Disabled, 2 Hidden
    private static func tabState(_ t: String, _ s: GameState, _ me: Civilization) -> Int {
        switch t {
        case "Cities": return s.cities(of: me.id).isEmpty ? 1 : 0
        case "Stats": return me.isSpectator ? 1 : 0
        // Unciv Trades.showDisabled: every diplomacy's `trades` empty and no trade request of ours waiting anywhere
        case "Trades": return s.currentTrades(me).values.allSatisfy { $0.isEmpty } && !s.pendingOffers.contains(where: { $0.from == me.id && !$0.isFriendshipRequest }) ? 1 : 0
        case "Units": return s.units(of: me.id).isEmpty ? 1 : 0
        case "Politics": return me.metCivs.isEmpty ? 1 : 0
        // Unciv Resources.showDisabled: `detailedCivResources.none { it.resource.resourceType != Bonus }` - the stored
        // per-origin list, where a resource produced and used up still has its rows (stockpiles do not count)
        case "Resources": return !s.detailedCivResources(me.id).contains(where: { $0.amount != 0 && s.rs.resources[$0.resource]?.resourceType != "Bonus" }) ? 1 : 0
        case "Religion": return !s.religionEnabled ? 2 : (s.civs.allSatisfy { $0.religionName == nil && $0.pantheonBelief == nil } ? 1 : 0)
        case "Wonders": return s.cities(of: me.id).isEmpty && !me.explored.contains(where: { s.map[$0]?.naturalWonder != nil }) ? 1 : 0
        // Unciv 5.0.7 Projects.testState: hidden where the ruleset has no international project, disabled until one is available
        case "Projects": let names = projectNames(s); return names.isEmpty ? 2 : names.contains { s.internationalProjectIsAvailable($0, civId: me.id) } ? 0 : 1
        case "Notifications": return me.notifications.isEmpty && me.notificationLog.isEmpty ? 1 : 0
        default: return 0
        }
    }

    private func sorted<T>(_ items: [T], _ sort: GameController.OverviewSort, _ key: (T) -> Double) -> [T] { items.sorted { sort.descending ? key($0) > key($1) : key($0) < key($1) } }
    /// Unciv SortableGrid: `sortedWith(comparator)`, descending `comparator.reversed()` - stable, so equal rows keep the list's
    /// order - for a column whose comparator has a `thenBy`
    private func sorted<T>(_ items: [T], _ sort: GameController.OverviewSort, by less: (T, T) -> Bool) -> [T] { items.sorted { sort.descending ? less($1, $0) : less($0, $1) } }
    /// A text column: a locale collator (Unciv ISortableGridContentProvider.collator), descending the comparator reversed.
    /// `emptyLast` is UnitOverviewTabColumn's non-numeric comparator, which counts an empty cell as "😀zzz" - after every
    /// name ascending, before them descending; the Cities columns compare the plain text, so "" comes first ascending.
    private func sortedByName<T>(_ items: [T], _ sort: GameController.OverviewSort, emptyLast: Bool = false, _ key: (T) -> String) -> [T] {
        items.sorted { a, b in
            let ka = key(a), kb = key(b)
            if emptyLast && ka.isEmpty != kb.isEmpty { return sort.descending ? ka.isEmpty : kb.isEmpty }
            let order = LocaleCode.compare(ka, kb)
            return sort.descending ? order == .orderedDescending : order == .orderedAscending
        }
    }

    /// Unciv ISortableGridContentProvider.defaultSort: the text columns open ascending, the numbers descending.
    private func defaultDescending(for column: String) -> Bool {
        // Cities: name, construction, celebration, garrison and defence open ascending; Units: everything
        // but strength, ranged strength, movement and promotions. The unit columns' titles are UnitOverviewTabColumn's
        // headerLabel ?: name - "Name", "Action", "Closest city", "Promotions", "Upgrade", "Health", "XP"; the strength,
        // ranged strength and movement columns' headers are their Fonts glyphs.
        let ascending = [L("City"), L("Construction"), "🎉", "🛡", "🏰",
                         L("Name"), L("Action"), L("Closest city"), L("Upgrade"), L("Health"), L("XP")]
        return !ascending.contains(column)
    }

    /// Unciv SortableGrid: a grey separator under the header and another over the totals row (SortableGrid.kt:116-121)
    private func gridSeparator(_ cols: [(String, CGFloat)]) -> some View {
        Rectangle().fill(Theme.creamDim.opacity(0.5)).frame(width: cols.map { $0.1 }.reduce(0, +) + 4 * CGFloat(max(0, cols.count - 1)), height: 1).padding(.vertical, 2)
    }
    /// Unciv TabbedPager with a page's fixedContent (TabbedPager.kt:99-101, 397-408): the fixed part in a horizontal-only
    /// LinkedScrollPane over the content's own ScrollPane, the two scrolled sideways together, so the fixed part stays put
    /// while the content scrolls up and down. Ours: one horizontal scroll around both, the rows in their own vertical
    /// scroll under the fixed part; `target` (with its anchor) scrolls the rows to a row's id, as setPageScrollY does
    /// `centered`: a page narrower than the screen sits in the middle (as Unciv's TabbedPager centres a narrow page)
    private func pinnedGrid<F: View, C: View>(target: String? = nil, centered: Bool = false, @ViewBuilder fixed: () -> F, @ViewBuilder content: () -> C) -> some View {
        let rows = content()
        let fixedPart = fixed()
        return GeometryReader { geo in ScrollView(.horizontal, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 4) {
                // the header row in the section labels' soft gold, a hairline under it (11 Nov)
                fixedPart.foregroundStyle(Theme.goldDim)
                Rectangle().fill(Color.white.opacity(0.08)).frame(height: 0.5)
                ScrollViewReader { proxy in
                    ScrollView(.vertical) {
                        VStack(alignment: .leading, spacing: 4) { rows }
                    }
                    .onChange(of: target) { _, t in
                        guard let t else { return }
                        withAnimation { proxy.scrollTo(t, anchor: .center) }
                    }
                    .onAppear {
                        guard let t = target else { return }
                        DispatchQueue.main.async { proxy.scrollTo(t, anchor: .center) }
                    }
                }
            }
            // every overview table sits on the screens' card (11 Nov): the rows stood bare on the background
            .padding(.horizontal, 12).padding(.vertical, 8)
            .screenCard()
            .frame(minWidth: centered ? geo.size.width : nil, maxHeight: .infinity, alignment: .top)
        } }
    }
    /// A header's label: the column's stat icon where Unciv's header is one (ImageGetter.getStatIcon - Population, Food,
    /// Culture, Movement), every other symbol through InlineIcons; ConstructionIcon's header is empty
    private func headerLabel(_ id: String) -> Text {
        if id == "🏗" { return Text(verbatim: "") }
        if let stat = ["👥": "Population", "🍞": "Food", "🎭": "Culture", "👟": "Movement"][id] { return InlineIcons.art(stat, size: 12) }
        return InlineIcons.text(id, size: 12)
    }
    /// Unciv SortableGrid header with fixed column widths (the grid scrolls horizontally); toggleSort: the sorted column
    /// flips, another starts in its defaultSort (EditName's None makes it no button at all)
    private func gridHeader(_ cols: [(String, CGFloat)], _ sort: Binding<GameController.OverviewSort>) -> some View {
        HStack(spacing: 4) { ForEach(cols, id: \.0) { c in
            Button { guard c.0 != "✏️" && c.0 != "🏗" else { return }; if sort.wrappedValue.column == c.0 { sort.wrappedValue.descending.toggle() } else { sort.wrappedValue = GameController.OverviewSort(column: c.0, descending: defaultDescending(for: c.0)) } } label: {
                // ConstructionIcon.getHeaderActor = null: an EmptyHeaderElement, no label and no sorting
                HStack(spacing: 2) { headerLabel(c.0).font(Theme.small.bold()).foregroundStyle(Theme.gold).lineLimit(1); if sort.wrappedValue.column == c.0 { Image(systemName: sort.wrappedValue.descending ? "chevron.down" : "chevron.up").font(.system(size: 8)).foregroundStyle(Theme.gold) } }
                    .frame(width: c.1, alignment: .leading)
            }.buttonStyle(.uncivPlain)
        } }
    }
    /// Unciv CityOverviewTabColumn: Name, Status, Construction, Population, Food, Gold, Science, Production, Culture, Faith, WLTK, Garrison, CityDefense, Religion
    /// - Population's header is its stat icon (ImageGetter.getStatIcon("Population")), here 👥 - no "Pop" text
    private func cityColumns(_ s: GameState) -> [(String, CGFloat)] { visibleCityColumns(s, allCityColumns()) }
    /// Unciv 4.22.3/4.22.4 SortableGrid (a15c109b2, 734da71d4): a column whose isVisible(viewingPlayer) is false is left out of
    /// the header, the rows and the totals - Faith and Religion `viewingPlayer.isReligionEnabled()`
    private func visibleCityColumns<T>(_ s: GameState, _ items: [T]) -> [T] {
        guard !s.religionEnabled else { return items }
        let ids = allCityColumns().map(\.0)
        return items.enumerated().filter { $0.offset >= ids.count || (ids[$0.offset] != "🕊" && ids[$0.offset] != L("Religion")) }.map(\.element)
    }
    private func allCityColumns() -> [(String, CGFloat)] {
        var cols: [(String, CGFloat)] = [(L("City"), 110), ("⚑", 24), ("🏗", 24), (L("Construction"), 140), ("👥", 34), ("🍞", 34), ("💰", 34), ("🔬", 34), ("⚙️", 34), ("🎭", 34)]
        cols.append(("😊", 34))   // Unciv CityOverviewTabColumn.Happiness
        cols.append(("🕊", 34))
        cols += [("🎉", 80), ("🛡", 90), ("🏰", 64)]
        cols.append((L("Religion"), 100))
        return cols
    }
    /// Unciv SortableGrid.getTotalsRow: the sums under the columns that have one.
    private func cityTotalCells(_ s: GameState, _ me: Civilization) -> [String] {
        let list = s.cities(of: me.id)
        let stats = list.map { s.computeStats(for: $0) }
        // Unciv getTotalsActor: the sum of the rounded cell values
        func sum(_ f: (Stats) -> Double) -> String { "\(stats.map { Self.roundToInt(f($0.total)) }.reduce(0, +))" }
        var cells: [String] = ["\(L("Total")) \(list.count)", "", "", "",
                               "\(list.map { $0.population }.reduce(0, +))",
                               "\(stats.map { Self.roundToInt($0.foodSurplus) }.reduce(0, +))",
                               sum { $0.gold }, sum { $0.science }, sum { $0.production }, sum { $0.culture },
                               "\(list.map { Self.roundToInt(s.happinessBreakdown($0.civId, onlyCity: $0.id).total) }.reduce(0, +))"]
        cells.append(sum { $0.faith })
        cells += ["\(list.filter { $0.wltkdTurns > 0 }.count)", "\(list.filter { garrison(s, $0) != nil }.count)", ""]
        // Unciv Religion.getTotalsActor: nothing without cities or without a religion of our own (a pantheon is one, named
        // after its belief); otherwise the cities whose majority religion is ours
        if !list.isEmpty, let ours = me.religionName ?? me.pantheonBelief { cells.append("\(list.filter { s.majorityReligion(of: $0) == ours }.count)") }
        else { cells.append("") }
        return visibleCityColumns(s, cells)
    }

    @ViewBuilder
    private func cityTotals(_ s: GameState, _ me: Civilization, _ cols: [(String, CGFloat)]) -> some View {
        HStack(spacing: 4) {
            ForEach(Array(zip(cityTotalCells(s, me), cols).enumerated()), id: \.offset) { _, cell in
                Text(cell.0).font(Theme.small.bold()).foregroundStyle(Theme.gold).lineLimit(1).frame(width: cell.1.1, alignment: .leading)
            }
        }
    }

    /// Kotlin roundToInt (Math.round): floor(x + 0.5)
    static func roundToInt(_ d: Double) -> Int { Int((d + 0.5).rounded(.down)) }
    private func cityStatus(_ c: City) -> String { c.razing ? "🔥" : c.resistanceTurns > 0 ? "✊" : c.isPuppet ? "🎭" : "" }
    private func constructionText(_ s: GameState, _ c: City) -> String {
        // Unciv getCityProductionText: the name and getTurnsToConstructionString ("\n[progress/]cost⚙ turns⏳", then the
        // other currencies it can be bought with)
        if let p = c.currentProduction {
            return L(p.name) + s.turnsToConstructionString(p, in: c)
        }
        // a perpetual: its name and getProductionTooltip (production over the conversion rate per turn; nothing for Idle)
        let name = c.convertProductionTo
        if name.isEmpty || name == City.idleConstruction { return L(name) }
        let rate = max(1, Int((1 / max(0.0001, s.statConversionRate(c.civId, name))).rounded()))
        return L(name) + "\n\(Int((s.currentCityStats(c.id).total.production / Double(rate)).rounded()))/⏳"
    }
    private func garrison(_ s: GameState, _ c: City) -> Unit? { s.units(at: c.coord).first { $0.isMilitary && $0.def.isLand && $0.civId == c.civId } }
    private func cityCells(_ s: GameState, _ c: City) -> [String] {
        let st = s.computeStats(for: c)
        let buildingIcon: String = {
            // Unciv ConstructionIcon: no portrait for an empty queue, the perpetual's (Idle's too) otherwise
            guard let p = c.currentProduction else { return ["Gold": "💰", "Science": "🔬", "Culture": "🎵", "Faith": "🕊", "Food": "🍎", City.idleConstruction: "–"][c.convertProductionTo] ?? "" }
            if case .unit = p { return "⚔️" }
            if case .building(let n) = p { return s.rs.buildings[n]?.isAnyWonder == true ? "🏛" : "🏠" }
            return ""
        }()
        // Unciv CityOverviewTabColumn.getEntryValue: currentCityStats[stat].roundToInt(), shown unsigned
        var out = [L(c.name), cityStatus(c),   // EditName: `item.name.toTextButton(hideIcons = true)`, no capital mark (CityOverviewTabColumn.kt:49-53)
                    buildingIcon, constructionText(s, c), "\(c.population)", "\(Self.roundToInt(st.foodSurplus))", "\(Self.roundToInt(st.total.gold))", "\(Self.roundToInt(st.total.science))", "\(Self.roundToInt(st.total.production))", "\(Self.roundToInt(st.total.culture))"]
        out.append("\(Self.roundToInt(s.happinessBreakdown(c.civId, onlyCity: c.id).total))")
        out.append("\(Self.roundToInt(st.total.faith))")
        out.append(c.wltkdTurns > 0 ? "🎉 \(c.wltkdTurns)" : (c.demandedResource.isEmpty ? "" : L(c.demandedResource)))
        out.append(garrison(s, c).map { L(s.uncivDisplayName($0)) } ?? "")   // Unciv Garrison: unit.displayName()
        out.append("\(Int(s.cityStrength(c).rounded()))/\(s.cityMaxHealth(c))")
        out.append(s.majorityReligion(of: c) ?? "")
        return visibleCityColumns(s, out)
    }
    private func cities(_ s: GameState, _ me: Civilization) -> some View {
        let cols = cityColumns(s)
        return Panel(padding: 8) {
            VStack(alignment: .leading, spacing: 4) {
                pinnedGrid {
                    // CityOverviewTab.getFixedContent = grid.getHeader(): the header row and its separator
                    gridHeader(cols, $citySort)
                    gridSeparator(cols)
                } content: {
                        ForEach(sortedCities(s, me)) { c in
                            HStack(spacing: 4) {
                                ForEach(Array(zip(cityCells(s, c), cols).enumerated()), id: \.offset) { i, cell in
                                    // the construction cell is two lines (getCityProductionText: the name, then its progress and turns)
                                    let label = InlineIcons.text(cell.0, size: 10).font(Theme.small).lineLimit(cell.1.0 == L("Construction") ? 2 : 1).frame(width: cell.1.1, alignment: .leading)
                                    if i == 0 {
                                        // Unciv CityColumn: game.pushScreen { CityScreen(city) } - its exit comes back here
                                        Button { push("city"); controller.selectedCityId = c.id; close(); controller.afterSheetDismiss { controller.showCity = true } } label: { label }.buttonStyle(.uncivPlain)
                                    } else if cell.1.0 == "🛡", let g = garrison(s, c) {
                                        // Unciv Garrison: overviewScreen.select(Units, unit.id) - the Units grid keeps its own sort
                                        Button { highlightUnit = g.id; select("Units", s, me) } label: { label }.buttonStyle(.uncivPlain)
                                    } else if cell.1.0 == "🏗" {
                                        // Unciv ConstructionIcon.getEntryActor: getConstructionPortrait(currentConstructionFromQueue,
                                        // iconSize) - the construction's own picture (our art), a perpetual's our stat image
                                        Group {
                                            if let p = c.currentProduction { ArtIcon(name: p.name, folder: p.isUnit ? "UnitIcons" : "BuildingIcons", fallback: p.isUnit ? "person.fill" : "building.2.fill", size: 20) }
                                            else { PerpetualIcon(name: c.convertProductionTo, size: 20) }
                                        }.frame(width: cell.1.1, alignment: .leading)
                                    } else if cell.1.0 == L("Religion"), let r = s.majorityReligion(of: c), c.holyCityOf == r {
                                        // Unciv Religion: `if (religionThisIsTheHolyCityOf == cityReligion.name)
                                        // icon.addCapitalIndicator(..., "ReligionIcons/Holy")` (CityOverviewTabColumn.kt:196-198)
                                        HStack(spacing: 2) {
                                            ArtIcon(name: "Holy", folder: "ReligionIcons", fallback: "sparkle", size: 11)
                                            InlineIcons.text(cell.0, size: 10).font(Theme.small).lineLimit(1)
                                        }.frame(width: cell.1.1, alignment: .leading)
                                    } else if cell.1.0 == "🎉", c.wltkdTurns <= 0, !c.demandedResource.isEmpty {
                                        // Unciv WLTK: actionContext.showOneTimeNotification(getExploredResourcesNotification(civ, demandedResource))
                                        Button { if let n = s.exploredResourcesNotification(me.id, resource: c.demandedResource) { close(); controller.showOneTimeNotification(n, inList: false) } } label: { label }.buttonStyle(.uncivPlain)
                                    } else {
                                        label
                                    }
                                }
                            }
                        }
                        gridSeparator(cols)
                        cityTotals(s, me, cols)
                }
            }
        }
    }

    /// The overview is presented either by GameController.showOverview or by the top bar's own tab binding; dismiss() covers both.
    private func close() { controller.showOverview = false; dismiss() }
    /// Unciv game.pushScreen over the overview: popping `screen` comes back to this page (GameController.overviewReturn),
    /// `select` naming the row to select then
    private func push(_ screen: String, select: @escaping () -> String = { "" }) {
        controller.overviewReturn = GameController.OverviewReturn(screen: screen, page: tab, select: select)
    }

    private func sortedCities(_ s: GameState, _ me: Civilization) -> [City] {
        let list = s.cities(of: me.id)
        let o = citySort
        switch o.column {
        case L("City"): return sortedByName(list, o) { L($0.name) }   // Unciv: compareBy(collator) { it.name.tr(hideIcons = true) }
        case "⚑": return sorted(list, o) { $0.razing ? 3 : $0.resistanceTurns > 0 ? 2 : $0.isPuppet ? 1 : 0 }
        // Unciv Construction.getComparator: `currentConstructionName().tr(hideIcons = true)` - a perpetual one by its own name
        case L("Construction"): return sortedByName(list, o) { L($0.currentProduction?.name ?? $0.convertProductionTo) }
        case "👥": return sorted(list, o) { Double($0.population) }
        // Unciv CityOverviewTabColumn.getEntryValue: a stat column sorts on `currentCityStats[stat].roundToInt()` - the Int it
        // shows - so 2.4 and 1.6 Gold tie at 2 and keep the city list's order (CityOverviewTabColumn.kt:265-266)
        case "🍞": return sorted(list, o) { Double(Self.roundToInt(s.computeStats(for: $0).foodSurplus)) }
        case "⚙️": return sorted(list, o) { Double(Self.roundToInt(s.computeStats(for: $0).total.production)) }
        case "💰": return sorted(list, o) { Double(Self.roundToInt(s.computeStats(for: $0).total.gold)) }
        case "🔬": return sorted(list, o) { Double(Self.roundToInt(s.computeStats(for: $0).total.science)) }
        case "🎭": return sorted(list, o) { Double(Self.roundToInt(s.computeStats(for: $0).total.culture)) }
        case "🕊": return sorted(list, o) { Double(Self.roundToInt(s.computeStats(for: $0).total.faith)) }
        // WLTK: `super.getComparator().thenBy { it.demandedResource.tr(hideIcons = true) }` (:127-129)
        case "🎉": return sorted(list, o) { a, b in
            let ka = a.wltkdTurns > 0 ? 1 : 0, kb = b.wltkdTurns > 0 ? 1 : 0
            return ka != kb ? ka < kb : L(a.demandedResource) < L(b.demandedResource)
        }
        // Garrison: compareBy(collator) { it.getGarrison()?.name?.tr(hideIcons = true) ?: "" } (:157-158)
        case "🛡": return sortedByName(list, o) { garrison(s, $0).map { L($0.name) } ?? "" }
        // CityDefense: `compareBy { getEntryValue(it) }.thenBy { it.getMaxHealth() }` (:178)
        case "🏰": return sorted(list, o) { a, b in
            let da = s.cityStrength(a), db = s.cityStrength(b)
            return da != db ? da < db : s.cityMaxHealth(a) < s.cityMaxHealth(b)
        }
        case "😊": return sorted(list, o) { Double(Self.roundToInt(s.happinessBreakdown($0.civId, onlyCity: $0.id).total)) }
        // Unciv Religion.getEntryValue, "used only for sorting": the followers of OUR religion in the city, 0 without one
        case L("Religion"): return sorted(list, o) { c in (s.civ(c.civId).flatMap { $0.religionName ?? $0.pantheonBelief }).map { Double(s.followers(of: c)[$0] ?? 0) } ?? 0 }
        default: return list   // SortDirection.None: `data.asSequence()`, the civ's own city list
        }
    }
    /// Unciv MapUnit.getVisibleTilesInDistance(3).firstOrNull { it.isCityCenter() }: the Closest city cell and its sort key
    private func closestCity(_ s: GameState, _ u: Unit, _ visible: Set<HexCoord>) -> City? {
        s.map.tilesWithin(u.coord, radius: 3).first { visible.contains($0) && s.city(at: $0) != nil }.flatMap { s.city(at: $0) }
    }
    private func sortedUnits(_ s: GameState, _ me: Civilization) -> [Unit] {
        let list = s.units(of: me.id)
        let o = unitSort
        let visible = s.visibleTiles(for: me.id)
        switch o.column {
        // Unciv UnitOverviewTabColumn.Name: displayName(), translated
        case L("Name"): return sortedByName(list, o, emptyLast: true) { L(s.uncivDisplayName($0)) }
        case L("Action"): return sortedByName(list, o, emptyLast: true) { actionText(s, $0).map { L($0) } ?? "" }
        case "⚔": return sorted(list, o) { Double($0.def.strength) }
        case "🏹": return sorted(list, o) { Double($0.def.rangedStrength) }
        case "👟": return sorted(list, o) { s.maxMovement(of: $0) * 100 + $0.movementLeft }
        case L("Closest city"): return sortedByName(list, o, emptyLast: true) { closestCity(s, $0, visible).map { L($0.name) } ?? "" }   // Unciv getEntryString: `name.tr(hideIcons = true)`
        // Unciv Promotions.getEntryValue: (canBePromoted() ? 10000 : 0) + promotions.size
        case L("Promotions"): return sorted(list, o) { Double((canBePromoted(s, $0) ? 10000 : 0) + $0.promotions.count) }
        case L("Upgrade"): return sortedByName(list, o, emptyLast: true) { UnitUpgradeMenuView.upgradeTargets(s, $0).first.map { L($0.name) } ?? "" }
        case L("Health"): return sorted(list, o) { Double($0.health) }
        case L("XP"): return sorted(list, o) { Double($0.xpForNextPromotion) * 1_000_000 + Double($0.currentXP) }
        // SortDirection.None: `data.asSequence()` over getCivUnits() - the civ's unit list, as "Next unit" rotates it
        default: return list
        }
    }
    /// Unciv UnitPromotions.getPromotions(sorted = true) as UnitOverviewTabHelpers asks it: the ruleset's order once the unit
    /// has several, else its own; names the ruleset does not know are skipped
    static func overviewPromotions(_ s: GameState, _ u: Unit) -> [String] {
        let names = u.promotions.count > 1 ? s.rs.promotionOrder.map(\.name).filter { u.promotions.contains($0) } : u.promotions
        return names.filter { s.rs.promotions[$0] != nil }
    }
    /// Unciv UnitPromotions.canBePromoted: a promotion to take - one the XP pays for, or a free one
    private func canBePromoted(_ s: GameState, _ u: Unit) -> Bool { !s.availablePromotions(for: u).isEmpty }
    /// Unciv UnitOverviewTabColumn totals: how many units, how many can upgrade, how many are hurt, total XP.
    @ViewBuilder
    private func unitTotals(_ s: GameState, _ me: Civilization, _ cols: [(String, CGFloat)]) -> some View {
        let list = s.units(of: me.id)
        let cells = ["\(list.count)", "", "", "", "", "", "",   // Name's getTotalsActor: `items.count().toCenteredLabel()` (UnitOverviewTabColumn.kt:47)
                     "",
                     "\(list.filter { !UnitUpgradeMenuView.upgradeTargets(s, $0).isEmpty }.count)",
                     "\(list.filter { $0.health < 100 }.count)",
                     "\(list.reduce(0) { $0 + $1.currentXP })"]
        HStack(spacing: 4) {
            ForEach(Array(zip(cells, cols).filter { $0.1.1 > 0 }.enumerated()), id: \.offset) { _, cell in   // a hidden (0-wide) column left out
                Text(cell.0).font(Theme.small.bold()).foregroundStyle(Theme.gold).lineLimit(1).frame(width: cell.1.1, alignment: .leading)
            }
        }
    }

    /// Unciv UnitSupplyTable: an ExpanderTab "Unit Supply" over the units grid (UnitOverviewTab's fixed content), opened at
    /// the start - with the exclamation icon - only while there is a deficit; its rows the supply breakdown
    private func unitSupplyTable(_ s: GameState, _ me: Civilization) -> some View {
        // Unciv addLabeledValue: getBaseUnitSupply, getUnitSupplyFromCities, getUnitSupplyFromPop - the civ's difficulty and
        // its uniques under their conditionals, UnitSupplyPerPop included
        let baseSupply = s.baseUnitSupply(me.id)
        let citySupply = s.unitSupplyFromCities(me.id)
        let popSupply = s.unitSupplyFromPop(me.id)
        let deficit = s.unitSupplyDeficit(me.id)
        // the ExpanderTab's icon: OtherIcons/ExclamationMark while there is a deficit
        return Expander(L("Unit Supply"), open: Binding(get: { unitSupplyOpen ?? (deficit > 0) }, set: { unitSupplyOpen = $0 }), compact: true,
                        icon: deficit > 0 ? "ExclamationMark" : nil) {
            VStack(alignment: .leading, spacing: 2) {
                supplyRow(L("Base Supply"), "\(baseSupply)"); supplyRow(L("Cities"), "\(citySupply)"); supplyRow(L("Population"), "\(popSupply)")
                Divider2()
                supplyRow(L("Total Supply"), "\(s.unitSupply(me.id))"); supplyRow(L("In Use"), "\(s.units(of: me.id).count)")
                Divider2()
                supplyRow(L("Supply Deficit"), "\(deficit)"); supplyRow(L("Production Penalty"), "\(Int(s.unitSupplyProductionPenalty(me.id)))%")
                if deficit > 0 { Text(L("Increase your supply or reduce the amount of units to remove the production penalty")).font(Theme.small).foregroundStyle(Theme.danger).fixedSize(horizontal: false, vertical: true) }
            }
        }
    }
    private func units(_ s: GameState, _ me: Civilization) -> some View {
        Panel(padding: 8) {
            VStack(alignment: .leading, spacing: 4) {
                // Unciv UnitOverviewTabColumn: Name, Action, Strength, Ranged, Movement, Closest city, Promotions, Upgrade, Health, XP
                // EditName's isVisible since 4.22.3/4.22.4: `!viewingPlayer.isSpectator()` - a spectator gets no rename column
                let cols: [(String, CGFloat)] = [(L("Name"), 110), ("✏️", me.isSpectator ? 0 : 26), (L("Action"), 70), ("⚔", 34), ("🏹", 34), ("👟", 44), (L("Closest city"), 90), (L("Promotions"), 120), (L("Upgrade"), 90), (L("Health"), 50), (L("XP"), 56)]
                let w = cols.map { $0.1 }
                let shownCols = cols.filter { $0.1 > 0 }
                let visible = s.visibleTiles(for: me.id)
                // Unciv UnitOverviewTabHelpers: `viewingPlayer.isCurrentPlayer() && GUI.isAllowedChangeState()`
                let canEnable = controller.isMyTurn && !me.isSpectator
                pinnedGrid(target: unitScrollTarget) {
                    // UnitOverviewTab.getFixedContent: the Unit Supply table over the grid's header (UnitOverviewTab.kt:84-89)
                    unitSupplyTable(s, me).frame(width: w.reduce(0, +) + 4 * CGFloat(shownCols.count - 1), alignment: .leading)
                    gridHeader(shownCols, $unitSort)
                    gridSeparator(shownCols)
                } content: {
                        ForEach(sortedUnits(s, me)) { u in
                            let closest = closestCity(s, u, visible)
                            let promotable = canBePromoted(s, u)
                            HStack(spacing: 4) {
                                // Unciv UnitOverviewTabColumn.Name: the unit's displayName() - "name ([unit])", its religion too;
                                // showWorldScreenAt(unit): resetToWorldScreen, setCenterPosition(its tile, forceSelectUnit = unit)
                                Button { close(); controller.setCenterPosition(u.coord, forceSelectUnit: u.id); controller.refresh(full: false) } label: { Text(verbatim: L(s.uncivDisplayName(u))).font(Theme.small).lineLimit(1).foregroundStyle(highlightUnit == u.id ? Theme.gold : s.isIdle(u) ? Theme.cream : Color(white: 0.75)).frame(width: w[0], alignment: .leading) }.buttonStyle(.uncivPlain)   // a unit that is not idle: LIGHT_GRAY (UnitOverviewTabColumn.kt:36-40)
                                // Unciv EditName: UnitRenamePopup over the overview for this row's unit; OK updates the
                                // grid and selects the row - the map's selection is not touched
                                if !me.isSpectator {
                                    Button { renameUnitId = u.id } label: {
                                        Image(systemName: "pencil").font(.system(size: 10)).foregroundStyle(Theme.gold).frame(width: w[1], alignment: .leading)
                                    }.buttonStyle(.uncivPlain)
                                }
                                Text(actionText(s, u).map { L($0) } ?? "").font(Theme.small).lineLimit(1).frame(width: w[2], alignment: .leading)
                                Text(u.def.strength > 0 ? trNum(u.def.strength) : "").font(Theme.small).frame(width: w[3], alignment: .leading)
                                Text(u.def.rangedStrength > 0 ? trNum(u.def.rangedStrength) : "").font(Theme.small).frame(width: w[4], alignment: .leading)
                                Text(L(UnitPanel.movementString(s, u)))   // Movement column: getMovementString().toLabel()
                                    .font(Theme.small).frame(width: w[5], alignment: .leading)
                                // Unciv ClosestCity: showWorldScreenAt(closestCityTile) - setCenterPosition with selectUnit
                                Button { if let cc = closest { close(); controller.setCenterPosition(cc.coord); controller.refresh(full: false) } } label: { Text(closest.map { L($0.name) } ?? "").font(Theme.small).lineLimit(1).foregroundStyle(closest?.coord == u.coord ? Theme.good : Theme.cream).frame(width: w[6], alignment: .leading) }.buttonStyle(.uncivPlain)
                                // Unciv getPromotionsTable: the star while canBePromoted(), dimmed unless the unit could take it now;
                                // a click opens the picker to promote (canEnable) or at least to look at the promotions it has
                                // game.pushScreen { PromotionPickerScreen(unit) { update(); select(Units, key) } }: the picker for
                                // this row's unit, back here when it closes - on the row when a promotion or a name was taken
                                Button { if (canEnable && promotable) || !u.promotions.isEmpty {
                                    let id = u.id, before = (u.promotions, u.customName)
                                    push("promotions") { controller.state.unit(id).map { $0.promotions != before.0 || $0.customName != before.1 } == true ? "\(id)" : "" }
                                    controller.promotionUnitId = id; close(); controller.afterSheetDismiss { controller.showPromotions = true }
                                } } label: {
                                    // updatePromotionsTable: the promotions' portraits (getPromotions(sorted = true)) in lines of at
                                    // most 8, the icon count (star included) spread evenly over them, then OtherIcons/Star in
                                    // GOLDENROD - darkened a quarter unless the unit could take it now - after the last line
                                    let promos = Self.overviewPromotions(s, u)
                                    let iconCount = promos.count + (promotable ? 1 : 0)
                                    let perLine = promos.isEmpty ? 1 : (iconCount - 1) / ((iconCount - 1) / 8 + 1) + 1
                                    let lines = stride(from: 0, to: promos.count, by: perLine).map { Array(promos[$0..<min(promos.count, $0 + perLine)]) }
                                    HStack(alignment: .bottom, spacing: 0) {
                                        VStack(alignment: .leading, spacing: 0) {
                                            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                                                HStack(spacing: 0) { ForEach(line, id: \.self) { p in PromotionPortrait(name: p, size: 13) } }
                                            }
                                        }
                                        if promotable {
                                            ArtIcon(name: "Star", folder: "OtherIcons", fallback: "star.fill", size: 13).colorMultiply(Color(red: 0.855, green: 0.647, blue: 0.125))
                                                .brightness(canEnable && u.hasMovement && u.attacksThisTurn == 0 ? 0 : -0.25).padding(.leading, 4)
                                        }
                                    }.frame(width: w[7], alignment: .leading)
                                }.buttonStyle(.uncivPlain)
                                // Unciv UnitOverviewTabHelpers.getUpgradeTable: one icon per upgrade this unit could
                                // take (getUpgradeActionAnywhere, so units abroad show it too), green when it can be
                                // done right now and dimmed when not. Clicking opens the UnitUpgradeMenu - cost,
                                // what changes and a confirm button - it never spends gold by itself.
                                HStack(spacing: 3) {
                                    ForEach(UnitUpgradeMenuView.upgradeTargets(s, u)) { target in
                                        Button { upgradeMenuUnit = (u.id, target.name) } label: {
                                            HStack(spacing: 2) {
                                                ArtIcon(name: target.name, folder: "Units", fallback: "arrow.up.circle.fill", size: 16)
                                                Text(verbatim: L(target.name)).font(Theme.small).lineLimit(1)
                                            }.foregroundStyle(canEnable && UnitUpgradeMenuView.canPerform(s, u, to: target) ? Theme.good : Theme.good.opacity(0.5))   // enable = canEnable && action != null (UnitOverviewTabHelpers.kt:64-71)
                                        }.buttonStyle(.uncivPlain)
                                    }
                                }.frame(width: w[8], alignment: .leading)
                                Text(u.health < 100 ? "\(u.health)" : "").font(Theme.small).frame(width: w[9], alignment: .leading)
                                Text(u.isMilitary ? "\(u.currentXP)/\(u.xpForNextPromotion)" : "").font(Theme.small).lineLimit(1).frame(width: w[10], alignment: .leading)
                            }
                            .id("unit-\(u.id)")
                        }
                        gridSeparator(shownCols)
                        unitTotals(s, me, cols)
                }
            }
        }
    }
    /// A narrow column's header: one word to a line, each line kept whole and shrunk to the column's width
    static func stackedHeader(_ text: String) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(text.split(separator: " ").enumerated()), id: \.offset) { _, word in
                Text(String(word)).font(Theme.small.bold()).lineLimit(1).minimumScaleFactor(0.6)
            }
        }
        .frame(maxWidth: .infinity)
    }
    private func supplyRow(_ label: String, _ value: String) -> some View { HStack { Text(label).font(Theme.small); Spacer(); Text(value).font(Theme.small.bold()) } }
    /// Unciv UnitOverviewTabHelpers.getActionText, untranslated: what the unit's `action` says, nil (an empty cell) when it
    /// has none and is not working an improvement. Our order stands for Unciv's action string (GameInfoSerialization.unitJSON):
    /// nothing, a build order and automation leave `action` null, Connect road is an automated "Connect road", and a
    /// set-up siege unit's action is "Set up" whatever it was before.
    private func actionText(_ s: GameState, _ u: Unit) -> String? {
        // getWorkerActionText: the improvement in progress on its tile, while it has movement and could build it
        let workerText: String? = {
            guard u.hasMovement, let t = s.map[u.coord], let imp = t.improvementInProgress, s.unitCanBuildImprovement(u, imp, t) else { return nil }
            return imp
        }()
        if u.isSetUp { return "Set up" }
        switch u.order {
        case .none, .build, .automate: return workerText                 // `action == null -> workerText`
        case .fortify, .fortifyUntilHealed: return "Fortify"             // isFortified(): action.startsWith("Fortify")
        case .guardPost: return "Guard"                                  // isGuarding()
        case .moveTo: return "Moving"                                    // isMoving(): action.startsWith("moveTo")
        case .connectRoad: return workerText.map { "[\($0)] ⛏" } ?? "Connect road"   // isAutomated() && workerText != null: "[$workerText] ${Fonts.automate}"
        case .sleep: return "Sleep"
        case .sleepUntilHealed: return "Sleep until healed"
        case .explore: return "Explore"
        }
    }

    /// Unciv ResourcesOverviewTab: the per-origin breakdown of where a resource's supply comes from.
    @ViewBuilder
    private func resourceOrigins(_ s: GameState, _ me: Civilization, _ resource: String) -> some View {
        let entries = s.detailedCivResources(me.id).filter { $0.resource == resource && $0.amount != 0 }
        let byOrigin = Dictionary(grouping: entries, by: { $0.origin }).mapValues { $0.reduce(0) { $0 + $1.amount } }
        ForEach(byOrigin.keys.sorted(), id: \.self) { origin in
            HStack {
                Text("  " + L(origin)).font(Theme.small).foregroundStyle(Theme.creamDim)
                Spacer()
                Text(L("\(byOrigin[origin] ?? 0)")).font(Theme.small).foregroundStyle((byOrigin[origin] ?? 0) < 0 ? .red : Theme.creamDim)
            }
        }
    }

    /// Unciv Tile.countAsUnimproved: a resource the civ can see, not a bonus one, that the tile does not provide
    private func countAsUnimproved(_ s: GameState, _ me: Civilization, _ t: Tile) -> Bool {
        guard let r = t.resource, let def = s.rs.resources[r], s.canSeeResource(r, civId: me.id), def.resourceType != "Bonus" else { return false }
        return !s.tileProvidesResources(t, civ: me)
    }

    /// Unciv ResourcesOverviewTab, laid out as its vertical variant: a row per civ-wide, non-bonus resource shown on the
    /// world screen (by type, then translated name) - its image (tap: where it lies), its name (tap: Civilopedia; red in
    /// deficit), the amount per origin, the total, then Unimproved (tap: those tiles), WLTK+, WLTK-, Trade offer and
    /// Stockpile when any resource has one.
    private func resources(_ s: GameState, _ me: Civilization) -> some View {
        let drill = s.detailedCivResources(me.id)
        var extra: [(resource: String, origin: String, amount: Int)] = []
        func add(_ r: String, _ o: String, _ n: Int) {
            if let i = extra.firstIndex(where: { $0.resource == r && $0.origin == o }) { extra[i].amount += n } else { extra.append((r, o, n)) }
        }
        func addUnimproved(_ c: City) { for t in c.tiles.compactMap({ s.map[$0] }) where countAsUnimproved(s, me, t) { add(t.resource!, "Unimproved", 1) } }
        for c in s.cities(of: me.id) {
            if !c.demandedResource.isEmpty { add(c.demandedResource, c.isCelebrating ? "CelebratingWLTK" : "DemandingWLTK", 1) }
            addUnimproved(c)
        }
        for o in s.civs where me.metCivs.contains(o.id) {
            // Unciv: `otherCiv.tradeRequests.filter { requestingCiv == us }` → `trade.theirOffers` - the request is stored
            // reversed (TradeTable / automation: `currentTrade.reverse()`), so its theirOffers are what WE offer ("Resources
            // we're offering in trades")
            for off in s.pendingOffers where off.from == me.id && off.to == o.id && !off.isFriendshipRequest { for r in off.give.resources where s.rs.resources[r] != nil { add(r, "TradeOffer", 1) } }
            if o.isCityState && s.ally(of: o.id) == me.id { for c in s.cities(of: o.id) { addUnimproved(c) } }
        }
        for r in s.rs.resources.values where r.resourceType == "Strategic" && s.canSeeResource(r.name, civId: me.id) { add(r.name, "No source", 0) }
        for name in me.resourceStockpiles.keys.sorted() {
            guard let r = s.rs.resources[name], !r.uniques.hasUnique("Not shown on world screen", in: s, .init(civId: me.id)) else { continue }
            add(name, "Stockpile", me.resourceStockpiles[name] ?? 0)
        }
        let typeOrder = ["Luxury", "Strategic", "Bonus"]
        var names: [String] = []
        for n in drill.map(\.resource) + extra.map(\.resource) where !names.contains(n) { names.append(n) }
        let resources = names.compactMap { s.rs.resources[$0] }
            .filter { $0.resourceType != "Bonus" && !$0.uniques.hasUnique("Not shown on world screen", in: s, .init(civId: me.id)) && !$0.isCityWide }
            .sorted { a, b in
                let ta = typeOrder.firstIndex(of: a.resourceType) ?? 3, tb = typeOrder.firstIndex(of: b.resourceType) ?? 3
                return ta != tb ? ta < tb : LocaleCode.compare(L(a.name), L(b.name)) == .orderedAscending
            }
        var origins: [String] = []
        for o in drill.map(\.origin) where !origins.contains(o) { origins.append(o) }
        var grouped: [(key: String, members: [String])] = []
        for o in origins {
            let k = o.hasSuffix("+") ? String(o.dropLast()) : o
            if let i = grouped.firstIndex(where: { $0.key == k }) { grouped[i].members.append(o) } else { grouped.append((k, [o])) }
        }
        let extraCaptions = ["Unimproved": "Unimproved", "CelebratingWLTK": "WLTK+", "DemandingWLTK": "WLTK-", "TradeOffer": "Trade offer", "Stockpile": "Stockpile"]
        var extraOrigins: [String] = []
        for o in extra.map(\.origin) where extraCaptions[o] != nil && !extraOrigins.contains(o) { extraOrigins.append(o) }
        func amount(_ r: String, _ o: String) -> Int? { drill.contains { $0.resource == r && $0.origin == o } ? drill.filter { $0.resource == r && $0.origin == o }.reduce(0) { $0 + $1.amount } : nil }
        func extraAmount(_ r: String, _ o: String) -> Int? { extra.first { $0.resource == r && $0.origin == o }?.amount }
        func total(_ r: String) -> Int { drill.filter { $0.resource == r }.reduce(0) { $0 + $1.amount } }
        /// Unciv ResourcesOverviewTab.isDeficit
        func deficit(_ r: ResourceDef, _ o: String, _ n: Int) -> Bool {
            if r.isStockpiled && o != "Stockpile" { return n < -(extraAmount(r.name, "Stockpile") ?? 0) }
            if o != "Total" { return n < 0 && total(r.name) < 0 }
            if n != 0 { return n < 0 }
            return (extraAmount(r.name, "DemandingWLTK") ?? 0) > 0
        }
        func label(_ r: ResourceDef, _ o: String, _ n: Int) -> some View {
            Text((r.isStockpiled && n >= 0 && o != "Stockpile" ? "+" : "") + "\(n)").font(Theme.caption).foregroundStyle(deficit(r, o, n) ? Theme.danger : Theme.cream)
        }
        let horizontalCaptions = ["Unimproved": "Unimproved", "CelebratingWLTK": "We Love The King Day", "DemandingWLTK": "WLTK demand", "TradeOffer": "Trade offer", "Stockpile": "Stockpiled resources"]
        func resourceImage(_ r: ResourceDef) -> some View {
            Button {
                if let n = s.exploredResourcesNotification(me.id, resource: r.name) { close(); controller.showOneTimeNotification(n, inList: false) }
            } label: { ArtIcon(name: r.name, folder: "ResourceIcons", fallback: "leaf.fill", size: 36) }.buttonStyle(.uncivPlain)
        }
        @ViewBuilder func extraLabel(_ r: ResourceDef, _ o: String) -> some View {
            if let n = extraAmount(r.name, o) {
                if o == "Unimproved" {
                    Button {
                        if let item = s.exploredResourcesNotification(me.id, resource: r.name, filter: { t in
                            guard let owner = t.ownerCivId, owner == me.id || (s.civ(owner)?.isCityState == true && s.ally(of: owner) == me.id) else { return false }
                            return countAsUnimproved(s, me, t)
                        }) { close(); controller.showOneTimeNotification(item, inList: false) }
                    } label: { label(r, o, n) }.buttonStyle(.uncivPlain)
                } else { label(r, o, n) }
            } else { Color.clear.frame(width: 1, height: 1) }
        }
        // Unciv getTurnImage: the "Turn right" icon in a light grey circle (turned a quarter in the vertical layout) - a tap
        // switches between the two layouts (ResourcesTabPersistableData.vertical, horizontal by default)
        let turnButton = Button { resourcesVertical.toggle(); UserSettings.overviewResourcesVertical = resourcesVertical } label: {
            ArtIcon(name: "Turn right", folder: "OtherIcons", fallback: "arrow.turn.up.right", size: 24).colorMultiply(Theme.panelDark)
                .rotationEffect(.degrees(resourcesVertical ? 90 : 0))
                .frame(width: 36, height: 36).background(Circle().fill(Theme.creamDim))
        }.buttonStyle(.uncivPlain)
        let vSep = Rectangle().fill(Theme.creamDim.opacity(0.5)).frame(width: 1).gridCellUnsizedAxes(.vertical)   // addSeparatorVertical(Color.GRAY)
        let cw = columnWidths["Resources"] ?? [:]
        return Group { if !resourcesVertical {
          ScrollView(.horizontal, showsIndicators: false) {
                // updateHorizontal: the icons across the top; a row per origin; a grey separator; Total; a separator and a
                // row per origin outside the totals
                Grid(alignment: .center, horizontalSpacing: 14, verticalSpacing: 8) {
                    GridRow { turnButton; ForEach(resources, id: \.name) { r in resourceImage(r) } }
                    Divider2().gridCellUnsizedAxes(.horizontal)
                    ForEach(origins, id: \.self) { o in
                        GridRow {
                            Text(L(o.hasSuffix("+") ? String(o.dropLast()) : o)).font(Theme.caption).gridColumnAlignment(.leading)
                            ForEach(resources, id: \.name) { r in if let n = amount(r.name, o) { label(r, o, n) } else { Color.clear.frame(width: 1, height: 1) } }
                        }
                    }
                    Rectangle().fill(Theme.creamDim.opacity(0.5)).frame(height: 1).gridCellUnsizedAxes(.horizontal)
                    GridRow {
                        Text(L("Total")).font(Theme.caption)
                        ForEach(resources, id: \.name) { r in label(r, "Total", total(r.name)) }
                    }
                    if !extraOrigins.isEmpty {
                        Divider2().gridCellUnsizedAxes(.horizontal)
                        ForEach(extraOrigins, id: \.self) { o in
                            GridRow {
                                Text(L(horizontalCaptions[o]!)).font(Theme.caption)
                                ForEach(resources, id: \.name) { r in extraLabel(r, o) }
                            }
                        }
                    }
                }
                .padding(10)
          }
        } else {
            // updateVertical: the origin captions across the top with grey vertical separators before the origins and after
            // Total, a separator under them - the page's fixedContent, above the rows' scroll, its columns equalized with
            // the rows' (equalizeColumns(fixedContent, this)); a row per resource
            let g0 = 2, total0 = 2 + grouped.count, extra0 = 3 + grouped.count
            pinnedGrid(centered: true) {
                Grid(alignment: .center, horizontalSpacing: 14, verticalSpacing: 8) {
                    GridRow {
                        turnButton.overviewColumn(0, cw); Color.clear.frame(width: 1, height: 1).overviewColumn(1, cw); vSep
                        // (Unciv's toLabel() does not wrap: a caption keeps its one line and the table grows - the page scrolls)
                        ForEach(Array(grouped.enumerated()), id: \.element.key) { i, g in Text(L(g.key)).font(Theme.caption).overviewColumn(g0 + i, cw) }
                        Text(L("Total")).font(Theme.caption).overviewColumn(total0, cw)
                        vSep
                        ForEach(Array(extraOrigins.enumerated()), id: \.element) { i, o in Text(L(extraCaptions[o]!)).font(Theme.caption).overviewColumn(extra0 + i, cw) }
                    }
                    Divider2().gridCellUnsizedAxes(.horizontal)
                }
                .padding(.horizontal, 10).padding(.top, 10)
            } content: {
                Grid(alignment: .center, horizontalSpacing: 14, verticalSpacing: 8) {
                    ForEach(resources, id: \.name) { r in
                        GridRow {
                            resourceImage(r).overviewColumn(0, cw)
                            Button { push("civilopedia"); close(); controller.civilopediaEntry = "Resource/\(r.name)"; controller.showCivilopedia = true } label: {
                                Text(verbatim: L(r.name)).font(Theme.caption).foregroundStyle(deficit(r, "Total", total(r.name)) ? Theme.danger : Theme.cream)
                            }.buttonStyle(.uncivPlain).overviewColumn(1, cw, alignment: .leading)
                            vSep
                            ForEach(Array(grouped.enumerated()), id: \.element.key) { i, g in
                                HStack(spacing: 10) { ForEach(g.members, id: \.self) { o in if let n = amount(r.name, o) { label(r, o, n) } } }.overviewColumn(g0 + i, cw)
                            }
                            label(r, "Total", total(r.name)).overviewColumn(total0, cw)
                            vSep
                            ForEach(Array(extraOrigins.enumerated()), id: \.element) { i, o in extraLabel(r, o).overviewColumn(extra0 + i, cw) }
                        }
                    }
                }
                .padding(.horizontal, 10).padding(.bottom, 10)
            }
            .onPreferenceChange(OverviewColumnWidths.self) { columnWidths["Resources"] = $0 }
        } }
    }

    /// Unciv WonderOverviewTab / WonderInfo.collectInfo: the world wonders the player may see (shouldBeDisplayed: not hidden
    /// from this game's Civilopedia, era up to its own - none without an era hidden) and every wonder some city has built,
    /// by era then translated name under a line in the era's colour, then the map's natural wonders by translated name.
    /// Columns: image (Civilopedia), name, status (Owned, the owner's name when merely known, Not found, Not built,
    /// Unknown) and location (a tap centres the map).
    private func wonders(_ s: GameState, _ me: Civilization) -> some View {
        func eraOf(_ w: BuildingDef) -> Int? { w.requiredTech.flatMap { s.rs.techs[$0]?.era }.map { s.rs.eraIndex($0) } }
        let myEra = s.rs.eraIndex(me.eraName)
        // collectInfo: only the pre-populated entries are Hidden; the loop over the cities' built wonders overwrites a
        // Hidden entry with Owned / Known / NotFound, so a built wonder is listed whatever its era or the settings
        let builtNames = Set(s.cities.flatMap { $0.buildings })
        let all = s.rs.buildings.values.filter { w in
            w.isWonder && (builtNames.contains(w.name)
                || (!ObjectDescriptions.hiddenFromCivilopedia(building: w, s: s, rs: s.rs) && (eraOf(w).map { $0 <= myEra } ?? true)))
        }
            .sorted { a, b in
                let ea = eraOf(a) ?? 100, eb = eraOf(b) ?? 100
                return ea != eb ? ea < eb : LocaleCode.compare(L(a.name), L(b.name)) == .orderedAscending
            }
        let placed = Dictionary(s.map.tiles.compactMap { t in t.naturalWonder.map { ($0, t) } }, uniquingKeysWith: { a, _ in a })
        let naturalWonders = placed.keys.sorted { LocaleCode.compare(L($0), L($1)) == .orderedAscending }
        let cw = columnWidths["Wonders"] ?? [:]
        // the era and Natural Wonders lines span the four columns with no width of their own (gridCellUnsizedAxes): the
        // rows' cells size the grid, and the line fills what they leave - a width added up from the measured columns came
        // out wider than the grid and pushed the era's name past its right edge
        // WonderOverviewTab.fixedContent: an empty cell, Name, Status, Location - above the rows' scroll, its columns
        // equalized with the rows' (equalizeColumns(fixedContent, this))
        return pinnedGrid(centered: true) {
            Grid(alignment: .center, horizontalSpacing: 18, verticalSpacing: 10) {
                GridRow {
                    Color.clear.frame(width: 1, height: 1).overviewColumn(0, cw)
                    Text(L("Name")).overviewColumn(1, cw, alignment: .leading); Text(L("Status")).overviewColumn(2, cw, alignment: .leading); Text(L("Location")).overviewColumn(3, cw, alignment: .leading)
                }.font(Theme.caption)
            }.padding(.top, 6)
        } content: {
          Grid(alignment: .center, horizontalSpacing: 18, verticalSpacing: 10) {
            ForEach(all) { w in
                let era = eraOf(w)
                let groupName = era.map { s.rs.eras[min($0, s.rs.eras.count - 1)].name } ?? "Other"
                if all.first(where: { eraOf($0) == era })?.name == w.name {
                    let color = era.map { eraColor(s, $0) } ?? Color.white
                    // (Unciv 4X's minimal look, 20 Oct: a hairline and the era's name in small caps, in its colour)
                    Color.clear.frame(height: 12).frame(maxWidth: .infinity).overlay { HStack(spacing: 6) { Rectangle().fill(color.opacity(0.45)).frame(height: 0.5); Text(L(groupName).uppercased()).font(Theme.font(.xs, weight: .semibold)).tracking(1).foregroundStyle(color.opacity(0.9)).fixedSize() } }.gridCellUnsizedAxes(.horizontal).gridCellColumns(4)
                }
                // collectInfo walks gameInfo.getCities() (civ by civ) and the last city with the wonder writes the entry
                let owner = s.civs.flatMap { s.cities(of: $0.id) }.last { $0.buildings.contains(w.name) }
                let status: String = {
                    guard let o = owner else { return L("Not built") }
                    if o.civId == me.id { return L("Owned") }
                    if me.explored.contains(o.coord) { return L(s.civ(o.civId)?.nation ?? "") }
                    return L("Not found")
                }()
                GridRow {
                    Button { push("civilopedia"); close(); controller.civilopediaEntry = "Wonder/\(w.name)"; controller.showCivilopedia = true } label: {
                        ArtIcon(name: w.name, folder: "BuildingIcons", fallback: "building.columns.fill", size: 36)
                    }.buttonStyle(.uncivPlain).overviewColumn(0, cw)
                    Text(verbatim: L(w.name)).font(Theme.caption).overviewColumn(1, cw, alignment: .leading)
                    Text(status).font(Theme.caption).overviewColumn(2, cw, alignment: .leading)
                    Group {
                        if let o = owner, o.civId == me.id || me.explored.contains(o.coord) {
                            // Unciv WonderOverviewTab: resetToWorldScreen, setCenterPosition(wonder.location.position)
                            Button { close(); controller.setCenterPosition(o.coord); controller.refresh(full: false) } label: { Text(verbatim: L(o.name)).font(Theme.caption) }.buttonStyle(.uncivPlain)
                        } else { Color.clear.frame(width: 1, height: 1) }
                    }.overviewColumn(3, cw, alignment: .leading)
                }
            }
            if !naturalWonders.isEmpty {
                let forest = Color(red: 0.13, green: 0.55, blue: 0.13)
                Color.clear.frame(height: 12).frame(maxWidth: .infinity).overlay { HStack(spacing: 6) { Rectangle().fill(forest.opacity(0.45)).frame(height: 0.5); Text(L("Natural Wonders").uppercased()).font(Theme.font(.xs, weight: .semibold)).tracking(1).foregroundStyle(forest).fixedSize() } }.gridCellUnsizedAxes(.horizontal).gridCellColumns(4)
                ForEach(naturalWonders, id: \.self) { name in
                    let t = placed[name]!
                    let owned = t.ownerCivId == me.id
                    let seen = me.seenNaturalWonders.contains(name)
                    // Unciv: a natural wonder not found stays "Unknown" unless a quest names it
                    let fromQuest = knownFromQuest(s, me, name)
                    let unknown = !owned && !seen && !fromQuest
                    GridRow {
                        Group {
                            if unknown { Color.clear.frame(width: 1, height: 1) } else {
                                Button { push("civilopedia"); close(); controller.civilopediaEntry = "Terrain/\(name)"; controller.showCivilopedia = true } label: {
                                    ArtIcon(name: name, folder: "Tiles", fallback: "mountain.2.fill", size: 40)
                                }.buttonStyle(.uncivPlain)
                            }
                        }.overviewColumn(0, cw)
                        Text(unknown ? L("Unknown") : L(name)).font(Theme.caption).overviewColumn(1, cw, alignment: .leading)
                        Text(unknown ? L("Unknown") : owned ? L("Owned") : seen ? (t.ownerCivId.flatMap { s.civ($0)?.nation }.map { L($0) } ?? L("Known")) : L("Not found")).font(Theme.caption).overviewColumn(2, cw, alignment: .leading)
                        Group {
                            if owned || seen {
                                Button { close(); controller.setCenterPosition(t.coord); controller.refresh(full: false) } label: { Text(naturalWonderLocation(t, s, me)).font(Theme.caption) }.buttonStyle(.uncivPlain)
                            } else { Color.clear.frame(width: 1, height: 1) }
                        }.overviewColumn(3, cw, alignment: .leading)
                    }
                }
            }
          }
          .padding(.bottom, 10)
        }
        .onPreferenceChange(OverviewColumnWidths.self) { columnWidths["Wonders"] = $0 }
    }

    /// Unciv Era.getColor: the era's iconRGB
    private func eraColor(_ s: GameState, _ era: Int) -> Color {
        guard s.rs.eras.indices.contains(era), let rgb = s.rs.eras[era].iconRGB, rgb.count >= 3 else { return .white }
        return Color(red: Double(rgb[0]) / 255, green: Double(rgb[1]) / 255, blue: Double(rgb[2]) / 255)
    }

    /// Unciv WonderInfo.getLocationColumn: the city on the tile, the city that owns it, otherwise the
    /// nearest city within five tiles that we know of and have seen - and failing all of that, far away.
    private func naturalWonderLocation(_ t: Tile, _ s: GameState, _ me: Civilization) -> String {
        if let c = s.city(at: t.coord) { return L(c.name) }   // getLocationColumn().toLabel()
        if let owner = s.cities.first(where: { $0.tiles.contains(t.coord) }) { return L("Near [\(owner.name)]") }
        let near = s.cities
            .filter { $0.coord.distance(to: t.coord) <= 5 && me.metCivs.contains($0.civId) && me.explored.contains($0.coord) }
            .min { $0.coord.distance(to: t.coord) < $1.coord.distance(to: t.coord) }
        return near.map { L("Somewhere around [\($0.name)]") } ?? L("Far away")
    }

    /// Unciv TradesOverviewTab: "Pending trades" - the requests we sent, our side first - then "Current trades", each
    /// trade as two columns of offers in the civs' colours. Both walk `viewingPlayer.diplomacy.values`, a HashMap by
    /// civ name (diplomacyOrder); the current ones are then stable-sorted by the longest duration among the ourOffers of
    /// each civ's first trade, so a tie keeps that HashMap order.
    private func deals(_ s: GameState, _ me: Civilization) -> some View {
        let diploOrder = s.diplomacyOrder(me.id)
        // `diplomacy.otherCiv.tradeRequests.filter { it.requestingCiv == civID }`, diplomacy by diplomacy
        let pendingAll = s.pendingOffers.filter { $0.from == me.id && !$0.isFriendshipRequest }   // tradeRequests only
        // Unciv 5.0.1 (3e51b598c): the diplomacies with a request are stable-sorted by
        // `(civs.indexOf(otherCiv) - civs.indexOf(viewingPlayer)).mod(civs.size)` - "civs take their turns in list order,
        // starting with the one after us", so the requests evaluated first are on top. (4.22.16's
        // `indexOf(otherCiv) % indexOf(viewingPlayer)` divided by zero for the first civ and sorted wrongly for the others.)
        let myIndex = s.civs.firstIndex { $0.id == me.id } ?? -1   // Kotlin indexOf: -1 when absent
        func turnKey(_ cid: Int) -> Int {
            let n = s.civs.count, d = (s.civs.firstIndex { $0.id == cid } ?? -1) - myIndex
            return n == 0 ? 0 : ((d % n) + n) % n
        }
        let pendingCivs = diploOrder.filter { cid in pendingAll.contains { $0.to == cid } }
        let pending = Array(pendingCivs.enumerated()).sorted { (turnKey($0.element), $0.offset) < (turnKey($1.element), $1.offset) }
            .flatMap { e in pendingAll.filter { $0.to == e.element } }
        let trades = s.currentTrades(me)
        // `if (offers.isEmpty()) 0 else offers.maxByOrNull { it.duration }!!.duration`
        func key(_ id: Int) -> Int { trades[id]?.first?.ours.map { $0.duration }.max() ?? 0 }
        let civOrder: [Int] = diploOrder.filter { !(trades[$0] ?? []).isEmpty }
        let indexed: [(offset: Int, element: Int)] = Array(civOrder.enumerated()).map { ($0.offset, $0.element) }
        let sortedCivs: [Int] = indexed.sorted { a, b in
            let ka = key(a.element), kb = key(b.element)
            return ka != kb ? ka < kb : a.offset < b.offset
        }.map { $0.element }
        return VStack(spacing: 14) {
            if !pending.isEmpty {
                Text(L("Pending trades")).font(Theme.heading(18)).padding(.top, 6)
                ForEach(pending) { o in
                    // Unciv createOffersTable: one row per offer, its getOfferText (a turns line stays with its offer)
                    let give = s.offerTexts(o.give, tail: o.evTailGive, request: o, part: "give")
                    let want = s.offerTexts(o.want, tail: o.evTailWant, request: o, part: "want")
                    tradeTable(s, me, s.civ(o.to), ours: give, theirs: want)
                }
            }
            if !sortedCivs.isEmpty {
                Text(L("Current trades")).font(Theme.heading(18)).padding(.top, 6)
                ForEach(sortedCivs, id: \.self) { cid in
                    ForEach(Array((trades[cid] ?? []).enumerated()), id: \.offset) { _, t in
                        tradeTable(s, me, s.civ(cid), ours: t.ours.map(\.text), theirs: t.theirs.map(\.text))
                    }
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    /// Unciv createTradeTable: our offers beside theirs, each on the civ's outer colour with its portrait and name in the
    /// inner colour, the shorter side padded with empty lines
    private func tradeTable(_ s: GameState, _ me: Civilization, _ other: Civilization?, ours: [String], theirs: [String]) -> some View {
        HStack(alignment: .top, spacing: 0) {
            offersColumn(me, ours, pad: max(0, theirs.count - ours.count))
            if let other { offersColumn(other, theirs, pad: max(0, ours.count - theirs.count)) }
        }
        .clipShape(RoundedRectangle(cornerRadius: Theme.R.control))
        .frame(maxWidth: 560)
    }

    private func offersColumn(_ civ: Civilization, _ offers: [String], pad: Int) -> some View {
        let outer = Color(uiColor: UIColor(rgb: civ.nationDef?.outerColor ?? [60, 60, 60]))
        let inner = Color(uiColor: UIColor(rgb: civ.nationDef?.innerColor ?? [230, 230, 230]))
        return VStack(spacing: 8) {
            HStack(spacing: 5) { NationBadge(nation: civ.nationDef, size: 30); Text(verbatim: L(civ.nation)).font(Theme.caption.bold()).foregroundStyle(inner) }
            Rectangle().fill(inner.opacity(0.5)).frame(height: 1)
            ForEach(Array(offers.enumerated()), id: \.offset) { _, t in InlineIcons.text(t.contains("\n") ? t : t + "\n", size: 12).font(Theme.caption).foregroundStyle(inner).multilineTextAlignment(.center) }
            ForEach(0..<pad, id: \.self) { _ in Text("\n").font(Theme.caption) }
        }
        .padding(10).frame(maxWidth: .infinity).background(outer)
    }


    /// Unciv GlobalPoliticsOverviewTable: the table (portrait, civ info, social policies, wonders, relations) or the diagram
    @ViewBuilder
    private func politics(_ s: GameState, _ me: Civilization) -> some View {
        if controller.overviewShowDiagram { politicsDiagram(s, me) } else { politicsTable(s, me) }
    }

    /// Unciv DiplomacyFunctions.getKnownCivsSorted: known, not barbarian or spectator, defeated ones only when asked;
    /// majors first, then by translated name
    private func knownCivsSorted(_ s: GameState, _ me: Civilization, cityStates: Bool, defeated: Bool = false) -> [Civilization] {
        s.civs.filter { $0.id != me.id && me.metCivs.contains($0.id) && !$0.isBarbarian && !$0.isSpectator && (defeated || $0.isAlive) && (cityStates || !$0.isCityState) }
            .sorted { a, b in a.isMajor != b.isMajor ? a.isMajor : LocaleCode.compare(L(a.nation), L(b.nation)) == .orderedAscending }
    }

    /// Unciv getCivName: the name of a civ we know, or "an unknown civilization"
    private func civName(_ s: GameState, _ me: Civilization, _ c: Civilization) -> String {
        c.id == me.id || me.metCivs.contains(c.id) ? L(c.nation) : L("an unknown civilization")
    }

    private func politicsTable(_ s: GameState, _ me: Civilization) -> some View {
        let civs = (me.isSpectator ? [] : [me]) + knownCivsSorted(s, me, cityStates: false)
        // Unciv createGlobalPoliticsHeader / createGlobalPoliticsTable: nine columns, five of content and a grey vertical
        // separator between each two (addSeparatorVertical(Color.GRAY)), a grey separator under the header and between rows
        let grey = Theme.creamDim.opacity(0.5)
        func vSep() -> some View { Rectangle().fill(grey).frame(width: 1).gridCellUnsizedAxes(.vertical) }
        let cw = columnWidths["Politics"] ?? [:]
        return pinnedGrid(centered: true) {
            // createGlobalPoliticsHeader (fixedContent): the empty portrait column, the four captions - Relations with the
            // diagram button under it - the grey vertical separators, and a grey separator under it all
            Grid(alignment: .center, horizontalSpacing: 16, verticalSpacing: 6) {
                GridRow {
                    Color.clear.frame(width: 1, height: 1).overviewColumn(0, cw)
                    vSep(); Text(L("Civilization Info")).overviewColumn(1, cw); vSep(); Text(L("Social policies")).overviewColumn(2, cw); vSep(); Text(L("Wonders")).overviewColumn(3, cw); vSep()
                    VStack(spacing: 6) {
                        Text(L("Relations"))
                        Button(L("Show diagram")) { controller.overviewShowDiagram = true; overviewRevision += 1 }.buttonStyle(ThemedButtonStyle(compact: true))
                    }.overviewColumn(4, cw)
                }.font(Theme.caption)
                Rectangle().fill(grey).frame(height: 1).gridCellUnsizedAxes(.horizontal)
            }.padding(.top, 6)
        } content: {
          // createGlobalPoliticsTable: "We already have a separator under the fixed header, we only need them here between rows"
          Grid(alignment: .top, horizontalSpacing: 16, verticalSpacing: 14) {
            ForEach(Array(civs.enumerated()), id: \.element.id) { i, c in
                if i > 0 { Rectangle().fill(grey).frame(height: 1).gridCellUnsizedAxes(.horizontal) }
                GridRow {
                    NationBadge(nation: c.nationDef, size: 64).overviewColumn(0, cw)
                    vSep()
                    // Unciv getCivInfoTable: leader, civ, era
                    VStack(spacing: 3) {
                        Text(L(c.nationDef?.leaderName ?? "")).font(Theme.heading(18))
                        Text(verbatim: L(c.nation)).font(Theme.caption)
                        Text(L(c.eraName)).font(Theme.caption)
                    }.overviewColumn(1, cw, alignment: .top)
                    vSep()
                    // Unciv getPoliciesTable: "[branch]: adopted count" for each adopted branch
                    VStack(spacing: 3) {
                        ForEach(s.rs.policyBranches.filter { c.openBranches.contains($0.name) }, id: \.name) { br in
                            Text(L("[\(br.name)]: \(1 + br.policies.filter { c.policies.contains($0.name) && !$0.isBranchCompletion }.count)")).font(Theme.caption)
                        }
                    }.overviewColumn(2, cw, alignment: .top)
                    vSep()
                    wondersOfCiv(s, me, c).overviewColumn(3, cw, alignment: .top)
                    vSep()
                    relationsOfCiv(s, me, c).overviewColumn(4, cw, alignment: .top)
                }
            }
          }
          .padding(.bottom, 10)
        }
        .onPreferenceChange(OverviewColumnWidths.self) { columnWidths["Politics"] = $0 }
    }

    /// Unciv getWondersOfCivTable: the built wonders and owned natural wonders of the civ, each tappable while its tile is visible
    private func wondersOfCiv(_ s: GameState, _ me: Civilization, _ c: Civilization) -> some View {
        let visible = s.visibleTiles(for: me.id)
        // Unciv `WonderInfo().collectInfo(viewingPlayer)` filtered to this civ: the built wonders in WonderOverviewTab's order -
        // by era number (a wonder with no era last), then by translated name - and the natural wonders after them by name
        func eraOf(_ name: String) -> Int { s.rs.buildings[name]?.requiredTech.flatMap { s.rs.techs[$0]?.era }.map { s.rs.eraIndex($0) } ?? 100 }
        let built: [(String, HexCoord)] = s.cities(of: c.id).flatMap { city in city.buildings.filter { s.rs.buildings[$0]?.isWonder == true }.map { ($0, city.coord) } }
            .sorted { a, b in
                let ea = eraOf(a.0), eb = eraOf(b.0)
                return ea != eb ? ea < eb : LocaleCode.compare(L(a.0), L(b.0)) == .orderedAscending
            }
        let natural: [(String, HexCoord)] = s.map.tiles.filter { $0.naturalWonder != nil && $0.ownerCivId == c.id }.map { ($0.naturalWonder!, $0.coord) }
            // WonderOverviewTab.collectInfo keeps a natural wonder not found when a quest names it (knownFromQuest), its owner set
            .filter { n in c.id == me.id || me.seenNaturalWonders.contains(n.0) || knownFromQuest(s, me, n.0) }
            .sorted { L($0.0).localizedCompare(L($1.0)) == .orderedAscending }
        return VStack(alignment: .leading, spacing: 3) {
            ForEach(Array((built + natural).enumerated()), id: \.offset) { _, w in
                if visible.contains(w.1) {
                    // resetToWorldScreen, setCenterPosition(wonder.location.position)
                    Button { close(); controller.setCenterPosition(w.1); controller.refresh(full: false) } label: { InlineIcons.text(LI(w.0), size: 12).font(Theme.caption) }.buttonStyle(.uncivPlain)
                } else { InlineIcons.text(LI(w.0), size: 12).font(Theme.caption) }
            }
        }
    }

    /// Unciv WonderOverviewTab.knownFromQuest: a city-state's "Find Natural Wonder" quest for us names it
    private func knownFromQuest(_ s: GameState, _ me: Civilization, _ name: String) -> Bool {
        s.civs.contains { cs in cs.quests.contains { $0.name == "Find Natural Wonder" && $0.target == name && ($0.assigneeId == nil || $0.assigneeId == me.id) && $0.completedBy == nil } }
    }
    /// Unciv getPoliticsOfCivTable: nothing for a civ we do not know; "Defeated"; wars in red, defensive pacts in cyan or
    /// friendships in green with their turns, denunciations in red with their turns, allied city-states in cyan
    private func relationsOfCiv(_ s: GameState, _ me: Civilization, _ c: Civilization) -> some View {
        let known = c.id == me.id || me.metCivs.contains(c.id)
        // Unciv civ.getKnownCivs(): its diplomacy HashMap's order, the defeated and spectators left out
        let theirs = s.knownCivs(c.id).filter { $0.id != c.id && !$0.isSpectator }
        return VStack(alignment: .leading, spacing: 3) {
            if known {
                if !c.isAlive { Text(L("Defeated") + " ☠").font(Theme.caption) } else {
                    ForEach(theirs.filter { c.isAtWar(with: $0.id) }) { o in InlineIcons.text(LI("At war with [\(civName(s, me, o))]"), size: 14).font(Theme.caption).foregroundStyle(Color.red) }
                    ForEach(theirs) { o in
                        if c.defensivePacts.contains(o.id) {
                            InlineIcons.text(L("Defensive pact with [\(civName(s, me, o))]") + " (\(s.flag(c.id, o.id, "DefensivePact"))⏳)", size: 12).font(Theme.caption).foregroundStyle(Color.cyan)
                        } else if s.hasFlag(c.id, o.id, "DeclarationOfFriendship") {
                            InlineIcons.text(L("Friends with [\(civName(s, me, o))]") + " (\(s.flag(c.id, o.id, "DeclarationOfFriendship"))⏳)", size: 12).font(Theme.caption).foregroundStyle(Color.green)
                        }
                    }
                    ForEach(theirs.filter { s.hasFlag(c.id, $0.id, "Denunciation") }) { o in
                        InlineIcons.text(L("Denounced [\(civName(s, me, o))]") + " (\(s.flag(c.id, o.id, "Denunciation"))⏳)", size: 12).font(Theme.caption).foregroundStyle(Color.red)
                    }
                    ForEach(s.civs.filter { $0.isCityState && $0.isAlive && s.ally(of: $0.id) == c.id }) { cs in
                        InlineIcons.text(LI("Allied with [\(civName(s, me, cs))]"), size: 14).font(Theme.caption).foregroundStyle(Color.cyan)
                    }
                }
            }
        }
    }

    /// Unciv GlobalPoliticsDiagramGroup: the undefeated civs on a circle and a line per pair that know each other, coloured
    /// by the relation (war red, defensive pact purple, else the relationship level); tapping a portrait toggles it, tapping
    /// the diagram opens the legend whose boxes toggle the relations. Beside it: the civ list with scores.
    private func politicsDiagram(_ s: GameState, _ me: Civilization) -> some View {
        let withCS = controller.overviewDiagramCityStates
        let undefeated = (me.isSpectator ? [] : [me]) + knownCivsSorted(s, me, cityStates: withCS)
        let defeated = knownCivsSorted(s, me, cityStates: withCS, defeated: true).filter { !$0.isAlive }
        // Unciv updateDiagram: `shouldHideCivCount() || includeCityStates && hideCityStateCount()`
        let hideCount = s.shouldHideCivCount(me) || (withCS && s.hideCityStateCount(me))
        let relevantCount = hideCount ? "?" : trNum(s.civs.filter { !$0.isSpectator && !$0.isBarbarian && (withCS || !$0.isCityState) }.count)
        return VStack(spacing: 12) {
            HStack(spacing: 10) {
                Button(L("City-States")) { controller.overviewDiagramCityStates.toggle(); overviewRevision += 1 }
                    .buttonStyle(ThemedButtonStyle(filled: !withCS, destructive: withCS, compact: true))
                Button(L("Show global politics")) { controller.overviewShowDiagram = false; overviewRevision += 1 }.buttonStyle(ThemedButtonStyle(compact: true))
            }
            if undefeated.contains(where: { $0.id != me.id }) {
                // Unciv updateDiagram builds a new GlobalPoliticsDiagramGroup each time - every civ and relation selected again
                PoliticsDiagram(state: s, civs: undefeated).frame(width: 300, height: 300).id(overviewRevision)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(L("[\(relevantCount)] Civilizations in the game")).font(Theme.caption).frame(maxWidth: .infinity)
                if !me.isSpectator {
                    Text(L("Our Civilization:")).font(Theme.caption)
                    HStack { civMini(s, me, me); Spacer(); Text(me.isAlive ? trNum(s.score(me)) : "☠").font(Theme.caption) }
                }
                if let turns = s.turnsTillNextDiplomaticVote(me.id) { Text(L("Turns until the next\ndiplomacy victory vote: [\(turns)]")).font(Theme.caption) }
                ForEach([("alive", undefeated.filter { $0.id != me.id }), ("defeated", defeated)], id: \.0) { cat in
                    Divider()
                    Text(L("Known and \(cat.0) ([\(cat.1.count)])")).font(Theme.caption).frame(maxWidth: .infinity)
                    if !cat.1.isEmpty { Divider() }   // addCivsCategory: a second separator under the caption when the list is not empty
                    ForEach(cat.1) { c in
                        HStack { civMini(s, me, c); Spacer(); if c.isMajor { Text(trNum(s.score(c))).font(Theme.caption) } }
                    }
                }
            }
            .padding(10).frame(maxWidth: 360)
            .background(RoundedRectangle(cornerRadius: Theme.R.control).fill(Color(white: 0.2)))
            .overlay(RoundedRectangle(cornerRadius: Theme.R.control).stroke(Color.white, lineWidth: 2))
        }
        .frame(maxWidth: .infinity)
    }

    /// Unciv getCivMiniTable: portrait and name; a tap opens diplomacy with a living civ other than ours
    private func civMini(_ s: GameState, _ me: Civilization, _ c: Civilization) -> some View {
        Button {
            guard c.isAlive, !me.isSpectator, c.id != me.id else { return }
            push("diplomacy"); close(); controller.afterSheetDismiss { controller.diplomacyCiv = c.id; controller.showDiplomacy = true }
        } label: { HStack(spacing: 5) { NationBadge(nation: c.nationDef, size: 25); Text(verbatim: L(c.nation)).font(Theme.caption) } }.buttonStyle(.uncivPlain)
    }

    private func legend(_ color: Color, _ text: String) -> some View { HStack(spacing: 3) { Rectangle().fill(color).frame(width: 14, height: 3); Text(text).font(Theme.small).foregroundStyle(Theme.creamDim) } }

    /// Unciv ReligionOverviewTab: the civ's religious numbers (religions still to be found behind a closed expander, the faith
    /// for the next prophet, the religious status), one button per existing religion or pantheon, and the selected one's
    /// name, founder, holy city, followers and beliefs.
    private func religion(_ s: GameState, _ me: Civilization) -> some View {
        // Unciv gameInfo.civilizations.mapNotNull { religionManager.religion }: a pantheon is its belief's religion
        // - since 4.22.12 (8a4535232) `.sortedBy { it.foundingTurn }`, a stable sort
        let existing: [(key: String, civ: Civilization)] = s.civs.compactMap { c in (c.religionName ?? c.pantheonBelief).map { ($0, c) } }
            .enumerated().sorted { a, b in
                let x = a.element.civ.religionFoundingTurn ?? 0, y = b.element.civ.religionFoundingTurn ?? 0
                return x != y ? x < y : a.offset < b.offset
            }.map(\.element)
        let selected = existing.first { $0.key == selectedReligion }
        return VStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 6) {
                Expander(s.shouldHideCivCount(me) ? L("Religions to be founded: [?]") : L("Religions to be founded: [\(s.remainingFoundableReligions(me.id))]"), open: $religionCountOpen, compact: true) {
                    ForEach(Array(s.remainingFoundableReligionsBreakdown(me.id).enumerated()), id: \.offset) { _, row in
                        HStack { Text(L(row.0)).font(Theme.caption); Spacer(); Text(trNum(row.1)).font(Theme.caption) }
                    }
                }
                if s.canGenerateProphetIgnoringFaith(me), let prophet = s.greatProphetEquivalent(me.id) {
                    HStack(alignment: .top) { InlineIcons.text(LI("Minimal Faith required for\nthe next [\(prophet.name)]:"), size: 14).font(Theme.caption); Spacer(); Text(trNum(Int(s.prophetCost(me)) + 1)).font(Theme.caption) }
                }
                HStack { Text(L("Religious status:")).font(Theme.caption); Spacer(); Text(L(s.religionStateText(me))).font(Theme.caption) }
            }
            .frame(maxWidth: 420)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(existing, id: \.key) { r in
                        let isSel = selectedReligion == r.key
                        Button { selectedReligion = r.key } label: {
                            Group {
                                if r.civ.religionName == nil {
                                    // Unciv: a pantheon shows its founder's nation, a random one while the founder is unknown
                                    let known = r.civ.id == me.id || me.metCivs.contains(r.civ.id)
                                    NationBadge(nation: known ? r.civ.nationDef : s.rs.nations.values.sorted { $0.name < $1.name }.randomElement(), size: 50)
                                } else {
                                    ReligionPortrait(name: r.key, size: 50)
                                }
                            }
                            .padding(5)
                            .background(RoundedRectangle(cornerRadius: Theme.R.control).fill(isSel ? Theme.gold.opacity(0.2) : Theme.fill))
                            // Unciv loadReligionButtons: the selected religion's button is only disabled - one border for all, the
                            // state in the fill
                            .overlay(RoundedRectangle(cornerRadius: Theme.R.control).stroke(Theme.hairline, lineWidth: 1))
                        }.buttonStyle(.uncivPlain).disabled(isSel)
                    }
                }.padding(.horizontal, 4)
            }
            if let r = selected {
                Text(L(r.civ.religionDisplayName ?? r.key)).font(Theme.heading(18)).foregroundStyle(Color(red: 1, green: 0.5, blue: 0.31))   // Color.CORAL
            } else {
                Text(L("Click an icon to see the stats of this religion")).font(Theme.caption)
            }
            Rectangle().fill(Theme.hairline).frame(height: 1)
            // ReligionOverviewTab.getFixedContent = headerTable (the civ's stats, the religion buttons, their label and the
            // separator): it stays while the religion's stats and beliefs scroll under it
            ScrollView(.vertical) {
            VStack(alignment: .center, spacing: 10) {
            if let r = selected {
                let founderKnown = r.civ.id == me.id || me.metCivs.contains(r.civ.id)
                let isMajor = r.civ.religionName != nil
                VStack(alignment: .leading, spacing: 4) {
                    HStack { Text(L(isMajor ? "Religion Name:" : "Pantheon Name:")); Spacer(); Text(L(r.civ.religionDisplayName ?? r.key)) }
                    HStack { Text(L("Founding Civ:")); Spacer(); InlineIcons.text(founderKnown ? LI(r.civ.nation) : "???", size: 12) }   // foundingCivName.toLabel()
                    if isMajor, let holy = s.cities.first(where: { $0.isHolyCity && $0.holyCityOf == r.key }) {
                        HStack { Text(L("Holy City:")); Spacer(); Text(me.explored.contains(holy.coord) ? L(holy.name) : "???") }
                    }
                    // Unciv numberOfCitiesFollowingThisReligion / numberOfFollowersFollowingThisReligion("in all cities")
                    HStack { Text(L("Cities following this religion:")); Spacer(); Text(trNum(s.citiesFollowing(r.key).count)) }
                    HStack { Text(L("Followers of this religion:")); Spacer(); Text(trNum(s.cities.reduce(0) { $0 + (s.followers(of: $1)[r.key] ?? 0) })) }
                }
                .font(Theme.caption).frame(maxWidth: 420)
                // Unciv createBeliefDescription: each belief's Civilopedia text with its header
                VStack(spacing: 14) {
                    ForEach(religionBeliefsOrdered(s, r.civ), id: \.self) { b in
                        if let def = s.rs.beliefs[b] {
                            BeliefDescription(controller: controller, belief: def, onOpenCivilopedia: { push("civilopedia"); close() })
                                .frame(maxWidth: 420)
                                .background(RoundedRectangle(cornerRadius: Theme.R.control).fill(Theme.fill))
                        }
                    }
                }
            }
            }.frame(maxWidth: .infinity)
            }
        }
        .frame(maxWidth: .infinity)
    }

    /// Unciv StatsOverviewTab: Happiness / Unhappiness / Gold / Science / Culture / Faith tables from the stat map, then Great people and Score.
    private func stats(_ s: GameState, _ me: Civilization) -> some View {
        let h = s.happinessBreakdown(me.id)
        let statMap = s.statMapForNextTurn(me.id)
        let gpPerTurn = s.greatPersonPointsPerTurn(me.id)
        // Unciv calculateScoreBreakdown: a hashMapOf, so the rows and `values.sum()` walk its bucket order
        let score = s.scoreBreakdown(me)
        let scoreRows: [(String, Double)] = javaHashMapOrder(score.map { $0.0 }).map { k in (k, score.first { $0.0 == k }?.1 ?? 0) }
        let scoreTotal = scoreRows.reduce(0.0) { $0 + $1.1 }
        func statTable(_ title: String, extra: AnyView? = nil, _ value: @escaping (Stats) -> Double) -> some View {
            // Unciv updateStatTable: every source goes into the Float total; addLabeledValue only leaves out the rows
            // whose roundToInt() is 0, and addTotal shows total.roundToInt()
            let rows = statMap.filter { Self.roundToInt(value($0.1)) != 0 }
            let total = statMap.reduce(Float(0)) { $0 + Float(value($1.1)) }
            return Panel(padding: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    // Unciv addHeading: the stat's name alone, a separator under it; addTotal: a plain "Total" row
                    Text(L(title)).font(Theme.heading(14)).foregroundStyle(Theme.gold)
                    Divider2()
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, r in HStack { Text(L(r.0)).font(Theme.small); Spacer(); Text(trNum(Self.roundToInt(value(r.1)))).font(Theme.small) } }
                    HStack { Text(L("Total")).font(Theme.small); Spacer(); Text(trNum(Self.roundToInt(Double(total)))).font(Theme.small) }
                    if let extra { extra }
                }
            }
        }
        /// Unciv addLabeledValue: `value.roundToInt()`, nothing when that is 0
        func labeled(_ label: String, _ v: Double) -> some View { Group { if Self.roundToInt(v) != 0 { HStack { Text(L(label)).font(Theme.small); Spacer(); Text(trNum(Self.roundToInt(v))).font(Theme.small) } } } }
        let columns = [GridItem(.adaptive(minimum: 220), alignment: .top)]
        return LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
            Panel(padding: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(L("Happiness")).font(Theme.heading(14)).foregroundStyle(Theme.gold)
                    Divider2()
                    // Unciv getHappinessBreakdown is a HashMap<String, Float>: its rows come in bucket order, and the
                    // total is `values.sum()` over every key (HappinessBreakdown.total)
                    ForEach(javaHashMapOrder(h.keys), id: \.self) { k in labeled(k, h[k]) }
                    HStack { Text(L("Total")).font(Theme.small); Spacer(); Text(trNum(Self.roundToInt(h.total))).font(Theme.small) }
                }
            }
            // Unciv UnhappinessTable: `getMatchingUniques(conditionalType).filter { it.params.last() == "Happiness" }` for the
            // three happiness-range CONDITIONAL types - a unique map keyed by each unique's own type, so only a unique that is
            // itself one of those conditionals is found (none in the shipped rulesets; the table is then not shown). Ours
            // gathered every unique carrying such a conditional and showed five rules Unciv never lists.
            let unhappinessRules = Array(Set(s.civUniques(me.id).filter { u in
                isPlayerFacing(u.text) && (u.pattern.hasPrefix("when between [] and [] []") || u.pattern.hasPrefix("when below [] []") || u.pattern.hasPrefix("when above [] []"))
                    && u.params.last == "Happiness"
            }.map { $0.text })).sorted()
            if !unhappinessRules.isEmpty {
            Panel(padding: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    // Unciv StatsOverviewTab.UnhappinessTable: the rules that change with the happiness level.
                    // the Malcontent stat icon before the heading, a separator under it
                    HStack(spacing: 2) { ArtIcon(name: "Malcontent", folder: "StatIcons", fallback: "face.dashed", size: 16); Text(L("Unhappiness")).font(Theme.heading(14)).foregroundStyle(Theme.gold) }
                    Divider2()
                    ForEach(unhappinessRules, id: \.self) { t in Text(L(t)).font(Theme.small).foregroundStyle(Theme.creamDim) }
                }
            }
            }
            // Unciv goldAndSliderTable: the gold table, and under it - a separator, "Convert gold to science" and the
            // slider (addGoldSlider) - when the ruleset's ModOptions "Can convert gold to science with sliders"; the
            // slider's percentage is its drag tip, not a label
            statTable("Gold", extra: AnyView(VStack(spacing: 3) {
                if s.rs.modOptionUniques.contains(where: { $0.pattern == "Can convert gold to science with sliders" }) {
                    Divider2()
                    Text(L("Convert gold to science")).font(Theme.small).frame(maxWidth: .infinity)
                    // UncivSlider(0f, 1f, 0.1f) sets the Float field to libGDX ProgressBar.round's value:
                    // `Math.round(value / stepSize) * stepSize` in Float (StatsOverviewTab.kt:180-186, CivView.kt:126-127),
                    // then every city's stats are updated with the new rate (tryUpdateAllCityStats, CivView.kt:130-133)
                    // before the tab is (StatsOverviewTab.kt:183-186)
                    // UncivSlider with its "-" / "+" circles and formatPercent tip
                    UncivSliderView(value: Binding(get: { controller.state.civ(me.id)?.goldPercentConvertedToScience ?? Double(Float(0.6)) },
                                          set: { v in if canChangeState, controller.state.civIndex(me.id) != nil {
                                              let step = Float(0.1), snapped = Float((Float(v) / step).rounded(.toNearestOrAwayFromZero)) * step
                                              controller.state.trySetGoldPercentConvertedToScience(me.id, min(Float(1), max(Float(0), snapped))); controller.state.invalidateHappiness(me.id)
                                              controller.state.tryUpdateAllCityStats(me.id)
                                              controller.refresh() } }),
                           range: 0...1, step: 0.1, tip: { Translations.shared.numberTr(Int(Float($0) * 100 + 0.5)) + "%" })
                        .disabled(!canChangeState).padding(.top, 8)   // isDisabled = !worldScreen.canChangeState (StatsOverviewTab.kt:188)
                }
            })) { $0.gold }
            statTable("Science") { $0.science }
            statTable("Culture") { $0.culture }
            if s.religionEnabled { statTable("Faith") { $0.faith } }
            Panel(padding: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    // Unciv greatPeopleHeader: the Specialist stat icon (tinted) before the heading, a separator under it
                    HStack(spacing: 2) { ArtIcon(name: "Specialist", folder: "StatIcons", fallback: "person", size: 16).colorMultiply(Theme.accent); Text(L("Great person points")).font(Theme.heading(14)).foregroundStyle(Theme.gold) }
                    Divider2()
                    // Unciv updateGreatPeopleTable: a row per greatPersonPointsCounter entry (a Counter: points not zero) with
                    // "$points/$pointsToGreatPerson" through tr() and its points per turn (Int.toLabel), then a row per
                    // greatGeneralPointsCounter entry with "$points/$pointsToGreatGeneral" (200 until the first one is born: getNewGreatPerson writes Unciv's 200 each turn, this
                    // port reads it as the default).
                    // The rows come in the Counters' (LinkedHashMap) first-insertion order: greatPersonOrder / greatGeneralOrder,
                    // which GreatPersonManager keeps as the points are added (an entry going back to zero leaves it), any key
                    // missing from it last by name.
                    // the headers a word to a line, each shrunk to its column rather than broken in the middle ("Mevcu / t puan")
                    HStack { Text("").frame(width: 90, alignment: .leading); OverviewScreen.stackedHeader(L("Current points")); OverviewScreen.stackedHeader(L("Points per turn")) }
                    ForEach(Self.counterOrder(me.greatPersonOrder, me.greatPersonPoints.filter { Int($0.value) != 0 }.keys), id: \.self) { gp in
                        HStack {
                            Text(L(gp)).font(Theme.small).frame(width: 90, alignment: .leading).lineLimit(1)
                            Text(L("\(Int(me.greatPersonPoints[gp] ?? 0))/\(s.getPointsRequiredForGreatPerson(me.id, gp))")).font(Theme.small).frame(maxWidth: .infinity)
                            Text(trNum(Int((gpPerTurn[gp] ?? 0).rounded()))).font(Theme.small).frame(maxWidth: .infinity)
                        }
                    }
                    ForEach(Self.counterOrder(me.greatGeneralOrder, me.greatGeneralPoints.filter { $0.value != 0 }.keys), id: \.self) { gg in
                        HStack {
                            Text(L(gg)).font(Theme.small).frame(width: 90, alignment: .leading).lineLimit(1)
                            Text(L("\(me.greatGeneralPoints[gg] ?? 0)/\(me.pointsForNextGreatGeneralCounter[gg] ?? 0)")).font(Theme.small).frame(maxWidth: .infinity)
                            Text("").frame(maxWidth: .infinity)
                        }
                    }
                }
            }
            Panel(padding: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    // Unciv scoreHeader: the Score icon (tinted) before the heading, a separator under it
                    HStack(spacing: 2) { ArtIcon(name: "Score", folder: "OtherIcons", fallback: "star", size: 16).colorMultiply(Theme.danger); Text(L("Score")).font(Theme.heading(14)).foregroundStyle(Theme.gold) }
                    Divider2()
                    // Unciv updateScoreTable: addLabeledValue(label, value.toFloat()) per row, then
                    // addTotal(values.sum().toFloat()) - rounded here, where the politics table and rankings truncate
                    ForEach(Array(scoreRows.enumerated()), id: \.offset) { _, r in labeled(r.0, Stats.f32(r.1)) }
                    HStack { Text(L("Total")).font(Theme.small); Spacer(); Text(trNum(Self.roundToInt(Stats.f32(scoreTotal)))).font(Theme.small) }
                }
            }
        }
    }

    /// Unciv NotificationsOverviewTable: one expander per turn - this turn first, then the log newest first - with the
    /// entries grouped by category under a centred category line. This turn's entries that arrived after the turn began
    /// are tinted eggshell, those new since the tab was last seen bisque. A tap shows the entry once more on the map
    /// (showOneTimeNotification); the turn menu opens only the chosen turn.
    private func notifications(_ s: GameState, _ me: Civilization) -> some View {
        let current = me.notificationItems
        let h1 = me.notificationCountAtStartTurn ?? current.count
        let h2 = notifHighlightCount2 ?? h1
        let turns: [(turn: Int, items: [NotificationItem], highlight: Bool)] =
            (current.isEmpty ? [] : [(s.turn, current, true)]) + me.notificationLog.reversed().map { ($0.turn, $0.items, false) }
        return ScrollViewReader { proxy in
            VStack(spacing: 12) {
                HStack {
                    Spacer()
                    Menu {
                        ForEach(turns, id: \.turn) { t in
                            Button {
                                notifSelectedTurn = t.turn
                                controller.overviewClosedTurns = Set(turns.map(\.turn)).subtracting([t.turn]); notifRevision += 1
                                withAnimation { proxy.scrollTo("turn\(t.turn)", anchor: .top) }
                            } label: {
                                // the SelectBox's list draws ⏳ with the font's image: a menu item takes one image of its own
                                // beside its title - our OtherIcons/Timer hourglass, the title the rest of the label
                                let label = t.turn == s.turn ? L("Current turn") : turnLabel(s, t.turn)
                                if label.hasPrefix("⏳ "), let timer = Art.shared.image("Timer", folder: "OtherIcons") {
                                    Label { Text(verbatim: String(label.dropFirst(2))) } icon: { Image(uiImage: timer).renderingMode(.original) }
                                } else { Text(verbatim: label) }
                            }
                        }
                    } label: {
                        // Unciv's SelectBox shows its selected item - at first the first one: "Current turn", or with no
                        // notification this turn the newest logged turn's label (NotificationsOverviewTable.kt:161-163, 212-223)
                        let shown = turns.first { $0.turn == notifSelectedTurn }?.turn ?? turns.first?.turn ?? s.turn
                        HStack(spacing: 4) { InlineIcons.text(shown == s.turn ? L("Current turn") : turnLabel(s, shown), size: 12); Image(systemName: "chevron.down") }.font(Theme.caption)
                    }
                }
                ForEach(turns, id: \.turn) { t in
                    let open = (t.highlight && h2 < current.count) || !controller.overviewClosedTurns.contains(t.turn)
                    VStack(spacing: 6) {
                        Button {
                            if open { controller.overviewClosedTurns.insert(t.turn) } else { controller.overviewClosedTurns.remove(t.turn) }
                            notifRevision += 1
                        } label: {
                            HStack { Spacer(); InlineIcons.text((t.turn == s.turn ? L("Current turn") + " | " : "") + turnLabel(s, t.turn), size: 15).font(Theme.heading(16)); Spacer(); Image(systemName: open ? "chevron.up" : "chevron.down") }
                                .padding(10).background(RoundedRectangle(cornerRadius: Theme.R.row).fill(Theme.fill))
                        }.buttonStyle(.uncivPlain)
                        if open {
                            ForEach(NotificationCategory.allCases, id: \.self) { cat in
                                let items = t.items.filter { $0.meta.category == cat }
                                if !items.isEmpty {
                                    if cat != .General {
                                        HStack(spacing: 6) { Rectangle().fill(Theme.cream).frame(width: 90, height: 2); Text(L(cat.rawValue)).font(Theme.caption); Rectangle().fill(Theme.cream).frame(width: 90, height: 2) }
                                    }
                                    ForEach(items) { item in
                                        let tint: Color? = !t.highlight ? nil : item.index >= h2 ? Color(red: 0xf5 / 255, green: 0xc9 / 255, blue: 0x93 / 255) : item.index >= h1 ? Color(red: 0xf0 / 255, green: 0xea / 255, blue: 0xd6 / 255) : nil
                                        HStack(spacing: 4) {
                                            InlineIcons.text(FontRulesetIcons.showing { L(item.text) }, size: 12).font(Theme.caption).foregroundStyle(Color(white: 0.2)).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                                            ForEach(Array(item.meta.icons.reversed().enumerated()), id: \.offset) { _, ic in
                                                NotificationIconImage(icon: ic, rs: s.rs, size: 20)
                                            }
                                        }
                                        .padding(.horizontal, 10).padding(.vertical, 6).frame(maxWidth: 420)
                                        .background(RoundedRectangle(cornerRadius: Theme.R.row).fill(tint ?? Color(white: 0.92)))
                                        .contentShape(Rectangle())
                                        .onTapGesture { if !item.meta.actions.isEmpty { close(); controller.showOneTimeNotification(item, inList: t.turn == s.turn) } }
                                    }
                                }
                            }
                        }
                    }
                    .id("turn\(t.turn)")
                }
            }
            .frame(maxWidth: .infinity)
            .id(notifRevision)

        }
    }

    /// A Counter's keys in its first-insertion order (`order`), keys the order lacks after them by name
    static func counterOrder(_ order: [String], _ keys: Dictionary<String, Int>.Keys) -> [String] { counterOrder(order, Array(keys)) }
    static func counterOrder(_ order: [String], _ keys: Dictionary<String, Double>.Keys) -> [String] { counterOrder(order, Array(keys)) }
    /// Unciv EmpireOverviewScreen builds every page that is not Hidden as it opens (EmpireOverviewScreen.kt:47-66) - the
    /// Stats page always, disabled for a spectator - and StatsOverviewTab.updateGreatPeopleTable reads
    /// `getPointsRequiredForGreatPerson` for each greatPersonPointsCounter entry (StatsOverviewTab.kt:208-210), which writes
    /// a pool still at 0 as 100: opening the overview, on whichever page, changes the saved game that way
    static func statsTabBuilt(_ s: GameState, _ civId: Int) {
        guard let civ = s.civ(civId) else { return }
        for gp in counterOrder(civ.greatPersonOrder, civ.greatPersonPoints.filter { Int($0.value) != 0 }.keys) { s.getPointsRequiredForGreatPerson(civId, gp) }
    }
    static func counterOrder(_ order: [String], _ keys: [String]) -> [String] {
        let present = Set(keys)
        var out: [String] = []
        for k in order where present.contains(k) && !out.contains(k) { out.append(k) }
        return out + keys.filter { !out.contains($0) }.sorted()
    }

    /// Unciv getTurnLabel: "⏳ turn | year", the turn as NotificationsLog stamps it - gameInfo.turns, zero-based. Our log
    /// and `s.turn` share one counter, so the entry's offset from this turn lands on uncivTurns (as the top bar shows it).
    private func turnLabel(_ s: GameState, _ turn: Int) -> String {
        let y = s.speed.year(forTurn: turn + s.startTurnOffset)
        let year = GameState.yearText(year: y, usesMayaCalendar: s.isLongCountDisplay(s.playerId))
        return "⏳ " + Translations.shared.numberTr(s.uncivTurns + (turn - s.turn)) + " | " + year
    }
}

/// Unciv GlobalPoliticsDiagramGroup
struct PoliticsDiagram: View {
    let state: GameState
    let civs: [Civilization]
    @State private var selectedCivs: Set<Int>? = nil
    @State private var selectedRelations: Set<String>? = nil
    @State private var showLegend = false
    /// Unciv Relation: War, the relationship levels, Defensive Pact - with their colours and z-order
    static let relations: [(key: String, label: String, color: Color, z: Int)] = [
        ("War", "War", .red, 100),
        ("unforgivable", "Unforgivable", DiplomacyScreen.levelColor(.unforgivable), 7), ("enemy", "Enemy", DiplomacyScreen.levelColor(.enemy), 5),
        ("afraid", "Afraid", DiplomacyScreen.levelColor(.afraid), 4), ("competitor", "Competitor", DiplomacyScreen.levelColor(.competitor), 2),
        ("neutral", "Neutral", DiplomacyScreen.levelColor(.neutral), 0), ("favorable", "Favorable", DiplomacyScreen.levelColor(.favorable), 1),
        ("friend", "Friend", DiplomacyScreen.levelColor(.friend), 3), ("ally", "Ally", DiplomacyScreen.levelColor(.ally), 6),
        ("DefensivePact", "Defensive Pact", .purple, 99)]
    /// Unciv DiplomacyManager.getRelation, from `a` towards `b`
    private func relation(_ a: Civilization, _ b: Civilization) -> String {
        let s = state
        if a.isAtWar(with: b.id) { return "War" }
        if a.defensivePacts.contains(b.id) && !a.isCityState && !b.isCityState { return "DefensivePact" }
        if a.isPlayer && b.isPlayer && s.hasFlag(a.id, b.id, "DeclarationOfFriendship") { return "friend" }
        if (a.isCityState && s.ally(of: a.id) == b.id) || (b.isCityState && s.ally(of: b.id) == a.id) { return "ally" }
        return String(describing: s.relationshipLevel(a.id, b.id))
    }
    /// One line per pair that knows each other, from the later civ towards the earlier, sorted by z-order
    private func diagramLines(_ pos: [Int: CGPoint]) -> [(from: CGPoint, to: CGPoint, rel: String, z: Int, a: Int, b: Int)] {
        var lines: [(from: CGPoint, to: CGPoint, rel: String, z: Int, a: Int, b: Int)] = []
        for (fi, c) in civs.enumerated() where c.isAlive {
            for ti in 0..<fi {
                let o = civs[ti]
                guard o.isAlive, c.metCivs.contains(o.id), let p1 = pos[c.id], let p2 = pos[o.id] else { continue }
                let r = relation(c, o)
                lines.append((p1, p2, r, Self.relations.first { $0.key == r }?.z ?? 0, c.id, o.id))
            }
        }
        return lines.sorted { $0.z < $1.z }
    }
    var body: some View {
        GeometryReader { geo in
            let size = min(geo.size.width, geo.size.height)
            let center = CGPoint(x: size / 2, y: size / 2)
            let pos: [Int: CGPoint] = Dictionary(uniqueKeysWithValues: civs.enumerated().map { i, c in
                let a = 2 * Double.pi * Double(i) / Double(civs.count)
                return (c.id, CGPoint(x: center.x + CGFloat(sin(a)) * size / 2.25 * 0.85, y: center.y - CGFloat(cos(a)) * size / 2.25 * 0.85))
            })
            let selCivs = selectedCivs ?? Set(civs.map(\.id)), selRel = selectedRelations ?? Set(Self.relations.map(\.key))
            let lines = diagramLines(pos)
            let hasLines = Set(lines.flatMap { [$0.a, $0.b] })
            ZStack {
                Circle().fill(Color.clear).contentShape(Circle()).onTapGesture { showLegend = true }
                Canvas { ctx, _ in
                    for l in lines where selRel.contains(l.rel) && selCivs.contains(l.a) && selCivs.contains(l.b) {
                        var p = Path(); p.move(to: l.from); p.addLine(to: l.to)
                        ctx.stroke(p, with: .color(Self.relations.first { $0.key == l.rel }?.color ?? .white), lineWidth: 2)
                    }
                }.allowsHitTesting(false)
                ForEach(civs) { c in
                    NationBadge(nation: c.nationDef, size: 30)
                        .padding(6).background(Circle().fill(Color.white.opacity(selCivs.contains(c.id) ? 0.5 : 0)))
                        .opacity(selCivs.contains(c.id) ? 1 : 0.5)
                        .position(pos[c.id] ?? center)
                        .onTapGesture {
                            guard hasLines.contains(c.id) else { return }   // dead or isolated civs do not react
                            var sel = selCivs
                            if sel.contains(c.id) { sel.remove(c.id) } else { sel.insert(c.id) }
                            if sel.count < 2 { sel = Set(civs.map(\.id)) }
                            selectedCivs = sel
                        }
                }
            }
            .frame(width: size, height: size)
            .overlay {
                if showLegend {
                    // Unciv DiagramLegendPopup: "Diagram line colors" with a checkbox per relation
                    VStack(alignment: .leading, spacing: 6) {
                        Text(L("Diagram line colors")).font(Theme.heading(16)).frame(maxWidth: .infinity)
                        ForEach(Self.relations, id: \.key) { r in
                            Button {
                                var sel = selRel
                                if sel.contains(r.key) { sel.remove(r.key) } else { sel.insert(r.key) }
                                if sel.isEmpty { sel = Set(Self.relations.map(\.key)) }
                                selectedRelations = sel
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: selRel.contains(r.key) ? "checkmark.square.fill" : "square")
                                    Rectangle().fill(r.color).frame(width: 60, height: 3)
                                    Text(L(r.label)).font(Theme.caption)
                                }
                            }.buttonStyle(.uncivPlain)
                        }
                    }
                    .padding(12).background(RoundedRectangle(cornerRadius: Theme.R.control).fill(Theme.panelDark))
                    .overlay(alignment: .topTrailing) { Button { showLegend = false } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.uncivPlain).padding(6) }
                }
            }
        }
    }
}

extension GameState {
    /// Unciv CivInfoStatsForNextTurn.getUnitSupplyFromPop: the citizens times unitSupplyPerPopulation plus every
    /// "[] Unit Supply per [] population []" (UnitSupplyPerPop), as an Int - the Population row of the Unit Supply table.
    /// The same sum unitSupply(_:) adds in.
    func unitSupplyFromPop(_ civId: Int) -> Int {
        let myCities = cities(of: civId)
        let ctx = UniqueContext(civId: civId)
        var popSupply = Double(myCities.reduce(0) { $0 + $1.population }) * rs.constants.unitSupplyPerPopulation
        for u in civUniques(civId) where u.pattern == "[] Unit Supply per [] population []" && conditionalsHold(u, ctx) {
            let per = max(1, u.int(1))
            popSupply += u.double(0) * Double(myCities.filter { cityMatchesInFilter(u.param(2), city: $0, viewer: civId) }.reduce(0) { $0 + $1.population / per })
        }
        return Int(popSupply)
    }
}

/// Unciv EmpireOverviewTab.equalizeColumns(fixedContent, this): a page's fixed header and its scrolled rows are two
/// tables, and each column of both gets the wider of the two. Ours: every cell reports its own (unconstrained) width,
/// the page keeps the widest per column (`columnWidths`) and both grids lay that column out at that width
struct OverviewColumnWidths: PreferenceKey {
    static var defaultValue: [Int: CGFloat] = [:]
    static func reduce(value: inout [Int: CGFloat], nextValue: () -> [Int: CGFloat]) { value.merge(nextValue(), uniquingKeysWith: max) }
}

extension View {
    /// A cell of column `i` in a header or row grid that equalizeColumns keeps aligned (OverviewColumnWidths)
    func overviewColumn(_ i: Int, _ widths: [Int: CGFloat], alignment: Alignment = .center) -> some View {
        fixedSize()
            .background(GeometryReader { g in Color.clear.preference(key: OverviewColumnWidths.self, value: [i: g.size.width]) })
            .frame(width: widths[i], alignment: alignment)
    }
}
