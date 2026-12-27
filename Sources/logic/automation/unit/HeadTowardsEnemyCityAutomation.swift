// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation

// Port of Unciv's unit/HeadTowardsEnemyCityAutomation.kt.

extension GameState {
    // MARK: - HeadTowardsEnemyCityAutomation

    /// Unciv HeadTowardsEnemyCityAutomation.getEnemyCitiesByPriority
    func enemyCitiesByPriority(_ unit: Unit) -> [City] {
        // Unciv 4.22.18 (164913da9) reads the civs through ForeignCivView, whose cities() lists only the cities whose
        // centre the unit's civ has explored: an enemy counts only with such a city, the target is the explored city
        // nearest our capital (`minByOrNull`, the first of equals, per enemy and then over them) and the list is that
        // civ's explored cities. 4.22.16 took every city (NextTurnAutomation.getForeignCityNearCapital)
        let explored = civ(unit.civId)?.explored ?? []
        func seen(_ civId: Int) -> [City] { cities(of: civId).filter { explored.contains($0.coord) } }
        guard let capitalTile = capital(of: unit.civId)?.coord else { return [] }
        let enemies = knownCivs(unit.civId).filter { areAtWar(unit.civId, $0.id) && !seen($0.id).isEmpty }
        func firstMin(_ list: [City]) -> City? {
            var best: City? = nil
            for c in list where best == nil || c.coord.distance(to: capitalTile) < best!.coord.distance(to: capitalTile) { best = c }
            return best
        }
        guard let closest = firstMin(enemies.compactMap { firstMin(seen($0.id)) }) else { return [] }
        // Unciv `.sortedBy { it.value }` over `closestEnemyCity.owningCiv().cities()` - stable, and two cities the
        // same distance from the target are the normal case, so the order the civ lists them in decides.
        var list = seen(closest.civId).map { ($0, $0.coord.distance(to: closest.coord)) }.filter { $0.1 <= 10 }
            .enumerated().sorted { ($0.element.1, $0.offset) < ($1.element.1, $1.offset) }.map { $0.element.0 }
        if unit.def.isRanged { list = list.filter { $0.health != 1 } }
        return list
    }
    func tryHeadTowardsEnemyCity(_ unitId: Int) -> Bool {
        guard let unit = unit(unitId), !cities(of: unit.civId).isEmpty else { return false }
        // Unciv 5.0.1 (57b6c3678): "Naval units cannot enter city centers - path to water tiles they can attack from
        // instead" - `if (unitView.getBaseUnit().isWaterUnit) return tryHeadTowardsEnemyNaval(unitView)`
        if unit.def.isWater { return tryHeadTowardsEnemyNaval(unitId) }
        for city in enemyCitiesByPriority(unit) {
            if let p = path(for: unit, to: city.coord), !p.isEmpty { return headTowardsEnemyCity(unitId, city.coord, path: p) }
        }
        return false
    }
    /// Unciv 5.0.1 (57b6c3678) HeadTowardsEnemyCityAutomation.tryHeadTowardsEnemyNaval: "steam toward the nearest water
    /// tile from which we can attack an enemy city or military unit. Picks cities and units by aerial distance so nearer
    /// fleets/cities win over distant capitals. Station selection uses canMoveTo/canReach, so coastal-only ships never
    /// path through ocean they cannot enter."
    private func tryHeadTowardsEnemyNaval(_ unitId: Int) -> Bool {
        guard let unit = unit(unitId) else { return false }
        if unitHasUnique(unit, "Cannot attack") { return false }
        // `unitView.getMatchingUniques(UniqueType.CanOnlyAttackTiles).any { it.params[0] == "Water" }`
        let waterOnlyAttacks = unitMatchingUniques(unit, "Can only attack [] tiles").contains { $0.param(0) == "Water" }
        var bestDest: HexCoord? = nil
        var bestAerial = Int.max
        // `if (aerial < bestAerial)`: the first station of the smallest distance stays - cities before units, each in its order
        // Unciv 5.0.5 (351b74e36): "Every station is within this distance of its target", so "no station of this target
        // can be closer than the best one found" - its path searches are skipped; the choice is the same
        let stationRange = unit.def.isMelee ? 1 : max(attackRange(unit), 1)
        func considerTarget(_ targetTile: HexCoord) {
            if targetTile.distance(to: unit.coord) - stationRange >= bestAerial { return }
            guard let station = findReachableNavalAttackStation(unit, targetTile) else { return }
            let aerial = station.distance(to: unit.coord)
            if aerial < bestAerial { bestAerial = aerial; bestDest = station }
        }
        if !waterOnlyAttacks {
            for city in enemyCitiesByPriority(unit).prefix(8) { considerTarget(city.coord) }
        }
        // `civ.getKnownCivs().filter { civ.isAtWarWith(it) }.flatMap { it.getCiv().units.getCivUnits() }.map { getForeignMapUnitView(it) }
        // .filter { it.isMilitary() }.sortedBy { it.getTile().aerialDistanceTo(unitTile) }.take(15)` - EVERY military unit of
        // the known civs we are at war with, seen or not (the civ's own unit list, no visibility or exploration filter;
        // getKnownCivs has no barbarians), in diplomacy order and each civ's unit order, which the stable sort keeps for
        // equal distances
        let enemyUnits = knownCivs(unit.civId).filter { areAtWar(unit.civId, $0.id) }.flatMap { units(of: $0.id) }.filter { $0.isMilitary }
            .enumerated().sorted { ($0.element.coord.distance(to: unit.coord), $0.offset) < ($1.element.coord.distance(to: unit.coord), $1.offset) }
            .map { $0.element }.prefix(15)
        for enemy in enemyUnits { considerTarget(enemy.coord) }
        guard let dest = bestDest else { return false }
        if dest == unit.coord { return true }
        headTowards(unitId, dest)   // unitView.tryHeadTowards(dest)
        return true
    }

    /// Unciv 5.0.1 (57b6c3678) HeadTowardsEnemyCityAutomation.findReachableNavalAttackStation: "water tile this naval unit
    /// can stand on to attack [targetTile]. Ranged ships prefer the far edge of their attack range (not closing in);
    /// melee stays adjacent. Among equal-range stations, prefer the closer one to the unit."
    private func findReachableNavalAttackStation(_ unit: Unit, _ targetTile: HexCoord) -> HexCoord? {
        guard let civ = civ(unit.civId) else { return nil }
        let melee = unit.def.isMelee
        let range = melee ? 1 : max(attackRange(unit), 1)   // `unitView.getRange().coerceAtLeast(1)`
        // `if (melee) targetTile.getNeighbors() else targetTile.getExploredTilesInDistance(range)` - TileView.getNeighbors()
        // are the explored neighbours; both lists hold explored tiles only, whether or not the target tile itself is
        let around = melee ? map.neighbors(of: targetTile).filter { civ.explored.contains($0) } : exploredTilesInDistance(targetTile, range, civId: unit.civId)
        // `.sortedWith(compareByDescending { it.aerialDistanceTo(targetTile) }.thenBy { it.aerialDistanceTo(unitTile) })` -
        // stable: stay at max range, then the nearer to us, then the order the tiles were listed in
        let candidates = around.filter { map[$0]?.isWater == true && (canMoveTo(unit, $0) || $0 == unit.coord) }
            .enumerated().sorted { a, b in
                let ta = a.element.distance(to: targetTile), tb = b.element.distance(to: targetTile)
                if ta != tb { return ta > tb }
                let ua = a.element.distance(to: unit.coord), ub = b.element.distance(to: unit.coord)
                return ua != ub ? ua < ub : a.offset < b.offset
            }.map { $0.element }
        return candidates.first { canReach(unit, $0) }
    }
    private var maxDistanceForLanding: Int { 5 }
    private var minDistanceForLanding: Int { 3 }
    /// Unciv HeadTowardsEnemyCityAutomation.headTowardsEnemyCity
    func headTowardsEnemyCity(_ unitId: Int, _ cityTile: HexCoord, path: [HexCoord]) -> Bool {
        guard let unit = unit(unitId) else { return false }
        let range = attackRange(unit)
        // Unciv 4.22.9 (#15742): `unitRange > closestReachableEnemyCity.getCity()!!.getBombardRange()` - the city's own
        // bombard range (City.getBombardRange = modOptions.constants.baseCityBombardRange), not a literal 2
        if range > rs.constants.baseCityBombardRange { return headTowardsEnemyCityLongRange(unitId, cityTile, range) }
        guard let next = path.first else { return false }
        // Unciv getShortestPath lists per-turn stops, so its size is the number of turns to get there
        // Unciv `unit.movement.moveToTile(nextTileInPath)` - this turn's stop on the path it already has. Heading
        // "toward the city" instead re-pathed to the city tile itself, which a ship can never enter, and left
        // Yerevan's trireme where it was.
        // Unciv 4.22.18-patch1 (#15970): `unitView.tryHeadTowards(nextTileInPath)` - a multi-turn path's waypoint can lie
        // outside this turn's reachable tiles, so headTowards resolves how far the unit actually gets (moveToTile did nothing)
        if unit.coord.distance(to: cityTile) > maxDistanceForLanding && path.count > minDistanceForLanding { _ = headTowards(unitId, next); return true }
        // Unciv 4.22.18 (7faf501fe): `closestReachableEnemyCity.getExploredTilesInDistance(6).flatMap { it.getVisibleUnits() }` -
        // only tiles the unit's civ has explored count (our own units are always visible to us); 4.22.16 took every tile
        let ours = exploredTilesInDistance(cityTile, 6, civId: unit.civId).flatMap { units(at: $0) }.filter { $0.isMilitary && $0.civId == unit.civId }
        if epochsDebug, epochsTraceUnit == "\(civ(unit.civId)?.nation ?? "")/\(unit.name)", let c = city(at: cityTile) {
            let exp = ours.reduce(Int32(0)) { $0 &+ Int32(truncatingIfNeeded: combatPreview(attacker: $1, targetTile: c.coord, resolving: true)?.damageToDefender ?? 0) }
            let n0 = uncivPosition(next), ct = uncivPosition(cityTile)
            print("TRACEH t=\(turn) city=\(c.name)@\(ct.x),\(ct.y) hp=\(c.health) next=\(n0.x),\(n0.y) pathLen=\(path.count) ours=\(ours.count) expected=\(exp) cannot=\(cannotTakeCitySoon(ours, c)) | " + ours.map { u in let q = uncivPosition(u.coord); return "\(u.name)@\(q.x),\(q.y):hp\(u.health):d\(combatPreview(attacker: u, targetTile: c.coord, resolving: true)?.damageToDefender ?? -1)" }.joined(separator: " "))
        }
        if let city = city(at: cityTile), cannotTakeCitySoon(ours, city) { return headToLandingGrounds(unitId, cityTile) }
        _ = headTowards(unitId, next)   // Unciv 4.22.18-patch1 (#15970) tryHeadTowards(shortestPath[0]): resolve how far we can actually move
        return true
    }
    /// Unciv: cannot take within 5 turns
    func cannotTakeCitySoon(_ ours: [Unit], _ city: City) -> Bool {
        // Unciv calculateDamageToDefender(MapUnitCombatant(it), cityCombatant) with its default
        // tileToAttackFrom = defender.getTile(): no attack-from tile, so no across-river or landing penalty -
        // what our resolving preview computes. The unit itself stays where it is (its great general, its terrain).
        // `sumOf` over Kotlin Ints wraps at 32 bits: against a 1-health city each damage is near Int.MAX_VALUE, the sum
        // goes negative, and the city reads as one we cannot take soon
        let expected = ours.reduce(Int32(0)) { $0 &+ Int32(truncatingIfNeeded: combatPreview(attacker: $1, targetTile: city.coord, resolving: true)?.damageToDefender ?? 0) }
        let healing: Int32 = 20, health = Int32(city.health)
        return expected < health && (expected <= healing || health / (expected &- healing) > 5)
    }
    private func headToLandingGrounds(_ unitId: Int, _ cityTile: HexCoord) -> Bool {
        guard let unit = unit(unitId) else { return false }
        // Unciv 4.22.15: `(3..5).flatMap { getExploredTilesAtDistance(it) }` - ring by ring, explored tiles only
        let candidates = (minDistanceForLanding...maxDistanceForLanding).flatMap { exploredTilesAtDistance(cityTile, $0, civId: unit.civId) }.filter { c in map[c]?.isLand == true && damageFromTerrain(unit, at: c) <= 0 }
            .enumerated().sorted { ($0.element.distance(to: unit.coord), $0.offset) < ($1.element.distance(to: unit.coord), $1.offset) }.map { $0.element }   // Unciv sortedBy, stable over the ring order
        if let t = candidates.first(where: { ($0 == unit.coord || canUnitEnter(unit, $0)) && canReach(unit, $0) }) { moveUnit(unitId, toward: t) }
        return true
    }
    private func headTowardsEnemyCityLongRange(_ unitId: Int, _ cityTile: HexCoord, _ range: Int) -> Bool {
        guard let unit = unit(unitId) else { return false }
        if unit.coord.distance(to: cityTile) <= range { return true }
        let bombard = Set(exploredTilesInDistance(cityTile, 2, civId: unit.civId))   // Unciv 4.22.15: getExploredTilesInDistance(2)
        let dist = distanceToTiles(unit)
        // Unciv `sortedWith(compareBy({ aerialDistance }, { totalMovement }))` over getDistanceToTiles: a STABLE
        // sort, so tiles equal on both keep the order the movement search found them in. Swift's sort is not
        // stable, and equal distance at equal cost is the usual case on open ground.
        let candidates = ([unit.coord] + reachableTilesInOrder(unit)).filter { $0.distance(to: cityTile) >= range && !bombard.contains($0) && damageFromTerrain(unit, at: $0) <= 0 && canMoveTo(unit, $0) }
            .enumerated().sorted { a, b in
                let da = a.element.distance(to: cityTile), db = b.element.distance(to: cityTile)
                if da != db { return da < db }
                let ma = Float(dist[a.element] ?? 0), mb = Float(dist[b.element] ?? 0)
                return ma != mb ? ma < mb : a.offset < b.offset
            }.map { $0.element }
        if let t = candidates.first { moveUnit(unitId, toward: t); return true }
        return false
    }
}
