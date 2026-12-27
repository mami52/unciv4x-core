// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation

extension GameState {
    /// Unciv UseGoldAutomation.maybeBuyCityTiles
    func maybeBuyCityTiles(_ civId: Int) {
        if epochsNoTileBuy { return }
        // Unciv: `if (gameInfo.turns < (speed.scienceCostModifier * 20).toInt()) return` - the Float product truncated,
        // on Unciv's zero-based counter (uncivTurns).
        guard let civ = civ(civId), civ.gold > 0, uncivTurns >= Int(Float(speed.scienceCostModifier) * 20) else { return }
        for entry in highlyDesirableTilesToCityMap(civ) {
            let tile = entry.tile
            // Unciv `value.minBy { it.getCenterTile().aerialDistanceTo(key) }`: the first of the nearest
            var closest: City? = nil
            for c in entry.cities where closest == nil || c.coord.distance(to: tile) < closest!.coord.distance(to: tile) { closest = c }
            guard let best = closest.flatMap({ self.city($0.id) }) else { continue }
            let path = tilePathToBuy(from: best, to: tile)
            guard !path.isEmpty else { continue }
            var spent = 0, bought: [HexCoord] = [], ranOutOfMoney = false
            for step in path {
                guard let now = self.city(best.id), purchasableTiles(now).contains(step) else { ranOutOfMoney = true; break }
                let cost = tilePurchaseCost(now, tile: step)
                guard (self.civ(civId)?.gold ?? 0) >= Double(cost), buyTile(cityId: best.id, step) else { ranOutOfMoney = true; break }
                spent += cost
                bought.append(step)
            }
            // Unciv buys the path and reverts it as a whole, because each purchase makes the next one dearer
            if ranOutOfMoney {
                // Unciv relinquishes EVERY tile of the path, the ones it never got to buy too: each call still ends in
                // updateOurTiles + cityStats.update, so the city's stats are refreshed for its current construction
                // (Athens, having just switched to a building, got Republic's +5% before its production was added).
                for b in path { relinquishOwnership(cityId: best.id, b, evenIfNotOwned: !bought.contains(b)) }
                if let idx = civIndex(civId) { civs[idx].gold += Double(spent); goldTrace(civId, Double(spent)) }
            }
        }
    }
    /// Unciv UseGoldAutomation.getHighlyDesirableTilesToCityMap (rewritten in 5.0.7): the wanted tiles within 2 of a city,
    /// each with the cities that could take it; with none of them and gold to spare, up to `eagerToBuyCount` tiles within 3.
    private func highlyDesirableTilesToCityMap(_ civ: Civilization) -> [(tile: HexCoord, cities: [City])] {
        let civId = civ.id
        let visible = visibleTiles(for: civId), counts = resourceCounts(civId)
        let owned = cities(of: civId).filter { !$0.isPuppet && !$0.razing }
        var valueCache: [HexCoord: Int] = [:]   // rankTileForExpansion by the first city that asks
        func type(_ c: HexCoord) -> String? { map[c]?.resource.flatMap { rs.resources[$0]?.resourceType } }
        func isHighlyDesirable(_ c: HexCoord, _ city: City, eager: Bool) -> Bool {
            guard let t = map[c], visible.contains(c), t.ownerCivId == nil, map.neighbors(of: c).contains(where: { city.tiles.contains($0) }) else { return false }
            if t.naturalWonder != nil { return true }
            if let r = t.resource, canSeeResource(r, civId: civId), type(c) == "Luxury" || type(c) == "Strategic", eager || (counts[r] ?? 0) < 2 { return true }
            let rank = valueCache[c] ?? rankTileForExpansion(c, city: city)
            valueCache[c] = rank
            if eager { return rank < 300 }
            let y = yields(of: t, for: civId)
            return Float(y.food) + Float(y.production) >= 3
        }
        func scan(_ radius: Int, eager: Bool) -> [(tile: HexCoord, cities: [City])] {
            var found: [HexCoord] = [], byTile: [HexCoord: [City]] = [:]
            for city in owned {
                for c in map.tilesInDistanceUncivOrder(city.coord, radius: radius) where isHighlyDesirable(c, city, eager: eager) {
                    if byTile[c] == nil { found.append(c) }
                    byTile[c, default: []].append(city)
                }
            }
            // natural wonder, luxury, strategic - the raw resource, seen or not -, then getTileRank(null), the same 2000 for
            // all: a stable sort of the HashMap<Tile, ..>'s own walk (the reference runs with every identity hash = 1)
            func order(_ c: HexCoord) -> Int { map[c]?.naturalWonder != nil ? 0 : type(c) == "Luxury" ? 1 : type(c) == "Strategic" ? 2 : 3 }
            func key(_ c: HexCoord) -> (Int, Int) { (map[c]?.naturalWonder != nil ? 0 : 1, order(c) == 0 ? (type(c) == "Luxury" ? 1 : type(c) == "Strategic" ? 2 : 3) : order(c)) }
            return JavaHash1Set.iterationOrder(found).enumerated().sorted { a, b in
                let ka = key(a.element), kb = key(b.element)
                return ka != kb ? ka < kb : a.offset < b.offset
            }.map { ($0.element, byTile[$0.element] ?? []) }
        }
        let highlyDesirable = scan(2, eager: false)
        // "TODO this needs a better heuristic"
        var tileCost = 0, tileCount = 0, productionCost = 0
        for city in owned {
            if let next = chooseNewTileToOwn(city) { tileCost += tilePurchaseCost(city, tile: next); tileCount += 1 }
            if let p = city.currentProduction, let cost = getStatBuyCost(p, city: city, stat: "Gold") { productionCost += cost }
        }
        let fuzzyFactor = Int(Float(50) * Float(speed.goldCostModifier)) + (tileCount == 0 ? 1 : tileCost / tileCount)
        let eagerToBuyCount = fuzzyFactor == 0 ? 0 : (Int(civ.gold) - (productionCost + fuzzyFactor)) / fuzzyFactor
        if eagerToBuyCount <= 0 || !highlyDesirable.isEmpty { return highlyDesirable }
        // We have a large gold surplus - so try to buy more tiles
        return Array(scan(3, eager: true).prefix(eagerToBuyCount))
    }
}
