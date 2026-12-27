// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI

/// Mirror of Unciv `ui/popups/UnitUpgradeMenu.kt`: what an upgrade costs, what the unit gains and loses, and the
/// two buttons - "Upgrade" and "Upgrade all [n] [unit] ([cost] gold)".
/// Unciv opens this menu even when the upgrade cannot be paid for or performed (`enable = false`): the benefits stay
/// on screen and only the buttons are disabled. Nothing here spends gold until a button is pressed.
struct UnitUpgradeMenuView: View {
    @ObservedObject var controller: GameController
    let unit: Unit
    /// The world screen closes through `controller.showUpgradeMenu`; the overview keeps its own presentation.
    var onClose: (() -> Void)? = nil
    /// The overview's icon opens the menu for its own upgrade action alone (UnitOverviewTabHelpers.kt:58-73: one
    /// UnitUpgradeMenu per action); the world screen passes nil and gets every action
    var onlyTarget: String? = nil
    @State private var shown = false   // Unciv UnitUpgradeMenu is an AnimatedMenuPopup: 0.33s fade and scale

    var body: some View {
        let s = controller.state
        // Unciv UnitUpgradeMenu shows one block per upgrade action, and the overview passes getUpgradeActionAnywhere.
        let targets = Self.upgradeTargets(s, unit).filter { onlyTarget == nil || $0.name == onlyTarget }
        ZStack {
            Color.black.opacity(shown ? 0.35 : 0).ignoresSafeArea().bleedIntoCutout().onTapGesture { guard !UserSettings.neverCloseByTapOutside else { return }; close() }
            Panel(highlighted: true) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(targets) { target in choiceBlock(s, target, Self.allUpgradableUnits(s, unit, to: target)) }
                        Button(L("Close")) { close() }.buttonStyle(ThemedButtonStyle(compact: true))
                            .onKey(KeySpec("Esc")) { close() }   // AnimatedMenuPopup: keyShortcuts.add(KeyCharAndCode.BACK) { close() } - no sound
                    }
                }
            }.frame(maxWidth: 440, maxHeight: 520)
            .scaleEffect(shown ? 1 : 0.01).opacity(shown ? 1 : 0)
        }
        .onAppear { withAnimation(.easeInOut(duration: 0.33)) { shown = true } }
    }

    /// One upgrade: Unciv's scrollable content (title + differences) over its fixed content (the buttons).
    @ViewBuilder
    private func choiceBlock(_ s: GameState, _ target: UnitDef, _ all: [Unit]) -> some View {
        let cost = s.upgradeCost(unit, to: target)
        let newResources = Self.newResourceRequirements(s, unit, to: target)
        let resourceText = newResources.map { "\($0.1) \(L($0.0))" }.joined(separator: ", ")
        // Unciv UnitActionsUpgrade builds the title with the gold cost and, when the new unit eats a resource the
        // old one did not, that requirement too.
        // (the button's tr() with its icons: the unit's portrait before its name)
        let title = FontRulesetIcons.showing { resourceText.isEmpty ? L("Upgrade to [\(target.name)] ([\(cost)] gold)")
                                                                    : L("Upgrade to [\(target.name)]\n([\(cost)] gold, [\(resourceText)])") }
        let canAct = controller.isMyTurn && Self.canPerform(s, unit, to: target)
        VStack(alignment: .leading, spacing: 6) {
            // Unciv BaseUnitDescriptions.getUpgradeInfoTable: the title carries the target unit's icon.
            HStack(spacing: 6) {
                ArtIcon(name: target.name, folder: "Units", fallback: "arrow.up.circle.fill", size: 30)
                InlineIcons.text(title, size: 15).font(Theme.heading(16)).foregroundStyle(Theme.gold).fixedSize(horizontal: false, vertical: true)
            }
            differences(s, target)
            // Unciv disables this button rather than hiding it, so the player can look before they can pay.
            // Unciv doUpgrade: `SoundPlayer.play(unitAction.uncivSound)`, then the action
            let upgrade = { perform { Audio.shared.playBesideButton("upgrade"); controller.upgradeUnit(unit.id, to: target) } }
            Button(L("Upgrade"), action: upgrade)
                .buttonStyle(ThemedButtonStyle(filled: true, compact: true)).disabled(!canAct)
                // Unciv getButton("Upgrade", KeyboardBinding.Upgrade) - one menu per upgrade there, so only a lone one takes the key
                // here; the key activates it with its Click (AnimatedMenuPopup.getButton's onActivation)
                .modifier(ActivationKey(binding: canAct && Self.upgradeTargets(s, unit).count == 1 ? "Upgrade" : nil, action: upgrade))
            // Unciv UnitUpgradeMenu.createFixedContent: "Upgrade all" appears only with more than one candidate for this
            // upgrade, and its cost and resource need are the single upgrade multiplied by that count.
            if all.count > 1 {
                let allCost = cost * all.count
                let allMissing = FontRulesetIcons.showing { Self.insufficientResourcesMessage(s, unit, newResources.map { ($0.0, $0.1 * all.count) }) }
                let insufficientGold = (s.civ(unit.civId)?.gold ?? 0) < Double(allCost)
                let upgradeAll = { perform { Audio.shared.playRepeated("upgrade", count: 2, besideButton: true); controller.upgradeAllLike(unit.id, to: target) } }   // doAllUpgrade: playRepeated (count = 2), then each unit's action
                Button(action: upgradeAll) { InlineIcons.text(FontRulesetIcons.showing { L("Upgrade all [\(all.count)] [\(unit.name)] ([\(allCost)] gold)") }, size: 13) }
                    .buttonStyle(ThemedButtonStyle(compact: true))
                    .disabled(!controller.isMyTurn || insufficientGold || !allMissing.isEmpty)
                    .modifier(ActivationKey(binding: !controller.isMyTurn || insufficientGold || !allMissing.isEmpty ? nil : "Upgrade All", action: upgradeAll))   // getButton(upgradeAllText, KeyboardBinding.UpgradeAll), its Click on the key
                if !allMissing.isEmpty {
                    InlineIcons.text(allMissing, size: 12).font(Theme.caption).foregroundStyle(Theme.danger)
                        .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity)
                }
            }
            Divider2()
        }
    }

    /// Unciv BaseUnitDescriptions.getUpgradeInfoTable: under the title, getDifferences' lines in their order - the cost
    /// and the abilities hidden to users left out; a resource no longer needed and a new free promotion carry their icon (link).
    @ViewBuilder
    private func differences(_ s: GameState, _ target: UnitDef) -> some View {
        let lines = ObjectDescriptions.unitDifferenceLines(unit.def, target, rs: s.rs)
        VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, l in
                HStack(alignment: .top, spacing: 4) {
                    if let icon = l.icon { ArtIcon(name: icon.name, folder: icon.folder, fallback: "star", size: 14) }
                    Text(l.text).font(Theme.small).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func close() {
        withAnimation(.easeInOut(duration: 0.33)) { shown = false }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.33) { if let onClose = onClose { onClose() } else { controller.showUpgradeMenu = false } }
    }

    /// Unciv UnitUpgradeMenu doUpgrade / doAllUpgrade: the menu's own unit, whichever unit the map has selected
    private func perform(_ action: () -> Void) {
        action()
        close()
    }
}

extension UnitUpgradeMenuView {
    /// Unciv UnitActionsUpgrade.getUpgradeActionAnywhere: every upgrade this unit may take, wherever it stands.
    /// Listed with `ignoreResources` exactly like Unciv, so a missing resource disables the button instead of
    /// hiding what the upgrade would give.
    static func upgradeTargets(_ s: GameState, _ unit: Unit) -> [UnitDef] {
        s.upgradeOptions(unit).filter { s.unitCanUpgrade(unit, to: $0, ignoreResources: true) }
    }

    /// Unciv UnitActionsUpgrade: whether the upgrade action exists (`action != null`) - inside our borders, with
    /// movement left, no "Cannot upgrade" unique (5.0.4, ad2ba56ff: an embarked unit may upgrade), resource requirements
    /// met, and the gold in the bank.
    static func canPerform(_ s: GameState, _ unit: Unit, to target: UnitDef) -> Bool {
        guard let tile = s.map[unit.coord], tile.ownerCivId == unit.civId, unit.hasMovement, !s.unitHasUnique(unit, "Cannot upgrade"),
              s.unitCanUpgrade(unit, to: target) else { return false }
        return (s.civ(unit.civId)?.gold ?? 0) >= Double(s.upgradeCost(unit, to: target))
    }

    /// Unciv UnitUpgradeMenu.allUpgradableUnits: the civ's units of this unit's type inside its borders, with movement
    /// left, not embarked, that could upgrade to `target` with the resources ignored - so a missing resource shows
    /// "Upgrade all" disabled with its "Need [n] more" line instead of hiding it.
    static func allUpgradableUnits(_ s: GameState, _ unit: Unit, to target: UnitDef) -> [Unit] {
        s.units(of: unit.civId).filter { u in
            u.def.name == unit.def.name && u.hasMovement && s.map[u.coord]?.ownerCivId == unit.civId && !s.isEmbarked(u)
                && s.unitCanUpgrade(u, to: target, ignoreResources: true)
        }
    }

    /// Unciv UnitActionsUpgrade `resourceRequirementsDelta`: what the new unit consumes beyond the old one, negative
    /// entries dropped, in the Counter's order (a key leaves it when its sum reaches zero and comes back at the end).
    static func newResourceRequirements(_ s: GameState, _ unit: Unit, to target: UnitDef) -> [(String, Int)] {
        let ctx = GameState.UniqueContext(civId: unit.civId, unit: unit)
        var delta: [(String, Int)] = []
        func add(_ r: String, _ n: Int) {
            if let i = delta.firstIndex(where: { $0.0 == r }) {
                if delta[i].1 + n == 0 { delta.remove(at: i) } else { delta[i].1 += n }
            } else if n != 0 { delta.append((r, n)) }
        }
        for (r, n) in s.resourceRequirementsPerTurnOrdered(requiredResource: unit.def.requiredResource, uniques: unit.def.uniqueObjects, ctx: ctx) { add(r, -n) }
        for (r, n) in s.resourceRequirementsPerTurnOrdered(requiredResource: target.requiredResource, uniques: target.uniqueObjects, ctx: ctx) { add(r, n) }
        return delta.filter { $0.1 > 0 }
    }

    /// Unciv UnitUpgradeMenu.getInsufficientResourcesMessage: "Need [n] more [resource]" per resource short, in the
    /// requirements' order - a "\n" before the first one and no separator between them, as its StringBuilder has it.
    static func insufficientResourcesMessage(_ s: GameState, _ unit: Unit, _ required: [(String, Int)]) -> String {
        guard !required.isEmpty else { return "" }
        let available = s.resourceCounts(unit.civId)
        var sb = ""
        for (name, amount) in required {
            let difference = amount - (available[name] ?? 0)
            if difference <= 0 { continue }
            if sb.isEmpty { sb += "\n" }
            sb += L("Need [\(difference)] more [\(name)]")
        }
        return sb
    }
}
