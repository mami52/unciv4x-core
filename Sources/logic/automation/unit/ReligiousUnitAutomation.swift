// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation

// Port of Unciv's unit/ReligiousUnitAutomation.kt.

extension GameState {
    // MARK: - ReligiousUnitAutomation

    /// Unciv ReligiousUnitAutomation.automateMissionary. 5.0.6 (39a09fb01): `dangerousTiles` are never chosen as a
    /// destination, and where every reachable tile of a city is dangerous the next best city is tried, five at most
    func automateMissionary(_ unitId: Int, dangerousTiles: Set<HexCoord>) {
        guard let unit = unit(unitId), let civ = civ(unit.civId) else { return }
        guard let religion = unit.religion, religion == civ.religionName else { disband(unitId: unitId); return }
        let ourWithout = cities(of: unit.civId).filter { majorityReligion(of: $0) != religion }
        func validTarget(_ city: City) -> Bool {
            if hasFlag(unit.civId, city.civId, "AgreedToNotSpreadReligion") {
                if relationshipLevel(unit.civId, city.civId) == .ally { return false }
                if threatAssessment(unit.civId, city.civId) >= .high { return false }
            }
            return true
        }
        func rank(_ city: City) -> Int { city.coord.distance(to: unit.coord) + (hasFlag(unit.civId, city.civId, "AgreedToNotSpreadReligion") ? 10 : 0) }
        /// Kotlin sortedBy: stable
        func sorted(_ list: [City], by key: (City) -> Int) -> [City] {
            list.enumerated().map { (key($0.element), $0.offset, $0.element) }.sorted { ($0.0, $0.1) < ($1.0, $1.1) }.map { $0.2 }
        }
        let candidates: [City]
        if !ourWithout.isEmpty { candidates = sorted(ourWithout) { $0.coord.distance(to: unit.coord) } }
        else {
            // Unciv 4.22.15: `civ.getKnownCivs().filterNot { it.isAtWarWith(civ) }.flatMap { it.cities() }` - known civs in
            // diplomacy order, each its cities whose centre we have explored - then majority, the inquisitor estimate
            // and the agreement; the sort keeps the first of equal ranks, so that walk is the tie-break.
            candidates = sorted(knownCivs(unit.civId).filter { !areAtWar(unit.civId, $0.id) }.flatMap { cities(of: $0.id).filter { civ.explored.contains($0.coord) } }
                .filter { majorityReligion(of: $0) != religion && !isProbablyProtectedByInquisitor($0, fromReligion: religion, viewer: unit.civId) && validTarget($0) }) { rank($0) }
        }
        // Unciv `city.getTiles()` walks the city's HashSet<Vector2>, and `sortedBy { aerialDistance }` is stable: two
        // tiles at the same distance keep that walk's order (fresh turn 159: Persia's prophet took 0,2, not 1,3).
        var found: (city: City, tile: HexCoord)? = nil
        for c in candidates.prefix(5) {
            if let d = uncivTileWalk(c).filter({ (canUnitEnter(unit, $0) || $0 == unit.coord) && !dangerousTiles.contains($0) }).enumerated()
                .sorted(by: { ($0.element.distance(to: unit.coord), $0.offset) < ($1.element.distance(to: unit.coord), $1.offset) })
                .map({ $0.element }).first(where: { canReach(unit, $0) }) { found = (c, d); break }
        }
        guard let (target, d) = found else { return }
        if epochsDebug, epochsTraceUnit == "\(civ.nation)/\(unit.name)" {
            print("TRACEM t=\(turn) at=\(uncivPosition(unit.coord)) target=\(target.name) maj=\(majorityReligion(of: target) ?? "-") ours=\(ourWithout.map { $0.name }) dest=\(uncivPosition(d)) fol=\(followers(of: target).sorted { $0.key < $1.key }.map { "\($0.key):\($0.value)" })")
        }
        moveUnit(unitId, toward: d)
        if epochsDebug, epochsTraceUnit == "\(civ.nation)/\(unit.name)", let u = self.unit(unitId) { print("TRACEM2 t=\(turn) now=\(uncivPosition(u.coord)) mp=\(u.movementLeft) charges=\(u.charges) spread=\(target.tiles.contains(u.coord) && canSpread(u, at: target.coord))") }
        if let u = self.unit(unitId), target.tiles.contains(u.coord), canSpread(u, at: target.coord) { spreadReligion(unitId: unitId, to: target.id) }
    }
    /// Unciv ReligiousUnitAutomation.isProbablyProtectedByInquisitor (4.22.15): CityReligionManager.isProtectedByInquisitor
    /// as far as [viewer] can tell - the explored tiles next to the centre, the units on them it can see
    private func isProbablyProtectedByInquisitor(_ city: City, fromReligion: String?, viewer: Int) -> Bool {
        exploredTilesInDistance(city.coord, 1, civId: viewer).contains { c in
            units(at: c).contains { u in unitIsVisibleTo(u, viewer) && u.religion != nil && (fromReligion == nil || u.religion != fromReligion)
                && unitHasUnique(u, Self.preventSpreadingReligion) }
        }
    }
    /// Unciv ReligiousUnitAutomation.automateInquisitor (5.0.6, 39a09fb01: never towards one of `dangerousTiles`)
    func automateInquisitor(_ unitId: Int, dangerousTiles: Set<HexCoord>) {
        guard let unit = unit(unitId), let civ = civ(unit.civId) else { return }
        guard let religion = unit.religion, religion == civ.religionName else { disband(unitId: unitId); return }
        let holyCity = holyCityOfOwnReligion(civ)
        let cityToConvert = determineBestInquisitorCityToConvert(unit)
        let deficit = cityToConvert.map { pressureDeficit(of: $0, religion: religion) } ?? 0
        let toProtect = cities(of: unit.civId).filter { majorityReligion(of: $0) == religion && (!isProtectedByInquisitor($0) || $0.coord.distance(to: unit.coord) <= 1) }.max { $0.population < $1.population }   // Unciv 5.0.4 (f9e588a86): `it.getCenterTile().aerialDistanceTo(unitTile) <= 1` - the city's own tile too (it was `unitTile in getNeighbors()`)
        var destination: City? = nil
        if let c = cityToConvert, (c.id == holyCity?.id || deficit > 3000 /* Constants.aiPreferInquisitorOverMissionaryPressureDifference */ || (c.holyCityOf == religion && !c.isHolyCity)), unitHasUnique(unit, Self.canRemoveHeresy) { destination = c }
        else if let p = toProtect, unitHasUnique(unit, Self.preventSpreadingReligion) { 
            // Unciv 5.0.4 (f9e588a86): "if we are the ones protecting the holy city, stay there instead of leaving it
            // unprotected" - `holyCity != null && (!holyCity.isProtectedByInquisitor() || holyCity.getCenterTile()
            // .aerialDistanceTo(unitTile) <= 1)`; 5.0.1 left a holy city it protected itself every other turn
            destination = (holyCity != nil && (!isProtectedByInquisitor(holyCity!) || holyCity!.coord.distance(to: unit.coord) <= 1)) ? holyCity : p
        }
        else if let c = cityToConvert { destination = c }
        guard let dest = destination else { return }
        // Unciv `.sortedBy { it.aerialDistanceTo(unit.currentTile) }` - stable, and the six neighbours of a
        // city tie in pairs almost always, so the neighbour order is what picks between them.
        // Unciv 5.0.1 (02f5c1e25): `destinationCity.getCenterTile().getNeighbors()` is TileView.getNeighbors() - only the
        // neighbours we have explored, in the same order (4.22.18 read Tile.neighbors, every one of them). The
        // `unitView.getTile() in it.getCenterTile().getNeighbors()` above reads the same list, but the unit's own tile is
        // always explored.
        let tile = map.neighbors(of: dest.coord).filter { civ.explored.contains($0) }.filter { (canUnitEnter(unit, $0) || $0 == unit.coord) && !dangerousTiles.contains($0) }
            .enumerated().sorted { ($0.element.distance(to: unit.coord), $0.offset) < ($1.element.distance(to: unit.coord), $1.offset) }.map { $0.element }.first { canReach(unit, $0) }
        guard let t = tile else { return }
        // INQTRACE=1: the decision's inputs, beside the reference's own (measurement only)
        if ProcEnv["INQTRACE"] != nil {
            let p = uncivPosition(unit.coord), q = uncivPosition(t)
            print("INQE t=\(uncivTurns) \(civ.nation) at \(p.x),\(p.y) convert=\(cityToConvert?.name ?? "-") deficit=\(deficit) protect=\(toProtect?.name ?? "-") holy=\(holyCity?.name ?? "-") dest=\(dest.name) tile=\(q.x),\(q.y) cities=" + cities(of: unit.civId).map { c in "\(c.name):\(majorityReligion(of: c) ?? "-"):\(c.religionPressure.sorted { $0.key < $1.key }.map { "\($0.key)=\(Int($0.value))" }.joined(separator: "/")):prot\(isProtectedByInquisitor(c))" }.joined(separator: " "))
        }
        moveUnit(unitId, toward: t)
        if ProcEnv["INQTRACE"] != nil, let u = self.unit(unitId) {
            let p = uncivPosition(u.coord)
            print("INQE2 now \(p.x),\(p.y) mp=\(u.movementLeft) owner=\(owningCity(u.coord)?.name ?? "-") canRemove=\(canRemoveHeresy(u, at: dest.coord)) road=\(map[u.coord]?.roads ?? false)")
        }
        // Unciv: `cityToConvert != null && unit.getTile().getCity() == destinationCity` - the tile's city, whichever
        // of the destinations it is, then RemoveHeresy there
        if cityToConvert != nil, let u = self.unit(unitId), owningCity(u.coord)?.id == dest.id, canRemoveHeresy(u, at: dest.coord) { removeHeresy(unitId: unitId, cityId: dest.id) }
    }
    /// Unciv UniqueType.CanRemoveHeresy / PreventSpreadingReligion, asked as MapUnit.hasUnique asks: conditionals and all
    static let canRemoveHeresy = "Can remove other religions from cities"
    static let preventSpreadingReligion = "Prevents spreading of religion to the city it is next to"
    /// Unciv ReligionManager.getHolyCity: the first city in the game (civ by civ) that is the unblocked Holy City of our religion
    private func holyCityOfOwnReligion(_ civ: Civilization) -> City? {
        guard let r = civ.religionName else { return nil }
        return civs.flatMap { cities(of: $0.id) }.first { $0.isHolyCity && $0.holyCityOf == r }
    }
    func determineBestInquisitorCityToConvert(_ unit: Unit) -> City? {
        // Unciv `!unit.hasUnique(UniqueType.CanRemoveHeresy)`: the unit's uniques with their conditionals, read on the unit's
        // tile - the Inquisitor's is "<in [Friendly] tiles>", so one standing outside friendly territory converts nothing
        // (olcek Large game, turn 142: Polynesia's Inquisitor on an unowned coast went to guard its holy city, and ours
        // purged it on arrival, consuming the unit)
        guard let civ = civ(unit.civId), let religion = civ.religionName, unit.religion == religion, unitHasUnique(unit, Self.canRemoveHeresy) else { return nil }
        if let holy = holyCityOfOwnReligion(civ), holy.civId == unit.civId, majorityReligion(of: holy) != religion { return holy }
        // Unciv: a blocked Holy City of this religion comes next
        if let blocked = cities(of: unit.civId).first(where: { $0.holyCityOf == unit.religion && !$0.isHolyCity }) { return blocked }
        // Unciv 5.0.1 (02f5c1e25): `civ.cities().asSequence()` - CivView.cities() is every city of ours; the 4.22.18
        // `.filter { it.getCenterTile().isExplored(unit.civ) } // Cities we know about` is gone
        let relevant = cities(of: unit.civId).filter { c in let m = majorityReligion(of: c); return m != nil && m != religion }
        if let close = relevant.filter({ $0.coord.distance(to: unit.coord) <= 20 }).min(by: { pressureDeficit(of: $0, religion: religion) < pressureDeficit(of: $1, religion: religion) }) { return close }
        return relevant.min { pressureDeficit(of: $0, religion: religion) < pressureDeficit(of: $1, religion: religion) }
    }
    /// Unciv ReligiousUnitAutomation.foundReligion
    func foundReligionWith(_ unitId: Int) {
        guard let unit = unit(unitId), let civ = civ(unit.civId) else { return }
        let here = city(at: unit.coord)
        let target: City? = (here != nil && !here!.isHolyCity) ? here : cities(of: unit.civId).first { !$0.isHolyCity && canUnitEnter(unit, $0.coord) && canReach(unit, $0.coord) }
        guard let city = target else { return }
        if unit.coord != city.coord { moveUnit(unitId, toward: city.coord); return }
        // Unciv UnitActionType.FoundReligion: the prophet is spent here; the name and the beliefs are chosen after
        // all units moved (ReligionAutomation.chooseReligiousBeliefs → foundReligion)
        _ = useProphetForFoundingReligion(unitId: unitId)
    }
    func enhanceReligionWith(_ unitId: Int) {
        guard let unit = unit(unitId) else { return }
        if map[unit.coord]?.isCityCenter != true { _ = tryEnterOwnClosestCity(unitId) }
        guard let u = self.unit(unitId), map[u.coord]?.isCityCenter == true else { return }
        // Unciv UnitActionType.EnhanceReligion: the prophet is spent here; the beliefs are chosen after all units
        // moved (ReligionAutomation.chooseReligiousBeliefs → enhanceReligion) - so a unit moving later this turn does
        // not fight with a belief (Just War) that Unciv only grants once the turn's units are done.
        _ = useProphetForEnhancingReligion(unitId: u.id)
    }
}
