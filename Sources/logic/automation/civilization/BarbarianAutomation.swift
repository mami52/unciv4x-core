// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation

// Port of Unciv's civilization/BarbarianAutomation.kt.
extension GameState {
    func barbarianAutomate(_ civId: Int) {
        // Unciv 4.22.15 `val units = civView.getUnits()`: ONE list, taken before the three passes (4.22.1 read
        // `civInfo.units.getCivUnits()` afresh for each) - a civilian the melee pass captures is not in it and waits
        // for next turn. Each pass filters that list as it starts, by the unit object's base unit; a unit since
        // destroyed (or replaced by an upgrade, a new object) is not ours to move here.
        let unitsAtStart: [(id: Int, name: String, def: UnitDef)] = units(of: civId).map { ($0.id, $0.name, $0.def) }
        func automateIfStillThere(_ s: (id: Int, name: String, def: UnitDef)) {
            if let u = unit(s.id), u.name == s.name, u.civId == civId { automateBarbarianUnit(s.id) }
        }
        // ranged go first, after melee and then everyone else
        for s in unitsAtStart.filter({ $0.def.isRanged }) { automateIfStillThere(s) }
        for s in unitsAtStart.filter({ $0.def.isMelee }) { automateIfStillThere(s) }
        for s in unitsAtStart.filter({ !$0.def.isRanged && !$0.def.isMelee }) { automateIfStillThere(s) }
        // "fix buildup of alerts - to shrink saves and ease debugging" (BarbarianAutomation.kt:16-17): a barbarian golden age's
        // alert, added at its end of turn, lies in the save until here
        if let i = civIndex(civId) { civs[i].popupAlerts.removeAll() }
    }
    private func automateBarbarianUnit(_ unitId: Int) {
        guard let unit = unit(unitId) else { return }
        if unit.isCivilian { automateCapturedCivilian(unitId) }
        else if map[unit.coord]?.hasBarbarianCamp == true { automateUnitOnEncampment(unitId) }
        else { automateBarbarianCombatUnit(unitId) }
    }
    private func automateCapturedCivilian(_ unitId: Int) {
        guard let unit = unit(unitId) else { return }
        if map[unit.coord]?.hasBarbarianCamp == true { return }
        // Unciv getEncampmentTiles (ghost camps included) `.sortBy { aerialDistanceTo }` - a stable sort
        let camps = encampments.map { $0.position }.enumerated().sorted { a, b in
            let da = a.element.distance(to: unit.coord), db = b.element.distance(to: unit.coord)
            return da != db ? da < db : a.offset < b.offset
        }.map { $0.element }
        // Unciv 4.22.18 (7fe33da2c): `it.civilianUnit == null` of the camp's TileView - a civilian the barbarians cannot see is no obstacle
        if let best = camps.first(where: { !units(at: $0).contains { $0.isCivilian && unitIsVisibleTo($0, unit.civId) } && canReach(unit, $0) }) { _ = headTowards(unitId, best) }
        else { wander(unitId) }
    }
    private func automateUnitOnEncampment(_ unitId: Int) {
        if tryUpgradeUnit(unitId) { return }
        if tryAttackNearbyEnemy(unitId, stayOnTile: true) { return }
        fortifyIfCan(unitId)
    }
    private func automateBarbarianCombatUnit(_ unitId: Int) {
        guard let unit = unit(unitId) else { return }
        if unit.health < 50 && tryPillageImprovement(unitId, onlyPillageToHeal: true) && !(self.unit(unitId)?.hasMovement ?? false) { return }
        if tryUpgradeUnit(unitId) { return }
        if tryDisembarkUnitToAttackPosition(unitId) { return }
        if !unit.isCivilian && tryAttackNearbyEnemy(unitId) { return }
        while tryPillageImprovement(unitId) { if !(self.unit(unitId)?.hasMovement ?? false) { return } }
        wander(unitId)
    }
}
