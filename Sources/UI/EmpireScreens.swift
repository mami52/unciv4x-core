// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI

// MARK: - Social policies

struct PolicyScreen: View {
    @ObservedObject var controller: GameController
    @State private var confirmBranch: String? = nil
    @State private var selectedPolicy: String? = nil          // Unciv PolicyPickerScreen.selectedPolicyButton
    @State private var describedBranches: Set<String> = []    // Unciv BranchGroup.toggle: description instead of the grid
    var body: some View {
        let s = controller.state
        let civ = controller.selectedCiv   // Unciv PolicyPickerScreen(worldScreen.selectedCiv, worldScreen.canChangeState)
        let cost = s.policyCost(civ)
        let canChangeState = controller.isMyTurn && !controller.player.isSpectator
        // Unciv PolicyManager.allPoliciesAdopted: nothing left that could be adopted
        let allAdopted = !s.rs.policyBranches.contains { !civ.openBranches.contains($0.name) && (s.canOpenBranch(civ, $0) || s.rs.eraIndex(civ.eraName) < s.rs.eraIndex($0.era)) } && !s.rs.policies.values.contains { !civ.policies.contains($0.name) && s.canAdopt(civ, policy: $0) }
        let buttonText = allAdopted ? L("All policies adopted") : civ.freePolicies > 0 ? L("Adopt free policy") : L("Adopt policy") + "\n(\(Int(civ.cultureStored))/\(Int(cost)))"
        // PolicyPickerScreen shows no adopted / completed counts
        // Unciv PolicyPickerScreen is a PickerScreen: the branches in its scrollPane (topTable), the selected policy's
        // description and the right-side button in the bottomTable under it
        ThemedSheet(L("Social Policies"), subtitle: nil, scrolls: false, onClose: { controller.showPolicies = false }) {
            // Unciv PolicyPickerScreen.kt:190-203: landscape in as few rows as look nice (two up to 2.9, else as many as
            // fit), one row when not even 1.5 fit; `numberOfRows = ceil(branches.size / branchesPerRow.toFloat())`, so
            // a ruleset without branches has no row
            let branches = s.rs.policyBranches
            let numBranchesY = Self.numBranchesY()
            let perRow: Int = numBranchesY > 1.5 ? { let numRows = numBranchesY < 2.9 ? 2 : Int(numBranchesY + 0.1); return (branches.count + numRows - 1) / numRows }() : branches.count
            let rows = perRow > 0 ? (branches.count + perRow - 1) / perRow : 0
            // Unciv PickerPane: a SplitPane of the scrollPane over the bottomTable, the bottomTable at most
            // maxBottomTableHeight 150 and `splitAmount >= screenSplit 0.85` - at most 15% of the height (PickerPane.kt:34-35, 66-70)
            GeometryReader { geo in
            let bottomHeight = min(Theme.stage(150), geo.size.height * 0.15)
            VStack(spacing: 10) {
            ScrollView([.horizontal, .vertical]) {
                // Unciv: each row `allPoliciesTable.add(row).pad(5f, 10f)`, its branch cells `grow()` with no pad of their own; a
                // row narrower than the widest centred in it (a Cell's default alignment), the table centred in the topTable
                // (PolicyPickerScreen.kt:205-216, Theme.stage)
                VStack(alignment: .center, spacing: 0) {
                    ForEach(0..<rows, id: \.self) { r in
                        HStack(alignment: .top, spacing: 0) {
                            ForEach(0..<perRow, id: \.self) { c in
                                // Unciv: even rows left to right, odd rows right to left (`branchesPerRow-1-numberInRow`)
                                let i = r * perRow + (r % 2 == 0 ? c : perRow - 1 - c)
                                if i < branches.count { branchGroup(branches[i], canChangeState: canChangeState) }
                            }
                        }.padding(.horizontal, Theme.stage(10)).padding(.vertical, Theme.stage(5))
                        // Unciv: `if (rowNum != numberOfRows-1) allPoliciesTable.addSeparator().pad(0f, 10f)`
                        if r != rows - 1 { Rectangle().fill(Theme.hairline).frame(height: 1).padding(.horizontal, Theme.stage(10)) }
                    }
                }
                .frame(minWidth: geo.size.width)
            }
            // Unciv PolicyPickerScreen (kt:236-246): a table wider than the scroll pane opens scrolled in a little,
            // `scrollX = min(20f, maxX / 2)` (Theme.stage); the top as it is (`min(0f, maxY / 2)`)
            .defaultScrollAnchor(UnitPoint(x: {
                let rowWidths = (0..<rows).map { r in (0..<perRow).compactMap { c -> CGFloat? in
                    let i = r * perRow + c
                    return i < branches.count ? PolicyTreeView.gridWidth(for: branches[i]) + 24 : nil
                }.reduce(0, +) + 2 * Theme.stage(10) }
                let maxX = (rowWidths.max() ?? 0) - geo.size.width
                return maxX > 0 ? min(Theme.stage(20), maxX / 2) / maxX : 0
            }(), y: 0))
            // Unciv PickerScreen: the selected policy's description and the right-side button
            Panel(padding: 8) {
                HStack(alignment: .bottom, spacing: 10) {
                    ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                    if let name = selectedPolicy, let p = s.rs.policies[name] {
                        // Unciv PolicyPickerScreen.pickPolicy: descriptionLabel = policy.getDescription(), which opens the
                        // policy's Civilopedia page when activated
                        Button {
                            // pushed over the picker: back on the same policy (PolicyPickerScreen(select) picks it again)
                            controller.openCivilopediaOverPicker("Policy/\(p.name)", close: { controller.showPolicies = false }) { [weak controller] in
                                controller?.policyHighlight = p.name; controller?.showPolicies = true
                            }
                        } label: {
                            InlineIcons.text(FontRulesetIcons.showing { ObjectDescriptions.policyDescription(p, rs: s.rs) }, size: 10).font(Theme.small).foregroundStyle(Theme.cream).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                        }.buttonStyle(.uncivPlain)
                    }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(height: max(0, bottomHeight - 16))   // the panel's 8 above and under it within the 15%
                    // Unciv pickPolicy: `rightSideButton.isVisible = !viewingCiv.policies.isAdopted(policy.name)`
                    if !(selectedPolicy.map { civ.policies.contains($0) } ?? false) {
                        Button(buttonText) { confirmAction() }.buttonStyle(ThemedButtonStyle(filled: true, compact: true, multiline: true)).disabled(!isPickable(selectedPolicy, canChangeState: canChangeState))
                    }
                }
            }
            }
            }
            // Unciv PolicyPickerScreen(select): a branch named by the notification (PolicyAction) shows its description
            // (`branchToGroup[select]?.toggle()`), a policy is picked (pickPolicy)
            .onAppear {
                guard let sel = controller.policyHighlight else { return }
                controller.policyHighlight = nil
                if s.rs.policyBranches.contains(where: { $0.name == sel }) { describedBranches.insert(sel) }
                else if s.rs.policies[sel] != nil { selectedPolicy = sel }
            }
        }
        .screenShown("policies")
    }
    /// Unciv PolicyPickerScreen: `numBranchesY = scrollPane.height / 305f`, read in the constructor right after
    /// PickerScreen.ensureLayout - in stage units, so it follows the Screen Size setting and not the device. That first
    /// validate lays the SplitPane out at its initial splitAmount 0.5, PickerPane.layout then sets it to at least 0.85
    /// (screenSplit), and the wrapped, still empty description label's first layout (Label.layout: prefHeight differs
    /// from lastPrefHeight 0, invalidateHierarchy) makes the root-most WidgetGroup lay out again - so scrollPane.height
    /// is `(int)((stage height - handle) * 0.85)`, the handle being the Minimal skin's 3-high rectangleWithOutline
    /// (Skin.atlas). Measured with libGDX's own scene2d from Unciv.jar on a replica of PickerPane: 507 on Small (600),
    /// 2 rows; one row only on Micro and Tiny.
    static func numBranchesY() -> CGFloat {
        let stageHeight = (Theme.ScreenSize(rawValue: UserSettings.screenSize) ?? .small).uncivVirtualHeight
        return ((stageHeight - 3) * 0.85).rounded(.towardZero) / 305
    }
    /// Unciv BranchGroup: one branch's box - its header, its top button or description, its policy grid - as wide as
    /// the grid (PolicyTreeView), so a row of them lies side by side
    @ViewBuilder private func branchGroup(_ branch: PolicyBranch, canChangeState: Bool) -> some View {
        let s = controller.state
        let civ = controller.selectedCiv
                let open = civ.openBranches.contains(branch.name)
                let complete = civ.policies.contains(branch.completion?.name ?? "-")
                let eraLocked = s.rs.eraIndex(branch.era) > s.rs.eraIndex(civ.eraName)
                let branchPickable = canChangeState && !open && s.canOpenBranch(civ, branch) && s.canAffordPolicy(civ)
                let amountToDo = branch.regularPolicies.count
                let amountDone = complete ? amountToDo : branch.regularPolicies.filter { civ.policies.contains($0.name) }.count
                Panel(highlighted: open) {   // Unciv BranchGroup: one background for an adopted branch (completed or not), another for the rest
                    VStack(alignment: .leading, spacing: 8) {
                        // Unciv getBranchHeader: tapping toggles the description
                        Button { if describedBranches.contains(branch.name) { describedBranches.remove(branch.name) } else { describedBranches.insert(branch.name) } } label: {
                            // Unciv getBranchHeader: the expand arrow at the left, the branch's name in capitals in the
                            // middle with its small icon after it, on the header's own box
                            HStack(spacing: 5) {
                                Image(systemName: describedBranches.contains(branch.name) ? "chevron.up" : "chevron.down").font(.system(size: 10)).foregroundStyle(Theme.creamDim)
                                Spacer(minLength: 0)
                                Text(L(branch.name).uppercased()).font(Theme.heading(14)).foregroundStyle(complete ? Theme.gold : Theme.cream)
                                // `"PolicyBranchIcons/" + branch.name`, only when the image exists (PolicyPickerScreen.kt:545-549)
                                if Art.shared.image(branch.name, folder: "PolicyBranchIcons") != nil { ArtIcon(name: branch.name, folder: "PolicyBranchIcons", size: 15) }
                                Spacer(minLength: 0)
                            }
                            .padding(8)
                            .background(RoundedRectangle(cornerRadius: Theme.R.chip).fill(Theme.panelLight))
                        }.buttonStyle(.uncivPlain)
                        if describedBranches.contains(branch.name) {
                            VStack(alignment: .leading, spacing: 4) {
                                if eraLocked { Text(L("Unlocked at") + " " + L(branch.era)).font(Theme.small) }
                                // Unciv BranchGroup: "{On adoption}:" with branch.getDescription(), "{On completion}:" with
                                // branch.policies.last().getDescription() - "• " lines, no "Only available" or global alert
                                Text(L("On adoption") + ":").font(Theme.small.bold())
                                InlineIcons.text(FontRulesetIcons.showing { ObjectDescriptions.policyDescription(name: branch.name, uniques: branch.uniqueObjects, isMember: false) }, size: 10).font(Theme.small).foregroundStyle(Theme.creamDim).fixedSize(horizontal: false, vertical: true)
                                if let done = branch.completion {
                                    Text(L("On completion") + ":").font(Theme.small.bold())
                                    InlineIcons.text(FontRulesetIcons.showing { ObjectDescriptions.policyDescription(done, rs: s.rs) }, size: 10).font(Theme.small).foregroundStyle(Theme.creamDim).fixedSize(horizontal: false, vertical: true)
                                }
                                let onlyAvailable = branch.uniques.map(Unique.init).filter { $0.pattern == "Only available" }
                                if !onlyAvailable.isEmpty {
                                    Text(L("Only available") + ":").font(Theme.small.bold()).foregroundStyle(Theme.danger)
                                    ForEach(onlyAvailable.flatMap { $0.conditionals.map { $0.text } }, id: \.self) { Text("• " + L($0)).font(Theme.small).foregroundStyle(Theme.danger) }
                                }
                            }
                        } else {
                            // Unciv BranchGroup.toggle: the top button goes with the grid (`topBtnCell.clearActor()` while described)
                            // Unciv getTopButton: "Completed (done/total)", the era while locked, otherwise "Adopt"
                            Button { if branchPickable { confirmBranch = branch.name } } label: {
                                Text(open ? L("Completed") + " (\(amountDone)/\(amountToDo))" : eraLocked ? L(branch.era) : L("Adopt")).font(Theme.caption.bold())
                                .frame(maxWidth: .infinity).padding(.vertical, 6)
                                // Unciv getTopButton: the lock stands at the button's right edge, apart from the label
                                .overlay(alignment: .trailing) { if !branchPickable && !open { Image(systemName: "lock.fill").font(.system(size: 11)).foregroundStyle(Theme.cream).padding(.trailing, 6) } }
                                .foregroundStyle(open ? Theme.gold : branchPickable ? Theme.cream : Theme.creamDim)
                                .background(GeometryReader { g in ZStack(alignment: .leading) {
                                    RoundedRectangle(cornerRadius: Theme.R.chip).fill(branchPickable ? Theme.panelLight : Theme.panelDark.opacity(0.8))
                                    if open && amountToDo > 0 { RoundedRectangle(cornerRadius: Theme.R.chip).fill(Theme.goldDim.opacity(0.6)).frame(width: g.size.width * CGFloat(amountDone) / CGFloat(amountToDo)) }
                                } })
                            }
                            .buttonStyle(.uncivPlain)
                            .confirmPopup(FontRulesetIcons.showing { L("Are you sure you want to adopt [\(branch.name)]?") }, isPresented: Binding(get: { confirmBranch == branch.name }, set: { if !$0 { confirmBranch = nil } })) {
                                Button(L("Cancel"), role: .cancel) {}
                                // `game.replaceCurrentScreen { recreate() }`: a fresh screen, every branch description closed,
                                // the selected policy picked again (recreate's `select`)
                                Button(L("Adopt")) { controller.adopt(branch: branch.name); describedBranches = [] }
                            }   // Unciv PolicyPickerScreen ConfirmPopup
                            PolicyTreeView(controller: controller, branch: branch, selectedPolicy: selectedPolicy, onSelect: { selectedPolicy = $0 }, onConfirm: { selectedPolicy = $0; confirmAction() })
                        }
                    }
                }
                // Unciv BranchGroup takes its policy table's width: the description wraps inside it (Panel padding 12)
                .frame(width: PolicyTreeView.gridWidth(for: branch) + 24)
    }
    /// Unciv Policy.isPickable(civ, canChangeState)
    private func isPickable(_ name: String?, canChangeState: Bool) -> Bool {
        let s = controller.state, civ = controller.selectedCiv
        guard canChangeState, let n = name, let p = s.rs.policies[n], !civ.policies.contains(n) else { return false }
        return s.canAdopt(civ, policy: p) && s.canAffordPolicy(civ)
    }
    /// Unciv PolicyPickerScreen.confirmAction
    private func confirmAction() {
        guard isPickable(selectedPolicy, canChangeState: controller.isMyTurn && !controller.state.player.isSpectator), let name = selectedPolicy else { return }
        controller.adopt(policy: name)
        // `replaceCurrentScreen { recreate() }` with the policy as `select`: it stays picked, the described branches close
        describedBranches = []
    }
}

/// Makes a raw unique readable: strips brackets and conditional angle brackets.
func pretty(_ unique: String) -> String {
    unique.replacingOccurrences(of: "[", with: "").replacingOccurrences(of: "]", with: "")
        .replacingOccurrences(of: "<", with: "(").replacingOccurrences(of: ">", with: ")")
}
/// Uniques that only steer the AI are noise for players.
func isPlayerFacing(_ unique: String) -> Bool {
    let p = Unique(unique).pattern
    // Unciv UniqueType.Comment ("Comment [comment]") has no HiddenToUsers flag: its bracketed text is listed.
    if p == "Will not be displayed in Civilopedia" { return false }
    // Unciv Unique.isHiddenToUsers: the UniqueFlag.HiddenToUsers types - the 47 of 4.22.1's UniqueType.kt, `flags =
    // UniqueFlag.setOfHiddenToUsers` and the two with setOfHiddenNoConditionals ("Mark tutorial [] complete", and "Suppress
    // warning []" by the test below) - and the <hidden from users> modifier. A text
    // no UniqueType of 4.22.1 has ("AI will sell at []", "Hidden when religion is disabled" ...) is an unknown unique, which
    // isHiddenToUsers lets through and uniquesToCivilopediaTextLines lists. The list had only the AI and audio ones, so
    // the map-generation uniques of terrains and resources ("Occurs on latitudes from [] to [] ...", "A Region is formed with at
    // least []% [] tiles ...", "Generated with weight []" ...), which no translation file carries, stood in English in the
    // Civilopedia of a Turkish game where Unciv shows nothing.
    let hiddenToUsers: Set<String> = [
        "Automation is a primary action", "Never appears as a Barbarian unit", "Must be adjacent to [] [] tiles",
        "Must be adjacent to [] to [] [] tiles", "Must not be on [] largest landmasses", "Must be on [] largest landmasses",
        "Occurs on latitudes from [] to [] percent of distance equator to pole", "Occurs in groups of [] to [] tiles",
        "Neighboring tiles will convert to []", "Always Fertility [] for Map Generation", "[] to Fertility for Map Generation",
        "A Region is formed with at least []% [] tiles, with priority []",
        "A Region is formed with at least []% [] tiles and [] tiles, with priority []", "A Region can not contain more [] tiles than [] tiles",
        "Base Terrain on this tile is not counted for Region determination", "Starts in regions of this type receive an extra []",
        "Never receives any resources", "Becomes [] when adjacent to []", "Considered [] when determining start locations",
        "Doesn't generate naturally", "Occurs at temperature between [] and [] and humidity between [] and []",
        "Occurs in chains at high elevations", "Occurs in groups around high elevations",
        "Every [] tiles with this terrain will receive a major deposit of a strategic resource.", "Excluded from map editor",
        "Not shown on world screen", "Generated with weight []", "Minor deposits generated with weight []",
        "Generated near City States with weight []", "Special placement during map generation", "Generated on every [] tiles",
        "AI will sell at [] Gold", "AI will buy at [] Gold", "Marks a barbarian camp", "[]% weight to [] for AI decisions",
        "if tutorials are enabled", "if tutorial [] is completed", "Play [] sound", "Get the leader title of []",
        "Choose a music track for [], [], []", "[]% weight to this choice for AI decisions", "with [] priority",
        "Will not be displayed in Civilopedia", "Shown while unbuilable", "Civilopedia link []", "Mark tutorial [] complete"
    ]
    if hiddenToUsers.contains(p) || p == "Suppress warning []" { return false }
    // a HiddenToUsers type as a modifier ("<Suppress warning [...]>", "<[x]% weight to this choice ...>") hides only itself:
    // getDisplayText leaves it out of the text (ObjectDescriptions.displayText) - only <hidden from users> hides the unique
    return !unique.contains("<hidden from users>")
}

/// isPlayerFacing under a name the types with their own isPlayerFacing can reach.
func uniqueIsPlayerFacing(_ unique: String) -> Bool { isPlayerFacing(unique) }

/// Unciv NotificationIcon.getImage: the folder a notification icon comes from, tried in Unciv's order.
/// An icon written as "Folder/Name" already says where it lives; Unciv passes those straight to ImageGetter.
func notificationIconFolder(_ icon: String, _ rs: Ruleset) -> String {
    if rs.techs[icon] != nil { return "TechIcons" }
    if rs.nations[icon] != nil { return "NationIcons" }
    if rs.units[icon] != nil { return "UnitIcons" }
    if rs.promotions[icon] != nil { return "PromotionIcons" }
    if rs.resources[icon] != nil { return "ResourceIcons" }
    // Unciv writes these two as a path; ours name them bare, so they are resolved here instead.
    if rs.buildings[icon] != nil { return "BuildingIcons" }
    if rs.improvements[icon] != nil { return "ImprovementIcons" }
    return "OtherIcons"
}

/// Unciv's NotificationIcon constants: there each one is a full texture path, here they are passed as bare names.
/// Unciv's own table of constants, so that each name lands on exactly the same file.
/// A constant whose name is also a ruleset object's - Construction (a technology), Barbarians (a nation), Scout (a
/// unit) - is passed as its path ("StatIcons/Production", "ImprovementIcons/Barbarian encampment", "UnitIcons/Scout"):
/// the bare name resolves to the ruleset object first, as Unciv's getImage resolves a bare name.
let uncivNotificationIconPaths: [String: String] = [
    "Barbarians": "ImprovementIcons/Barbarian encampment",
    "City": "ImprovementIcons/City center",
    "CityState": "OtherIcons/CityState",
    "Crosshair": "OtherIcons/CrosshairB",
    "Culture": "StatIcons/Culture",
    "Construction": "StatIcons/Production",
    "Death": "OtherIcons/DisbandUnit",
    "Diplomacy": "OtherIcons/Diplomacy",
    "Faith": "StatIcons/Faith",
    "Food": "StatIcons/Food",
    "Gold": "StatIcons/Gold",
    "Growth": "StatIcons/Population",
    "Happiness": "StatIcons/Happiness",
    "Population": "StatIcons/Population",
    "Production": "StatIcons/Production",
    "Question": "OtherIcons/Question",
    "Ruins": "ImprovementIcons/Ancient ruins",
    "Science": "StatIcons/Science",
    "Scout": "UnitIcons/Scout",
    "Spy": "OtherIcons/Spy",
    "Trade": "StatIcons/Acquire",
    "War": "OtherIcons/Pillage",
    "Quest": "OtherIcons/Quest",
]

/// The string Unciv itself stores for a notification icon: a constant's texture path, a building or an improvement
/// behind its folder, anything else (a nation, a unit, a tech, a resource, a promotion, a path) as it is.
func uncivNotificationIconString(_ icon: String) -> String {
    if icon.contains("/") { return icon }
    let rs = Ruleset.shared
    if rs.techs[icon] != nil || rs.nations[icon] != nil || rs.units[icon] != nil || rs.promotions[icon] != nil || rs.resources[icon] != nil { return icon }
    if let path = uncivNotificationIconPaths[icon] { return path }
    if rs.buildings[icon] != nil { return "BuildingIcons/" + icon }
    if rs.improvements[icon] != nil { return "ImprovementIcons/" + icon }
    return icon
}

/// Unciv Notification.addNotificationIconsTo -> NotificationIcon.getImage: an icon whose texture is missing (a server's
/// own "NotificationIcons/..." name a mod-less client lacks, say) is ImageGetter.getImage's fallback, the white dot
/// (`textureRegionDrawables[fileName] ?: textureRegionDrawables[whiteDotLocation]`, ImageGetter.kt:230-231) at the icon's size.
struct NotificationIconImage: View {
    let icon: String
    let rs: Ruleset
    let size: CGFloat
    var body: some View {
        let parts = notificationIconPath(icon, rs).split(separator: "/", maxSplits: 1).map(String.init)
        let name = parts.count == 2 ? parts[1] : icon, folder = parts.count == 2 ? parts[0] : "OtherIcons"
        if Art.shared.has(name, in: folder) { ArtIcon(name: name, folder: folder, size: size) }
        else { ArtIcon(name: "whiteDot", folder: "OtherIcons", size: size) }
    }
}

/// The order of Unciv NotificationIcon.getImage: ruleset objects (technology, nation, unit, promotion, resource) first,
/// then the constant's own path, and the plain texture path last.
func notificationIconPath(_ icon: String, _ rs: Ruleset) -> String {
    if icon.contains("/") { return icon }
    if rs.techs[icon] != nil || rs.nations[icon] != nil || rs.units[icon] != nil
        || rs.promotions[icon] != nil || rs.resources[icon] != nil {
        return notificationIconFolder(icon, rs) + "/" + icon
    }
    if let path = uncivNotificationIconPaths[icon] { return path }
    return notificationIconFolder(icon, rs) + "/" + icon
}

/// Unciv ICivilopediaText.isHiddenFromCivilopedia: an object the ruleset hides is not listed at all.
func isHiddenFromCivilopedia(_ uniques: [String]) -> Bool {
    uniques.contains { Unique($0).pattern == "Will not be displayed in Civilopedia" }
}

// MARK: - Promotions

struct PromotionSheet: View {
    @ObservedObject var controller: GameController
    @State private var statusShown: String? = nil   // Unciv: the status whose description is being shown
    @State private var saveUnitPromotion = false   // Unciv PromotionPickerScreen.saveUnitPromotion: unticked on every visit
    @State private var renaming = false   // Unciv: UnitRenamePopup over the picker, which is recreated when it closes
    var body: some View {
        let s = controller.state
        if let u = controller.promotionUnit {   // Unciv PromotionPickerScreen(unit): the overview's row, or the selected unit
            let canChangeState = controller.isMyTurn && !s.player.isSpectator
            // PromotionPickerScreen shows no name / XP subtitle: the unit's displayName is the description's first line
            ThemedSheet(L("Pick promotion"), subtitle: nil, onClose: { controller.showPromotions = false }) {
                // Unciv PromotionPickerScreen: "Choose name for [unit]" while the state may change
                if canChangeState {
                    Button(L("Choose name for [\(u.name)]")) { renaming = true }.buttonStyle(ThemedButtonStyle(compact: true))
                }
                // Unciv saveUnitPromotionForCity: inside one of our own non-puppet cities' territory
                if let city = s.owningCity(u.coord), city.civId == u.civId, !city.isPuppet {
                    Button { saveUnitPromotion.toggle() } label: { HStack(spacing: 6) { Image(systemName: saveUnitPromotion ? "checkmark.square.fill" : "square").foregroundStyle(Theme.gold); Text(L("Default promotions for [\(u.name)]")).font(Theme.caption) } }.buttonStyle(.uncivPlain)
                }
                // Unciv PromotionPickerScreen.addStatuses: temporary statuses with the turns they have left.
                if !u.statuses.isEmpty {
                    Panel(padding: 6) {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(u.statuses.sorted { $0.value < $1.value }, id: \.key) { name, left in
                                // Unciv PromotionPickerScreen.addStatuses: a status is a button that shows its rules text.
                                Button { statusShown = statusShown == name ? nil : name } label: {
                                    HStack(spacing: 6) { ArtIcon(name: name, folder: "PromotionIcons", fallback: "star", size: 18); InlineIcons.text(L("{\(name)}: \(left)⏳"), size: 12).font(Theme.caption).foregroundStyle(Theme.cream); Spacer() }
                                }.buttonStyle(.uncivPlain)
                                if statusShown == name, let d = controller.state.rs.promotions[name] {
                                    ForEach(d.uniques.filter(isPlayerFacing), id: \.self) { u in InlineIcons.text(FontRulesetIcons.showing { L(u) }, size: 10).font(Theme.small).foregroundStyle(Theme.creamDim).padding(.leading, 24) }
                                }
                            }
                        }
                    }
                }
                PromotionTreeView(controller: controller, unit: u, saveUnitPromotion: saveUnitPromotion)
            }
            // Unciv acceptPromotion recreates the picker, whose saveUnitPromotion starts unticked again
            .onChange(of: u.promotions.count) { _, _ in saveUnitPromotion = false }
            .overlay { if renaming { RenamePopup(title: L("Choose name for [\(u.name)]"), icon: .unit(u.name), initial: u.customName ?? L(u.name), validate: { _ in true }, onDone: { n in if let n { controller.renameUnit(n, unitId: u.id) }; renaming = false }) } }
        } else {
            ThemedSheet(L("Promote"), onClose: { controller.showPromotions = false }) { EmptyView() }   // never shown without a unit in Unciv
        }
    }
}

// MARK: - Victory progress

