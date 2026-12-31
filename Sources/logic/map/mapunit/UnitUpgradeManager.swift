// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
/// Mirror of Unciv `logic/map/mapunit/UnitUpgradeManager.kt`: what a unit may become, and what that costs.
extension GameState {
    /// Unciv UnitActionsUpgrade: only the direct `upgradesTo` (or the nation's equivalent of it); obsolescence of the
    /// target is ignored, but its tech must be known.
    /// Unciv UnitActionsUpgrade.getUpgradeActions: "Can upgrade to []" uniques first, then upgradesTo, each as the civ's equivalent unit
    func upgradeOptions(_ unit: Unit) -> [UnitDef] {
        guard civ(unit.civId) != nil else { return [] }
        let ctx = UniqueContext(civId: unit.civId, unit: unit)
        // Unciv 4.22.15 UnitUpgradeManager.getUpgrades (non-special): the CanUpgrade uniques, then upgradesTo, each
        // `unit.civ.getEquivalentUnit(name)` (uniqueTo read as a civ filter, the replaces chain followed)
        var names = unit.def.uniqueObjects.filter { $0.pattern == "Can upgrade to []" && conditionalsHold($0, ctx) }.map { $0.param(0) }
        if let base = unit.def.upgradesTo { names.append(base) }
        return names.compactMap { rs.units[$0] }.map { equivalentUnit(unit.civId, $0) }
    }

    /// Unciv UnitUpgradeManager.canUpgrade: rejection reasons with the old unit's resources credited, ignoring construction-only and obsolete reasons
    func unitCanUpgrade(_ unit: Unit, to target: UnitDef, ignoreRequirements: Bool = false, ignoreResources: Bool = false) -> Bool {
        guard unit.name != target.name else { return false }
        let credit = resourceRequirementsPerTurn(requiredResource: unit.def.requiredResource, uniques: unit.def.uniqueObjects, ctx: UniqueContext(civId: unit.civId, unit: unit))
        var reasons = unitRejections(target, civId: unit.civId, city: nil, additionalResources: credit).filter { !["Unbuildable", "CannotBeBuilt", "CanOnlyBeBuiltInSpecificCities", "Obsoleted"].contains($0.type) }
        if ignoreRequirements { reasons.removeAll { ["Obsoleted", "RequiresTech", "RequiresPolicy", "MorePolicyBranches", "RequiresBuildingInSomeCity"].contains($0.type) } }
        if ignoreResources { reasons.removeAll { $0.type == "ConsumesResources" } }
        return reasons.isEmpty
    }

    /// The upgrade the unit panel offers: the first option in Unciv's order that the unit can upgrade to
    func upgradeTarget(_ unit: Unit, free: Bool = false) -> UnitDef? {
        upgradeOptions(unit).first { unitCanUpgrade(unit, to: $0, ignoreRequirements: free, ignoreResources: free) }
    }

    /// Unciv UnitUpgradeManager.getCostOfUpgrade: (10 + 2 × Δproduction) × civ modifiers × speed, rounded down to 5.
    /// All in Kotlin Float, as there: the constants are Floats, `toPercent()` is (100 + x) / 100f, `pow` is
    /// Math.pow of the two Floats rounded back to Float. In Double, Professional Army's -33% made 1 - 0.33 =
    /// 0.66999…, and a 1000-gold upgrade came out 665 instead of 670.
    func upgradeCost(_ unit: Unit, to target: UnitDef) -> Int {
        let k = rs.constants
        var civModifier: Float = 1
        let ctx = UniqueContext(civId: unit.civId, unit: unit, tile: map[unit.coord])
        for u in civUniques(unit.civId) where u.pattern == "[]% Gold cost of upgrading" && conditionalsHold(u, ctx) { civModifier *= Float(100 + u.double(0)) / 100 }
        var cost = Float(k.unitUpgradeCostBase)
        cost += max(0, Float(k.unitUpgradeCostPerProduction) * Float(target.cost - unit.def.cost))
        if let era = rs.era(named: target.requiredTech.flatMap { rs.techs[$0]?.era } ?? "") { cost *= 1 + Float(rs.eraIndex(era.name)) * Float(k.unitUpgradeCostEraMultiplier) }
        cost = Float(pow(Double(cost * civModifier), Double(Float(k.unitUpgradeCostExponent))))
        cost *= Float(speed.modifier)
        return GameState.roundedUpgradeCost(cost, roundTo: k.unitUpgradeCostRoundTo)
    }
    /// Unciv's `goldCostOfUpgrade += (cost / constants.roundTo).toInt() * constants.roundTo` (UnitUpgradeManager.kt:73) in
    /// Kotlin Ints: Float.toInt saturates (a NaN is 0) and the product wraps at 32 bits - a mod's `"roundTo": 0` makes the
    /// quotient infinite and the cost 0, where Swift's Int(inf) stopped the app.
    static func roundedUpgradeCost(_ cost: Float, roundTo: Int) -> Int {
        let q = cost / Float(roundTo)
        let n: Int32 = q.isNaN ? 0 : q >= Float(Int32.max) ? .max : q <= Float(Int32.min) ? .min : Int32(q)
        return Int(n &* Int32(truncatingIfNeeded: roundTo))
    }

    /// Upgrade is offered inside our own borders; the unit must still have movement and no "Cannot upgrade" unique.
    /// Resources the old unit already consumes are credited toward the new unit's requirement.
    /// Unciv UnitUpgradeManager.canPerformUpgrade (except gold): movement left, our tile, `!unit.hasUnique(UniqueType.
    /// CannotUpgrade)`, canUpgrade. 5.0.4 (ad2ba56ff): "Embarked units can upgrade in their own territory, as in Civ V" -
    /// the `!unit.isEmbarked()` test became the new "Cannot upgrade" unit unique.
    /// Unciv UnitUpgradeMenu: every upgrade this unit may take where it stands, each with its own cost.
    func upgradeChoices(_ unit: Unit) -> [(target: UnitDef, cost: Int, missingResource: String?)] {
        guard let tile = map[unit.coord], tile.ownerCivId == unit.civId, unit.hasMovement, !unitHasUnique(unit, "Cannot upgrade") else { return [] }
        // Unciv UnitUpgradeMenu lists with ignoreResources and disables the button instead, so the player can see
        // what the upgrade would need.
        return upgradeOptions(unit).filter { unitCanUpgrade(unit, to: $0, ignoreResources: true) }.map { target in
            let missing = unitCanUpgrade(unit, to: target) ? nil : target.requiredResource
            return (target, upgradeCost(unit, to: target), missing)
        }
    }

    func canUpgrade(_ unit: Unit) -> (UnitDef, Int)? {
        guard let tile = map[unit.coord], tile.ownerCivId == unit.civId, unit.hasMovement, !unitHasUnique(unit, "Cannot upgrade"),
              let target = upgradeTarget(unit) else { return nil }
        return (target, upgradeCost(unit, to: target))
    }

    /// Unciv UnitUpgradeManager.performUpgrade, step by step:
    /// `unit.destroy(destroyTransportedUnit = false)` - the old MapUnit stops escorting, its movement goes to 0 and
    /// UnitManager.removeUnit recounts upkeep and resources and fires TriggerUponLosingUnit ON IT (its own state, its
    /// effects on it); then its attacks go to the civ, UNIT_DIE, civ.cache.updateViewableTiles. Then
    /// `civ.units.placeUnitNearTile(position, upgradedUnit, unit.id, copiedFrom = unit)`: TileMap.placeUnitNearTile
    /// makes a FRESH MapUnit of the target under the same id, appends it to the civ's list, puts it in the tile
    /// (moveThroughTile), gives it its full movement and a movement memory, its built-in promotions and the civ's
    /// "[] units gain the [] promotion" through addPromotion (their "<upon gaining the [..] promotion>" uniques and
    /// direct effects fire on it), and updates the civ's stats and resources; UnitManager.placeUnitNearTile then runs
    /// `copiedFrom.copyStatisticsTo(unit)` (see copyStatistics: the new unit's promotions are merged into the OLD unit
    /// through ITS addPromotion, and the old unit's promotions and XP are cloned back), fires the new unit's own
    /// uniques and the civ's gaining triggers, and the resources and crossing once more. Only then does performUpgrade
    /// pay the gold, set the new unit's movement to 0, wake it from a fortification or a guard it can no longer keep, and
    /// re-escort. Ours made the new unit from the old one, appended its promotions without addPromotion, merged the old
    /// unit's in by hand and woke it before the triggers. The destroyed MapUnits stay held (upgradeReplacements, HeldUnit).
    @discardableResult
    func upgradeUnit(_ unitId: Int, free: Bool = false, to chosen: UnitDef? = nil) -> Bool {
        guard let i = unitIndex(unitId), let ci = civIndex(units[i].civId) else { return false }
        guard let target = chosen ?? upgradeTarget(units[i], free: free) else { return false }
        var cost = 0
        if !free {
            guard let tile = map[units[i].coord], tile.ownerCivId == units[i].civId, units[i].hasMovement, !unitHasUnique(units[i], "Cannot upgrade"), unitCanUpgrade(units[i], to: target) else { return false }
            cost = upgradeCost(units[i], to: target)
            guard civs[ci].gold >= Double(cost) else { return false }
        }
        let civId = units[i].civId
        // Unciv: `val wasEscorting = unit.isEscorting(); unit.destroy(destroyTransportedUnit = false)`
        let wasEscorting = isEscorting(units[i])
        stopEscorting(unitId: unitId)
        rotateCivUnitsToNextDue(civId)   // UnitManager.removeUnit: the civ's list starts at nextPotentiallyDueAt, which goes back to 0
        guard let i = unitIndex(unitId) else { return false }
        // The destroyed MapUnit keeps its UnitPromotions; the new one gets a clone (copyStatisticsTo), so a city's
        // saved default promotions stop following it here.
        freezeSavedUnitPromotions(unitId: unitId)
        var old = units.remove(at: i)
        old.movementLeft = 0   // destroy: `currentMovement = 0f`
        let position = old.coord
        // Whoever holds the old MapUnit from here on holds a destroyed one: `ghost`. The new one is the next generation.
        let ghost = HeldUnit(id: unitId, gen: upgradeCount(unitId))
        upgradeReplacements[unitId, default: []].append(old)
        let placed = HeldUnit(id: unitId, gen: ghost.gen + 1)
        pathfindingCache[unitId] = nil   // the new MapUnit starts with a fresh movement object
        unitCannotEnterOceanTiles[unitId] = nil   // ...and a fresh MapUnitCache (setTransients → updateUniques)
        // UnitManager.removeUnit: upkeep, the resources it ate, and TriggerUponLosingUnit walked with the old unit's state
        // and triggered on it (`triggerUnique(unique, mapUnit)`) - an effect on the unit reaches the destroyed MapUnit, and
        // what it gains there (XP, a promotion) is cloned into the new one below. Ours judged them in the civ's state and
        // aimed them at no unit.
        updateStatsForNextTurn(civId)
        if unitEatsResources(old) { updateCivResources(civId) }
        triggerConditionalUniques(civId: civId, ghost: ghost, unitUniques: false) { $0.pattern == "upon losing a [] unit" && self.unitMatches(old, $0.param(0)) }
        // MapUnit.destroy, past removeUnit: the attacks since its turn start go to the civ under its name (the new MapUnit
        // starts with none), removeFromTile, UNIT_DIE, then `civ.cache.updateViewableTiles()` with the old unit off the map
        let dead = heldUnit(ghost) ?? old
        if let ci2 = civIndex(civId) {
            civs[ci2].attacksSinceTurnStart += dead.attacksSinceTurnStart.map { HistoricalAttackMemory(attackingUnit: dead.name, source: dead.coord, target: $0) }
        }
        if GameState.evlogOn { evUnitDie(dead) }   // EVLOG: UNIT_DIE (unit.destroy())
        updateExploration(for: civId)
        unitStoredViewableTiles[unitId] = nil   // the new MapUnit's own viewableTiles start empty
        // BaseUnit.newMapUnit: a fresh MapUnit of the target, with no religion (copyStatisticsTo copies none; a religious
        // target takes the civ's below) and its abilityToTimesUsed empty - every limited use left (`charges`, the uses
        // left, is the target's own; copyStatistics counts the promotions it takes over). Our own fields Unciv has no
        // counterpart for (the road path, actedThisTurn) stay as they were.
        var fresh = old
        fresh.religion = nil
        fresh.charges = freshCharges(target, promotions: [])
        fresh.name = target.name; fresh.health = 100; fresh.movementLeft = 0
        fresh.promotions = []; fresh.xp = 0; fresh.numberOfPromotions = 0; fresh.spentPromotionXP = 0
        fresh.statuses = [:]; fresh.turnsFortified = 0; fresh.abilityToTimesUsed = [:]; fresh.religiousStrengthLost = 0
        fresh.attacksSinceTurnStart = []; fresh.attacksThisTurn = 0; fresh.order = .none; fresh.automated = false
        fresh.escorting = false; fresh.customName = nil; fresh.isTransported = false; fresh.due = true
        fresh.movementMemories = []; fresh.mostRecentMoveType = "UnitMoved"
        fresh.originalCiv = civId   // TileMap.placeUnitNearTile: `unit.originalOwner = civInfo.civID`
        rotateCivUnitsToNextDue(civId)   // assignOwner → UnitManager.addUnit (the index is 0 again: no turn)
        fresh.landSeq = Unit.nextLandSeq()   // placeUnitNearTile → putInTile: a new aircraft goes last on the tile's airUnits
        units.append(fresh)
        unitViewCache[unitId] = nil
        // `unit.putInTile(unitToPlaceTile)`: moveThroughTile with the fresh unit - its entering-tile triggers and its
        // view (the civ explores what a Trireme become a Caravel sees one tile further) - then UNIT_ADD
        moveThroughTile(unitId, position)
        if GameState.evlogOn { evUnitAdd(heldUnit(placed) ?? fresh) }   // EVLOG: UNIT_ADD (placeUnitNearTile)
        // `unit.currentMovement = unit.getMaxMovement().toFloat(); unit.addMovementMemory()`
        if let u = heldUnit(placed) {
            let m = maxMovement(of: u)
            updateHeld(placed) { $0.movementLeft = m; $0.addMovementMemory() }
        }
        addPlacementPromotions(placed, def: target)
        updateStatsForNextTurn(civId)   // "the new unit changes both unit upkeep and resource consumption"
        if let u = heldUnit(placed), unitEatsResources(u) { updateCivResources(civId) }
        // UnitManager.placeUnitNearTile: "Must happen before the triggers"
        copyStatistics(from: ghost, to: placed)
        if let u = heldUnit(placed) { unitGainedTriggers(u, held: placed) }
        if let u = heldUnit(placed), unitEatsResources(u) { updateCivResources(civId) }   // UnitManager.placeUnitNearTile, after the triggers
        if let u = heldUnit(placed) { landUnitsCrossTerrainAfterUnitGained(u) }   // UnitManager.placeUnitNearTile
        // UnitManager.placeUnitNearTile, last: `if (unit.hasUnique(ReligiousUnit) && isReligionEnabled()) unit.religion =
        // civInfo.religionManager.religion?.name` - the civ's religion, a pantheon's included, nil with neither. Ours kept
        // the old unit's religion on whatever the upgrade made of it
        if let u = heldUnit(placed), religionEnabled, unitHasUnique(u, "Religious Unit") {
            let religion = civ(civId).flatMap { $0.religionName ?? $0.pantheonBelief }
            updateHeld(placed) { $0.religion = religion }
        }
        // Unciv performUpgrade: `if (!isFree) civ.addGold(-cost)` once placeUnitNearTile has returned - after the
        // entering-tile triggers of putInTile and the "<upon gaining a [..] unit>" ones (trig scenario t=21, Greece's
        // Warrior -> Hoplite). Then `newUnit.currentMovement = 0f` and the wake-ups, on the MapUnit placeUnitNearTile
        // returned - the destroyed one when the new unit's own effects have upgraded it away in turn.
        if !free, let ci2 = civIndex(civId) { civs[ci2].gold -= Double(cost); goldTrace(civs[ci2].id, -Double(cost)) }
        updateHeld(placed) { $0.movementLeft = 0 }
        if let u = heldUnit(placed) {
            var order = u.order
            // wake up if lost ability to fortify / from Guarding if can't Withdraw
            if isFortified(u) && !canFortify(u, ignoreAlreadyFortified: true) { order = .none }
            if order == .guardPost && !unitHasUnique(u, "Withdraws before melee combat") { order = .none }
            if order != u.order { updateHeld(placed) { $0.order = order } }
        }
        // Re-escort if it was escorting: `newUnit.startEscorting()` - on the destroyed MapUnit when the new unit's own
        // effects have destroyed or upgraded it away, whose tile still holds the partner: the partner's flag is set
        // (getOtherEscortUnit reads the tile).
        guard wasEscorting, let u = heldUnit(placed), u.coord == position else { return true }
        if isLive(placed) { startEscorting(unitId: unitId) }
        else if let other = otherEscortUnit(u), let oi = unitIndex(other.id) { units[oi].escorting = true; updateHeld(placed) { $0.escorting = true } }
        return true
    }

    /// Unciv MapUnit.copyStatisticsTo(newUnit), the old unit `from`, the new one `to`: health, instance name, movement,
    /// attacks this turn and isTransported are copied; then `for (promotion in newUnit.promotions.promotions) if
    /// (promotion !in promotions.promotions) promotions.addPromotion(promotion, isFree = true)` - the NEW unit's
    /// promotions (its HashSet's order) are added to the OLD unit through its own addPromotion, so their "<upon gaining
    /// the [..] promotion>" uniques and direct effects fire on the old unit ("[This Unit] gains [10] XP" lands in its XP)
    /// - and `newUnit.promotions = promotions.clone(newUnit)`: the old unit's promotions, XP and promotion count, what
    /// those effects added included, replace the new unit's; automated and the action follow; then the new unit's
    /// updateUniques and updateVisibleTiles. Its statuses are not copied: the new unit keeps only what its own placement
    /// gave it.
    func copyStatistics(from g: HeldUnit, to h: HeldUnit) {
        guard let old = heldUnit(g), let new = heldUnit(h) else { return }
        updateHeld(h) {
            $0.health = old.health; $0.customName = old.customName; $0.movementLeft = old.movementLeft
            $0.attacksThisTurn = old.attacksThisTurn; $0.isTransported = old.isTransported
        }
        for p in (new.promotions.count > 1 ? javaHashMapOrder(new.promotions) : new.promotions) where !(heldUnit(g)?.promotions.contains(p) ?? true) {
            heldAddPromotion(g, p, isFree: true)
        }
        guard let merged = heldUnit(g) else { return }
        updateHeld(h) {
            $0.promotions = merged.promotions; $0.xp = merged.xp; $0.numberOfPromotions = merged.numberOfPromotions
            $0.spentPromotionXP = merged.spentPromotionXP
            // a fresh unit's uses (abilityToTimesUsed is not copied): its own limit plus the "<[n] additional time(s)>" of the
            // promotions it now has (UnitActionModifiers.getMaxUsages). Ours carried the old unit's uses left over
            $0.charges = freshCharges($0.def, promotions: merged.promotions)
            $0.automated = merged.automated; $0.order = merged.order
        }
        guard isLive(h) else { return }
        updateUnitUniquesCache(h.id)   // newUnit.updateUniques()
        revealFromCurrentTile(h.id)    // newUnit.updateVisibleTiles(), after the promotions it took over
    }

    /// The uses a unit of `def` with `promotions` has before it used any (Unciv getMaxUsages with abilityToTimesUsed
    /// empty): the unit's "Can Spread Religion <[n] times>" (or "Can [] [] times"), and each promotion's "Can Spread
    /// Religion <[n] additional time(s)>" - as a unit placed with them counts them (CityConstructions, addPromotion)
    func freshCharges(_ def: UnitDef, promotions: [String]) -> Int {
        let total = def.spreadCharges > 0 ? def.spreadCharges : (def.uniqueObjects.first { $0.pattern == "Can [] [] times" }?.int(1) ?? 0)
        let extra = promotions.compactMap { rs.promotions[$0] }.flatMap(\.uniqueObjects)
            .filter { $0.pattern == "Can Spread Religion" }.reduce(0) { $0 + ($1.conditional("[] additional time(s)")?.int(0) ?? 0) }
        return total + extra
    }

    /// How many times an upgrade has replaced the unit under `id` since it was placed (see upgradeReplacements).
    func upgradeCount(_ id: Int) -> Int { upgradeReplacements[id]?.count ?? 0 }

    /// The MapUnit object Unciv's code holds for `id` when it read `upgradeCount(id)` as `count0`: nil while that is
    /// still the live unit, else the destroyed one an upgrade replaced then (see HeldUnit).
    func upgradeGhost(_ id: Int, since count0: Int) -> HeldUnit? {
        upgradeCount(id) > count0 ? HeldUnit(id: id, gen: count0) : nil
    }

    /// The unit Unciv's caller holds now: `hold(id)` right after it got the unit.
    func hold(_ id: Int) -> HeldUnit { HeldUnit(id: id, gen: upgradeCount(id)) }
    /// Whether the held MapUnit is still the one on the map under its id (no upgrade has replaced it since).
    func isLive(_ h: HeldUnit) -> Bool { upgradeCount(h.id) == h.gen }
    /// The held MapUnit as it is now: the live unit, or the destroyed one as the effects on it have left it.
    func heldUnit(_ h: HeldUnit) -> Unit? {
        if isLive(h) { return unit(h.id) }
        guard let gs = upgradeReplacements[h.id], gs.indices.contains(h.gen) else { return nil }
        return gs[h.gen]
    }
    /// Changes the held MapUnit in place (nothing when it is gone).
    func updateHeld(_ h: HeldUnit, _ change: (inout Unit) -> Void) {
        if isLive(h) {
            if let i = unitIndex(h.id) { change(&units[i]) }
            return
        }
        guard var gs = upgradeReplacements[h.id], gs.indices.contains(h.gen) else { return }
        change(&gs[h.gen])
        upgradeReplacements[h.id] = gs
    }

    /// The index of the unit spawnUnit has just placed (`placed`, what it returned), or nil when it is gone or an upgrade
    /// has replaced it since: Unciv's caller holds the MapUnit placeUnitNearTile returned, and what it does to that unit
    /// once destroyed - BaseUnit.construct's movement penalty, a gift's XP - is left on the destroyed MapUnit, which
    /// nothing reads again. Only valid right after spawnUnit, which clears the id's replacements as it places.
    func placedUnitIndex(_ placed: Unit) -> Int? {
        upgradeReplacements[placed.id] == nil ? unitIndex(placed.id) : nil
    }

    // MARK: effects on a held MapUnit (Unciv's MapUnit methods, called on whichever object the caller holds)

    /// Unciv UnitPromotions.addPromotion on the held MapUnit: the live unit's (addPromotion), or the destroyed one's - the
    /// same steps on the object Unciv still holds: a bought promotion pays its XP and counts, TriggerUponPromotion, then
    /// TriggerUponPromotionGain from the unit's own uniques, the promotion kept unless one-shot, its direct effects in the
    /// unit's state. updateUniques and updateVisibleTiles change nothing anyone reads for a destroyed unit.
    func heldAddPromotion(_ h: HeldUnit, _ promotion: String, isFree: Bool) {
        if isLive(h) { addPromotion(unitId: h.id, promotion, isFree: isFree); return }
        guard let u = heldUnit(h), !u.promotions.contains(promotion), let def = rs.promotions[promotion] else { return }
        if u.numberOfPromotions == nil {   // migratePromotionState
            let n = u.promotionNumber, xp = u.currentXP
            updateHeld(h) { $0.xp = xp; $0.numberOfPromotions = n }
        }
        if !isFree {
            if !def.uniques.hasUnique("This Promotion is free"), let now = heldUnit(h) {
                let n = now.numberOfPromotions ?? 0
                let xpCost = xpCostForPromotionNumber(n + 1, civId: now.civId)
                updateHeld(h) { $0.xp -= xpCost; $0.numberOfPromotions = n + 1 }
            }
            triggerHeldUnitConditionalUniques(h) { $0.pattern == "upon being promoted" }
        }
        triggerHeldUnitConditionalUniques(h) { $0.pattern == "upon gaining the [] promotion" && $0.param(0) == promotion }
        if !def.isOneShot {
            let extra = def.uniqueObjects.filter { $0.pattern == "Can Spread Religion" }.reduce(0) { $0 + ($1.conditional("[] additional time(s)")?.int(0) ?? 0) }
            updateHeld(h) { $0.promotions.append(promotion); $0.charges += extra }
        }
        if let now = heldUnit(h) {   // doDirectPromotionEffects
            let state = UniqueContext(civId: now.civId, unit: now, tile: map[now.coord])
            let direct = multiplied(def.uniqueObjects.filter { !hasTriggerConditional($0) && conditionalsHold($0, state) }, state)
            if !direct.isEmpty { triggerUniques(direct, civId: now.civId, cityId: nil, ghost: h, triggerText: "due to our [\(now.name)] being promoted") }
        }
    }

    /// Unciv UnitPromotions.removePromotion on the held MapUnit: only one it has; it goes, then TriggerUponPromotionLoss.
    func heldRemovePromotion(_ h: HeldUnit, _ promotion: String) {
        if isLive(h) { removePromotion(unitId: h.id, promotion); return }
        guard let u = heldUnit(h), u.promotions.contains(promotion) else { return }
        updateHeld(h) { $0.promotions.removeAll { $0 == promotion } }
        triggerHeldUnitConditionalUniques(h) { $0.pattern == "upon losing the [] promotion" && $0.param(0) == promotion }
    }

    /// Unciv MapUnit.getTriggeredUniques + triggerUnique(unique, unit) on the held MapUnit: its own uniques (base unit,
    /// type, promotions, statuses) in its own state, the effects aimed at it.
    @discardableResult
    func triggerHeldUnitConditionalUniques(_ h: HeldUnit, triggerText: String? = nil, matches: (Unique) -> Bool) -> Bool {
        if isLive(h) {
            guard let u = unit(h.id) else { return false }
            return triggerUnitConditionalUniques(unit: u, triggerText: triggerText, matches: matches)
        }
        guard let u = heldUnit(h) else { return false }
        let state = UniqueContext(civId: u.civId, unit: u, tile: map[u.coord])
        let triggered = multiplied(u.promotionUniques.filter { $0.conditionals.contains(where: matches) }, state).map { $0.withoutConditionals(where: matches) }
        var fired = false
        for one in triggered { fired = triggerUniques([one], civId: u.civId, cityId: nil, ghost: h, triggerText: triggerText) || fired }
        return fired
    }

    /// Unciv MapUnit.healBy on a destroyed MapUnit: doubled by "All healing effects doubled" (its own and its civ's), capped at 100.
    func ghostHealBy(_ h: HeldUnit, _ amount: Int) {
        guard let u = heldUnit(h) else { return }
        let ctx = UniqueContext(civId: u.civId, unit: u, tile: map[u.coord])
        let doubled = (u.promotionUniques + civUniques(u.civId)).contains { $0.pattern == "All healing effects doubled" && conditionalsHold($0, ctx) }
        updateHeld(h) { $0.health = min(100, $0.health + amount * (doubled ? 2 : 1)) }
    }

    /// Unciv MapUnit.takeDamage on a destroyed MapUnit: health clamped to 0...100, destroyed (again) at 0.
    func ghostTakeDamage(_ h: HeldUnit, _ amount: Int) {
        updateHeld(h) { $0.health = max(0, min(100, $0.health - amount)) }
        if heldUnit(h)?.health == 0 { ghostDestroy(h) }
    }

    /// Unciv MapUnit.useMovementPoints on a destroyed MapUnit.
    func ghostUseMovementPoints(_ h: HeldUnit, _ amount: Double) {
        guard let u = heldUnit(h) else { return }
        let m = maxMovement(of: u)
        updateHeld(h) {
            $0.turnsFortified = 0
            $0.movementLeft -= amount
            if $0.movementLeft < 0 { $0.movementLeft = 0 }
            if amount < 0, $0.movementLeft > m { $0.movementLeft = m }
        }
    }

    /// Unciv MapUnit.setStatus on a destroyed MapUnit: an existing status only has its turns raised; a new one fires the
    /// unit's own TriggerUponStatusGain.
    func ghostSetStatus(_ h: HeldUnit, _ name: String, turns: Int) {
        guard let u = heldUnit(h), rs.promotions[name] != nil else { return }
        let fresh = u.statuses[name] == nil
        updateHeld(h) { $0.statuses[name] = max($0.statuses[name] ?? 0, turns) }
        guard fresh else { return }
        triggerHeldUnitConditionalUniques(h) { $0.pattern == "upon gaining the [] status" && $0.param(0) == name }
    }

    /// Unciv MapUnit.removeStatus on a destroyed MapUnit, then its TriggerUponStatusLoss.
    func ghostRemoveStatus(_ h: HeldUnit, _ name: String) {
        guard heldUnit(h)?.statuses[name] != nil else { return }
        updateHeld(h) { $0.statuses[name] = nil }
        triggerHeldUnitConditionalUniques(h) { $0.pattern == "upon losing the [] status" && $0.param(0) == name }
    }

    /// Unciv MapUnit.destroy() called again on a MapUnit an upgrade has already destroyed: stopEscorting clears the flag
    /// of the unit its tile pairs it with, its movement goes to 0, UnitManager.removeUnit (nothing to remove) turns the
    /// civ's list, recounts upkeep and resources and fires TriggerUponLosingUnit on it again; its attacks are handed to
    /// the civ once more, UNIT_DIE, the civ's view, and the units it carries on its tile are destroyed.
    func ghostDestroy(_ h: HeldUnit) {
        guard let u = heldUnit(h) else { return }
        if let other = otherEscortUnit(u), let oi = unitIndex(other.id) { units[oi].escorting = false }
        updateHeld(h) { $0.escorting = false; $0.movementLeft = 0 }
        rotateCivUnitsToNextDue(u.civId)
        updateStatsForNextTurn(u.civId)
        if unitEatsResources(u) { updateCivResources(u.civId) }
        triggerConditionalUniques(civId: u.civId, ghost: h, unitUniques: false) { $0.pattern == "upon losing a [] unit" && self.unitMatches(u, $0.param(0)) }
        guard let dead = heldUnit(h) else { return }
        if let ci = civIndex(dead.civId) {
            civs[ci].attacksSinceTurnStart += dead.attacksSinceTurnStart.map { HistoricalAttackMemory(attackingUnit: dead.name, source: dead.coord, target: $0) }
        }
        if GameState.evlogOn { evUnitDie(dead) }
        updateExploration(for: dead.civId)
        let carried = carrierCapacity(dead) > 0
            ? units.filter { $0.coord == dead.coord && $0.civId == dead.civId && $0.isTransported && canBeCarried($0, by: dead) }.map { $0.id }
            : []
        for id in carried { destroyUnit(id) }
    }
}

/// A MapUnit object some Unciv code holds: the unit under `id` as it was when that code got it, `gen` being how many
/// upgrades had replaced the unit under that id by then (GameState.upgradeCount). While no later upgrade has replaced it
/// the object is the live unit; afterwards it is the destroyed one, kept in GameState.upgradeReplacements, which Unciv's
/// code goes on reading and changing (UnitUpgradeManager.performUpgrade destroys the MapUnit and places a new one).
struct HeldUnit: Equatable {
    let id: Int
    let gen: Int
}
