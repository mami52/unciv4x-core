// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
/// Mirror of Unciv `logic/city/CityConstructions.kt`: what a city can build, what it costs and how long it takes.
extension GameState {
    /// Unciv Building.getProductionCost / BaseUnitCost.getProductionCost(civInfo, city), in Float as there:
    /// the cost, the per-city and per-built increases, the percentage changes, the city-state / human / AI
    /// modifier, the speed, then `toInt()` (truncated). Conditionals are read in `city?.state ?: civInfo.state`.
    func productionCost(_ p: Production, for civId: Int, city: City? = nil) -> Int {
        let owner = civ(civId)
        let isHuman = owner?.isPlayer ?? true
        let isCityState = owner?.isCityState ?? false
        let stateForConditionals = city.map { UniqueContext(civId: civId, city: $0) } ?? UniqueContext(civId: civId)
        let citiesSize = cities(of: civId).count
        func built(_ name: String) -> Int { owner?.builtItemsWithIncreasingCost[name] ?? 0 }
        switch p {
        case .unit(let n):
            let uniques = rs.units[n]?.rulesetUniqueObjects ?? []
            var productionCost = Float(rs.units[n]?.cost ?? 40)
            for u in uniques where u.pattern == "Cost increases by [] per owned city" && conditionalsHold(u, stateForConditionals) { productionCost += Float(citiesSize * u.int(0)) }
            for u in uniques where u.pattern == "Cost increases by [] when built" && conditionalsHold(u, stateForConditionals) { productionCost += Float(built(n) * u.int(0)) }
            for u in uniques where u.pattern == "[]% production cost" && conditionalsHold(u, stateForConditionals) { productionCost *= Float(Stats.toPercent(u.double(0))) }
            productionCost *= isCityState ? 1.5 : isHuman ? Float(difficulty(for: civId).unitCostModifier) : Float(difficulty.aiUnitCostModifier)
            productionCost *= Float(speed.productionCostModifier)
            return Int(productionCost)
        case .building(let n):
            guard let b = rs.buildings[n] else { return 40 }
            if b.isInternationalProject { return internationalProjectCost(n) }   // Unciv 5.0.7: the project's own cost, no modifiers
            var productionCost = Float(rs.cost(of: b))
            for u in b.uniqueObjects where u.pattern == "Cost increases by [] when built" && conditionalsHold(u, stateForConditionals) { productionCost += Float(built(n) * u.int(0)) }
            for u in b.uniqueObjects where u.pattern == "Cost increases by [] per owned city" && conditionalsHold(u, stateForConditionals) { productionCost += Float(citiesSize * u.int(0)) }
            for u in b.uniqueObjects where u.pattern == "[]% production cost" && conditionalsHold(u, stateForConditionals) { productionCost *= Float(Stats.toPercent(u.double(0))) }
            if isCityState {
                productionCost *= 1.5
            } else if isHuman {
                if !b.isWonder { productionCost *= Float(difficulty(for: civId).buildingCostModifier) }
            } else {
                // `civInfo.gameInfo.getDifficulty()`: an AI pays the game difficulty's AI modifiers
                productionCost *= Float(b.isWonder ? difficulty.aiWonderCostModifier : difficulty.aiBuildingCostModifier)
            }
            productionCost *= Float(speed.productionCostModifier)
            return Int(productionCost)
        }
    }

    func turnsToComplete(_ city: City) -> Int? {
        // Unciv CityConstructions.turnsToConstruction
        guard let p = city.currentProduction else { return nil }
        let workLeft = Double(productionCost(p, for: city.civId)) - Double(workDone(p, in: city))
        if workLeft <= 0 { return 0 }
        if workLeft <= Double(city.productionOverflow) { return 1 }
        let production = currentCityStats(city.id).total.production.rounded()
        guard production > 0 else { return nil }
        return Int(((workLeft - Double(city.productionOverflow)) / production).rounded(.up))
    }

    /// Unciv CityConstructions.workDone: the production banked against a construction that is not the current one.
    func workDone(_ p: Production, in city: City) -> Int {
        if let project = internationalProject(p.name), !p.isUnit { return project.totalContributions }   // Unciv 5.0.7: contributed to by all cities
        return city.currentProduction == p ? Int(city.productionStored) : (city.inProgressConstructions[p.name] ?? 0)
    }

    /// Unciv CityConstructions.turnsToConstruction: remaining work with stored progress counted, overflow first, then the city's
    /// production as if this were its current construction
    func turnsToConstruction(_ p: Production, in city: City, useStored: Bool = true) -> Int? {
        let umT = UIMeasure.start(); defer { UIMeasure.stop("turnsToConstruction", umT) }
        let done = !useStored ? 0 : Double(workDone(p, in: city))
        let workLeft = Double(productionCost(p, for: city.civId)) - done
        if workLeft <= 0 { return 0 }
        if workLeft <= Double(city.productionOverflow) { return 1 }
        // Unciv CityConstructions.productionForConstruction: if the construction asked about IS the city's
        // current one, the answer is the STORED `currentCityStats` and nothing is computed. Otherwise a fresh
        // CityStats takes the city's `statsFromTiles` as-is and runs with `updateTileStats = false` - the
        // tiles are never walked a second time. Ours recomputed everything on both paths, and this number is
        // what the construction automation ranks candidates by.
        let production: Double
        if city.currentProduction == p {
            production = (storedCityStats[city.id]?.total.production ?? 0).rounded()
        } else {
            production = computeStats(for: city, currentConstruction: .some(p),
                                      seededTileStats: storedCityStats[city.id]?.tileYields ?? Stats()).total.production.rounded()
        }
        guard production > 0 else { return nil }
        return Int(((workLeft - Double(city.productionOverflow)) / production).rounded(.up))
    }

    // MARK: what a city can build

    // (The availability shortcuts that stood here - wonderBuiltAnywhere, wonderInProgressElsewhere, availabilityHolds -
    // were an unused approximation of Building/BaseUnit.getRejectionReasons; those live in models/ruleset/IConstruction.swift.)

    /// Stats a civ may turn spare production into (Currency → Gold, Scientific Theory → Science).
    /// Unciv PerpetualConstruction.StatConversion.isBuildable, for every stat at once: the civ has "Enables conversion of
    /// city production to [stat]" with its conditionals holding (in the city's state when one is given), and Faith
    /// only when religion is enabled.
    func productionConversions(for civId: Int, city: City? = nil) -> [String] {
        var out: [String] = []
        let ctx = UniqueContext(civId: civId, city: city)
        for u in civUniques(civId) where u.pattern == "Enables conversion of city production to []" && conditionalsHold(u, ctx) {
            if u.param(0) == "Faith" && !religionEnabled { continue }
            if !out.contains(u.param(0)) { out.append(u.param(0)) }
        }
        return out
    }

    /// Unciv BaseUnit.isBuildable == getRejectionReasons().none(). No rejection reason reads City.disabledConstructions:
    /// a disabled construction is still buildable, only ConstructionAutomation leaves it out for a human.
    func buildableUnits(for city: City) -> [UnitDef] {
        guard let civ = civ(city.civId) else { return [] }
        return rs.availableUnitDefs(for: civ.nation).filter { u in unitRejections(u, city: city).isEmpty }
    }

    /// Unciv Building.isBuildable == getRejectionReasons().none()
    func buildableBuildings(for city: City) -> [BuildingDef] {
        guard let civ = civ(city.civId) else { return [] }
        return rs.availableBuildingDefs(for: civ.nation).filter { b in buildingRejections(b, city: city).isEmpty }
    }

    // MARK: faith purchases (and the other stats)

    /// The units this city could buy with `stat`: Unciv's `isPurchasable(cityConstructions) && canBePurchasedWithStat(city, stat)`
    /// (what ReligionAutomation asks of a missionary, an inquisitor or a great person), with a price. Ruleset order.
    func statPurchasableUnits(for city: City, stat: String = "Faith") -> [UnitDef] {
        let ctx = UniqueContext(civId: city.civId, city: city)
        let mayBuy = ["May buy [] units for [] [] [] at an increasing price ([])", "May buy [] units with [] for [] times their normal Production cost",
                      "May buy [] units with [] []", "May buy [] units for [] [] []"].flatMap { cityMatchingUniques(city, $0) }
        return rs.unitOrder.compactMap { rs.units[$0] }.filter { u in
            // a cheap necessary condition first: some unique has to name this stat for this unit
            let named = stat == "Gold"
                || u.rulesetUniqueObjects.contains { ($0.pattern == "Can be purchased with [] []" && $0.param(0) == stat) || ($0.pattern == "Can be purchased for [] [] []" && $0.param(1) == stat) }
                || mayBuy.contains { ($0.pattern == "May buy [] units for [] [] [] at an increasing price ([])" || $0.pattern == "May buy [] units for [] [] []" ? $0.param(2) : $0.param(1)) == stat && baseUnitMatchesFilter(u, $0.param(0), ctx) }
            guard named else { return false }
            let p = Production.unit(u.name)
            return canBePurchasedWithStat(p, city: city, stat: stat) && isPurchasable(p, city: city) && getStatBuyCost(p, city: city, stat: stat) != nil
        }
    }

    /// Unciv BaseUnitCost.getStatBuyCost(city, stat). Without a city, the civ's first city stands in.
    func statBuyCost(_ unit: UnitDef, for civId: Int, in city: City? = nil, stat: String = "Faith") -> Int {
        guard let city = city ?? cities(of: civId).first else { return 0 }
        return getStatBuyCost(.unit(unit.name), city: city, stat: stat) ?? 0
    }

    /// Unciv Religion.buildingsPurchasableByBeliefs of the city's majority religion: over getAllBeliefsOrdered (pantheon,
    /// founder, follower, enhancer), each belief's "May buy [] buildings with [] []", then "... for [] [] []", then the
    /// increasing-price form - mapped to our equivalent building, kept when `isPurchasable` and it has a price. This is
    /// the list ReligionAutomation.tryBuyAnyReligiousBuilding picks the cheapest from.
    /// `lazyReligionList`: ReligionAutomation reads `Religion.buildingsPurchasableByBeliefs`, which is `by lazy` - the
    /// names are fixed at the first read after the game was loaded or after the last human Next Turn (per religion:
    /// WorldScreen.nextTurn clones GameInfo, which makes new Religion objects), so a follower belief added by enhancing
    /// is missing from it until then. Other callers get the live list.
    func beliefPurchasableBuildings(for city: City, stat: String = "Faith", lazyReligionList: Bool = false) -> [(BuildingDef, Int)] {
        guard let r = majorityReligion(of: city), let owner = religionOwner(r) else { return [] }
        let names: [String]
        if lazyReligionList, let cached = religionBuildingsPurchasableCache[r] { names = cached }
        else {
            names = unlockedBuildingsPurchasable(owner)
            if lazyReligionList { religionBuildingsPurchasableCache[r] = names }
        }
        var out: [(BuildingDef, Int)] = []
        for name in names where rs.buildings[name] != nil {
            guard let def = rs.buildings[equivalentBuilding(city.civId, name)], !out.contains(where: { $0.0.name == def.name }) else { continue }
            let p = Production.building(def.name)
            guard isPurchasable(p, city: city), let cost = getStatBuyCost(p, city: city, stat: stat) else { continue }
            out.append((def, cost))
        }
        return out
    }

    /// Unciv Religion.unlockedBuildingsPurchasable: over getAllBeliefsOrdered, each belief's building-buying uniques'
    /// building names (the ruleset's buildings only)
    private func unlockedBuildingsPurchasable(_ owner: Civilization) -> [String] {
        // Unciv Religion keeps two HashSet<String>s - followerBeliefs (Pantheon, Follower) and founderBeliefs (Founder,
        // Enhancer) - and getAllBeliefsOrdered walks each in Java bucket order: Pantheon of followerBeliefs, Founder of
        // founderBeliefs, Follower of followerBeliefs, Enhancer of founderBeliefs. Ours kept the order they were
        // chosen, so a religion that took Pagodas before Mosques listed the Pagoda first and, the prices tied,
        // tryBuyAnyReligiousBuilding's minBy bought it where Unciv buys the Mosque.
        var followerAdded: [String] = owner.pantheonBelief.map { [$0] } ?? [], founderAdded: [String] = []   // insertion order, a set
        for b in owner.religionBeliefs {
            switch rs.beliefs[b]?.type {
            case "Pantheon", "Follower": if !followerAdded.contains(b) { followerAdded.append(b) }
            case "Founder", "Enhancer": if !founderAdded.contains(b) { founderAdded.append(b) }
            default: break
            }
        }
        let followerBeliefs = javaHashMapOrder(followerAdded), founderBeliefs = javaHashMapOrder(founderAdded)
        let beliefs = followerBeliefs.filter { rs.beliefs[$0]?.type == "Pantheon" } + founderBeliefs.filter { rs.beliefs[$0]?.type == "Founder" }
            + followerBeliefs.filter { rs.beliefs[$0]?.type == "Follower" } + founderBeliefs.filter { rs.beliefs[$0]?.type == "Enhancer" }
        var names: [String] = []
        for b in beliefs {
            let uniques = rs.beliefs[b]?.uniqueObjects ?? []
            for pattern in ["May buy [] buildings with [] []", "May buy [] buildings for [] [] []", "May buy [] buildings for [] [] [] at an increasing price ([])"] {
                names += uniques.filter { $0.pattern == pattern }.map { $0.param(0) }
            }
        }
        return names.filter { rs.buildings[$0] != nil }
    }

    /// The buildings this city could buy with `stat`: the belief ones first (above), then any other building that
    /// `canBePurchasedWithStat(city, stat)` and `isPurchasable`, in ruleset order.
    func statPurchasableBuildings(for city: City, stat: String = "Faith") -> [(BuildingDef, Int)] {
        var out = beliefPurchasableBuildings(for: city, stat: stat)
        for def in rs.buildingOrder.compactMap({ rs.buildings[$0] }) where !out.contains(where: { $0.0.name == def.name }) {
            let p = Production.building(def.name)
            guard canBePurchasedWithStat(p, city: city, stat: stat), isPurchasable(p, city: city), let cost = getStatBuyCost(p, city: city, stat: stat) else { continue }
            out.append((def, cost))
        }
        return out
    }

    /// Unciv isConstructionPurchaseAllowed: puppets may buy with the unique, a city in resistance may not buy at all.
    func faithPurchaseAllowed(_ city: City) -> Bool {
        if city.resistanceTurns > 0 { return false }
        return !city.isPuppet || cityUniques(city).contains { $0.pattern == "May buy items in puppet cities" }
    }

    func faithPurchasableUnits(for city: City) -> [UnitDef] { statPurchasableUnits(for: city) }

    /// Unciv ReligionAutomation.tryBuyAnyReligiousBuilding's candidates: the majority religion's belief buildings only
    func faithPurchasableBuildings(for city: City, lazyReligionList: Bool = false) -> [(BuildingDef, Int)] { beliefPurchasableBuildings(for: city, lazyReligionList: lazyReligionList) }

    func faithCost(_ unit: UnitDef, for civId: Int, in city: City? = nil) -> Int { statBuyCost(unit, for: civId, in: city) }

    /// The reserve a stat purchase is paid from: Food is the city's own store, the rest the empire's.
    func statPurchaseReserve(_ stat: String, in city: City) -> Double {
        guard let c = civ(city.civId) else { return 0 }
        switch stat {
        case "Faith": return c.faithStored
        case "Culture": return c.cultureStored
        case "Science": return Double(scienceReserve(c))
        case "Food": return city.foodStored
        default: return 0
        }
    }

    /// Take the price out of that reserve.
    private func spendStat(_ stat: String, _ amount: Double, cityIndex ci: Int) {
        guard let civIdx = civIndex(cities[ci].civId) else { return }
        switch stat {
        case "Faith": civs[civIdx].faithStored -= amount
        case "Culture": civs[civIdx].cultureStored -= amount
        case "Science": addScience(civId: cities[ci].civId, -Int(amount))
        case "Food": cities[ci].foodStored -= amount
        default: break
        }
    }

    @discardableResult
    func buyWithFaith(cityId: Int, unit: String? = nil, building: String? = nil, automated: Bool = false) -> Bool {
        buyWithStat(cityId: cityId, unit: unit, building: building, stat: "Faith", automated: automated)
    }

    /// Unciv CityConstructions.purchaseConstruction with another stat (faith, ...): the same order as the gold
    /// purchase - construct (no "has been built" notification, no saved promotions), pay, count the increasing
    /// price, take the stockpiled resources if nothing was put in yet, then validateConstructionQueue (ending in
    /// chooseNextConstruction) and choose again if the city is left idle. The automation buys with position -1.
    /// `automated`: ReligionAutomation calls purchaseConstruction directly after its own filters (isPurchasable,
    /// canBePurchasedWithStat, cost <= stored faith) - without isConstructionPurchaseAllowed's puppet, resistance
    /// and canPlaceNewUnit gates, so a city in resistance still buys. The city screen keeps the gate.
    @discardableResult
    func buyWithStat(cityId: Int, unit: String? = nil, building: String? = nil, stat: String, automated: Bool = false, queuePosition: Int? = nil) -> Bool {
        guard let ci = cityIndex(cityId), let civIdx = civIndex(cities[ci].civId) else { return false }
        let civId = cities[ci].civId
        let p: Production
        let cost: Int
        if let u = unit, let def = rs.units[u], statPurchasableUnits(for: cities[ci], stat: stat).contains(where: { $0.name == u }) {
            cost = statBuyCost(def, for: civId, in: cities[ci], stat: stat)
            guard statPurchaseReserve(stat, in: cities[ci]) >= Double(cost), automated || canPurchaseWithAnyStat(.unit(u), in: cities[ci]) else { return false }
            p = .unit(u)
        } else if let b = building, let entry = statPurchasableBuildings(for: cities[ci], stat: stat).first(where: { $0.0.name == b }) {
            cost = entry.1
            guard statPurchaseReserve(stat, in: cities[ci]) >= Double(cost), automated || canPurchaseWithAnyStat(.building(b), in: cities[ci]) else { return false }
            p = .building(b)
        } else { return false }
        let workDoneBefore = workDone(p, in: cities[ci])
        switch p {
        case .building(let name):
            addBuilding(cityIndex: ci, name)   // Building.construct
        case .unit(let name):
            guard let def = rs.units[name], let spawned = spawnUnit(name, civId: civId, at: cities[ci].coord) else { return false }   // nothing built - no pay
            // What construct does to the unit placed reaches no unit once its own effects have destroyed or upgraded it
            // (placedUnitIndex); the unit is bought all the same - construct returns it (BaseUnit.kt:370-381)
            if let ui = placedUnitIndex(spawned) { units[ui].charges = def.spreadCharges }   // religion already set by spawnUnit (Unciv addUnit rule)
            // Unciv BaseUnit.construct → civ.units.addUnit(unit, city): a great person is announced as born there
            if def.isGreatPerson, let c = city(cityId) {
                notify(civId, "A [\(name)] has been born in [\(c.name)]!", category: .General, icons: [name], actions: [.unit(spawned.coord, spawned.id)])
                greatPersonBornQuests()   // Unciv 5.0.1 (78f4b2744): every alive city-state handles its individual quests
            }
            if !settings.godMode, def.canMoveImmediatelyOnceBought != true, let ui = placedUnitIndex(spawned) { units[ui].movementLeft = 0 }   // BaseUnit.construct(boughtWith)
            if let c = city(cityId) { addConstructionBonuses(HeldUnit(id: spawned.id, gen: 0), city: c) }
        }
        if !settings.godMode, let cix = cityIndex(cityId) {
            spendStat(stat, Double(cost), cityIndex: cix)   // city.addStat(stat, -cost)
            // Unciv: `boughtItemsWithIncreasingPrice.add(construction.name, 1)` when any of the civ's
            // BuyUnitsIncreasingCost / BuyBuildingsIncreasingCost uniques (read with the city's state) names this
            // construction, this city and this stat - counted per item. Ours counted every great person bought.
            let cityCtx = UniqueContext(civId: civId, city: cities[cix])
            let increasing = civUniques(civId).contains { u in
                guard u.pattern == "May buy [] units for [] [] [] at an increasing price ([])" || u.pattern == "May buy [] buildings for [] [] [] at an increasing price ([])",
                      conditionalsHold(u, cityCtx) else { return false }
                let matches: Bool
                switch p {
                case .unit(let n): matches = rs.units[n].map { baseUnitMatchesFilter($0, u.param(0), cityCtx) } ?? false
                case .building(let n): matches = rs.buildings[n].map { buildingMatchesFilter($0, u.param(0), cityCtx) } ?? false
                default: matches = false
                }
                return matches && cityMatchesFilter(u.param(3), city: cities[cix], viewer: civId) && u.param(2) == stat
            }
            if increasing {
                if case .unit(let u) = p, rs.units[u]?.greatPersonType != nil { civs[civIdx].faithGreatPeopleBought += 1 }   // legacy counter
                if civs[civIdx].boughtWithIncreasingPrice[p.name] == nil { civs[civIdx].boughtItemsOrder.append(p.name) }   // a new Counter key goes last
                civs[civIdx].boughtWithIncreasingPrice[p.name, default: 0] += 1
            }
            if workDoneBefore == 0 { payConstructionStockpileCosts(cityId: cityId, p) }
        }
        if GameState.evlogOn, let c = city(cityId) { ev(c.civId, "BUY", EvLog.name(c.name), EvLog.name(p.name), String(cost), stat) }
        // Unciv purchaseConstruction: `if (queuePosition in 0 until constructionQueue.size) removeFromQueue(queuePosition, automatic)`
        if let qp = queuePosition, let cq = cityIndex(cityId), combinedQueue(cities[cq]).indices.contains(qp) {
            removeFromCombinedQueue(cityId: cityId, index: qp)
        }
        validateConstructionQueue(cityId: cityId)
        if let c3 = cityIndex(cityId), cities[c3].isQueueEmptyOrIdle {
            chooseNextConstructionIfAutomated(cityId: cityId)   // "A purchase should never leave the city idle"
        }
        return true
    }

    /// Percent production bonus for a city building `p`, from all "[]% Production when constructing [] ..." uniques.
    func productionBonusPercent(city: City, for p: Production) -> Double {
        var pct = 0.0
        let ctx = UniqueContext(civId: city.civId, city: city, production: p)
        for u in cityUniques(city) + heldResourceUniques(city.civId) {
            guard scopeIncludes(u, city: city), conditionalsHold(u, ctx) else { continue }
            switch u.pattern {
            case "[]% Production when constructing [] units []", "[]% Production when constructing [] units":
                if p.isUnit && productionMatches(p, u.param(1)) { pct += u.double(0) }
            case "[]% Production when constructing [] buildings []", "[]% Production when constructing [] buildings":
                if case .building(let n) = p, let d = rs.buildings[n], !d.isAnyWonder, productionMatches(p, u.param(1)) { pct += u.double(0) }
            case "[]% Production when constructing [] wonders []", "[]% Production when constructing [] wonders":
                if case .building(let n) = p, let d = rs.buildings[n], d.isAnyWonder, (u.param(1) == "All" || u.param(1) == "all" || productionMatches(p, u.param(1))) { pct += u.double(0) }
            case "[]% Production when constructing []", "[]% Production when constructing [] []":
                if productionMatches(p, u.param(1)) { pct += u.double(0) }
            case "[]% Production towards any buildings that already exist in the Capital":
                if case .building(let n) = p, let cap = capital(of: city.civId), cap.buildings.contains(n) { pct += u.double(0) }   // Unciv does not exclude the capital itself
            default: break
            }
        }
        if civ(city.civId)?.isInGoldenAge == true { pct += 20 }
        return pct
    }


    /// Unciv UnitActionModifiers.getMaxUsages: the extra uses a promotion's "Can Spread Religion <[n] additional time(s)>" adds
    func extraSpreadTimes(promotion: String) -> Int {
        (rs.promotions[promotion]?.uniqueObjects ?? []).filter { $0.pattern == "Can Spread Religion" }
            .flatMap { $0.conditionals }.filter { $0.pattern == "[] additional time(s)" }.reduce(0) { $0 + $1.int(0) }
    }

    // MARK: cities
    /// Unciv BaseUnit.addConstructionBonuses: starting XP and promotions of the city the unit is treated as built in
    /// In Unciv's order: the XP of every "New [unitFilter] units start with [n] XP [cityFilter]" is summed and SET as
    /// the unit's XP, then every "All newly-trained [unitFilter] units [cityFilter] receive the [promotion] promotion"
    /// adds its promotion for free (UnitPromotions.addPromotion, with its triggers). The uniques are the city's
    /// (city.forEachMatchingUnique: conditionals read in the city's state).
    func addConstructionBonuses(unitIndex ui: Int, city: City) { addConstructionBonuses(hold(units[ui].id), city: city) }
    /// `held`: the MapUnit the caller holds - the destroyed one once its own effects have upgraded it away, whose XP is
    /// then set to no purpose but whose promotions still fire their triggers on it (heldAddPromotion).
    func addConstructionBonuses(_ held: HeldUnit, city: City) {
        guard let spawned = heldUnit(held) else { return }
        var xp = 0
        for u in cityMatchingUniques(city, "New [] units start with [] XP []")
            where unitMatches(spawned, u.param(0)) && cityMatchesFilter(u.param(2), city: city, viewer: city.civId) { xp += u.int(1) }
        updateHeld(held) { $0.xp = xp }
        for u in cityMatchingUniques(city, "All newly-trained [] units [] receive the [] promotion") {
            guard cityMatchesFilter(u.param(1), city: city, viewer: city.civId) else { continue }
            let filter = u.param(0)
            let promotion = u.params.last ?? ""
            // "relevant" is not a unit filter - it means the promotion itself lists this unit's type, which is how
            // the Alhambra hands Drill I to land units only.
            let isRelevantPromotion = filter == "relevant" && rs.promotionOrder.contains { $0.name == promotion && $0.unitTypes.contains(spawned.def.unitType) }
            guard let now = heldUnit(held), isRelevantPromotion || unitMatches(now, filter) else { continue }
            heldAddPromotion(held, promotion, isFree: true)
        }
    }

    /// Unciv civ.stats.statsForNextTurn.gold, once per turn
    /// Unciv `civ.stats.statsForNextTurn.gold`.
    ///
    /// Unciv keeps that as a field refreshed whenever the civ's stats are updated, so it tracks the turn as the
    /// turn happens. Ours cached it per TURN, which is not the same thing: the figure changes as cities finish
    /// buildings, assign citizens and take tiles, and a value computed early in the turn was then handed to every
    /// later caller. The citizen ranking doubles a tile's gold when this is negative, so Parsagadae read -1 where
    /// its own breakdown summed to +4 and worked an ivory tile Unciv passed over.
    func netGoldPerTurn(_ civId: Int) -> Double {
        if let stored = civ(civId)?.statsForNextTurn {
            // Under --verify-stats every read is checked against a fresh sum, so a missing
            // updateStatsForNextTurn() call shows up as a line instead of as a divergence ten turns later.
            if epochsVerifyStats {
                let rows = statMapForNextTurn(civId)
                let fresh = rows.reduce(0) { $0 + $1.1.gold }
                if abs(fresh - stored.gold) > 1e-9 {
                    let was = civ(civId)?.statRowsDebug ?? [:]
                    var now: [String: Double] = [:]
                    for r in rows { now[r.0, default: 0] += r.1.gold }
                    let changed = Set(was.keys).union(now.keys).filter { abs((now[$0] ?? 0) - (was[$0] ?? 0)) > 1e-9 }.sorted()
                    print("STATSTALE t=\(turn) civ=\(civ(civId)?.nation ?? "?") stored=\(stored.gold) fresh=\(fresh) rows=" + changed.map { "\($0):\(was[$0] ?? 0)->\(now[$0] ?? 0)" }.joined(separator: ","))
                }
            }
            return stored.gold
        }
        return statMapForNextTurn(civId).reduce(0) { $0 + $1.1.gold }
    }

    /// Unciv Civilization.updateStatsForNextTurn: recompute the field now. Called where Unciv calls it -
    /// anything that changes what the sum would be.
    func updateStatsForNextTurn(_ civId: Int, file: String = #fileID, line: Int = #line) {
        guard let ci = civs.firstIndex(where: { $0.id == civId }) else { return }
        if epochsDebug { AI.profile["n.updateStatsForNextTurn", default: 0] += 1 }   // Unciv's Timers: 2217 calls in 60 turns of `settled`
        // Unciv Civilization.updateStatsForNextTurn opens by re-reading happiness, and when that crosses a level
        // some unique is conditioned on, it updates EVERY city's stats before summing them. That is how an
        // empire falling into unhappiness reaches the cities mid-turn: measured on `fresh`, Greece went from 3
        // to -1 and Athens' cached production dropped from 10 to 8 for that one turn, because the food its
        // Settler was converting went with it.
        // Unciv: `val previousHappiness = stats.happiness`, a field that starts at 0 - never absent. Ours was
        // an Optional and the `if let` below swallowed the very first call, so an empire that started the game
        // already past a happiness level never told its cities.
        let previousHappiness = happinessCache[civId] ?? 0
        // The field is written HERE and only here, as Unciv writes civ.stats.happiness.
        let happinessNow = Stats.roundToInt(happinessBreakdown(civId).total)   // Unciv `values.sum().roundToInt()`
        if ProcEnv["DUMP_HAPPY"] == civs[ci].nation, happinessCache[civId] != happinessNow {
            print("HAPPYE t=\(turn) \(civs[ci].nation) \(happinessCache[civId].map(String.init) ?? "-") -> \(happinessNow) from \(file):\(line) rows=\(happinessBreakdown(civId).rows.filter { $0.1 != 0 }.map { "\($0.0)=\($0.1)" }) cities=" + cities(of: civId).map { c in "\(c.name):\(currentCityStats(c.id).happinessRows.first { $0.0 == "Buildings" }?.1 ?? 0)" }.joined(separator: ","))
        }
        happinessCache[civId] = happinessNow
        if GameState.evlogOn, previousHappiness != happinessNow { ev(civId, "HAPPY", String(happinessNow)) }
        if previousHappiness != happinessNow,
           rs.happinessLevelsThatAffectUniques.contains(where: { (happinessNow < $0) != (previousHappiness < $0) }) {
            for c in cities(of: civId) { updateCityStats(c.id, updateCivStats: false, reason: "CityConstructions:32253") }
            if ProcEnv["DUMP_HAPPY"] == civs[ci].nation {
                print("HAPPYX t=\(turn) cross \(previousHappiness)->\(happinessNow) cities=" + cities(of: civId).map { c in "\(c.name):\(currentCityStats(c.id).happinessRows.first { $0.0 == "Buildings" }?.1 ?? 0)\(c.buildings.contains("Castle") ? "C" : "")" }.joined(separator: ","))
            }
        }
        var total = Stats()
        let rows = statMapForNextTurn(civId)
        for row in rows { total = (total + row.1).f32 }   // Unciv `for (stats in statMapForNextTurn.values) newStats.add(stats)`, in Float
        if ProcEnv["NEXTGOLD_CIV"] == civs[ci].nation, (civs[ci].statsForNextTurn?.gold ?? -999) != total.gold {
            print("NEXTGE t=\(turn) \(civs[ci].statsForNextTurn?.gold ?? -999) -> \(total.gold) from \(file):\(line) cities=" + cities(of: civId).map { "\($0.name):\(storedCityStats[$0.id]?.total.gold ?? -1)" }.joined(separator: ",") + " rows=" + rows.filter { $0.1.gold != 0 }.map { "\($0.0)=\($0.1.gold)" }.joined(separator: ","))
        }
        civs[ci].statsForNextTurn = total
        if epochsVerifyStats {
            var byRow: [String: Double] = [:]
            for r in rows { byRow[r.0, default: 0] += r.1.gold }
            civs[ci].statRowsDebug = byRow
        }
    }

    /// Pops the next still-buildable item off the city's queue into current production.
    func advanceProductionQueue(cityId: Int) {
        guard let ci = cityIndex(cityId), cities[ci].currentProduction == nil else { return }
        while !cities[ci].productionQueue.isEmpty {
            let next = cities[ci].productionQueue.removeFirst()
            if canProduce(next, in: cities[ci]) { cities[ci].currentProduction = next; return }
        }
    }

    /// Same answer as membership in buildableUnits/buildableBuildings, without building the whole list (Unciv isBuildable for one construction)
    /// `ownQueue`: Unciv INonPerpetualConstruction.isBuildable(cityConstructions, ownQueue) (4.22.18, #15937) - nil is the
    /// whole queue, see buildingRejections.
    func canProduce(_ p: Production, in city: City, ownQueue: [Production]? = nil) -> Bool {
        guard let civ = civ(city.civId) else { return false }
        switch p {
        case .unit(let n):
            guard let u = rs.availableUnitDefs(for: civ.nation).first(where: { $0.name == n }) else { return false }
            return unitRejections(u, city: city, ownQueue: ownQueue).isEmpty
        case .building(let n):
            guard let b = rs.availableBuildingDefs(for: civ.nation).first(where: { $0.name == n }) else { return false }
            return buildingRejections(b, city: city, ownQueue: ownQueue).isEmpty
        }
    }

    func enqueueProduction(cityId: Int, _ p: Production) { addToQueue(cityId: cityId, p) }   // Unciv CityConstructions.addToQueue

    func removeFromQueue(cityId: Int, index: Int) {
        guard let ci = cityIndex(cityId), cities[ci].productionQueue.indices.contains(index) else { return }
        let removed = cities[ci].productionQueue.remove(at: index)
        removeImprovementForBuilding(cityIndex: ci, removed)   // Unciv removeFromQueue: the CreatesOneImprovement marker
    }

    /// Unciv CityConstructions.lowerPriority: a queued entry swaps places with the one after it
    func demoteQueued(cityId: Int, index: Int) {
        guard let ci = cityIndex(cityId), cities[ci].productionQueue.indices.contains(index + 1) else { return }
        cities[ci].productionQueue.swapAt(index, index + 1)
    }

    /// Moves a queued item into current production; the old current item goes to the front of the queue.
    func promoteQueued(cityId: Int, index: Int) {
        guard let ci = cityIndex(cityId), cities[ci].productionQueue.indices.contains(index) else { return }
        let item = cities[ci].productionQueue.remove(at: index)
        if let cur = cities[ci].currentProduction { cities[ci].productionQueue.insert(cur, at: 0) }
        cities[ci].currentProduction = item
    }

    /// Unciv CityConstructions.constructionBegun: pay the stockpiled resource costs, then the build-start alert
    func constructionBegun(cityId: Int, _ construction: Production) {
        guard let ci = cityIndex(cityId) else { return }
        payConstructionStockpileCosts(cityId: cityId, construction)
        // Unciv: `if (!construction.hasUnique(UniqueType.TriggersAlertOnStart)) return` - a building or a unit
        let (uniques, icon): ([String], String) = {
            switch construction {
            case .building(let b): return (rs.buildings[b]?.uniques ?? [], "BuildingIcons/\(b)")
            case .unit(let u): return (rs.units[u]?.uniques ?? [], "UnitIcons/\(u)")
            }
        }()
        guard uniques.contains("Triggers a global alert upon build start") else { return }
        let city = cities[ci], name = construction.name
        let who = civ(city.civId)?.nation ?? "?"   // city.civ.civName
        // Unciv CityConstructions.constructionBegun: every civilization of the game but the builder - by the city's name and
        // place when it has explored the city centre, by the builder's name when it knows it, else "[An unknown civilization]"
        // NotificationIcon.Construction is "StatIcons/Production": a bare "Construction" would name the technology
        for j in civs.indices where civs[j].id != city.civId {
            if civs[j].explored.contains(city.coord) {
                notify(civs[j].id, "The city of [\(city.name)] has started constructing [\(name)]!", category: .General, icons: ["StatIcons/Production", icon], coord: city.coord)
            } else if civs[j].metCivs.contains(city.civId) {
                notify(civs[j].id, "[\(who)] has started constructing [\(name)]!", category: .General, icons: ["StatIcons/Production", icon])
            } else {
                notify(civs[j].id, "[An unknown civilization] has started constructing [\(name)]!", category: .General, icons: ["StatIcons/Production", icon])
            }
        }
    }

    func payConstructionStockpileCosts(cityId: Int, _ construction: Production) {
        guard let ci = cityIndex(cityId) else { return }
        let uniques: [Unique] = { switch construction { case .unit(let n): return rs.units[n]?.uniqueObjects ?? []; case .building(let n): return rs.buildings[n]?.uniqueObjects ?? [] } }()
        for (res, amount) in stockpiledResourceRequirements(uniques, ctx: UniqueContext(civId: cities[ci].civId, city: cities[ci])) { gainStockpiledResource(cityId: cityId, res, -amount) }
    }

    func setProduction(cityId: Int, _ p: Production?) {
        guard let ci = cityIndex(cityId) else { return }
        if cities[ci].currentProduction != p {
            // Switching between unit/building keeps stored production (Civ V lets you carry it over).
            cities[ci].currentProduction = p
        }
    }

    /// Unciv INonPerpetualConstruction.getStatBuyCost(city, Gold) (Building.getStatBuyCost / BaseUnitCost.getStatBuyCost).
    /// Without a city there is no such price; the gold value Unciv uses there is getBaseGoldCost (see disbandGold).
    func purchaseCost(_ p: Production, for civId: Int, in city: City? = nil) -> Int {
        if let city { return getStatBuyCost(p, city: city, stat: "Gold") ?? 0 }
        let g = getBaseGoldCost(p, civId: civId, city: nil)
        return GameState.kotlinToInt(g / 10) * 10
    }

    /// Unciv CityConstructions.isConstructionPurchaseAllowed, the part every currency shares: a puppet without the
    /// unique, resistance, `isPurchasable` (every rejection reason is Unbuildable) and room for a new unit.
    func canPurchaseWithAnyStat(_ p: Production, in city: City) -> Bool {
        if city.isPuppet && cityMatchingUniques(city, "May buy items in puppet cities").isEmpty { return false }   // MayBuyConstructionsInPuppets
        if city.resistanceTurns > 0 { return false }
        if !isPurchasable(p, city: city) { return false }
        if case .unit(let n) = p, let u = rs.units[n], !canPlaceNewUnit(u, city: city) { return false }
        return true
    }

    /// Unciv CityConstructions.isConstructionPurchaseAllowed(construction, Gold, cost) without the reserve test:
    /// the shared gate above, then Building/BaseUnit.canBePurchasedWithStat(city, Gold) - which bars an Unbuildable
    /// item and a wonder (unless a unique allows it) from a gold purchase, and nothing else.
    func canPurchase(_ p: Production, in city: City) -> Bool {
        isConstructionPurchaseAllowed(p, city: city, stat: "Gold")
    }

    /// Unciv CityConstructions.purchaseConstruction (gold), in its order. A purchase is NOT completeConstruction:
    /// the item is constructed (Building.construct → addBuilding; BaseUnit.construct → addUnit, no movement when
    /// bought, construction bonuses), then paid for, then the stockpiled resources are taken if no work was put in,
    /// then the bought queue position leaves the queue, validateConstructionQueue runs (ending in
    /// chooseNextConstruction) and an idle city chooses again. No "has been built" notification, no saved
    /// promotions, and the work already banked under the item's name stays where it is.
    /// `queuePosition` is Unciv's; nil is its -1 ("not from the queue"). The AI (UseGoldAutomation) passes 0.
    /// `automatic` is Unciv's: the AI's purchase (true) lets an emptied queue choose again, the player's (false) leaves Idle.
    @discardableResult
    func purchase(cityId: Int, _ p: Production, queuePosition: Int? = nil, fromList: Bool = false, automatic: Bool = true, tile: HexCoord? = nil) -> Bool {
        guard let ci = cityIndex(cityId), let civIdx = civIndex(cities[ci].civId), canPurchase(p, in: cities[ci]) else { return false }
        let civId = cities[ci].civId
        let cost = purchaseCost(p, for: civId, in: cities[ci])
        guard settings.godMode || civs[civIdx].gold >= Double(cost) else { return false }
        // Unciv CityConstructions.purchaseConstruction (CityConstructions.kt:762-770): a "Creates a [] improvement on a
        // specific tile" building needs its tile first - the one given, else Automation.getTileForConstructionImprovement,
        // and with none `return false` (nothing bought, nothing paid); then tryPlaceCreateOneImprovementMarker (:893-905):
        // already this city's marker for the improvement, or a tile canPlaceCreateOneImprovementOn accepts and marks.
        // Ours bought it without a tile: an AI paid 200 Gold for a building whose improvement is "Unbuildable"
        // (trig scenario t=36, Persia's Test Cairn Lodge), where Unciv's useGold buys nothing.
        if let imp = improvementToCreate(p, civId: cities[ci].civId) {
            guard let finalTile = tile ?? tileForConstructionImprovement(cities[ci], imp) else { return false }
            guard tryPlaceCreateOneImprovementMarker(cityIndex: ci, imp, finalTile) else { return false }
        }
        // The city screen buys its current construction without naming a position; that is position 0 there.
        let position: Int? = queuePosition ?? ((!fromList && cities[ci].currentProduction == p) ? 0 : nil)
        let workDoneBefore = workDone(p, in: cities[ci])
        switch p {
        case .building(let name):
            addBuilding(cityIndex: ci, name)   // Building.construct
        case .unit(let name):
            guard let spawned = spawnUnit(name, civId: civId, at: cities[ci].coord) else { return false }   // nothing built - no pay
            // BaseUnit.construct: the penalty and the bonuses go to the MapUnit placed - none once its own effects have
            // destroyed or upgraded it (placedUnitIndex), though it is bought all the same
            if !settings.godMode, rs.units[name]?.canMoveImmediatelyOnceBought != true, let ui = placedUnitIndex(spawned) { units[ui].movementLeft = 0 }
            if let c = city(cityId) { addConstructionBonuses(HeldUnit(id: spawned.id, gen: 0), city: c) }
        }
        if !settings.godMode {
            civs[civIdx].gold -= Double(cost); goldTrace(civId, -Double(cost))   // city.addStat(Gold, -cost)
            // Consume stockpiled resources - usually consumed when construction starts, but not when bought
            if workDoneBefore == 0 { payConstructionStockpileCosts(cityId: cityId, p) }
        }
        if GameState.evlogOn, let c = city(cityId) { ev(c.civId, "BUY", EvLog.name(c.name), EvLog.name(p.name), String(cost), "Gold") }
        guard let ci2 = cityIndex(cityId) else { return true }
        if let qp = position, combinedQueue(cities[ci2]).indices.contains(qp) {
            removeFromCombinedQueue(cityId: cityId, index: qp, automatic: automatic)   // removeFromQueue(queuePosition, automatic)
        }
        validateConstructionQueue(cityId: cityId)
        if let ci3 = cityIndex(cityId), cities[ci3].isQueueEmptyOrIdle {
            chooseNextConstructionIfAutomated(cityId: cityId)   // "A purchase should never leave the city idle"
        }
        return true
    }

    /// Unciv CityConstructions.chooseNextConstruction's gate: the construction automation runs for the AI, for a
    /// puppet, and for a human only with "auto-assign city production" (or while the game plays itself).
    func chooseNextConstructionIfAutomated(cityId: Int) {
        if constructionIsAutomated(cityId: cityId) { chooseNextConstruction(cityId: cityId) }
    }
    /// Unciv CityConstructions.chooseNextConstruction's gate: `(isCurrentPlayersTurn && (settings.autoAssignCityProduction ||
    /// autoPlay.isAutoPlayingAndFullAutoPlayAI())) || city.civ.isAI() || city.isPuppet` (CityConstructions.kt:833-838).
    func constructionIsAutomated(cityId: Int) -> Bool {
        guard let ci = cityIndex(cityId), let owner = civ(cities[ci].civId) else { return false }
        let automated = !owner.isPlayer || UserSettings.autoAssignCityProduction || autoPlayingFullAI || cities[ci].isPuppet
        if owner.isPlayer && GameState.evlogOn {
            hbr(cities[ci].isPuppet ? "C1.puppet" : UserSettings.autoAssignCityProduction ? "C1.autoAssign" : autoPlayingFullAI ? "C1.fullAI" : "C1.playerPicks", owner.id)
        }
        return automated
    }

    /// Unciv CityConstructions.validateConstructionQueue (+ validateInProgressConstructions, which our
    /// validateConstructions does in the same pass): it always ends in chooseNextConstruction().
    func validateConstructionQueue(cityId: Int) {
        validateConstructions(cityId: cityId, markers: false)
        chooseNextConstructionIfAutomated(cityId: cityId)
        validateCreatesOneImprovementMarkers(cityId: cityId)   // Unciv validateConstructionQueue: after chooseNextConstruction
        if GameState.evlogOn { EvLog.flushProduction() }   // EVLOG: Unciv evProdCheck at the end of validateConstructionQueue
    }

    /// Unciv CityConstructions.updateUniques (not on load): a building came or went, so the capital connections
    /// ("could be a connecting building, like a harbor"), the city's stats - and through them the empire's
    /// updateStatsForNextTurn - and the civ's resources are all brought up to date there and then.
    func buildingUniquesChanged(cityIndex ci: Int) {
        guard cities.indices.contains(ci) else { return }
        let civId = cities[ci].civId, cityId = cities[ci].id
        // Unciv updateUniques rebuilds builtBuildingUniqueMap first, and civ.getMatchingUniques reads every city's map
        // live - so the stats update below, and every city a happiness-level crossing refreshes inside it, already
        // sees this city's non-local uniques. Ours cleared the empire pool only later in addBuilding: long t_198,
        // Neuschwanstein's "[+1 Happiness] from every [Castle]" reached Graz and Genoa a pass late.
        civUniquesCache[civId] = nil
        updateCitiesConnectedToCapital(civId)
        updateCityStats(cityId, reason: "updateUniques")
        updateCivResources(civId)
    }

    /// Unciv CityConstructions.addBuilding, in its order: the health top-up against the max before the building,
    /// the building, updateUniques, CreatesOneImprovement, triggerNewBuildingUniques, the Korean science boost,
    /// reassignPopulationDeferred (and every other city when the happiness crossed a level that uniques read),
    /// then - unless the caller is itself handing out free buildings - CivConstructions.tryAddFreeBuildings.
    func addBuilding(cityIndex ci: Int, _ name: String, tryAddFreeBuildings tryFree: Bool = true) {
        guard cities.indices.contains(ci), let def = rs.buildings[name] else { return }
        let civId = cities[ci].civId, cityId = cities[ci].id
        if def.cityHealth > 0 {
            // Unciv: `city.health += (building.cityHealth.toFloat() * city.health.toFloat() / city.getMaxHealth().toFloat()).toInt()`
            cities[ci].health += Int(Float(def.cityHealth) * Float(cities[ci].health) / Float(max(1, cityMaxHealth(cities[ci]))))
        }
        // Unciv `builtBuildingObjects = builtBuildingObjects.withItem(building)` (an ArrayList: a second copy is kept)
        // and `builtBuildings.add(buildingName)` (a set)
        if !cities[ci].buildings.contains(name) { cities[ci].buildings.append(name) } else { cities[ci].duplicateBuildingObjects.append(name) }
        buildingUniquesChanged(cityIndex: ci)
        // Unciv applyCreateOneImprovement (CityConstructions.kt:1072-1081): the building's improvementToCreate (the first
        // "Creates a [] improvement on a specific tile"), then getTileForImprovement - the first of the city's tiles, in
        // its HashSet walk, marked for that improvement - `?: return`: without a marked tile nothing is placed and nothing
        // is cleared. Then removeCreatesOneImprovementMarker(removeConstruction = false) and
        // `tileForImprovement.setImprovement(improvement, city.civ)`.
        if let imp = improvementToCreate(.building(name), civId: civId),
           let c = self.city(cityId),
           let t = tileForImprovement(c, imp) {
            removeCreatesOneImprovementMarker(at: t, removeConstruction: false)
            setImprovement(at: t, imp, civToActivateBroaderEffects: civId)
        }
        // Unciv triggerNewBuildingUniques: the building's own triggerable uniques, then TriggerUponConstructingBuilding(CityFilter).
        // One pass in uniqueObjects (json) order - the National Intelligence Agency promotes its spies BEFORE it recruits
        // the extra one ("Order is significant here") - skipping a unique with a trigger conditional, each repeated
        // getUniqueMultiplier(city.state) times; triggerUniques checks conditionalsApply.
        guard let city = self.city(cityId) else { return }
        // Every unique of the building goes to triggerUnique (CityConstructions.kt:662-671), which ignores the ones that
        // are not triggerable; a fixed list here missed a mod building's "Instantly provides", "Adopt", "Gain control
        // over [] tiles []" or "[] units gain the [] promotion".
        let newBuildingUniques = def.uniqueObjects.filter { !hasTriggerConditional($0) }
        triggerUniques(multiplied(newBuildingUniques, UniqueContext(civId: civId, city: city)), civId: civId, cityId: cityId, triggerText: "due to constructing [\(name)]")
        triggerConditionalUniques(civId: civId, cityId: cityId, triggerText: "due to constructing [\(name)]") { u in (u.pattern == "upon constructing []" && self.buildingMatches(name, u.param(0))) || (u.pattern == "upon constructing [] []" && self.buildingMatches(name, u.param(0)) && self.cityMatchesFilter(u.param(1), city: city, viewer: civId)) }
        // Unciv: `if (building.hasUnique(EnemyUnitsSpendExtraMovement)) civ.cache.updateHasActiveEnemyMovementPenalty()`
        if def.uniqueObjects.contains(where: { $0.pattern == GameState.enemyMovementPenaltyPattern }) { updateHasActiveEnemyMovementPenalty(civId) }
        if let cityNow = self.city(cityId) { techBoostForCapitalBuilding(civId: civId, city: cityNow, building: def) }   // Unciv applyKoreanUnique
        // Unciv: reassignPopulationDeferred, and every OTHER city of the civ when the happiness crossed a level
        guard let cx = cityIndex(cityId) else { return }
        invalidateHappiness(civId)
        let happinessBefore = happiness(of: civId)
        reassignPopulationDeferred(cx)
        let happinessAfter = happiness(of: civId)
        if happinessBefore != happinessAfter,
           rs.happinessLevelsThatAffectUniques.contains(where: { (happinessAfter < $0) != (happinessBefore < $0) }) {
            for c in cities(of: civId) where c.id != cityId { if let i = cityIndex(c.id) { reassignPopulationDeferred(i) } }   // Unciv CityConstructions.kt:656 `city.civ.cities.filter { it != city }` - the civ's order
        }
        if tryFree { tryAddFreeBuildings(civId) }
    }

    /// Unciv CityConstructions.removeBuilding: the building goes, a tile improvement it created goes with it, and
    /// updateUniques runs - whether or not the city had it (CityConstructions.kt:684-700 checks only that the ruleset
    /// knows the name): moveToCiv's free-building loop and Civilization.moveCapitalTo's old indicator call it for names
    /// the city may not hold, and each such call still refreshes the connections, the city's stats and the resources.
    func removeBuilding(cityIndex ci: Int, _ name: String) {
        guard cities.indices.contains(ci), rs.buildings[name] != nil else { return }
        // Unciv `builtBuildingObjects.withoutItem(building)` drops the FIRST copy - the one `buildings` holds - and
        // `builtBuildings.remove(name)` the name: a second copy stays an object without a name. Removing the name
        // again finds only that copy.
        if cities[ci].buildings.contains(name) { cities[ci].buildings.removeAll { $0 == name } }
        else if let k = cities[ci].duplicateBuildingObjects.firstIndex(of: name) { cities[ci].duplicateBuildingObjects.remove(at: k) }
        // Unciv removeBuilding (CityConstructions.kt:693-696): hasCreateOneImprovementUnique - the first such unique -
        // then getImprovementToCreate(ruleset, civ)!!, the civ's equivalent, and the first city tile holding it loses it
        if let imp = improvementToCreate(.building(name), civId: cities[ci].civId),
           let t = uncivTileWalk(cities[ci]).first(where: { map[$0]?.improvement == imp }) { removeImprovement(at: t) }   // Unciv tile.removeImprovement()
        buildingUniquesChanged(cityIndex: ci)
    }

    /// Returns false when a unit could not be placed (Unciv completeConstruction keeps the progress then). The "has been
    /// built" notifications and a wonder's WonderBuilt alert go into `notices`, for the caller to give once the construction
    /// has left the queue: Unciv completeConstruction runs removeCurrentConstruction (chooseNextConstruction, with its "has
    /// started working on") and validateConstructionQueue before them, so a human's list reads the new pick first.
    @discardableResult
    func completeProduction(cityId: Int, _ p: Production, notices: inout [() -> Void]) -> Bool {
        guard let ci = cityIndex(cityId) else { return false }
        let city = cities[ci]
        switch p {
        case .building(let name):
            // Unciv completeConstruction: `construction.construct(this)` → Building.construct → addBuilding, then the
            // queue bookkeeping and the notifications.
            addBuilding(cityIndex: ci, name)
            if let def = rs.buildings[name], let cityNow = self.city(cityId) {
                // Unciv completeConstruction: a wonder is announced to every civilization of the game in its order - the
                // builder too, under Production, the others under General - with the building's icon alone; any other
                // building, like a unit, only to the builder, with the Construction icon in front.
                let pedia = NotificationAction.civilopedia("\(def.isAnyWonder ? "Wonder" : "Building")/\(name)")
                notices.append { [self] in
                    if def.isWonder {
                        addAlert(cityNow.civId, .WonderBuilt, name)
                        for j in civs.indices {
                            if civs[j].explored.contains(cityNow.coord) {
                                notify(civs[j].id, "[\(name)] has been built in [\(cityNow.name)]", category: civs[j].id == cityNow.civId ? .Production : .General, icons: ["BuildingIcons/" + name], actions: [.location(cityNow.coord), pedia])
                            } else {
                                notify(civs[j].id, "[\(name)] has been built in a faraway land", category: .General, icons: ["BuildingIcons/" + name], actions: [pedia])
                            }
                        }
                    } else {
                        notify(cityNow.civId, "[\(name)] has been built in [\(cityNow.name)]", category: .Production, icons: ["StatIcons/Production", "BuildingIcons/" + name], actions: [.location(cityNow.coord), pedia])
                    }
                    // Unciv TriggersAlertOnCompletion: every other civilization of the game hears of it, by name if it knows the builder
                    if def.uniqueObjects.contains(where: { $0.pattern == "Triggers a global alert upon completion" && conditionalsHold($0, UniqueContext(civId: cityNow.civId, city: cityNow)) }) {
                        for j in civs.indices where civs[j].id != cityNow.civId {
                            let who = civs[j].metCivs.contains(cityNow.civId) ? "[\(civ(cityNow.civId)?.nation ?? "?")]" : "[An unknown civilization]"
                            notify(civs[j].id, "\(who) has completed [\(name)]!", category: .General, icons: ["StatIcons/Production", "BuildingIcons/" + name], actions: [pedia])
                        }
                    }
                }
            }
        case .unit(let name):
            var builtUnit: Unit? = nil
            if let spawned = spawnUnit(name, civId: city.civId, at: city.coord) {
                builtUnit = spawned
                if rs.units[name]?.isGreatPerson == true {   // Unciv construct → addUnit
                    notify(city.civId, "A [\(name)] has been born in [\(city.name)]!", category: .General, icons: [name], actions: [.unit(spawned.coord, spawned.id)])
                    greatPersonBornQuests()   // Unciv 5.0.1 (78f4b2744): every alive city-state handles its individual quests
                }
                // construct's bonuses and completeConstruction's saved promotions go to the MapUnit placed: the destroyed one
                // once its own effects have upgraded it away - RekMOD's Kuva-yi Milliye, become Infantry at once, leaves the
                // Barracks' XP behind - though the unit is built all the same (construct returns it)
                let placedHeld = HeldUnit(id: spawned.id, gen: 0)
                addConstructionBonuses(placedHeld, city: city)
                applyDefaultPromotions(placedHeld, city: city)   // Unciv "Use default promotions"
            }
            else { notify(city.civId, "No space available to place [\(name)] near [\(city.name)]", category: .Production, icons: [name], coord: city.coord); return false }   // Unciv completeConstruction
            // Unciv: MapUnitAction(unit) and CivilopediaAction(construction.makeLink()), with NotificationIcon.Construction and the unit
            let actions: [NotificationAction] = (builtUnit.map { [NotificationAction.unit($0.coord, $0.id)] } ?? [.location(city.coord)]) + [.civilopedia("Unit/\(name)")]
            notices.append { [self] in notify(city.civId, "[\(name)] has been built in [\(city.name)]", category: .Production, icons: ["StatIcons/Production", name], actions: actions) }
        }
        if GameState.evlogOn { ev(city.civId, "PROD_DONE", EvLog.name(city.name), EvLog.name(p.name)) }
        return true
    }

    @discardableResult
    /// `caller` defaults to #function, which Swift resolves at the CALL SITE - so the trace names whatever
    /// created the unit (city production, a ruins reward, a city-state gift, a trigger) for free.
    /// Unciv CityConstructions.addProductionPoints (City.addStat for Production): the points go to the current
    /// construction, or - when the city builds nothing or a perpetual construction - to productionOverflow, which the
    /// next real construction starts with. Ours always added them to the current progress, so a forest chopped for a
    /// city between two builds lost its hammers (deity t=54, Orleans 24 where Unciv had 44).
    func addProductionPoints(cityIndex ci: Int, _ amount: Int) {
        guard let cur = cities[ci].currentProduction else { cities[ci].productionOverflow += amount; return }
        if contributeToInternationalProject(cur, amount, civId: cities[ci].civId) { return }
        // `if (!inProgressConstructions.containsKey(name)) inProgressConstructions[name] = 0`: the entry exists from here on,
        // even when nothing is added (workDoneOn marks the current construction's entry)
        if !cities[ci].inProgressOrder.contains(cur.name) { cities[ci].inProgressOrder.append(cur.name) }
        cities[ci].productionStored += Double(amount)
        cities[ci].workDoneOn = cur.name
    }

    /// `unitId`: Unciv TileMap.placeUnitNearTile(..., unitId) → BaseUnit.newMapUnit `unit.id = unitId ?: getNextUnitId()` - a
    /// replacement keeps the id of the unit it stands in for (a captured settler's worker) and draws no new one.
    /// `fireGainTriggers`: false for Unciv's callers of TileMap.placeUnitNearTile itself (barbarian spawns, rebels), which
    /// skip UnitManager.placeUnitNearTile's gaining triggers, its second resource update and LandUnitsCrossTerrainAfterUnitGained.
    func spawnUnit(_ name: String, civId: Int, at c: HexCoord, unitId: Int? = nil, fireGainTriggers: Bool = true, caller: String = #function) -> Unit? {
        defer { if let i = units.indices.last, units[i].originalCiv == -1, units[i].civId == civId { units[i].originalCiv = civId } }
        guard let def = rs.units[name] else { return nil }
        // Unciv TileMap.placeUnitNearTile starts with `unit.assignOwner(civInfo, updateCivInfo = false)` → UnitManager.addUnit,
        // which turns the civ's list at nextPotentiallyDueAt - before the tile is looked for, so even a unit that finds no
        // place (and is removed again) leaves the list turned.
        rotateCivUnitsToNextDue(civId)
        if epochsDebug { let p = uncivPosition(c); print("SPAWN t=\(turn) \(civ(civId)?.nation ?? "?") \(name) at \(p.x),\(p.y) by=\(caller)") }
        var unit = Unit(id: unitId ?? newUnitId(), civId: civId, name: name, coord: c, movementLeft: Double(def.movement))
        // The built-in promotions and the civ's come once the unit stands on its tile (see addPlacementPromotions): the
        // unit is placed, enters its tile and sees without them, as Unciv's newMapUnit has none.
        unit.numberOfPromotions = 0
        // Unciv TileMap.placeUnitNearTile has ONE path for every unit: try the tile it was given, and if the
        // unit cannot move there, walk outwards ring by ring over passable neighbours and take the first tile
        // it can move to - land tiles first, and only for a land unit that cannot cross water. We had a second,
        // invented path for ships: "the nearest water tile within two rings". Measured on `settled`, Carthage
        // builds a Quinquereme on a city tile that already holds an Archer, so neither engine can place it in
        // the city; Unciv's ring walk put it on -3,6 and our nearest-water search put it on -2,7.
        if !canUnitEnter(unit, c) {
            let restricted = !def.isWater && !(unit.def.uniques.contains("May travel on Water tiles without embarking") || unit.promotionUniques.contains { $0.pattern == "May travel on Water tiles without embarking" })   // Unciv isRestrictedLandUnit
            var checked: Set<HexCoord> = [c]
            var frontier = map.neighbors(of: c).filter { canPassThrough(unit, $0) }
            var placed: HexCoord? = nil
            var rounds = 0
            while placed == nil && rounds < 10 && !frontier.isEmpty {
                rounds += 1
                // Unciv TileCandidates: a land unit that cannot cross water keeps the land tiles in `primary`
                // and the rest in `secondary`, and `allTiles` is primary THEN secondary - which is the order
                // the next ring is grown from as well, not just the order the match is looked for in.
                let ordered = restricted ? (frontier.filter { map[$0]?.isLand == true } + frontier.filter { map[$0]?.isLand != true }) : frontier
                placed = ordered.first { canUnitEnter(unit, $0) }
                if placed != nil { break }
                checked.formUnion(ordered)
                // Unciv `.toSet()`: a tile reachable from two frontier tiles is kept once, at the position its
                // first arrival gave it (Kotlin's set preserves insertion order).
                var seen = Set<HexCoord>()
                frontier = ordered.flatMap { map.neighbors(of: $0) }
                    .filter { !checked.contains($0) && canPassThrough(unit, $0) && seen.insert($0).inserted }
            }
            guard let free = placed else { return nil }
            unit.coord = free
        }
        // Unciv placeUnitNearTile: `unit.currentMovement = unit.getMaxMovement().toFloat()` once the unit is on its tile
        // and BEFORE its promotions are added - the civ's "[+1] Movement <for [...] units>" counts (the Great
        // Lighthouse's Trireme sails 4 on its first turn), an embarked start counts 2, the built-in promotions not yet.
        var bare = unit; bare.promotions = []
        unit.movementLeft = maxMovement(of: bare)
        if def.isReligious || def.spreadCharges > 0 {
            unit.charges = def.spreadCharges
            // Unciv UnitManager.placeUnitNearTile: `unit.religion = religionManager.religion?.name` - the civ's religion,
            // a pantheon's included, nil with neither. Then UnitManager.addUnit, for a unit born in a city (ours spawn
            // on the city's tile): the birth city's majority religion `if (!TakeReligionOverBirthCity ||
            // religion?.isMajorReligion() == false)` - a civ with no religion at all compares null to false, and its
            // Great Prophet keeps no religion. Ours gave that prophet the birth city's majority religion, which could
            // be a foreign one it then spread.
            let takesCivReligion = def.uniques.contains("Takes your religion over the one in their birth city")
            let civReligion = civ(civId).flatMap { $0.religionName ?? $0.pantheonBelief }
            unit.religion = civReligion
            if let birthCity = city(at: c), !takesCivReligion || (civReligion != nil && !religionIsMajor(civReligion)) {
                unit.religion = majorityReligion(of: birthCity)
            }
        }
        var namedFrom: (name: String, group: UnitNameGroup)? = nil
        for u in def.uniqueObjects where u.pattern == "[] gets a name from the [] group" {
            // Unciv OneTimeUnitGetsName: every group named so or carrying the name as a tag unique (in the unit's state),
            // available to the unit (its "Only available" uniques all hold, none of its "Unavailable" ones), each of their
            // names not yet taken, paired with its group
            let state = UniqueContext(civId: civId, unit: unit, tile: map[unit.coord])
            let groupName = u.param(1)
            let groups = rs.unitNameGroupList.filter { g in
                g.name == groupName || g.uniques.map(Unique.init).contains { $0.pattern == groupName && conditionalsHold($0, state) }
            }.filter { g in
                let objects = g.uniques.map(Unique.init)
                return !objects.contains { $0.pattern == "Only available" && !conditionalsHold($0, state) }
                    && !objects.contains { $0.pattern == "Unavailable" && conditionalsHold($0, state) }
            }
            let pairs = groups.flatMap { g in g.unitNames.filter { !unitNamesTaken.contains($0) }.map { ($0, g) } }
            if !pairs.isEmpty {
                let free = pairs.map(\.0)   // Unciv: only names not yet used
                // Unciv 5.0.6 (7435c072a): the free names `.shuffled(rng).firstOrNull()` (Kotlin MutableList.shuffle, Fisher-Yates
                // from the end) with getTriggerFunction's own rng, `GameContext(civInfo, city, unit, tile).stateBasedRandom(
                // "UniqueTriggerActivation.getTriggerFunction", unique.text.hashCode())`; 5.0.5's shuffle was unseeded. `if
                // (pair == null) return null` - a group with no free name left gives no name and takes none.
                var nameRandom = stateBasedRandom("UniqueTriggerActivation.getTriggerFunction", state, seed: javaStringHash(u.text))
                let order = nameRandom.shuffled(Array(free.indices))
                if let k = order.first {
                    unit.customName = pairs[k].0; unitNamesTaken.append(pairs[k].0)   // an ArrayList: the order taken
                    namedFrom = (pairs[k].0, pairs[k].1)
                }
            }
        }
        units.append(unit)
        upgradeReplacements[unit.id] = nil   // a new MapUnit under this id (a captured settler's worker takes its id)
        // Unciv TileMap.placeUnitNearTile: `unit.putInTile(tile)` ends in moveThroughTile - the entering-tile
        // triggers, a camp or ruins on the tile, an UNGUARDED ENEMY CIVILIAN captured, terrain promotions, vision.
        // Ours ran those only for a unit that walked in: a prize ship placed on the tile of the Galleass it sank
        // left the Great General there alive (t_45 turn 154), where Unciv's placement destroyed it.
        moveThroughTile(unit.id, unit.coord)
        // EVLOG: Unciv logs UNIT_ADD right after putInTile, so a civilian the new unit captured there comes first
        if GameState.evlogOn { evUnitAdd(unit) }
        guard var unit = self.unit(unit.id) else { return nil }
        if let last = units.indices.last { units[last].addMovementMemory() }   // Unciv UnitManager.addUnit: the movement arrow starts here
        // The MapUnit placed, as every later step here holds it - the destroyed one once its own effects have upgraded it away
        let held = HeldUnit(id: unit.id, gen: 0)
        addPlacementPromotions(held, def: def)
        if let now = heldUnit(held) { unit = now }
        // Unciv OneTimeUnitGetsName's effect after the name: `unit.promotions.addPromotion(name, true)` (nothing when the
        // ruleset has no promotion of that name), then each triggerable unique of the name's group without a trigger
        // modifier that holds in the unit's state
        if let named = namedFrom {
            heldAddPromotion(held, named.name, isFree: true)
            if let now = heldUnit(held) {
                let state = UniqueContext(civId: now.civId, unit: now, tile: map[now.coord])
                for g in named.group.uniques.map(Unique.init) where isTriggerableUniqueType(g) && !hasTriggerConditional(g) && conditionalsHold(g, state) {
                    if isLive(held) { triggerUniques([g], civId: now.civId, cityId: nil, unitId: now.id, tile: now.coord) }
                    else { triggerUniques([g], civId: now.civId, cityId: nil, ghost: held, tile: now.coord) }
                }
            }
            if let now = heldUnit(held) { unit = now }
        }
        // No civ-wide view refresh here: Unciv's placement refreshes the civ's view only through putInTile →
        // moveThroughTile → updateVisibleTiles (and addPromotion's, the view unchanged by then), i.e. when the new unit
        // sees past ourTilesAndNeighboringTiles (revealFromCurrentTile above). Ours refreshed it after every placement,
        // so a civ met through some other change of its view was met at the unit's birth: scen3 medieval t=106
        // Denmark heard "We have encountered [Byzantium]!" before "A [Great Prophet] has been born in [Copenhagen]!",
        // where Unciv meets Byzantium at TurnManager.startTurn's updateViewableTiles after the prophet (TurnManager.kt:63).
        // Unciv TileMap.placeUnitNearTile, and only once the unit really has a tile - the early returns above
        // are the ones where it "didn't actually create a unit", and ours updated the empire's stats on those
        // too, from a `defer` that fired on every exit.
        // It ends there with updateStatsForNextTurn and, for a unit that needs resources, updateCivResources -
        // and only AFTER that does UnitManager.placeUnitNearTile fire the gaining triggers, then update the
        // resources once more. Ours fired the triggers first, so a "<upon gaining a [..] unit>" effect read the
        // upkeep and the supply from before the unit existed.
        updateStatsForNextTurn(civId)   // "the new unit changes both unit upkeep and resource consumption"
        let needsResources = !resourceRequirementsPerTurn(requiredResource: def.requiredResource, uniques: def.uniqueObjects, ctx: UniqueContext(civId: civId, unit: unit)).isEmpty
        if needsResources { updateCivResources(civId) }
        guard fireGainTriggers else { return unit }   // TileMap.placeUnitNearTile ends here
        unitGainedTriggers(heldUnit(held) ?? unit, held: held)
        if needsResources { updateCivResources(civId) }   // Unciv UnitManager.placeUnitNearTile, after the triggers
        // The unit's own "[This Unit] upgrades for free" may have replaced it: Unciv's `unit` is then the destroyed
        // MapUnit, which the crossing's filter asks and which placeUnitNearTile returns (see placedUnitIndex)
        landUnitsCrossTerrainAfterUnitGained(heldUnit(held) ?? unit)
        return unit
    }

    /// Unciv TileMap.placeUnitNearTile (TileMap.kt:745-752), once the unit is on its tile: `for (promotion in
    /// unit.baseUnit.promotions) unit.promotions.addPromotion(promotion, true)`, then the civ's UnitsGainPromotion the same
    /// way - each through UnitPromotions.addPromotion, so a promotion's "<upon gaining the [..] promotion>" uniques and its
    /// direct effects fire, and the unit's view is refreshed. Ours appended the names before placing the unit. The civ's
    /// uniques are those whose conditionals hold in the civ's own state (UniqueMap.forEachMatchingUnique), asked of the
    /// unit as placed (RekMOD's Maori "[All] units gain the [Mana of Tumatauenga] promotion <after turn number [5]>"),
    /// an upgrade's new unit included. `held` is the MapUnit placed: once an effect has upgraded it away, Unciv's later addPromotion calls go on with that destroyed
    /// MapUnit (heldAddPromotion), its triggers firing on it; once destroyed outright, they reach none here.
    func addPlacementPromotions(_ held: HeldUnit, def: UnitDef) {
        for p in def.promotions {
            guard heldUnit(held) != nil else { return }
            heldAddPromotion(held, p, isFree: true)
        }
        guard let u0 = heldUnit(held) else { return }
        let state = UniqueContext(civId: u0.civId)
        for u in civUniques(u0.civId) where u.pattern == "[] units gain the [] promotion" && conditionalsHold(u, state) {
            guard let now = heldUnit(held) else { return }
            if unitMatches(now, u.param(0)) { heldAddPromotion(held, u.param(1), isFree: true) }
        }
    }

    /// Unciv UnitManager.placeUnitNearTile, after the gaining triggers: `forEachMatchingUnique(LandUnitsCrossTerrainAfterUnitGained,
    /// unit.cache.state) { if (unit.matchesFilter(params[1])) { passThroughImpassableUnlocked = true; passableImpassables.add(params[0]) } }`
    /// - every placement counts (a city-state's gift, a free great person, a trigger, an upgrade), not only a unit built,
    /// bought or earned. The terrain is kept, not the unit: Unciv's crossing does not ask for the unique again.
    func landUnitsCrossTerrainAfterUnitGained(_ unit: Unit) {
        guard let ci = civIndex(unit.civId) else { return }
        for q in civUniques(unit.civId) where q.pattern == "Land units may cross [] tiles after the first [] is earned"
            && conditionalsHold(q, UniqueContext(civId: unit.civId, unit: unit)) && unitMatches(unit, q.param(1)) {
            civs[ci].passableImpassables.insert(q.param(0))
        }
    }

    /// Unciv UnitManager.getCivUnitsStartingAtNextDue, as addUnit and removeUnit rebuild `unitList` from it:
    /// `unitList.subList(nextPotentiallyDueAt, size) + unitList.subList(0, nextPotentiallyDueAt)`, then
    /// `nextPotentiallyDueAt = 0`. Only the human's "Next unit" button moves the index, so an AI's list never turns.
    /// Our civ's list is `units(of:)`, the global array filtered: the civ's units swap places among their own slots
    /// and the other civs' units stay where they are. `excluding`: a unit already handed to this civ that Unciv
    /// has not added to its list yet (a gifted carrier while its aircraft go first).
    /// Unciv 5.0.1 (3943b280b) "Moved unit cycling logic to UI": addUnit / removeUnit are `unitList.toMutableList()` plus
    /// the add / remove - the list is never turned and nextPotentiallyDueAt is gone, for the human too. The callers
    /// still mark where Unciv's addUnit / removeUnit run; there is nothing left to do here.
    func rotateCivUnitsToNextDue(_ civId: Int, excluding: Int? = nil) {
    }

    /// Unciv UnitManager.placeUnitNearTile, once the unit is on its tile (and, for an upgrade, has the old unit's
    /// statistics): the unit's own triggerable uniques, then TriggerUponGainingUnit (unit filter); depth-limited.
    /// `held`: the MapUnit placeUnitNearTile goes on with (the unit placed, or the destroyed one when an effect of its
    /// placement has already upgraded it away); by default the live unit under `unit.id`.
    func unitGainedTriggers(_ unit: Unit, held: HeldUnit? = nil) {
        guard triggerDepth < 3 else { return }
        triggerDepth += 1
        defer { triggerDepth -= 1 }
        // Unciv UnitManager.placeUnitNearTile: `triggerNotificationText = "due to gaining a [${unit.name}]"` (UnitManager.kt:112,
        // 123-126) - the effect's notification reads "{Gained [+168 Culture]}{ }{due to gaining a [Great Artist]}", and
        // getNotificationText gives none without it. Ours passed no text: RekMOD's "Gain [250] [Culture] <(modified by game
        // speed)> <upon gaining a [Great Artist] unit>" gave the culture silently (rek 400-500, Egypt t=407, 414, 497)
        let triggerText = "due to gaining a [\(unit.name)]"
        let h = held ?? hold(unit.id)
        triggerOwnUniquesOnGaining(unit, held: h, triggerText: triggerText)
        let ghost = isLive(h) ? nil : h
        // `civInfo.forEachTriggeredUnique(TriggerUponGainingUnit, unit.cache.state, ...)`: the civ's uniques only. Ours
        // added the unit's own, so a unit's "<upon gaining a [..] unit>" unique fired for itself, where Unciv's never does.
        // The filter is asked of the unit as it was placed (an upgrade its own unique made already stands in its place).
        // When that upgrade has replaced it, Unciv's `unit` is the destroyed MapUnit: the conditionals read it and the
        // effects act on it (UnitManager.kt:124-127) - those on its tile or city happen, those on the unit change that
        // destroyed object, not the new unit; the new unit's own placement already fired the civ's gaining triggers for itself. Ours aimed them at the new unit
        // by its id, so RekMOD's "[This unit] gains [10] XP <for [{Major} {AI player}] units> <on [King] difficulty>
        // <upon gaining a [all] unit>" gave a Turkish AI's Kuva-yi Milliye, become Infantry, its XP twice.
        triggerConditionalUniques(civId: unit.civId, unitId: ghost == nil ? unit.id : nil, ghost: ghost, unitUniques: false, triggerText: triggerText) { $0.pattern == "upon gaining a [] unit" && self.unitMatches(unit, $0.param(0)) }
    }

    /// Unciv UnitManager.placeUnitNearTile (UnitManager.kt:114-122):
    /// `for (unique in unit.getUniques().toList()) { if (unique.hasTriggerConditional() || unique.sourceObjectType ==
    /// UniqueTarget.Promotion || !unique.conditionalsApply(unit.cache.state)) continue; repeat(unique.getUniqueMultiplier(
    /// unit.cache.state)) { triggerUnique(unique, unit, triggerNotificationText) } }` - every unit gained (built, bought,
    /// given, upgraded) fires its own one-time effects: RekMOD's Burmese settler (Aahkyayhkya Sai) takes "[-1] population
    /// [in this city]" from the city it is born in, the Turkish Kuva-yi Milliye "[This Unit] upgrades for free", the
    /// Macedonian Hetairoi "[This Unit] gains [15] XP <starting from the [Medieval era]>". Ours fired none of them.
    /// `getUniques()` is the unit's UniqueMap - its base unit's rulesetUniqueObjects (its own, the global unitUniques, its
    /// type's), then its promotions' and statuses' (both Promotion-sourced, skipped) - walked as the HashMap of
    /// placeholder texts walks them. "[] gets a name from the [] group" is left out: ours names the unit before placing it
    /// (spawnUnit), and that naming waits for a decision of its own.
    /// `held`: the MapUnit the loop goes on with - it stays the same object when one of these effects upgrades it away.
    private func triggerOwnUniquesOnGaining(_ unit: Unit, held: HeldUnit, triggerText: String) {
        let own = unit.def.rulesetUniqueObjects
        guard !own.isEmpty else { return }
        var last = unit
        var keys: [String] = [], seen = Set<String>()
        for u in unit.promotionUniques where seen.insert(u.pattern).inserted { keys.append(u.pattern) }   // the map's keys, promotions' included
        var groups: [String: [Unique]] = [:]
        for u in own { groups[u.pattern, default: []].append(u) }
        let ordered = (keys.count > 1 ? javaHashMapOrder(keys) : keys).flatMap { groups[$0] ?? [] }
        for u in ordered where u.pattern != "[] gets a name from the [] group" && !hasTriggerConditional(u) {
            // getTriggerFunction: a `<for [n] turns>` unique of any type becomes a TemporaryUnique of the civ; otherwise
            // only the Triggerable / UnitTriggerable types do anything (`else -> null`)
            guard u.timedTurns != nil || isTriggerableUniqueType(u) else { continue }
            // unit.cache.state: the unit as the effects before this one left it - or, once one of them ("[This Unit]
            // upgrades for free") has replaced it, the destroyed MapUnit the loop goes on with: the rest of its own
            // effects read it and act on it - Kuva-yi Milliye's, not the Infantry's
            // (a unit an earlier effect destroyed outright is read as that effect left it)
            if let now = heldUnit(held) { last = now }
            let state = UniqueContext(civId: last.civId, unit: last, tile: map[last.coord])
            guard conditionalsHold(u, state) else { continue }
            for one in multiplied([u], state) {
                if !isLive(held) {
                    triggerUniques([one], civId: unit.civId, cityId: nil, ghost: held, triggerText: triggerText, tile: heldUnit(held)?.coord ?? last.coord)
                } else {
                    // triggerUnique(unique, unit): tile = unit.currentTile, which a unit an earlier effect removed still has
                    triggerUniques([one], civId: unit.civId, cityId: nil, unitId: unit.id, triggerText: triggerText, tile: self.unit(unit.id)?.coord ?? last.coord)
                }
            }
        }
    }

    /// A unique of a type Unciv's getTriggerFunction acts on: one declared for Triggerable or UnitTriggerable objects, or for
    /// a target inheriting from either (Unique.isTriggerable, Unique.kt:38-42: `canAcceptUniqueTarget`, not equality).
    private func isTriggerableUniqueType(_ u: Unique) -> Bool {
        UniqueTypeInfo.byPlaceholder[u.pattern]?.targets.contains { $0.canAccept(.triggerable) || $0.canAccept(.unitTriggerable) } ?? false
    }

    // MARK: unit orders
    /// Unciv `unit.automated = on` - the flag alone, the action (our order) left as it is
    func setAutomated(unitId: Int, _ on: Bool = true) {
        guard let ui = unitIndex(unitId) else { return }
        units[ui].automated = on
        if !on && units[ui].order == .automate { units[ui].order = .none }
    }
    func setOrder(unitId: Int, _ order: UnitOrder) {
        guard let ui = unitIndex(unitId) else { return }
        units[ui].order = order
        // Unciv keeps being set up in the same `action` field (isSetUpForSiege: `action == SetUp`), so Sleep, Fortify
        // (fortify()), Guard, Explore and a move order each overwrite it: a set-up unit that sleeps must set up again.
        switch order {
        case .sleep, .sleepUntilHealed, .fortify, .fortifyUntilHealed, .guardPost, .explore, .moveTo: units[ui].isSetUp = false
        default: break
        }
        if case .build(let imp) = order {
            var tile = map[units[ui].coord]!
            if tile.improvementInProgress != imp {
                tile.improvementInProgress = imp
                tile.queuedImprovement = nil; tile.queuedImprovementTurns = 0
                payImprovementStockpileCosts(imp, unit: units[ui])   // Unciv Tile.startWorkingOnImprovement
                tile.improvementTurnsLeft = imp == "Repair" ? repairTurns(units[ui]) : improvementBuildTurns(imp, unit: units[ui])   // Unciv Tile.queueImprovement: god mode = 1 turn
                map[units[ui].coord] = tile
            }
            // Unciv Tile.startWorkingOnImprovement (and ImprovementPickerScreen.accept and
            // WorkerAutomation.startWorkOnCurrentTile) spends no movement when work starts. We used to
            // spend it, which failed UnitTurnManager.endTurn's "works if it has movement left" test on the
            // first turn, so every improvement finished a turn late.
        }
    }

    /// Unciv ImprovementPickerScreen.accept(removal, improvement): start the removal and queue the improvement after it
    /// (nothing is queued when that removal is already in progress).
    func setOrderWithQueuedImprovement(unitId: Int, first: String, then second: String) {
        guard let u = unit(unitId) else { return }
        let alreadyInProgress = map[u.coord]?.improvementInProgress == first
        setOrder(unitId: unitId, .build(first))
        guard !alreadyInProgress, let u2 = unit(unitId) else { return }
        map[u2.coord]?.queuedImprovement = second
        let turns = settings.godMode ? 1 : improvementBuildTurns(second, unit: u2)   // worked out before the write: `map[..]?.x = f()` evaluates f with `map` held for writing
        map[u2.coord]?.queuedImprovementTurns = turns
    }

    /// Unciv Tile.stopWorkingOnImprovement ("Cancel improvement order"): the improvement queue is cleared.
    func stopWorkingOnImprovement(at c: HexCoord) {
        map[c]?.improvementInProgress = nil; map[c]?.improvementTurnsLeft = 0
        map[c]?.queuedImprovement = nil; map[c]?.queuedImprovementTurns = 0
        for i in units.indices where units[i].coord == c { if case .build = units[i].order { units[i].order = .none } }
    }

    /// Unciv MapUnit.disband: the aircraft it carries stay in a city or fly to the first tile within twice their
    /// range they can move to (disbanded when out of fuel or nowhere to go), then destroy(); inside our own
    /// borders the civ gets BaseUnit.getDisbandGold back, and a civ left with nothing is destroyed.
    func disband(unitId: Int) {
        guard let u = unit(unitId) else { return }   // Safeguard against running on already destroyed instances
        // evacuation of transported units before disbanding, if possible
        let carried = carrierCapacity(u) > 0
            ? units.filter { $0.id != unitId && $0.coord == u.coord && $0.isTransported && canBeCarried($0, by: u) }.map { $0.id }
            : []
        for pid in carried {
            guard let p = unit(pid) else { continue }
            // if we disbanded a unit carrying other units in a city, the carried units can still stay in the city
            if map[u.coord]?.isCityCenter == true && canMoveTo(p, u.coord) {
                if let pi = unitIndex(pid) { units[pi].isTransported = false }
                continue
            }
            // if no "fuel" to escape, should be disbanded as well
            if Float(p.movementLeft) < Float(GameState.minimumMovementEpsilon) { disband(unitId: pid); continue }
            // let's find closest city or another carrier where it can be evacuated
            if let to = map.tilesWithin(p.coord, radius: airRange(p) * 2).first(where: { $0 != u.coord && canMoveTo(p, $0) }) {
                moveToTile(pid, to)
            } else {
                disband(unitId: pid)
            }
        }
        destroyUnit(unitId)
        // Unciv: if (currentTile.getOwner() == civ) civ.addGold(baseUnit.getDisbandGold(civ))
        if map[u.coord]?.ownerCivId == u.civId { addGold(u.civId, disbandGold(u.def, civId: u.civId)) }
        if let c = civ(u.civId), c.isAlive, isDefeated(c) { destroyCiv(c.id) }   // civ.destroy()
    }

    /// Unciv City.getMaxHealth: 200 + the buildings' city health
    func cityMaxHealth(_ city: City) -> Int { City.maxHealth + city.builtBuildingObjects.reduce(0) { $0 + (rs.buildings[$1]?.cityHealth ?? 0) } }   // getBuiltBuildings()

    /// Cities (other than the capital) linked to the capital by roads, or by harbours across water.
    /// A tile is blockaded when an enemy military unit stands on it, or it is water next to an enemy warship.
    func isBlockaded(_ c: HexCoord, for civId: Int) -> Bool {
        guard let owner = map[c]?.ownerCivId else { return false }   // Unciv Tile.isBlockaded: an unowned tile is never blockaded
        // Unciv: the tile's own military unit decides alone - ours or a neutral one unblocks it, an enemy blocks
        // it - and only an empty tile goes on to the neighbours. Ours checked the neighbours under our own
        // unit too (t_45 turn 90, tile buying on: a Byzantine dromon stood on Nicaea's -1,-7, an enemy ship lay
        // beside it, and Nicaea lost the tile the reference kept working).
        if let unit = units(at: c).first(where: { $0.isMilitary && !$0.def.isAir }) { return unit.civId != owner && areAtWar(owner, unit.civId) }
        guard map[c]?.isWater == true else { return false }
        // enemy military units on adjacent water tiles, not embarked
        return map.neighbors(of: c).contains { n in
            guard map[n]?.isWater == true, let u = units(at: n).first(where: { $0.isMilitary && !$0.def.isAir }) else { return false }
            return u.civId != owner && areAtWar(owner, u.civId) && !isEmbarked(u)
        }
    }

    /// A coastal city is blockaded when every adjacent water tile is blockaded.
    func isCityBlockaded(_ city: City) -> Bool {
        let water = map.neighbors(of: city.coord).filter { map[$0]?.isWater == true }
        return !water.isEmpty && water.allSatisfy { isBlockaded($0, for: city.civId) }
    }

    /// Unciv CityTurnManager: We Love The King Day. The ResourceDemand cooldown (15+rand10 turns, +10 for a new capital) picks a luxury the
    /// civ lacks that exists on the map and is not near the city; owning it starts a 20×speed celebration, whose end demands a new one.
    /// Unciv CityTurnManager.startTurn: `if (!hasFlag(WeLoveTheKing)) tryWeLoveTheKing()`, then nextTurnFlags - the
    /// resistance countdown included.
    func updateDemands(cityId: Int) {
        guard let ci = cityIndex(cityId) else { return }
        let civId = cities[ci].civId
        // tryWeLoveTheKing
        if cities[ci].wltkdTurns == 0, !cities[ci].demandedResource.isEmpty, (resourceCounts(civId)[cities[ci].demandedResource] ?? 0) > 0 {
            cities[ci].wltkdTurns = Int((20 * speed.modifier).rounded()) + 1
            cities[ci].resourceDemandCooldown = -1
            notify(civId, "Because they have [\(cities[ci].demandedResource)], the citizens of [\(cities[ci].name)] are celebrating We Love The King Day!", category: .General, icons: ["City", "Happiness"], actions: [.location(cities[ci].coord), .city(cities[ci].coord)])   // CityAction.withLocation
        }
        // nextTurnFlags: `for (flag in city.flagsCountdown.keys.toList())` - a HashMap<String, Int>, so the flags come in
        // bucket order, Resistance (0), WeLoveTheKing (10), ResourceDemand (11), and only the flags present when the
        // walk starts are counted down (a ResourceDemand set by the celebration's end waits for the next turn).
        let hasResistance = cities[ci].resistanceTurns > 0
        let hasWeLoveTheKing = cities[ci].wltkdTurns > 0
        let hasResourceDemand = cities[ci].resourceDemandCooldown >= 0
        if hasResistance {
            cities[ci].resistanceTurns -= 1
            if cities[ci].resistanceTurns == 0 {
                cities[ci].shouldReassignPopulation = true
                notify(civId, "The resistance in [\(cities[ci].name)] has ended!", category: .General, icons: ["StatIcons/Resistance"], actions: [.location(cities[ci].coord), .city(cities[ci].coord)])   // CityAction.withLocation
            }
        }
        if hasWeLoveTheKing {
            cities[ci].wltkdTurns -= 1
            if cities[ci].wltkdTurns == 0 {
                notify(civId, "We Love The King Day in [\(cities[ci].name)] has ended.", category: .General, icons: ["City"], actions: [.location(cities[ci].coord), .city(cities[ci].coord)])
                demandNewResource(cityIndex: ci)
            }
        }
        if hasResourceDemand {
            if cities[ci].resourceDemandCooldown > 0 { cities[ci].resourceDemandCooldown -= 1 }
            if cities[ci].resourceDemandCooldown == 0 {
                cities[ci].resourceDemandCooldown = -1
                if cities[ci].wltkdTurns == 0 { demandNewResource(cityIndex: ci) }
            }
        }
    }

    /// Unciv CityTurnManager.startTurn, last: "Seed resource demand countdown" -
    /// `if (demandedResource == "" && !hasFlag(ResourceDemand)) setWltkResourceDemandCooldown(true)`.
    func seedResourceDemand(cityId: Int) {
        guard let ci = cityIndex(cityId) else { return }
        if cities[ci].demandedResource.isEmpty && cities[ci].resourceDemandCooldown < 0 { setWltkResourceDemandCooldown(cityIndex: ci, isNewCity: true) }
    }

    private func setWltkResourceDemandCooldown(cityIndex ci: Int, isNewCity: Bool) {
        // Unciv CityTurnManager.kt:74-76: `city.state.stateBasedRandom("CityTurnManager.setWltkResourceDemandCooldown")`, `15 + rng.nextInt(10)`
        var g = stateBasedRandom("CityTurnManager.setWltkResourceDemandCooldown", city: cities[ci])
        var duration = 15 + g.nextInt(below: 10)
        if isNewCity && cities[ci].isCapital { duration += 10 }
        if let w = ProcEnv["WLTK_CITY"], cities[ci].name == w {
            print("WLTKE t=\(turn) \(cities[ci].name) setCooldown new=\(isNewCity) dur=\(duration) id=\(cities[ci].uncivId) hash=\(contextHash(UniqueContext(civId: cities[ci].civId, city: cities[ci], tile: map[cities[ci].coord]))) cities=\(cities(of: cities[ci].civId).count)")
        }
        // Unciv City.setFlag(flag, amount, adjustWithGameSpeed = true): the ResourceDemand countdown is
        // `(amount * speed.modifier).roundToInt()`, and CityTurnManager passes `true` for it. We stored the
        // raw draw. Measured on `fresh`, Sparta: both engines drew the same 22 from the same seed, Unciv put
        // 15 on the flag and we put 22, so Unciv demanded its luxury seven turns before we did and was
        // celebrating (+25% food) through the turns we were not.
        cities[ci].resourceDemandCooldown = Int((Double(duration) * speed.modifier).rounded())
    }

    private func demandNewResource(cityIndex ci: Int) {
        let city = cities[ci]
        let onMap = map.resourceObjects()   // Unciv `it in city.tileMap.resourceObjects`: the lazy set, not the live map
        let nearby = Set(map.tilesWithin(city.coord, radius: rs.constants.cityWorkRange).compactMap { map[$0]?.resource })
        let candidatesUnordered = rs.resources.values.filter {
            $0.resourceType == "Luxury" && !$0.uniques.contains("Can only be created by Mercantile City-States") && $0.name != city.demandedResource && onMap.contains($0.name) && !nearby.contains($0.name)
        }
        // Unciv iterates `ruleset.tileResources.values` - the JSON's own order - and picks by index with
        // `randomOrNull(rng)`. Sorting by name here drew the same index out of a differently ordered list.
        let order = Dictionary(uniqueKeysWithValues: rs.resourceOrder.enumerated().map { ($1, $0) })
        let candidates = candidatesUnordered.sorted { (order[$0.name] ?? Int.max) < (order[$1.name] ?? Int.max) }
        let owned = resourceCounts(city.civId)
        let missing = candidates.filter { (owned[$0.name] ?? 0) <= 0 }
        // Unciv CityTurnManager.kt:133: `city.state.stateBasedRandom("CityTurnManager.demandNewResource")` - both choices from the SAME generator.
        var g = stateBasedRandom("CityTurnManager.demandNewResource", city: city)
        if missing.isEmpty { cities[ci].demandedResource = g.pick(candidates)?.name ?? ""; return }   // hooray happy day forever!
        cities[ci].demandedResource = g.pick(missing)?.name ?? ""
        setWltkResourceDemandCooldown(cityIndex: ci, isNewCity: false)
        if !cities[ci].demandedResource.isEmpty { notify(city.civId, "[\(city.name)] demands [\(cities[ci].demandedResource)]!", category: .General, icons: ["City", "ResourceIcons/" + cities[ci].demandedResource], actions: [.location(city.coord), .overview("Resources", "")]) }
    }

    /// The civ's own cities, other than the capital, in the stored connection map (live until the first update).
    func connectedCities(_ civId: Int) -> [City] {
        guard let cap = capital(of: civId) else { return [] }
        let connected = Set(civ(civId)?.citiesConnectedToCapital ?? findCitiesConnectedToCapital(civId))
        return cities(of: civId).filter { $0.id != cap.id && connected.contains($0.id) }
    }

    /// Unciv Civilization.isCapitalConnectedToCity: `cache.citiesConnectedToCapitalToMediums.keys.contains(city)` - the
    /// STORED map, which reaches other civs' cities too (a city-state capital counts), and holds the capital itself.
    func isCapitalConnected(to city: City, civId: Int) -> Bool {
        (civ(civId)?.citiesConnectedToCapital ?? findCitiesConnectedToCapital(civId)).contains(city.id)
    }

    /// Unciv City.isConnectedToCapital() (City.kt:237): `this in civ.cache.citiesConnectedToCapitalToMediums` - the
    /// OWNER's stored map (the capital is in it as the finder's Start; empty until the owner's first update). A city
    /// that has just changed hands (moveToCiv) is connected at once if the new owner's last update reached it through
    /// open borders (CapitalConnectionsFinder.kt:36). City.connectedToCapital is Unciv's saved connectedToCapitalStatus
    /// (City.kt:180), rewritten only by updateCitiesConnectedToCapital (CivInfoTransientCache.kt:318-319).
    func cityIsConnectedToCapital(_ city: City) -> Bool {
        civ(city.civId)?.citiesConnectedToCapital?.contains(city.id) ?? false
    }

    /// Unciv CapitalConnectionsFinder.find: every city whose borders we may enter is a node on the route.
    /// `useHarbours: false` answers Unciv's Road and Railroad mediums alone. A harbour hop carries a trade route
    /// but no road, so the worker AI - which asks where roads are still needed - must not count it as one.
    func capitalConnectionReach(_ civId: Int, useHarbours: Bool = true) -> Set<HexCoord> {
        guard let cap = capital(of: civId) else { return [] }
        var reached: Set<HexCoord> = [cap.coord]
        var frontier = [cap.coord]
        let reachableCities = cities.filter { $0.civId == civId || mayCrossOwner($0.civId, for: civId) }
        let cityCoords = Set(reachableCities.map { $0.coord })
        let forestRoads = forestsConnectCities(civId)
        // Unciv CapitalConnectionsFinder: roads carry a trade route only once their technology is researched
        let roadsUsable = rs.improvements["Road"]?.techRequired.map { civ(civId)?.techs.contains($0) == true } ?? true
        func mayCross(_ owner: Int?) -> Bool {
            guard let owner, owner != civId else { return true }
            return mayCrossOwner(owner, for: civId)
        }
        // Unciv links harbours through water, so label the bodies of water once and compare them
        var waterBody: [HexCoord: Int] = [:]
        var bodies = 0
        for t in map.tiles where t.isWater && waterBody[t.coord] == nil {
            bodies += 1
            waterBody[t.coord] = bodies
            var queue = [t.coord]
            while let c = queue.popLast() {
                for n in map.neighbors(of: c) where waterBody[n] == nil && map[n]?.isWater == true { waterBody[n] = bodies; queue.append(n) }
            }
        }
        func harbourWaters(_ c: HexCoord) -> Set<Int> { Set(map.neighbors(of: c).compactMap { waterBody[$0] }) }
        func hasHarbour(_ c: City) -> Bool { c.buildings.contains { rs.buildings[$0]?.uniques.contains("Connects trade routes over water") == true || $0 == "Docks" } }
        // Unciv CapitalConnectionsFinder.checkHarbor: the BFS may START at any reached city with a harbour...
        let harbourSources = Set(reachableCities.filter(hasHarbour).map { $0.coord })
        // ...but its cityFilter is `city.civ == civInfo && city.containsHarbor() && !city.isBlockaded()`,
        // so only our own unblockaded harbours are actually reached over water.
        let harbourCities = Set(reachableCities.filter { c in c.civId == civId && !isCityBlockaded(c) && hasHarbour(c) }.map { $0.coord })
        while let cur = frontier.popLast() {
            for n in map.neighbors(of: cur) where !reached.contains(n) {
                guard let t = map[n] else { continue }
                guard mayCross(t.ownerCivId) else { continue }
                if (roadsUsable && t.roads && !t.roadPillaged) || cityCoords.contains(n) || (forestRoads && tileIsFriendlyForestRoad(t, civId: civId)) { reached.insert(n); frontier.append(n) }
            }
            // Unciv CapitalConnectionsFinder: a harbour reaches the harbours that sit on the same body of water
            if useHarbours, harbourSources.contains(cur) {
                let ours = harbourWaters(cur)
                for h in harbourCities where !reached.contains(h) && !ours.isDisjoint(with: harbourWaters(h)) { reached.insert(h); frontier.append(h) }
            }
        }
        return reached
    }

    /// Unciv: the route may pass through our own land, an open-borders partner, or a city-state we are not fighting.
    func mayCrossOwner(_ owner: Int, for civId: Int) -> Bool {
        if owner == civId { return true }
        guard let other = civ(owner), !other.isBarbarian, !areAtWar(civId, owner) else { return false }
        return other.isCityState || hasOpenBorders(civId, in: owner)
    }

    /// Unciv City.destroyCity, in its order: the aircraft in the centre, the spies (before the tiles are let go),
    /// every tile relinquished through relinquishOwnership (each one updating the owner's tiles and the city's
    /// stats), the capital moved on WHILE the city is still in the list, then the city leaves the list, the centre
    /// becomes City ruins and the units that may not stay there are moved off. The notification belongs to the
    /// caller (the razing turn says "razed to the ground", a destroying unit "We have destroyed").
    func destroyCity(cityId: Int, overrideSafeties: Bool = false) {
        guard let ci0 = cityIndex(cityId) else { return }
        // Original capitals and holy cities cannot be destroyed, unless captured by a one-city-challenger.
        if !canBeDestroyed(cities[ci0]) && !overrideSafeties { return }
        let city = cities[ci0]
        for u in units(at: city.coord) where u.def.isAir { destroyUnit(u.id) }   // Destroy planes stationed in city
        spiesFlee(fromCity: cityId, cityName: city.name, reason: .destroyed)   // removeAllPresentSpies(CityDestroyed)
        for t in uncivTileWalk(city) {
            if t != city.coord { relinquishOwnership(cityId: cityId, t); continue }
            // The centre goes through relinquishOwnership in its place in the walk, as every other tile does; ours
            // refuses the centre (a standing city never lets it go), so its steps run here: the tile leaves the
            // city, any city of the civ working it places that citizen again, the marker goes, the owner is
            // cleared, then updateOurTiles and the city's stats - which from here on count no centre.
            guard let cc = cityIndex(cityId) else { continue }
            let civId = cities[cc].civId
            cities[cc].tilesWithoutItem(t, walk: uncivTileWalk(cities[cc]))   // `city.tiles = city.tiles.withoutItem(tile.position)`
            for other in cities(of: civId) where other.workedTiles.contains(t) {
                stopWorkingTile(cityId: other.id, t)
                assignWorkers(cityId: other.id, onlyFreePopulation: true, why: "destroyCity")
            }
            removeCreatesOneImprovementMarker(at: t, owningCityId: cityId)
            map[t]?.ownerCivId = nil; map[t]?.workingCityId = nil
            if map[t]?.roads == true { map[t]?.roadOwner = nil }   // Tile.setOwningCity(null): "Razing City! Remove owner"
            updateOurTiles(civId)
            invalidateHappiness(civId)
            updateCityStats(cityId, reason: "destroyCity")
            recordRelinquishOwnership(t)   // relinquishOwnership's last step (CityExpansionManager.kt:172)
        }
        guard let ci = cityIndex(cityId) else { return }
        // A worked tile can belong to a neighbouring city; Unciv derives "worked" from the cities still in play, so
        // once this one is gone nothing it worked stays taken. Ours kept the id: Kagoshima never saw Kyoto's iron.
        for t in cities[ci].workedTiles where map[t]?.workingCityId == cityId { map[t]?.workingCityId = nil }
        // Move the capital if destroyed - before the city leaves the list (a puppet may be annexed, see Unciv #8337)
        if cities[ci].isCapital { moveCapitalToNextLargest(civId: city.civId, oldCapital: nil) }
        guard let cx = cityIndex(cityId) else { return }
        destroyedCitySnapshots[cityId] = cities[cx]   // a razed City object others still hold (a combatant, a religion end of turn)
        unregisterCity(cityId)   // civ.cities -= city
        cities.remove(at: cx)
        map[city.coord]?.cityId = nil
        if rs.improvements["City ruins"] != nil { map[city.coord]?.improvement = "City ruins" }
        // Edge case: a water unit in a razed city has to return to the water
        for u in units(at: city.coord) where !canPassThrough(u, u.coord) { teleportToClosestMoveableTile(u.id) }
        updateProximityAfterDestroying(city.civId)   // Unciv destroyCity: "Update proximity rankings for all civs"
        invalidateHappiness()
    }

    /// Unciv City.canBeDestroyed: capitals and holy cities only with the "Allow raze capital" / "Allow raze holy city" mod options.
    func canRaze(_ city: City) -> Bool {
        guard !city.razing, !settings.noCityRazing else { return false }   // Unciv City.canBeDestroyed
        let allowRazeCapital = rs.modOptionUniques.contains { $0.pattern == "Allow raze capital" }
        if city.isOriginalCapital && !allowRazeCapital { return false }
        if city.isCapital && !allowRazeCapital { return false }
        if city.isHolyCity && !rs.modOptionUniques.contains(where: { $0.pattern == "Allow raze holy city" }) { return false }
        return true
    }

    /// Unciv TileImprovement.getTurnsToBuild (TileImprovement.kt:39-43): "Can build [] improvements at a []% rate" from
    /// `unit.getMatchingUniques(ImprovementTimeIncrease, GameContext(civ, unit), checkCivInfoUniques = true)` - the
    /// conditionals (difficulty, tile, civ filter) hold in the unit's context - summed into one percentage.
    func improvementRateIncrease(_ unit: Unit, _ imp: String) -> Double {
        let sum = unitMatchingUniques(unit, "Can build [] improvements at a []% rate", checkCivInfoUniques: true)
            .filter { improvementMatches(imp, $0.param(0)) }
            .reduce(0.0) { $0 + $1.double(1) }
        return Double(Float(1 + sum / 100))   // Unciv sumOf { toDouble() }.toFloat().toPercent()
    }

    /// Unciv TileImprovement.getTurnsToBuild (TileImprovement.kt:39-40): "[]% construction time for [] improvements"
    /// in the unit's context, checkCivInfoUniques = true.
    func improvementTimeUniques(_ unit: Unit, _ imp: String) -> [Unique] {
        unitMatchingUniques(unit, "[]% construction time for [] improvements", checkCivInfoUniques: true).filter { improvementMatches(imp, $0.param(1)) }
    }

    /// Unciv City.annexCity → CityConquestFunctions.annexCity
    func annex(cityId: Int) { annexCity(cityId: cityId) }


    func setRazing(cityId: Int, _ on: Bool) { guard !settings.noCityRazing || !on else { return }; if let ci = cityIndex(cityId) { cities[ci].razing = on } }
}


/// Unciv CityScreenConstructionMenu actions: reorder queues, add/remove in every city, and disable constructions per city or empire-wide.
extension GameState {
    private func candidateCities(_ civId: Int) -> [City] { cities(of: civId).filter { !$0.isPuppet && $0.resistanceTurns == 0 && !$0.razing } }

    func queueIndex(cityId: Int, of p: Production) -> Int? { city(cityId)?.productionQueue.firstIndex(of: p) }
    /// Unciv CityConstructions.constructionQueue: the current construction is entry 0
    func combinedQueue(_ city: City) -> [Production] { (city.currentProduction.map { [$0] } ?? []) + city.productionQueue }
    func setCombinedQueue(_ ci: Int, _ list: [Production]) {
        cities[ci].currentProduction = list.first
        cities[ci].productionQueue = Array(list.dropFirst())
    }
    /// Unciv CityConstructions.canAddToQueue: room left (queueMaxSize 10 including the current entry and a trailing
    /// perpetual), buildable, a building only once
    func canAddToQueue(_ p: Production, in city: City) -> Bool {
        let list = combinedQueue(city)
        guard !isQueueFull(city), canProduce(p, in: city) else { return false }
        if case .building = p, list.contains(p) { return false }
        return true
    }
    /// Unciv CityConstructions.isQueueFull: `constructionQueue.size >= queueMaxSize` - the perpetual entry counts
    func isQueueFull(_ city: City) -> Bool { combinedQueue(city).count + (city.convertProductionTo.isEmpty ? 0 : 1) >= 10 }
    /// Unciv CityConstructions.canAddToQueue for a PerpetualConstruction: room left and isBuildable - a stat conversion
    /// the civ may use in this city (StatConversion.isBuildable), or Idle, which always is
    func canAddPerpetualToQueue(_ name: String, in city: City) -> Bool {
        !isQueueFull(city) && (name == City.idleConstruction || productionConversions(for: city.civId, city: city).contains(name))
    }
    /// Unciv CityConstructions.addToQueue(construction) for a PerpetualConstruction: an empty or idle queue starts it, a
    /// trailing perpetual is replaced, otherwise it goes last - ours is convertProductionTo in every case; the player set it
    func addPerpetualToQueue(cityId: Int, _ name: String) {
        guard let ci = cityIndex(cityId), canAddPerpetualToQueue(name, in: cities[ci]) else { return }
        cities[ci].convertProductionTo = name
        cities[ci].currentConstructionIsUserSet = true
    }
    /// Unciv CityConstructions.addToQueue(construction, addToTop): an empty or idle queue starts it (setCurrentConstruction
    /// replaces Idle's "Nothing"), addToTop makes it the current construction, otherwise it goes last - before a trailing
    /// perpetual, which ours keeps in convertProductionTo; the player set it either way
    func addToQueue(cityId: Int, _ p: Production, addToTop: Bool = false) {
        guard let ci = cityIndex(cityId), canAddToQueue(p, in: cities[ci]) else { return }
        var list = combinedQueue(cities[ci])
        if list.isEmpty {
            if cities[ci].convertProductionTo == City.idleConstruction { cities[ci].convertProductionTo = "" }   // isQueueEmptyOrIdle -> setCurrentConstruction
            setProduction(cityId: cityId, p)
        } else {
            if addToTop { list.insert(p, at: 0) } else { list.append(p) }
            setCombinedQueue(ci, list)
        }
        cities[ci].currentConstructionIsUserSet = true
    }
    /// Unciv CityConstructions.canPlaceCreateOneImprovementOn: one of this city's tiles within its work range, not the
    /// centre, not already claimed by a CreatesOneImprovement construction, and the improvement can be built there
    func canPlaceCreateOneImprovementOn(_ improvement: String, _ c: HexCoord, city: City) -> Bool {
        guard let t = map[c], city.tiles.contains(c), c.distance(to: city.coord) <= rs.constants.cityWorkRange else { return false }
        return !t.isCityCenter && !isMarkedForCreatesOneImprovement(c) && canBuildCreatedImprovement(city, c, improvement)
    }
    /// The improvement a "Creates a [] improvement on a specific tile" building makes for this civ - Unciv
    /// Building.getImprovementToCreate(ruleset, civInfo) (Building.kt:555-575): the first such unique's name, null when
    /// the ruleset has no improvement of that name, then civInfo.getEquivalentTileImprovement - a civ with its own
    /// unique improvement replacing it marks and places that one.
    func improvementToCreate(_ p: Production, civId: Int) -> String? {
        guard case .building(let b) = p,
              let name = rs.buildings[b]?.uniqueObjects.first(where: { $0.pattern == "Creates a [] improvement on a specific tile" })?.param(0),
              rs.improvements[name] != nil else { return nil }
        return equivalentTileImprovement(civId, name)
    }
    /// Unciv CityView.tryAddToQueueWithTile → CityConstructions.addToQueue(construction, tile) (CityConstructions.kt:924-967):
    /// `if (!canAddToQueue(construction)) return`, then markTileForCreatesOneImprovement - nothing to mark when one of the
    /// city's tiles is already marked for the improvement, else the tile must take the marker (Unciv `require`s it) - and
    /// the building is queued.
    func addToQueueWithTile(cityId: Int, _ p: Production, tile: HexCoord) {
        guard let ci = cityIndex(cityId), canAddToQueue(p, in: cities[ci]), let imp = improvementToCreate(p, civId: cities[ci].civId) else { return }
        if tileForImprovement(cities[ci], imp) == nil {
            guard tryPlaceCreateOneImprovementMarker(cityIndex: ci, imp, tile) else { return }
        }
        addToQueue(cityId: cityId, p)
    }
    /// Unciv CityConstructions.getTileForImprovement (CityConstructions.kt:1112-1113): the first of the city's tiles, in
    /// its HashSet walk, marked for the improvement
    func tileForImprovement(_ city: City, _ improvement: String) -> HexCoord? {
        uncivTileWalk(city).first { isMarkedForCreatesOneImprovement($0, improvement) }
    }
    /// Unciv CityConstructions.tryPlaceCreateOneImprovementMarker (CityConstructions.kt:893-905): already this city's
    /// marker for the improvement - true; another city's tile is a `check` failure there (false here); otherwise
    /// canPlaceCreateOneImprovementOn decides and the tile is marked.
    func tryPlaceCreateOneImprovementMarker(cityIndex ci: Int, _ improvement: String, _ c: HexCoord) -> Bool {
        guard cities.indices.contains(ci) else { return false }
        let own = owningCity(c)?.id == cities[ci].id
        if own && isMarkedForCreatesOneImprovement(c, improvement) { return true }
        guard own, canPlaceCreateOneImprovementOn(improvement, c, city: cities[ci]) else { return false }
        markForCreatesOneImprovement(at: c, improvement)
        return true
    }
    /// Unciv CityConstructions.removeImprovementForBuilding (CityConstructions.kt:474-478): the building's improvement's
    /// marker in this city goes, the construction is left to the caller
    func removeImprovementForBuilding(cityIndex ci: Int, _ p: Production) {
        guard cities.indices.contains(ci), let imp = improvementToCreate(p, civId: cities[ci].civId),
              let t = tileForImprovement(cities[ci], imp) else { return }
        removeCreatesOneImprovementMarker(at: t, removeConstruction: false)
    }
    /// Unciv CityConstructions.validateCreatesOneImprovementMarkers (CityConstructions.kt:412-430): each of the city's
    /// marked tiles whose improvement no queued building creates loses its marker.
    func validateCreatesOneImprovementMarkers(cityId: Int) {
        guard let ci = cityIndex(cityId) else { return }
        let marked = uncivTileWalk(cities[ci]).filter { isMarkedForCreatesOneImprovement($0) }
        if marked.isEmpty { return }
        let inQueue = Set(combinedQueue(cities[ci]).compactMap { improvementToCreate($0, civId: cities[ci].civId) })
        for t in marked where !inQueue.contains(map[t]?.improvementInProgress ?? "") {
            removeCreatesOneImprovementMarker(at: t, removeConstruction: false)
        }
    }
    /// Unciv CityConstructions.removeCreateOneImprovementConstruction (CityConstructions.kt:1089-1105): after a marker
    /// was cleared from outside (pillage, a lost tile), the first queued building creating that improvement leaves the
    /// queue; an emptied queue becomes Idle, not the player's choice.
    func removeCreateOneImprovementConstruction(cityId: Int, _ improvement: String) {
        guard let ci = cityIndex(cityId) else { return }
        var list = combinedQueue(cities[ci])
        guard let k = list.firstIndex(where: { improvementToCreate($0, civId: cities[ci].civId) == improvement }) else { return }
        list.remove(at: k)
        setCombinedQueue(ci, list)
        if list.isEmpty && cities[ci].convertProductionTo.isEmpty {
            cities[ci].convertProductionTo = City.idleConstruction
            cities[ci].currentConstructionIsUserSet = false
        } else {
            cities[ci].currentConstructionIsUserSet = true
        }
        if GameState.evlogOn { EvLog.flushProduction() }   // evProdCheck
    }
    /// Unciv CityConstructions.chooseNextConstruction's tail (CityConstructions.kt:867-874): an improvement-creating
    /// building chosen with no marked tile for its improvement gets Automation.getTileForConstructionImprovement's tile
    func autoMarkCreatesOneImprovement(cityId: Int) {
        guard let ci = cityIndex(cityId), let p = cities[ci].currentProduction, case .building = p,
              let imp = improvementToCreate(p, civId: cities[ci].civId), tileForImprovement(cities[ci], imp) == nil,
              let t = tileForConstructionImprovement(cities[ci], imp) else { return }
        _ = tryPlaceCreateOneImprovementMarker(cityIndex: ci, imp, t)
    }
    /// Unciv CityConstructions.moveEntryToTop (combined index)
    func moveQueueEntryToTop(cityId: Int, index: Int) {
        guard let ci = cityIndex(cityId) else { return }
        var list = combinedQueue(cities[ci])
        guard index > 0, index < list.count else { return }
        let p = list.remove(at: index); list.insert(p, at: 0)
        setCombinedQueue(ci, list)
    }
    /// Unciv CityConstructions.moveEntryToEnd (combined index)
    func moveQueueEntryToEnd(cityId: Int, index: Int) {
        guard let ci = cityIndex(cityId) else { return }
        var list = combinedQueue(cities[ci])
        guard index >= 0, index < list.count else { return }
        let p = list.remove(at: index); list.append(p)
        setCombinedQueue(ci, list)
    }
    /// Unciv CityConstructions.raisePriority: swaps with the entry before it
    func raiseQueuePriority(cityId: Int, index: Int) {
        guard let ci = cityIndex(cityId) else { return }
        var list = combinedQueue(cities[ci])
        guard index > 0, index < list.count else { return }
        list.swapAt(index - 1, index)
        setCombinedQueue(ci, list)
    }
    /// Unciv CityConstructions.lowerPriority: swaps with the entry after it
    func lowerQueuePriority(cityId: Int, index: Int) {
        guard let ci = cityIndex(cityId) else { return }
        var list = combinedQueue(cities[ci])
        guard index >= 0, index < list.count - 1 else { return }
        list.swapAt(index, index + 1)
        setCombinedQueue(ci, list)
    }
    /// Unciv CityConstructions.removeFromQueue(index, automatic): the next entry simply follows and counts as the player's;
    /// an emptied queue gets PerpetualConstruction.Idle ("Nothing", "to prevent Construction Automation") when the player
    /// emptied it, or chooseNextConstruction when it went automatically, and the flag is cleared. The index after the last
    /// combined entry is the trailing perpetual (convertProductionTo).
    func removeFromCombinedQueue(cityId: Int, index: Int, automatic: Bool = false) {
        guard let ci = cityIndex(cityId) else { return }
        var list = combinedQueue(cities[ci])
        if index == list.count && !cities[ci].convertProductionTo.isEmpty {
            cities[ci].convertProductionTo = ""
        } else {
            guard list.indices.contains(index) else { return }
            let removed = list.remove(at: index)
            setCombinedQueue(ci, list)
            removeImprovementForBuilding(cityIndex: ci, removed)   // Unciv removeFromQueue (CityConstructions.kt:977-985)
        }
        if list.isEmpty && cities[ci].convertProductionTo.isEmpty {   // constructionQueue.isEmpty()
            if automatic { chooseNextConstructionIfAutomated(cityId: cityId) }
            else { cities[ci].convertProductionTo = City.idleConstruction }
            if let cx = cityIndex(cityId) { cities[cx].currentConstructionIsUserSet = false }
        } else {
            cities[ci].currentConstructionIsUserSet = true   // we're just continuing the regular queue
        }
    }
    func addToQueueTop(cityId: Int, _ p: Production) { addToQueue(cityId: cityId, p, addToTop: true) }
    func canBuild(_ p: Production, in city: City) -> Bool { canProduce(p, in: city) }
    func addToAllQueues(_ p: Production, civId: Int) { for c in candidateCities(civId) { addToQueue(cityId: c.id, p) } }
    /// Unciv CityScreenConstructionMenu.addAllQueues for a PerpetualConstruction: addToQueue in every candidate city
    func addPerpetualToAllQueues(_ name: String, civId: Int) { for c in candidateCities(civId) { addPerpetualToQueue(cityId: c.id, name) } }
    /// Unciv CityScreenConstructionMenu.removeAllQueues for a PerpetualConstruction: removeAllByName in every candidate city -
    /// removeFromQueue(its index, false) while the queue is neither empty nor idle; ours holds it once, as the trailing entry
    func removePerpetualFromAllQueues(_ name: String, civId: Int) {
        for c in candidateCities(civId) {
            guard let cur = city(c.id), !cur.isQueueEmptyOrIdle, cur.convertProductionTo == name else { continue }
            removeFromCombinedQueue(cityId: c.id, index: combinedQueue(cur).count)
        }
    }
    /// Unciv CityScreenConstructionMenu "Add or move to the top in all cities"
    func addOrMoveToTopInAllCities(_ p: Production, civId: Int) {
        for c in candidateCities(civId) {
            if let i = combinedQueue(c).firstIndex(of: p), i > 0 { moveQueueEntryToTop(cityId: c.id, index: i) }   // index > 0: tryMoveEntryToTop
            else { addToQueue(cityId: c.id, p, addToTop: true) }
        }
    }
    /// Unciv CityConstructions.removeAllByName in every city: removeFromQueue(index, false) for each entry of that name
    /// while the queue is neither empty nor idle
    func removeFromAllQueues(_ p: Production, civId: Int) {
        for c in candidateCities(civId) {
            while let cur = city(c.id), !cur.isQueueEmptyOrIdle, let index = combinedQueue(cur).firstIndex(of: p) {
                removeFromCombinedQueue(cityId: c.id, index: index)
            }
        }
    }
    func setConstructionDisabled(_ name: String, cityId: Int, _ disabled: Bool) {
        guard let ci = cityIndex(cityId) else { return }
        if disabled { cities[ci].disabledConstructions.insert(name) } else { cities[ci].disabledConstructions.remove(name) }
    }
    func setCivConstructionDisabled(_ name: String, civId: Int, _ disabled: Bool) {
        guard let ci = civIndex(civId) else { return }
        // Unciv CivView.tryDisableCivConstruction / tryEnableCivConstruction: every city of the civ, then the civ-wide set
        for j in cities.indices where cities[j].civId == civId {
            if disabled { cities[j].disabledConstructions.insert(name) } else { cities[j].disabledConstructions.remove(name) }
        }
        if disabled { civs[ci].disabledCivConstructions.insert(name) } else { civs[ci].disabledCivConstructions.remove(name) }
    }
}
