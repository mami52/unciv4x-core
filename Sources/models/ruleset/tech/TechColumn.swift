// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
/// Unciv TechColumn (TechColumn.kt:3-10): every field but `era` (lateinit) has a default, so a column that leaves
/// one out still loads - columnNumber 0, techs empty, techCost 0, buildingCost and wonderCost -1.
struct TechColumn: Decodable {
    let columnNumber: Int
    let era: String
    let techCost: Int
    let buildingCost: Int
    let wonderCost: Int
    let techs: [TechDef]

    private enum CodingKeys: String, CodingKey { case columnNumber, era, techCost, buildingCost, wonderCost, techs }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        columnNumber = try c.decodeIfPresent(Int.self, forKey: .columnNumber) ?? 0
        era = try c.decode(String.self, forKey: .era)
        techCost = try c.decodeIfPresent(Int.self, forKey: .techCost) ?? 0
        buildingCost = try c.decodeIfPresent(Int.self, forKey: .buildingCost) ?? -1
        wonderCost = try c.decodeIfPresent(Int.self, forKey: .wonderCost) ?? -1
        techs = try c.decodeIfPresent([TechDef].self, forKey: .techs) ?? []
    }
}
