// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation

/// Mirror of Unciv 5.0.7 `models/InternationalProject.kt`: a building of type "International Project" is built once per
/// game, every civilization's cities contributing to the same total. The shipped rulesets have none; mods may.
struct InternationalProject: Codable {
    var name: String
    var contributions: [Int: Int] = [:]   // civ id -> production
    var isClaimed = false                 // ensures only one city sends out the "completed" message
    var totalContributions: Int { contributions.values.reduce(0, +) }
}

extension GameState {
    /// Unciv GameInfo.getInternationalProject. Unciv makes an entry for each such building as a game loads
    /// (initializeInternationalProjects); an untouched one is the same as none here.
    func internationalProject(_ name: String?) -> InternationalProject? {
        guard let name else { return nil }
        if let p = internationalProjects[name] { return p }
        return rs.buildings[name]?.isInternationalProject == true ? InternationalProject(name: name) : nil
    }

    /// Unciv InternationalProject.getCost: the building's cost times the major civilizations of the game (dead ones too), in Float
    func internationalProjectCost(_ name: String) -> Int {
        guard let b = rs.buildings[name] else { return 0 }
        var cost = Float(rs.cost(of: b)) * Float(civs.filter { $0.isMajor }.count)
        cost *= Float(speed.productionCostModifier)
        return Int(cost)
    }

    func internationalProjectIsConstructed(_ p: InternationalProject) -> Bool { p.isClaimed || p.totalContributions >= internationalProjectCost(p.name) }

    /// The constructed projects' uniques (`internationalProjects.values.filter { it.isConstructed() }`), for every civilization
    func internationalProjectUniques() -> [Unique] {
        guard !internationalProjects.isEmpty else { return [] }
        return javaHashMapOrder(internationalProjects.keys.sorted()).flatMap { name -> [Unique] in
            guard let p = internationalProjects[name], internationalProjectIsConstructed(p) else { return [] }
            return (rs.buildings[name]?.uniqueObjects ?? []).from(.internationalProject, name)
        }
    }

    /// Unciv CityConstructions.addProductionPoints for a project: the points go to the civ's contribution, not to the city.
    /// False when [p] is no international project.
    func contributeToInternationalProject(_ p: Production, _ amount: Int, civId: Int) -> Bool {
        guard case .building(let name) = p, var project = internationalProject(name) else { return false }
        let was = internationalProjectIsConstructed(project)
        project.contributions[civId, default: 0] += amount
        internationalProjects[name] = project
        if !was && internationalProjectIsConstructed(project) { civUniquesCache.removeAll() }   // its uniques hold from now on
        return true
    }

    /// Unciv InternationalProject.completeConstruction
    func completeInternationalProject(_ name: String) {
        guard var project = internationalProject(name), let building = rs.buildings[name], internationalProjectIsConstructed(project), !project.isClaimed else { return }
        project.isClaimed = true
        internationalProjects[name] = project
        civUniquesCache.removeAll()
        let entry = Production.building(name)
        for civ in civs {
            for city in cities(of: civ.id) {
                while let ci = cityIndex(city.id), let k = combinedQueue(cities[ci]).firstIndex(of: entry) {   // removeAllByName
                    removeFromCombinedQueue(cityId: city.id, index: k, automatic: false)
                }
                validateConstructionQueue(cityId: city.id)
            }
        }
        let pedia = NotificationAction.civilopedia("Wonder/\(name)")   // Building.makeLink
        let uniques = building.uniqueObjects.from(.internationalProject, name)
        for civ in civs {
            let ctx = UniqueContext(civId: civ.id)
            // Any one-time uniques (a free social policy, golden age points): conditionals are judged as each is reached
            for u in uniques where !hasTriggerConditional(u) && conditionalsHold(u, ctx) {
                triggerUniques(multiplied([u], ctx), civId: civ.id, cityId: nil, unitId: nil, triggerText: "due to constructing [\(name)]")
            }
            notify(civ.id, "The International Project [\(name)] has been completed", category: .General, icons: ["StatIcons/Production", "BuildingIcons/" + name], actions: [pedia])
        }
    }

    /// Unciv InternationalProject.isInternationalProjectAvailable: whether the overview lists it for [civId]
    func internationalProjectIsAvailable(_ name: String, civId: Int) -> Bool {
        guard let building = rs.buildings[name], let project = internationalProject(name), let civ = civ(civId) else { return false }
        if internationalProjectIsConstructed(project) { return true }
        if isUnavailableBySettings(building: building) { return false }
        if requiredTechs(requiredTech: building.requiredTech, uniques: building.uniqueObjects).contains(where: { !civ.hasTech($0) }) { return false }
        let ctx = UniqueContext(civId: civId)
        for u in building.uniqueObjects {
            if u.pattern == "Unavailable", conditionalsHold(u, ctx) { return false }
            if u.pattern == "Only available" || u.pattern == "Can only be built", !u.conditionals.allSatisfy({ conditionalHolds($0, ctx, unique: u) }) { return false }
        }
        if let to = building.uniqueTo, !civMatches(civ, to, viewer: civId) { return false }
        return !rs.buildings.values.contains { $0.replaces == name && $0.uniqueTo.map { civMatches(civ, $0, viewer: civId) } == true }
    }
}
