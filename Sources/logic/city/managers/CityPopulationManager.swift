// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
/// Mirror of Unciv `logic/city/managers/CityPopulationManager.kt`: assigning citizens to tiles and specialists.
extension GameState {
    /// Unciv CityPopulationManager.reassignAllPopulation / autoAssignPopulation: greedy assignment of every citizen
    /// to the best tile or specialist slot by Automation.rankStatsForCityWork; locked tiles are kept.
    /// Unciv City.reassignPopulation (or, with onlyFreePopulation, CityPopulationManager.autoAssignPopulation for unassigned citizens only)
    /// Tile.getWorkingCity for every tile the city works: this city's, unless a sister city works it as well and Unciv's
    /// derivation (the owning city if it works the tile, else the owner's first city that does) names that one.
    /// Unciv Tile.getWorkingCity looks among the tile OWNER's cities only: a tile this city re-picked while its
    /// ownership was being relinquished (CityExpansionManager.relinquishOwnership) is in our workedTiles but is
    /// nobody's working tile once another civ owns it.
    /// A tile that a sister city works too stays that city's when Tile.getWorkingCity says so: the owning city if it
    /// works the tile, else the owner's first city (its own list) that does. large12 t=358: France took Singapore, which
    /// worked its own tiles back from Japanese Uxmal; then Uxmal, whose workedTiles still held them until moveToCiv's
    /// stopWorkingTile loop - each round of that loop claimed the rest here, and Uxmal picked them up.
    private func claimWorkedTiles(_ cityId: Int) {
        guard let city = city(cityId) else { return }
        for t in city.workedTiles where map[t]?.ownerCivId == city.civId {
            if let other = map[t]?.workingCityId, other != cityId, let oc0 = self.city(other), oc0.civId == city.civId, oc0.workedTiles.contains(t) {
                if let oc = owningCity(t), oc.workedTiles.contains(t) { map[t]?.workingCityId = oc.id; continue }
                map[t]?.workingCityId = cities(of: city.civId).first { $0.workedTiles.contains(t) }?.id ?? cityId
                continue
            }
            map[t]?.workingCityId = cityId
        }
    }

    func assignWorkers(cityId: Int, onlyFreePopulation: Bool = false, resetLocked: Bool = false, why: String = "?") {
        guard let ci = cityIndex(cityId) else { return }
        if epochsDebug { AI.profile["n.assignWorkers", default: 0] += 1; AI.profile["w." + why, default: 0] += 1 }
        if let w = ProcEnv["WT_CITY"], w == cities[ci].name {
            print("AAWHY t=\(uncivTurns) \(cities[ci].name) why=\(why) only=\(onlyFreePopulation) reset=\(resetLocked) pop=\(cities[ci].population) worked=\(cities[ci].workedTiles.count)")
        }   // Unciv: autoAssignPopulation 552 times in 60 turns of `settled`
        // Unciv autoAssignPopulation ends in `city.cityStats.update()`; its OPENING update happens further
        // down, once the citizens are off their tiles - reassignPopulation clears them before calling it.
        var city = cities[ci]
        // Unciv reassignPopulation: with resetLocked the worked tiles go whatever the focus says.
        let manual = city.cityFocus == "Manual" && !resetLocked
        let manualSpec = city.manualSpecialists   // Unciv: only hand-placed specialists are left alone; autoAssignPopulation still fills empty slots
        if !onlyFreePopulation {
            for t in city.workedTiles where map[t]?.workingCityId == cityId { map[t]?.workingCityId = nil }   // a tile another civ took over may be worked by its new owner
            // Unciv reassignPopulation: `if (resetLocked) { workedTiles = hashSetOf(); lockedTiles = hashSetOf() }
            // else if (cityAIFocus != Manual) workedTiles = lockedTiles` - the locked set as it stands, its walk and its
            // table; a Manual city keeps the set it works. Ours emptied the set and put the locked tiles back sorted by
            // coordinate (and a Manual city's worked tiles after them), so its walk was not the set's.
            if resetLocked {
                // the new locked set leaves the old one to an undo checkpoint sharing it (undoRetiredLockedTiles)
                if undoRetiredLockedTiles != nil && undoRetiredLockedTiles?[cityId] == nil {
                    undoRetiredLockedTiles?[cityId] = LockedTilesSet(tiles: city.lockedTiles, order: city.lockedTilesOrder, table: city.lockedTilesTable)
                }
                city.workedTiles = []; city.workedTilesTable = 0; city.lockedTiles = []; city.lockedTilesTable = 0
            }
            else if !manual { city.workedTiles = lockedTilesWalk(city); city.workedTilesTable = city.lockedTilesTable; city.workedTilesAreLockedTiles = true }
            if !city.manualSpecialists { city.specialists = [:] }
            city.shouldReassignPopulation = false
        }
        // Unciv City.getWorkableTiles + CityPopulationManager: our tiles within the work range, not blockaded,
        // `.filterNot { it.providesYield() }` - Tile.providesYield: a city center (a sister city's too), a worked tile, or an
        // unpillaged improvement / any of allTerrains (the natural wonder included) with "Tile provides yield without assigned population"
        let candidates = map.tilesWithin(city.coord, radius: rs.constants.cityWorkRange).filter { c in
            guard c != city.coord, let t = map[c], t.ownerCivId == city.civId, t.workingCityId == nil, !tileProvidesYield(t) else { return false }
            return !isBlockaded(c, for: city.civId)
        }
        if manualSpec { var assigned = city.specialists.values.reduce(0, +); while city.workedTiles.count + assigned > city.population, let k = city.specialists.keys.sorted().first(where: { (city.specialists[$0] ?? 0) > 0 }) { city.specialists[k]! -= 1; assigned -= 1 } }
        var tileStats: [HexCoord: Stats] = [:]
        for c in candidates { tileStats[c] = self.tileStats(map[c]!, civId: city.civId, city: city) }   // Unciv getTileStats(city, civ)
        var slots: [String: Int] = [:]
        // Unciv getMaxSpecialists: `counter.add(building.newSpecialists())` per built building - a Counter, so a kind is
        // placed where the first building offering it lists it, in that building's json order (Counter.read). Ours took
        // each building's slots sorted by name: RekMOD's Fine Art Specialist {Artist, Writer, Musician} put Musician
        // before Writer, the tie between the two (same culture, same points) went to the Musician, and Egypt's great
        // musician was born at 490 instead of Beijing's at 497 (rek 400+88, reload of Unciv's turn-400 save).
        var slotOrder: [String] = []   // Unciv Counter order: first building that offers the slot
        for b in city.buildings { for (name, n) in rs.buildings[b]?.orderedSpecialistSlots ?? [] { if slots[name] == nil { slotOrder.append(name) }; slots[name, default: 0] += n } }
        var free = city.population - city.workedTiles.count - city.specialists.values.reduce(0, +)
        cities[ci] = city
        // the tiles it keeps working (a Manual city's whole set, the locked ones) are its working tiles again before
        // anything reads them: their workingCityId was cleared above with the rest, and Unciv's Tile.getWorkingCity,
        // derived from workedTiles, never loses them (human sweep g9: Salzburg set to Manual left 4_0 nobody's, and
        // Vienna's Reset citizens took it)
        claimWorkedTiles(cityId)
        // Unciv 5.0.9 autoAssignPopulation: `val freePopulation = getFreePopulation()` is counted FIRST; with nobody to
        // place the city is updated once, `city.cityStats.update()`, and that is all. Otherwise the opening update is
        // `update(updateCivStats = false)` - "civ stats updated at end" - so the ranking below reads the gold the empire
        // had before this city was emptied (5.0.6 opened with the full update).
        let freeBeforeUpdate = free
        if freeBeforeUpdate <= 0 { updateCityStats(city.id, reason: "assign.open"); return }
        updateCityStats(city.id, updateCivStats: false, reason: "assign.open")
        // That update's updateTileStats may stop working a blockaded tile (stopWorkingTile, shouldReassignPopulation).
        // Unciv 5.0.9 counted the free citizens BEFORE it (`repeat(freePopulation)`), so that citizen waits for the next
        // reassignment; the city is read back all the same, or the stale copy would work the tile again.
        city = cities[ci]
        free = freeBeforeUpdate
        var current = currentCityStats(city.id)   // Unciv updates only the running food total while assigning
        // Unciv: `city.currentGPPBonus = city.getGreatPersonPercentageBonus()  // pre-calculate for use in Automation.rankSpecialist`
        // - GreatPersonPointsBreakdown.getPercentagesApplyingToAllGP, Int. Written on the copy the loop ranks with,
        // which goes back into `cities` at the end.
        let assigning = city
        let gppBonus = Int(civPercent(assigning.civId, pattern: "[]% Great Person generation []", city: assigning, filterParamIndex: 1, filterMatches: { self.cityMatchesFilter($0, city: assigning, viewer: assigning.civId) })) + Int(friendshipGreatPersonBoost(assigning.civId))
        city.currentGPPBonus = gppBonus
        let ranking = cityWorkRankingContext(city)   // Unciv 5.0.7 Automation.CityWorkRankingContext: one per pass
        let specialistFoodBonus = 2.0 - cityUniquesCivFirst(city).filter { $0.pattern == "[]% Food consumption by specialists []" && scopeIncludes($0, city: city) }.reduce(2.0) { $0 * (1 + $1.double(0) / 100) }
        // Unciv compareBy(value, longitude, latitude) and takes the maximum, so a tie goes to the largest of those.
        let uncivFrame = UncivSave.Frame.forMap(map)
        func uncivKey(_ c: HexCoord) -> (Int, Int) {
            let p = uncivFrame.unciv(col: c.offsetCol, row: c.offsetRow)
            return (p.x - p.y, p.x + p.y)   // Unciv HexMath longitude, latitude
        }
        while free > 0 {
            var bestTile: HexCoord? = nil; var bestTileValue = 0.0
            if epochsDebug, let want = epochsRankCity, city.name == want {
                let scored = candidates.filter { !city.workedTiles.contains($0) }
                    .map { c -> (String, Double) in
                        let t = map[c]!
                        let up = uncivFrame.unciv(col: c.offsetCol, row: c.offsetRow)
                        return ("(\(up.x),\(up.y))\(t.baseTerrain)/\(t.resource ?? "-")\(t.riverAdjacent ? "+river" : "")<\(t.improvement ?? "-")>[\(tileStats[c]!.food)f\(tileStats[c]!.gold)g\(tileStats[c]!.production)p]", rankStatsForCityWork(tileStats[c]!, city: city, current: current, specialist: false, ranking: ranking))
                    }.sorted { $0.1 > $1.1 }.prefix(8)
                let bestJobDbg = slotOrder.filter { !manualSpec && (city.specialists[$0] ?? 0) < (slots[$0] ?? 0) }.map { ($0, rankSpecialist($0, city: city, current: current, ranking: ranking)) }.max { $0.1 < $1.1 }
                print("RANKE t=\(turn) surplus=\(current.foodSurplus) pop=\(city.population) free=\(free) happy=\(happiness(of: city.civId)) hb=\({ let h = happinessBreakdown(city.civId); return h.rows.map { "\($0.0):\($0.1)" }.sorted().joined(separator: ",") + ",total:\(h.total)" }()) growthPct=\(current.growthPercent) constr=\(city.currentProduction?.name ?? "-") netGold=\(netGoldPerTurn(city.civId)) goldRows=[\(statMapForNextTurn(city.civId).filter { $0.1.gold != 0 }.map { "\($0.0):\($0.1.gold)" }.joined(separator: ","))] goldFloat=\(statMapForNextTurn(city.civId).reduce(Float(0)) { $0 + Float($1.1.gold) }) cityGold=[\(cities(of: city.civId).map { "\($0.name):\(currentCityStats($0.id).total.gold)" }.joined(separator: ","))] job=\(bestJobDbg.map { "\($0.0)=\($0.1)" } ?? "-") | " + scored.map { "\($0.0)=\($0.1)" }.joined(separator: " "))
            }
            for c in candidates where !city.workedTiles.contains(c) {
                let v = rankStatsForCityWork(tileStats[c]!, city: city, current: current, specialist: false, ranking: ranking)
                if bestTile == nil || v > bestTileValue || (v == bestTileValue && uncivKey(c) > uncivKey(bestTile!)) { bestTile = c; bestTileValue = v }
            }
            var bestJob: String? = nil; var bestJobValue = 0.0
            for name in slotOrder where !manualSpec && (city.specialists[name] ?? 0) < (slots[name] ?? 0) {
                let v = rankSpecialist(name, city: city, current: current, ranking: ranking)
                if bestJob == nil || v > bestJobValue { bestJob = name; bestJobValue = v }
            }
            if ProcEnv["WT_CITY"] == city.name {
                let bp = bestTile.map { uncivPosition($0) }
                print("AAE t=\(uncivTurns) \(city.name) free=\(free) tile=\(bp.map { "(\($0.x),\($0.y))" } ?? "nil") v=\(Float(bestTileValue)) job=\(bestJob ?? "nil") v=\(Float(bestJobValue)) spec=\(city.specialists) food=\(Float(current.foodSurplus))")
            }
            // Unciv repeat(freePopulation): a round that places nobody does not end the loop.
            // Unciv: `if (valueBestTile > valueBestSpecialist) { if (bestTile != null) ... } else if (bestJob != null)` -
            // a round the tiles win without a tile to offer places nobody, it does not fall through to a specialist.
            if bestTileValue > bestJobValue { if let t = bestTile { city.workedTilesWithItem(t, walk: workedTilesWalk(city)); current.foodSurplus += tileStats[t]!.food } }   // city.workTile
            else if let j = bestJob { city.specialists[j, default: 0] += 1; current.foodSurplus += specialistFoodBonus }
            free -= 1
        }
        cities[ci] = city
        // Unciv Tile.getWorkingCity looks among the tile OWNER's cities only: a tile this city re-picked while its
        // ownership was being relinquished (CityExpansionManager.relinquishOwnership) is in our workedTiles but is
        // nobody's working tile once another civ owns it.
        // A tile that a sister city works too stays that city's when Tile.getWorkingCity says so: the owning city if it
        // works the tile, else the owner's first city (its own list) that does. large12 t=358: France took Singapore, which
        // worked its own tiles back from Japanese Uxmal; then Uxmal, whose workedTiles still held them until moveToCiv's
        // stopWorkingTile loop - each round of that loop claimed the rest here, and Uxmal picked them up.
        claimWorkedTiles(cityId)
        if epochsDebug, let want = epochsRankCity, city.name == want {
            let w = city.workedTiles.map { c -> String in let p = uncivPosition(c); return "\(p.x),\(p.y)" }.sorted().joined(separator: " ")
            print("RANKEND t=\(turn) \(city.name) pop=\(city.population) worked=\(city.workedTiles.count) spec=\(city.specialists.values.reduce(0, +)) [\(w)]")
        }
        updateCityStats(city.id, reason: "assign.close")   // Unciv CityStats.update(updateCivStats = true)
    }

    /// Unciv City.stopWorkingTile: a tile that is no longer worked is unlocked as well.
    @discardableResult
    func stopWorkingTile(cityId: Int, _ c: HexCoord) -> Bool {
        guard let ci = cityIndex(cityId), cities[ci].workedTiles.contains(c) else { return false }
        cities[ci].lockedTiles.remove(c)   // unlockTile
        cities[ci].workedTilesWithoutItem(c, walk: workedTilesWalk(cities[ci]))   // `workedTiles = workedTiles.withoutItem(tile.position)`
        if map[c]?.workingCityId == cityId { map[c]?.workingCityId = nil }
        return true
    }

    /// Unciv Civilization.setTransients (Civilization.kt:989-994): once a civ's cities have set their transients, "clean
    /// 'worked' tiles that are not under the Civ's control" - `for (city in cities) for (tile in city.getWorkedTiles().toList())
    /// if (tile.getOwner() != this) city.stopWorkingTile(tile)`, so the tile is unlocked as well and no citizen takes its
    /// place. Every load (the Unciv file's importer and SaveManager's own-save path: Resume, the load screen,
    /// loadLatestAutosave, a scenario) and every Next Turn clone run it: the other cities of a city's old owner keep the tiles of a city it
    /// traded away or lost in their workedTiles (City.moveToCiv leaves them alone) until their own
    /// unassignExtraPopulation - Egypt's Giza working Memphis's Old Faithful (+3 happiness) after Memphis went to Greece.
    func releaseForeignWorkedTiles() {
        for civ in civs {
            for cid in civ.cityIds {
                guard let city = city(cid) else { continue }
                for t in workedTilesWalk(city) where map[t]?.ownerCivId != civ.id { stopWorkingTile(cityId: cid, t) }
            }
        }
    }

    /// Unciv CityPopulationManager.unassignExtraPopulation: drop tiles we may no longer work, cap specialists, then remove the worst
    /// tile (locked tiles +10) or specialist until the citizens fit the population
    func unassignExtraPopulation(cityId: Int) {
        guard let ci = cityIndex(cityId) else { return }
        var city = cities[ci]
        // Unciv unassignExtraPopulation tests owner, working city and work range only - a blockaded tile is
        // dropped by CityStats.updateTileStats instead. `city.stopWorkingTile(tile)` unlocks it as well; the tiles go
        // in the walk of `getWorkedTiles().toList()`, each one a new set (withoutItem).
        for t in workedTilesWalk(city) where map[t]?.ownerCivId != city.civId || t.distance(to: city.coord) > rs.constants.cityWorkRange
            || (map[t]?.workingCityId != nil && map[t]?.workingCityId != cityId) {
            city.lockedTiles.remove(t); city.workedTilesWithoutItem(t, walk: workedTilesWalk(city))
            if map[t]?.workingCityId == cityId { map[t]?.workingCityId = nil }
        }
        // Unciv: `for ((name, max) in getMaxSpecialists()) if (allocations[name] > max) allocations[name] = max` -
        // only the kinds some building still offers are capped; the loop below deals with the rest.
        var maxSpecialists: [String: Int] = [:]
        for b in city.buildings { for (name, n) in rs.buildings[b]?.specialistSlots ?? [:] { maxSpecialists[name, default: 0] += n } }
        for (name, n) in city.specialists { if let cap = maxSpecialists[name], n > cap { city.specialists[name] = cap } }
        cities[ci] = city
        // Automation.rankTileForCityWork / rankSpecialist read the STORED city stats (city.cityStats.currentCityStats)
        // and the tile's stats for THIS city (tile.stats.getTileStats(city, civ)).
        let current = currentCityStats(city.id)
        var ranking = cityWorkRankingContext(city)   // Unciv makes one per call here: again each round, as the city changes
        func tileValue(_ t: HexCoord) -> Double { map[t].map { rankStatsForCityWork(tileStats($0, civId: city.civId, city: city), city: city, current: current, specialist: false, ranking: ranking) } ?? 0 }
        if ProcEnv["UNASSQ"] == city.name, city.workedTiles.count + city.specialists.values.reduce(0, +) > city.population {
            print("UNASSE t=\(uncivTurns) \(city.name) pop=\(city.population) " + workedTilesWalk(city).map { t in let p = uncivPosition(t); return "\(p.x),\(p.y)=\(Float(tileValue(t)))" }.joined(separator: " ") + " spec=\(city.specialists)")
        }
        while city.workedTiles.count + city.specialists.values.reduce(0, +) > city.population {
            ranking = cityWorkRankingContext(city)
            // Unciv `city.getWorkedTiles().minByOrNull` walks the workedTiles HashSet<Vector2>: of two tiles worth the same,
            // the one first in hash order goes (a razed Breda kept its Aluminum hill, ours its Stone) - over the table the
            // set sits in: the previous round's withoutItem copy keeps the table of the size before it.
            let worstTile = workedTilesWalk(city).min { tileValue($0) + (city.lockedTiles.contains($0) ? 10 : 0) < tileValue($1) + (city.lockedTiles.contains($1) ? 10 : 0) }
            let valueWorstTile = worstTile.map(tileValue) ?? 0
            // Unciv `specialistAllocations.keys.minByOrNull`: the Counter's order, the first minimum kept
            let jobs = city.orderedSpecialistKeys.filter { (city.specialists[$0] ?? 0) > 0 }
            let worstJob = city.manualSpecialists ? nil : jobs.min { rankSpecialist($0, city: city, current: current, ranking: ranking) < rankSpecialist($1, city: city, current: current, ranking: ranking) }
            let valueWorstJob = worstJob.map { rankSpecialist($0, city: city, current: current, ranking: ranking) } ?? 0
            if let job = worstJob, let tile = worstTile {
                if valueWorstTile < valueWorstJob { city.lockedTiles.remove(tile); city.workedTilesWithoutItem(tile, walk: workedTilesWalk(city)); if map[tile]?.workingCityId == cityId { map[tile]?.workingCityId = nil } } else { city.specialists[job, default: 0] -= 1 }
            } else if let job = worstJob { city.specialists[job, default: 0] -= 1 }
            else if let tile = worstTile { city.lockedTiles.remove(tile); city.workedTilesWithoutItem(tile, walk: workedTilesWalk(city)); if map[tile]?.workingCityId == cityId { map[tile]?.workingCityId = nil } }
            else if let job = jobs.min(by: { rankSpecialist($0, city: city, current: current, ranking: ranking) < rankSpecialist($1, city: city, current: current, ranking: ranking) }) { city.specialists[job, default: 0] -= 1 }
            else { break }
        }
        city.specialists = city.specialists.filter { $0.value > 0 }
        cities[ci] = city
    }

    /// Unciv CityTurnManager.chooseCityFocus
    func chooseCityFocus(_ city: City) -> String {
        if city.population <= 3 { return "NoFocus" }
        switch city.currentProduction {
        case .building(let b)?: if rs.buildings[b]?.isWonder == true || rs.buildings[b]?.uniques.contains("Spaceship part") == true { return "ProductionFocus" }
        case .unit(let u)?: if rs.units[u]?.isSpaceshipPart == true { return "ProductionFocus" }
        default: break
        }
        return "NoFocus"
    }

    /// Unciv Automation.getFoodModWeight
    func foodModWeight(_ city: City, surplusFood: Double) -> Double {
        if happiness(of: city.civId) < -8 { return 0 }
        if !(civ(city.civId)?.isPlayer ?? false) { return 1.5 }
        if GameState.evlogOn { hbr("C6.humanFoodWeight", city.civId) }
        if city.cityFocus == "NoFocus" {
            if city.population < 5 { return 2 }
            // `surplusFood > city.population.getFoodToNextPopulation() / (10 * speed)`: Int / (Int * Float) - all in Float, so
            // 67 / (10 * 0.67f) is 10.0f (Quick) and a surplus of 10 is not above it; in Double it was 9.9999997 and was
            if Float(surplusFood) > Float(Int(growthCost(city))) / (Float(10) * Float(speed.modifier)) { return 0.75 }
        }
        return 1
    }

    /// Unciv 5.0.7 Automation.CityWorkRankingContext: what one population pass asks once instead of per tile. The growth
    /// bonuses are now summed over ONE food (`getGrowthBonus(1f)`, + 0.25f on We Love The King Day) and multiplied in,
    /// all in Float - not summed over the tile's own growth food, which rounded differently.
    struct CityWorkRankingContext {
        var happiness: Int
        var civGoldNegative: Bool
        var allTechsResearched: Bool
        var growthMultiplier: Double
        var specialistHappinessBonus: Double
    }
    func cityWorkRankingContext(_ city: City) -> CityWorkRankingContext {
        let happy = happiness(of: city.civId)
        var bonus = 1.0
        if let gb = Epochs.CityStats(city: city, state: self, only: Epochs.CityStats.growthBonusPatterns) {
            for st in gb.getGrowthBonus(1).values { bonus = Stats.f32(bonus + st.food) }
        }
        if city.isCelebrating && happy >= 0 { bonus = Stats.f32(bonus + 0.25) }
        let ctx = UniqueContext(civId: city.civId, city: city)
        var specialistHappiness = 0.0
        for u in cityUniquesCivFirst(city) where u.pattern == "[]% Unhappiness from [] []" && u.param(1) == "Specialists" && scopeIncludes(u, city: city) && conditionalsHold(u, ctx) { specialistHappiness = Stats.f32(specialistHappiness - Stats.f32(u.double(0) / 100)) }
        return CityWorkRankingContext(happiness: happy, civGoldNegative: netGoldPerTurn(city.civId) < 0, allTechsResearched: allTechsResearched(city.civId),
                                      growthMultiplier: bonus, specialistHappinessBonus: specialistHappiness)
    }

    /// Unciv Automation.rankStatsForCityWork
    func rankStatsForCityWork(_ stats: Stats, city: City, current: CityStats, specialist: Bool, ranking: CityWorkRankingContext) -> Double {
        var y = stats
        if specialist {
            // Unciv 4.22.15 Automation.rankStatsForCityWork no longer asks FoodConsumptionBySpecialists here (4.22.1 took
            // `(params[0] / 100) * 2` food off a specialist for it); calcFoodEaten alone counts specialist food now.
            // Unciv computes all of this in Float, and this is the number that decides which tile a citizen
            // works - so a tie broken the wrong way here shows up directly in the dumped `worked[...]` list.
            y.happiness = Stats.f32(y.happiness + ranking.specialistHappinessBonus)
            if y.science == 3 || y.science >= 5 { y.science = Stats.f32(y.science * Stats.f32(1.3)) }
        }
        let surplusFood = current.foodSurplus
        let starving = surplusFood < 0
        // Unciv CityStats.canConvertFoodToProduction + getProductionFromExcessiveFood (stepped)
        let convertsFood: Bool = {
            switch city.currentProduction {
            case .unit(let n)?: return rs.units[n]?.excessFoodToProduction == true
            case .building(let b)?: return rs.buildings[b]?.uniques.contains("Excess Food converted to Production when under construction") == true
            default: return false
            }
        }()
        if surplusFood > 0 && convertsFood {
            func fromExcess(_ f: Double) -> Double { f >= 4 ? 2 + (f / 4).rounded(.towardZero) : f >= 2 ? 2 : f >= 1 ? 1 : 0 }
            y.production = Stats.f32(y.production + Stats.f32(fromExcess(Stats.f32(surplusFood + y.food)) - fromExcess(surplusFood)))
            y.food = 0
        }
        var feedFood = 0.0
        if starving { feedFood = max(0, min(y.food, -surplusFood)) }
        var growthFood = y.food - feedFood
        if city.avoidGrowth { growthFood = 0 }   // Unciv: only count food that keeps the city from starving
        y.food = 1
        y.applyRankingWeights()
        let foodBaseWeight = y.food
        y.food = Stats.f32(feedFood * Stats.f32(foodBaseWeight * 8))
        if !current.nullifiesGrowth {
            let newGrowth = max(0, Stats.f32(growthFood * ranking.growthMultiplier))
            y.food = Stats.f32(y.food + Stats.f32(Stats.f32(newGrowth * foodBaseWeight) * foodModWeight(city, surplusFood: surplusFood)))
        }
        if city.population < 10 { y.science = Stats.f32(y.science / 2) }
        if ranking.civGoldNegative { y.gold = Stats.f32(y.gold * 2) }
        if ranking.happiness < 5 { y.happiness = Stats.f32(y.happiness * 2) }   // Unciv 4.22.7: `getHappiness() < 5` (was < 0)
        if ranking.allTechsResearched { y.science = 0 }
        if city.currentProduction == nil { y.production = Stats.f32(y.production / 6) }   // Unciv PerpetualConstruction (Idle included)
        if specialist, ProcEnv["WT_CITY"] == city.name { print("RANKSE allTechs=\(allTechsResearched(city.civId)) pop=\(city.population) goldNext=\(civ(city.civId)?.statsForNextTurn?.gold ?? -999) happy=\(happiness(of: city.civId)) perpetual=\(city.currentProduction == nil) y=\(y)") }
        // Apply City focus (Unciv CityFocus.getStatMultiplier): `currentStat * statMultiplier` is Float * Float; both are
        // Float values, so the Double product is exact and one f32 rounding gives Kotlin's result
        for (stat, mf) in focus(of: city).multipliers {
            let m = Double(mf)
            switch stat {
            case "Food": y.food = Stats.f32(y.food * m); case "Production": y.production = Stats.f32(y.production * m)
            case "Gold": y.gold = Stats.f32(y.gold * m); case "Science": y.science = Stats.f32(y.science * m)
            case "Culture": y.culture = Stats.f32(y.culture * m); case "Happiness": y.happiness = Stats.f32(y.happiness * m)
            case "Faith": y.faith = Stats.f32(y.faith * m); default: break
            }
        }
        return y.sum
    }

    /// Unciv Automation.rankSpecialist
    func rankSpecialist(_ name: String, city: City, current: CityStats, ranking: CityWorkRankingContext) -> Double {
        guard let sp = rs.specialists[name] else { return 0 }
        // Unciv CityStats.getStatsOfSpecialist: base stats plus "[stats] from every specialist [cityFilter]" bonuses.
        var stats = sp.stats
        let pool = cityUniques(city, only: ["[] from every specialist []", "[] from every specialist", "[] from every []"])   // (one gathering for the two walks)
        for u in pool where (u.pattern == "[] from every specialist []" || u.pattern == "[] from every specialist") && scopeIncludes(u, city: city) { if let st = u.stats { stats += st } }
        for u in pool where u.pattern == "[] from every []" && u.param(1) == name && scopeIncludes(u, city: city) { if let st = u.stats { stats += st } }   // Unciv StatsFromObject
        var rank = rankStatsForCityWork(stats, city: city, current: current, specialist: true, ranking: ranking)
        if ProcEnv["WT_CITY"] == city.name { print("SPECE \(name) stats=\(stats) rankStats=\(Float(rank))") }
        // Unciv: `gpp = gpp * (100 + city.currentGPPBonus) / 100` then `rank += gpp` - Float at every step. The bonus is
        // the STORED field autoAssignPopulation last wrote; ours recomputed it live on every call, so the unassignment
        // (which never refreshes it) ranked with a Garden, a policy or a friendship Unciv's field did not hold yet.
        var gpp = Double(sp.greatPersonPoints.values.reduce(0, +))
        gpp = Stats.f32(Stats.f32(gpp * Double(100 + city.currentGPPBonus)) / 100)
        rank = Stats.f32(rank + gpp)
        return rank
    }

    /// Unciv City.reassignPopulationDeferred: at once for a human player (`civ.isCurrentPlayer() && civ.isHuman()` - a human
    /// under AutoPlay too: a policy, a tile or a purchase its automation makes reassigns at once), otherwise at the next
    /// turn start; the headless run plays the player as an AI. isCurrentPlayer is `gameInfo.currentPlayerCiv == this`,
    /// which GameInfo.nextTurn sets only when the walk stops at the next human: through the AIs' turns that follow a
    /// human's it is still that human's, and a hot-seat human whose turn it is not waits for its turn start.
    func reassignPopulationDeferred(_ ci: Int) {
        guard cities.indices.contains(ci) else { return }
        if civ(cities[ci].civId)?.isPlayer == true && !epochsAutoplay && cities[ci].civId == currentHumanId { assignWorkers(cityId: cities[ci].id, why: "CityPopulationManager:18100") } else { cities[ci].shouldReassignPopulation = true }
    }

    /// Unciv City.unlockTile: `lockedTiles.remove(tile.position)` - while workedTiles IS lockedTiles (reassignPopulation's
    /// `workedTiles = lockedTiles`, see City.workedTilesAreLockedTiles) the tile stops being worked as well, and with it
    /// Tile.getWorkingCity, which Unciv derives from the cities' workedTiles.
    func unlockTile(_ ci: Int, _ c: HexCoord) {
        cities[ci].lockedTiles.remove(c)
        if !cities[ci].workedTiles.contains(c), map[c]?.workingCityId == cities[ci].id { map[c]?.workingCityId = nil }
    }

    /// Unciv City.lockTile / unlockTile: only a worked tile can be locked, and citizens are not reassigned
    func toggleLockedTile(cityId: Int, _ c: HexCoord) {
        guard let ci = cityIndex(cityId), c != cities[ci].coord else { return }
        if cities[ci].lockedTiles.contains(c) { unlockTile(ci, c) }
        else if cities[ci].workedTiles.contains(c) { cities[ci].lockedTiles.insert(c) }
    }

    /// Unciv CityScreen.tileWorkedIconOnClick on a workable tile: work it while a citizen is free and it yields nothing yet,
    /// otherwise stop working it (City.workTile / stopWorkingTile)
    func toggleWorkedTile(cityId: Int, _ c: HexCoord) {
        guard let ci = cityIndex(cityId), !cities[ci].isPuppet, c != cities[ci].coord, let t = map[c], t.ownerCivId == cities[ci].civId,
              map.tilesWithin(cities[ci].coord, radius: rs.constants.cityWorkRange).contains(c), !isBlockaded(c, for: cities[ci].civId),
              // CityTileGroup.update's WORKABLE: not worked by another city, with a yield (getTileStats(viewingCiv, cityView))
              t.workingCityId == nil || t.workingCityId == cityId, !tileStats(t, civId: cities[ci].civId, city: cities[ci]).isEmpty else { return }
        let city = cities[ci]
        let free = city.population - city.workedTiles.count - city.specialists.values.reduce(0, +)
        if !tileProvidesYield(t) && free > 0 {
            cities[ci].workedTilesWithItem(c, walk: workedTilesWalk(cities[ci])); map[c]?.workingCityId = cityId   // city.workTile
        } else if city.workedTiles.contains(c) {
            cities[ci].lockedTiles.remove(c); cities[ci].workedTilesWithoutItem(c, walk: workedTilesWalk(cities[ci])); map[c]?.workingCityId = nil   // city.stopWorkingTile
        }
        invalidateHappiness(city.civId)
        // Unciv tileWorkedIconOnClick: `cityView.updateCityStats()` (CityStats.update()) after either branch
        updateCityStats(cityId, reason: "CityScreen.tileWorkedIconOnClick")
    }
}

// MARK: - Unciv CityScreenTileTable.TileBuyMenu: buy every purchasable tile of a ring at once
extension GameState {
}
