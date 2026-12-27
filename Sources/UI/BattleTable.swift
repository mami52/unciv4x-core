// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI

/// Unciv BattleTable / CityPresenter: strengths through Number.tr (`getAttackingStrength().tr() + attackIcon`)
fileprivate func trNum(_ n: Int) -> String { Translations.shared.numberTr(n) }

/// Unciv BattleTable (bottom bar): attacker vs defender, their strength, the named modifiers, the health both would keep, and an Attack button.
struct BattleTableView: View {
    @Environment(\.stageWidth) private var stageWidth
    /// Our modifier columns (140 each, a design of this port) cover the unit table's close button on the iPhone SE's
    /// stage (~700 wide at Small; other phones 730 and up); 12 narrower there (decided 19 Oct), the descriptions cut sooner
    private var modifierColumnWidth: CGFloat { stageWidth > 0 && stageWidth < 720 ? 128 : 140 }
    @ObservedObject var controller: GameController
    let attacker: Unit
    let target: HexCoord
    /// Unciv 4X's own: the strength modifiers folded away until asked for
    @State private var showModifiers = false
    /// The nuke's defender list's natural height, and how tall it may grow before it scrolls (a design of this port: some
    /// seven rows, which keeps the card and its NUKE button on a landscape phone's screen)
    @State private var nukeVictimsHeight: CGFloat = 0
    private static let nukeVictimsMaxHeight: CGFloat = 154

    /// Unciv BattleTable.update: a nuclear weapon draws simulateNuke, an air unit told to sweep draws simulateAirsweep, anything else simulateBattle.
    private var isNuke: Bool { attacker.def.uniqueObjects.contains { $0.pattern == "Nuclear weapon of Strength []" } }
    private var isAirSweep: Bool { attacker.def.isAir && controller.sweepMode }

    var body: some View {
        Group {
            if isNuke { nukeTable }
            else if isAirSweep { airSweepTable }
            else { battleTable }
        }
        // Unciv 4X's own card (20 Oct): dark and translucent, no white frame
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: Theme.R.card).fill(Color.black.opacity(0.62)))
        .overlay(RoundedRectangle(cornerRadius: Theme.R.card).stroke(Color.white.opacity(0.1), lineWidth: 0.5))
        .overlay(alignment: .topTrailing) {   // Unciv addRoundCloseButton: `isVisible = false` only - the target stays (BattleTable.kt:106-108)
            Button { controller.battleTableHidden = true } label: {
                Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).foregroundStyle(Theme.cream.opacity(0.8))
                    .frame(width: 16, height: 16).background(Circle().fill(Color.black.opacity(0.75)))
            }.offset(x: 5, y: -5)
        }
        .frame(maxWidth: 320)
    }

    /// Unciv BattleTable.update / simulateBattle: the defender is tryGetDefender's - TileView.getCombatant, the city on its
    /// centre, else the visible unit - and everything is weighed from the tileToAttackFrom of the first getAttackableEnemies
    /// entry for its tile (the unit's own tile when there is none).
    @ViewBuilder private var battleTable: some View {
        if let d = controller.visibleCombatant(at: target) { simulateBattle(controller.state, d) }
    }

    /// Unciv BattleTable.simulateBattle for a unit attacker.
    @ViewBuilder private func simulateBattle(_ s: GameState, _ d: Combatant) -> some View {
        let a: Combatant = .probe(attacker)
        let city = s.cCity(d)
        let defender: Unit? = d.isCity ? nil : s.cUnit(d)
        let from = controller.attackOrigins[target] ?? attacker.coord
        let preview = s.combatPreview(attacker: attacker, targetTile: target, resolving: false, attackFrom: from, shownDefender: d)
        let ranged = s.cIsRanged(a)
        // Unciv BattleTable.simulateBattle: the ranged icon for the defender only when both sides fight at range, and not
        // for a city or an embarked unit
        let attackIcon = ranged ? "‡" : "†"   // Fonts.rangedStrength / Fonts.strength
        let defenceIcon = ranged && s.cIsRanged(d) && !d.isCity && !(defender.map { s.isEmbarked($0) } ?? false) ? "‡" : "†"
        // Unciv: attacker.getAttackModifiers(defender, tileToAttackFrom); defender.getDefenceModifiers(...) unless a city
        let attackMods = s.getAttackModifiers(a, d, tileToAttackFrom: from).entries
        let defenceMods = d.isCity ? [] : s.getDefenceModifiers(a, d, tileToAttackFrom: from).entries
        // Unciv 4X's own layout (20 Oct): the two sides facing each other with their final strengths large (the base
        // strength small beside it once a modifier applies), the health bars and losses under them, and the modifiers
        // folded behind a small button beside Attack - Unciv lists every modifier in two columns
        let hasMods = !attackMods.isEmpty || !defenceMods.isEmpty
        let aBase = s.combatantAttackingStrength(a, defender: d), dBase = s.combatantDefendingStrength(d, attacker: a)
        let aFinal = Stats.roundToInt(Double(s.getAttackingStrength(a, d, tileToAttackFrom: from)))
        let dFinal = Stats.roundToInt(Double(s.getDefendingStrength(a, d, tileToAttackFrom: from)))
        VStack(spacing: 6) {
            // Unciv ICombatant.getName: a unit's name (not the one the player gave it), a city's name
            HStack(alignment: .center, spacing: 10) {
                side(name: attacker.name, icon: attacker.name, civ: s.civ(attacker.civId))
                Spacer(minLength: 4)
                // Unciv BattleTable: ICombatant.getAttackingStrength / getDefendingStrength before any modifier, and once
                // one applies getFinalAttackingStrength / getFinalDefendingStrength from the same tile, roundToInt
                strength(hasMods ? aFinal : aBase, base: hasMods ? aBase : nil, icon: attackIcon)
                Text("vs").font(Theme.font(.xs, weight: .medium)).foregroundStyle(Theme.creamDim)
                strength(hasMods ? dFinal : dBase, base: hasMods ? dBase : nil, icon: defenceIcon)
                Spacer(minLength: 4)
                if let c = city { side(name: c.name, icon: "", civ: s.civ(c.civId)) }
                else if let du = defender { side(name: du.name, icon: du.name, civ: s.civ(du.civId)) }
            }
            if let p = preview {
                // Unciv BattleTable, from Battle.addXp: ForeignMapUnitView.hasReachedMaxXPFromBarbarians is
                // promotions.totalXpProduced() >= maxXPfromBarbarians - the XP spent on promotions counts too
                if s.civ(s.cCivId(d))?.isBarbarian == true, attacker.totalXpProduced >= s.rs.constants.maxXPfromBarbarians {
                    Text(L("Cannot gain more XP from Barbarians")).font(Theme.font(.xs)).foregroundStyle(Theme.creamDim)
                }
                // Unciv BattleTable: melee attacks on a civilian or a defeated city show the outcome instead of damage.
                // `defenderIsCivilian` needs a MapUnitCombatantView - on a city centre the defender is the city, whatever
                // civilian stands inside.
                let defenderIsCivilian = s.cIsCivilian(d)
                if !ranged && (defenderIsCivilian || (d.isCity && s.cIsDefeated(d))) {
                    let defeatedText = !defenderIsCivilian ? "Occupied!" : ((defender.map { s.unitHasUnique($0, "Uncapturable") } ?? false) ? "" : "Captured!")
                    if !defeatedText.isEmpty { Text(L(defeatedText)).font(Theme.font(.s, weight: .semibold)).foregroundStyle(Theme.gold) }
                }
                else {
                    if !d.isCity && p.hasExtraRangedAttack { Text(L("Will perform an extra ranged attack")).font(Theme.font(.xs)).foregroundStyle(Theme.creamDim) }
                    // Unciv BattleTable: calculateDamageTo…(randomnessFactor 1f / 0f), capped at the remaining health;
                    // the average is `values.average().roundToInt()` of the two capped losses
                    let aHealth = attacker.health, dHealth = s.cHealth(d)
                    let dMaxHealth = city.map { s.cityMaxHealth($0) } ?? 100   // ICombatant.getMaxHealth
                    let dMax = min(dHealth, p.maxDamageToDefender), dMin = min(dHealth, p.minDamageToDefender)
                    let aMax = min(aHealth, p.maxDamageToAttacker), aMin = min(aHealth, p.minDamageToAttacker)
                    let aAvg = Stats.roundToInt(Double(aMin + aMax) / 2), dAvg = Stats.roundToInt(Double(dMin + dMax) / 2)
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            healthBar(max: 100, current: aHealth, minLeft: aHealth - aMax, maxLeft: aHealth - aMin)
                            Text(L(aMax == 0 ? "\(aHealth)" : aMin == aMax ? "\(aHealth) → \(aHealth - aMax) (\(aAvg))" : "\(aHealth) → \(aHealth - aMax)-\(aHealth - aMin) (~\(aAvg))")).font(Theme.font(.xs, weight: .medium)).foregroundStyle(Theme.creamDim)
                        }
                        VStack(alignment: .trailing, spacing: 2) {
                            healthBar(max: dMaxHealth, current: dHealth, minLeft: dHealth - dMax, maxLeft: dHealth - dMin, mirror: true)
                            Text(L(dMin == dMax ? "\(dHealth) → \(dHealth - dMax) (\(dAvg))" : "\(dHealth) → \(dHealth - dMax)-\(dHealth - dMin) (~\(dAvg))")).font(Theme.font(.xs, weight: .medium)).foregroundStyle(Theme.creamDim)
                        }
                    }
                }
            }
            if showModifiers && hasMods {
                HStack(alignment: .top, spacing: 8) {
                    modifiers(attackMods)
                    if !defenceMods.isEmpty { modifiers(defenceMods) } else { Spacer().frame(width: 100) }
                }
                .transition(.opacity)
            }
            HStack(spacing: 8) {
                if hasMods {
                    Button { withAnimation(.easeOut(duration: 0.15)) { showModifiers.toggle() } } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "slider.horizontal.3").font(.system(size: 10, weight: .semibold))
                            Text("\(attackMods.count + defenceMods.count)").font(Theme.font(.xs, weight: .semibold))
                            Image(systemName: showModifiers ? "chevron.up" : "chevron.down").font(.system(size: 8, weight: .bold))
                        }
                        .foregroundStyle(Theme.creamDim)
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(Capsule().fill(Color.white.opacity(0.08)))
                    }.buttonStyle(.uncivPlain)
                }
                Spacer(minLength: 0)
                // Unciv BattleTable: the attack button only `if (worldScreen.canChangeState)` (isPlayersTurn && !spectator, BattleTable.kt:283,
                // WorldScreen.kt:130) - not there at all otherwise (another's turn, the next turn being played, a spectator)
                if controller.isMyTurn && !controller.isProcessing && !controller.state.player.isSpectator {
                    Button(L("Attack")) { controller.pendingMove = nil; controller.attackBattleTarget(fromAttackButton: true) }   // Unciv BattleTable: the overlay was one of attacking
                        // Unciv BattleTable: without an attackableTileView (attacker.canAttack() and getAttackableEnemies) the button is greyed out
                        .buttonStyle(ThemedButtonStyle(destructive: true, compact: true)).disabled(!controller.attackable.contains(target))
                }
            }
        }
    }

    /// One side of the fight: the portrait (a unit's icon on its civ's colour, a city's nation portrait - BattleTable.getIcon)
    /// with the name small under it
    private func side(name: String, icon: String, civ: Civilization?) -> some View {
        VStack(spacing: 2) {
            if !icon.isEmpty {
                ZStack {
                    Circle().fill(civ?.nationDef.map { Color(uiColor: UIColor(rgb: $0.outerColor)) } ?? .gray)
                    ArtIcon(name: icon, folder: "UnitIcons", fallback: "person.fill", size: 18)
                }.frame(width: 26, height: 26)
            } else if let c = civ { NationBadge(nation: c.nationDef, size: 26) }
            // Unciv 5.0.5 (96c3eed8f) BattleTable.createCombatantHeader: the civ's name above the unit's or city's, left
            // out when the two are the same (a city-state's city)
            if let c = civ, c.nation != name { Text(verbatim: L(c.nation)).font(Theme.font(.xs)).foregroundStyle(Theme.creamDim).lineLimit(1).minimumScaleFactor(0.85).frame(minWidth: 48, maxWidth: 70) }
            Text(verbatim: L(name)).font(Theme.font(.xs, weight: .semibold)).foregroundStyle(Theme.cream).lineLimit(2).minimumScaleFactor(0.85).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true).frame(minWidth: 48, maxWidth: 70)
        }
    }

    /// A side's strength large, its base strength small and struck through before it when a modifier changed it
    private func strength(_ value: Int, base: Int?, icon: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            if let base, base != value { Text(trNum(base)).font(Theme.font(.xs, weight: .medium)).foregroundStyle(Theme.creamDim).strikethrough(color: Theme.creamDim) }
            InlineIcons.text(trNum(value) + icon, size: 14).font(Theme.font(.xl, weight: .bold)).foregroundStyle(Theme.cream)
        }
        .fixedSize().layoutPriority(1)   // the numbers never shorten; a long unit name wraps instead
    }

    /// Unciv BattleTable.simulateNuke: the attacker over every combatant inside the blast radius the player can see,
    /// and a NUKE button mayUseNuke may grey out.
    @ViewBuilder private var nukeTable: some View {
        let s = controller.state
        let victims = nukeVictims(s)
        VStack(spacing: 5) {
            // Unciv BattleTable.simulateNuke: the attacker's name in one cell, the defenders' a column in the next, then
            // `addSeparator().pad(0f)` (BattleTable.kt:356-376)
            HStack(alignment: .top, spacing: 8) {
                combatant(name: attacker.name, icon: attacker.name, folder: "UnitIcons", civ: s.civ(attacker.civId))   // ICombatant.getName
                // Unciv tryGetDefenderAtTile(includeFriendly = true): friend and foe alike are listed under the blast,
                // left-aligned in a scroll pane since 4.22.18 (245d6d2d8, createModifiersScroll(defenderRows, leftAligned =
                // true)) so a huge blast radius cannot push the NUKE button off-screen (BattleTable.update clamps the table
                // to the stage and the pane gives way). Ours scrolls once the list is taller than nukeVictimsMaxHeight.
                ScrollView(.vertical, showsIndicators: true) {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(Array(victims.enumerated()), id: \.offset) { _, v in
                            combatant(name: v.name, icon: v.icon, folder: "UnitIcons", civ: s.civ(v.civId))
                        }
                    }
                    .background(GeometryReader { g in Color.clear.preference(key: NukeVictimsHeightKey.self, value: g.size.height) })
                }
                .frame(height: min(nukeVictimsHeight, Self.nukeVictimsMaxHeight))
                .onPreferenceChange(NukeVictimsHeightKey.self) { nukeVictimsHeight = $0 }
            }
            Rectangle().fill(Theme.goldDim).frame(width: 220, height: 1)
            Button(L("NUKE")) { controller.pendingMove = nil; controller.attackBattleTarget() }
                // Unciv BattleTable.simulateNuke: `!isPlayersTurn || !attackerView.canAttack() || !canNuke` greys the button
                // out - MapUnit.canAttack is false without movement left (hasMovement), then attacksThisTurn < maxAttacksPerTurn;
                // mayUseNuke refuses a civ we may not attack
                .buttonStyle(ThemedButtonStyle(destructive: true, compact: true))
                .disabled(!controller.isMyTurn || controller.state.player.isSpectator || controller.isProcessing || attacker.movementLeft <= 0 || attacker.attacksThisTurn >= 1 + s.extraAttacks(of: attacker) || !s.mayUseNuke(attacker, target: target))
        }
    }

    /// Unciv BattleTable.simulateAirsweep: what the sweep will meet is unknown ("???"), so only our own strength,
    /// the air-sweep modifiers and two untouched health bars are shown.
    @ViewBuilder private var airSweepTable: some View {
        let s = controller.state
        let ctx = GameState.UniqueContext(civId: attacker.civId, unit: attacker, tile: s.map[attacker.coord], attacking: true)
        let base = s.unitAttackingStrength(attacker, ranged: attacker.def.isRanged, uniques: attacker.promotionUniques + s.civUniques(attacker.civId), ctx: ctx)
        // Unciv BattleDamage.getAirSweepAttackModifiers
        let mods = attacker.promotionUniques.filter { $0.pattern == "[]% Strength when performing Air Sweep" }.map { ($0.text, $0.int(0)) }
        VStack(spacing: 5) {
            HStack(spacing: 8) {
                combatant(name: attacker.name, icon: attacker.name, folder: "UnitIcons", civ: s.civ(attacker.civId))   // ICombatant.getName
                Text("???").font(Theme.caption.bold())
            }
            // Unciv BattleTable.simulateAirsweep: `addSeparator().pad(0f)` under the names (BattleTable.kt:430)
            Rectangle().fill(Theme.goldDim).frame(width: 220, height: 1)
            HStack(spacing: 12) {
                InlineIcons.text(trNum(Int(base.rounded())) + "‡", size: 12).font(Theme.caption.bold())
                InlineIcons.text("???‡", size: 12).font(Theme.caption.bold())
            }
            HStack(alignment: .top, spacing: 8) {
                modifiers(mods)
                Spacer().frame(width: 100)
            }
            HStack(spacing: 12) {
                healthBar(max: 100, current: attacker.health, minLeft: attacker.health, maxLeft: attacker.health)
                healthBar(max: 100, current: 100, minLeft: 100, maxLeft: 100, mirror: true)
            }
            Button(L("Air Sweep")) { controller.pendingMove = nil; controller.attackBattleTarget() }
                .buttonStyle(ThemedButtonStyle(destructive: true, compact: true))
                .disabled(!controller.isMyTurn || controller.state.player.isSpectator || controller.isProcessing || !s.canAirSweep(attacker, target))
        }
    }

    /// Unciv BattleTable.simulateNuke: TileView.getVisibleTilesInDistance(blastRadius) - the EXPLORED tiles of the blast, in
    /// getTilesInDistance order - each contributing tryGetDefenderAtTile(includeFriendly = true): TileView.getCombatant, the
    /// city on its centre, else the unit the player can see there (never an undetected submarine).
    private func nukeVictims(_ s: GameState) -> [(name: String, icon: String, civId: Int)] {
        let radius = attacker.def.uniqueObjects.first { $0.pattern == "Blast radius []" }?.int(0) ?? s.nuclearBlastRadiusDefault
        return s.map.tilesWithin(target, radius: radius).compactMap { c -> (name: String, icon: String, civId: Int)? in
            guard let d = controller.visibleCombatant(at: c) else { return nil }
            if let city = s.cCity(d) { return (name: city.name, icon: "", civId: city.civId) }
            guard let u = s.cUnit(d) else { return nil }
            return (name: u.name, icon: u.name, civId: u.civId)   // ICombatant.getName
        }
    }

    private func combatant(name: String, icon: String, folder: String, civ: Civilization?) -> some View {
        HStack(spacing: 4) {
            // Unciv BattleTable.getIcon: a unit's UnitIconGroup - its icon on a circle of its civ's colour - and a city's
            // nation portrait, one icon either way (BattleTable.kt:138-140)
            if !icon.isEmpty {
                ZStack {
                    Circle().fill(civ?.nationDef.map { Color(uiColor: UIColor(rgb: $0.outerColor)) } ?? .gray)
                    ArtIcon(name: icon, folder: folder, fallback: "person.fill", size: 14)
                }.frame(width: 20, height: 20)
            } else if let c = civ { NationBadge(nation: c.nationDef, size: 20) }
            // Unciv 5.0.5 (96c3eed8f) createCombatantHeader: civ name over combatant name, one line when they match
            VStack(alignment: .leading, spacing: 0) {
                if let c = civ, c.nation != name { Text(verbatim: L(c.nation)).font(Theme.font(.xs)).foregroundStyle(Theme.creamDim).lineLimit(1) }
                Text(verbatim: L(name)).font(Theme.caption.bold()).lineLimit(1)
            }
        }
    }
    private func modifiers(_ list: [(String, Int)]) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            ForEach(Array(list.enumerated()), id: \.offset) { _, m in
                HStack(spacing: 3) {
                    // Unciv BattleTable.getModifierTable: a green ⬆ or red ⬇ first, then "{percentage} {description}" in
                    // the label colour (BattleTable.kt:148-154)
                    Image(systemName: m.1 > 0 ? "arrowtriangle.up.fill" : "arrowtriangle.down.fill").font(.system(size: 7, weight: .bold)).foregroundStyle(m.1 > 0 ? Theme.good : Theme.danger)
                    // the description's tr() with its icons: "vs [X]" for a "vs X" key, the key itself otherwise
                    InlineIcons.text((m.1 > 0 ? "+\(m.1)% " : "\(m.1)% ") + FontRulesetIcons.showing { L(m.0.hasPrefix("vs ") ? "vs [\(m.0.dropFirst(3))]" : m.0) }, size: 9).font(Theme.font(.xs)).lineLimit(1)
                }
            }
        }.frame(width: modifierColumnWidth, alignment: .leading)
    }
    /// Unciv BattleTableHelpers.getHealthBar
    private func healthBar(max: Int, current: Int, minLeft: Int, maxLeft: Int, mirror: Bool = false) -> some View {
        BattleHealthBar(maxHealth: max, currentHealth: current, maxRemaining: maxLeft, minRemaining: minLeft, forDefender: mirror)
    }
}

/// Unciv BattleTableHelpers.getHealthBar: 120 wide and 4 high - green what surely remains, orange what may be lost
/// (flashing to firebrick and back every 0.7s with continuous rendering), firebrick the sure loss, charcoal the
/// health already missing; the defender's bar is mirrored. The green part starts out covering the health the
/// unit has now and shrinks to what surely remains over 0.5s (for the defender it also slides back into place).
struct BattleHealthBar: View {
    let maxHealth: Int, currentHealth: Int, maxRemaining: Int, minRemaining: Int, forDefender: Bool
    @State private var shrunk = false
    @State private var pulse = false
    private static let firebrick = Color(red: 178 / 255, green: 34 / 255, blue: 34 / 255)
    private static let charcoal = Color(red: 0x11 / 255, green: 0x11 / 255, blue: 0x11 / 255)   // ImageGetter.CHARCOAL
    private static let total: CGFloat = 120
    private func width(_ amount: Int) -> CGFloat { Swift.min(Self.total, Swift.max(0, Self.total * CGFloat(amount) / CGFloat(maxHealth))) }
    var body: some View {
        let green = width(minRemaining)
        let decrease = CGFloat(currentHealth - minRemaining) * Self.total / 100   // Unciv divides by 100 here
        let orange: Color = UserSettings.continuousRendering && pulse ? Self.firebrick : Color.orange
        HStack(spacing: 0) {
            if forDefender {
                Rectangle().fill(Self.charcoal).frame(width: width(maxHealth - currentHealth))
                Rectangle().fill(Self.firebrick).frame(width: width(currentHealth - maxRemaining))
                Rectangle().fill(orange).frame(width: width(maxRemaining - minRemaining))
                Rectangle().fill(Color.green).frame(width: green)
            } else {
                Rectangle().fill(Color.green).frame(width: green)
                Rectangle().fill(orange).frame(width: width(maxRemaining - minRemaining))
                Rectangle().fill(Self.firebrick).frame(width: width(currentHealth - maxRemaining))
                Rectangle().fill(Self.charcoal).frame(width: width(maxHealth - currentHealth))
            }
        }
        .frame(height: 4)
        // remainingHealthDot.toFront(): the animated green lies over its neighbours
        .overlay(alignment: forDefender ? .trailing : .leading) {
            Rectangle().fill(Color.green).frame(width: Swift.max(0, green + (shrunk ? 0 : decrease)), height: 4)
        }
        .onAppear {
            withAnimation(.linear(duration: 0.5)) { shrunk = true }
            if UserSettings.continuousRendering { withAnimation(.linear(duration: 0.7).repeatForever(autoreverses: true)) { pulse = true } }
        }
    }
}

/// Unciv CityPresenter: the selected city's name (with health when damaged), Strength and Bombard strength
struct CityPanel: View {
    @ObservedObject var controller: GameController
    let city: City
    var body: some View {
        let s = controller.state
        VStack(alignment: .leading, spacing: 4) {
            // Unciv UnitTable: the idle buttons on either side of the city's name too
            HStack(spacing: 6) {
                IdleUnitArrow(controller: controller, previous: true)
                Button { if controller.isMyTurn && city.civId == s.playerId { controller.showRenameCity = true } } label: { Text(city.health < s.cityMaxHealth(city) ? "\(L(city.name)) (\(city.health))" : L(city.name)).font(Theme.caption.bold()) }.buttonStyle(.uncivPlain)
                IdleUnitArrow(controller: controller, previous: false)
            }
            HStack { Text(L("Strength")).font(Theme.small); Spacer(); Text(trNum(Int(s.cityStrength(city).rounded()))).font(Theme.small.bold()) }
            HStack { Text(L("Bombard strength")).font(Theme.small); Spacer(); Text(trNum(Int((s.cityStrength(city, attacking: true) * 0.75).rounded()))).font(Theme.small.bold()) }
        }
        .padding(8).notNarrowerThanContent(190)   // 190 wide, more where the arrows and the name need it
        .glassCard(radius: 14)   // Unciv 4X's own glass card (20 Oct)
        // Unciv UnitTable: a tap on the table centres the map on the city (CityPresenter.position; setCenterPosition,
        // selectUnit = false)
        .contentShape(Rectangle())
        .onTapGesture { controller.setCenterPosition(city.coord, selectUnit: false); controller.refresh(full: false) }
        .overlay(alignment: .topTrailing) { Button { controller.selectedCityId = nil; controller.battleTarget = nil; controller.refresh(full: false) } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.gold) }.offset(x: 6, y: -6) }
    }
}

/// Unciv BattleTable.update with a selected city: simulateBattle(cityCombatant, defender, attacker.getTile()) against
/// tryGetDefender - TileView.getCombatant, the visible unit (a city is no target) - and a Bombard button.
struct CityBattleTableView: View {
    @Environment(\.stageWidth) private var stageWidth
    /// Our modifier columns (140 each, a design of this port) cover the unit table's close button on the iPhone SE's
    /// stage (~700 wide at Small; other phones 730 and up); 12 narrower there (decided 19 Oct), the descriptions cut sooner
    private var modifierColumnWidth: CGFloat { stageWidth > 0 && stageWidth < 720 ? 128 : 140 }
    @ObservedObject var controller: GameController
    let city: City
    let target: HexCoord
    var body: some View {
        let s = controller.state
        VStack(spacing: 5) {
            if let d = controller.visibleCombatant(at: target), !d.isCity { simulateBattle(s, d) }
            // Unciv BattleTable: attackableTileView only when the city can attack and the tile is bombardable
            // (the same `if (worldScreen.canChangeState)` as Attack, BattleTable.kt:283)
            if controller.isMyTurn && !controller.isProcessing && !controller.state.player.isSpectator {
                Button(L("Bombard")) { controller.bombardBattleTarget() }
                    .buttonStyle(ThemedButtonStyle(destructive: true, compact: true)).disabled(!controller.attackable.contains(target))
            }
        }
        // Unciv 4X's own card (20 Oct): dark and translucent, no white frame
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: Theme.R.card).fill(Color.black.opacity(0.62)))
        .overlay(RoundedRectangle(cornerRadius: Theme.R.card).stroke(Color.white.opacity(0.1), lineWidth: 0.5))
        .overlay(alignment: .topTrailing) {   // Unciv addRoundCloseButton: `isVisible = false` only - the target stays (BattleTable.kt:106-108)
            Button { controller.battleTableHidden = true } label: {
                Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).foregroundStyle(Theme.cream.opacity(0.8))
                    .frame(width: 16, height: 16).background(Circle().fill(Color.black.opacity(0.75)))
            }.offset(x: 5, y: -5)
        }
        .frame(maxWidth: 320)
    }

    /// Unciv BattleTable.simulateBattle for a city attacker: the same BattleDamage calls as for a unit, from the city's
    /// own tile. A city is ranged, so there is never an outcome line or return fire, and no extra-ranged-attack or
    /// barbarian-XP note (those need a MapUnitCombatantView attacker).
    @ViewBuilder private func simulateBattle(_ s: GameState, _ d: Combatant) -> some View {
        let a: Combatant = .city(city.id)
        let from = city.coord
        let defender = s.cUnit(d)
        // Unciv: the ranged icon for the defender when it is ranged and not embarked (a city always attacks at range)
        let defenceIcon = s.cIsRanged(d) && !(defender.map { s.isEmbarked($0) } ?? false) ? "‡" : "†"
        let attackMods = s.getAttackModifiers(a, d, tileToAttackFrom: from).entries
        let defenceMods = s.getDefenceModifiers(a, d, tileToAttackFrom: from).entries
        HStack(spacing: 8) {
            // Unciv 5.0.5 (96c3eed8f) createCombatantHeader: each side's civ name above its own, unless they are the same
            VStack(spacing: 0) {
                if let c = s.civ(city.civId), c.nation != city.name { Text(verbatim: L(c.nation)).font(Theme.font(.xs)).foregroundStyle(Theme.creamDim).lineLimit(1) }
                Text(verbatim: L(city.name)).font(Theme.caption.bold())   // Unciv getCombatantName().toLabel()
            }
            if let du = defender {
                VStack(spacing: 0) {
                    if let c = s.civ(du.civId), c.nation != du.name { Text(verbatim: L(c.nation)).font(Theme.font(.xs)).foregroundStyle(Theme.creamDim).lineLimit(1) }
                    Text(verbatim: L(du.name)).font(Theme.caption.bold()).lineLimit(1)   // ICombatant.getName
                }
            }
        }
        // Unciv BattleTable.simulateBattle: `addSeparator().pad(0f)` under the two names (BattleTable.kt:190)
        Rectangle().fill(Theme.goldDim).frame(width: 220, height: 1)
        // Unciv BattleTable: raw strength on top (CityCombatant.getAttackingStrength, the defender's getDefendingStrength),
        // the named modifiers under it, and once any applies the strength they add up to below
        HStack(spacing: 12) {
            InlineIcons.text(trNum(s.combatantAttackingStrength(a, defender: d)) + "‡", size: 12).font(Theme.caption.bold())
            InlineIcons.text(trNum(s.combatantDefendingStrength(d, attacker: a)) + defenceIcon, size: 12).font(Theme.caption.bold())
        }
        HStack(alignment: .top, spacing: 8) {
            if !attackMods.isEmpty { modifiers(attackMods) } else { Spacer().frame(width: 100) }
            if !defenceMods.isEmpty { modifiers(defenceMods) } else { Spacer().frame(width: 100) }
        }
        if !attackMods.isEmpty || !defenceMods.isEmpty {
            Rectangle().fill(Theme.goldDim).frame(width: 220, height: 1)
            HStack(spacing: 12) {
                InlineIcons.text(trNum(Stats.roundToInt(Double(s.getAttackingStrength(a, d, tileToAttackFrom: from)))) + "‡", size: 12).font(Theme.caption.bold())
                InlineIcons.text(trNum(Stats.roundToInt(Double(s.getDefendingStrength(a, d, tileToAttackFrom: from)))) + defenceIcon, size: 12).font(Theme.caption.bold())
            }
        }
        // Unciv BattleTable: calculateDamageToDefender / calculateDamageToAttacker with randomnessFactor 1f and 0f, capped
        // at the remaining health; the average is `values.average().roundToInt()`
        let aHealth = city.health, dHealth = s.cHealth(d)
        let aMax = min(aHealth, s.calculateDamageToAttacker(a, d, tileToAttackFrom: from, randomnessFactor: 1))
        let aMin = min(aHealth, s.calculateDamageToAttacker(a, d, tileToAttackFrom: from, randomnessFactor: 0))
        let dMax = min(dHealth, s.calculateDamageToDefender(a, d, tileToAttackFrom: from, randomnessFactor: 1))
        let dMin = min(dHealth, s.calculateDamageToDefender(a, d, tileToAttackFrom: from, randomnessFactor: 0))
        let aAvg = Stats.roundToInt(Double(aMin + aMax) / 2), dAvg = Stats.roundToInt(Double(dMin + dMax) / 2)
        HStack(spacing: 12) {
            BattleHealthBar(maxHealth: s.cityMaxHealth(city), currentHealth: aHealth, maxRemaining: aHealth - aMin, minRemaining: aHealth - aMax, forDefender: false)
            BattleHealthBar(maxHealth: 100, currentHealth: dHealth, maxRemaining: dHealth - dMin, minRemaining: dHealth - dMax, forDefender: true)
        }
        HStack(spacing: 12) {
            Text(L(aMax == 0 ? "\(aHealth)" : aMin == aMax ? "\(aHealth) → \(aHealth - aMax) (\(aAvg))" : "\(aHealth) → \(aHealth - aMax)-\(aHealth - aMin) (~\(aAvg))")).font(Theme.small)
            Text(L(dMin == dMax ? "\(dHealth) → \(dHealth - dMax) (\(dAvg))" : "\(dHealth) → \(dHealth - dMax)-\(dHealth - dMin) (~\(dAvg))")).font(Theme.small)
        }
    }

    private func modifiers(_ list: [(String, Int)]) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            ForEach(Array(list.enumerated()), id: \.offset) { _, m in
                HStack(spacing: 3) {
                    // Unciv BattleTable.getModifierTable: a green ⬆ or red ⬇ first, then "{percentage} {description}" in
                    // the label colour (BattleTable.kt:148-154)
                    Image(systemName: m.1 > 0 ? "arrowtriangle.up.fill" : "arrowtriangle.down.fill").font(.system(size: 7, weight: .bold)).foregroundStyle(m.1 > 0 ? Theme.good : Theme.danger)
                    // the description's tr() with its icons: "vs [X]" for a "vs X" key, the key itself otherwise
                    InlineIcons.text((m.1 > 0 ? "+\(m.1)% " : "\(m.1)% ") + FontRulesetIcons.showing { L(m.0.hasPrefix("vs ") ? "vs [\(m.0.dropFirst(3))]" : m.0) }, size: 9).font(Theme.font(.xs)).lineLimit(1)
                }
            }
        }.frame(width: modifierColumnWidth, alignment: .leading)
    }
}

/// BattleTableView's nuke defender list: its natural height, so its scroll pane is only as tall as the rows need
private struct NukeVictimsHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}
