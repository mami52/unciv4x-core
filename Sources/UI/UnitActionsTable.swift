// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI

/// Unciv UnitPresenter: the unit's numbers through Number.tr (`baseUnit.strength.tr()`, `XP.tr() + "/" + ...tr()`)
fileprivate func trNum(_ n: Int) -> String { Translations.shared.numberTr(n) }

/// Unciv UnitActionsTable: the selected unit's actions in Unciv's order (UnitActions.actionTypeToFunctions, then the
/// unmapped ones), split over two pages with "Show more" / "Back" (UnitActionType.defaultPage + actionTypeToPageGetter).
/// Unciv UnitTable's IdleUnitButtons (prev / next), on either side of the name whatever the table shows - unit, city, spy
/// or the summary: enabled while the civ hasIdleUnits, a tap selecting the previous / next idle unit
struct IdleUnitArrow: View {
    @ObservedObject var controller: GameController
    let previous: Bool
    var body: some View {
        Button { controller.idleArrow(previous: previous) } label: {
            // Unciv IdleUnitButton (IdleUnitButton.kt:22-31): the OtherIcons/BackArrow image, the next one turned 180°,
            // `add(image).size(25f).pad(10f, 20f)` - ours our own arrow art, Theme.stage; the colours ours (gold, grey disabled)
            Group {
                if let img = Art.shared.image("BackArrow", folder: "OtherIcons") {
                    Image(uiImage: img.withRenderingMode(.alwaysTemplate)).resizable().interpolation(.medium)
                } else {
                    Image(systemName: "chevron.left").resizable().scaledToFit()
                }
            }
            .frame(width: Theme.stage(25), height: Theme.stage(25))
            .rotationEffect(.degrees(previous ? 0 : 180))
            .foregroundStyle(controller.hasIdleUnits ? Theme.gold : Theme.creamDim)
            .padding(.vertical, Theme.stage(10)).padding(.horizontal, Theme.stage(20))
            .contentShape(Rectangle())
        }
        .buttonStyle(.uncivPlain).disabled(!controller.hasIdleUnits)
    }
}

struct UnitPanel: View {
    @ObservedObject var controller: GameController
    /// VirtualCanvas's scale: read so the panel is laid out again when a fold resizes the window (buttonsPerPage)
    @Environment(\.canvasScale) private var canvasScale
    let unit: Unit

    // Unciv UnitActionsTable companion object.
    /// Maximum for how many pages there can be.
    private static let maxAllowedPages = 10
    /// Lower bound for how many buttons to distribute per page, including the navigation buttons.
    private static let minButtonsPerPage = 3
    /// Upper bound for the same, so a tall screen keeps some map visible between the actions and the top bar.
    private static let maxButtonsPerPage = 7
    /// Maximum number of buttons to present without paging, overriding the page preferences.
    private static let maxSinglePageButtons = 5
    /// Unciv padBetweenButtons (UnitActionsTable.kt:46), in stage units.
    private static let padBetweenButtons: CGFloat = 2
    /// Unciv's action button - the nextPageButton updateButtonsPerPage measures: an IconTextButton of the default font
    /// size 18, `pad(10f)` round its icon and label (label line and descent ~22) - in stage units. Our buttons are round
    /// icons four to a row, so their own height says nothing about how many actions a page holds; Unciv's button on our
    /// stage does, and keeps Unciv's count (a warrior's Skip on the first page of a landscape phone).
    private static let uncivButtonHeight: CGFloat = 42
    /// Everything the action column cannot use, in our points: over it the top bar and the tech / diplomacy buttons
    /// (Unciv's upperLimit, techPolicyAndDiplomacy.y), under it the unit table it stands on (lowerLimit, its own y) -
    /// measured on a landscape iPhone SE (375 pt: the column's room runs from 115 to 317, the unit table's top)
    private static let reservedHeight: CGFloat = 175
    /// Width of the bottom left column. The bottom right corner (zoom + overlay toggles + minimap) needs about
    /// 200pt of an iPhone's 390, so this is a cap the HStack may still squeeze, not a fixed width.
    private static let columnWidth: CGFloat = 200

    /// Unciv UnitActionsTable.updateButtonsPerPage: `(availableHeight / buttonHeight)` clamped to 3…7 - the room in our
    /// points, Unciv's button and pad in stage units on our stage (Theme.stage)
    private var buttonsPerPage: Int {
        _ = canvasScale   // a dependency on the window's size
        let available = Theme.windowSize.height - Self.reservedHeight - Theme.stage(Self.padBetweenButtons)
        let fits = Int(available / Theme.stage(Self.uncivButtonHeight + Self.padBetweenButtons))
        return min(Self.maxButtonsPerPage, max(Self.minButtonsPerPage, fits))
    }

    /// Unciv UnitActionsTable.update: the sorted actions are poured one by one into the bucket of their default
    /// page, moving on whenever a page is full (a page with neighbours reserves one slot for its navigation
    /// button); then, since that reservation can appear late, overflowing buttons are pushed to the front of the
    /// next page; and finally two pages that would fit into one are merged back together.
    private func paginate(_ sorted: [UnitAction]) -> [[UnitAction]] {
        let perPage = buttonsPerPage
        var buckets = [[UnitAction]](repeating: [], count: Self.maxAllowedPages)
        var numPages = 0
        func freeSlotsOnPage(_ page: Int) -> Int { perPage - buckets[page].count - (numPages > 1 ? 1 : 0) }
        for action in sorted {
            var actionPage = max(0, action.page)
            while actionPage < Self.maxAllowedPages && freeSlotsOnPage(actionPage) <= 0 { actionPage += 1 }
            if actionPage >= Self.maxAllowedPages { break }
            if actionPage >= numPages { numPages = actionPage + 1 }
            buckets[actionPage].append(action)
        }
        for page in 0..<(Self.maxAllowedPages - 1) {
            while freeSlotsOnPage(page) < 0 {
                let overflow = buckets[page].removeLast()
                buckets[page + 1].insert(overflow, at: 0)
                if numPages < page + 2 { numPages = page + 2 }
            }
        }
        if numPages == 2, perPage >= Self.maxSinglePageButtons, buckets[0].count + buckets[1].count <= Self.maxSinglePageButtons {
            buckets[0].append(contentsOf: buckets[1])
            buckets[1] = []
            numPages = 1
        }
        return Array(buckets.prefix(max(1, numPages)))
    }

    /// Hands each action its keyboard letter, first come first served over `taken`.
    private func withKeys(_ actions: [UnitAction], taken: inout Set<Character>) -> [UnitAction] {
        actions.map { a in
            var a = a
            let base = a.id.split(separator: "-").first.map(String.init) ?? a.id
            if let name = UnitAction.actionBindings[base], a.enabled, let k = KeyBindings.spec(name).equivalent {
                if !taken.contains(k.character) { taken.insert(k.character); a.key = k; a.keyBinding = name }
            }
            return a
        }
    }
    /// The visible page's actions with their keys, then the actions of every other page that answer to a key - Unciv
    /// UnitActionsTable.update, after pack(): "Bind all currently invisible actions to their keys", skipping the
    /// current page and any action whose `action` is null. The paging buttons shown keep their own keys.
    private func keyed(_ buckets: [[UnitAction]], page: Int) -> (visible: [UnitAction], hidden: [UnitAction]) {
        var taken = Set<Character>()
        let visible = withKeys(buckets[page], taken: &taken)
        if buckets.count > 1 {
            if page > 0, let k = KeyBindings.spec("Back").equivalent { taken.insert(k.character) }
            if page < buckets.count - 1, let k = KeyBindings.spec("Show more").equivalent { taken.insert(k.character) }
        }
        var hidden: [UnitAction] = []
        for p in buckets.indices where p != page {
            hidden += withKeys(buckets[p].filter { $0.enabled }, taken: &taken).filter { $0.key != nil }
        }
        return (visible, hidden)
    }

    var body: some View {
        let s = controller.state
        // Unciv UnitActionsTable: sortedByDescending { it.useFrequency }, which Kotlin sorts stably, so
        // actions of equal frequency keep the order they were produced in.
        let all = Self.actions(s, unit: unit, controller: controller).enumerated()
            .sorted { a, b in
                let fa = UnitAction.frequency(of: a.element), fb = UnitAction.frequency(of: b.element)
                return fa != fb ? fa > fb : a.offset < b.offset
            }
            .map { $0.element }
        let buckets = paginate(all)
        // Unciv UnitActionsTable.update: "if (currentPage !in 0 until numPages) currentPage = 0"
        let page = buckets.indices.contains(controller.unitActionPage) ? controller.unitActionPage : 0
        // Unciv UnitActionsTable.update: "if (!worldScreen.canChangeState) return" - outside our turn
        // (and for a spectator) the unit keeps its info row but offers no action buttons.
        let canChangeState = controller.isMyTurn && !s.player.isSpectator
        let keyedActions = keyed(buckets, page: page)
        // Unciv WorldScreen: `unitActionsTable.y = bottomUnitTable.height` - the actions are a vertical list
        // standing on top of the unit table, both in the bottom left corner of the screen.
        VStack(alignment: .leading, spacing: 3) {
            if canChangeState {
                // Unciv slides its action buttons in rather than having them appear in place (UnitActionsTable
                // adds a moveBy and an alpha with a per-button delay). The easing is ours; the point is that a
                // list which changes as you play should be seen to change, not silently swap under the finger.
                // Unciv 4X's own look (20 Oct): round icon buttons, four to a row, where Unciv lists its icon-and-title
                // buttons down the screen's left; a long press shows an action's title (the Upgrade button keeps its menu)
                // Unciv: "if (currentPage > 0) add(previousPageButton); if (currentPage < numPages - 1) add(nextPageButton)"
                let nav: [UnitAction] = buckets.count > 1 ? [
                    page > 0 ? UnitAction(id: "back", title: L("Back"), icon: "arrow.uturn.left", key: KeyBindings.spec("Back").equivalent, keyBinding: "Back") { controller.unitActionPage = (page - 1 + buckets.count) % buckets.count } : nil,
                    page < buckets.count - 1 ? UnitAction(id: "more", title: L("Show more"), icon: "ellipsis", key: KeyBindings.spec("Show more").equivalent, keyBinding: "Show more") { controller.unitActionPage = (page + 1) % buckets.count } : nil
                ].compactMap { $0 } : []
                // four to a row, as a LazyVGrid laid them out - a plain grid, whose buttons can tell the first game's guide
                // where they are (a lazy grid's items did not pass their anchors up, FirstGameGuide)
                let cells = keyedActions.visible + nav
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(Array(stride(from: 0, to: cells.count, by: 4)), id: \.self) { row in
                        HStack(alignment: .top, spacing: 4) {   // the discs in one line, whether a title under them takes one line or two
                            ForEach(cells[row..<min(row + 4, cells.count)]) { a in
                                button(a).frame(width: Self.cell).guideTarget("action." + a.id).transition(.scale(scale: 0.6).combined(with: .opacity))
                            }
                        }
                        .clearOfCutout(in: GameView.worldSpace)   // only the rows level with the notch move in
                    }
                }
                .animation(.easeOut(duration: 0.16), value: buckets[page].count)
                .guideTarget("unitActions")   // FirstGameGuide's moments
            }
            unitInfoTable(s)
                .clearOfCutout(in: GameView.worldSpace)
                .padding(.top, 6)   // room for the close button, which stands out of the table's corner, under the last action button
        }
        // Unciv: the enabled actions of the pages not shown still answer to their keys (a Worker's Explore, Disband) -
        // unless a popup or another screen is up (KeyShortcutDispatcherVeto: SkipWithChildren outside the popup)
        .background {
            if canChangeState && !controller.worldShortcutsVetoed {
                Group {
                    ForEach(keyedActions.hidden) { a in
                        // the hidden page's key is silent: `keyShortcuts.add(binding) { activateAction(..) }`
                        Color.clear.modifier(UnitActionKey(action: a) { activate(a, playSound: false) })
                    }
                }
                .frame(width: 0, height: 0).opacity(0).accessibilityHidden(true)
            }
        }
        // the action column at most columnWidth wide, the whole as wide as it then is - the unit table may stand wider than
        // the column - and the close button's 6 out of the table's corner: WorldHUDLayout keeps the battle table clear of
        // all of it (a `.frame(maxWidth:)` gave the column's width, and the battle table covered the unit table's next idle
        // unit arrow and its close button)
        .offeringAtMost(Self.columnWidth, overhang: 6)
    }

    /// Unciv UnitTable (`bottomUnitTable`): the selected unit's icon, name, stats and promotions.
    private func unitInfoTable(_ s: GameState) -> some View {
        // Unciv 4X's own unit card (20 Oct): the portrait in a health ring, the name, one quiet line of numbers and the
        // promotions, on a dark translucent card - where Unciv's UnitTable has a panelled table with a separator. What each
        // part does is Unciv's: arrows to the previous / next idle unit, the portrait opening the Civilopedia, the name
        // renaming, the numbers and promotions opening the promotions, a tap on the card centring the map on the unit.
        let group = controller.selectedUnits
        return HStack(alignment: .center, spacing: 8) {
            IdleUnitArrow(controller: controller, previous: true).scaleEffect(0.75)
            if group.count > 1 {
                // Unciv UnitPresenter, multiple selected units: one icon per unit (no Civilopedia link), no name, no
                // description, no promotions
                HStack(spacing: 4) {
                    ForEach(group, id: \.id) { m in
                        ZStack {
                            Circle().fill(s.civ(m.civId)?.nationDef.map { Color(uiColor: UIColor(rgb: $0.outerColor)) } ?? .gray)
                            ArtIcon(name: m.name, folder: "Units", fallback: "person.fill", size: 26 * (m.isCivilian ? 0.55 : 0.68))
                        }.frame(width: 28, height: 28)
                    }
                }
            } else {
                unitCard(s)
            }
            IdleUnitArrow(controller: controller, previous: false).scaleEffect(0.75)
        }
        .padding(.leading, 2).padding(.trailing, 4).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: Theme.R.card).fill(Color.black.opacity(0.55)))
        .overlay(RoundedRectangle(cornerRadius: Theme.R.card).stroke(Color.white.opacity(0.08), lineWidth: 0.5))
        .foregroundStyle(Theme.cream)
        // Unciv UnitTable: a tap on the table centres the map on the unit (setCenterPosition, selectUnit = false)
        .contentShape(Rectangle())
        .onTapGesture { controller.setCenterPosition(unit.coord, selectUnit: false); controller.refresh(full: false) }
        // Unciv UnitTable closeButton (addRoundCloseButton): deselect, in the card's corner
        .overlay(alignment: .topTrailing) {
            Button { controller.selectedUnitId = nil; controller.refresh(full: false) } label: {
                Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).foregroundStyle(Theme.cream.opacity(0.8))
                    .frame(width: 16, height: 16).background(Circle().fill(Color.black.opacity(0.7)))
            }.buttonStyle(.uncivPlain)
                .offset(x: 5, y: -5)
        }
        // a libGDX Table packs to its content: the card as wide as its row needs - wider than the action column when it must
        .notNarrowerThanContent()
    }

    /// The single selected unit's portrait, name, numbers and promotions
    @ViewBuilder private func unitCard(_ s: GameState) -> some View {
            // Unciv UnitPresenter: unitIconHolder.onClick → the unit's Civilopedia page
            Button { controller.civilopediaEntry = "Unit/\(unit.name)"; controller.showCivilopedia = true } label: {
                ZStack {
                    Circle().fill(s.civ(unit.civId)?.nationDef.map { Color(uiColor: UIColor(rgb: $0.outerColor)) } ?? .gray)
                    ArtIcon(name: unit.name, folder: "Units", fallback: "person.fill", size: 34 * (unit.isCivilian ? 0.55 : 0.68))
                    // the health as a ring round the portrait (Unciv writes it after the name in brackets)
                    Circle().stroke(Color.black.opacity(0.45), lineWidth: 3)
                    Circle().trim(from: 0, to: CGFloat(max(0, min(100, unit.health))) / 100)
                        .stroke(unit.health > 60 ? Theme.good : unit.health > 30 ? Theme.gold : Theme.danger, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }.frame(width: 38, height: 38)
            }.buttonStyle(.uncivPlain).accessibilityLabel(Text(L("Health") + " \(unit.health)"))
            VStack(alignment: .leading, spacing: 3) {
                // Unciv UnitPresenter.buildNameLabelText: display name (+ religion); the health is the ring
                Button { if controller.isMyTurn && !s.player.isSpectator { controller.showRenameUnit = true } } label: {
                    Text(verbatim: (unit.customName.map { "\($0) (\(L(unit.name)))" } ?? L(unit.name)) + (unit.religion.map { " (\(L(s.religionDisplayName($0))))" } ?? ""))
                        .font(Theme.font(.m, weight: .semibold)).foregroundStyle(Theme.cream).lineLimit(1)
                }.buttonStyle(.uncivPlain)
                HStack(spacing: 9) {
                    InlineIcons.text("➡" + L(Self.movementString(s, unit)), size: 9).font(Theme.font(.xs, weight: .medium))
                    if unit.isMilitary { InlineIcons.text("†" + trNum(unit.def.strength), size: 9).font(Theme.font(.xs, weight: .medium)) }
                    if unit.def.rangedStrength != 0 { InlineIcons.text("‡" + trNum(unit.def.rangedStrength), size: 9).font(Theme.font(.xs, weight: .medium)) }
                    if unit.def.isRanged { (InlineIcons.art("Range", size: 9) + Text(verbatim: trNum(s.attackRange(unit)))).font(Theme.font(.xs, weight: .medium)) }
                    let interceptionRange = s.interceptionRange(unit)
                    if interceptionRange > 0 { (InlineIcons.art("InterceptRange", size: 9) + Text(verbatim: trNum(interceptionRange))).font(Theme.font(.xs, weight: .medium)) }
                    if unit.def.religiousStrength > 0 { (InlineIcons.art("ReligiousStrength", size: 9) + Text(verbatim: trNum(max(0, unit.def.religiousStrength - unit.religiousStrengthLost)))).font(Theme.font(.xs, weight: .medium)) }
                    if unit.isMilitary {
                        // XP xp/next (tap → promotions), gold while a promotion waits
                        Button { controller.showPromotions = true } label: {
                            Text(L("XP") + " " + trNum(unit.currentXP) + "/" + trNum(unit.xpForNextPromotion)).font(Theme.font(.xs, weight: .medium))
                                .foregroundStyle(!s.availablePromotions(for: unit).isEmpty ? Theme.gold : Theme.creamDim)
                        }.buttonStyle(.uncivPlain)
                    }
                    // Unciv promotionsTable: promotion portraits plus statuses with their turns left; tap → PromotionPickerScreen
                    if !unit.promotions.isEmpty || !unit.statuses.isEmpty {
                        Button { controller.showPromotions = true } label: {
                            HStack(spacing: 2) {
                                // Unciv getPromotions(sorted = true): ruleset order once there are several; "Not shown on world screen" skipped
                                ForEach(Self.stripPromotions(s, unit), id: \.self) { p in ArtIcon(name: p, folder: "PromotionIcons", fallback: "star", size: 13) }
                                // Unciv statusMap.values: HashMap order
                                ForEach(javaHashMapOrder(Array(unit.statuses.keys)).filter { s.rs.promotions[$0]?.uniques.hasUniqueIgnoringConditionals("Not shown on world screen") != true }.map { ($0, unit.statuses[$0] ?? 0) }, id: \.0) { name, left in ZStack(alignment: .bottomTrailing) { ArtIcon(name: name, folder: "PromotionIcons", fallback: "star", size: 13); InlineIcons.text("\(left)⏳", size: 6).font(Theme.font(.xs, weight: .bold)).padding(1).background(Circle().fill(Color.black.opacity(0.8))) } }
                            }
                        }.buttonStyle(.uncivPlain)
                    }
                }
                .foregroundStyle(Theme.creamDim).lineLimit(1)
            }
    }

    /// Unciv MapUnit.getMovementString: DecimalFormat("0.#") of the movement left, "/", the Int maximum
    /// MapUnit.getMovementString: `(DecimalFormat("0.#").format(currentMovement) + "/" + getMaxMovement()).tr()` - the
    /// decimal in the device's locale (Unciv sets no default Locale), the tr() left to the caller
    static func movementString(_ s: GameState, _ unit: Unit) -> String {
        let f = NumberFormatter(); f.minimumFractionDigits = 0; f.maximumFractionDigits = 1; f.roundingMode = .halfEven; f.minimumIntegerDigits = 1
        return (f.string(from: NSNumber(value: unit.movementLeft)) ?? "0") + "/" + "\(Int(s.maxMovement(of: unit)))"
    }
    static func stripPromotions(_ s: GameState, _ unit: Unit) -> [String] {
        let names = unit.promotions.count > 1 ? s.rs.promotionOrder.map(\.name).filter { unit.promotions.contains($0) } : unit.promotions
        return names.filter { s.rs.promotions[$0].map { !$0.uniques.hasUnique("Not shown on world screen") } ?? false }
    }

    // MARK: Unciv's action list
    /// Static so the turn dump can list any civilization's unit without a GameController (UACT): with no controller
    /// the UI-only states (paradrop, sweep, road and swap modes) read as off and the actions do nothing.
    static func actions(_ s: GameState, unit: Unit, controller: GameController?) -> [UnitAction] {
        let civ = s.civ(unit.civId) ?? s.player
        let tile = s.map[unit.coord]
        var out: [UnitAction] = []
        let canAct = unit.movementLeft > 0
        // --- actionTypeToFunctions order
        // Unciv getTransformActions: title "Transform to [X] " + getSideEffectString(unit, unique, true), then the new
        // unit's extra resource requirements on a second line; `takeIf { !unit.isEmbarked() && canActivateSideEffects(unit, unique) }`
        for u in unit.promotionUniques where u.pattern == "Can transform to []" {
            guard let t = s.rs.units[u.param(0)] else { continue }
            let need = UnitUpgradeMenuView.newResourceRequirements(s, unit, to: t).map { "\($0.1) \(L($0.0))" }.joined(separator: ", ")
            let title = L("Transform to [\(t.name)]") + " " + s.actionSideEffectString(unit, u, defaultAllMovement: true) + (need.isEmpty ? "" : "\n(\(need))")
            out.append(UnitAction(id: "transform-\(t.name)", title: title, icon: "arrow.triangle.2.circlepath", enabled: !s.isEmbarked(unit) && s.canActivateActionSideEffects(unit, u)) { controller?.transformSelected(to: t.name) })
        }
        // A tile-picking mode (paradrop, air sweep, connect road, swap) keeps its action's own title and is shown as the current
        // action (UnitAction.isCurrentAction), as Unciv's button does - no "pick tile" title
        // Unciv getParadropActions: offered while a "May Paradrop" unique applies where the unit stands, usable until it moves this turn
        if unit.def.uniqueObjects.contains(where: { u in u.pattern == "May Paradrop to [] tiles up to [] tiles away" && (u.conditional("in [] tiles").map { c in s.map[unit.coord].map { s.tileMatches($0, c.param(0), civId: unit.civId) } ?? false } ?? true) }) { out.append(UnitAction(id: "paradrop", title: L("Paradrop"), icon: "arrow.down.to.line", enabled: unit.movementLeft >= s.maxMovement(of: unit) - 0.001, isCurrent: (controller?.paradropMode ?? false)) { controller?.paradropMode.toggle(); controller?.refresh(full: false) }) }
        // Unciv getAirSweepActions: `.takeIf { unit.canAttack() }` - movement left (hasMovement) and attacks left this turn
        if unit.def.canAirSweep { out.append(UnitAction(id: "sweep", title: L("Air Sweep"), icon: "wind", enabled: canAct && unit.attacksThisTurn < 1 + s.extraAttacks(of: unit), isCurrent: (controller?.sweepMode ?? false)) { controller?.sweepMode.toggle() }) }
        if unit.def.mustSetUp, !s.isEmbarked(unit) { out.append(UnitAction(id: "setup", title: L("Set up"), icon: "scope", enabled: canAct && !unit.isSetUp, isCurrent: unit.isSetUp) { controller?.setUpSelected() }) }
        // Unciv getGuardActions: while guarding, a current action with no action (a disabled button) titled with the raw
        // fortification turns (getFortificationTurns, 0% on the turn it starts) when the unit can fortify; otherwise
        // nothing at all without movement, and Guard.
        if s.canGuard(unit) {
            if s.isGuarding(unit) {
                let title = s.canFortify(unit) ? "\(L("Guarding")) \(unit.turnsFortified * 20)%" : L("Guarding")
                out.append(UnitAction(id: "guard", title: title, icon: "shield.lefthalf.filled", enabled: false, isCurrent: true) {})
            } else if unit.hasMovement {
                out.append(UnitAction(id: "guard", title: L("Guard"), icon: "shield.lefthalf.filled") { controller?.guardSelected() })
            }
        }
        // Unciv getFoundCityAction: the usable founding unique (its conditionals holding here - a Conquistador only on a foreign
        // continent), no button on water or impassable ground; a human's enabled button carries the side effects of a unique
        // with action modifiers ("Found city (☠)"), a disabled one the plain title
        if let foundUnique = s.usableFoundCityUnique(unit), !(tile?.isWater ?? true) && !(tile?.isImpassable ?? true) && !(s.settings.oneCityChallenge && civ.isPlayer && civ.hasEverOwnedOriginalCapital) {
            let canFound = s.canFoundCity(at: unit.coord, civId: unit.civId) && unit.movementLeft > 0
            let title = canFound && s.hasActionModifiers(foundUnique) ? s.actionTextWithSideEffects("Found city", foundUnique, unit) : L("Found city")
            out.append(UnitAction(id: "found", title: title, icon: "flag.fill", enabled: canFound) { controller?.foundCity() })
        }
        if unit.def.isWorker || !unit.def.improvementFilters.isEmpty, let t = tile {
            // Unciv getBuildingImprovementsActions: always offered to a unit that builds improvements; usable with movement
            // left, off a city centre, when the picker would list something this unit can build here (every problem of it
            // one the picker reports). The tile's work in progress marks it current.
            let couldConstruct = unit.hasMovement && !t.isCityCenter && s.rs.improvements.values.contains { imp in
                s.improvementBuildingProblems(imp, civId: unit.civId, tile: t, unit: unit).allSatisfy { $0.reportable } && s.unitCanBuildImprovement(unit, imp.name, t)
            }
            // the title is always the action's (UnitAction.title = type.value): work under way only marks it current
            out.append(UnitAction(id: "construct", title: L("Construct improvement"), icon: "hammer.fill", enabled: couldConstruct, isCurrent: t.improvementInProgress != nil) { controller?.showImprovementPicker = true })
        // Unciv UnitActionsFromUniques.getRepairAction: a unit whose BuildImprovements filter matches the pillaged
        // improvement (or the terrain) is offered Repair, usable only when couldConstruct - which a Repair already under
        // way and a tile outside our borders both refuse. The action queues the repair behind the work in progress.
        if let repair = s.repairAction(unit.id) {
            out.append(UnitAction(id: "repair", title: L("Repair [\(repair.toRepair)] - [\(s.repairTurns(unit))⏳]"), icon: "wrench.and.screwdriver.fill",
                                  enabled: repair.couldConstruct) { controller?.repairSelected() })
        }
        }
        if s.canConnectRoad(unit) { out.append(UnitAction(id: "connectroad", title: L("Connect road"), icon: "road.lanes", isCurrent: s.isConnectingRoad(unit)) { controller?.connectRoadMode.toggle(); controller?.refresh(full: false) }) }   // UnitActionsFromUniques.kt:394: isCurrentAction = the road being automated, not the picking
        // Unciv UnitActionsGreatPerson: one button per unique the unit has, disabled rather than hidden when it cannot act now
        let hasMove = unit.movementLeft > 0
        let cityHere = s.city(at: unit.coord)
        let centerHere = s.map[unit.coord]?.isCityCenter == true
        let currentBuilding: BuildingDef? = { if case .building(let b)? = cityHere?.currentProduction { return s.rs.buildings[b] }; return nil }()
        // Unciv `unit.getMatchingUniques(type)` (conditionals judged in unit.cache.state: base unit, type, promotions,
        // statuses) decides whether the button is there; the logic's greatPersonActions - the same takeIf tests the
        // action carries (movement, a hurriable current tech, a city-state's tile at peace) - whether it is usable
        let gpActions = Set(s.greatPersonActions(unit).map { $0.1 })
        if s.unitHasUnique(unit, GameState.hurryResearchUnique) {
            out.append(UnitAction(id: "hurryresearch", title: "\(L("Hurry Research")) (☠)", icon: "sparkles", enabled: gpActions.contains(.hurryTech)) { controller?.greatPersonAction(.hurryTech) })
        }
        if s.unitHasUnique(unit, GameState.hurryPolicyUnique) { out.append(UnitAction(id: "hurrypolicy", title: "\(L("Hurry Policy")) (☠)", icon: "sparkles", enabled: gpActions.contains(.hurryPolicy)) { controller?.greatPersonAction(.hurryPolicy) }) }
        if s.unitHasUnique(unit, "Can speed up the construction of a wonder") {
            // canHurryWonder: a city centre building a wonder that can be hurried
            let canHurryWonder = centerHere && currentBuilding?.isWonder == true && currentBuilding?.uniques.hasUnique("Cannot be hurried") != true
            // Unciv UnitActionType.HurryWonder's own title "{Hurry Wonder} (☠)" - getHurryWonderActions passes none
            out.append(UnitAction(id: "hurrywonder", title: L("{Hurry Wonder} (☠)"), icon: "sparkles", enabled: hasMove && canHurryWonder) { controller?.greatPersonAction(.hurryProduction) })
        }
        if s.unitHasUnique(unit, "Can speed up construction of a building") {
            if !centerHere { out.append(UnitAction(id: "hurrybuilding", title: L("{Hurry Construction} (☠)"), icon: "sparkles", enabled: false) {}) }
            else if let c = cityHere {
                let points = s.hurryProductionPoints(for: c)
                if points > 0 {
                    let canHurry = currentBuilding != nil && currentBuilding?.uniques.hasUnique("Cannot be hurried") != true
                    out.append(UnitAction(id: "hurrybuilding", title: L("Hurry Construction (+[\(points)]⚙)"), icon: "sparkles", enabled: hasMove && canHurry) { controller?.greatPersonAction(.hurryProduction) })
                }
            }
        }
        if s.unitHasUnique(unit, GameState.tradeMissionUnique) {
            out.append(UnitAction(id: "trademission", title: "\(L("Conduct Trade Mission")) (☠)", icon: "sparkles", enabled: gpActions.contains(.tradeMission)) { controller?.greatPersonAction(.tradeMission) })
        }
        // Unciv getFoundReligionActions / getEnhanceReligionActions: shown while the civ may found (enhance) at all, usable here and now
        // "May found (enhance) a religion <by consuming this unit> <if it hasn't used other actions yet>": the unique only
        // counts while no other action was used (abilityToTimesUsed empty); the title carries the side effect "(☠)"
        // (actionTextWithSideEffects); canActivateSideEffects asks for 1 movement point. The action spends the prophet
        // and puts the civ into FoundingReligion / EnhancingReligion - the beliefs are picked from the next-turn button.
        let prophetUnused = unit.abilityToTimesUsed.isEmpty
        if unit.def.canFoundReligion && prophetUnused && s.canFoundReligion(civ) { out.append(UnitAction(id: "foundreligion", title: L("Found a Religion") + " (☠)", icon: "sparkles", enabled: s.city(at: unit.coord).map { !$0.isHolyCity } == true && unit.movementLeft > 0) { controller?.useProphetForFoundingReligion() }) }
        if unit.def.canEnhanceReligion && prophetUnused && s.mayEnhanceReligion(civ) { out.append(UnitAction(id: "enhance", title: L("Enhance [\(civ.religionDisplayName ?? civ.religionName ?? "")]") + " (☠)", icon: "sparkles", enabled: s.map[unit.coord]?.isCityCenter == true && unit.movementLeft > 0) { controller?.useProphetForEnhancingReligion() }) }
        // Unciv getImprovementCreationActions: the water improvement a work boat makes here, then every improvement an
        // "instantly construct" unique names that this tile could ever take - disabled while it cannot be built now
        if let t = s.map[unit.coord] {
            if let imp = s.waterImprovement(for: unit) {   // getWaterImprovementAction (no movement asked there)
                out.append(UnitAction(id: "create-\(imp)", title: L("Create [\(imp)]"), icon: "sparkles", enabled: hasMove, frequency: 82) { controller?.greatPersonAction(.improvement) })   // UiUnitActionType.CreateImprovement: 82f for a unit with CreateWaterImprovements
            }
            for u in unit.def.uniqueObjects where u.pattern == "Can instantly construct a [] improvement" && s.conditionalsHold(u, GameState.UniqueContext(civId: unit.civId, unit: unit, tile: t)) && (s.actionUsesLeft(unit, u) ?? 1) > 0 {
                for imp in s.rs.improvements.values.sorted(by: { $0.name < $1.name }) where s.improvementMatches(imp.name, u.param(0)) {
                    let problems = s.improvementBuildingProblems(imp, civId: unit.civId, tile: t, unit: unit)
                    if problems.contains(where: { $0.permanent }) { continue }
                    let ok = s.improvementResourcesAvailable(imp, civId: unit.civId) && hasMove && problems.isEmpty && !s.isMarkedForCreatesOneImprovement(unit.coord)
                    // Unciv getImprovementCreationActions: actionTextWithSideEffects("Create [X]", unique, unit) - "(☠)" for a consuming
                    // unique, the movement it spends ("(1➡)") for one without modifiers
                    // Unciv 5.0.4 (b0ab0249f) UiUnitActionType.CreateImprovement.getDefaultUseFrequency: `if (unit.hasUnique(
                    // UniqueType.CreateWaterImprovements)) 82f else defaultUseFrequency` - asked of the unit, so every Create
                    // button of a unit that also makes water improvements (5.0.1: of the action's own unique)
                    out.append(UnitAction(id: "create-\(imp.name)", title: s.actionTextWithSideEffects("Create [\(imp.name)]", u, unit), icon: "sparkles", enabled: ok, frequency: s.unitHasUnique(unit, "May create improvements on water resources") ? 82 : nil) { controller?.greatPersonAction(imp.name == "Citadel" ? .citadel : .improvement, improvement: imp.name) })
                }
            }
        }
        // Unciv getSpreadReligionActions: offered in any city's territory to a unit that may spread at all; maySpreadReligionNow
        // asks no movement
        // The title is actionTextWithSideEffects("Spread [religion display name]") over the first usable Can Spread
        // Religion unique (getUsableUnitActionUniques: no "additional time(s)" modifier, uses left).
        if s.maySpreadReligionAtAll(unit), let oc = s.owningCity(unit.coord), let spreadUnique = s.firstUsableActionUnique(unit, "Can Spread Religion") {
            out.append(UnitAction(id: "spread", title: s.actionTextWithSideEffects("Spread [\(s.religionDisplayName(unit.religion ?? ""))]", spreadUnique, unit), icon: "flame", enabled: s.canSpread(unit, at: oc.coord, needMovement: false) && s.canActivateActionSideEffects(unit, spreadUnique)) { controller?.spreadReligion() })   // `.takeIf { maySpreadReligionNow && canActivateSideEffects }`
        }
        // Unciv getRemoveHeresyActions: offered in our own city's territory while the city holds another religion's
        // pressure; usable only when canActivateSideEffects (a movement point), so with no movement left it is shown disabled.
        // The title is actionTextWithSideEffects("Remove Heresy") over the CanRemoveHeresy unique.
        if unit.def.canRemoveReligions, let oc = s.owningCity(unit.coord), s.canRemoveHeresy(unit, at: oc.coord, needMovement: false),
           let heresyUnique = s.firstUsableActionUnique(unit, "Can remove other religions from cities") {
            out.append(UnitAction(id: "heresy", title: s.actionTextWithSideEffects("Remove Heresy", heresyUnique, unit), icon: "flame.fill", enabled: s.canRemoveHeresy(unit, at: oc.coord)) { controller?.removeHeresy() })
        }
        // Unciv getTriggerUniqueActions: a unit unique with an action modifier that triggers something - here the Golden Age
        // The title is getTriggerUniqueActions' for OneTimeEnterGoldenAgeTurns: the placeholder text filled with
        // calculateGoldenAgeLength(params[0]).tr(), through actionTextWithSideEffects
        // goldenAgeActionUnique: the unit's own golden age unique with an action modifier whose conditionals hold and
        // that has uses left; usable with movement and canActivateSideEffects (the action's takeIf)
        if let golden = s.goldenAgeActionUnique(unit) {
            let text = golden.pattern == "Empire enters golden age" ? "Empire enters golden age" : "Empire enters a [\(s.calculateGoldenAgeLength(unit.civId, golden.int(0)))]-turn Golden Age"
            out.append(UnitAction(id: "golden", title: s.actionTextWithSideEffects(text, golden, unit), icon: "sparkles", enabled: gpActions.contains(.goldenAge)) { controller?.greatPersonAction(.goldenAge) })
        }
        // ... and every other effect of the kind (5.0.10: the Great Admiral's "Repair Fleet")
        for t in s.triggerUniqueActions(unit) {
            let text = t.unique.pattern == "Triggers a [] event" ? t.unique.param(0) : t.unique.text.components(separatedBy: " <").first ?? t.unique.text
            // healing every unit around it does not fit under the button: "Repair" there, with the hammer the worker's Repair has
            let fleet = t.unique.pattern == "[] heals [] HP" && GameState.isUnitTriggerTargetRadiusForm(t.unique.param(0))
            out.append(UnitAction(id: "trigger-\(t.unique.text)", title: s.actionTextWithSideEffects(text, t.unique, unit), caption: fleet ? L("Repair") : nil,
                                  icon: fleet ? "wrench.and.screwdriver.fill" : t.unique.pattern == "[] heals [] HP" ? "cross.circle.fill" : "sparkles", enabled: t.enabled) { controller?.triggerUniqueAction(t.unique.text) })
        }
        // Unciv getAddInCapitalActions: offered to every unit with the AddInCapital unique, "Add to [The Spaceship]", usable only
        // on our capital's centre
        if let addUnique = unit.def.uniqueObjects.first(where: { $0.pattern == "Can be added to [] in the Capital" }) {
            out.append(UnitAction(id: "capital", title: L("Add to [\(addUnique.param(0))]"), icon: "airplane.departure", enabled: s.canAddSpaceshipPart(unit)) { controller?.addSpaceshipPart() })
        }
        // Unciv getGiftAction: titled "Gift unit" (the action's own title); with no movement left an inert button, at frequency 1
        // (`if (!unit.hasMovement()) yield(UnitAction(GiftUnit, 1f, action = null))`, else 5f - UnitActions.kt:336-337, 364)
        if s.giftRecipient(unit) != nil { out.append(UnitAction(id: "gift", title: L("Gift unit"), icon: "gift.fill", page: 1, enabled: canAct, frequency: canAct ? 5 : 1) { controller?.giftSelected() }) }
        // --- unmapped actions (UnitActions.addUnmappedUnitActions)
        // Unciv MapUnit.isAutomated() is its own `automated` flag: set by Automate and by Connect road
        // (OverlayButtonData.connectRoadToTargetTile: `action = ConnectRoad; automated = true`), never by Explore.
        let automated = unit.isAutomated
        if !automated, unit.def.isWorker || s.unitHasUnique(unit, "May create improvements on water resources") || !unit.def.improvementFilters.isEmpty {
            out.append(UnitAction(id: "automate", title: L("Automate"), icon: "gearshape.2.fill", page: unit.def.automationIsPrimaryAction || !unit.def.improvementFilters.isEmpty ? 0 : 1, enabled: unit.hasMovement) { controller?.automateSelected() })   // Unciv: `hasUniqueToBuildImprovements || AutomationPrimaryAction ? 0 : 1`
        } else if !automated {
            // Unciv UnitActions.addAutomateActions: any unit not already automated, usable while it has movement
            out.append(UnitAction(id: "automate", title: L("Automate"), icon: "gearshape.2.fill", page: 1, enabled: unit.hasMovement) { controller?.automateSelected() })
        }
        // Unciv MapUnit.isMoving(): `action?.startsWith("moveTo")` - a road-connecting worker's action is "ConnectRoad"
        let moving: Bool = { if case .moveTo = unit.order { return true }; return false }()
        if moving { out.append(UnitAction(id: "stopmove", title: L("Stop movement"), icon: "stop.fill") { controller?.stopOrders() }) }
        if unit.order == .explore { out.append(UnitAction(id: "stopexplore", title: L("Stop exploration"), icon: "stop.fill") { controller?.stopOrders() }) }
        if automated { out.append(UnitAction(id: "stopauto", title: L("Stop automation"), icon: "stop.fill") { controller?.stopAutomation() }) }
        // Unciv addPromoteActions: only when canBePromoted - a non-empty available list, and enough XP for the next
        // promotion (with the civ's cost modifier) or a free one among them, which availablePromotions(for:) is -
        // enabled while it has movement and has not attacked this turn. A promotion-less Guided Missile built with
        // Barracks XP got a Promote button that opened an empty picker.
        if !s.availablePromotions(for: unit).isEmpty { out.append(UnitAction(id: "promote", title: L("Promote"), icon: "star.fill", enabled: unit.hasMovement && unit.attacksThisTurn == 0) {
            // Unciv 4.22.15 UiOnlyUnitActions.getPromoteAction (00b2d88ba): with "Units automatically choose promotions"
            // on, the button promotes through NextTurnAutomation.applyPromotions instead of opening the picker
            if UserSettings.automaticPromotions == "ForAllUnits" { controller?.autoPromoteSelected() } else { controller?.showPromotions = true }
        }) }
        // Unciv UnitActionsUpgrade.getUpgradeActions: one action per upgrade the unit may take inside our own
        // borders, listed with ignoreResources so a missing resource leaves a disabled button (whose menu still
        // opens) instead of no button at all. A tap upgrades, a long press opens the UnitUpgradeMenu.
        if s.map[unit.coord]?.ownerCivId == unit.civId {
            for target in UnitUpgradeMenuView.upgradeTargets(s, unit) {
                let cost = s.upgradeCost(unit, to: target)
                let need = UnitUpgradeMenuView.newResourceRequirements(s, unit, to: target).map { "\($0.1) \(L($0.0))" }.joined(separator: ", ")
                // Unciv puts the new resource requirement in the title beside the gold cost, on a second line:
                // "Upgrade to [X]\n([cost] gold, [res])" is its own translation key.
                let title = need.isEmpty ? L("Upgrade to [\(target.name)] ([\(cost)] gold)") : L("Upgrade to [\(target.name)]\n([\(cost)] gold, [\(need)])")
                out.append(UnitAction(id: "upgrade-\(target.name)", title: title, icon: "arrow.up.circle.fill", enabled: canAct && UnitUpgradeMenuView.canPerform(s, unit, to: target), longPress: { controller?.showUpgradeMenu = true }) { controller?.upgradeUnit(unit.id, to: target) })
            }
        }
        // Unciv getPillageAction: offered to a military unit on a pillageable improvement outside its own borders, usable
        // with movement left and canPillage
        if !unit.isCivilian, let target = s.map[unit.coord]?.improvementToPillage, s.map[unit.coord]?.ownerCivId != unit.civId { out.append(UnitAction(id: "pillage", title: L("Pillage [\(target)]"), icon: "flame.fill", enabled: canAct && s.canPillage(unit)) { controller?.confirmPillage = target }) }
        let sleeping = unit.order == .sleep, sleepingHealed = unit.order == .sleepUntilHealed
        let fortified = unit.order == .fortify, fortifiedHealed = unit.order == .fortifyUntilHealed
        let wounded = unit.health < 100
        // Unciv UnitActions.addFortifyActions: an already-fortified unit yields exactly one button and nothing
        // else - no way to switch to "until healed" - and its percentage is the raw fortification turns, which
        // is zero on the turn you fortify.
        let anyFortified = fortified || fortifiedHealed
        if anyFortified {
            let title = "\(L("Fortification")) \(min(2, unit.turnsFortified) * 20)%"
            // Unciv: the current fortification is shown, with no action - a disabled button
            out.append(UnitAction(id: fortifiedHealed ? "fortifyhealedcurrent" : "fortifycurrent", title: title, icon: "shield.fill", page: 0, enabled: false, isCurrent: true) {})
        } else if s.canFortify(unit), unit.hasMovement {
            out.append(UnitAction(id: "fortify", title: L("Fortify"), icon: "shield.fill", page: wounded ? 1 : 0) { controller?.order(.fortify) })
            // Unciv gates this on `unit.healingAmountForTile(tile) > 0` (5.0.4, 0a35b670b: "heal actions now consider terrain
            // damage, as they should" - it was canHealInCurrentTile, the damage left out), and disables rather than hides it.
            if wounded { out.append(UnitAction(id: "fortifyhealed", title: L("Fortify until healed"), icon: "cross.circle.fill", page: 0, enabled: s.rankTileForHealing(unit, unit.coord) > 0) { controller?.order(.fortifyUntilHealed) }) }
        }
        // Unciv addSleepActions: nothing at all for a unit that can fortify, is guarding, or is out of moves,
        // nor for a worker standing on an improvement it is building.
        // Unciv: `tile.hasImprovementInProgress() && unit.canBuildImprovement(tile.getTileImprovementInProgress())`
        let buildingHere = s.map[unit.coord].map { t in t.improvementInProgress.map { s.unitCanBuildImprovement(unit, $0, t) } ?? false } ?? false
        if !anyFortified && !s.canFortify(unit) && !s.isGuarding(unit) && unit.hasMovement && !buildingHere {
            out.append(UnitAction(id: sleeping ? "sleepcurrent" : "sleep", title: L("Sleep"), icon: "moon.zzz.fill", page: (sleepingHealed || wounded && !sleeping) ? 1 : 0, enabled: !(sleeping || sleepingHealed) || sleepingHealed, isCurrent: false,
                                  frequency: (sleeping || sleepingHealed) ? 21 : 29) {   // Unciv addSleepActions gives neither Sleep action isCurrentAction (UnitActions.kt:301-311); `if (!unit.isSleeping()) 29f else 21f` - isSleeping is any "Sleep…" action, until healed too (MapUnit.kt:279)
            if !sleeping { controller?.order(.sleep) } })
            if wounded { out.append(UnitAction(id: sleepingHealed ? "sleephealedcurrent" : "sleephealed", title: L("Sleep until healed"), icon: "bed.double.fill", page: sleeping ? 1 : 0, enabled: !sleepingHealed && s.rankTileForHealing(unit, unit.coord) > 0, isCurrent: false) { if !sleepingHealed { controller?.order(.sleepUntilHealed) } }) }
        }
        if !unit.def.isAir && unit.order != .explore { out.append(UnitAction(id: "explore", title: L("Explore"), icon: "binoculars.fill", page: unit.isCivilian ? 1 : 0) { controller?.explore(unit.id) }) }
        out.append(UnitAction(id: "skip", title: L("Skip turn"), icon: "forward.fill", enabled: unit.movementLeft > 0, isCurrent: !unit.due) { controller?.skipUnit() })
        // --- second page by default
        if moving { out.append(UnitAction(id: "dest", title: L("Show unit destination"), icon: "mappin.and.ellipse", page: 1) { controller?.showUnitDestination() }) }
        // Unciv addEscortAction: with several units selected only a pair of land units on one tile may form up;
        // addSwapAction: none with several selected
        let selection = controller?.selectedUnits ?? [unit]
        // Unciv 5.0.4 (1a89f9288, "Remove GUI import from UnitActions"): addEscortAction no longer reads the world screen's
        // selection - an air unit has none, any other unit with another to escort has it, however many are selected
        if s.canEscort(unit) {
            if s.isEscorting(unit) { out.append(UnitAction(id: "stopescort", title: L("Stop Escort formation"), icon: "link.badge.plus", page: 1) { controller?.stopEscort() }) }   // StopEscortFormation: no isCurrentAction (UnitActions.kt:193-198)
            else { out.append(UnitAction(id: "escort", title: L("Escort formation"), icon: "link", page: 1) { controller?.startEscort() }) }
        }
        if selection.count <= 1 && !s.units.filter({ s.canSwap(unit, with: $0) }).isEmpty { out.append(UnitAction(id: "swap", title: L("Swap units"), icon: "arrow.left.arrow.right", page: 0, isCurrent: controller?.swapMode ?? false) { controller?.swapMode.toggle(); controller?.refresh(full: false) }) }
        out.append(UnitAction(id: "disband", title: L("Disband unit"), icon: "trash", page: 1, enabled: unit.movementLeft > 0) { controller?.disbandUnit() })
        return out
    }

    /// Our action ids as Unciv's UnitActionType names
    static func uncivType(_ id: String) -> String? {
        let table: [String: String] = ["paradrop": "Paradrop", "sweep": "AirSweep", "setup": "SetUp", "guard": "Guard", "found": "FoundCity",
            "construct": "ConstructImprovement", "repair": "Repair", "connectroad": "ConnectRoad", "hurryresearch": "HurryResearch",
            "hurrypolicy": "HurryPolicy", "hurrywonder": "HurryWonder", "hurrybuilding": "HurryBuilding", "trademission": "ConductTradeMission",
            "foundreligion": "FoundReligion", "enhance": "EnhanceReligion", "spread": "SpreadReligion", "heresy": "RemoveHeresy",
            "golden": "TriggerUnique", "capital": "AddInCapital", "gift": "GiftUnit", "automate": "Automate", "stopmove": "StopMovement",
            "stopexplore": "StopExploration", "stopauto": "StopAutomation", "promote": "Promote", "pillage": "Pillage",
            "fortifycurrent": "Fortify", "fortifyhealedcurrent": "FortifyUntilHealed", "fortify": "Fortify", "fortifyhealed": "FortifyUntilHealed", "sleep": "Sleep", "sleepcurrent": "Sleep",
            "sleephealed": "SleepUntilHealed", "sleephealedcurrent": "SleepUntilHealed", "explore": "Explore", "skip": "Skip",
            "dest": "ShowUnitDestination", "escort": "EscortFormation", "stopescort": "StopEscortFormation", "swap": "SwapUnits", "disband": "DisbandUnit",
            "more": "ShowAdditionalActions", "back": "HideAdditionalActions"]
        if id.hasPrefix("transform-") { return "Transform" }
        if id.hasPrefix("create-") { return "CreateImprovement" }
        if id.hasPrefix("trigger-") { return "TriggerUnique" }
        if id.hasPrefix("upgrade-") { return "Upgrade" }
        return table[id]
    }
    /// Unciv UnitActionType.isSkippingToNextUnit (true unless the type says false)
    static func isSkippingToNextUnit(_ type: String?) -> Bool {
        guard let t = type else { return false }
        return !["StopEscortFormation", "EscortFormation", "SwapUnits", "ConnectRoad", "StopAutomation", "StopMovement", "ShowUnitDestination",
                 "StopExploration", "Promote", "Pillage", "Paradrop", "AirSweep", "SetUp", "ConstructImprovement", "CreateImprovement",
                 "TriggerUnique", "DisbandUnit", "ShowAdditionalActions", "HideAdditionalActions"].contains(t)
    }
    /// Unciv UnitActionType.uncivSound (Click unless the type names another; Silent plays nothing)
    static func sound(_ type: String?) -> String? {
        switch type {
        case "Fortify", "FortifyUntilHealed", "Guard": return "fortify"
        case "Promote": return "promote"
        case "Upgrade", "Transform": return "upgrade"
        case "SetUp": return "setup"
        // FoundCity: the type is Silent, but a human's action carries `uncivSound = UncivSound.Chimes`, played on the press -
        // before a "Break promise" question too (UnitActionsFromUniques.kt:85-95; only an AI's action is Silent)
        case "FoundCity": return "chimes"
        case "GiftUnit", "Skip": return nil
        case "Repair": return "construction"
        case "CreateImprovement", "HurryResearch", "HurryPolicy", "HurryWonder", "HurryBuilding", "ConductTradeMission", "TriggerUnique", "AddInCapital": return "chimes"
        case "FoundReligion", "SpreadReligion", "EnhanceReligion": return "choir"
        case "RemoveHeresy": return "fire"
        default: return "click"
        }
    }

    /// Unciv UnitActionsTable.activateAction: the action's sound, the action, the move overlay closed, then with Auto
    /// Unit Cycle on the next unit when this one is gone or the type skips (and it is not moving or out of movement).
    /// A button and a key of a page not shown go the same way; only the button (onActivation(uncivSound, binding))
    /// plays the sound - the hidden page's `keyShortcuts.add(binding) { activateAction(..) }` has none.
    private func activate(_ a: UnitAction, playSound: Bool = true) {
        guard a.enabled else { return }
        UnitPanel.activate(a, controller: controller, playSound: playSound)
    }
    /// Unciv UnitActionsTable.activateAction: the action, then the overlay closed and, with Auto Unit Cycle, the next unit
    /// (also `--replay-human`'s press of a button)
    static func activate(_ a: UnitAction, controller: GameController, playSound: Bool = true) {
        let type = UnitPanel.uncivType(a.id)
        if playSound { if let snd = UnitPanel.sound(type) { Audio.shared.play(snd) } else { Audio.shared.dropPendingButtonSound() } }   // UnitAction.kt:214-217: Skip and GiftUnit are Silent
        let unitId = controller.selectedUnitId
        a.action()
        // Unciv 4.22.10 (102cbcf9d) activateAction: an action with a UnitActionConfirmation (Disband, Pillage, Found city
        // breaking a promise) only opens its ConfirmPopup here - its "yes" runs invokeAction (finishConfirmedUnitAction)
        if controller.hasOpenUnitActionConfirmation { return }
        controller.finishUnitAction(unitId, type: type)
    }

    /// The round action buttons' diameter
    private static let iconButton: CGFloat = 36
    /// A grid cell: the button with its small title under it
    private static let cell: CGFloat = 52

    private func button(_ a: UnitAction) -> some View {
        // Unciv UnitActionsTable: the Upgrade button is force-enabled even while the upgrade is disabled, so its
        // context menu still opens and can show what the upgrade would give - only the click itself is ignored.
        let keepTouchable = a.longPress != nil
        // Unciv UnitActionsTable.activateAction: doing anything with a unit closes the move-here overlay; the paging
        // buttons are UnitActions too (ShowAdditionalActions / HideAdditionalActions) and close it as well.
        return Button {
            activate(a)
        } label: {
            // Unciv 4X's own: the action's icon alone in a dark disc - gold ring for the current action (Unciv's YELLOW
            // label), green for an enabled Promote (Unciv's GREEN tint), dimmed while disabled; the title is the
            // accessibility label and what a long press shows
            // (20 Oct: the action's title small under the disc again, so Found City and the rest read without a long press)
            VStack(spacing: 2) {
                Group {
                    if let art = UnitActionIcons.image(for: a.icon) {
                        // our painted action icon (UnitActionIcons), dimmed and greyed while the action is disabled
                        Image(uiImage: art).resizable().interpolation(.medium).scaledToFit()
                            .frame(width: Self.iconButton * 0.74, height: Self.iconButton * 0.74)
                            .saturation(a.enabled ? 1 : 0).opacity(a.enabled ? 1 : 0.45)
                    } else {
                        Image(systemName: a.icon).font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(a.enabled ? (a.isCurrent ? Theme.gold : Theme.cream) : Theme.creamDim.opacity(0.6))
                    }
                }
                    .frame(width: Self.iconButton, height: Self.iconButton)
                    .background(Circle().fill(a.id == "promote" && a.enabled ? Theme.good.opacity(0.55) : Theme.panelDark.opacity(a.enabled ? 0.92 : 0.5)))
                    .overlay(Circle().stroke(a.isCurrent ? Theme.gold : (a.enabled ? Theme.goldDim.opacity(0.7) : Theme.goldDim.opacity(0.25)), lineWidth: a.isCurrent ? 2 : 1))
                    .longPressIndicator(a.longPress != nil)   // the Upgrade button's addContextMenu { UnitUpgradeMenu } (its indicator)
                Text((a.caption ?? a.title).replacingOccurrences(of: "\n", with: " "))
                    .font(Theme.font(.xs, weight: .medium))
                    .foregroundStyle(a.enabled ? (a.isCurrent ? Theme.gold : Theme.cream) : Theme.creamDim.opacity(0.6))
                    .multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.8)
                    .shadow(color: .black.opacity(0.9), radius: 1.5)
                    .frame(width: Self.cell)
            }
            .frame(width: Self.cell)
            .contentShape(Rectangle())
        }.disabled(!a.enabled && !keepTouchable)
        .modifier(UnitActionKey(action: controller.worldShortcutsVetoed ? nil : a) { activate(a) })   // vetoed under a popup or another screen
        .accessibilityLabel(Text(a.title.replacingOccurrences(of: "\n", with: " ")))
        // Unciv UnitUpgradeMenu opens on a long press (right-click) of the Upgrade button; any other button's long press
        // shows its title
        .highPriorityGesture(LongPressGesture(minimumDuration: UserSettings.longPressSeconds).onEnded { _ in
            if let lp = a.longPress { lp() } else { controller.flash(a.title.replacingOccurrences(of: "\n", with: " ")) }
        })
    }
}

/// The key an action has (none where Unciv leaves it unbound): its binding's key now, with the binding's priority;
/// the button's own disabled state turns it off (Unciv Actor.isActive)
private struct UnitActionKey: ViewModifier {
    let action: UnitAction?
    let perform: () -> Void
    func body(content: Content) -> some View {
        let spec = action?.key.map { KeySpec(KeyStroke.name($0)) }
        let enabled = action?.enabled ?? false
        if let b = action?.keyBinding, spec == KeyBindings.spec(b) { content.onKey(binding: b, enabled: enabled, perform: perform) }
        else { content.onKey(spec, enabled: enabled, perform: perform) }
    }
}



/// Our painted unit action icons, by the SF Symbol each action names (see PaintedSymbols)
enum UnitActionIcons {
    static func image(for symbol: String) -> UIImage? { PaintedSymbols.image(symbol) }
}
