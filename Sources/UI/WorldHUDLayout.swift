// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI

/// The world screen under the top bar, placed the way Unciv's stage places its actors - each on its own, so one that grows
/// never moves the others: the tutorial task hangs from the top centre (`tutorialTaskTable.centerX(stage)`, "behind
/// topBar!"), the status buttons from the top right (WorldScreen.updateGameplayButtons), the unit table stands in the bottom
/// left corner, the battle table at the bottom centre (BattleTable `y = 5`) and the minimap with its buttons in the bottom
/// right corner.
///
/// The battle table departs where it would lie over the unit table: Unciv centres it whatever stands under it and draws it
/// over the bottomUnitTable (added to the stage after it, WorldScreen.kt:191, 197), so on a phone it covers the unit table's
/// next idle unit arrow (IdleUnitButton, `size(25f).pad(10f, 20f)`) and takes its touches. Ours moves it right, just clear of
/// the unit table and its actions, as far as the minimap and its buttons leave room (`battleTableX`); centred where it
/// clears them anyway, and never left of the centre. On a stage too narrow for that (an iPhone SE: moved as far right as
/// the minimap allows it still lay over the unit table and its close button) it stands centred above the unit table instead,
/// `gap` over its top (`battleTableAboveUnitTable`).
///
/// The tile info is where ours departs from Unciv, in its place only (what it shows and does is TileInfoTable's). Unciv
/// stands the TileInfoTable on the minimap (`bottomTileInfoTable.y = minimapWrapper.height + 5`, right-aligned), in the
/// column the notification list runs down; on a landscape phone a long one - a capital's eight lines - took that column's
/// whole band between the status buttons and the minimap, so the notifications could only be read through it, and reached
/// under the next-turn button. Ours stands on the bottom edge left of the minimap and its buttons (at the bottom right
/// corner with neither), as wide and high as its lines (TileInfoTable.pack) up to `tileInfoMaxWidth` and
/// `tileInfoMaxHeightShare` of the stage's height, scrolling beyond, and below the status buttons and the tutorial task
/// where they hang over it. Where the unit table or the battle table leaves it less than its lines' width there (and less
/// than `tileInfoMinBesideWidth`), it takes whichever place shows the most of its lines without covering another view:
/// Unciv's own above the minimap, below the status buttons and the tutorial task (right of the battle table where that
/// reaches under it), or beside the minimap narrowed down to `tileInfoMinNarrowWidth`, its lines cut short. Only where
/// neither has room for two lines - a battle preview on Micro or Tiny (whose battle table stands above the unit table
/// there), a unit selected on a 4:3 iPad on Tiny, Micro on an iPad or with the zoom buttons shown - does it keep below
/// the status buttons two lines high and lie over the top of the minimap and its buttons (`TileInfoPlacement.clear` false).
struct WorldHUDLayout: Layout {
    enum Slot { case tutorialTask, statusButtons, unitTable, battle, cluster, tileInfo }
    struct SlotKey: LayoutValueKey { static let defaultValue: Slot? = nil }

    /// Unciv's stage height (the world screen's, the top bar included): the tile info's height cap is a share of it
    var stageHeight: CGFloat
    /// The notch at one side of the widened stage (CutoutZone, on the stage's height) and the minimap's top edge there: the
    /// bottom right corner moves in off the strip beside the notch only when the minimap reaches up to it
    var cutout: CutoutZone? = nil
    var minimapTop: CGFloat? = nil

    /// The inset of the bottom corners: the unit table, the minimap and the tile info 10 from the edges. Ours - Unciv puts
    /// the bottomUnitTable at (0, 0) and the minimapWrapper at `x = stage.width - width`, y = 0, in the corners themselves
    static let pad: CGFloat = 10
    /// The minimap's bottom inset on the side of the notch
    static let padBesideCutout: CGFloat = 4
    /// Unciv `bottomTileInfoTable.y = minimapWrapper.height + 5f`: the gap between the tile info and its neighbours (Theme.stage)
    static let gap: CGFloat = Theme.stage(5)
    /// Unciv WorldScreen.updateGameplayButtons: `statusButtons.setPosition(stage.width - statusButtons.width - 10, topBar.y -
    /// statusButtons.height - 10)` - the status buttons 10 from the right edge (Theme.stage)
    static let statusButtonsInset: CGFloat = Theme.stage(10)
    /// ... and 10 under the top bar (Theme.stage); nothing stands closer than that under them or the tutorial task
    static let statusButtonsGap: CGFloat = Theme.stage(10)
    /// Unciv BattleTable: `setPosition(stage.width / 2 - width / 2, 5f)` - 5 above the bottom edge (Theme.stage)
    static let battleTableY: CGFloat = Theme.stage(5)
    /// Unciv TutorialTaskTable: collapsedIconSize 30 plus collapsedPad 5 around it - the least height the task card is given
    static let tutorialTaskMinHeight: CGFloat = 40
    /// The unit table's HStack gap to what stood right of it
    static let unitTableGap: CGFloat = 8
    /// The widest the tile info gets: 200 for its lines, 8 of padding on each side (lines longer than that are cut short)
    static let tileInfoMaxWidth: CGFloat = 216
    /// Narrower than this beside the minimap (and narrower than its lines want), the tile info takes whichever place shows
    /// more of its lines
    static let tileInfoMinBesideWidth: CGFloat = 150
    /// The narrowest the tile info is made beside the minimap when that shows more of its lines than the place above it:
    /// 74 for its lines, cut short, and its padding
    static let tileInfoMinNarrowWidth: CGFloat = 90
    /// The narrowest the tile info above the minimap is made to keep right of a battle table reaching under it
    static let tileInfoMinBattleClearWidth: CGFloat = 60
    /// The tile info beside the minimap is at most this share of the stage's height, scrolling beyond it
    static let tileInfoMaxHeightShare: CGFloat = 0.45
    /// The least height the tile info is ever given, however little room is left: two lines and its padding
    static let tileInfoMinHeight: CGFloat = 40

    /// Where the tile info goes: its bottom right corner and the most room it may take there
    struct TileInfoPlacement: Equatable {
        var right: CGFloat
        var bottom: CGFloat
        var maxWidth: CGFloat
        var maxHeight: CGFloat
        /// Beside the minimap (or in the bottom right corner), not above it
        var beside: Bool
        /// It covers no other view; false only where no place had room for two lines and it reaches over the minimap
        var clear: Bool = true
    }

    /// What the world screen's layout last did with the tile info: its place, and the frame of the minimap with its buttons
    /// it was placed against, in the layout's coordinates (read by --notif-selftest; written on the main thread)
    struct TileInfoRecord { var placement: TileInfoPlacement; var cluster: CGRect? }
    nonisolated(unsafe) static var lastTileInfo: TileInfoRecord? = nil

    /// The battle table's left edge: Unciv's `stage.width / 2 - width / 2` (BattleTable.kt:110), moved right where that lies
    /// over the unit table (with its actions) - to `gap` right of it, as far as `gap` short of the minimap and its buttons
    /// (`pad` short of the right edge with neither) - and never left of the centre
    static func battleTableX(bounds: CGRect, size: CGSize, unitTable: CGRect?, cluster: CGRect?) -> CGFloat {
        let centred = bounds.midX - size.width / 2
        let top = bounds.maxY - battleTableY - size.height
        guard let unit = unitTable, unit.width >= 1, unit.height >= 1, unit.maxX + gap > centred, unit.minY < bounds.maxY - battleTableY,
              unit.maxY > top else { return centred }
        let limit = (cluster.flatMap { $0.width >= 1 && $0.height >= 1 ? $0.minX - gap : nil } ?? bounds.maxX - pad) - size.width
        return max(centred, min(unit.maxX + gap, limit))
    }

    /// Whether the battle table at `x` still lies over the unit table (the narrow stage `battleTableX` could not clear it on)
    static func battleTableAboveUnitTable(bounds: CGRect, x: CGFloat, size: CGSize, unitTable: CGRect?) -> Bool {
        guard let unit = unitTable, unit.width >= 1, unit.height >= 1 else { return false }
        let frame = CGRect(x: x, y: bounds.maxY - battleTableY - size.height, width: size.width, height: size.height)
        return frame.intersects(unit)
    }

    /// The tile info's place, from the frames of the others (nil or empty when not shown) and the size of its lines
    /// (`natural`, measured at `tileInfoMaxWidth`), in the layout's coordinates
    static func placeTileInfo(bounds: CGRect, natural: CGSize, stageHeight: CGFloat, statusButtons: CGRect?, tutorialTask: CGRect? = nil,
                              unitTable: CGRect?, battle: CGRect?, cluster: CGRect?) -> TileInfoPlacement {
        func shown(_ r: CGRect?) -> CGRect? { r.flatMap { $0.width >= 1 && $0.height >= 1 ? $0 : nil } }
        let status = shown(statusButtons), tutorial = shown(tutorialTask), unit = shown(unitTable), battle = shown(battle), cluster = shown(cluster)
        let bottom = bounds.maxY - pad
        // the highest a column from minX to maxX may reach: statusButtonsGap below the status buttons and the tutorial task
        // where they hang over it, statusButtonsGap below the top bar elsewhere
        func top(_ minX: CGFloat, _ maxX: CGFloat) -> CGFloat {
            [status, tutorial].compactMap { $0 }.filter { $0.minX < maxX && $0.maxX > minX }.map { $0.maxY + statusButtonsGap }
                .reduce(bounds.minY + statusButtonsGap, max)
        }
        // how much of its lines a place shows while covering no other view: nothing where it has less than two lines' room
        func shows(_ p: TileInfoPlacement) -> CGFloat { p.maxHeight >= tileInfoMinHeight ? min(natural.height, p.maxHeight) : 0 }

        // beside the minimap and its buttons, standing on the bottom edge; right of the unit table and the battle table
        let right = cluster.map { $0.minX - gap } ?? bounds.maxX - pad
        let left = [unit, battle].compactMap { $0 }.filter { $0.minX < right }.map { $0.maxX + gap }.reduce(bounds.minX + pad, max)
        let room = right - left
        let besideWidth = min(tileInfoMaxWidth, room)
        let beside = TileInfoPlacement(right: right, bottom: bottom, maxWidth: besideWidth,
                                       maxHeight: min(stageHeight * tileInfoMaxHeightShare, bottom - top(right - min(natural.width, besideWidth), right)),
                                       beside: true)
        if room >= min(natural.width, tileInfoMinBesideWidth) && shows(beside) > 0 { return beside }

        // Unciv's place: above the minimap at the right edge, below the status buttons and the tutorial task - and above
        // the battle table too, should that reach under it, unless it is narrowed to the room right of the battle table
        let aboveRight = bounds.maxX - pad
        func above(_ width: CGFloat) -> TileInfoPlacement {
            let minX = aboveRight - min(natural.width, width)
            let under = [cluster, battle].compactMap { $0 }.filter { $0.minX < aboveRight && $0.maxX > minX }
            let floor = under.map { $0.minY - gap }.reduce(bottom, min)
            return TileInfoPlacement(right: aboveRight, bottom: floor, maxWidth: width, maxHeight: floor - top(minX, aboveRight), beside: false)
        }
        let full = above(min(tileInfoMaxWidth, bounds.width - 2 * pad))
        let rightOfBattle = battle.map { aboveRight - ($0.maxX + gap) }
            .flatMap { $0 >= tileInfoMinBattleClearWidth && $0 < min(natural.width, full.maxWidth) ? above($0) : nil }
        // the place that shows the most of its lines, the first of equals: above the minimap as wide as its lines, above it
        // right of the battle table, beside the minimap narrowed
        var best = full
        for p in [rightOfBattle, room >= tileInfoMinNarrowWidth ? beside : nil].compactMap({ $0 }) where shows(p) > shows(best) { best = p }
        if shows(best) > 0 { return best }

        // no place has room for two lines: below the status buttons and the tutorial task, two lines high, reaching down over
        // the minimap's top edge - right of the battle table where that leaves it the room
        let last = rightOfBattle ?? full
        let lastTop = last.bottom - last.maxHeight
        return TileInfoPlacement(right: aboveRight, bottom: lastTop + tileInfoMinHeight, maxWidth: last.maxWidth, maxHeight: tileInfoMinHeight,
                                 beside: false, clear: false)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        func slot(_ s: Slot) -> LayoutSubview? { subviews.first { $0[SlotKey.self] == s } }
        let w = bounds.width, h = bounds.height
        // what stands level with the notch keeps the stage's own edge: `pad` of the strip is already left free
        let insetLeading = max(0, (cutout?.leading ?? 0) - Self.pad), insetTrailing = max(0, (cutout?.trailing ?? 0) - Self.pad)
        let clusterInset = cutout.map { (minimapTop ?? .infinity) < $0.bottom } == true ? insetTrailing : 0
        // beside the notch the corner stands a little lower, so the usual minimap ends just below the Dynamic Island
        let clusterPad = (cutout?.trailing ?? 0) > 0 ? Self.padBesideCutout : Self.pad
        var tutorial: CGRect? = nil, status: CGRect? = nil, unit: CGRect? = nil, battle: CGRect? = nil, cluster: CGRect? = nil
        var tileInfoRect: CGRect? = nil
        // Unciv WorldScreen.displayTutorialTaskOnUpdate: `tutorialTaskTable.centerX(stage)` hanging from the top bar
        // (`y = topBar.getYForTutorialTask() - height`); its view holds the 6 points above it
        // (placed last, once the widgets at the bottom are: its height is capped by them - TutorialTaskTable.update runs late)
        if let v = slot(.tutorialTask) {
            let s = v.sizeThatFits(ProposedViewSize(width: w, height: h))
            tutorial = CGRect(x: bounds.midX - s.width / 2, y: bounds.minY, width: s.width, height: s.height)
        }
        // Unciv WorldScreen.updateGameplayButtons: `statusButtons.setPosition(stage.width - statusButtons.width - 10,
        // topBar.y - statusButtons.height - 10)`, Theme.stage
        if let v = slot(.statusButtons) {
            let p = ProposedViewSize(width: w - Self.statusButtonsInset, height: h - Self.statusButtonsGap)
            let s = v.sizeThatFits(p)
            status = CGRect(x: bounds.maxX - Self.statusButtonsInset - s.width, y: bounds.minY + Self.statusButtonsGap, width: s.width, height: s.height)
            v.place(at: CGPoint(x: bounds.maxX - Self.statusButtonsInset, y: bounds.minY + Self.statusButtonsGap), anchor: .topTrailing, proposal: p)
        }
        // Unciv's minimapWrapper: `x = stage.width - width`, y = 0 - the zoom buttons, the overlay toggles and the minimap
        if let v = slot(.cluster) {
            let p = ProposedViewSize(width: w - 2 * Self.pad, height: h - Self.pad)
            let s = v.sizeThatFits(p)
            cluster = CGRect(x: bounds.maxX - Self.pad - clusterInset - s.width, y: bounds.maxY - clusterPad - s.height, width: s.width, height: s.height)
            v.place(at: CGPoint(x: bounds.maxX - Self.pad - clusterInset, y: bounds.maxY - clusterPad), anchor: .bottomTrailing, proposal: p)
        }
        // Unciv bottomUnitTable (x = 0, y = 0) with the unitActionsTable standing on it: offered the half of the room left of
        // the minimap that the HStack it stood in shared with the Spacer pushing the minimap right
        if let v = slot(.unitTable) {
            let room = w - 2 * Self.pad - Self.unitTableGap - (cluster?.width ?? 0)
            let p = ProposedViewSize(width: max(0, room / 2), height: h - Self.pad)
            let s = v.sizeThatFits(p)
            unit = CGRect(x: bounds.minX + Self.pad, y: bounds.maxY - Self.pad - s.height, width: s.width, height: s.height)
            v.place(at: CGPoint(x: bounds.minX + Self.pad, y: bounds.maxY - Self.pad), anchor: .bottomLeading, proposal: p)
            // the action rows level with the notch are drawn that much further in (clearOfCutout)
            if let c = cutout, bounds.maxY - stageHeight + c.bottom > bounds.maxY - Self.pad - s.height { unit?.size.width += insetLeading }
        }
        // Unciv BattleTable: `setPosition(stage.width / 2 - width / 2, 5f)`, Theme.stage - moved right of the unit table where
        // it would lie over it (battleTableX)
        if let v = slot(.battle) {
            let y = Self.battleTableY
            let p = ProposedViewSize(width: w, height: h - y)
            let s = v.sizeThatFits(p)
            var x = Self.battleTableX(bounds: bounds, size: s, unitTable: unit, cluster: cluster)
            var bottom = bounds.maxY - y
            if let u = unit, Self.battleTableAboveUnitTable(bounds: bounds, x: x, size: s, unitTable: u) {
                // too narrow to clear it sideways: centred, standing `gap` above the unit table - moved left of the minimap
                // and its buttons where it would reach over them there, never past the left inset
                x = bounds.midX - s.width / 2
                bottom = u.minY - Self.gap
                if let c = cluster, c.width >= 1, c.minY < bottom, x + s.width > c.minX - Self.gap {
                    x = max(bounds.minX + Self.pad, c.minX - Self.gap - s.width)
                }
            }
            battle = CGRect(x: x, y: bottom - s.height, width: s.width, height: s.height)
            v.place(at: CGPoint(x: x, y: bottom), anchor: .bottomLeading, proposal: p)
        }
        if let v = slot(.tileInfo) {
            let natural = v.sizeThatFits(ProposedViewSize(width: Self.tileInfoMaxWidth, height: nil))
            let safe = CGRect(x: bounds.minX + insetLeading, y: bounds.minY, width: w - insetLeading - insetTrailing, height: h)
            let at = Self.placeTileInfo(bounds: safe, natural: natural, stageHeight: max(stageHeight, h), statusButtons: status,
                                        tutorialTask: tutorial, unitTable: unit, battle: battle, cluster: cluster)
            Self.lastTileInfo = TileInfoRecord(placement: at, cluster: cluster)
            // as wide as its lines in the room there, as high as they are up to the cap (TileInfoTableView scrolls beyond it)
            let width = v.sizeThatFits(ProposedViewSize(width: at.maxWidth, height: nil)).width
            v.place(at: CGPoint(x: at.right, y: at.bottom), anchor: .bottomTrailing, proposal: ProposedViewSize(width: width, height: at.maxHeight))
            let shownHeight = v.sizeThatFits(ProposedViewSize(width: width, height: at.maxHeight)).height
            tileInfoRect = CGRect(x: at.right - width, y: at.bottom - shownHeight, width: width, height: shownHeight)
        } else { Self.lastTileInfo = nil }
        // Unciv 4.22.6 TutorialTaskTable.getTaskHeight (0aa117755): the card may reach down to the highest of the unit table,
        // the tile info, the minimap and the battle table that overlap its own horizontal span, less a gap
        // (contentPad * 3, Theme.stage) - never below the collapsed icon's size; its view scrolls for the rest
        if let v = slot(.tutorialTask), let t = tutorial {
            let blocked = [unit, battle, cluster, tileInfoRect].compactMap { $0 }
                .filter { $0.width >= 1 && $0.minX < t.maxX && $0.maxX > t.minX }
                .map(\.minY).min() ?? bounds.maxY
            let cap = max(Self.tutorialTaskMinHeight, blocked - bounds.minY - Theme.stage(30))
            let p = ProposedViewSize(width: w, height: min(h, cap))
            v.place(at: CGPoint(x: bounds.midX, y: bounds.minY), anchor: .top, proposal: p)
        }
    }
}
