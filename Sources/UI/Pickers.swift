// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI

// MARK: - Tech tree (Unciv TechPickerScreen: columns per era, rows from the ruleset, lines to prerequisites)

struct TechTreeView: View {
    @ObservedObject var controller: GameController
    var selectedTech: String? = nil
    var tempTechsToResearch: [String] = []
    var freeTechPick = false
    var onSelect: (String) -> Void = { _ in }
    var onQueue: (String) -> Void = { _ in }
    var onConfirm: () -> Void = {}
    @State private var centerTarget: String? = nil
    /// the tree's box at most this high (it scrolls inside); it takes the room it is given up to the tree's own height
    var maxHeight: CGFloat = .infinity
    /// Unciv TechPickerScreen: each cell is the TechButton padded 20 left and 60 right, so the order indicator sits in
    /// the gap left of a button and the connecting lines bend in the gap between columns; a header row of era boxes on top
    static let cellW: CGFloat = 180, cellH: CGFloat = 60, gapX: CGFloat = 44, gapY: CGFloat = 6, headerH: CGFloat = 22
    static let padLeft: CGFloat = gapX / 4

    private func center(_ t: TechDef, _ colIndex: [Int: Int]) -> CGPoint {
        let x = CGFloat(colIndex[t.column] ?? 0) * (TechTreeView.cellW + TechTreeView.gapX) + TechTreeView.padLeft + TechTreeView.cellW / 2
        let y = CGFloat(t.row - 1) * (TechTreeView.cellH + TechTreeView.gapY) + TechTreeView.cellH / 2 + TechTreeView.headerH + 4
        return CGPoint(x: x, y: y)
    }
    /// Unciv addConnectingLines: from the prerequisite's right middle to the tech's left middle - straight when level,
    /// otherwise level out to half way, a 45-degree corner of r = 6, along the column gap, another corner, level in
    private static func connector(from a: CGPoint, to b: CGPoint) -> Path {
        var path = Path()
        path.move(to: a)
        guard abs(a.y - b.y) > 0.5 else { path.addLine(to: b); return path }
        let r: CGFloat = 4, mid = a.x + (b.x - a.x) / 2, dir: CGFloat = b.y > a.y ? 1 : -1
        path.addLine(to: CGPoint(x: mid - r, y: a.y))
        path.addLine(to: CGPoint(x: mid, y: a.y + dir * r))
        path.addLine(to: CGPoint(x: mid, y: b.y - dir * r))
        path.addLine(to: CGPoint(x: mid + r, y: b.y))
        path.addLine(to: b)
        return path
    }
    var body: some View {
        let _ = UIMeasure.count("TechTreeView.body")
        let s = controller.state
        let civ = controller.selectedCiv   // the TechPickerScreen's civInfo
        let science = s.scienceForNextTurn(civ.id)   // Unciv TechManager.turnsToTech: civInfo.stats.statsForNextTurn.science
        // a mod's columns come after the base's and may repeat a number (Unciv techColumns.addAll): one place per number
        var seenColumns = Set<Int>()
        let columns = s.rs.techColumns.sorted { $0.columnNumber < $1.columnNumber }.filter { seenColumns.insert($0.columnNumber).inserted }
        let colIndex: [Int: Int] = Dictionary(columns.enumerated().map { ($0.element.columnNumber, $0.offset) }, uniquingKeysWith: { a, _ in a })
        let maxRow = max(1, s.rs.techs.values.map { $0.row }.max() ?? 1)
        let researchable = Set(s.researchableTechs(for: civ).map { $0.name })
        let colW = TechTreeView.cellW + TechTreeView.gapX
        let width = CGFloat(columns.count) * colW
        let height = CGFloat(maxRow) * (TechTreeView.cellH + TechTreeView.gapY) + TechTreeView.headerH + 8
        // Unciv erasNamesToColumns: each era's run of columns, in order
        var eras: [(era: String, first: Int, count: Int)] = []
        for (i, col) in columns.enumerated() {
            if let last = eras.last, last.era == col.era { eras[eras.count - 1].count += 1 } else { eras.append((col.era, i, 1)) }
        }
        let eraNumber: (String) -> Int = { name in s.rs.eras.firstIndex { $0.name == name } ?? 0 }
        let civEra = eraNumber(civ.eraName)
        let isResearched: (String) -> Bool = { civ.techs.contains($0) }
        let isContinual: (TechDef) -> Bool = { $0.uniques.hasUnique("Can be continually researched") }
        return ScrollViewReader { proxy in
        ScrollView([.horizontal, .vertical], showsIndicators: true) {
            ZStack(alignment: .topLeading) {
                // Unciv: the columns of the civ's current era get a tinted background (queuedTechColor darkened)
                ForEach(Array(eras.enumerated()), id: \.offset) { _, e in
                    if e.era == civ.eraName {
                        Rectangle().fill(Theme.gold.opacity(0.06))
                            .frame(width: CGFloat(e.count) * colW, height: height - TechTreeView.headerH)
                            .offset(x: CGFloat(e.first) * colW, y: TechTreeView.headerH)
                    }
                }
                Canvas { ctx, _ in
                    // Unciv: a thin grey line down from each era label's left edge
                    for e in eras {
                        var p = Path(); let x = CGFloat(e.first) * colW + 0.5
                        p.move(to: CGPoint(x: x, y: 0)); p.addLine(to: CGPoint(x: x, y: height))
                        ctx.stroke(p, with: .color(Theme.creamDim.opacity(0.6)), lineWidth: 1)
                    }
                    var front: [(Path, CGFloat)] = []
                    for t in s.rs.techs.values {
                        let tc = center(t, colIndex)
                        for p in t.prerequisites {
                            guard let pt = s.rs.techs[p] else { continue }
                            let pc = center(pt, colIndex)
                            let path = TechTreeView.connector(from: CGPoint(x: pc.x + TechTreeView.cellW / 2, y: pc.y), to: CGPoint(x: tc.x - TechTreeView.cellW / 2, y: tc.y))
                            // Unciv lineSize: 4 on the queued path where the prerequisite is still to research, else 2
                            let w: CGFloat = tempTechsToResearch.contains(t.name) && !isResearched(p) ? 3 : 1.5
                            // Unciv lineColor: researched (not continual) / prerequisite researched / queued / the rest
                            if isResearched(t.name) && !isContinual(t) { ctx.stroke(path, with: .color(Theme.gold.opacity(0.6)), lineWidth: w) }
                            else if isResearched(p) { ctx.stroke(path, with: .color(Theme.cream), lineWidth: w) }
                            else if tempTechsToResearch.contains(t.name) { front.append((path, w)) }   // drawn last, in front
                            else { ctx.stroke(path, with: .color(Theme.creamDim.opacity(0.5)), lineWidth: w) }
                        }
                    }
                    for (path, w) in front { ctx.stroke(path, with: .color(Theme.accent), lineWidth: w) }
                }
                .frame(width: width, height: height)
                // Unciv era headers: the era's name in a box spanning its columns, inside a white border; past eras
                // filled orange with a brown label, the current era in the queued colour, later ones charcoal
                ForEach(Array(eras.enumerated()), id: \.offset) { _, e in
                    let n = eraNumber(e.era)
                    // (Unciv 4X's minimal look, 20 Oct: the era's name on a faint band - gold for the current era, dim for the others)
                    Text(L(e.era).uppercased()).font(Theme.font(.xs, weight: .semibold)).tracking(1).lineLimit(1)
                        .foregroundStyle(e.era == civ.eraName ? Theme.gold : Theme.creamDim)
                        .frame(width: CGFloat(e.count) * colW - 2, height: TechTreeView.headerH - 2)
                        .background(Rectangle().fill(e.era == civ.eraName ? Theme.gold.opacity(0.12) : Color.white.opacity(n < civEra ? 0.02 : 0.04)))
                        .padding(1)
                        .offset(x: CGFloat(e.first) * colW)
                }
                ForEach(s.rs.techs.values.sorted { ($0.column, $0.row) < ($1.column, $1.row) }) { t in
                    let c = center(t, colIndex)
                    let known = isResearched(t.name)
                    let continual = isContinual(t)
                    // Unciv setButtonsInfo: researched / current (first of the queue, unless picking a free tech) /
                    // researchable / queued / the rest - in that order
                    let current = !known && tempTechsToResearch.first == t.name && !freeTechPick
                    let avail = !known && !current && researchable.contains(t.name)
                    let queued = !known && !current && !avail && tempTechsToResearch.contains(t.name)
                    let icons = ObjectDescriptions.techEnabledIcons(t, civId: civ.id, s: s).prefix(5)
                    let nodeText: Color = known || current || avail || queued ? Theme.cream : Theme.creamDim
                    let nodeFill: Color = known ? Theme.gold.opacity(0.16) : current ? Theme.accent.opacity(0.32) : avail ? Color.white.opacity(0.08) : queued ? Theme.gold.opacity(0.08) : Color.white.opacity(0.03)
                    let nodeEdge: Color = known ? Theme.gold.opacity(0.7) : current ? Theme.accent : avail ? Color.white.opacity(0.22) : queued ? Theme.goldDim.opacity(0.7) : Color.white.opacity(0.06)
                    HStack(spacing: 4) {
                        ArtIcon(name: t.name, folder: "TechIcons", fallback: "book", size: 34)
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 2) {
                                Text(verbatim: L(t.name)).font(Theme.font(.xs, weight: .semibold)).lineLimit(1).truncationMode(.tail)   // Unciv TechButton: one line, ellipsis
                                Spacer(minLength: 0)
                                // Unciv: turns to research, only `if (!isResearched || techName == Constants.futureTech)`
                                if !known || continual { InlineIcons.text("\(s.turnsToTech(civ, t.name, science: science))⏳", size: 9).font(Theme.font(.xs)).lineLimit(1) }
                            }
                            // Unciv addTechEnabledIcons: up to five icons on a rounded charcoal strip
                            HStack(spacing: 3) {
                                ForEach(Array(icons.enumerated()), id: \.offset) { _, ic in
                                    ArtIcon(name: ic.name, folder: ic.folder, fallback: "star", size: 16)
                                        .overlay { if ic.crossed { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.danger) } }
                                        // PortraitUnavailableWonderForTechTree: the portrait's outer ring in Color.RED
                                        .overlay { if ic.unavailable { Circle().stroke(Theme.danger, lineWidth: 1.5).padding(-1.5) } }
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(.leading, 5).padding(.vertical, 1)
                            .frame(height: 20)
                            .background(Capsule().fill(Color.black.opacity(0.3)))
                        }
                    }
                    .padding(.horizontal, 5)
                    .frame(width: TechTreeView.cellW, height: TechTreeView.cellH)
                    // Unciv 4X's minimal look (20 Oct): the state in a soft tint and the edge - researched gold, the current one
                    // blue, researchable light, queued dim gold, the rest faint - where Unciv fills the whole button
                    .foregroundStyle(nodeText)
                    .background(RoundedRectangle(cornerRadius: Theme.R.row).fill(nodeFill))
                    .overlay(RoundedRectangle(cornerRadius: Theme.R.row).stroke(nodeEdge, lineWidth: current ? 1.5 : 1))
                    // Unciv addOrderIndicators: the place in the queue in a ringed circle just left of the button,
                    // when more than one tech is lined up
                    .overlay(alignment: .leading) {
                        if tempTechsToResearch.count > 1, let i = tempTechsToResearch.firstIndex(of: t.name) {
                            Text("\(i + 1)").font(Theme.font(.xs, weight: .bold)).foregroundStyle(Theme.cream)
                                .frame(width: 16, height: 16).background(Circle().fill(Theme.accent))
                                .padding(1).background(Circle().fill(Theme.cream))
                                .offset(x: -18)
                        }
                    }
                    .contentShape(Rectangle())
                    // Unciv TechPickerScreen: click selects, right click (long press here) queues the path, double click confirms
                    .uncivTaps(onTap: { onSelect(t.name) }, onDoubleTap: { onConfirm() })   // onDoubleClick { tryExit() }: the first tap already selected (TechPickerScreen.kt:213-215)
                    .onLongPressGesture(minimumDuration: UserSettings.longPressSeconds) { onQueue(t.name) }   // ActivationTypes.Longpress: GameSettings.longTapDelay
                    .id(t.name)
                    // placed by alignment guides: an offset leaves the button's frame at the tree's origin and .position
                    // gives the identified view the whole tree's frame, so scrollTo centred on the origin or on the
                    // middle of the tree; the guides move the button's own frame (Unciv centerOnTechnology)
                    .alignmentGuide(.leading) { _ in -(c.x - TechTreeView.cellW / 2) }
                    .alignmentGuide(.top) { _ in -(c.y - TechTreeView.cellH / 2) }
                }
            }
            .frame(width: width, height: height, alignment: .topLeading)
        }
        // Unciv TechPickerScreen.init -> centerOnTechnology: scrollPane.scrollTo(button.x, y, width, height, centerH, centerV)
        // once the screen is laid out. The target is fixed when the picker opens; the offset is worked out from the
        // button's own rectangle and the box's size, and set again while the box settles into the room the screen gives
        // it. (proxy.scrollTo on the placed button left it half a button right and well below the middle, at the box's
        // lower edge, whatever the timing.)
        .modifier(TechTreeCentering(target: centerTarget, rect: { name in
            guard let t = s.rs.techs[name] else { return nil }
            let c = center(t, colIndex)
            return CGRect(x: c.x - TechTreeView.cellW / 2, y: c.y - TechTreeView.cellH / 2, width: TechTreeView.cellW, height: TechTreeView.cellH)
        }, content: CGSize(width: width, height: height), proxy: proxy))
        .onAppear {
            if centerTarget == nil { centerTarget = selectedTech ?? civ.currentTech ?? s.researchableTechs(for: civ).first?.name }
        }
        }
        .frame(maxHeight: min(height + 12, maxHeight))   // the room the screen leaves it, never more than the tree
        .background(RoundedRectangle(cornerRadius: Theme.R.row).fill(Theme.panelDark.opacity(0.6)))
    }
}

/// Centres the tech tree's scroll view on a button's rectangle, as libGDX ScrollPane.scrollTo(x, y, w, h, true, true):
/// the scroll offset that puts the rectangle's middle in the middle of the box, kept inside the content
private struct TechTreeCentering: ViewModifier {
    let target: String?
    let rect: (String) -> CGRect?
    let content: CGSize
    let proxy: ScrollViewProxy
    func body(content view: Content) -> some View {
        if #available(iOS 18.0, *) {
            view.modifier(TechTreeCenteringByPoint(target: target, rect: rect, content: content))
        } else {
            view
                .onGeometryChange(for: CGSize.self) { $0.size } action: { _ in if let t = target { DispatchQueue.main.async { proxy.scrollTo(t, anchor: .center) } } }
                .onChange(of: target) { _, t in if let t { DispatchQueue.main.async { proxy.scrollTo(t, anchor: .center) } } }
        }
    }
}
@available(iOS 18.0, *)
private struct TechTreeCenteringByPoint: ViewModifier {
    let target: String?
    let rect: (String) -> CGRect?
    let content: CGSize
    @State private var box: CGSize = .zero
    @State private var position = ScrollPosition(edge: .top)
    func body(content view: Content) -> some View {
        view
            .scrollPosition($position)
            .onGeometryChange(for: CGSize.self) { $0.size } action: { box = $0; apply() }
            .onChange(of: target) { _, _ in apply() }
    }
    private func apply() {
        guard let t = target, let r = rect(t), box.width > 0, box.height > 0 else { return }
        let x = min(max(0, r.midX - box.width / 2), max(0, content.width - box.width))
        let y = min(max(0, r.midY - box.height / 2), max(0, content.height - box.height))
        DispatchQueue.main.async { position.scrollTo(point: CGPoint(x: x, y: y)) }
    }
}

// MARK: - Policy tree (Unciv PolicyPickerScreen: each branch lays its policies out by row/column with prerequisite lines)

struct PolicyTreeView: View {
    @ObservedObject var controller: GameController
    let branch: PolicyBranch
    var selectedPolicy: String? = nil
    var onSelect: (String) -> Void = { _ in }
    var onConfirm: (String) -> Void = { _ in }
    /// Unciv PolicyPickerScreen.Sizes (iconSize 50, padding 20 / 10, between 10 / 20) at this screen's scale
    static let icon: CGFloat = 40, padH: CGFloat = 16, padV: CGFloat = 8, betweenH: CGFloat = 8, betweenV: CGFloat = 16
    /// the width of the branch's grid (BranchGroup's policy table)
    static func gridWidth(for branch: PolicyBranch) -> CGFloat {
        let policies = branch.regularPolicies
        return grid(max(5, policies.map { $0.column }.max() ?? 1), max(1, policies.map { $0.row }.max() ?? 1)).width
    }
    /// Unciv BranchGroup: at least five columns; the grid points spread evenly between the paddings
    private static func grid(_ maxCol: Int, _ maxRow: Int) -> (width: CGFloat, height: CGFloat, dx: CGFloat, dy: CGFloat) {
        let w = padH * 2 + icon * CGFloat(maxCol) - (icon - betweenH) * CGFloat(maxCol - 1) / 2
        let h = padV * 2 + icon * CGFloat(maxRow) + betweenV * CGFloat(maxRow - 1)
        let dx = maxCol > 1 ? (w - 2 * padH - icon) / CGFloat(maxCol - 1) : 0
        let dy = maxRow > 1 ? (h - 2 * padV - icon) / CGFloat(maxRow - 1) : 0
        return (w, h, dx, dy)
    }
    /// Unciv drawLine: from the policy's top centre up to the prerequisite's bottom centre - straight when they share a
    /// column, otherwise bent half a row gap above the policy with 45-degree corners of r = 3
    private static func connector(top: CGPoint, bottom: CGPoint) -> Path {
        var p = Path()
        p.move(to: bottom)
        guard abs(top.x - bottom.x) > 0.5 else { p.addLine(to: top); return p }
        let r: CGFloat = 3, bendY = top.y - betweenV / 2, dir: CGFloat = top.x > bottom.x ? 1 : -1
        p.addLine(to: CGPoint(x: bottom.x, y: bendY - r))
        p.addLine(to: CGPoint(x: bottom.x + dir * r, y: bendY))
        p.addLine(to: CGPoint(x: top.x - dir * r, y: bendY))
        p.addLine(to: CGPoint(x: top.x, y: bendY + r))
        p.addLine(to: top)
        return p
    }

    var body: some View {
        let s = controller.state
        let civ = controller.selectedCiv   // the PolicyPickerScreen's viewingCiv
        let canChangeState = controller.isMyTurn && !controller.player.isSpectator
        let policies = branch.regularPolicies
        let maxCol = max(5, policies.map { $0.column }.max() ?? 1), maxRow = max(1, policies.map { $0.row }.max() ?? 1)
        let g = PolicyTreeView.grid(maxCol, maxRow)
        let origin: (PolicyDef) -> CGPoint = { p in CGPoint(x: PolicyTreeView.padH + CGFloat(p.column - 1) * g.dx, y: PolicyTreeView.padV + CGFloat(p.row - 1) * g.dy) }
        let side = PolicyTreeView.icon
        // Unciv BranchGroup: the policy grid is a plain table as wide as its columns - no scrolling of its own; the
        // screen's scrollPane moves the whole set of branches
        return ZStack(alignment: .topLeading) {
            Canvas { ctx, _ in
                for p in policies {
                    let o = origin(p)
                    for r in p.requires {
                        guard let rp = policies.first(where: { $0.name == r }) else { continue }
                        let ro = origin(rp)
                        let path = PolicyTreeView.connector(top: CGPoint(x: o.x + side / 2, y: o.y), bottom: CGPoint(x: ro.x + side / 2, y: ro.y + side))
                        ctx.stroke(path, with: .color(Theme.cream), lineWidth: 2)   // Unciv: always white, 2 wide
                    }
                }
            }.frame(width: g.width, height: g.height)
            ForEach(policies) { p in
                let o = origin(p)
                let have = civ.policies.contains(p.name)
                let can = canChangeState && !have && s.canAdopt(civ, policy: p) && s.canAffordPolicy(civ)
                let selected = selectedPolicy == p.name
                // Unciv PolicyButton: the icon alone on a square; the state is the fill and the icon's tint - pickable
                // (another fill while selected), adopted (gold icon), not pickable (icon at a fifth)
                ArtIcon(name: p.name, folder: "PolicyIcons", fallback: "scroll", size: side * 0.7)
                    .colorMultiply(have ? Theme.gold : .white)
                    .opacity(have || can ? 1 : 0.2)
                    .frame(width: side, height: side)
                    // (Unciv 4X's minimal look, 20 Oct: soft tints and edges - selected gold, adopted gold edge, pickable light)
                    .background(RoundedRectangle(cornerRadius: Theme.R.row).fill(selected ? Theme.gold.opacity(0.22) : can ? Color.white.opacity(0.08) : have ? Theme.gold.opacity(0.08) : Color.white.opacity(0.03)))
                    .overlay(RoundedRectangle(cornerRadius: Theme.R.row).stroke(selected ? Theme.gold : have ? Theme.gold.opacity(0.55) : can ? Color.white.opacity(0.22) : Color.white.opacity(0.06), lineWidth: selected ? 1.5 : 1))
                    .contentShape(Rectangle())
                    // Unciv getPolicyButton: click selects, double click adopts a pickable policy
                    .uncivTaps(onTap: { onSelect(p.name) }, onDoubleTap: { if can { onConfirm(p.name) } else { onSelect(p.name) } })
                    .offset(x: o.x, y: o.y)
            }
        }.frame(width: g.width, height: g.height, alignment: .topLeading)
    }
}

// MARK: - Promotion tree (Unciv PromotionPickerScreen / PromotionTree: columns by prerequisite depth)

struct PromotionTreeView: View {
    @ObservedObject var controller: GameController
    let unit: Unit
    var saveUnitPromotion: Bool = false
    @State private var selected: String? = nil   // Unciv PromotionPickerScreen.selectedPromotion
    /// Unciv Promotion.getBaseNameAndLevel: the name without brackets and without its roman numeral.
    static func baseName(_ name: String) -> String {
        let plain = name.replacingOccurrences(of: "[", with: "").replacingOccurrences(of: "]", with: "")
        for (suffix, level) in [(" III", 3), (" II", 2), (" I", 1)] where plain.hasSuffix(suffix) {
            return String(plain.dropLast(level + 1))
        }
        return plain
    }
    static let cellW: CGFloat = 116, cellH: CGFloat = 38, gapX: CGFloat = 18, gapY: CGFloat = 9

    private func depth(_ p: PromotionDef, _ all: [String: PromotionDef], _ memo: inout [String: Int]) -> Int {
        if let d = memo[p.name] { return d }
        let d = p.prerequisites.compactMap { all[$0] }.map { depth($0, all, &memo) + 1 }.max() ?? 0
        memo[p.name] = d
        return d
    }

    /// Unciv Promotion.getBaseNameAndLevel: "Drill II" -> ("Drill", 2).
    static func baseNameAndLevel(_ name: String) -> (base: String, level: Int) {
        let n = name.replacingOccurrences(of: "[", with: "").replacingOccurrences(of: "]", with: "")
        let level = n.hasSuffix(" I") ? 1 : n.hasSuffix(" II") ? 2 : n.hasSuffix(" III") ? 3 : 0
        return (String(n.dropLast(level == 0 ? 0 : level + 1)), level)
    }

    /// Unciv PromotionTree.update (json row/column order, parent/child links, level groups) and PromotionPickerScreen.fillTable
    /// (each root tree starts on a fresh row; children go one column right, down a row when the cells are taken).
    static func layout(_ list: [PromotionDef]) -> [String: (row: Int, col: Int)] {
        func key(_ p: PromotionDef) -> Int { p.row < 0 ? Int.max : p.row == 0 ? Int.min / 2 + p.column : p.column }
        let sorted = list.sorted { a, b in
            if key(a) != key(b) { return key(a) < key(b) }
            if a.row != b.row { return a.row < b.row }
            return LocaleCode.compare(L(a.name), L(b.name)) == .orderedAscending
        }
        struct Node { var parents: [String] = []; var children: [String] = []; var levels = 1; let base: String; let level: Int }
        var nodes: [String: Node] = [:]
        for p in sorted { let b = baseNameAndLevel(p.name); nodes[p.name] = Node(base: b.base, level: b.level) }
        for p in sorted {
            for pre in p.prerequisites where nodes[pre] != nil && pre != p.name {
                nodes[p.name]!.parents.append(pre)
                if !nodes[pre]!.children.contains(p.name) { nodes[pre]!.children.append(p.name) }
                if nodes[p.name]!.level > 0 && nodes[p.name]!.base == nodes[pre]!.base { nodes[pre]!.levels += 1 }
            }
        }
        var occupied: [Int: Set<Int>] = [:]
        var placed: Set<String> = []
        var cells: [String: (row: Int, col: Int)] = [:]
        func isTherePlace(_ row: Int, _ col: Int, _ levels: Int) -> Bool { (0..<levels).allSatisfy { !(occupied[row]?.contains(col + $0) ?? false) } }
        func place(_ col: Int, _ row: Int, _ name: String) -> Int {
            guard let node = nodes[name], row <= nodes.count * 2 else { return row }
            if !placed.contains(name) {
                if isTherePlace(row, col, node.levels) { occupied[row, default: []].insert(col); placed.insert(name); cells[name] = (row, col) }
                else { return place(col, row + 1, name) }
            }
            let open = node.children.filter { !placed.contains($0) }
            let kids = open.filter { nodes[$0]?.base == node.base } + open.filter { nodes[$0]?.base != node.base }   // stable sortedBy { baseName != node.baseName }
            var maxRow: Int? = nil
            for k in kids { let r = place(col + 1, row, k); maxRow = max(maxRow ?? r, r) }
            return maxRow ?? row
        }
        var row = 0
        for p in sorted where nodes[p.name]!.parents.isEmpty { row = place(0, row, p.name); row += 1 }
        return cells
    }

    var body: some View {
        let s = controller.state
        // Unciv PromotionTree: promotions for the unit type plus any already adopted ones (e.g. kept across an upgrade).
        let typed = s.rs.promotions(forUnitType: unit.def.unitType)
        let typedNames = Set(typed.map { $0.name })
        let list = typed + unit.promotions.filter { !typedNames.contains($0) }.sorted().compactMap { s.rs.promotions[$0] }
        // Unciv PromotionTree ordering + PromotionPickerScreen.fillTable placement.
        let cells = PromotionTreeView.layout(list)
        var pos: [String: CGPoint] = [:]
        for (name, c) in cells { pos[name] = CGPoint(x: CGFloat(c.col) * (PromotionTreeView.cellW + PromotionTreeView.gapX) + PromotionTreeView.cellW / 2, y: CGFloat(c.row) * (PromotionTreeView.cellH + PromotionTreeView.gapY) + PromotionTreeView.cellH / 2) }
        let positions = pos
        let maxCol = cells.values.map { $0.col }.max() ?? 0, maxRow = cells.values.map { $0.row }.max() ?? 0
        let width = CGFloat(maxCol + 1) * (PromotionTreeView.cellW + PromotionTreeView.gapX), height = CGFloat(maxRow + 1) * (PromotionTreeView.cellH + PromotionTreeView.gapY)
        let available = Set(s.availablePromotions(for: unit).map { $0.name })
        // Unciv PromotionPickerScreen.canPromoteNow: state may change, canBePromoted, movement left, no attack this turn
        let canPromoteNow = controller.isMyTurn && !s.player.isSpectator && !available.isEmpty && unit.hasMovement && unit.attacksThisTurn == 0
        // On a landscape phone the description and the pick button stand beside the tree (Unciv's bottom bar), which then
        // has the screen's height; under it they had been pushed below the fold
        let compact = Theme.screenShortSide < 600
        let layout = compact ? AnyLayout(HStackLayout(alignment: .top, spacing: 10)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
        return layout {
        // (Unciv 4X's minimal look, 20 Oct: the tree centred in the room it has while it is smaller than that room,
        // scrolling from its top left when it is larger)
        GeometryReader { room in
        ScrollView([.horizontal, .vertical], showsIndicators: false) {
            ZStack(alignment: .topLeading) {
                Canvas { ctx, _ in
                    for p in list {
                        guard let to = positions[p.name] else { continue }
                        for r in p.prerequisites { guard let from = positions[r] else { continue }
                            let path0 = selected.flatMap { s.promotionPath(to: $0, for: unit)?.path } ?? []
                            let nodeInPath = path0.contains(p.name)
                            let selectionPath = nodeInPath && (unit.promotions.contains(r) || path0.contains(r))
                            let sameFamily = PromotionTreeView.baseName(p.name) == PromotionTreeView.baseName(r)
                            guard selectionPath || nodeInPath || sameFamily else { continue }   // Unciv otherLines is CLEAR
                            var path = Path(); path.move(to: CGPoint(x: from.x + PromotionTreeView.cellW / 2, y: from.y)); path.addLine(to: CGPoint(x: to.x - PromotionTreeView.cellW / 2, y: to.y))
                            let color: Color = selectionPath ? Theme.gold : nodeInPath ? Theme.cream : Theme.creamDim.opacity(0.5)
                            ctx.stroke(path, with: .color(color), lineWidth: selectionPath ? 3 : nodeInPath ? 2 : 1)
                        }
                    }
                }.frame(width: width, height: height)
                ForEach(list) { p in
                    let c = positions[p.name] ?? .zero
                    let have = unit.promotions.contains(p.name)
                    // Unciv getButton isPickable: `canPromoteNow && (!node.pathIsAmbiguous || node.distanceToAdopted == 1) &&
                    // tree.canBuyUpTo(node.promotion)` - a farther node whose path is clear and paid for too (PromotionPickerScreen.kt:225-227)
                    let can = canPromoteNow && !have && (s.promotionPath(to: p.name, for: unit).map { s.canPickPromotionPath($0, for: unit) } ?? false)
                    Group {
                        HStack(spacing: 4) {
                            ArtIcon(name: p.name, folder: "PromotionIcons", fallback: "star", size: 18)
                            Text(verbatim: L(p.name)).font(Theme.font(.xs, weight: .semibold)).lineLimit(2).minimumScaleFactor(0.7)
                        }
                        .padding(.horizontal, 4).frame(width: PromotionTreeView.cellW, height: PromotionTreeView.cellH)
                        // (Unciv 4X's minimal look, 20 Oct: adopted a soft gold, pickable a gold edge, the rest faint)
                        .foregroundStyle(have || can ? Theme.cream : Theme.creamDim)
                        .background(RoundedRectangle(cornerRadius: Theme.R.row).fill(have ? Theme.gold.opacity(0.18) : can ? Color.white.opacity(0.08) : Color.white.opacity(0.03)))
                        .overlay(RoundedRectangle(cornerRadius: Theme.R.row).stroke(have ? Theme.gold.opacity(0.7) : can ? Theme.gold : Color.white.opacity(0.08), lineWidth: 1))
                    }
                    .contentShape(Rectangle())
                    // Unciv getButton: click selects (adopted ones too), double click accepts a pickable promotion
                    .uncivTaps(onTap: { selected = p.name }, onDoubleTap: { if canPromoteNow, let i = s.promotionPath(to: p.name, for: unit), s.canPickPromotionPath(i, for: unit) { controller.promotePath(p.name, saveDefault: saveUnitPromotion); selected = nil } else { selected = p.name } })
                    .overlay(RoundedRectangle(cornerRadius: Theme.R.row).stroke(selected == p.name ? Theme.cream : Color.clear, lineWidth: 1.5).frame(width: PromotionTreeView.cellW, height: PromotionTreeView.cellH).offset(x: c.x - PromotionTreeView.cellW / 2, y: c.y - PromotionTreeView.cellH / 2), alignment: .topLeading)
                    .offset(x: c.x - PromotionTreeView.cellW / 2, y: c.y - PromotionTreeView.cellH / 2)
                }
            }.frame(width: width, height: height, alignment: .topLeading)
            .padding(6)
            .frame(minWidth: room.size.width, minHeight: room.size.height)
        }
        }
        .frame(maxWidth: .infinity)
        .frame(height: min(height + 22, compact ? max(150, Theme.windowSize.height - 175) : 300))
        VStack(alignment: .leading, spacing: 4) {
        // Unciv PromotionPickerScreen.updateDescriptionLabel: the unit's display name until a promotion is selected -
        // MapUnit.displayName, the religion in brackets after it as on the unit table
        let displayName = (unit.customName.map { "\($0) (\(LI(unit.name)))" } ?? LI(unit.name)) + (unit.religion.map { " (\(L(s.religionDisplayName($0))))" } ?? "")
        if let sel = selected {
            let info = s.promotionPath(to: sel, for: unit)
            let pickable = canPromoteNow && (info.map { s.canPickPromotionPath($0, for: unit) } ?? false)
            let listNames = Set(list.map(\.name))
            // Unciv PromotionPickerScreen: the description opens the promotion in the Civilopedia (pushScreen, :386-390)
            Button {
                let unitId = controller.promotionUnitId
                controller.openCivilopediaOverPicker("Promotion/\(sel)", close: { controller.showPromotions = false }) { [weak controller] in
                    controller?.promotionUnitId = unitId; controller?.pickerSelectionRestore = sel; controller?.showPromotions = true
                }
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    InlineIcons.text(displayName + {
                        guard let i = info, !unit.promotions.contains(sel) else { return "" }
                        if i.ambiguous && i.distance > 1 && s.canBuyPromotionPath(i, for: unit) { return " - " + L("Path to [\(sel)] is ambiguous") }
                        return pickable ? ": " + i.path.map { LI($0) }.joined(separator: " → ") : ""
                    }(), size: 11).font(Theme.small.bold()).foregroundStyle(Theme.cream)
                    // Unciv Promotion.getDescription: the uniques, then "Requires: A OR B" over the unit type's promotions
                    if let promo = s.rs.promotions[sel] { InlineIcons.text(FontRulesetIcons.showing { ObjectDescriptions.promotionDescription(promo, promotionsForUnitType: listNames) }, size: 10).font(Theme.small).foregroundStyle(Theme.creamDim).fixedSize(horizontal: false, vertical: true) }
                }.multilineTextAlignment(.leading)
            }.buttonStyle(.uncivPlain)
        } else {
            InlineIcons.text(displayName, size: 11).font(Theme.small.bold())
        }
        // Unciv rightSideButton: "Pick promotion", disabled, while the unit may be promoted now; the selected promotion's name once one is tapped
        if canPromoteNow {
            let pickable = selected.flatMap { s.promotionPath(to: $0, for: unit) }.map { s.canPickPromotionPath($0, for: unit) } ?? false
            Button { if let sel = selected { controller.promotePath(sel, saveDefault: saveUnitPromotion); selected = nil } } label: { InlineIcons.text(selected.map { LI($0) } ?? L("Pick promotion"), size: 13) }.buttonStyle(ThemedButtonStyle(filled: true, compact: true)).disabled(!pickable)
        }
        }
        .frame(width: compact ? 230 : nil, alignment: .leading)
        .padding(10).glassCard(radius: 12, opacity: 0.4)
        }
        .onAppear { if let r = controller.pickerSelectionRestore { controller.pickerSelectionRestore = nil; selected = r } }
    }
}

// MARK: - Improvement picker (Unciv ImprovementPickerScreen: improvements for the tile with yields and turns)

struct ImprovementPickerSheet: View {
    /// Unciv PickerScreen: the row you tapped, described below and committed with the bottom button.
    @State private var pickerSelection: String? = nil
    @ObservedObject var controller: GameController
    /// Unciv ImprovementPickerScreen.getProblemReport: "Research [tech] first", "Remove [feature] first",
    /// "Have this tile close to your borders", "Have this tile inside your empire", "Acquire more [resource]".
    /// Road, Railroad and the "Remove X" actions are reported like any other improvement (Unciv: "Research [The Wheel]
    /// first" on every first worker), and the player's own nation's unique improvement too - Unciv's WrongCiv is raised
    /// only for another civ's (ImprovementFunctions: `!civInfo.matchesFilter(uniqueTo)`).
    static func problemReports(_ tile: Tile, buildable: [ImprovementDef], civ: Civilization, unit: Unit, s: GameState, adjacentToBorders: Bool) -> [(String, [String])] {
        var out: [(String, [String])] = []
        let shown = Set(buildable.map { $0.name })
        let eraNow = s.rs.eraIndex(civ.eraName)
        let freshWater = s.hasFreshWater(tile)
        guard tile.isLand, !tile.isCityCenter, !tile.isMountain, tile.naturalWonder == nil else { return out }
        for imp in s.rs.improvements.values.sorted(by: { $0.name < $1.name }) where imp.isWorkerBuildable && !imp.isGreatImprovement && !shown.contains(imp.name) && imp.name != "Repair" {
            if imp.name == tile.improvement && !tile.pillaged { continue }
            // Unciv ImprovementPickerScreen.init: `if (!unit.canBuildImprovement(improvement)) continue`
            if !s.unitCanBuildImprovement(unit, imp.name, tile) { continue }
            // Unciv ProblemReport.proposedSolutions is a mutableSetOf: lines stay in the order they are proposed and a
            // repeated one is dropped (a Mine on a forested hill needs Mining once, not twice).
            var solutions: [String] = []
            func propose(_ line: String) { if !solutions.contains(line) { solutions.append(line) } }
            // Unciv ImprovementPickerScreen: maxImprovementTechErasForward < 0 → no limit, otherwise techs beyond the current era are not proposed.
            let maxEra = s.rs.constants.maxImprovementTechErasForward < 0 ? Int.max : eraNow
            var techsKnown = civ.techs
            let missingTech = imp.techRequired.flatMap { civ.techs.contains($0) ? nil : $0 }
            if let tech = missingTech { techsKnown.insert(tech) }
            // Would it be buildable with the tech, or after clearing the feature?
            var probe = tile
            var removedFeature: String? = nil
            let buildableWithTech = probe.buildableImprovements(knownTechs: techsKnown, nation: civ.nation, freshWater: freshWater).contains { $0.name == imp.name }
            if !buildableWithTech {
                guard let feature = tile.features.last(where: { s.rs.improvements["Remove \($0)"] != nil }) else { continue }
                probe.features.removeAll { $0 == feature }
                guard probe.buildableImprovements(knownTechs: techsKnown, nation: civ.nation, freshWater: freshWater).contains(where: { $0.name == imp.name }) else { continue }
                removedFeature = feature
            }
            // Unciv getProblemReport, in its order: with suggestRemoval, the removal's own report first (its tech when not
            // researched and not too many eras ahead, its borders) and then "Remove [F] first"; then MissingTech, whose tech
            // too many eras ahead drops the whole row; then the borders; then the resources to acquire.
            if let feature = removedFeature, let removal = s.rs.improvements["Remove \(feature)"] {
                // `getProblemReport(tile, null, removalImprovement)`: null - nothing of it added - when its tech is too many eras ahead
                var removalReport: [String]? = []
                if let removeTech = removal.techRequired, !civ.techs.contains(removeTech), let era = s.rs.techs[removeTech]?.era {
                    if s.rs.eraIndex(era) <= maxEra { removalReport?.append("Research [\(removeTech)] first") } else { removalReport = nil }
                }
                if removalReport != nil && tile.ownerCivId != civ.id && !removal.uniques.hasUnique("Can be built outside your borders", in: s, .init(civId: civ.id, unit: unit, tile: tile)) { removalReport?.append("Have this tile inside your empire") }
                for line in removalReport ?? [] { propose(line) }
                propose("Remove [\(feature)] first")
            }
            if let tech = missingTech {
                guard let era = s.rs.techs[tech]?.era, s.rs.eraIndex(era) <= maxEra else { continue }
                propose("Research [\(tech)] first")
            }
            if tile.ownerCivId != civ.id && !imp.uniques.hasUnique("Can be built outside your borders", in: s, .init(civId: civ.id, unit: unit, tile: tile)) {
                if imp.uniques.hasUnique("Can be built just outside your borders", in: s, .init(civId: civ.id, unit: unit, tile: tile)) && !adjacentToBorders { propose("Have this tile close to your borders") }
                else if !imp.uniques.hasUnique("Can be built just outside your borders", in: s, .init(civId: civ.id, unit: unit, tile: tile)) { propose("Have this tile inside your empire") }
            }
            for u in imp.uniqueObjects where u.pattern == "Consumes [] []" && (s.resourceCounts(civ.id)[u.param(1)] ?? 0) < u.int(0) { propose("Acquire more [\(u.param(1))]") }
            if solutions.isEmpty { continue }
            out.append((imp.name, solutions))
        }
        return out
    }
    /// Unciv ImprovementPickerScreen.addImprovementRow: a shared shortcut key goes to the buildable improvement with the most advanced tech column
    /// (ties: alphabetically earlier name); the others lose it.
    static func shortcutKey(for imp: ImprovementDef, among buildable: [ImprovementDef], rs: Ruleset) -> Character? {
        guard let key = imp.shortcutKey?.first else { return nil }
        func column(_ i: ImprovementDef) -> Int { i.techRequired.flatMap { rs.techs[$0]?.column } ?? -1 }
        let level = column(imp)
        let superseded = buildable.contains { other in
            other.name != imp.name && other.shortcutKey?.first == key && (column(other) > level || (column(other) == level && other.name < imp.name))
        }
        return superseded ? nil : key
    }
    /// Unciv ImprovementPickerScreen.addImprovementRow builds every row alike, a problem row too: the stat change
    /// (getStatDiffForImprovement, upkeep folded in as negative gold), " - N⏳" when N > 0 (the tile's own remaining turns
    /// while this improvement is in progress there - keyed on the TILE, not on the unit's order - else getTurnsToBuild),
    /// "Not in city work range", "Provides [R]" and "Replaces [I]".
    /// Unciv addImprovementRow's labelText: `improvement.name.tr(true)`, then " - $turnsToBuild${Fonts.turn}" when above 0 - the
    /// tile's turnsToImprovement while this improvement is in progress there, else getTurnsToBuild (ImprovementPickerScreen.kt:159-164)
    static func rowTitle(_ imp: ImprovementDef, tile: Tile, unit u: Unit, s: GameState) -> String {
        let turns = tile.improvementInProgress == imp.name ? tile.improvementTurnsLeft : s.improvementBuildTurns(imp.name, unit: u)
        return L(imp.name) + (turns > 0 ? " - \(turns)⏳" : "")
    }
    static func rowDetail(_ imp: ImprovementDef, tile: Tile, unit u: Unit, civ: Civilization, s: GameState, inWorkRange: Bool) -> String {
        // getStatDiffForImprovement: the stats of a clone after `setImprovement(name)` - so "Remove Forest" takes the
        // Lumber mill that needs the forest along, and "Remove Road" takes the road
        var change = s.statDiffForImprovement(tile, imp.name, civId: civ.id)
        change.gold -= s.improvementMaintenance(imp.name, on: tile, civId: civ.id)
        var lines = [change.delta]   // (the turns are in the row's label, rowTitle)
        // Unciv: warn when the tile is owned but no own city can ever work it - and only when the improvement
        // would raise some stat: `stats.max() > 0f` over the change (upkeep in), all seven stats, happiness too.
        let changeMax = max(change.production, change.food, change.gold, change.science, change.culture, change.happiness, change.faith)
        if tile.ownerCivId != nil && imp.name != "Road" && imp.name != "Railroad" && !imp.name.hasPrefix("Remove ") && !inWorkRange && changeMax > 0 { lines.append(L("Not in city work range")) }
        if let r = s.rs.resources.values.first(where: { r in tile.resource == r.name && (r.improvedBy.contains(imp.name) || r.improvement == imp.name) && s.canSeeResource(r.name, civId: civ.id) }) { lines.append(L("Provides [\(r.name)]")) }
        if let old = tile.improvement, imp.name != "Road" && imp.name != "Railroad" && !imp.name.hasPrefix("Remove ") && imp.name != "Cancel improvement order" { lines.append(L("Replaces [\(old)]")) }
        return lines.filter { !$0.isEmpty }.joined(separator: "\n")
    }
    private func cancelOrder() { controller.cancelImprovementOrder(); controller.showImprovementPicker = false }
    /// Unciv addImprovementRow for an improvement the unit can build here: a tap selects it, a double tap builds it
    /// (`onDoubleClick { accept(improvement) }`), "Pick now!" builds it at once
    @ViewBuilder private func buildableRow(_ imp: ImprovementDef, tile: Tile, unit u: Unit, civ: Civilization, s: GameState, buildable: [ImprovementDef], inWorkRange: Bool, marked: Bool) -> some View {
        // Unciv getExplanationActor: "Current construction" whenever this improvement is in progress on the TILE, whatever
        // the selected unit's order.
        let building = tile.improvementInProgress == imp.name
        let pick = { controller.order(.build(imp.name)); controller.improvementPicked() }
        ThemedRow(title: ImprovementPickerSheet.rowTitle(imp, tile: tile, unit: u, s: s), detail: ImprovementPickerSheet.rowDetail(imp, tile: tile, unit: u, civ: civ, s: s, inWorkRange: inWorkRange), selected: building || pickerSelection == imp.name,
                  onDoubleTap: { if !marked && controller.isMyTurn { pick() } }, action: { pickerSelection = imp.name }) {
            ArtIcon(name: imp.name, folder: "ImprovementIcons", fallback: "hammer.fill", size: 26)
        } trailing: { if building { Text(L("Current construction")).font(Theme.small).foregroundStyle(Theme.creamDim) } else if !marked { Button(L("Pick now!")) { pick() }.buttonStyle(ThemedButtonStyle(compact: true)).modifier(ImprovementShortcut(key: ImprovementPickerSheet.shortcutKey(for: imp, among: buildable, rs: s.rs), action: pick)).disabled(marked) } }   // Unciv ImprovementPickerScreen
    }
    /// The Civilopedia link of a proposed solution: Research [tech] first → the tech, Remove [terrain] first → the removal
    /// improvement (removalImprovement.makeLink()), Acquire more [resource] → the resource when the ruleset has it
    static func solutionLink(_ sol: String, s: GameState) -> String? {
        func inner(_ prefix: String, _ suffix: String) -> String? {
            guard sol.hasPrefix(prefix), sol.hasSuffix(suffix) else { return nil }
            return String(sol.dropFirst(prefix.count).dropLast(suffix.count))
        }
        if let tech = inner("Research [", "] first") { return "Technology/\(tech)" }
        if let terrain = inner("Remove [", "] first") { return s.rs.improvements["Remove " + terrain] != nil ? "Improvement/Remove \(terrain)" : nil }
        if let res = inner("Acquire more [", "]") { return s.rs.resources[res] != nil ? "Resource/\(res)" : nil }
        return nil
    }
    /// Unciv getProblemReport: an improvement that could be built once a problem is solved, with the proposed solutions.
    /// Each row carries what every row does (turns, stat change, Provides/Replaces, work range) and then its solutions; a
    /// tap shows the improvement's description (Unciv: the disabled button's own ClickListener → setDescription(improvement,
    /// LIGHT_GRAY)) - the "Pick improvement" button stays disabled for it.
    @ViewBuilder private func problemRow(_ name: String, solutions: [String], tile: Tile, unit u: Unit, civ: Civilization, s: GameState, inWorkRange: Bool) -> some View {
        let rowInfo = s.rs.improvements[name].map { ImprovementPickerSheet.rowDetail($0, tile: tile, unit: u, civ: civ, s: s, inWorkRange: inWorkRange) } ?? ""
        ThemedRow(title: s.rs.improvements[name].map { ImprovementPickerSheet.rowTitle($0, tile: tile, unit: u, s: s) } ?? L(name), detail: rowInfo, selected: pickerSelection == name, action: { pickerSelection = name }) {
            ArtIcon(name: name, folder: "ImprovementIcons", fallback: "hammer.fill", size: 26).opacity(0.5)
        } trailing: {
            // Unciv: each proposed solution a label, `if (!link.isNullOrEmpty()) label.onClick { openCivilopedia(link) }` - the
            // tech, the removal improvement or the resource (ImprovementPickerScreen.kt:376-381)
            VStack(alignment: .trailing, spacing: 3) {
                ForEach(solutions, id: \.self) { sol in
                    if let link = Self.solutionLink(sol, s: s) {
                        Text(L(sol)).font(Theme.small).foregroundStyle(Theme.cream).multilineTextAlignment(.trailing)
                            .contentShape(Rectangle()).onTapGesture { openCivilopedia(link) }
                    } else { Text(L(sol)).font(Theme.small).foregroundStyle(Theme.cream).multilineTextAlignment(.trailing) }
                }
                // Unciv ProblemReport.isQueueable: the only problem is a removal → "Pick now!" removes first, then builds
                if solutions.count == 1, solutions[0].hasPrefix("Remove ["), solutions[0].hasSuffix("] first"), s.unitCanBuildImprovement(u, "Remove " + String(solutions[0].dropFirst(8).dropLast(7)), tile) {
                    Button(L("Pick now!")) { controller.orderQueued("Remove " + String(solutions[0].dropFirst(8).dropLast(7)), then: name); controller.improvementPicked() }.buttonStyle(ThemedButtonStyle(compact: true))
                }
            }
        }
    }
    /// The screen pushed over the picker (openCivilopediaOverPicker / openCityScreenOverPicker) and the picker shown again,
    /// on the same unit and with the same row selected, when it closes
    private func reopen() -> () -> Void {
        let sel = pickerSelection, unitId = controller.selectedUnitId
        return { [weak controller] in
            guard let controller else { return }
            controller.selectedUnitId = unitId; controller.pickerSelectionRestore = sel; controller.showImprovementPicker = true
        }
    }
    private func openCivilopedia(_ link: String) {
        controller.openCivilopediaOverPicker(link, close: { controller.showImprovementPicker = false }, reopen: reopen())
    }
    @ViewBuilder private func ownerRow(_ tile: Tile, civ: Civilization, s: GameState) -> some View {
        if let owner = tile.ownerCivId.flatMap({ s.civ($0) }) {
            let city = s.cities.first { $0.tiles.contains(tile.coord) }
            if owner.id == civ.id {
                HStack(spacing: 20) {
                    InlineIcons.text(LI("Tile owned by [\(owner.nation)] (You)"), size: 14).font(Theme.caption.bold()).foregroundStyle(Theme.gold)
                        .onTapGesture { openCivilopedia("Nation/\(owner.nation)") }
                    if let city {
                        Button(city.name) {
                            controller.openCityScreenOverPicker(city.id, tile: tile.coord, close: { controller.showImprovementPicker = false }, reopen: reopen())
                        }.buttonStyle(ThemedButtonStyle(compact: true))
                    }
                }
            } else {
                InlineIcons.text(LI("Tile owned by [\(owner.nation)] - [\(city?.name ?? "?")]"), size: 14).font(Theme.caption.bold()).foregroundStyle(Theme.gold)
                    .onTapGesture { openCivilopedia("Nation/\(owner.nation)") }
            }
        } else {
            Text(L("Unowned tile")).font(Theme.caption.bold()).foregroundStyle(Theme.gold)
        }
    }
    var body: some View {
        let s = controller.state
        let civ = s.player
        ThemedSheet(L("Pick improvement"), subtitle: nil, onClose: { controller.showImprovementPicker = false }) {
            if let u = controller.selectedUnit, let tile = s.map[u.coord] {
                // Unciv ImprovementPickerScreen's ownerTable: "Unowned tile"; on our tile the label and a button with the city's
                // name that pushes its CityScreen with this tile selected; on another's the label with the city's name - each
                // label opening the owner's nation in the Civilopedia (ImprovementPickerScreen.kt:104-123)
                ownerRow(tile, civ: civ, s: s)
                // (ImprovementPickerScreen has no terrain / resource / yield line: the owner table, then the rows)
                let buildable = tile.buildableImprovements(knownTechs: civ.techs, nation: civ.nation, freshWater: s.hasFreshWater(tile))
                let adjacentToBorders = tile.ownerCivId == nil && s.map.neighbors(of: tile.coord).contains { s.map[$0]?.ownerCivId == civ.id }
                // Unciv ImprovementPickerScreen.tileMarkedForCreatesOneImprovement: a tile a construction has claimed takes no worker orders.
                let markedForCreatesOneImprovement = s.isMarkedForCreatesOneImprovement(tile.coord)
                // Unciv ImprovementPickerScreen.tileMarkedForCreatesOneImprovement: a tile a construction has claimed takes no worker orders.
                let allowedHere = buildable.filter { s.unitCanBuildImprovement(u, $0.name, tile) }.filter { tile.ownerCivId == civ.id || $0.uniques.hasUnique("Can be built outside your borders", in: s, .init(civId: civ.id, unit: u, tile: tile)) || ($0.uniques.hasUnique("Can be built just outside your borders", in: s, .init(civId: civ.id, unit: u, tile: tile)) && adjacentToBorders) }
                let inWorkRange = s.map.tilesWithin(tile.coord, radius: s.rs.constants.cityWorkRange).contains { s.city(at: $0)?.civId == civ.id }
                let problems = ImprovementPickerSheet.problemReports(tile, buildable: allowedHere, civ: civ, unit: u, s: s, adjacentToBorders: adjacentToBorders)
                let showCancel = tile.improvementInProgress != nil && s.rs.improvements["Cancel improvement order"] != nil
                // Unciv ImprovementPickerScreen.init: one loop over ruleset.tileImprovements (TileImprovements.json order), each
                // improvement becoming a buildable row, a row with its problem report, or the Cancel row - mixed in that order
                let rowNames = s.rs.improvementOrder.filter { n in
                    allowedHere.contains { $0.name == n } || problems.contains { $0.0 == n } || (n == "Cancel improvement order" && showCancel)
                }
                Panel(padding: 6) {
                    VStack(spacing: 0) {
                        ForEach(rowNames, id: \.self) { name in
                            if let imp = allowedHere.first(where: { $0.name == name }) {
                                buildableRow(imp, tile: tile, unit: u, civ: civ, s: s, buildable: buildable, inWorkRange: inWorkRange, marked: markedForCreatesOneImprovement)
                            } else if name == "Cancel improvement order" {
                                // Unciv: the Cancel row's tap only selects it (the description and the right button say "Cancel
                                // improvement order"); "Pick now!", a double tap or the right button cancels
                                ThemedRow(title: L(name), detail: "", selected: pickerSelection == name, onDoubleTap: { cancelOrder() }, action: { pickerSelection = name }) {
                                    ArtIcon(name: name, folder: "ImprovementIcons", fallback: "xmark.circle", size: 26)
                                } trailing: { Button(L("Pick now!")) { cancelOrder() }.buttonStyle(ThemedButtonStyle(compact: true)) }
                            } else if let report = problems.first(where: { $0.0 == name }) {
                                problemRow(name, solutions: report.1, tile: tile, unit: u, civ: civ, s: s, inWorkRange: inWorkRange)
                            }
                        }
                        // Unciv PickerScreen.rightSideButton: the selected improvement is committed here.
                        if let sel = pickerSelection, let def = s.rs.improvements[sel] {
                            Divider2()
                            VStack(alignment: .leading, spacing: 3) {
                                // Unciv ImprovementPickerScreen.setDescription: improvement.getDescription(ruleset) alone, no name
                                // line (the name is the right button's, `pick(improvement.name.tr())`); the description
                                // opens the selected improvement in the Civilopedia (descriptionLabel.onActivation, :86-90)
                                InlineIcons.text(FontRulesetIcons.showing { ObjectDescriptions.improvementDescription(def, rs: s.rs) }, size: 10).font(Theme.small).foregroundStyle(Theme.creamDim).fixedSize(horizontal: false, vertical: true)
                                    .contentShape(Rectangle())
                                    .onTapGesture { openCivilopedia("Improvement/\(sel)") }
                                if sel == "Cancel improvement order" {
                                    Button(L("Cancel improvement order")) { cancelOrder() }.buttonStyle(ThemedButtonStyle(filled: true, compact: true)).disabled(!controller.isMyTurn)
                                } else {
                                    // PickerScreen.pick(improvement.name.tr()): the button reads the improvement's name alone (ImprovementPickerScreen.kt:204-207)
                                    Button {
                                        controller.order(.build(sel)); controller.improvementPicked()
                                    } label: { InlineIcons.text(LI(sel), size: 13) }.buttonStyle(ThemedButtonStyle(filled: true, compact: true))
                                        .disabled(markedForCreatesOneImprovement || !controller.isMyTurn || !allowedHere.contains { $0.name == sel })
                                }
                            }
                        } else {
                            // Unciv init: `rightSideButton.setText("Pick improvement".tr())`, disabled until a row is picked (:80-84)
                            Divider2()
                            Button(L("Pick improvement")) {}.buttonStyle(ThemedButtonStyle(filled: true, compact: true)).disabled(true)
                        }
                    }
                }
            }   // PromotionPickerScreen is always opened for a unit
        }
        .onAppear { if let r = controller.pickerSelectionRestore { controller.pickerSelectionRestore = nil; pickerSelection = r } }
    }
}

// MARK: - Rename popups (Unciv CityRenamePopup / UnitRenamePopup)

/// Unciv AskTextPopup: the prompt, a field of at most 32 characters without []{}"\\<>, Close and OK - OK checks
/// `validate` and shows "Invalid input! Please enter a different string." in red instead of closing when it fails
struct RenamePopup: View {
    /// AskTextPopup's `icon`, an 80-wide disc beside the prompt: the default OtherIcons/Pencil in CHARCOAL on a white circle
    /// (CityRenamePopup), UnitRenamePopup's getUnitIcon(baseUnit).surroundWithCircle(80f), the religion naming's
    /// getReligionPortrait(religionName, 80f) - ours drawn with our own art
    enum Icon { case pencil, unit(String), religion(String) }
    let title: String
    var icon: Icon = .pencil
    let initial: String
    var allowEmpty: Bool = false
    var validate: ((String) -> Bool)? = nil
    let onDone: (String?) -> Void
    @State private var text = ""
    @State private var showError = false
    private static let illegalChars = Set("[]{}\"\\<>")
    var body: some View {
        ThemedDialog(title: nil, onDismiss: { onDone(nil) }) {
            // AskTextPopup (AskTextPopup.kt:38-41): `wrapper.add(icon).padRight(10f); wrapper.add(label.toLabel())` - the icon
            // and the prompt on the body's first row (no heading of the popup's own), Theme.stage
            HStack(spacing: Theme.stage(10)) {
                iconView.frame(width: Theme.stage(80), height: Theme.stage(80))
                Text(title).font(Theme.body).foregroundStyle(Theme.cream).fixedSize(horizontal: false, vertical: true)
            }.frame(maxWidth: .infinity)
            TextField("", text: $text)
                .textFieldStyle(.plain).font(Theme.body).foregroundStyle(Theme.cream)
                .padding(.horizontal, 12).padding(.vertical, 10)
                .background(RoundedRectangle(cornerRadius: Theme.R.control, style: .continuous).fill(Theme.fill))
                .overlay(RoundedRectangle(cornerRadius: Theme.R.control, style: .continuous).stroke(Theme.hairline, lineWidth: 1))
                .onAppear { text = initial }
                .onChange(of: text) { _, t in
                    let clean = String(t.filter { !Self.illegalChars.contains($0) }.prefix(32))
                    if clean != t { text = clean }
                }
            // AskTextPopup: the error label is added to the body (`row(); add(errorLabel)`), the buttons stay in the bottomTable
            if showError { Text(L("Invalid input! Please enter a different string.")).font(Theme.caption).foregroundStyle(Theme.danger) }
        } footer: {
            // AskTextPopup: addCloseButton() and addOKButton() in the Popup's bottomTable (Scrollability.WithoutButtons), the
            // cells' pad 5 - 10 apart (Theme.stage) - and their widths equalized (equalizeLastTwoButtonWidths)
            HStack(spacing: Theme.stage(10)) {
                // AskTextPopup: addCloseButton() (AskTextPopup.kt:52), BACK mapped (Popup.kt:365) - ESC clicks as a tap does
                Button(L("Close")) { onDone(nil) }.buttonStyle(ThemedButtonStyle()).modifier(ActivationKey(key: .escape) { onDone(nil) })
                // addOKButton maps RETURN (Popup.kt:369-370); a disabled button takes no key
                let okDisabled = validate == nil && !allowEmpty && text.trimmingCharacters(in: .whitespaces).isEmpty
                let ok = {
                    if let validate, !validate(text) { showError = true; return }
                    onDone(validate == nil ? text.trimmingCharacters(in: .whitespaces) : text)
                }
                Button(L("OK")) { ok() }
                    .buttonStyle(ThemedButtonStyle(filled: true))
                    .disabled(okDisabled)
                    .modifier(ActivationKey(key: okDisabled ? nil : .return) { ok() })
            }
        }
    }
    /// surroundWithCircle(80f): a white disc, the image 0.75 of it, centred (IconCircleGroup.kt:18-28)
    @ViewBuilder private var iconView: some View {
        let size = Theme.stage(80)
        switch icon {
        case .religion(let name): ReligionPortrait(name: name, size: size)
        case .pencil, .unit:
            ZStack {
                Circle().fill(Color.white)
                if case .unit(let name) = icon {
                    ArtIcon(name: name, folder: "UnitIcons", fallback: "person.fill", size: size * 0.75)
                } else if let img = Art.shared.image("Pencil", folder: "OtherIcons") {
                    // `getImage("OtherIcons/Pencil").apply { this.color = ImageGetter.CHARCOAL }`: our pencil, tinted charcoal
                    Image(uiImage: img.withRenderingMode(.alwaysTemplate)).resizable().interpolation(.medium).scaledToFit()
                        .foregroundStyle(Color(white: 0x11 / 255)).frame(width: size * 0.75, height: size * 0.75)
                } else {
                    Image(systemName: "pencil").font(.system(size: size * 0.5, weight: .bold)).foregroundStyle(Color(white: 0x11 / 255))
                }
            }
        }
    }
}

// MARK: - Detailed stats popup (Unciv DetailedStatsPopup: base values / bonuses / final per stat)

/// Unciv DetailedStatsPopup: a header of stat names (tap one to show only it, again for all) behind the "+"/"-" detail
/// toggle, then "Base values" (the base stat tree, happiness merged in), "Bonuses" (the percent bonus tree) and "Final"
/// (the final stat list with the happiness list merged in), each by source in sorted order with a Total row; with details
/// on, the trees' children follow indented with "- ". Tapping a source highlights its row.
struct DetailedStatsPopup: View {
    @ObservedObject var controller: GameController
    let cityId: Int
    @State private var onlyWithStat: String? = nil
    @State private var isDetailed = false
    @State private var sourceHighlighted: String? = nil
    private static let allStats = ["Production", "Food", "Gold", "Science", "Culture", "Happiness", "Faith"]   // Unciv Stat order
    private let colorTotal = Color(red: 0.5, green: 0.5, blue: 1)            // Color.BLUE.brighten(0.5f)
    private let colorSelector = Color(red: 0, green: 0.5, blue: 0)           // Color.GREEN.darken(0.5f)

    var body: some View {
        let s = controller.state
        let stats = onlyWithStat.map { [$0] } ?? Self.allStats.filter { $0 != "Faith" || s.religionEnabled }
        // Unciv DetailedStatsPopup: no heading - the header table (the +/- toggle and the stat names) is its first row
        // (DetailedStatsPopup.kt:47-59), so no city name stands over it either
        // Unciv's Popup packs to its content: the toggle's column `minWidth(150f)` and each stat's statColMinWidth (110, 150
        // for a single stat) and the table's pad 20 on either side (DetailedStatsPopup.kt:76-91), Theme.stage; Scrollability.None,
        // the AutoScrollPane its own and Close under it (:51-59)
        let statColMinWidth: CGFloat = onlyWithStat != nil ? 150 : 110
        ThemedDialog(title: nil, subtitle: nil, onDismiss: { controller.showDetailedStats = false },
                     maxWidth: Theme.stage(150 + CGFloat(stats.count) * statColMinWidth + 40), scrollsBody: false) {
            if let city = s.city(cityId), let m = CityStats(city: city, state: s) {
                let _ = m.update(currentConstruction: city.currentProduction)
                VStack(spacing: 4) {
                    HStack(spacing: 4) {
                        Button { isDetailed.toggle() } label: {
                            Text(isDetailed ? "-" : "+").font(Theme.heading(16)).frame(width: 25, height: 25).background(Circle().fill(Theme.panelLight)).overlay(Circle().stroke(Color.white, lineWidth: 1))
                        }.buttonStyle(.uncivPlain).frame(width: Theme.stage(150), alignment: .leading)   // `minWidth(150f)` (DetailedStatsPopup.kt:79)
                        ForEach(stats, id: \.self) { st in
                            Button { onlyWithStat = onlyWithStat == nil ? st : nil } label: { cell(LI(st), onlyWithStat == st ? colorSelector : nil) }   // stat.name.toLabel(): tr() puts the stat's icon before it.buttonStyle(.uncivPlain)
                        }
                    }
                    Divider()
                    // `scrollPaneCell.maxHeight(cityScreen.stage.height * 3 / 4)`
                    ContentHeightUpToProposal(maxHeight: Theme.windowSize.height * 3 / 4) {
                    ScrollView {
                        VStack(spacing: 3) {
                            section(L("Base values"))
                            treeRows(m.baseStatTree, stats: stats, happiness: m.happinessList, percentage: false)
                            section(L("Bonuses"))
                            treeRows(m.statPercentBonusTree, stats: stats, happiness: nil, percentage: true)
                            section(L("Final"))
                            finalRows(m, stats: stats)
                        }
                    }
                    }
                    .layoutPriority(-1)
                }
            }
        } footer: {
            // `addCloseButton(additionalKey = KeyCharAndCode.SPACE)` under the scroll pane, never scrolled away: the button's activation
            // answers BACK (ESC) and the Space (Popup.kt:353-365) and clicks for a key as for a tap (ActivationActionMap.kt:53-54) -
            // ours had the Space alone, silent (a SwiftUI key skips the button's style; ActivationKey plays it)
            Button(L("Close")) { controller.showDetailedStats = false }.buttonStyle(ThemedButtonStyle(compact: true))
                .modifier(ActivationKey(key: .space) { controller.showDetailedStats = false })
                .modifier(ActivationKey(key: .escape) { controller.showDetailedStats = false })
                .frame(maxWidth: .infinity)
        }
    }

    private func section(_ title: String) -> some View {
        VStack(spacing: 2) { Divider(); Text(title).font(Theme.caption.bold()).frame(maxWidth: .infinity); Divider() }
    }
    private func cell(_ text: String, _ color: Color?, leading: Bool = false) -> some View {
        InlineIcons.text(text, size: 11).font(Theme.small).lineLimit(1).minimumScaleFactor(0.7)
            .frame(maxWidth: leading ? Theme.stage(150) : .infinity, alignment: leading ? .leading : .center)
            .frame(width: leading ? Theme.stage(150) : nil)   // the source column under the toggle's minWidth(150f), Theme.stage
            .padding(.vertical, 2)
            // (Unciv 4X's minimal look, 20 Oct: the highlighted row a soft tint of its colour, where Unciv frames each cell)
            .background(RoundedRectangle(cornerRadius: Theme.R.chip).fill((color ?? .clear).opacity(0.16)))
    }
    /// Unciv decimalFormatter "0.#" and percentFormatter "+0.#%"
    private func number(_ v: Double, percentage: Bool) -> String {
        if v == 0 { return "-" }
        let f = NumberFormatter(); f.minimumFractionDigits = 0; f.maximumFractionDigits = 1; f.minimumIntegerDigits = 1; f.roundingMode = .halfEven
        let t = f.string(from: NSNumber(value: v)) ?? "\(v)"
        return percentage ? (v > 0 ? "+" : "") + t + "%" : t
    }
    private func row(_ label: String, _ values: [Double], percentage: Bool, color: Color?, onTap: (() -> Void)?) -> some View {
        HStack(spacing: 4) {
            if let onTap { Button(action: onTap) { cell(label, color, leading: true) }.buttonStyle(.uncivPlain) } else { cell(label, color, leading: true) }
            ForEach(Array(values.enumerated()), id: \.offset) { _, v in cell(number(v, percentage: percentage), color) }
        }
    }
    /// Unciv traverseTree: the children in sorted order (happiness merged in at the top level of the base tree); a row
    /// with no stats, or none of the chosen stat, is skipped; the top level sums into Total
    private func treeRows(_ node: StatTreeNode, stats: [String], happiness: [(String, Double)]?, percentage: Bool) -> some View {
        var entries: [(String, Stats, StatTreeNode?)] = node.childOrder.map { ($0, node.children[$0]!.totalStats, node.children[$0]) }
        if let happiness {
            for (key, value) in happiness {
                if let i = entries.firstIndex(where: { $0.0 == key }) { if entries[i].1["Happiness"] == 0 { entries[i].1["Happiness"] = value } }
                else { var st = Stats(); st["Happiness"] = value; entries.append((key, st, nil)) }
            }
        }
        entries.sort { $0.0 < $1.0 }
        var flat: [(label: String, values: [Double])] = []
        func walk(_ list: [(String, Stats, StatTreeNode?)], depth: Int) {
            for (name, st, child) in list {
                if Self.allStats.allSatisfy({ st[$0] == 0 }) { continue }
                if let only = onlyWithStat, st[only] == 0 { continue }
                flat.append((String(repeating: "- ", count: depth) + L(name), stats.map { st[$0] }))
                if isDetailed, let c = child {
                    walk(c.childOrder.sorted().map { ($0, c.children[$0]!.totalStats, c.children[$0]) }, depth: depth + 1)
                }
            }
        }
        walk(entries, depth: 0)
        let totals = stats.map { st in entries.reduce(0.0) { $0 + $1.1[st] } }
        return VStack(spacing: 3) {
            ForEach(Array(flat.enumerated()), id: \.offset) { _, r in
                row(r.label, r.values, percentage: percentage, color: sourceHighlighted == r.label ? colorSelector : nil) { sourceHighlighted = sourceHighlighted == r.label ? nil : r.label }
            }
            row(L("Total"), totals, percentage: percentage, color: colorTotal, onTap: nil)
        }
    }
    /// Unciv "Final": the final stat list sorted by source, happiness merged, then Total
    private func finalRows(_ m: CityStats, stats: [String]) -> some View {
        var map: [String: Stats] = [:]
        for k in m.finalStatList.order { map[k] = m.finalStatList[k] }
        for (key, value) in m.happinessList {
            if var st = map[key] { if st["Happiness"] == 0 { st["Happiness"] = value; map[key] = st } }
            else { var st = Stats(); st["Happiness"] = value; map[key] = st }
        }
        let rows = map.keys.sorted().compactMap { k -> (String, Stats)? in
            let st = map[k]!
            if st.isEmpty { return nil }
            if let only = onlyWithStat, st[only] == 0 { return nil }
            return (k, st)
        }
        let totals = stats.map { st in rows.reduce(0.0) { $0 + $1.1[st] } }
        return VStack(spacing: 3) {
            ForEach(rows, id: \.0) { k, st in
                row(L(k), stats.map { st[$0] }, percentage: false, color: sourceHighlighted == k ? colorSelector : nil) { sourceHighlighted = sourceHighlighted == k ? nil : k }
            }
            row(L("Total"), totals, percentage: false, color: colorTotal, onTap: nil)
        }
    }
}

// MARK: - Great person points breakdown (Unciv GreatPersonPointsBreakdownPopup)

struct GreatPersonPointsBreakdownPopup: View {
    @ObservedObject var controller: GameController
    let cityId: Int
    var body: some View {
        let s = controller.state
        let person = controller.gppBreakdownPerson
        ThemedDialog(title: nil, subtitle: nil, onDismiss: { controller.showGPPBreakdown = false; controller.gppBreakdownPerson = nil }) {
            // GreatPersonPointsBreakdownPopup (kt:12-14): `FormattedLine("«GOLD»{person}«» ({city})", header = 2, centered = true)` - the
            // great person (or "Great person points") in gold, the city's name after it in the label's own colour, a header-2 line
            // centred - then `FormattedLine(separator = true)`
            (Text(L(person ?? "Great person points")).foregroundStyle(Theme.gold) + Text(verbatim: " (\(L(s.city(cityId)?.name ?? "")))"))
                .font(Theme.heading(18)).foregroundStyle(Theme.cream).multilineTextAlignment(.center).frame(maxWidth: .infinity)
            Divider2()
            if let city = s.city(cityId) {
                let b = s.greatPersonPointsBreakdown(city)
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array((b.base.map { ($0, false) } + b.percent.map { ($0, true) }).enumerated()), id: \.offset) { _, item in
                        // `FormattedLine(text, entry.pediaLink ?: "")`: a line with a link opens its Civilopedia entry
                        if let line = Self.line(item.0, isPercentage: item.1, person: person, order: Self.counterOrder(item.0, city, s)) {
                            if let link = Self.pediaLink(item.0, s) {
                                Button { controller.civilopediaEntry = link; controller.showCivilopedia = true } label: {
                                    Text(line).font(Theme.body).foregroundStyle(Theme.cream).multilineTextAlignment(.leading)
                                }.buttonStyle(.uncivPlain)
                            } else {
                                Text(line).font(Theme.body)
                            }
                        }
                    }
                }
            }
        } footer: {
            // Unciv GreatPersonPointsBreakdownPopup: addCloseButton() - the Popup's bottomTable (Scrollability.WithoutButtons),
            // BACK mapped (Popup.kt:365): ESC clicks as a tap does
            let close = { controller.showGPPBreakdown = false; controller.gppBreakdownPerson = nil }
            Button(L("Close")) { close() }.buttonStyle(ThemedButtonStyle(compact: true)).frame(maxWidth: .infinity).modifier(ActivationKey(key: .escape) { close() })
        }
    }
    /// Entry.toString: "{source}: +n" (one great person), "+n%" for an all-GP bonus, otherwise each great person listed
    /// Entry.pediaLink: a building's is its makeLink() - "Wonder/<name>" for any wonder, "Building/<name>" otherwise
    /// (Building.kt:58)
    static func pediaLink(_ e: GameState.GPPEntry, _ s: GameState) -> String? {
        guard let link = e.link, link.hasPrefix("Building/"), let b = s.rs.buildings[String(link.dropFirst("Building/".count))], b.isAnyWonder else { return e.link }
        return "Wonder/\(b.name)"
    }
    /// The order of an Entry's Counter (a LinkedHashMap, so joinToString lists it as it was filled): "Specialists" adds each
    /// specialist's greatPersonPoints in getNewSpecialists() order, a building's is its greatPersonPoints in json order
    /// (GreatPersonPointsBreakdown.kt:97-111); the bonuses hold one great person, or the same value for all
    static func counterOrder(_ e: GameState.GPPEntry, _ city: City, _ s: GameState) -> [String] {
        var order: [String] = []
        func note(_ gp: String) { if e.counter[gp] != nil && !order.contains(gp) { order.append(gp) } }
        if e.source == "Specialists" && e.link == nil {
            for name in city.orderedSpecialistKeys where (city.specialists[name] ?? 0) > 0 {
                for (gp, _) in s.rs.specialists[name]?.orderedGreatPersonPoints ?? [] { note(gp) }
            }
        } else if let b = s.rs.buildings[e.source] {
            for (gp, _) in b.orderedGreatPersonPoints { note(gp) }
        }
        for gp in e.counter.keys.sorted() { note(gp) }
        return order
    }
    static func line(_ e: GameState.GPPEntry, isPercentage: Bool, person: String?, order: [String]? = nil) -> String? {
        func signed(_ v: Int) -> String { v >= 0 ? "+\(v)" : "\(v)" }
        let pct = isPercentage ? "%" : ""
        if let p = person {
            guard let v = e.counter[p], v != 0 else { return nil }
            return L(e.source) + ": " + signed(v) + pct
        }
        // the all-GP view keeps an entry with nothing in it: "Specialists: " with no specialist working
        if e.isAllGP { return L(e.source) + ": " + signed(e.counter.values.first ?? 0) + pct }
        return L(e.source) + ": " + (order ?? e.counter.keys.sorted()).map { signed(e.counter[$0] ?? 0) + pct + " " + L($0) }.joined(separator: ", ")
    }
}

/// Hardware-keyboard shortcut for an improvement row (Unciv keyShortcuts + tooltip).
struct ImprovementShortcut: ViewModifier {
    let key: Character?
    let action: () -> Void
    func body(content: Content) -> some View {
        if let key { content.onKey(KeySpec(String(key).lowercased()), sound: .click, perform: action).help(String(key)) } else { content }
    }
}
