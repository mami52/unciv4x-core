// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
struct UnitNameGroup: Decodable {
    /// Unciv ICivilopediaText.civilopediaText - the mod checker reads it (checkCivilopediaText)
    var civilopediaText: [CivilopediaLine] = []
    let name: String; let unitNames: [String]
    /// Unciv UnitNameGroup is a RulesetObject: its uniques are tags (UnitNameGroup.hasTagUnique) and the mod checker checks them
    /// as an EventChoice's (UnitNameGroup.getUniqueTarget, RulesetValidator.addUnitNameGroupsErrors)
    let uniques: [String]
    private enum CodingKeys: String, CodingKey { case name, unitNames, uniques, civilopediaText }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        unitNames = try c.decodeIfPresent([String].self, forKey: .unitNames) ?? []
        uniques = try c.decodeIfPresent([String].self, forKey: .uniques) ?? []
        civilopediaText = (try? c.decodeIfPresent([CivilopediaLine].self, forKey: .civilopediaText)) ?? []
    }
}
