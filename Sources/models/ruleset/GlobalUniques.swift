// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
/// Unciv GlobalUniques: the ruleset-wide uniques, plus `unitUniques` that every BaseUnit folds into its own
/// (BaseUnit.setRuleset: own uniques, then these, then its unit type's).
struct GlobalUniquesDef: Decodable {
    let uniques: [String]
    let unitUniques: [String]
    /// Unciv GlobalUniques.civilopediaText: the Global Uniques page's own text.
    let civilopediaText: [CivilopediaLine]
    /// Unciv GlobalUniques.name: "Global Uniques" unless the file names it otherwise
    let name: String
    /// Parsed once at load, as Unciv IHasUniques.uniqueObjects (a lazy val) - not on every read.
    let uniqueObjects: [Unique]
    private enum CodingKeys: String, CodingKey { case uniques, unitUniques, civilopediaText, name }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        uniques = try c.decodeIfPresent([String].self, forKey: .uniques) ?? []
        uniqueObjects = uniques.map(Unique.init)
        unitUniques = try c.decodeIfPresent([String].self, forKey: .unitUniques) ?? []
        civilopediaText = (try? c.decodeIfPresent([CivilopediaLine].self, forKey: .civilopediaText)) ?? []
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? "Global Uniques"
    }
}
