// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation

/// Mirror of Unciv `models/ruleset/unique/LocalUniqueCache.kt`: caching the results of a getMatchingUniques
/// lookup. The cache is invalidated whenever anything feeding it changes (see `invalidateCaches`), so callers
/// never see a stale pool.
extension GameState {
    /// Empire-wide uniques: nation, adopted policies, opened branches, global rules, wonders in any city.
    /// Multiplied in the civ's own context (Civilization.getMatchingUniques with civInfo.state): no city, no tile.
    func civUniques(_ civId: Int) -> [Unique] { civUniquePools(civId).multiplied }

    /// The same pool before Unique.getMultiplied: a city asks Civilization.getMatchingUniques with ITS state
    /// (City.getMatchingUniques), so the "for every" multipliers are counted there - "for every adjacent [Mountain]"
    /// around the city's centre, a countable with the city's values. See `cityContextCivUniques`.
    func civUniquesBase(_ civId: Int) -> [Unique] { civUniquePools(civId).base }
    /// The ones of one pattern, in the pool's order (Unciv's UniqueMap is keyed by type the same way).
    func civUniquesBase(_ civId: Int, pattern: String) -> [Unique] { civUniquePools(civId).baseByPattern[pattern] ?? [] }
    /// The ones of a few patterns, in the pool's order: the patterns' places in the pool merged.
    func civUniquesBase(_ civId: Int, only: Set<String>) -> [Unique] {
        let pools = civUniquePools(civId)
        if only.count == 1, let p = only.first { return pools.baseByPattern[p] ?? [] }
        var places: [Int] = []
        for p in only { places += pools.basePlaces[p] ?? [] }
        if places.isEmpty { return [] }
        places.sort()
        return places.map { pools.base[$0] }
    }

    private func civUniquePools(_ civId: Int) -> CivUniquePools {
        if let cached = civUniquesCache[civId] { return cached }
        let base = computeCivUniques(civId)
        var places: [String: [Int]] = [:]
        for (i, u) in base.enumerated() { places[u.pattern, default: []].append(i) }
        let pools = CivUniquePools(base: base, multiplied: multiplied(base, UniqueContext(civId: civId)), baseByPattern: Dictionary(grouping: base, by: { $0.pattern }), basePlaces: places)
        civUniquesCache[civId] = pools
        return pools
    }

    /// The civ's uniques as `city.getMatchingUniques(type, ctx)` yields them (Civilization.getMatchingUniques):
    /// multiplied in the asking context (the city's state, or a tile's) rather than the civ's. Only the BUILDINGS'
    /// "in this city" uniques stay home (City.getMatchingUniquesWithNonLocalEffects; computeCivUniques leaves them
    /// out); the nation's, the policies', the founder beliefs' and the rest come whole - RekMOD's Missionary Zeal
    /// "All newly-trained [Missionary] units [in this city] receive the [Missionary Zeal] promotion" is a founder belief.
    /// Civ6-mod's GlobalUniques "[5]% Food is carried over after population increases [in this city]" is one too.
    func cityContextCivUniques(_ civId: Int, _ ctx: UniqueContext) -> [Unique] {
        multiplied(civUniquesBase(civId), ctx)
    }
}

/// See GameState.civUniquesCache.
struct CivUniquePools {
    let base: [Unique]
    let multiplied: [Unique]
    let baseByPattern: [String: [Unique]]
    let basePlaces: [String: [Int]]
}
