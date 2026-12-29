// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation

/// Fields added after a save was written fall back to their default instead of failing the whole save.
@propertyWrapper
struct Lenient<T: Codable & DefaultProvidable>: Codable {
    var wrappedValue: T
    init(wrappedValue: T) { self.wrappedValue = wrappedValue }
    init(from decoder: Decoder) throws { wrappedValue = (try? T(from: decoder)) ?? T.defaultValue }
    func encode(to encoder: Encoder) throws { try wrappedValue.encode(to: encoder) }
}
protocol DefaultProvidable { static var defaultValue: Self { get } }

extension Int: DefaultProvidable { static var defaultValue: Int { 0 } }

extension Double: DefaultProvidable { static var defaultValue: Double { 0 } }

extension Bool: DefaultProvidable { static var defaultValue: Bool { false } }

extension String: DefaultProvidable { static var defaultValue: String { "" } }

extension Array: DefaultProvidable where Element: Codable { static var defaultValue: [Element] { [] } }

extension Dictionary: DefaultProvidable where Key: Codable, Value: Codable { static var defaultValue: [Key: Value] { [:] } }

extension Set: DefaultProvidable where Element: Codable { static var defaultValue: Set<Element> { [] } }

extension Optional: DefaultProvidable where Wrapped: Codable { static var defaultValue: Wrapped? { nil } }

extension KeyedDecodingContainer {
    func decode<T>(_ type: Lenient<T>.Type, forKey key: Key) throws -> Lenient<T> {
        (try? decodeIfPresent(Lenient<T>.self, forKey: key)) ?? Lenient(wrappedValue: T.defaultValue)
    }
}

/// Unciv `@Transient`: a field that is never written to a save and comes back from one as its default.
@propertyWrapper
struct Transient<T: Codable & DefaultProvidable>: Codable {
    var wrappedValue: T
    init(wrappedValue: T) { self.wrappedValue = wrappedValue }
    init(from decoder: Decoder) throws { wrappedValue = T.defaultValue }
    func encode(to encoder: Encoder) throws {}
}

extension KeyedDecodingContainer {
    func decode<T>(_ type: Transient<T>.Type, forKey key: Key) throws -> Transient<T> { Transient(wrappedValue: T.defaultValue) }
}

extension KeyedEncodingContainer {
    mutating func encode<T>(_ value: Transient<T>, forKey key: Key) throws {}
}

/// Unciv BackwardCompatibility (BackwardCompatibility.kt), the parts GameInfo.setTransients runs on every load
/// (GameInfo.kt:739, 807-810): what a mod no longer defines is taken out of the game rather than refusing the save,
/// and every unit gets its unit type's starting promotions.
extension GameState {
    /// Unciv removeMissingModReferences (BackwardCompatibility.kt:26-41), in its order: the tiles' terrain features,
    /// resources, improvements, improvement queue and natural wonders (Tile.removeMissingTerrainModReferences,
    /// Tile.kt:1009-1019), units of a type the ruleset does not have and promotions it does not have, great person
    /// points of units it does not have, pillaged improvements and roads when it has no "Repair", last-seen improvements,
    /// each city's buildings, queue and progress, techs and policies, and a starting era it does not have.
    func removeMissingModReferences() {
        let rs = self.rs
        func knownImprovement(_ n: String) -> Bool { rs.improvements[n] != nil || n == Names.barbarianCamp || n == Names.ancientRuins }
        for i in map.tiles.indices {
            let t = map.tiles[i]
            if t.features.contains(where: { rs.terrains[$0] == nil }) { map.tiles[i].features = t.features.filter { rs.terrains[$0] != nil } }
            if let r = t.resource, rs.resources[r] == nil { map.tiles[i].resource = nil }
            if let imp = t.improvement, !knownImprovement(imp) { map.tiles[i].improvement = nil }
            // Unciv improvementQueue: `any { !in tileImprovements } -> clear()` - the one in progress and the one queued after it
            if [t.improvementInProgress, t.queuedImprovement].contains(where: { $0.map { !knownImprovement($0) } ?? false }) {
                map.tiles[i].improvementInProgress = nil; map.tiles[i].improvementTurnsLeft = 0
                map.tiles[i].queuedImprovement = nil; map.tiles[i].queuedImprovementTurns = 0
            }
            if let w = t.naturalWonder, rs.terrains[w] == nil { map.tiles[i].naturalWonder = nil }
        }
        // removeUnitsAndPromotions (:47-57): Tile.removeUnit drops the unit from its tile and nothing else
        if units.contains(where: { rs.units[$0.name] == nil }) { units.removeAll { rs.units[$0.name] == nil } }
        for i in units.indices where units[i].promotions.contains(where: { rs.promotions[$0] == nil }) {
            units[i].promotions.removeAll { rs.promotions[$0] == nil }
        }
        // removeMissingGreatPersonPoints (:59-69)
        for i in civs.indices {
            for k in civs[i].greatGeneralPoints.keys where rs.units[k] == nil { civs[i].greatGeneralPoints[k] = nil }
            for k in civs[i].greatPersonPoints.keys where rs.units[k] == nil { civs[i].greatPersonPoints[k] = nil }
        }
        // removeOldPillagedImprovements (:71-83): Constants.repair
        if rs.improvements["Repair"] == nil {
            for i in map.tiles.indices {
                if map.tiles[i].roadPillaged { map.tiles[i].roads = false; map.tiles[i].railroad = false; map.tiles[i].roadPillaged = false; map.tiles[i].roadOwner = nil }
                if map.tiles[i].pillaged { map.tiles[i].improvement = nil; map.tiles[i].pillaged = false }
            }
        }
        // removeMissingLastSeenImprovements (:85-90)
        for i in civs.indices where civs[i].lastSeenImprovement.values.contains(where: { !knownImprovement($0) }) {
            civs[i].lastSeenImprovement = civs[i].lastSeenImprovement.filter { knownImprovement($0.value) }
        }
        // handleMissingReferencesForEachCity (:92-117): a construction is invalid when it is no building, no unit and no
        // PerpetualConstruction (ours keep the perpetual one in convertProductionTo)
        func validConstruction(_ p: Production) -> Bool { rs.buildings[p.name] != nil || rs.units[p.name] != nil }
        for i in cities.indices {
            let c = cities[i]
            if c.buildings.contains(where: { rs.buildings[$0] == nil }) { cities[i].buildings = c.buildings.filter { rs.buildings[$0] != nil } }
            if let p = c.currentProduction, !validConstruction(p) { cities[i].currentProduction = nil }
            if c.productionQueue.contains(where: { !validConstruction($0) }) { cities[i].productionQueue = c.productionQueue.filter(validConstruction) }
            if cities[i].currentProduction == nil, let next = cities[i].productionQueue.first { cities[i].currentProduction = next; cities[i].productionQueue.removeFirst() }
            for k in c.inProgressConstructions.keys where rs.buildings[k] == nil && rs.units[k] == nil && !City.perpetualConstructions.contains(k) {
                cities[i].inProgressConstructions[k] = nil
                cities[i].inProgressOrder.removeAll { $0 == k }   // `inProgressConstructions.remove(construction)`: put again, it goes last
            }
        }
        // removeMissingInternationalProjects (5.0.10): a project the ruleset lacks, or has as another kind of building
        for name in internationalProjects.keys where rs.buildings[name]?.isInternationalProject != true { internationalProjects[name] = nil }
        // removeTechAndPolicies (:119-133): techsResearched, techsToResearch (our current tech and queue), adoptedPolicies
        // (a policy branch is in Unciv's ruleset.policies too)
        for i in civs.indices {
            let c = civs[i]
            if c.techs.contains(where: { rs.techs[$0] == nil }) { civs[i].techs = c.techs.filter { rs.techs[$0] != nil } }
            if let t = c.currentTech, rs.techs[t] == nil { civs[i].currentTech = nil }
            if c.techQueue.contains(where: { rs.techs[$0] == nil }) { civs[i].techQueue = c.techQueue.filter { rs.techs[$0] != nil } }
            if civs[i].currentTech == nil, let next = civs[i].techQueue.first { civs[i].currentTech = next; civs[i].techQueue.removeFirst() }
            func knownPolicy(_ p: String) -> Bool { rs.policies[p] != nil || rs.policyBranches.contains { $0.name == p } }
            if c.policies.contains(where: { !knownPolicy($0) }) { civs[i].policies = c.policies.filter(knownPolicy) }
            if c.openBranches.contains(where: { !knownPolicy($0) }) { civs[i].openBranches = c.openBranches.filter(knownPolicy) }
        }
        // updateMissingStartingEra (:49-52): `ruleset.eras.keys.first()`; ours keeps "" for the first era
        if !settings.startingEra.isEmpty, rs.era(named: settings.startingEra) == nil, let first = rs.eras.first { settings.startingEra = first.name }
    }

    // Unciv 4.22.4 (#15644) dropped guaranteeUnitPromotions: a unit that lost a starting promotion keeps it lost on load.
}
