// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation

/// Mirror of Unciv `models/tilesets/TileSetConfig.kt`: a tileset's `jsons/TileSets/<name>.json`. TileSetCache.assembleTileSetConfigs
/// (TileSetCache.kt:24-40) merges the configs of the same name mod after mod with updateConfig, later mods overriding.
/// Drawn by Art.layers (ruleVariants, useColorAsBaseTerrain, useSummaryImages, fallbackTileSet) and MapScene (fogOfWarColor,
/// tileScale, tileScales).
struct TileSetConfig {
    var useColorAsBaseTerrain = false
    var useSummaryImages = false
    var unexploredTileColor: [Double]? = nil   // r, g, b, a; nil = Unciv's default Color.DARK_GRAY
    var fogOfWarColor: [Double]? = nil         // nil = Unciv's default ImageGetter.CHARCOAL
    var fallbackTileSet: String? = "FantasyHex"   // Constants.defaultFallbackTileset
    var tileScale: Double = 1
    var tileScales: [String: Double] = [:]
    var ruleVariants: [String: [String]] = [:]

    /// fogOfWarColor as r, g, b (Unciv's default ImageGetter.CHARCOAL = 0x111111). unexploredTileColor is read but, as in
    /// Unciv, drawn nowhere (no Kotlin code reads it).
    var fogRGB: (Double, Double, Double) {
        guard let c = fogOfWarColor, c.count >= 3 else { return (17.0 / 255, 17.0 / 255, 17.0 / 255) }
        return (c[0], c[1], c[2])
    }

    /// Unciv TileSetConfig.updateConfig: scalar fields are replaced, tileScales and ruleVariants merged key by key
    mutating func update(from json: [String: Any]) {
        // libGDX reads `"false"` into a Boolean field as false; 5Hex writes it quoted
        func bool(_ v: Any?) -> Bool? { if let b = v as? Bool { return b }; if let s = v as? String { return s.lowercased() == "true" }; return nil }
        func color(_ v: Any?) -> [Double]? {
            guard let d = v as? [String: Any] else { return nil }
            return ["r", "g", "b", "a"].map { (d[$0] as? NSNumber)?.doubleValue ?? ($0 == "a" ? 1 : 0) }
        }
        useColorAsBaseTerrain = bool(json["useColorAsBaseTerrain"]) ?? false
        useSummaryImages = bool(json["useSummaryImages"]) ?? false
        unexploredTileColor = color(json["unexploredTileColor"])
        fogOfWarColor = color(json["fogOfWarColor"])
        fallbackTileSet = json.keys.contains("fallbackTileSet") ? json["fallbackTileSet"] as? String : "FantasyHex"
        tileScale = (json["tileScale"] as? NSNumber)?.doubleValue ?? 1
        for (k, v) in (json["tileScales"] as? [String: Any]) ?? [:] { if let n = v as? NSNumber { tileScales[k] = n.doubleValue } }
        for (k, v) in (json["ruleVariants"] as? [String: Any]) ?? [:] { if let a = v as? [Any] { ruleVariants[k] = a.compactMap { $0 as? String } } }
    }

    /// The merged config of `tileSet` over `mods` in order (each mod's jsons/TileSets/<tileSet>.json, read as libGDX reads it)
    static func load(tileSet: String, mods: [String]) -> TileSetConfig {
        var config = TileSetConfig()
        for mod in mods {
            let url = Ruleset.modsDirectory.appendingPathComponent(mod).appendingPathComponent("jsons/TileSets/\(tileSet).json")
            guard let raw = try? Data(contentsOf: url), let clean = Ruleset.cleanModJSON(raw),
                  let json = (try? JSONSerialization.jsonObject(with: clean)) as? [String: Any] else { continue }
            config.update(from: json)
        }
        return config
    }
}
