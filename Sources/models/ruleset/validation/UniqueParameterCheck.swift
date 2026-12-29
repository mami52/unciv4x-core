// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation

/// Unciv UniqueTarget (UniqueTarget.kt): what objects a UniqueType may be put on, with its inheritance (a Building accepts
/// what a Global accepts) and its modifier type - all 34 entries, for the mod checker. The game's own UniqueTarget (the
/// source an applied unique came from) is a separate, smaller enum.
enum UniqueTargetType: String, CaseIterable {
    case triggerable = "Triggerable", unitTriggerable = "UnitTriggerable", global = "Global"
    case nation = "Nation", personality = "Personality", era = "Era", tech = "Tech", policy = "Policy"
    case founderBelief = "FounderBelief", followerBelief = "FollowerBelief"
    case building = "Building", wonder = "Wonder", internationalProject = "InternationalProject"
    case unitAction = "UnitAction", unit = "Unit", unitType = "UnitType", promotion = "Promotion"
    case terrain = "Terrain", improvement = "Improvement", resource = "Resource", ruins = "Ruins"
    case globalUniques = "GlobalUniques", speed = "Speed", difficulty = "Difficulty", tutorial = "Tutorial"
    case cityState = "CityState", modOptions = "ModOptions", event = "Event", eventChoice = "EventChoice", victory = "Victory"
    case conditional = "Conditional", triggerCondition = "TriggerCondition", unitTriggerCondition = "UnitTriggerCondition"
    case unitActionModifier = "UnitActionModifier", metaModifier = "MetaModifier"

    enum ModifierType { case none, conditional, other }

    var inheritsFrom: UniqueTargetType? {
        switch self {
        case .unitTriggerable, .global, .followerBelief, .improvement: return .triggerable
        case .nation, .era, .tech, .policy, .founderBelief, .building, .resource, .globalUniques, .cityState: return .global
        case .wonder, .internationalProject: return .building
        case .unitAction, .ruins, .eventChoice: return .unitTriggerable
        case .unit: return .unitAction
        case .unitType, .promotion: return .unit
        case .speed, .difficulty: return .globalUniques
        default: return nil
        }
    }
    var modifierType: ModifierType {
        switch self {
        case .conditional: return .conditional
        case .triggerCondition, .unitTriggerCondition, .unitActionModifier, .metaModifier: return .other
        default: return .none
        }
    }
    /// UniqueTarget.canAcceptUniqueTarget: `self` (an object's target) takes uniques declared for `target`
    func canAccept(_ target: UniqueTargetType) -> Bool {
        if self == target { return true }
        return inheritsFrom?.canAccept(target) ?? false
    }
    /// UniqueTarget.isAcceptableModifierFor (UniqueTarget.kt:85-112) - `uniqueSource` the unique's sourceObjectType
    func isAcceptableModifier(for unique: UniqueTypeInfo, isTriggerable: Bool, uniqueSource: UniqueTargetType?) -> Bool {
        switch self {
        case .triggerCondition: return isTriggerable
        case .unitTriggerCondition:
            if isTriggerable && uniqueSource?.canAccept(.unit) == true { return true }
            return unique.targets.contains { UniqueTargetType.unitTriggerable.canAccept($0) }
        case .unitActionModifier: return unique.targets.contains { UniqueTargetType.unitAction.canAccept($0) }
        default: return true
        }
    }
}

/// Unciv UniqueType.UniqueParameterErrorSeverity, from least to most severe
enum UniqueParamSeverity: Int, Comparable {
    case possibleFilteringUnique = 0, rulesetSpecific, rulesetInvariant
    static func < (a: UniqueParamSeverity, b: UniqueParamSeverity) -> Bool { a.rawValue < b.rawValue }
    /// getRulesetErrorSeverity
    var rulesetErrorSeverity: RulesetErrorSeverity {
        switch self {
        case .possibleFilteringUnique: return .WarningOptionsOnly
        case .rulesetSpecific: return .Warning
        case .rulesetInvariant: return .Error
        }
    }
    static let all: Set<UniqueParamSeverity> = [.possibleFilteringUnique, .rulesetSpecific, .rulesetInvariant]
    /// UniqueValidator.extensionModParameterSeverities
    static let extensionMod: Set<UniqueParamSeverity> = [.possibleFilteringUnique, .rulesetInvariant]
    /// UniqueValidator.disabledUniqueParameterSeverities
    static let disabledUnique: Set<UniqueParamSeverity> = [.rulesetInvariant]
}

/// Unciv UniqueParameterType (UniqueParameterType.kt): the parameter kinds a UniqueType's text names, each with the check
/// UniqueValidator.getComplianceErrors asks of a parameter's text (getErrorSeverity). The entry names are Unciv's.
enum UniqueParamType: String, CaseIterable {
    case number = "Number", positiveNumber = "PositiveNumber", nonNegativeNumber = "NonNegativeNumber", fraction = "Fraction"
    case relativeNumber = "RelativeNumber", countable = "Countable", keywordAll = "KeywordAll", combatantFilter = "CombatantFilter"
    case mapUnitFilter = "MapUnitFilter", baseUnitFilter = "BaseUnitFilter", unitTypeFilter = "UnitTypeFilter", unitName = "UnitName"
    case greatPerson = "GreatPerson", stats = "Stats", statName = "StatName", civWideStatName = "CivWideStatName", civFilter = "CivFilter"
    case nationFilter = "NationFilter", cityFilter = "CityFilter", inCityFilter = "InCityFilter", buildingName = "BuildingName", buildingFilter = "BuildingFilter"
    case populationFilter = "PopulationFilter", terrainFilter = "TerrainFilter", tileFilter = "TileFilter", simpleTerrain = "SimpleTerrain"
    case baseTerrain = "BaseTerrain", terrainFeature = "TerrainFeature", terrainName = "TerrainName", regionType = "RegionType"
    case terrainQuality = "TerrainQuality", promotion = "Promotion", era = "Era", eraFilter = "EraFilter", speed = "Speed"
    case difficulty = "Difficulty", improvementName = "ImprovementName", improvementFilter = "ImprovementFilter", resource = "Resource"
    case stockpiledResource = "StockpiledResource", stockpile = "Stockpile", resourceFilter = "ResourceFilter"
    case beliefTypeName = "BeliefTypeName", spyAction = "SpyAction", belief = "Belief", religionFilter = "ReligionFilter"
    case foundingOrEnhancing = "FoundingOrEnhancing", event = "Event", technology = "Technology", techFilter = "TechFilter"
    case specialist = "Specialist", policy = "Policy", policyFilter = "PolicyFilter", victoryT = "VictoryT"
    case unitNameGroup = "UnitNameGroup", costOrStrength = "CostOrStrength", unitTriggerTarget = "UnitTriggerTarget"
    case modName = "ModName", validationWarning = "ValidationWarning", civilopediaLink = "CivilopediaLink", comment = "Comment"
    case leaderTitle = "LeaderTitle", unknown = "Unknown"

    /// UniqueParameterType.parameterName - the placeholder name in a UniqueType's text, what UniqueComplianceError lists
    var parameterName: String {
        switch self {
        case .number: return "amount"
        case .positiveNumber: return "positiveAmount"
        case .nonNegativeNumber: return "nonNegativeAmount"
        case .fraction: return "fraction"
        case .relativeNumber: return "relativeAmount"
        case .countable: return "countable"
        case .keywordAll: return "'all'"
        case .combatantFilter: return "combatantFilter"
        case .mapUnitFilter: return "mapUnitFilter"
        case .baseUnitFilter: return "baseUnitFilter"
        case .unitTypeFilter: return "unitType"
        case .unitName: return "unit"
        case .greatPerson: return "greatPerson"
        case .stats: return "stats"
        case .statName: return "stat"
        case .civWideStatName: return "civWideStat"
        case .civFilter: return "civFilter"
        case .nationFilter: return "nationFilter"
        case .cityFilter: return "cityFilter"
        case .inCityFilter: return "inCityFilter"
        case .buildingName: return "buildingName"
        case .buildingFilter: return "buildingFilter"
        case .populationFilter: return "populationFilter"
        case .terrainFilter: return "terrainFilter"
        case .tileFilter: return "tileFilter"
        case .simpleTerrain: return "simpleTerrain"
        case .baseTerrain: return "baseTerrain"
        case .terrainFeature: return "terrainFeature"
        case .terrainName: return "terrainName"
        case .regionType: return "regionType"
        case .terrainQuality: return "terrainQuality"
        case .promotion: return "promotion"
        case .era: return "era"
        case .eraFilter: return "eraFilter"
        case .speed: return "speed"
        case .difficulty: return "difficulty"
        case .improvementName: return "improvementName"
        case .improvementFilter: return "improvementFilter"
        case .resource: return "resource"
        case .stockpiledResource: return "stockpiledResource"
        case .stockpile: return "stockpile"
        case .resourceFilter: return "resourceFilter"
        case .beliefTypeName: return "beliefType"
        case .spyAction: return "spyAction"
        case .belief: return "belief"
        case .religionFilter: return "religionFilter"
        case .foundingOrEnhancing: return "foundingOrEnhancing"
        case .event: return "event"
        case .technology: return "tech"
        case .techFilter: return "techFilter"
        case .specialist: return "specialist"
        case .policy: return "policy"
        case .policyFilter: return "policyFilter"
        case .victoryT: return "victoryType"
        case .unitNameGroup: return "unitNameGroup"
        case .costOrStrength: return "costOrStrength"
        case .unitTriggerTarget: return "unitTriggerTarget"
        case .modName: return "modFilter"
        case .validationWarning: return "validationWarning"
        case .civilopediaLink: return "pediaLink"
        case .comment: return "comment"
        case .leaderTitle: return "leaderTitle"
        case .unknown: return "param"
        }
    }
}

/// The ruleset facts UniqueParameterType's checks read (UniqueParameterType.kt), gathered once per validator; each
/// getErrorSeverity is answered from them and cached per parameter text as getParamTypeErrorSeverityCached does
/// (UniqueValidator.kt:394-406).
final class UniqueParameterChecker {
    let rs: Ruleset
    private var cache: [UniqueParamType: [String: UniqueParamSeverity?]] = [:]
    private lazy var policyNames: Set<String> = Set(rs.policies.keys).union(rs.policyBranches.map(\.name))
    private lazy var policyBranchNames: Set<String> = Set(rs.policyBranches.map(\.name))
    private lazy var eraNames: Set<String> = Set(rs.eras.map(\.name))
    private lazy var speedNames: Set<String> = Set(rs.speeds.map(\.name))
    private lazy var difficultyNames: Set<String> = Set(rs.difficulties.map(\.name))
    private lazy var eventNames: Set<String> = Set(rs.events.map(\.name))
    private lazy var victoryNames: Set<String> = Set(rs.victories.map(\.name))
    /// IHasUniques.hasTagUnique (UniqueMap.tagUniqueMap): the placeholder texts of an object kind's uniques
    private lazy var promotionTags: Set<String> = tags(rs.promotions.values.map(\.uniques))
    private lazy var nationTags: Set<String> = tags(rs.nations.values.map(\.uniques))
    private lazy var buildingTags: Set<String> = tags(rs.buildings.values.map(\.uniques))
    private lazy var improvementTags: Set<String> = tags(rs.improvements.values.map(\.uniques))
    private lazy var techTags: Set<String> = tags(rs.techs.values.map(\.uniques))
    private lazy var policyTags: Set<String> = tags(rs.policyBranches.flatMap { [$0.uniques] + $0.policies.map(\.uniques) })
    private lazy var beliefTags: Set<String> = tags(rs.beliefs.values.map(\.uniques))
    /// String.isFilteringUniqueIn: a unique's raw text, as written, of an object kind
    private lazy var unitUniqueTexts: Set<String> = Set(rs.units.values.flatMap(\.uniques))
    private lazy var unitTypeUniqueTexts: Set<String> = Set(rs.unitTypes.values.flatMap(\.uniques))
    private lazy var terrainUniqueTexts: Set<String> = Set(rs.terrains.values.flatMap(\.uniques))
    private lazy var resourceUniqueTexts: Set<String> = Set(rs.resources.values.flatMap(\.uniques))
    /// GreatPerson.getKnownValuesForAutocomplete / isKnownValue (UniqueParameterType.kt:190-193): the units that
    /// `hasUnique(UniqueType.GreatPerson)` - in GameContext.EmptyState, where only a unique whose modifiers are all of the
    /// Other kind holds - in the units' order
    lazy var greatPersonList: [String] = {
        let gp = UniqueTypeInfo.byName["GreatPerson"]?.placeholder
        return rs.unitOrder.compactMap { rs.units[$0] }.filter { UniqueParameterChecker.hasInEmptyState($0.uniques, gp) }.map(\.name)
    }()
    private lazy var greatPersonNames: Set<String> = Set(greatPersonList)
    /// RegionType (UniqueParameterType.kt:398-408): the terrains that hasUnique(RegionRequirePercentSingleType or
    /// RegionRequirePercentTwoTypes) in GameContext.EmptyState, in the terrains' order
    lazy var regionTypeList: [String] = {
        let a = UniqueTypeInfo.byName["RegionRequirePercentSingleType"]?.placeholder, b = UniqueTypeInfo.byName["RegionRequirePercentTwoTypes"]?.placeholder
        return rs.terrainOrder.compactMap { rs.terrains[$0] }.filter { UniqueParameterChecker.hasInEmptyState($0.uniques, a) || UniqueParameterChecker.hasInEmptyState($0.uniques, b) }.map(\.name)
    }()
    private lazy var regionTypeTerrains: Set<String> = Set(regionTypeList)
    /// IHasUniques.hasUnique(type) in GameContext.EmptyState (UniqueMap.hasUnique): a unique of the pattern whose modifiers all
    /// hold there (emptyStateHolds), not a timed one ("for [] turns", Unique.isTimedTriggerable)
    static func hasInEmptyState(_ uniques: [String], _ pattern: String?) -> Bool {
        guard let pattern else { return false }
        return uniques.contains { let u = Unique($0); return u.pattern == pattern && !u.conditionals.contains { $0.pattern == timedPattern } && u.conditionals.allSatisfy(emptyStateHolds) }
    }
    private static let timedPattern = UniqueTypeInfo.byName["ConditionalTimedUnique"]?.placeholder ?? "\u{0}"
    private static func emptyStatePatterns(_ names: [String]) -> Set<String> { Set(names.compactMap { UniqueTypeInfo.byName[$0]?.placeholder }) }
    /// The modifiers Conditionals.conditionalApplies finds true in GameContext.EmptyState (no game, civ, city, unit, tile or
    /// region) whatever their parameters: no resource is held, nobody has built anything, no unit has used an action or is
    /// stacked, no region is of the type
    private static let emptyStateTrue = emptyStatePatterns(["ConditionalWithoutResource", "ConditionalBuildingNotBuiltByAnybody",
        "ConditionalHasNotUsedOtherActions", "ConditionalNotStackedWithUnit", "ConditionalInRegionExceptOfType"])
    private static let tutorialsEnabledPattern = UniqueTypeInfo.byName["ConditionalTutorialsEnabled"]?.placeholder ?? "\u{0}"
    private static let tutorialCompletedPattern = UniqueTypeInfo.byName["ConditionalTutorialCompleted"]?.placeholder ?? "\u{0}"
    private static let countableComparisons: [String: ([Int]) -> Bool] = {
        var out: [String: ([Int]) -> Bool] = [:]
        let pairs: [(String, ([Int]) -> Bool)] = [("ConditionalCountableEqualTo", { $0[0] == $0[1] }), ("ConditionalCountableDifferentThan", { $0[0] != $0[1] }),
            ("ConditionalCountableMoreThan", { $0[0] > $0[1] }), ("ConditionalCountableLessThan", { $0[0] < $0[1] }),
            ("ConditionalCountableBetween", { $0[1] <= $0[0] && $0[0] <= $0[2] })]
        for (n, f) in pairs { if let p = UniqueTypeInfo.byName[n]?.placeholder { out[p] = f } }
        return out
    }()
    /// Conditionals.conditionalApplies(null, modifier, GameContext.EmptyState): a modifier of the Other kind; one of
    /// emptyStateTrue; the tutorial modifiers on the player's settings; a countable comparison of whole numbers (Countables.
    /// Integer counts without a game; every other countable is null there, and the comparison false). "<with [X]% chance>"
    /// draws on the unique's identity hash in Unciv - not reproducible, taken as false.
    static func emptyStateHolds(_ c: Unique) -> Bool {
        if GameState.otherModifierPatterns.contains(c.pattern) || emptyStateTrue.contains(c.pattern) { return true }
        if c.pattern == tutorialsEnabledPattern { return Tutorial.enabled }
        if c.pattern == tutorialCompletedPattern { return Tutorial.tasksDone.contains(c.param(0)) }
        if let compare = countableComparisons[c.pattern] {
            let numbers = c.params.compactMap { Int32($0).map(Int.init) }
            return numbers.count == c.params.count && numbers.count >= (c.params.count == 3 ? 3 : 2) && compare(numbers)
        }
        return false
    }
    /// UnitNameGroup.isKnownValue (UniqueParameterType.kt:615-620): a group's tag uniques, conditionals ignored
    private lazy var unitNameGroupTags: Set<String> = tags(rs.unitNameGroupList.map(\.uniques))

    /// getKnownValuesForAutocomplete per parameter type, filled on first ask (UniqueKnownValues.swift) - the misspelling hints
    /// ask it for every compliance error of a mod
    var knownValuesCache: [UniqueParamType: [String]] = [:]

    init(_ rs: Ruleset) { self.rs = rs }

    private func tags(_ holders: [[String]]) -> Set<String> { Set(holders.flatMap { $0.map { Unique($0).pattern } }) }

    static let all: Set<String> = ["All", "all"]   // Constants.all
    /// Stat.entries in their order
    static let statNames = ["Production", "Food", "Gold", "Science", "Culture", "Happiness", "Faith"]
    static let statsWithCivWideField: Set<String> = ["Gold", "Science", "Culture", "Faith", "Happiness"]
    /// Stats.isStats (Stats.kt:251-254): "([+-])(\d+) (Stat)" joined by ", ", the whole string
    static func isStats(_ s: String) -> Bool {
        guard let f = s.first, f == "+" || f == "-" else { return false }
        let one = "([+-])(\\d+) (" + statNames.joined(separator: "|") + ")"
        return s.range(of: "^" + one + "(, " + one + ")*$", options: .regularExpression) != nil
    }
    /// Kotlin String.toIntOrNull: an optional sign and digits, within Int
    static func kotlinInt(_ s: String) -> Int? { Int32(s).map(Int.init) }

    /// UniqueParameterType.getErrorSeverity
    func severity(_ type: UniqueParamType, _ text: String) -> UniqueParamSeverity? {
        if let byText = cache[type], let hit = byText[text] { return hit }
        let s = computeSeverity(type, text)
        cache[type, default: [:]][text] = .some(s)
        return s
    }

    private func viaKnown(_ known: Bool, _ severityDefault: UniqueParamSeverity = .rulesetSpecific) -> UniqueParamSeverity? { known ? nil : severityDefault }
    /// getErrorSeverityForFilter: MultiFilter with forUniqueValidityTests (a negation is known when its inner part is)
    private func forFilter(_ text: String, _ isKnown: (String) -> Bool) -> UniqueParamSeverity? {
        UniqueParameterChecker.validityMultiFilter(text, isKnown) ? nil : .possibleFilteringUnique
    }
    /// MultiFilter.multiFilter(input, filterFunction, forUniqueValidityTests = true) (MultiFilter.kt): no trimming
    static func validityMultiFilter(_ input: String, _ f: (String) -> Bool) -> Bool {
        if input.hasPrefix("{") && input.hasSuffix("}") && input.contains("} {") {
            let inner = String(input.dropFirst().dropLast())
            return inner.components(separatedBy: "} {").allSatisfy { validityMultiFilter($0, f) }
        }
        if input.hasSuffix("]") && input.hasPrefix("non-[") {
            return validityMultiFilter(String(input.dropFirst(5).dropLast()), f)
        }
        return f(input)
    }

    private func computeSeverity(_ type: UniqueParamType, _ p: String) -> UniqueParamSeverity? {
        let invariant = UniqueParamSeverity.rulesetInvariant
        switch type {
        case .number, .relativeNumber: return UniqueParameterChecker.kotlinInt(p) != nil ? nil : invariant
        case .positiveNumber: return (UniqueParameterChecker.kotlinInt(p).map { $0 > 0 } ?? false) ? nil : invariant
        case .nonNegativeNumber: return (UniqueParameterChecker.kotlinInt(p).map { $0 >= 0 } ?? false) ? nil : invariant
        case .fraction: return UniqueParameterChecker.kotlinFloat(p) ? nil : invariant
        case .countable: return countableSeverity(p)
        case .keywordAll: return viaKnown(UniqueParameterChecker.all.contains(p), invariant)
        case .comment, .unknown: return nil
        case .stats: return viaKnown(UniqueParameterChecker.isStats(p), invariant)
        case .statName: return viaKnown(UniqueParameterChecker.statNames.contains(p), invariant)
        case .civWideStatName: return viaKnown(UniqueParameterChecker.statsWithCivWideField.contains(p), invariant)
        case .terrainQuality: return viaKnown(["Undesirable", "Food", "Desirable", "Production"].contains(p), invariant)
        case .beliefTypeName: return viaKnown(["None", "Pantheon", "Founder", "Follower", "Enhancer", "Any"].contains(p), invariant)
        case .spyAction: return viaKnown(["None", "Moving", "Establishing Network", "Observing City", "Stealing Tech", "Rigging Elections", "Coup", "Counter-intelligence", "Dead"].contains(p), invariant)
        case .foundingOrEnhancing: return viaKnown(p == "founding" || p == "enhancing", invariant)
        case .costOrStrength: return viaKnown(p == "Cost" || p == "Strength", invariant)
        case .populationFilter: return viaKnown(["Population", "Specialists", "Unemployed", "Followers of the Majority Religion", "Followers of this Religion"].contains(p) || rs.specialists[p] != nil, invariant)
        case .modName: return viaKnown(UniqueParameterChecker.isKnownModName(p), invariant)
        case .validationWarning: return viaKnown(Suppression.isValidFilter(p), invariant)
        case .civilopediaLink:
            let parts = p.split(separator: "/", omittingEmptySubsequences: false)
            return viaKnown(parts.count == 2 && !parts.contains { $0.isEmpty }, invariant)
        case .leaderTitle: return viaKnown(Translations.placeholderParameters(Translations.removeConditionals(p)) == ["leaderName"])
        case .unitTriggerTarget:
            // 5.0.10: "Every [mapUnitFilter] unit within [nonNegativeAmount] tiles", judged by its two parameters - the graver one
            guard GameState.isUnitTriggerTargetRadiusForm(p) else { return viaKnown(p == "This Unit" || p == "Target Unit") }
            let sub = Unique(p).params
            guard sub.count == 2 else { return invariant }
            return [severity(.mapUnitFilter, sub[0]), severity(.nonNegativeNumber, sub[1])].compactMap { $0 }.max()
        case .unitName: return viaKnown(rs.units[p] != nil)
        case .greatPerson: return viaKnown(greatPersonNames.contains(p))
        case .buildingName: return viaKnown(rs.buildings[p] != nil)
        case .simpleTerrain: return viaKnown(["Elevated", "Water", "Land"].contains(p) || rs.terrains[p] != nil)
        case .baseTerrain: return viaKnown(rs.terrains[p].map { $0.type == .land || $0.type == .water } ?? false)
        case .terrainFeature: return rs.terrains[p]?.type == .terrainFeature ? nil : .rulesetSpecific
        case .terrainName: return viaKnown(rs.terrains[p] != nil)
        case .regionType: return viaKnown(p == "Hybrid" || regionTypeTerrains.contains(p))
        case .promotion: return viaKnown(rs.promotions[p] != nil)
        case .era: return viaKnown(eraNames.contains(p))
        case .speed: return viaKnown(speedNames.contains(p))
        case .difficulty: return viaKnown(difficultyNames.contains(p))
        case .improvementName:
            if p == "Cancel improvement order" { return invariant }
            return viaKnown(rs.improvements[p] != nil)
        case .resource: return viaKnown(rs.resources[p] != nil)
        case .stockpiledResource: return viaKnown(rs.resources[p]?.isStockpiled == true)
        case .stockpile: return viaKnown(rs.resources[p]?.isStockpiled == true || UniqueParameterChecker.statNames.contains(p) || p == "Stored Food" || p == "Golden Age points")
        case .belief: return viaKnown(rs.beliefs[p] != nil)
        case .religionFilter: return viaKnown(isKnownReligionFilter(p))
        case .event: return viaKnown(eventNames.contains(p))
        case .technology: return viaKnown(rs.techs[p] != nil)
        case .specialist: return viaKnown(rs.specialists[p] != nil)
        case .policy: return viaKnown(policyNames.contains(p))
        case .victoryT: return viaKnown(victoryNames.contains(p))
        // UnitNameGroup.isKnownValue: a group's name or one of its tag uniques
        case .unitNameGroup: return viaKnown(rs.unitNameGroups[p] != nil || unitNameGroupTags.contains(p))
        case .combatantFilter: return forFilter(p) { self.isKnownCombatant($0) }
        case .mapUnitFilter: return forFilter(p) { self.isKnownMapUnit($0) }
        case .baseUnitFilter: return forFilter(p) { self.isKnownBaseUnit($0) }
        case .unitTypeFilter: return forFilter(p) { self.isKnownUnitType($0) }
        case .civFilter: return forFilter(p) { self.isKnownCiv($0) }
        case .nationFilter: return forFilter(p) { self.isKnownNation($0) }
        case .cityFilter:
            // 5.0.10 CityFilter: the short forms - and the "in X" ones too, for the JSONs that have them inside "in [cityFilter] cities"
            return forFilter(p) { UniqueParameterChecker.cityFilterValues.contains($0) || UniqueParameterChecker.inCityFilterValues.contains($0) }
        case .inCityFilter: return viaKnown(UniqueParameterChecker.isKnownInCity(p), .possibleFilteringUnique)
        case .buildingFilter: return forFilter(p) { self.isKnownBuilding($0) }
        case .terrainFilter: return forFilter(p) { self.isKnownTerrain($0) }
        case .tileFilter: return forFilter(p) { self.isKnownTile($0) }
        case .eraFilter: return forFilter(p) { self.isKnownEraFilter($0) }
        case .improvementFilter: return forFilter(p) { self.isKnownImprovement($0) }
        case .resourceFilter: return forFilter(p) { self.isKnownResourceFilter($0) }
        case .techFilter: return forFilter(p) { self.isKnownTech($0) }
        case .policyFilter: return forFilter(p) { self.isKnownPolicy($0) }
        }
    }

    // MARK: isKnownValue of the filters (UniqueParameterType.kt)

    /// CityFilter.staticKnownValues and, since 5.0.10, InCityFilter's (UniqueParameterType.kt), in their order
    static let cityFilterList: [String] = [
        "Your", "Coastal", "Capital", "Non-occupied", "Garrisoned", "Enemy", "Foreign", "Annexed", "Puppeted", "Resisting", "Razing", "Holy", "All", "all"]
    static let inCityFilterList: [String] = [
        "in this city", "in all cities", "in your cities", "in all coastal cities", "in capital",
        "in all non-occupied cities", "in all cities with a world wonder", "in all cities connected to capital",
        "in all cities with a garrison", "in all cities in which the majority religion is a major religion",
        "in all cities in which the majority religion is an enhanced religion", "in non-enemy foreign cities", "in enemy cities",
        "in foreign cities", "in annexed cities", "in puppeted cities", "in resisting cities",
        "in cities being razed", "in holy cities", "in City-State cities", "in cities following this religion",
        "in cities following our religion", "All", "all"]
    static let cityFilterValues: Set<String> = Set(cityFilterList)
    static let inCityFilterValues: Set<String> = Set(inCityFilterList)
    /// InCityFilter.isKnownValue: a known value, or the "in [cityFilter] cities" wrapper around known city filters
    static func isKnownInCity(_ p: String) -> Bool {
        if inCityFilterValues.contains(p) { return true }
        guard p.hasPrefix("in ["), p.hasSuffix("] cities") else { return false }
        return validityMultiFilter(String(p.dropFirst(4).dropLast(8))) { cityFilterValues.contains($0) }
    }

    private func isKnownCombatant(_ p: String) -> Bool { p == "City" || isKnownMapUnit(p) || UniqueParameterChecker.cityFilterValues.contains(p) || UniqueParameterChecker.isKnownInCity(p) }
    private func isKnownMapUnit(_ p: String) -> Bool {
        if ["Wounded", "Fortified", "Barbarians", "Barbarian", "City-State", "Embarked", "Non-City", "other"].contains(p) { return true }
        if rs.promotions[p] != nil || promotionTags.contains(p) { return true }
        return isKnownCiv(p) || isKnownBaseUnit(p)
    }
    private func isKnownBaseUnit(_ p: String) -> Bool {
        if ["Melee", "Ranged", "Civilian", "Military", "non-air", "Nuclear Weapon", "Great Person", "Religious", "relevant", "All", "all"].contains(p) { return true }
        if rs.units[p] != nil || unitUniqueTexts.contains(p) { return true }
        return isKnownUnitType(p) || isKnownTech(p)
    }
    private func isKnownUnitType(_ p: String) -> Bool { ["Land", "Water", "Air"].contains(p) || rs.unitTypes[p] != nil || unitTypeUniqueTexts.contains(p) }
    private func isKnownCiv(_ p: String) -> Bool { ["AI player", "Human player", "Open Borders", "Friendly", "Hostile", "Known"].contains(p) || isKnownNation(p) }
    private func isKnownNation(_ p: String) -> Bool { ["City-States", "City-State", "Major", "All", "all"].contains(p) || rs.nations[p] != nil || nationTags.contains(p) }
    private func isKnownBuilding(_ p: String) -> Bool {
        if ["Building", "Buildings", "Wonder", "Wonders", "National Wonder", "National", "World Wonder", "World", "International Project", "All", "all"].contains(p) { return true }
        if UniqueParameterChecker.statNames.contains(p) || rs.buildings[p] != nil || buildingTags.contains(p) { return true }
        return isKnownTech(p)
    }
    private static let terrainFilterValues: Set<String> = [
        "Terrain", "Coastal", "River", "Open terrain", "Rough terrain", "Water resource", "resource", "Foreign Land", "Foreign",
        "Friendly Land", "Friendly", "Enemy Land", "Enemy", "your", "Unowned", "Terrain Feature", "Featureless", "Fresh Water",
        "non-fresh water", "Natural Wonder", "Impassable", "Land", "Water", "Luxury resource", "Strategic resource", "Bonus resource", "All", "all"]
    private func isKnownTerrain(_ p: String) -> Bool {
        UniqueParameterChecker.terrainFilterValues.contains(p) || rs.terrains[p] != nil || rs.resources[p] != nil
            || terrainUniqueTexts.contains(p) || resourceUniqueTexts.contains(p)
    }
    private func isKnownTile(_ p: String) -> Bool {
        ["unimproved", "improved", "worked", "pillaged", "All Road", "Great Improvement"].contains(p) || isKnownImprovement(p) || isKnownTerrain(p) || isKnownCiv(p)
    }
    private func isKnownEraFilter(_ p: String) -> Bool {
        if p == "any era" || p == "Starting Era" { return true }
        return rs.eras.contains { $0.name == p || "pre-[\($0.name)]" == p || "post-[\($0.name)]" == p }
    }
    private func isKnownImprovement(_ p: String) -> Bool {
        if ["Improvement", "All Road", "Great Improvement", "Great", "All", "all"].contains(p) { return true }
        // ImprovementName.isKnownValue: getKnownValuesForAutocomplete, the improvements less "Cancel improvement order"
        if p != "Cancel improvement order" && rs.improvements[p] != nil { return true }
        return improvementTags.contains(p)
    }
    private func isKnownResourceFilter(_ p: String) -> Bool {
        ["any", "All", "all"].contains(p) || rs.resources[p] != nil || ["Luxury", "Strategic", "Bonus"].contains(p) || UniqueParameterChecker.statNames.contains(p)
    }
    private func isKnownReligionFilter(_ p: String) -> Bool {
        ["any", "major", "enhanced", "your", "foreign", "enemy"].contains(p) || rs.religionNames.contains(p) || rs.beliefs[p] != nil || beliefTags.contains(p)
    }
    private func isKnownTech(_ p: String) -> Bool {
        UniqueParameterChecker.all.contains(p) || rs.techs[p] != nil || techTags.contains(p) || isKnownEraFilter(p)
    }
    private func isKnownPolicy(_ p: String) -> Bool {
        if UniqueParameterChecker.all.contains(p) || policyNames.contains(p) { return true }
        if p.hasPrefix("[") && p.hasSuffix("] branch"), policyBranchNames.contains(String(p.dropFirst().dropLast("] branch".count))) { return true }
        return policyTags.contains(p)
    }
    /// ModName.isKnownValue (UniqueParameterType.kt:701-708): every name passes but a '-' outside the builtin rulesets
    static func isKnownModName(_ p: String) -> Bool {
        if ["Civ V - Vanilla", "Civ V - Gods & Kings"].contains(p) { return true }
        if p == "*Civ V -*" || p == "*Civ V - *" { return true }
        if p.contains("-") { return false }
        return true
    }
    /// Kotlin String.toFloatOrNull: Java's floating-point literal (an optional sign, digits with an optional fraction and
    /// exponent, an optional f/F/d/D suffix, NaN, Infinity), whitespace around it allowed
    static func kotlinFloat(_ s: String) -> Bool {
        let t = s.trimmingCharacters(in: CharacterSet(charactersIn: "\u{0}"..."\u{20}"))
        let dec = "^[+-]?(NaN|Infinity|((\\d+\\.?\\d*|\\.\\d+)([eE][+-]?\\d+)?)[fFdD]?)$"
        return t.range(of: dec, options: .regularExpression) != nil
    }

    // MARK: Countables (Countables.kt) - what a `countable` parameter may be

    enum CountableKind: String {
        case integer = "Integer", turns = "Turns", year = "Year", cities = "Cities", units = "Units", stats = "Stats"
        case statOrResourcePerTurn = "StatOrResourcePerTurn", policyBranches = "PolicyBranches", filteredCities = "FilteredCities"
        case filteredUnits = "FilteredUnits", carried = "Carried", filteredBuildings = "FilteredBuildings"
        case filteredBuildingsByCivs = "FilteredBuildingsByCivs", filteredPopulation = "FilteredPopulation"
        case filteredCitiesByCivs = "FilteredCitiesByCivs", filteredPolicies = "FilteredPolicies", filteredPoliciesByCivs = "FilteredPoliciesByCivs"
        case filteredTechnologies = "FilteredTechnologies", knownCivs = "KnownCivs", remainingCivs = "RemainingCivs"
        case workedTilesCity = "WorkedTilesCity", workedTiles = "WorkedTiles", ownedTiles = "OwnedTiles", tileFilterTiles = "TileFilterTiles"
        case tileResources = "TileResources", tileResourcesByCivs = "TileResourcesByCivs", cityStates = "CityStates"
        case eraNumber = "EraNumber", gameSpeedModifier = "GameSpeedModifier", expression = "Expression"
    }
    /// Countables.entries in order with their text (placeholders by parameter name); "" for the ones matched otherwise
    static let countables: [(CountableKind, String)] = [
        (.integer, ""), (.turns, "turns"), (.year, "year"), (.cities, "Cities"), (.units, "Units"), (.stats, ""),
        (.statOrResourcePerTurn, "[stat/resource] Per Turn"), (.policyBranches, "Completed Policy branches"),
        (.filteredCities, "[cityFilter] Cities"), (.filteredUnits, "[mapUnitFilter] Units"), (.carried, "Carried [mapUnitFilter] units"),
        (.filteredBuildings, "[buildingFilter] Buildings"), (.filteredBuildingsByCivs, "[buildingFilter] Buildings by [civFilter] Civilizations"),
        (.filteredPopulation, "[populationFilter] in [cityFilter] Cities"), (.filteredCitiesByCivs, "[cityFilter] Cities of [civFilter] Civilizations"),
        (.filteredPolicies, "Adopted [policyFilter] Policies"), (.filteredPoliciesByCivs, "Adopted [policyFilter] Policies by [civFilter] Civilizations"),
        (.filteredTechnologies, "Researched [techFilter] Technologies"), (.knownCivs, "Known [civFilter] Civilizations"),
        (.remainingCivs, "Remaining [civFilter] Civilizations"), (.workedTilesCity, "Worked [tileFilter] Tiles in this city"),
        (.workedTiles, "Worked [tileFilter] Tiles"), (.ownedTiles, "Owned [tileFilter] Tiles"), (.tileFilterTiles, "[tileFilter] Tiles"),
        (.tileResources, ""), (.tileResourcesByCivs, "[resourceFilter] resource of [civFilter] Civilizations"), (.cityStates, "City-States"),
        (.eraNumber, "Era number"), (.gameSpeedModifier, "Speed modifier for [stat]"), (.expression, ""),
    ]
    /// Countables.getMatching: the first entry that matches - a ruleset-dependent one only with a ruleset
    static func matchingCountable(_ text: String, _ checker: UniqueParameterChecker?) -> CountableKind? {
        for (kind, pattern) in countables {
            switch kind {
            case .integer: if kotlinInt(text) != nil { return kind }
            case .stats: if statNames.contains(text) { return kind }
            case .statOrResourcePerTurn:
                guard let c = checker, text.hasPrefix("["), text.hasSuffix("] Per Turn"),
                      let p = Translations.placeholderParameters(Translations.removeConditionals(text)).first else { continue }
                if statNames.contains(p) || c.rs.resources[p] != nil { return kind }
            case .tileResources: if let c = checker, c.rs.resources[text] != nil { return kind }
            case .expression: if let c = checker, CountableExpression.matches(text, c) { return kind }
            default:
                if !pattern.contains("[") { if text == pattern { return kind } }
                // String.equalsPlaceholderText: the first characters first, then the placeholder texts
                else if let f = text.first, f == pattern.first, uncivPlaceholderText(text) == uncivPlaceholderText(pattern) { return kind }
            }
        }
        return nil
    }
    /// String.getPlaceholderText (Translations.kt:496-503)
    static func uncivPlaceholderText(_ s: String) -> String {
        var r = Translations.removeConditionals(s)
        for p in Translations.placeholderParameters(r) {
            if let range = r.range(of: "[\(p)]") { r.replaceSubrange(range, with: "[]") }
        }
        return r
    }
    /// Countables.getErrorSeverity (Countables.kt:572-577)
    func countableSeverity(_ text: String) -> UniqueParamSeverity? {
        guard let kind = UniqueParameterChecker.matchingCountable(text, self) else { return .rulesetSpecific }
        let params = Translations.placeholderParameters(Translations.removeConditionals(text))
        func first(_ t: UniqueParamType) -> UniqueParamSeverity? { severity(t, params.first ?? "") }
        switch kind {
        case .statOrResourcePerTurn:
            guard let p = params.first else { return .rulesetInvariant }
            return UniqueParameterChecker.statNames.contains(p) ? severity(.statName, p) : severity(.resource, p)
        case .filteredCities: return first(.cityFilter)
        case .filteredUnits, .carried: return first(.mapUnitFilter)
        case .filteredBuildings: return first(.buildingFilter)
        case .filteredBuildingsByCivs: return severity(.buildingFilter, params[0]) ?? severity(.civFilter, params[1])
        case .filteredPopulation: return severity(.populationFilter, params[0]) ?? severity(.cityFilter, params[1])
        case .filteredCitiesByCivs: return severity(.cityFilter, params[0]) ?? severity(.civFilter, params[1])
        case .filteredPolicies: return first(.policyFilter)
        case .filteredPoliciesByCivs: return severity(.policyFilter, params[0]) ?? severity(.civFilter, params[1])
        case .filteredTechnologies: return first(.techFilter)
        case .knownCivs, .remainingCivs: return first(.civFilter)
        case .workedTilesCity, .workedTiles, .ownedTiles, .tileFilterTiles: return first(.tileFilter)
        case .tileResourcesByCivs: return severity(.resourceFilter, params[0]) ?? severity(.civFilter, params[1])
        case .gameSpeedModifier: return UniqueParameterChecker.statNames.contains(params.first ?? "") ? nil : .rulesetInvariant
        // Expressions.getErrorSeverity, reached only by an expression that parsed with no countable error
        case .expression: if case .failure = ExpressionCheck.check(text) { return .rulesetInvariant }; return nil
        default: return nil
        }
    }
    /// Countables entries carrying @Deprecated (Countables.kt:423-424): its message and ReplaceWith expression; all ERROR level
    static let deprecatedCountables: [CountableKind: (message: String, replaceWith: String)] = [
        .cityStates: ("because it was never actually supported", "Remaining [City-State] Civilizations")
    ]
}

/// Unciv Suppression (Suppression.kt): the mod-controlled suppression of the checker's warnings
enum Suppression {
    static let minimumSelectivity = 12
    static let deprecationWarningPattern = "unique \"~\" is deprecated as of ~, replace with"
    static let untypedWarningPattern = "unique \"~\" not found in Unciv's unique types, and is not used as a filtering unique"
    /// Suppression.isValidFilter
    static func isValidFilter(_ p: String) -> Bool {
        if p.contains("{") || p.contains("<") { return false }
        if hasCommonSubstringLength(p, deprecationWarningPattern, minimumSelectivity) { return false }
        if hasCommonSubstringLength(p, untypedWarningPattern, minimumSelectivity) { return false }
        if p.hasPrefix("*") != p.hasSuffix("*") { return false }
        if p.count < minimumSelectivity + 2 { return false }
        return true
    }
    /// Suppression.matchesFilter
    static func matches(_ text: String, _ filter: String) -> Bool {
        if text == filter { return true }
        guard filter.hasSuffix("*") && filter.hasPrefix("*") else { return false }
        let inner = filter.count >= 2 ? String(filter.dropFirst().dropLast()) : filter
        return text.range(of: inner, options: .caseInsensitive) != nil || inner.isEmpty
    }
    /// Suppression.hasCommonSubstringLength (Suppression.kt:113-125), brute force as Unciv's: every start in x and in y
    /// below `length - minCommonLength` (the last possible start left out, as `0 until length - min` does), a common
    /// prefix compared ignoring case (commonPrefixWith(ignoreCase = true)) over UTF-16 units
    static func hasCommonSubstringLength(_ x: String, _ y: String, _ minCommonLength: Int) -> Bool {
        let a = Array(x.utf16), b = Array(y.utf16)
        func same(_ c: UInt16, _ d: UInt16) -> Bool {
            if c == d { return true }
            let s1 = String(utf16CodeUnits: [c], count: 1), s2 = String(utf16CodeUnits: [d], count: 1)
            return s1.uppercased() == s2.uppercased() || s1.lowercased() == s2.lowercased()
        }
        guard a.count - minCommonLength > 0, b.count - minCommonLength > 0 else { return false }
        for i in 0..<(a.count - minCommonLength) {
            for j in 0..<(b.count - minCommonLength) {
                var n = 0
                while i + n < a.count && j + n < b.count && same(a[i + n], b[j + n]) { n += 1; if n >= minCommonLength { return true } }
            }
        }
        return false
    }
}

extension CountableExpression {
    /// The `[countable]` terms of an expression tree, left to right (Node.getErrors' order)
    static func countableTexts(_ node: Node) -> [String] {
        switch node {
        case .constant: return []
        case .countable(let t): return [t]
        case .unary(_, let n): return countableTexts(n)
        case .binary(_, let l, let r): return countableTexts(l) + countableTexts(r)
        case .function(_, let args): return args.flatMap(countableTexts)
        }
    }
    /// Expressions.matches (Expressions.kt:27-31): the text parses and every countable in it is one the ruleset knows
    /// (Node.Countable.getErrors: Countables.getMatching)
    static func matches(_ text: String, _ checker: UniqueParameterChecker) -> Bool {
        guard case .success(let terms) = ExpressionCheck.check(text) else { return false }
        return terms.allSatisfy { UniqueParameterChecker.matchingCountable($0, checker) != nil }
    }
}

/// The mod checker's reading of an expression parameter: Unciv's Tokenizer and Parser (expressions/Tokenizer.kt,
/// Parser.kt) with their ParsingError messages and positions (UTF-16 offsets, the token's own: an identifier's or a
/// number's first character, a `[countable]`'s closing brace), the tokens pulled lazily by the parser as Kotlin's sequence
/// does - a tokenizer error surfaces only when the parser asks for that token. Success gives the countable terms in order.
enum ExpressionCheck {
    struct ParsingError: Error { let message: String; let position: Int }
    enum Token: Equatable {
        case comma, number(Double), unary(String), binary(String), unaryOrBinary, function(String), namedConstant(String)
        case openParen, closeParen, countable(String), start, end
        var description: String {
            switch self {
            case .comma: return ","
            case .number(let v): return ExpressionCheck.kotlinDouble(v)
            case .unary(let s), .binary(let s), .function(let s), .namedConstant(let s): return s
            case .unaryOrBinary: return "-"
            case .openParen: return "("
            case .closeParen: return ")"
            case .countable(let t): return "[Countable: \(t)]"
            case .start: return "start of expression"
            case .end: return "end of expression"
            }
        }
        var canBeUnary: Bool { if case .unary = self { return true }; return self == .unaryOrBinary }
        var canBeBinary: Bool { if case .binary = self { return true }; return self == .unaryOrBinary }
        /// Operator.BinaryOperators: precedence and associativity ("-" as Subtraction)
        var binaryPrecedence: (Int, Bool)? {
            switch self {
            case .unaryOrBinary: return (2, true)
            case .binary(let s):
                switch s { case "+": return (2, true); case "*", "/", "%": return (3, true); case "^": return (4, false); default: return nil }
            default: return nil
            }
        }
    }
    /// Operator.of: the symbol table (UnaryOrBinary "-" overwriting the unary and binary minus)
    static func op(_ s: String) -> Token? {
        switch s {
        case "-": return .unaryOrBinary
        case "√", "abs", "sqrt", "floor", "ceil": return .unary(s)
        case "+", "*", "/", "%", "^": return .binary(s)
        case "max", "min": return .function(s)
        case "pi", "π", "e": return .namedConstant(s)
        case "(": return .openParen
        case ")": return .closeParen
        default: return nil
        }
    }
    /// Kotlin Double.toString (Java's): "2.0", "0.5", and the computerized scientific form outside [1e-3, 1e7)
    static func kotlinDouble(_ v: Double) -> String {
        if v.isNaN { return "NaN" }
        if v.isInfinite { return v < 0 ? "-Infinity" : "Infinity" }
        let a = abs(v)
        if a == 0 || (a >= 1e-3 && a < 1e7) {
            var s = "\(v)"
            if !s.contains(".") && !s.contains("e") { s += ".0" }
            return s
        }
        let exp = Int(floor(log10(a)))
        var mant = "\(v / pow(10, Double(exp)))"
        if !mant.contains(".") { mant += ".0" }
        return mant + "E" + String(exp)
    }

    /// Tokenizer.tokenize + toToken, up to the first error: the tokens with their positions, then the error if any
    static func tokenize(_ text: String) -> (tokens: [(Int, Token)], error: ParsingError?) {
        let u = Array(text.utf16)
        var out: [(Int, Token)] = []
        func scalar(_ c: UInt16) -> Unicode.Scalar? { Unicode.Scalar(c) }
        func isNumberLiteral(_ c: UInt16) -> Bool { c == 46 || (48...57).contains(c) }
        func isLetter(_ c: UInt16) -> Bool { scalar(c).map { CharacterSet.letters.contains($0) } ?? false }
        func isLetterOrDigit(_ c: UInt16) -> Bool { scalar(c).map { CharacterSet.letters.contains($0) || CharacterSet.decimalDigits.contains($0) } ?? false }
        func isWhitespace(_ c: UInt16) -> Bool { scalar(c).map { $0.properties.isWhitespace } ?? false }
        func sub(_ a: Int, _ b: Int) -> String { String(utf16CodeUnits: Array(u[a..<b]), count: b - a) }
        /// toToken
        func token(_ pos: Int, _ t: String) -> ParsingError? {
            if t.isEmpty { return ParsingError(message: "Empty expression", position: 0) }
            if let f = t.utf16.first, isNumberLiteral(f) { out.append((pos, .number(Double(t) ?? 0))); return nil }
            if t == "," { out.append((pos, .comma)); return nil }
            if let o = op(t) { out.append((pos, o)); return nil }
            guard t.hasPrefix("["), t.hasSuffix("]") else { return ParsingError(message: "Unknown identifier: \"\(t)\"", position: pos) }
            out.append((pos, .countable(String(t.dropFirst().dropLast()))))
            return nil
        }
        var firstIdentifier = -1, firstNumber = -1, openingBrace = -1, nesting = 0
        for (pos, c) in u.enumerated() {
            if firstIdentifier >= 0 {
                if c == 95 || isLetterOrDigit(c) { continue }
                if let e = token(firstIdentifier, sub(firstIdentifier, pos)) { return (out, e) }
                firstIdentifier = -1
            } else if firstNumber >= 0 {
                if isNumberLiteral(c) { continue }
                let t = sub(firstNumber, pos)
                if Double(t) == nil || t == "." { return (out, ParsingError(message: "Invalid constant: \(t)", position: firstNumber)) }
                if let e = token(firstNumber, t) { return (out, e) }
                firstNumber = -1
            }
            if isWhitespace(c) { continue }
            if openingBrace >= 0 {
                if c == 91 { nesting += 1 } else if c == 93 { nesting -= 1 }
                if nesting == 0 {
                    if pos - openingBrace <= 1 { return (out, ParsingError(message: "Empty square braces", position: pos)) }
                    if let e = token(pos, sub(openingBrace, pos + 1)) { return (out, e) }
                    openingBrace = -1
                }
            } else if isLetter(c) {
                firstIdentifier = pos
            } else if isNumberLiteral(c) {
                firstNumber = pos
            } else if c == 91 {
                openingBrace = pos; nesting += 1
            } else if c == 93 {
                return (out, ParsingError(message: "Unmatched square braces", position: pos))
            } else if let e = token(pos, sub(pos, pos + 1)) { return (out, e) }
        }
        if firstIdentifier >= 0, let e = token(firstIdentifier, sub(firstIdentifier, u.count)) { return (out, e) }
        if firstNumber >= 0 {
            let t = sub(firstNumber, u.count)
            if Double(t) == nil || t == "." { return (out, ParsingError(message: "Invalid constant: \(t)", position: firstNumber)) }
            if let e = token(firstNumber, t) { return (out, e) }
        }
        if nesting > 0 { return (out, ParsingError(message: "Unmatched square braces", position: u.count)) }
        return (out, nil)
    }

    /// Parser.StateEngine (Parser.kt:66-206) as a check: the first ParsingError, or the countable terms in order
    static func check(_ text: String) -> Result<[String], ParsingError> {
        let (tokens, tokenError) = tokenize(text)
        var engine = StateEngine(tokens: tokens, tokenError: tokenError)
        do {
            try engine.expression(0)
            try engine.expect(.end)
            return .success(engine.countables)
        } catch let e as ParsingError { return .failure(e) } catch { return .failure(ParsingError(message: "\(error)", position: 0)) }
    }
    private struct StateEngine {
        let tokens: [(Int, Token)]
        let tokenError: ParsingError?
        var index = -1, current = Token.start, position = 0, open = 0
        var countables: [String] = []
        init(tokens: [(Int, Token)], tokenError: ParsingError?) { self.tokens = tokens; self.tokenError = tokenError }
        mutating func next() throws {
            if current == .openParen { open += 1 }
            else if current == .closeParen {
                if open == 0 { throw ParsingError(message: "Unmatched closing parenthesis", position: position) }
                open -= 1
            }
            index += 1
            if index < tokens.count { (position, current) = tokens[index] }
            else if let tokenError { throw tokenError }
            else { current = .end }
        }
        func expect(_ t: Token) throws {
            if current == t { return }
            if t == .closeParen && current == .end { throw ParsingError(message: "Unmatched opening parenthesis", position: position) }
            if t == .end && current == .closeParen { throw ParsingError(message: "Unmatched closing parenthesis", position: position) }
            throw ParsingError(message: "Unexpected token: \(current.description) instead of \(t.description)", position: position)
        }
        mutating func fetchOperand() throws {
            if current == .start { try next() }
            if current.canBeUnary { try next(); try fetchOperand(); return }
            if case .function(let name) = current {
                let functionPosition = position
                try next(); try expect(.openParen); try next()
                var count = 1
                try expression(0)
                while current == .comma { try next(); try expression(0); count += 1 }
                try expect(.closeParen); try next()
                if count < 2 { throw ParsingError(message: "Function \(name) at position \(functionPosition) should get 2 arguments and up arguments, got \(count)", position: functionPosition) }
                return
            }
            if current == .openParen { try next(); try expression(0); try expect(.closeParen); try next(); return }
            switch current {
            case .number, .namedConstant: try next(); return
            case .countable(let t): countables.append(t); try next(); return
            default: throw ParsingError(message: "Missing operand", position: position)
            }
        }
        mutating func expression(_ minPrecedence: Int) throws {
            try fetchOperand()
            while current.canBeBinary, let (precedence, left) = current.binaryPrecedence {
                if precedence < minPrecedence { break }
                try next()
                try expression(left ? precedence + 1 : precedence)
            }
        }
    }
}
