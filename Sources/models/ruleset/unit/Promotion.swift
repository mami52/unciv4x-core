// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
struct PromotionDef: Decodable, Identifiable {
    /// Unciv ICivilopediaText.civilopediaText - the mod checker reads it (checkCivilopediaText)
    var civilopediaText: [CivilopediaLine] = []
    var id: String { name }
    let name: String
    let prerequisites: [String]
    let uniques: [String]
    let unitTypes: [String]
    /// Unciv Promotion.row / column: picker position; -1 means the modder has not set one.
    let row: Int
    let column: Int
    /// Unciv Promotion.innerColor / outerColor (Promotion.kt:20-23): the portrait's colours as RGB, nil for the defaults
    /// (PortraitPromotion.defaultInnerColor / defaultOuterColor) - read here by the mod checker's contrast line
    let rawInnerColor: [Int]?
    let rawOuterColor: [Int]?
    /// Parsed once at load, as Unciv IHasUniques.uniqueObjects (a lazy val) - not on every read.
    let uniqueObjects: [Unique]
    private enum CodingKeys: String, CodingKey { case name, prerequisites, uniques, unitTypes, row, column, innerColor, outerColor, civilopediaText }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        prerequisites = try c.decodeIfPresent([String].self, forKey: .prerequisites) ?? []
        uniques = try c.decodeIfPresent([String].self, forKey: .uniques) ?? []
        uniqueObjects = uniques.map(Unique.init)
        civilopediaText = (try? c.decodeIfPresent([CivilopediaLine].self, forKey: .civilopediaText)) ?? []
        unitTypes = try c.decodeIfPresent([String].self, forKey: .unitTypes) ?? []
        row = try c.decodeIfPresent(Int.self, forKey: .row) ?? -1
        column = try c.decodeIfPresent(Int.self, forKey: .column) ?? 0   // Unciv Promotion: row = -1, column = 0
        rawInnerColor = try c.decodeIfPresent([Int].self, forKey: .innerColor)
        rawOuterColor = try c.decodeIfPresent([Int].self, forKey: .outerColor)
    }
    /// Promotions like "Heal Instantly" consume the choice without staying on the unit.
    var isOneShot: Bool { uniques.hasUnique("Doing so will consume this opportunity to choose a Promotion") }
}
