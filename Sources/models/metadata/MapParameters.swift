// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation

/// Unciv MapParameters (MapParameters.kt): what a TileMap was made with, kept by the map itself - a map file's, a game's
/// tileMap.mapParameters, the map the editor holds. The new game setup keeps its own as GameSettings' map fields
/// (Unciv GameSetupInfo.mapParameters); `GameSettings.mapParameters(for:)` and `takeMapParameters(_:)` go between the two.
struct MapParameters: Codable, Equatable {
    var name = ""
    var type = "Pangaea"
    /// Unciv's default is hexagonal ("DO NOT CHANGE DEFAULTS since that changes all existing games to new default!")
    var shape = "Hexagonal"
    /// Unciv MapParameters.mapSize, our copy carrying the shape too; nil on a map saved before the size was kept
    var mapSize: UncivMapSize? = nil
    var mapResources = "Default"
    var mirroring = "None"
    var noRuins = false
    var noNaturalWonders = false
    var worldWrap = false
    var strategicBalance = false
    var legendaryStart = false
    /// "This is used mainly for the map editor, so you can continue editing a map under the same ruleset you started with"
    var mods: [String] = []
    var baseRuleset = Ruleset.baseRulesetName
    /// "Unciv Version of creation for support cases" - set by MapGenerator.generateMap only ("" when ours made the map)
    var createdWithVersion = ""
    /// Unciv `var seed: Long = System.currentTimeMillis()`; 0 here, as a map file without a seed has always been read -
    /// the callers that make a fresh MapParameters the way Unciv does give it the clock themselves
    var seed: Int64 = 0
    var tilesPerBiomeArea = 6
    var maxCoastExtension = 3
    var elevationExponent = 0.7
    var temperatureIntensity = 0.6
    var vegetationRichness = 0.4
    var rareFeaturesRichness = 0.05
    var resourceRichness = 0.1
    var waterThreshold = 0.0
    /// "Shifts temperature (after random, latitude and temperatureintensity)."
    var temperatureShift = 0.0

    init() {}

    /// Unciv System.currentTimeMillis(), MapParameters.seed's initializer and reseed()
    static func clockSeed() -> Int64 { Int64(Date().timeIntervalSince1970 * 1000) }

    /// Unciv MapParameters.getStrategicBalance / getLegendaryStart: the flag, or the deprecated resource setting naming it
    var isStrategicBalance: Bool { strategicBalance || mapResources == "Strategic Balance" }
    var isLegendaryStart: Bool { legendaryStart || mapResources == "Legendary Start" }

    /// Unciv MapParameters.numberOfTiles(): `1 + 3r(r-1)` on a hexagonal or flat earth map, width × height otherwise
    var numberOfTiles: Int? {
        guard let size = mapSize else { return nil }
        return shape == "Hexagonal" || shape == "Flat Earth Hexagonal" ? 1 + 3 * size.radius * (size.radius - 1) : size.width * size.height
    }

    private enum CodingKeys: String, CodingKey {
        case name, type, shape, mapSize, mapResources, mirroring, noRuins, noNaturalWonders, worldWrap, strategicBalance, legendaryStart,
             mods, baseRuleset, createdWithVersion, seed, tilesPerBiomeArea, maxCoastExtension, elevationExponent, temperatureIntensity,
             vegetationRichness, rareFeaturesRichness, resourceRichness, waterThreshold, temperatureShift
    }
    /// A field the file leaves out keeps MapParameters' default, as libGDX's Json reads it
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = MapParameters()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? d.name
        type = try c.decodeIfPresent(String.self, forKey: .type) ?? d.type
        shape = try c.decodeIfPresent(String.self, forKey: .shape) ?? d.shape
        mapSize = try? c.decodeIfPresent(UncivMapSize.self, forKey: .mapSize)
        mapResources = try c.decodeIfPresent(String.self, forKey: .mapResources) ?? d.mapResources
        mirroring = try c.decodeIfPresent(String.self, forKey: .mirroring) ?? d.mirroring
        noRuins = try c.decodeIfPresent(Bool.self, forKey: .noRuins) ?? d.noRuins
        noNaturalWonders = try c.decodeIfPresent(Bool.self, forKey: .noNaturalWonders) ?? d.noNaturalWonders
        worldWrap = try c.decodeIfPresent(Bool.self, forKey: .worldWrap) ?? d.worldWrap
        strategicBalance = try c.decodeIfPresent(Bool.self, forKey: .strategicBalance) ?? d.strategicBalance
        legendaryStart = try c.decodeIfPresent(Bool.self, forKey: .legendaryStart) ?? d.legendaryStart
        mods = try c.decodeIfPresent([String].self, forKey: .mods) ?? d.mods
        baseRuleset = try c.decodeIfPresent(String.self, forKey: .baseRuleset) ?? d.baseRuleset
        createdWithVersion = try c.decodeIfPresent(String.self, forKey: .createdWithVersion) ?? d.createdWithVersion
        seed = try c.decodeIfPresent(Int64.self, forKey: .seed) ?? d.seed
        tilesPerBiomeArea = try c.decodeIfPresent(Int.self, forKey: .tilesPerBiomeArea) ?? d.tilesPerBiomeArea
        maxCoastExtension = try c.decodeIfPresent(Int.self, forKey: .maxCoastExtension) ?? d.maxCoastExtension
        elevationExponent = try c.decodeIfPresent(Double.self, forKey: .elevationExponent) ?? d.elevationExponent
        temperatureIntensity = try c.decodeIfPresent(Double.self, forKey: .temperatureIntensity) ?? d.temperatureIntensity
        vegetationRichness = try c.decodeIfPresent(Double.self, forKey: .vegetationRichness) ?? d.vegetationRichness
        rareFeaturesRichness = try c.decodeIfPresent(Double.self, forKey: .rareFeaturesRichness) ?? d.rareFeaturesRichness
        resourceRichness = try c.decodeIfPresent(Double.self, forKey: .resourceRichness) ?? d.resourceRichness
        waterThreshold = try c.decodeIfPresent(Double.self, forKey: .waterThreshold) ?? d.waterThreshold
        temperatureShift = try c.decodeIfPresent(Double.self, forKey: .temperatureShift) ?? d.temperatureShift
    }

    /// Unciv's map JSON "mapParameters" object (TileMap.mapParameters as a map file or a save writes it), every field
    /// present - the writers leave out the defaults themselves. `name` stays the caller's: a map file's is its own.
    func uncivJSON(fallbackSize: () -> [String: Any]) -> [String: Any] {
        [
            "name": name, "type": type, "shape": shape,
            "mapSize": mapSize.map { ["name": $0.name, "radius": $0.radius, "width": $0.width, "height": $0.height] as [String: Any] } ?? fallbackSize(),
            "mapResources": mapResources, "noRuins": noRuins, "noNaturalWonders": noNaturalWonders,
            "worldWrap": worldWrap, "strategicBalance": strategicBalance, "legendaryStart": legendaryStart,
            "baseRuleset": baseRuleset, "mods": mods, "seed": seed,
            "tilesPerBiomeArea": tilesPerBiomeArea, "maxCoastExtension": maxCoastExtension, "elevationExponent": elevationExponent,
            "mirroring": mirroring, "temperatureintensity": temperatureIntensity, "vegetationRichness": vegetationRichness,
            "rareFeaturesRichness": rareFeaturesRichness, "resourceRichness": resourceRichness, "waterThreshold": waterThreshold,
            "temperatureShift": temperatureShift,
            // a map made by ours says so (Unciv sets it only in MapGenerator.generateMap)
            "createdWithVersion": createdWithVersion.isEmpty ? "Epochs" : createdWithVersion,
        ]
    }

    /// Unciv's map JSON "mapParameters" as libGDX reads it into a fresh MapParameters - a field left out keeps the default
    /// (the seed 0, see above). `shape` is read as written; the setup's mapShape maps unknown shapes to Rectangular.
    init(uncivJSON p: [String: Any]) {
        self.init()
        func num(_ k: String, _ d: Double) -> Double { (p[k] as? NSNumber)?.doubleValue ?? d }
        name = (p["name"] as? String) ?? name
        type = (p["type"] as? String) ?? type
        shape = (p["shape"] as? String) ?? shape
        mapResources = (p["mapResources"] as? String) ?? mapResources
        mirroring = (p["mirroring"] as? String) ?? mirroring
        noRuins = (p["noRuins"] as? Bool) ?? noRuins
        noNaturalWonders = (p["noNaturalWonders"] as? Bool) ?? noNaturalWonders
        worldWrap = (p["worldWrap"] as? Bool) ?? worldWrap
        strategicBalance = (p["strategicBalance"] as? Bool) ?? strategicBalance
        legendaryStart = (p["legendaryStart"] as? Bool) ?? legendaryStart
        mods = (p["mods"] as? [String]) ?? mods
        baseRuleset = (p["baseRuleset"] as? String) ?? baseRuleset
        createdWithVersion = (p["createdWithVersion"] as? String) ?? createdWithVersion
        seed = (p["seed"] as? NSNumber)?.int64Value ?? seed
        tilesPerBiomeArea = (p["tilesPerBiomeArea"] as? NSNumber)?.intValue ?? tilesPerBiomeArea
        maxCoastExtension = (p["maxCoastExtension"] as? NSNumber)?.intValue ?? maxCoastExtension
        elevationExponent = num("elevationExponent", elevationExponent)
        temperatureIntensity = num("temperatureintensity", temperatureIntensity)
        vegetationRichness = num("vegetationRichness", vegetationRichness)
        rareFeaturesRichness = num("rareFeaturesRichness", rareFeaturesRichness)
        resourceRichness = num("resourceRichness", resourceRichness)
        waterThreshold = num("waterThreshold", waterThreshold)
        temperatureShift = num("temperatureShift", temperatureShift)
    }
}
