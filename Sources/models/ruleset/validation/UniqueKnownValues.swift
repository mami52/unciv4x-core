// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation

/// Unciv UniqueParameterType.getKnownValuesForAutocomplete (UniqueParameterType.kt) and Countables.getKnownValuesForAutocomplete
/// (Countables.kt:565-570): the values a parameter of each kind is known to take on a ruleset, in the order of Kotlin's
/// LinkedHashSet (`staticKnownValues + ruleset.x.keys + ...`, a value met again keeps its first place) - what
/// UniqueBuilderScreen offers in a parameter's select box (UniqueBuilderScreen.kt:169-190) and what
/// UniqueValidator.addPossibleMisspellings compares a parameter with (UniqueValidator.kt:170-185).
extension UniqueParameterChecker {
    /// Constants.all
    private static let allKeyword = ["All", "all"]
    /// Stat.names(): Stat.entries in their order
    private static var statNamesInOrder: [String] { statNames }
    /// Stat.statsWithCivWideField in its order
    private static let civWideStats = ["Gold", "Science", "Culture", "Faith", "Happiness"]
    /// ResourceType.entries
    private static let resourceTypes = ["Luxury", "Strategic", "Bonus"]

    /// Kotlin `a + b + ...` of sets: every value once, at its first place
    private static func linked(_ parts: [String]...) -> [String] {
        var seen = Set<String>(), out: [String] = []
        for part in parts { for v in part where seen.insert(v).inserted { out.append(v) } }
        return out
    }
    /// String.fillPlaceholders(param) of a one-placeholder text: the "[...]" replaced by "[param]"
    private static func fill(_ text: String, _ param: String) -> String {
        guard let open = text.firstIndex(of: "["), let close = text[open...].firstIndex(of: "]") else { return text }
        return String(text[..<open]) + "[" + param + "]" + String(text[text.index(after: close)...])
    }

    private var unitNames: [String] { rs.unitOrder.filter { rs.units[$0] != nil } }
    private var unitTypeNames: [String] { rs.unitTypeOrder.filter { rs.unitTypes[$0] != nil } }
    private var promotionNames: [String] { rs.promotionOrder.map(\.name) }
    private var nationNames: [String] { rs.nationOrder.filter { rs.nations[$0] != nil } }
    private var buildingNames: [String] { rs.buildingOrder.filter { rs.buildings[$0] != nil } }
    private var terrainNames: [String] { rs.terrainOrder.filter { rs.terrains[$0] != nil } }
    private var resourceNames: [String] { rs.resourceOrder.filter { rs.resources[$0] != nil } }
    private var improvementNames: [String] { rs.improvementOrder.filter { rs.improvements[$0] != nil } }
    private var techNames: [String] { rs.techOrder }
    private var policyMapNames: [String] { rs.policyOrder }
    private var eraNamesInOrder: [String] { rs.eras.map(\.name) }

    /// UniqueParameterType.getKnownValuesForAutocomplete(ruleset) of `type` (the ruleset does not change under a checker:
    /// each type's values are computed once)
    func knownValues(_ type: UniqueParamType) -> [String] {
        if let hit = knownValuesCache[type] { return hit }
        let v = computeKnownValues(type)
        knownValuesCache[type] = v
        return v
    }
    private func computeKnownValues(_ type: UniqueParamType) -> [String] {
        typealias C = UniqueParameterChecker
        switch type {
        case .number, .positiveNumber, .nonNegativeNumber, .fraction, .relativeNumber, .stats, .terrainFeature, .modName,
             .validationWarning, .civilopediaLink, .comment, .leaderTitle, .unknown:
            return []   // staticKnownValues: emptySet()
        case .countable: return countableKnownValues()
        case .keywordAll: return C.allKeyword
        case .combatantFilter: return C.linked(["City"], knownValues(.mapUnitFilter), knownValues(.cityFilter), knownValues(.inCityFilter))
        case .mapUnitFilter:
            return C.linked(["Wounded", "Fortified", "Barbarians", "Barbarian", "City-State", "Embarked", "Non-City", "other"], promotionNames,
                            knownValues(.civFilter), knownValues(.baseUnitFilter))
        case .baseUnitFilter:
            return C.linked(["Melee", "Ranged", "Civilian", "Military", "non-air", "Nuclear Weapon", "Great Person", "Religious", "relevant"] + C.allKeyword,
                            unitNames, knownValues(.unitTypeFilter), knownValues(.techFilter))
        case .unitTypeFilter: return C.linked(["Land", "Water", "Air"], unitTypeNames)
        case .unitName: return unitNames
        case .greatPerson: return greatPersonList   // `ruleset.units.filter { it.value.hasUnique(UniqueType.GreatPerson) }.keys`
        case .statName: return C.statNamesInOrder
        case .civWideStatName: return C.civWideStats
        case .civFilter: return C.linked(["AI player", "Human player", "Open Borders", "Friendly", "Hostile", "Known"], knownValues(.nationFilter))
        case .nationFilter: return C.linked(["City-States", "City-State", "Major"] + C.allKeyword, nationNames)
        case .cityFilter: return C.cityFilterList
        case .inCityFilter: return C.inCityFilterList
        case .buildingName: return buildingNames
        case .buildingFilter:
            return C.linked(["Building", "Buildings", "Wonder", "Wonders", "National Wonder", "National", "World Wonder", "World", "International Project"] + C.statNamesInOrder + C.allKeyword,
                            buildingNames, knownValues(.techFilter))
        case .populationFilter:
            return C.linked(["Population", "Specialists", "Unemployed", "Followers of the Majority Religion", "Followers of this Religion"], rs.specialistOrder)
        case .terrainFilter:
            return C.linked(["Terrain", "Coastal", "River", "Open terrain", "Rough terrain", "Water resource", "resource", "Foreign Land", "Foreign",
                             "Friendly Land", "Friendly", "Enemy Land", "Enemy", "your", "Unowned", "Terrain Feature", "Featureless", "Fresh Water",
                             "non-fresh water", "Natural Wonder", "Impassable", "Land", "Water"] + C.resourceTypes.map { $0 + " resource" } + C.allKeyword,
                            terrainNames, resourceNames)
        case .tileFilter:
            return C.linked(["unimproved", "improved", "worked", "pillaged", "All Road", "Great Improvement"], knownValues(.improvementFilter), knownValues(.terrainFilter))
        case .simpleTerrain: return C.linked(["Elevated", "Water", "Land"], terrainNames)
        case .baseTerrain: return terrainNames.filter { let t = rs.terrains[$0]?.type; return t == .land || t == .water }
        case .terrainName: return terrainNames
        case .regionType: return C.linked(["Hybrid"], regionTypeList)
        case .terrainQuality: return ["Undesirable", "Food", "Desirable", "Production"]
        case .promotion: return promotionNames
        case .era: return eraNamesInOrder
        case .eraFilter: return C.linked(["any era", "Starting Era"], eraNamesInOrder.flatMap { [$0, "pre-[\($0)]", "post-[\($0)]"] })
        case .speed: return rs.speeds.map(\.name)
        case .difficulty: return rs.difficulties.map(\.name)
        case .improvementName: return improvementNames.filter { $0 != "Cancel improvement order" }
        case .improvementFilter: return C.linked(["Improvement", "All Road", "Great Improvement", "Great"] + C.allKeyword, knownValues(.improvementName))
        case .resource: return resourceNames
        case .stockpiledResource: return resourceNames.filter { rs.resources[$0]?.isStockpiled == true }
        case .stockpile: return C.linked(resourceNames.filter { rs.resources[$0]?.isStockpiled == true }, C.statNamesInOrder, ["Stored Food", "Golden Age points"])
        case .resourceFilter: return C.linked(["any"] + C.allKeyword, resourceNames, C.resourceTypes, C.statNamesInOrder)
        case .beliefTypeName: return ["None", "Pantheon", "Founder", "Follower", "Enhancer", "Any"]
        case .spyAction: return ["None", "Moving", "Establishing Network", "Observing City", "Stealing Tech", "Rigging Elections", "Coup", "Counter-intelligence", "Dead"]
        case .belief: return rs.beliefList.map(\.name)
        case .religionFilter: return ["any", "major", "enhanced", "your", "foreign", "enemy"]
        case .foundingOrEnhancing: return ["founding", "enhancing"]
        case .event: return C.linked(rs.events.map(\.name))
        case .technology: return techNames
        case .techFilter: return C.linked(C.allKeyword, techNames, knownValues(.eraFilter))
        case .specialist: return rs.specialistOrder
        case .policy: return policyMapNames
        case .policyFilter: return C.linked(C.allKeyword, policyMapNames, rs.policyBranches.map { "[\($0.name)] branch" })
        case .victoryT: return C.linked(rs.victories.map(\.name))
        case .unitNameGroup: return rs.unitNameGroupOrder
        case .costOrStrength: return ["Cost", "Strength"]
        case .unitTriggerTarget: return ["This Unit", "Target Unit"]
        }
    }

    /// Countables.getKnownValuesForAutocomplete: every entry's known values, in Countables.entries order (Countables.kt:38-480;
    /// the default is `setOf(text)`)
    private func countableKnownValues() -> [String] {
        typealias C = UniqueParameterChecker
        let unitsAndTypes = unitTypeNames + unitNames
        return C.linked(
            [],                                                                         // Integer
            ["turns"], ["year"], ["Cities"], ["Units"],                                 // Turns, Year, Cities, Units
            C.statNamesInOrder,                                                         // Stats
            (C.statNamesInOrder + resourceNames).map { C.fill("[stat/resource] Per Turn", $0) },   // StatOrResourcePerTurn
            ["Completed Policy branches"],                                              // PolicyBranches
            ["[cityFilter] Cities"],                                                    // FilteredCities
            unitsAndTypes.map { "[\($0)] Units" },                                      // FilteredUnits
            unitsAndTypes.map { "Carried [\($0)] units" },                              // Carried
            [], [], [], [],                                                             // FilteredBuildings(+ByCivs), FilteredPopulation, FilteredCitiesByCivs
            knownValues(.policyFilter).map { C.fill("Adopted [policyFilter] Policies", $0) },       // FilteredPolicies
            [],                                                                         // FilteredPoliciesByCivs
            knownValues(.techFilter).map { C.fill("Researched [techFilter] Technologies", $0) },    // FilteredTechnologies
            knownValues(.civFilter).map { C.fill("Known [civFilter] Civilizations", $0) },          // KnownCivs
            knownValues(.civFilter).map { C.fill("Remaining [civFilter] Civilizations", $0) },      // RemainingCivs
            [], [], [], [],                                                             // WorkedTilesCity, WorkedTiles, OwnedTiles, TileFilterTiles
            resourceNames,                                                              // TileResources
            [],                                                                         // TileResourcesByCivs
            ["City-States"],                                                            // CityStates (deprecated, still an entry)
            ["Era number"],                                                             // EraNumber
            C.statNamesInOrder.map { "Speed modifier for [\($0)]" },                   // GameSpeedModifier
            [])                                                                         // Expression
    }
}
