// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation

/// Rule names the code relies on (Unciv's own names; tools/renames.json is read only by prepare_assets.py --epochs-names).
enum Names {
    static let palace = "Palace"
    static let obelisk = "Monument"
    static let settler = "Settler"
    static let laborer = "Worker"
    static let brave = "Warrior"
    static let destroyedOnCapture = "Destroyed when the city is captured"
    static let barbarianCamp = "Barbarian encampment"
    static let ancientRuins = "Ancient ruins"
    static let barbarians = "Barbarians"
    static let greatGeneral = "Great General"
    static let holySite = "Holy site"
}

/// The loaded, indexed game rules (data comes from the open-source Unciv "Civ V - Vanilla" ruleset).
final class Ruleset {
    /// Unciv IRulesetObject.originRuleset: the ruleset each object was read from (Ruleset.createHashmap, the techs, terrains
    /// and policies of Ruleset.load: the base ruleset or the mod whose entry was the last to supply it), by
    /// "<file>/<name>" - for the mod check's unique prefix (UniqueValidator.getUniqueContainerPrefix)
    private(set) var originOf: [String: String] = [:]
    func origin(_ file: String, _ name: String) -> String { originOf["\(file)/\(name)"] ?? "" }
    let terrains: [String: Terrain]
    let unitTypes: [String: UnitType]
    /// The order UnitTypes.json declares them in; a dictionary's keys have no stable order.
    private(set) var unitTypeOrder: [String] = []
    private(set) var unitOrder: [String] = []        // Units.json order (Unciv ruleset.units iteration order)
    private(set) var buildingOrder: [String] = []    // Buildings.json order (Unciv ruleset.buildings iteration order)
    private(set) var unitOrderIndex: [String: Int] = [:]
    private(set) var buildingOrderIndex: [String: Int] = [:]
    let units: [String: UnitDef]
    let buildings: [String: BuildingDef]
    /// The buildings that carry "Indicates the capital city" (Unciv UniqueType.IndicatesCapital): Vanilla's Palace,
    /// DeCiv-Redux's Bomb Shelter / Mobile Encampment
    let capitalIndicators: Set<String>
    let techs: [String: TechDef]
    let techColumns: [TechColumn]
    let nations: [String: NationDef]
    let eras: [EraDef]
    let resources: [String: ResourceDef]
    let improvements: [String: ImprovementDef]
    var improvementOrder: [String] = []   // TileImprovements.json order (Unciv ruleset.tileImprovements iteration order)
    var terrainOrder: [String] = []       // Terrains.json order (Unciv ruleset.terrains iteration order)
    var resourceOrder: [String] = []      // TileResources.json order (Unciv ruleset.tileResources iteration order)
    /// The resources in the order the ruleset declares them, which is the order Unciv places them in.
    var resourcesInOrder: [ResourceDef] { resourceOrder.compactMap { resources[$0] } }
    private(set) var nationOrder: [String] = []        // Nations.json order (Unciv ruleset.nations iteration order)
    private(set) var personalityOrder: [String] = []   // Personalities.json order (Unciv ruleset.personalities iteration order)
    /// Unciv ruleset.technologies iteration order: Techs.json column by column, each column's techs in file order
    /// (a name met again keeps its first place, as a LinkedHashMap does).
    var techOrder: [String] {
        var seen = Set<String>()
        return techColumns.flatMap { $0.techs.map(\.name) }.filter { seen.insert($0).inserted && techs[$0] != nil }
    }
    let promotions: [String: PromotionDef]
    /// The promotions in the order UnitPromotions.json lists them.
    ///
    /// Unciv's `ruleset.unitPromotions` is a LinkedHashMap, so every walk of it is in file order, and the AI's
    /// weighted pick walks that order: with two promotions of equal weight the first one the walk reaches wins.
    /// Sorting by name instead handed the same draw a different answer - a Warrior took Shock I where Unciv
    /// took Drill I, and from then on its strength in rough terrain was 15% short.
    let promotionOrder: [PromotionDef]
    let policyBranches: [PolicyBranch]
    let policies: [String: PolicyDef]
    let policyBranchOf: [String: String]
    /// Unciv Ruleset.policies' iteration order: the branches and their policies by name, as Ruleset.load put them
    /// and Ruleset.add moved them - an overridden branch keeps its place while its policies go to the end.
    /// PolicyManager.getAdoptedPoliciesMatching(forRemoval) sorts by it.
    let policyOrder: [String]
    /// The policies (and branches) Unciv's policies map does not hold under their name (PolicyMapSimulation.duplicates)
    let policyMapDuplicates: [(name: String, branch: String)]
    let ruins: [RuinDef]
    let difficulties: [DifficultyDef]
    let speeds: [SpeedDef]
    let victories: [VictoryDef]
    let globalUniques: [Unique]
    /// Unciv GlobalUniques.unitUniques: folded into every unit's own uniques (BaseUnit.rulesetUniqueObjects)
    let globalUnitUniques: [Unique]
    /// Unciv GlobalUniques.civilopediaText (the Civilopedia's Global Uniques entry).
    let globalUniquesCivilopediaText: [CivilopediaLine]
    /// Unciv GlobalUniques.name, which the mod checker's prefix shows: the file's for a ruleset read alone, "Global Uniques"
    /// for one with mods (Ruleset.add's GlobalUniques.combine builds a new object and does not copy it, GlobalUniques.kt:56-58)
    let globalUniquesName: String
    /// Unciv Ruleset.cityStateTypes (a LinkedHashMap by name) in its iteration order
    private(set) var cityStateTypeOrder: [String] = []
    /// Unciv Ruleset.specialists (a LinkedHashMap by name) in its iteration order: Specialists.json's
    private(set) var specialistOrder: [String] = []
    /// UnitNameGroups.json order (Unciv ruleset.unitNameGroups iteration order)
    var unitNameGroupOrder: [String] { unitNameGroupList.map(\.name) }
    fileprivate var happinessLevelsCache: Set<Int>? = nil
    let naturalWonders: [Terrain]
    let specialists: [String: SpecialistDef]
    private(set) var cityStateTypes: [String: CityStateTypeDef]
    let cityStateNations: [NationDef]
    let beliefs: [String: BeliefDef]
    /// Beliefs.json order: Unciv's `ruleset.beliefs` is a LinkedHashMap, so `beliefs.values` walks the file order.
    let beliefList: [BeliefDef]
    let religionNames: [String]
    let constants: ModConstants
    let quests: [QuestDef]
    let personalities: [String: PersonalityDef]
    /// Unciv TileResource.getImprovements: resource name -> every improvement that unlocks it.
    let resourceImprovements: [String: Set<String>]
    /// Unciv 5.0.1 (1177ce5c7): the resources carrying a local-effect unique ("[in this city]" / "<in this city>") - G&K's
    /// Marble. Lets City.getLocalResources skip the tile walk for every city that holds none of them.
    let resourcesWithLocalUniques: Set<String>
    /// The patterns of the resources' uniques that are not local effects: what a civ holding a copy gets (heldResourceUniques).
    let resourceEmpireUniquePatterns: Set<String>
    let unitNameGroups: [String: [String]]
    /// Unciv Ruleset.unitNameGroups (a LinkedHashMap by name, a later entry replacing an earlier one in its place) - for the mod
    /// checker (the groups' uniques, the unitNameGroup parameter's known values)
    private(set) var unitNameGroupList: [UnitNameGroup] = []
    var events: [EventDef]   // (var: ScenarioSelfTests.eventAlert adds one of its own)
    let modOptionUniques: [Unique]

    let baseTerrains: [Terrain]
    let terrainFeatures: [Terrain]
    let majorNations: [NationDef]

    nonisolated(unsafe) static var shared: Ruleset = {
        do { return try Ruleset(named: currentBaseRuleset) }
        catch { fatalError("Ruleset failed to load: \(error)") }
    }()
    /// Rebuild the shared ruleset with a set of mods (names of folders under Documents/Mods).
    static func activate(mods: [String], baseRuleset: String? = nil) {
        if let baseRuleset, baseRuleset != currentBaseRuleset, baseRulesets.contains(baseRuleset) { currentBaseRuleset = baseRuleset }
        else if shared.mods == mods { return }
        if let r = try? Ruleset(named: currentBaseRuleset, mods: mods) { shared = r; Art.shared.reloadModRoots(mods: mods) }
    }

    let mods: [String]

    static var modsDirectory: URL {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Mods")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
    /// Unciv RulesetCache: the mods the cache holds - the installed mod folders whose Ruleset.load did not throw
    /// (RulesetCache.loadSingleRuleset leaves a broken one out, so the new game, the base ruleset box, the map editor, the
    /// mod manager and the saves' mod checks never see it; only the mod checker lists its loading error)
    static func availableMods() -> [String] { installedModFolders().filter { modLoadFailure($0) == nil } }
    /// The folders of the mods directory, hidden ones and loose files aside (RulesetCache.loadRulesets: `if
    /// (modFolder.name().startsWith('.')) continue; if (!modFolder.isDirectory) continue`)
    static func installedModFolders() -> [String] {
        let fm = FileManager.default
        return ((try? fm.contentsOfDirectory(atPath: modsDirectory.path)) ?? []).filter { name in
            var dir: ObjCBool = false
            return !name.hasPrefix(".") && fm.fileExists(atPath: modsDirectory.appendingPathComponent(name).path, isDirectory: &dir) && dir.boolValue
        }.sorted()
    }
    /// The files Unciv's Ruleset.load reads, in its order (Ruleset.kt:388-555) - the first one that cannot be read is the
    /// one its exception names. ModOptions.json is not among them: Ruleset.load reads it first inside its own try
    /// (:378-386), so a broken one is only logged and the mod loads with the default options.
    static let modLoadOrder: [String] = ["Techs.json", "Buildings.json", "Terrains.json", "TileResources.json", "TileImprovements.json",
        "Eras.json", "Speeds.json", "UnitTypes.json", "Units.json", "UnitPromotions.json", "UnitNameGroups.json", "Quests.json",
        "Specialists.json", "Policies.json", "Beliefs.json", "Religions.json", "Ruins.json", "Nations.json", "Difficulties.json",
        "GlobalUniques.json", "VictoryTypes.json", "CityStateTypes.json", "Personalities.json", "Events.json", "Tutorials.json"]
    nonisolated(unsafe) private static var loadFailureCache: [String: (signature: String, failure: LoadFailure?)] = [:]
    private static let loadFailureLock = NSLock()
    /// Why Unciv's Ruleset.load throws for a mod: the file (fromJsonFile's "Could not parse json of file <file>") and the
    /// cause RulesetCache.loadSingleRuleset prints under it - the first exception of the chain whose message says "line",
    /// else the last libGDX one - nil when libGDX reads the file and only ours cannot
    struct LoadFailure: Equatable { let file: String; let cause: String? }
    /// The json file of an installed mod that makes Unciv's Ruleset.load throw - the first of modLoadOrder in its jsons
    /// folder that libGDX's JsonReader cannot read (GdxJsonReader) - or nil. A file it reads but ours cannot is a failure
    /// too (the mod could not be played here), without a cause. Kept per mod until one of those files changes.
    static func modLoadFailure(_ mod: String) -> String? { modLoadError(mod)?.file }
    static func modLoadError(_ mod: String) -> LoadFailure? {
        let jsons = modsDirectory.appendingPathComponent(mod).appendingPathComponent("jsons")
        let fm = FileManager.default
        var signature = ""
        for file in modLoadOrder {
            guard let a = try? fm.attributesOfItem(atPath: jsons.appendingPathComponent(file).path) else { continue }
            signature += "\(file):\((a[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0):\((a[.size] as? Int) ?? 0);"
        }
        loadFailureLock.lock()
        if let hit = loadFailureCache[mod], hit.signature == signature { loadFailureLock.unlock(); return hit.failure }
        loadFailureLock.unlock()
        var failure: LoadFailure? = nil
        for file in modLoadOrder {
            guard let raw = try? Data(contentsOf: jsons.appendingPathComponent(file)) else { continue }
            // JsonReader.parse(FileHandle): the file read as UTF-8 (a malformed byte replaced), its exception wrapped in
            // "Error parsing file: <path>" (a local FileHandle's path), and that in fromJsonFile's exception
            if let inner = GdxJsonReader.errorChain(String(decoding: raw, as: UTF8.self)) {
                let chain = [GdxJsonReader.Thrown(message: "Could not parse json of file \(file)", gdx: false),
                             GdxJsonReader.Thrown(message: "Error parsing file: mods/\(mod)/jsons/\(file)", gdx: true)] + inner
                let cause = chain.first { $0.message.lowercased().contains("line") } ?? chain.last { $0.gdx }
                failure = LoadFailure(file: file, cause: cause?.message)
                break
            }
            if let cleaned = cleanModJSON(raw), (try? JSONSerialization.jsonObject(with: cleaned, options: [.fragmentsAllowed])) != nil { continue }
            failure = LoadFailure(file: file, cause: nil)
            break
        }
        loadFailureLock.lock(); loadFailureCache[mod] = (signature, failure); loadFailureLock.unlock()
        return failure
    }

    /// Unciv-style mod JSON may contain comments and trailing commas (libGDX's JsonReader reads them); its names are
    /// Unciv's, which the base rulesets use too.
    static func cleanedModJSON(_ data: Data) -> Data? { cleanModJSON(data) }

    /// JSONDecoder for a ruleset file, taking a value as libGDX's Json does: a number or Boolean field read from a string
    /// (JsonValue.asFloat / asDouble: Float.parseFloat, asInt / asLong: Integer.parseInt, asBoolean: equalsIgnoreCase("true")),
    /// so a mod writing `"food": "2"` loads as it does in Unciv (Civ6-mod's Terrains and TileImprovements). Each value the
    /// decoder refuses is converted where it asks for a number or a Boolean and the decode tried again; a string Java would
    /// not parse still fails, as Unciv's load does.
    static func decodeAsGdx<T: Decodable>(_ type: T.Type, _ object: Any) throws -> T {
        var obj = object
        while true {
            do { return try JSONDecoder().decode(T.self, from: JSONSerialization.data(withJSONObject: obj)) }
            catch let DecodingError.typeMismatch(want, ctx) {
                guard let text = gdxValue(at: ctx.codingPath[...], in: obj) as? String, let value = gdxParse(text, as: want),
                      let fixed = gdxReplacing(at: ctx.codingPath[...], in: obj, with: value) else { throw DecodingError.typeMismatch(want, ctx) }
                obj = fixed
            }
        }
    }
    private static func gdxParse(_ text: String, as want: Any.Type) -> Any? {
        if want == Bool.self { return text.lowercased() == "true" }
        if want == Int.self || want == Int32.self || want == Int64.self { return Int(text) }
        guard want == Double.self || want == Float.self else { return nil }
        // Java's Float.parseFloat: surrounding whitespace and a trailing f/F/d/D allowed
        var t = text.trimmingCharacters(in: CharacterSet(charactersIn: Unicode.Scalar(0)...Unicode.Scalar(32)))
        if let last = t.last, "fFdD".contains(last) { t.removeLast() }
        return Double(t)
    }
    private static func gdxValue(at path: ArraySlice<CodingKey>, in obj: Any) -> Any? {
        guard let key = path.first else { return obj }
        if let i = key.intValue, let arr = obj as? [Any] { return i < arr.count ? gdxValue(at: path.dropFirst(), in: arr[i]) : nil }
        if let dict = obj as? [String: Any], let v = dict[key.stringValue] { return gdxValue(at: path.dropFirst(), in: v) }
        return nil
    }
    private static func gdxReplacing(at path: ArraySlice<CodingKey>, in obj: Any, with value: Any) -> Any? {
        guard let key = path.first else { return value }
        if let i = key.intValue, var arr = obj as? [Any], i < arr.count {
            guard let v = gdxReplacing(at: path.dropFirst(), in: arr[i], with: value) else { return nil }
            arr[i] = v; return arr
        }
        if var dict = obj as? [String: Any], let old = dict[key.stringValue] {
            guard let v = gdxReplacing(at: path.dropFirst(), in: old, with: value) else { return nil }
            dict[key.stringValue] = v; return dict
        }
        return nil
    }

    // MARK: Unciv ModCompatibility (ModRequires / ModIncompatibleWith / ModIsAudioVisualOnly)
    /// The base ruleset the next load should use; set from the game settings.
    nonisolated(unsafe) static var currentBaseRuleset = baseRulesetName
    nonisolated(unsafe) private static var modOptionsCache: [String: [Unique]] = [:]
    /// The Options mod check reads ModOptions on its own thread (Unciv's runModChecker job) while the main thread may read
    /// them too (the "Autoupdate mod uniques" replacements, as Unciv's addModResult on the GL thread): one lock for the cache
    private static let modOptionsLock = NSLock()
    static func clearModOptionsCache() { modOptionsLock.lock(); modOptionsCache = [:]; modOptionsLock.unlock() }
    /// A mod's ModOptions uniques (jsons/ModOptions.json), cached per mod name.
    static func modOptionUniques(of mod: String) -> [Unique] {
        modOptionsLock.lock(); defer { modOptionsLock.unlock() }
        if let cached = modOptionsCache[mod] { return cached }
        let root = modsDirectory.appendingPathComponent(mod)
        let candidates = [root.appendingPathComponent("jsons/ModOptions.json"), root.appendingPathComponent("jsons/Civ V - Vanilla/ModOptions.json"), root.appendingPathComponent("ModOptions.json")]
        var result: [Unique] = []
        if let url = candidates.first(where: { FileManager.default.fileExists(atPath: $0.path) }), let raw = try? Data(contentsOf: url), let cleaned = cleanModJSON(raw),
           let obj = (try? JSONSerialization.jsonObject(with: cleaned)) as? [String: Any] {
            result = ((obj["uniques"] as? [String]) ?? []).map(Unique.init)
        }
        modOptionsCache[mod] = result
        return result
    }
    /// Unciv ModCompatibility.isAudioVisualMod: declared by ModOptions, else guessed from non-empty music/sounds/voices folders or atlas files.
    static func isAudioVisualMod(_ mod: String) -> Bool {
        let uniques = modOptionUniques(of: mod)
        if uniques.contains(where: { $0.pattern == "Should only be used as permanent audiovisual mod" || $0.pattern == "Can be used as permanent audiovisual mod" }) { return true }
        if uniques.contains(where: { $0.pattern == "Cannot be used as permanent audiovisual mod" }) { return false }
        let root = modsDirectory.appendingPathComponent(mod)
        let fm = FileManager.default
        for sub in ["music", "sounds", "voices"] {
            if let items = try? fm.contentsOfDirectory(atPath: root.appendingPathComponent(sub).path), !items.isEmpty { return true }
        }
        return ((try? fm.contentsOfDirectory(atPath: root.path)) ?? []).contains { $0.hasSuffix(".atlas") }
    }
    /// Unciv ModCompatibility.modNameFilter: exact name, or "*part*" (case-insensitive, at least 3 characters).
    static func modNameFilter(_ modName: String, _ filter: String) -> Bool {
        if modName == filter { return true }
        guard filter.count >= 3, filter.hasPrefix("*"), filter.hasSuffix("*") else { return false }
        return modName.lowercased().contains(filter.dropFirst().dropLast().lowercased())
    }
    private static func modIncompatible(_ a: String, _ b: String) -> Bool {
        modOptionUniques(of: a).contains { $0.pattern == "Mod is incompatible with []" && modNameFilter(b, $0.param(0)) }
            || modOptionUniques(of: b).contains { $0.pattern == "Mod is incompatible with []" && modNameFilter(a, $0.param(0)) }
    }
    /// `base`: the base ruleset chosen with the mods (Unciv passes the selected one; a "Mod requires [it]" is met by it).
    private static func modRequirementsMet(_ mod: String, others: [String], base: String) -> Bool {
        for u in modOptionUniques(of: mod) where u.pattern == "Mod requires []" {
            if modNameFilter(base, u.param(0)) { continue }
            if !others.contains(where: { modNameFilter($0, u.param(0)) }) { return false }
        }
        return true
    }
    /// Unciv ModCompatibility.isExtensionMod + meetsBaseRequirements: whether the mod is listed at all.
    /// Unciv tests against the base ruleset chosen on the page (ModCheckboxTable.setBaseRuleset, ModCompatibility.kt:100-114):
    /// the screens pass it as `base`; the other extension mods (base-ruleset mods left out) may meet a "Mod requires".
    static func modMeetsBaseRequirements(_ mod: String, base: String = baseRulesetName) -> Bool {
        let uniques = modOptionUniques(of: mod)
        if uniques.contains(where: { $0.pattern == "Should only be used as permanent audiovisual mod" }) { return false }
        if uniques.contains(where: { $0.pattern == "Mod is incompatible with []" && modNameFilter(base, $0.param(0)) }) { return false }
        return modRequirementsMet(mod, others: availableExtensionMods().filter { $0 != mod }, base: base)
    }
    /// Unciv ModCompatibility.meetsAllRequirements: allowed together with the other selected extension mods.
    static func modMeetsAllRequirements(_ mod: String, selected: [String], base: String = baseRulesetName) -> Bool {
        let others = selected.filter { $0 != mod }
        if others.contains(where: { modIncompatible(mod, $0) }) { return false }
        return modRequirementsMet(mod, others: others, base: base)
    }
    /// Unciv ModCheckboxTable.disableIncompatibleMods: drop selections that no longer meet their requirements.
    static func pruneModSelection(_ selected: [String], base: String = baseRulesetName) -> [String] {
        var current = selected
        while let bad = current.first(where: { !modMeetsAllRequirements($0, selected: current, base: base) }) { current.removeAll { $0 == bad } }
        return current
    }
    /// `rename` no longer does anything (a mod is read with its own names); kept for the callers that pass it
    static func cleanModJSON(_ data: Data, rename: Bool = false) -> Data? {
        guard var text = String(data: data, encoding: .utf8) else { return nil }
        var out = "", inStr = false, i = text.startIndex
        // libGDX JsonReader takes a line break between two values for the comma it leaves out (`{...}\n{...}`,
        // `"a":1\n"b":2`; a blank or a tab between them is an error there): `closed` - the last thing written ended a
        // value, `broke` - a line break came after it, `inLiteral` - inside an unquoted number / true / false / null
        var closed = false, broke = false, inLiteral = false
        func separate() { if closed && broke { out.append(",") }; closed = false; broke = false }
        while i < text.endIndex {
            let c = text[i]
            if inStr { out.append(c); if c == "\\" { let n = text.index(after: i); if n < text.endIndex { out.append(text[n]); i = text.index(after: n); continue } }; if c == "\"" { inStr = false; closed = true; broke = false }; i = text.index(after: i); continue }
            if c == "\"" { separate(); inLiteral = false; inStr = true; out.append(c); i = text.index(after: i); continue }
            // libGDX JsonReader ends a `//` comment at '\n', which a CRLF file's "\r\n" (one Character in Swift) holds
            if text[i...].hasPrefix("//") { inLiteral = false; if let nl = text[i...].firstIndex(where: { $0 == "\n" || $0 == "\r\n" }) { i = nl } else { break }; continue }
            // a block comment ends at the first "*/" after its "/*" - `/*/` opens one (`/*// a note` in RekMOD's TileImprovements)
            if text[i...].hasPrefix("/*") { inLiteral = false; let from = text.index(i, offsetBy: 2, limitedBy: text.endIndex) ?? text.endIndex
                if let end = text[from...].range(of: "*/") { i = end.upperBound } else { break }; continue }
            switch c {
            case "\n", "\r\n": inLiteral = false; if closed { broke = true }
            case " ", "\t", "\r": inLiteral = false
            case "{", "[": separate(); inLiteral = false
            case "}", "]": closed = true; broke = false; inLiteral = false
            case ",", ":": closed = false; broke = false; inLiteral = false
            default: if !inLiteral { separate(); inLiteral = true }; closed = true; broke = false
            }
            out.append(c); i = text.index(after: i)
        }
        text = out.replacingOccurrences(of: ",\\s*([\\]}])", with: "$1", options: .regularExpression)
        // A mod's names were once mapped to the names this port's rulesets used to have (GameData/Rulesets/renames.json,
        // "Settler" to "Pioneer", "Warrior" to "Brave", ...); the rulesets have Unciv's names now, so that turned a mod's
        // "unitsToRemove": ["Settler"] or a unit's "Warrior" into names no ruleset has - Unciv reads them as written
        // What the cleaning leaves for JSONSerialization to refuse - an unquoted string value or name, a line break inside a
        // quoted string - is read as libGDX's JsonReader reads it (GdxJsonReader.parse)
        guard let obj = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) ?? String(data: data, encoding: .utf8).flatMap({ GdxJsonReader.parse($0) }),
              JSONSerialization.isValidJSONObject(obj) else { return nil }
        return try? JSONSerialization.data(withJSONObject: obj)
    }

    /// Unciv Ruleset.createHashmap (Ruleset.kt:209-221): a file's entries into a LinkedHashMap by name - an entry
    /// whose name came before replaces the earlier one's value and keeps its place (RekMOD lists "Haka War Dance" and
    /// "Range Defence" twice in UnitPromotions.json). The entries in that map's order.
    static func uncivNamedOrder<T>(_ list: [T], _ name: KeyPath<T, String>) -> [T] {
        var index: [String: Int] = [:], out: [T] = []
        for e in list { if let k = index[e[keyPath: name]] { out[k] = e } else { index[e[keyPath: name]] = out.count; out.append(e) } }
        return out
    }
    /// `alone`: the mod `name` read on its own, as Unciv's RulesetCache holds every mod (loadSingleRuleset: `Ruleset().load(
    /// modFolder.child("jsons"))`, RulesetCache.kt:82-99) - an extension mod's own files and nothing else, no base ruleset
    /// under them and none of the Vanilla fallbacks Ruleset.load gives a base ruleset mod (Ruleset.kt:558-575); a base
    /// ruleset mod is read as without it. UniqueAutoUpdater.getDeprecatedReplaceableUniques asks getReplacementText of such
    /// a ruleset (its `mod`, UniqueAutoUpdater.kt:57-59).
    init(named name: String, mods: [String] = [], alone: Bool = false) throws {
        self.mods = mods
        let modRoots = mods.map { Ruleset.modsDirectory.appendingPathComponent($0) }
        /// Unciv ModOptions.*ToRemove of each mod, applied while that mod is added (Ruleset.add).
        let modRemovals: [[String: [String]]] = modRoots.map { root in
            guard let url = Ruleset.modFileURL(root, "ModOptions"), let raw = try? Data(contentsOf: url), let cleaned = Ruleset.cleanModJSON(raw),
                  let obj = (try? JSONSerialization.jsonObject(with: cleaned)) as? [String: Any] else { return [:] }
            var out: [String: [String]] = [:]
            for key in ["beliefsToRemove", "buildingsToRemove", "nationsToRemove", "policyBranchesToRemove", "policiesToRemove", "religionsToRemove", "techsToRemove", "unitsToRemove"] { out[key] = obj[key] as? [String] ?? [] }
            return out
        }
        /// Unciv RulesetCache.getComplexRuleset: the base is a ruleset the game ships with, or a mod whose ModOptions say
        /// `isBaseRuleset` (RulesetCache.loadRulesets reads both into one cache); anything else falls back to Vanilla.
        let isBaseMod = !Ruleset.builtinBaseRulesets.contains(name) && Ruleset.isBaseRulesetMod(name)
        let baseModRoot: URL? = Ruleset.builtinBaseRulesets.contains(name) ? nil : (isBaseMod || alone ? Ruleset.modsDirectory.appendingPathComponent(name) : nil)
        let builtinName = baseModRoot == nil && !Ruleset.builtinBaseRulesets.contains(name) ? Ruleset.vanillaRulesetName : name
        /// One base file as Ruleset.load reads it: nil when the source has no such file (a shipped ruleset always has its
        /// required ones). Unciv reads its own jsons with libGDX's JsonReader, which tolerates comments and trailing commas.
        func rawBuiltin(_ ruleset: String, _ file: String) throws -> Any? {
            guard let url = Bundle.main.url(forResource: file, withExtension: "json", subdirectory: "GameData/Rulesets/\(ruleset)") else { return nil }
            let rawBase = try Data(contentsOf: url)
            if let strict = try? JSONSerialization.jsonObject(with: rawBase) { return strict }
            return try JSONSerialization.jsonObject(with: Ruleset.cleanModJSON(rawBase) ?? rawBase)
        }
        func rawBase(_ file: String) throws -> Any? {
            guard let root = baseModRoot else { return try rawBuiltin(builtinName, file) }
            guard let url = Ruleset.modFileURL(root, file), let raw = try? Data(contentsOf: url), let cleaned = Ruleset.cleanModJSON(raw) else { return nil }
            return try? JSONSerialization.jsonObject(with: cleaned)
        }
        /// Unciv Ruleset.policies (a LinkedHashMap of the branches and their policies, by name) in its iteration order,
        /// as Ruleset.load builds it and Ruleset.add changes it: see `policyMapOrder` below.
        var policyMapOrder: [String] = []
        var origins: [String: String] = [:]
        /// The named entries of one file's JSON: a tech column's techs, a policy branch and its policies, else each entry
        func entryNames(_ obj: Any, _ file: String) -> [String] {
            let list = (obj as? [[String: Any]]) ?? []
            switch file {
            case "Techs": return list.flatMap { (($0["techs"] as? [[String: Any]]) ?? []).compactMap { $0["name"] as? String } }
            case "Policies": return Ruleset.policyEntries(obj).flatMap { [$0.branch] + $0.policies }
            default: return list.compactMap { $0["name"] as? String }
            }
        }
        /// Base file plus, for each mod, its entries added as Ruleset.add adds them.
        func load<T: Decodable>(_ file: String, as: T.Type) throws -> T {
            var base: Any
            // Unciv Ruleset.load reads a file only `if (file.exists())` (Ruleset.kt:388-555): a file the base ruleset does not
            // have - Vanilla has no Beliefs, Events, Personalities, Religions or UnitNameGroups - is empty, and a mod's
            // entries are added to that (Ruleset.add), as they are to a base ruleset mod's missing file
            if let raw = try rawBase(file) { base = raw; for n in entryNames(raw, file) { origins["\(file)/\(n)"] = baseModRoot == nil ? builtinName : name } }
            else { base = ["GlobalUniques", "ModOptions"].contains(file) ? [String: Any]() : [Any]() }
            if isBaseMod {
                // Unciv Ruleset.load, `if (modOptions.isBaseRuleset)`: what a base-ruleset mod leaves out comes from Vanilla -
                // unit types, victories, speeds, difficulties and city-state types when there are none, ruins and global
                // uniques when the file is missing (Unciv also drops city-state type uniques that do not validate against
                // the mod; those of Vanilla are kept whole here)
                let isEmpty = (base as? [Any])?.isEmpty ?? false
                let fileMissing = (try? rawBase(file)) == nil
                switch file {
                case "UnitTypes", "VictoryTypes", "Speeds", "Difficulties", "CityStateTypes":
                    if isEmpty, let v = try rawBuiltin(Ruleset.vanillaRulesetName, file) { base = v; for n in entryNames(v, file) { origins["\(file)/\(n)"] = Ruleset.vanillaRulesetName } }
                case "Ruins", "GlobalUniques":
                    if fileMissing, let v = try rawBuiltin(Ruleset.vanillaRulesetName, file) { base = v; for n in entryNames(v, file) { origins["\(file)/\(n)"] = Ruleset.vanillaRulesetName } }
                default: break
                }
            }
            let isPolicies = file == "Policies"
            if isPolicies {
                base = Ruleset.nameBranchFinishers(base)
                // Ruleset.load: each branch, then its policies
                policyMapOrder = Ruleset.policyEntries(base).flatMap { [$0.branch] + $0.policies }
            }
            /// The policies a removal or override took out of `base` leave the map; a branch's own entry stays
            /// (Ruleset.add's removePolicyBranch removes `branch.policies` from `policies`, not the branch).
            func dropPolicies(_ before: Any, _ after: Any) {
                let left = Set(Ruleset.policyEntries(after).flatMap { $0.policies })
                let gone = Set(Ruleset.policyEntries(before).flatMap { $0.policies }).subtracting(left)
                if !gone.isEmpty { policyMapOrder.removeAll { gone.contains($0) } }
            }
            for (rootIndex, root) in modRoots.enumerated() {
                let removals = modRemovals[rootIndex]
                let beforeRemovals = base
                base = Ruleset.applyRemovals(base, file: file, removals: removals, afterMerge: false)
                if isPolicies { dropPolicies(beforeRemovals, base) }
                guard let modURL = Ruleset.modFileURL(root, file), let raw = try? Data(contentsOf: modURL), let cleaned = Ruleset.cleanModJSON(raw), var modObj = try? JSONSerialization.jsonObject(with: cleaned) else {
                    let beforeAfterRemovals = base
                    base = Ruleset.applyRemovals(base, file: file, removals: removals, afterMerge: true)
                    if isPolicies { dropPolicies(beforeAfterRemovals, base) }
                    continue
                }
                if isPolicies {
                    modObj = Ruleset.nameBranchFinishers(modObj)
                    // overriddenPolicyBranches: their policies leave the map, then `policies.putAll(ruleset.policies)` - a
                    // name the map holds keeps its place (the overridden branch's own entry among them), a new one goes last
                    let modEntries = Ruleset.policyEntries(modObj)
                    let overridden = Set(modEntries.map { $0.branch })
                    let gone = Set(Ruleset.policyEntries(base).filter { overridden.contains($0.branch) }.flatMap { $0.policies })
                    policyMapOrder.removeAll { gone.contains($0) }
                    var present = Set(policyMapOrder)
                    for e in modEntries { for n in [e.branch] + e.policies where !present.contains(n) { policyMapOrder.append(n); present.insert(n) } }
                }
                for n in entryNames(modObj, file) { origins["\(file)/\(n)"] = mods[rootIndex] }
                base = Ruleset.merge(base, modObj, file: file)
                let beforeAfterRemovals = base
                base = Ruleset.applyRemovals(base, file: file, removals: removals, afterMerge: true)
                if isPolicies { dropPolicies(beforeAfterRemovals, base) }
            }
            return try Ruleset.decodeAsGdx(T.self, base)
        }
        /// The keys of one object field of every named entry, in the json's order (a libGDX-read Counter keeps it):
        /// the base file, then each mod's, a later definition of a name replacing the earlier one as Ruleset.add's putAll
        /// does. JSONSerialization keeps no key order, so the files are walked again (UncivSave.keyOrders).
        func jsonFieldKeyOrders(_ file: String, _ fields: Set<String>) -> [String: [String: [String]]] {
            var sources: [Data] = []
            if let root = baseModRoot {
                if let url = Ruleset.modFileURL(root, file), let raw = try? Data(contentsOf: url), let cleaned = Ruleset.cleanModJSON(raw) { sources.append(cleaned) }
            } else if let url = Bundle.main.url(forResource: file, withExtension: "json", subdirectory: "GameData/Rulesets/\(builtinName)"), let raw = try? Data(contentsOf: url) {
                sources.append(Ruleset.cleanModJSON(raw) ?? raw)
            }
            for root in modRoots {
                if let url = Ruleset.modFileURL(root, file), let raw = try? Data(contentsOf: url), let cleaned = Ruleset.cleanModJSON(raw) { sources.append(cleaned) }
            }
            var out: [String: [String: [String]]] = [:]   // field -> entry name -> keys
            for data in sources {
                guard let list = (try? JSONSerialization.jsonObject(with: data)) as? [Any] else { continue }
                let orders = UncivSave.keyOrders(data) { stack in
                    guard stack.count == 2, case .array(let i) = stack[0], case .object(let k?) = stack[1], fields.contains(k) else { return nil }
                    return "\(i)/\(k)"
                }
                for (i, e) in list.enumerated() {
                    guard let n = (e as? [String: Any])?["name"] as? String else { continue }
                    for f in fields { out[f, default: [:]][n] = orders["\(i)/\(f)"] ?? [] }
                }
            }
            return out
        }
        let terrainList = try load("Terrains", as: [Terrain].self)
        terrains = Dictionary(uniqueKeysWithValues: terrainList.map { ($0.name, $0) })
        baseTerrains = terrainList.filter { $0.type == .land || $0.type == .water }
        terrainOrder = terrainList.map { $0.name }
        terrainFeatures = terrainList.filter { $0.type == .terrainFeature }

        let ut = try load("UnitTypes", as: [UnitType].self)
        unitTypes = Dictionary(uniqueKeysWithValues: ut.map { ($0.name, $0) })
        unitTypeOrder = ut.map { $0.name }   // Unciv sorts some things by the ruleset's own order
        let unitList = try load("Units", as: [UnitDef].self)
        units = Dictionary(unitList.map { ($0.name, $0) }, uniquingKeysWith: { _, b in b })
        unitOrder = Ruleset.uncivNamedOrder(unitList, \.name).map { $0.name }
        unitOrderIndex = Dictionary(unitOrder.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: { a, _ in a })
        var buildingList = try load("Buildings", as: [BuildingDef].self)
        let buildingKeyOrders = jsonFieldKeyOrders("Buildings", ["specialistSlots", "greatPersonPoints"])
        for k in buildingList.indices {
            buildingList[k].specialistSlotsOrder = buildingKeyOrders["specialistSlots"]?[buildingList[k].name] ?? []
            buildingList[k].greatPersonPointsOrder = buildingKeyOrders["greatPersonPoints"]?[buildingList[k].name] ?? []
        }
        buildings = Dictionary(buildingList.map { ($0.name, $0) }, uniquingKeysWith: { _, b in b })
        capitalIndicators = Set(buildingList.filter { b in b.uniqueObjects.contains { $0.pattern == "Indicates the capital city" } }.map { $0.name })
        buildingOrder = Ruleset.uncivNamedOrder(buildingList, \.name).map { $0.name }
        buildingOrderIndex = Dictionary(buildingOrder.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: { a, _ in a })

        let columns = try load("Techs", as: [TechColumn].self)
        techColumns = columns
        var techDict: [String: TechDef] = [:]
        for col in columns {
            for var t in col.techs {
                t.column = col.columnNumber; t.era = col.era
                t.columnBuildingCost = col.buildingCost; t.columnWonderCost = col.wonderCost
                if t.cost == 0 { t.cost = col.techCost }   // Unciv Ruleset: a technology keeps a cost it declares itself
                techDict[t.name] = t
            }
        }
        techs = techDict

        let nationList = try load("Nations", as: [NationDef].self)
        nations = Dictionary(nationList.map { ($0.name, $0) }, uniquingKeysWith: { _, b in b })
        var seenNations = Set<String>()
        nationOrder = nationList.map { $0.name }.filter { seenNations.insert($0).inserted }
        majorNations = nationList.filter { $0.isMajor }
        eras = try load("Eras", as: [EraDef].self)
        let resList = try load("TileResources", as: [ResourceDef].self)
        resources = Dictionary(resList.map { ($0.name, $0) }, uniquingKeysWith: { _, b in b })
        resourceOrder = Ruleset.uncivNamedOrder(resList, \.name).map { $0.name }
        let impList = try load("TileImprovements", as: [ImprovementDef].self)
        improvements = Dictionary(impList.map { ($0.name, $0) }, uniquingKeysWith: { _, b in b })
        improvementOrder = Ruleset.uncivNamedOrder(impList, \.name).map { $0.name }
        // Unciv TileResource.getImprovements: improvement + improvedBy + improvements with "Improves [resourceFilter] resource in this tile"
        var resourceImps: [String: Set<String>] = [:]
        let improvesUniques = impList.map { imp in (imp.name, imp.uniques.map(Unique.init).filter { $0.pattern == "Improves [] resource in this tile" }.map { $0.param(0) }) }
        for r in resList {
            var set = Set(r.improvedBy)
            if let i = r.improvement { set.insert(i) }
            for (impName, filters) in improvesUniques where filters.contains(where: { $0 == r.name || $0 == r.resourceType || $0 == "All" }) { set.insert(impName) }
            resourceImps[r.name] = set
        }
        resourceImprovements = resourceImps
        resourcesWithLocalUniques = Set(resources.values.filter { r in r.uniqueObjects.contains { $0.isLocalEffect } }.map { $0.name })
        resourceEmpireUniquePatterns = Set(resources.values.flatMap { r in r.uniqueObjects.filter { !$0.isLocalEffect }.map { $0.pattern } })
        let promoList = try load("UnitPromotions", as: [PromotionDef].self)
        promotions = Dictionary(promoList.map { ($0.name, $0) }, uniquingKeysWith: { _, b in b })
        promotionOrder = Ruleset.uncivNamedOrder(promoList, \.name)
        policyBranches = try load("Policies", as: [PolicyBranch].self)
        var pdict: [String: PolicyDef] = [:], branchOf: [String: String] = [:]
        for b in policyBranches { for p in b.policies { pdict[p.name] = p; branchOf[p.name] = b.name } }
        policies = pdict; policyBranchOf = branchOf
        policyOrder = policyMapOrder.filter { pdict[$0] != nil || branchOf.values.contains($0) }
        // Unciv's policies map by object, for the mod checker: the base read alone, or (with mods) added to an empty ruleset
        // and each mod added after it (RulesetCache.getComplexRuleset)
        let basePolicies = PolicyMapSimulation.load(try? rawBase("Policies"), source: 0)
        if mods.isEmpty { policyMapDuplicates = basePolicies.duplicates } else {
            var sim = PolicyMapSimulation.load(nil, source: -1)
            sim.add(basePolicies, branchesToRemove: [], policiesToRemove: [])
            for (i, root) in modRoots.enumerated() {
                let raw = Ruleset.modFileURL(root, "Policies").flatMap { try? Data(contentsOf: $0) }.flatMap { Ruleset.cleanModJSON($0) }.flatMap { try? JSONSerialization.jsonObject(with: $0) }
                sim.add(PolicyMapSimulation.load(raw, source: i + 1), branchesToRemove: modRemovals[i]["policyBranchesToRemove"] ?? [], policiesToRemove: modRemovals[i]["policiesToRemove"] ?? [])
            }
            policyMapDuplicates = sim.duplicates
        }
        ruins = try load("Ruins", as: [RuinDef].self)
        difficulties = try load("Difficulties", as: [DifficultyDef].self)
        speeds = try load("Speeds", as: [SpeedDef].self)
        victories = try load("VictoryTypes", as: [VictoryDef].self)
        let globalUniquesDef = try load("GlobalUniques", as: GlobalUniquesDef.self)
        globalUniques = globalUniquesDef.uniqueObjects
        globalUnitUniques = globalUniquesDef.unitUniques.map(Unique.init)
        globalUniquesCivilopediaText = globalUniquesDef.civilopediaText
        globalUniquesName = mods.isEmpty ? globalUniquesDef.name : "Global Uniques"
        naturalWonders = terrainList.filter { $0.type == .naturalWonder }
        var specList = try load("Specialists", as: [SpecialistDef].self)
        let specialistKeyOrders = jsonFieldKeyOrders("Specialists", ["greatPersonPoints"])
        for k in specList.indices { specList[k].greatPersonPointsOrder = specialistKeyOrders["greatPersonPoints"]?[specList[k].name] ?? [] }
        specialists = Dictionary(specList.map { ($0.name, $0) }, uniquingKeysWith: { _, b in b })
        specialistOrder = Ruleset.uncivNamedOrder(specList, \.name).map(\.name)
        let cst = try load("CityStateTypes", as: [CityStateTypeDef].self)
        cityStateTypes = Dictionary(cst.map { ($0.name, $0) }, uniquingKeysWith: { _, b in b })
        cityStateTypeOrder = Ruleset.uncivNamedOrder(cst, \.name).map(\.name)
        cityStateNations = nationList.filter { $0.isCityState }
        let beliefList = (try? load("Beliefs", as: [BeliefDef].self)) ?? []
        beliefs = Dictionary(beliefList.map { ($0.name, $0) }, uniquingKeysWith: { _, b in b })
        self.beliefList = Ruleset.uncivNamedOrder(beliefList, \.name)
        religionNames = (try? load("Religions", as: [String].self)) ?? []
        let modOptions = try? load("ModOptions", as: ModOptionsDef.self)
        constants = modOptions?.constants ?? ModConstants()
        modOptionUniques = (modOptions?.uniques ?? []).map(Unique.init)
        quests = (try? load("Quests", as: [QuestDef].self)) ?? []
        let persList = (try? load("Personalities", as: [PersonalityDef].self)) ?? []
        personalities = Dictionary(persList.map { ($0.name, $0) }, uniquingKeysWith: { _, b in b })
        var seenPersonalities = Set<String>()
        personalityOrder = persList.map { $0.name }.filter { seenPersonalities.insert($0).inserted }
        let groups = (try? load("UnitNameGroups", as: [UnitNameGroup].self)) ?? []
        unitNameGroups = Dictionary(groups.map { ($0.name, $0.unitNames) }, uniquingKeysWith: { a, _ in a })
        unitNameGroupList = Ruleset.uncivNamedOrder(groups, \.name)
        events = (try? load("Events", as: [EventDef].self)) ?? []
        originOf = origins
        // Unciv Ruleset.load (Ruleset.kt:579-600), for a base-ruleset mod with no city-state types: Vanilla's types are
        // copied with only the uniques `UniqueValidator(this@Ruleset).checkUnique(Unique(it), null).isEmpty()` - checked
        // against the mod as Ruleset.load has it, alone (extension mods are added to it after, RulesetCache.getComplexRuleset
        // → Ruleset.add, and a type one of them brings stays as it brings it). Ours kept them whole, so a mod without the
        // Medieval era still had "<starting from the [Medieval era]>" bonuses.
        if isBaseMod {
            let fromVanilla = cityStateTypeOrder.filter { originOf["CityStateTypes/\($0)"] == Ruleset.vanillaRulesetName }
            if !fromVanilla.isEmpty {
                let modAlone = mods.isEmpty ? self : ((try? Ruleset(named: name, mods: [])) ?? self)
                let valid: (String) -> Bool = { RulesetValidator.checkUniqueIsEmpty($0, ruleset: modAlone) }
                for n in fromVanilla { cityStateTypes[n]?.keepUniques(where: valid) }
            }
        }
    }

    func beliefs(ofType t: String) -> [BeliefDef] { beliefs.values.filter { $0.type == t }.sorted { $0.name < $1.name } }
    /// Unciv Civilization.getPersonality (Civilization.kt:471-474): `ruleset.personalities[nation.personality] ?:
    /// Personality.neutralPersonality` - a nation naming no personality is neutral even when a personality carries its
    /// leader's name (Brave-New-World's Poland, "Casimir III", on Gods & Kings; ours took that one: 0.8 food, 1.4 gold)
    func personality(for nation: NationDef?) -> PersonalityDef {
        if let key = nation?.personality, let p = personalities[key] { return p }
        return .neutral
    }

    /// Unciv RulesetObject.matchesFilter, simplified for JSON entries: the name, "All", or a unique on the object.
    private static func entryMatches(_ entry: [String: Any], _ filter: String) -> Bool {
        if filter == "All" || filter == "all" { return true }
        if (entry["name"] as? String) == filter { return true }
        return ((entry["uniques"] as? [String]) ?? []).contains(filter)
    }
    /// Unciv Ruleset.add: buildings/nations/techs/units/policy branches are removed before the mod's entries are added;
    /// beliefs, policies and religions after. Removed religions are also cleared from nations' favoredReligion.
    private static func applyRemovals(_ base: Any, file: String, removals: [String: [String]], afterMerge: Bool) -> Any {
        func strip(_ list: [[String: Any]], _ filters: [String]) -> [[String: Any]] { filters.isEmpty ? list : list.filter { e in !filters.contains { entryMatches(e, $0) } } }
        switch (file, afterMerge) {
        case ("Buildings", false): return strip(base as? [[String: Any]] ?? [], removals["buildingsToRemove"] ?? [])
        case ("Nations", false): return strip(base as? [[String: Any]] ?? [], removals["nationsToRemove"] ?? [])
        case ("Units", false): return strip(base as? [[String: Any]] ?? [], removals["unitsToRemove"] ?? [])
        case ("Policies", false): return strip(base as? [[String: Any]] ?? [], removals["policyBranchesToRemove"] ?? [])
        case ("Techs", false):
            let filters = removals["techsToRemove"] ?? []
            guard !filters.isEmpty, var cols = base as? [[String: Any]] else { return base }
            for i in cols.indices { cols[i]["techs"] = strip((cols[i]["techs"] as? [[String: Any]]) ?? [], filters) }
            return cols
        case ("Beliefs", true): return strip(base as? [[String: Any]] ?? [], removals["beliefsToRemove"] ?? [])
        case ("Policies", true):
            let filters = removals["policiesToRemove"] ?? []
            guard !filters.isEmpty, var branches = base as? [[String: Any]] else { return base }
            for i in branches.indices { branches[i]["policies"] = strip((branches[i]["policies"] as? [[String: Any]]) ?? [], filters) }
            return branches
        case ("Religions", true):
            let gone = Set(removals["religionsToRemove"] ?? [])
            return gone.isEmpty ? base : ((base as? [String]) ?? []).filter { !gone.contains($0) }
        case ("Nations", true):
            let gone = Set(removals["religionsToRemove"] ?? [])
            guard !gone.isEmpty, var nations = base as? [[String: Any]] else { return base }
            for i in nations.indices where (nations[i]["favoredReligion"] as? String).map(gone.contains) == true { nations[i]["favoredReligion"] = nil }
            return nations
        default: return base
        }
    }

    private static func merge(_ base: Any, _ mod: Any, file: String) -> Any {
        // Unciv Ruleset.add: `religions.addAll(ruleset.religions)` - an ArrayList, so a name both list is listed twice
        if let baseNames = base as? [String], let modNames = mod as? [String] { return baseNames + modNames }
        if file == "GlobalUniques" {
            // Unciv GlobalUniques.combine: the uniques and unit uniques of every source, one after the other
            var out = (base as? [String: Any]) ?? [:]
            let m = (mod as? [String: Any]) ?? [:]
            out["uniques"] = ((out["uniques"] as? [Any]) ?? []) + ((m["uniques"] as? [Any]) ?? [])
            out["unitUniques"] = ((out["unitUniques"] as? [Any]) ?? []) + ((m["unitUniques"] as? [Any]) ?? [])
            return out
        }
        if file == "ModOptions" {
            // Unciv Ruleset.add: `modOptions.uniques.addAll(ruleset.modOptions.uniques)` and
            // `modOptions.constants.merge(ruleset.modOptions.constants)` - a constant the mod leaves at its default
            // does not undo another source's value
            var out = (base as? [String: Any]) ?? [:]
            let m = (mod as? [String: Any]) ?? [:]
            out["uniques"] = ((out["uniques"] as? [Any]) ?? []) + ((m["uniques"] as? [Any]) ?? [])
            out["constants"] = ModConstants.merge((out["constants"] as? [String: Any]) ?? [:], (m["constants"] as? [String: Any]) ?? [:])
            return out
        }
        guard var baseList = base as? [[String: Any]], let modList = mod as? [[String: Any]] else { return mod }
        if file == "Techs" {
            // Unciv Ruleset.add: `techColumns.addAll(ruleset.techColumns)` and `technologies.putAll(...)` - the mod's
            // columns are added after the base's (a number already used is used twice), each of its techs keeps the column
            // it was declared in, and a name already known keeps its place in the technologies map
            return baseList + modList
        }
        if file == "Policies" {
            // Unciv Ruleset.add: a branch the mod declares again is removed with all its policies, then the mod's branches
            // are put after the rest (`policyBranches.putAll`), so an overridden branch moves to the end
            let modNames = Set(modList.compactMap { $0["name"] as? String })
            baseList.removeAll { modNames.contains(($0["name"] as? String) ?? "") }
            return baseList + modList
        }
        for entry in modList {
            if let i = baseList.firstIndex(where: { ($0["name"] as? String) == (entry["name"] as? String) }) { baseList[i] = entry } else { baseList.append(entry) }
        }
        return baseList
    }

    /// Unciv Ruleset.load, Policies: every branch's last policy is renamed "<branch> Complete" whatever the file calls it
    /// (`branch.policies.last().name = branch.name + Policy.branchCompleteSuffix`).
    fileprivate static func nameBranchFinishers(_ obj: Any) -> Any {
        guard var branches = obj as? [[String: Any]] else { return obj }
        for i in branches.indices {
            guard let branchName = branches[i]["name"] as? String, var policies = branches[i]["policies"] as? [[String: Any]], !policies.isEmpty else { continue }
            policies[policies.count - 1]["name"] = branchName + " Complete"
            branches[i]["policies"] = policies
        }
        return branches
    }

    /// The branches of a Policies file and their policies' names, in file order.
    fileprivate static func policyEntries(_ obj: Any) -> [(branch: String, policies: [String])] {
        ((obj as? [[String: Any]]) ?? []).compactMap { b in
            guard let name = b["name"] as? String else { return nil }
            return (name, ((b["policies"] as? [[String: Any]]) ?? []).compactMap { $0["name"] as? String })
        }
    }

    /// The file a mod provides for one ruleset collection (Unciv: `<mod>/jsons/<file>.json`).
    static func modFileURL(_ root: URL, _ file: String) -> URL? {
        let candidates = [root.appendingPathComponent("jsons/\(file).json"), root.appendingPathComponent("jsons/Civ V - Vanilla/\(file).json"), root.appendingPathComponent("\(file).json")]
        return candidates.first(where: { FileManager.default.fileExists(atPath: $0.path) })
    }

    /// Unciv GameInfo.setGlobalTransients (4.22.11, #15787): `ruleset.difficulties[difficulty] ?:
    /// ruleset.difficulties.values.maxByOrNull { it.estimateDifficulty() }` - a name the ruleset lacks takes the hardest
    /// one, in Float arithmetic (the first of equals, maxByOrNull).
    func difficulty(_ name: String) -> DifficultyDef {
        if let d = difficulties.first(where: { $0.name == name }) { return d }
        func estimate(_ d: DifficultyDef) -> Float {
            Float(d.buildingCostModifier) + Float(d.policyCostModifier) + Float(d.researchCostModifier) + Float(d.unhappinessModifier)
                - Float(d.aiBuildingCostModifier) - Float(d.aiUnitCostModifier) - Float(d.aiUnhappinessModifier)
        }
        var best = difficulties[0]
        for d in difficulties.dropFirst() where estimate(d) > estimate(best) { best = d }
        return best
    }
    /// Unciv GameInfo.setGlobalTransients (5.0.4, 06a995e77): `ruleset.speeds[gameParameters.speed] ?: ... ruleset.speeds.values
    /// .minBy { abs(it.modifier - 1f) }` - an unknown speed takes "the middle-of-the-pack speed, the one whose general
    /// modifier is closest to 1" (the first of equals; it was the slowest, maxByOrNull { it.modifier }). An online game
    /// never gets here: its load is refused (SaveManager.MissingSpeed).
    func speed(_ name: String) -> SpeedDef {
        if let s = speeds.first(where: { $0.name == name }) { return s }
        var best = speeds[0]
        for s in speeds.dropFirst() where abs(Float(s.modifier) - 1) < abs(Float(best.modifier) - 1) { best = s }
        return best
    }
    /// Unciv's tutorial texts (GameData/Tutorials.json - Unciv 4.22.1's jsons/Tutorials.json as strict JSON,
    /// tools/strict_json.py), shown in the encyclopedia: Unciv Tutorial - name, category (nil when absent), steps (the
    /// popup's lines, also its Civilopedia lines) and civilopediaText as FormattedLines (links, empty lines, separators,
    /// pictures).
    struct TutorialDef: Decodable, Identifiable {
        var id: String { name }
        let name: String
        let category: String
        let steps: [String]
        let civilopediaText: [CivilopediaLine]
        let uniques: [String]
        private enum CodingKeys: String, CodingKey { case name, category, steps, civilopediaText, uniques }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            name = try c.decode(String.self, forKey: .name)
            category = try c.decodeIfPresent(String.self, forKey: .category) ?? ""
            steps = try c.decodeIfPresent([String].self, forKey: .steps) ?? []
            civilopediaText = try c.decodeIfPresent([CivilopediaLine].self, forKey: .civilopediaText) ?? []
            uniques = try c.decodeIfPresent([String].self, forKey: .uniques) ?? []
        }
    }
    /// Every tutorial in the file. "Will not be displayed in Civilopedia" is a rule about the ENCYCLOPEDIA, not
    /// about the tutorial: filtering it out here took the five it names - Introduction, Slow Start,
    /// OtherCivEncountered, BarbarianEncountered, EnemyCityNeedsConqueringWithMeleeUnit - away from the popup
    /// system too. Their step lists came back empty, and a tutorial with no steps is marked as seen and skipped,
    /// so the welcome text never appeared once and could never appear again. Use `civilopediaTutorials` for the
    /// encyclopedia; use this for everything else.
    static let tutorials: [TutorialDef] = {
        guard let url = Bundle.main.url(forResource: "Tutorials", withExtension: "json", subdirectory: "GameData"), let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([TutorialDef].self, from: data)) ?? []
    }()
    /// Unciv CivilopediaCategories.Tutorial: the encyclopedia hides the ones flagged for it.
    static var civilopediaTutorials: [TutorialDef] { tutorials.filter { !$0.uniques.hasUnique("Will not be displayed in Civilopedia") } }

    func eraIndex(_ name: String) -> Int { eras.firstIndex { $0.name == name } ?? 0 }
    /// Terrain elevation and sight-blocking flags parsed once from the terrain uniques.
    lazy var terrainElevation: [String: Int] = {
        var out: [String: Int] = [:]
        for t in terrains.values { for u in t.uniqueObjects where u.pattern == "Has an elevation of [] for visibility calculations" { out[t.name] = u.int(0) } }
        return out
    }()
    lazy var terrainBlocksSight: Set<String> = Set(terrains.values.filter { $0.uniques.hasUnique("Blocks line-of-sight from tiles at same elevation") }.map { $0.name })
    /// Unciv BaseUnit.setRuleset: each unit's rulesetUniqueObjects - its own uniques, the global unitUniques, its type's.
    lazy var unitRulesetUniques: [String: [Unique]] = {
        var out: [String: [Unique]] = [:]
        for (name, u) in units { out[name] = u.uniqueObjects + globalUnitUniques + (unitTypes[u.unitType]?.uniqueObjects ?? []) }
        return out
    }()
    /// The lazily built tables above and happinessLevelsThatAffectUniques, built now: Swift's `lazy` is not thread safe,
    /// and the world screen's turn runs on a background thread while the screens read the same ruleset. Unciv's
    /// equivalents are filled when the ruleset is loaded (Ruleset.updateBuildingCosts, BaseUnit.setRuleset).
    func buildLazyTables() {
        _ = terrainElevation; _ = terrainBlocksSight; _ = unitRulesetUniques; _ = happinessLevelsThatAffectUniques
    }
    func victory(_ name: String) -> VictoryDef? { victories.first { $0.name == name } }

    func era(named name: String) -> EraDef? { eras.first { $0.name == name } }
    var ancientEra: EraDef { eras[0] }

    /// Unciv Ruleset.updateBuildingCosts: a building without a cost takes its tech column's building cost (the wonder
    /// cost for any wonder); one with an unconditional "Unbuildable", or without any required tech column, keeps -1.
    func cost(of building: BuildingDef) -> Int {
        if building.cost != -1 { return building.cost }
        if building.uniqueObjects.contains(where: { $0.pattern == "Unbuildable" && $0.conditionals.isEmpty }) { return building.cost }
        // IHasUniques.techColumn: the highest column among the required techs (legacy requiredTech + "after discovering" availability)
        var required: [String] = building.requiredTech.map { [$0] } ?? []
        for pattern in ["Only available", "Can only be built"] {
            for u in building.uniqueObjects where u.pattern == pattern {
                for m in u.conditionals where m.pattern == "after discovering []" { required.append(m.param(0)) }
            }
        }
        // each tech's own column (Unciv Technology.column, the TechColumn object it was declared in - a mod's column may
        // repeat a number with other costs)
        let columns = required.compactMap { techs[$0] }
        guard var column = columns.first else { return building.cost }
        for c in columns.dropFirst() where c.column > column.column { column = c }   // maxByOrNull keeps the first highest
        return building.isAnyWonder ? column.columnWonderCost : column.columnBuildingCost
    }

    /// Units that are generic (not another nation's unique) or unique to the given nation, ignoring replaced base units.
    func availableUnitDefs(for nation: String) -> [UnitDef] {
        let uniqueReplaced = Set(units.values.filter { $0.uniqueTo == nation }.compactMap { $0.replaces })
        return units.values.filter { u in
            if u.isGreatPerson { return false }
            if let uniqueTo = u.uniqueTo { return uniqueTo == nation }
            return !uniqueReplaced.contains(u.name)
        }.sorted { (unitOrderIndex[$0.name] ?? .max) < (unitOrderIndex[$1.name] ?? .max) }
    }

    func availableBuildingDefs(for nation: String) -> [BuildingDef] {
        let uniqueReplaced = Set(buildings.values.filter { $0.uniqueTo == nation }.compactMap { $0.replaces })
        return buildings.values.filter { b in
            if let uniqueTo = b.uniqueTo { return uniqueTo == nation }
            return !uniqueReplaced.contains(b.name)
        }.sorted { (buildingOrderIndex[$0.name] ?? .max) < (buildingOrderIndex[$1.name] ?? .max) }
    }

    /// Promotions a unit of the given type may ever take.
    func promotions(forUnitType type: String) -> [PromotionDef] {
        promotionOrder.filter { $0.unitTypes.contains(type) }
    }
}

extension Ruleset {
    /// Unciv Ruleset.allHappinessLevelsThatAffectUniques: every happiness level that moving across it can
    /// change which uniques apply. Read from the conditionals themselves, never listed by hand.
    var happinessLevelsThatAffectUniques: Set<Int> {
        if let cached = happinessLevelsCache { return cached }
        var out: Set<Int> = []
        func scan(_ uniques: [Unique]) {
            for u in uniques {
                for c in u.conditionals {
                    switch c.pattern {
                    case "when below [] []": if c.params.count > 1, c.params[1] == "Happiness", let v = Int(c.params[0]) { out.insert(v) }
                    case "when above [] []": if c.params.count > 1, c.params[1] == "Happiness", let v = Int(c.params[0]) { out.insert(v) }
                    case "when between [] and [] []":
                        if c.params.count > 2, c.params[2] == "Happiness" {
                            if let lo = Int(c.params[0]) { out.insert(lo) }
                            if let hi = Int(c.params[1]) { out.insert(hi + 1) }
                        }
                    case "while the empire is happy": out.insert(0)
                    default: break
                    }
                }
            }
        }
        scan(globalUniques)
        for b in buildings.values { scan(b.uniqueObjects) }
        for p in policies.values { scan(p.uniqueObjects) }
        for b in policyBranches { scan(b.uniqueObjects); if let done = b.completion { scan(done.uniqueObjects) } }
        for n in nations.values { scan(n.uniqueObjects) }
        for u in units.values { scan(u.uniqueObjects) }
        for p in promotions.values { scan(p.uniqueObjects) }
        for i in improvements.values { scan(i.uniqueObjects) }
        for t in terrains.values { scan(t.uniqueObjects) }
        for r in resources.values { scan(r.uniqueObjects) }
        for t in techs.values { scan(t.uniqueObjects) }
        for b in beliefs.values { scan(b.uniqueObjects) }
        happinessLevelsCache = out
        return out
    }
}

// MARK: - RSINFO: the combined ruleset, as epochs-tools/mod/driver/ModDump.printRuleset prints Unciv's
extension Ruleset {
    /// One `RS` line per collection in Unciv's iteration order, with the fields the merge decides (Ruleset.add,
    /// *ToRemove, updateBuildingCosts, base-ruleset fallbacks) - a measuring instrument for mod loading, printed by
    /// --unciv-turndump when RSINFO is set; it changes nothing.
    func rsInfoLines() -> [String] {
        func esc(_ s: String) -> String { s.replacingOccurrences(of: " ", with: "_") }
        var out: [String] = []
        out.append("RS mods " + ([Ruleset.currentBaseRuleset] + mods).map(esc).joined(separator: ","))
        out.append("RS buildings \(buildingOrder.count) " + buildingOrder.compactMap { buildings[$0] }.map { "\(esc($0.name)):\(cost(of: $0)):\($0.uniques.count)" }.joined(separator: " "))
        out.append("RS units \(unitOrder.count) " + unitOrder.compactMap { units[$0] }.map { "\(esc($0.name)):\($0.cost):\($0.strength):\($0.movement):\($0.uniques.count)" }.joined(separator: " "))
        out.append("RS techs \(techOrder.count) " + techOrder.compactMap { techs[$0] }.map { "\(esc($0.name)):\($0.cost):\($0.column):\($0.uniques.count)" }.joined(separator: " "))
        out.append("RS nations \(nationOrder.count) " + nationOrder.compactMap { nations[$0] }.map { "\(esc($0.name)):\($0.uniques.count)" }.joined(separator: " "))
        var pol: [String] = []
        for n in policyOrder {
            if let b = policyBranches.first(where: { $0.name == n }) { pol.append("\(esc(n)):\(b.uniques.count)") }
            else if let p = policies[n] { pol.append("\(esc(n)):\(p.uniques.count)") }
        }
        out.append("RS policies \(pol.count) " + pol.joined(separator: " "))
        out.append("RS beliefs \(beliefList.count) " + beliefList.map { "\(esc($0.name)):\($0.type)" }.joined(separator: " "))
        out.append("RS religions \(religionNames.count) " + religionNames.map(esc).joined(separator: ","))
        out.append("RS eras \(eras.count) " + eras.enumerated().map { "\(esc($0.element.name)):\($0.offset)" }.joined(separator: " "))
        out.append("RS terrains \(terrainOrder.count) " + terrainOrder.map(esc).joined(separator: " "))
        out.append("RS improvements \(improvementOrder.count) " + improvementOrder.map(esc).joined(separator: " "))
        out.append("RS resources \(resourceOrder.count) " + resourceOrder.map(esc).joined(separator: " "))
        out.append("RS promotions \(promotionOrder.count) " + promotionOrder.map { esc($0.name) }.joined(separator: " "))
        out.append("RS unitTypes \(unitTypeOrder.count) " + unitTypeOrder.map(esc).joined(separator: " "))
        out.append("RS ruins \(ruins.count) " + ruins.map { esc($0.name) }.joined(separator: " "))
        out.append("RS speeds \(speeds.count) " + speeds.map { esc($0.name) }.joined(separator: " "))
        out.append("RS difficulties \(difficulties.count) " + difficulties.map { esc($0.name) }.joined(separator: " "))
        out.append("RS victories \(victories.count) " + victories.map { esc($0.name) }.joined(separator: " "))
        out.append("RS cityStateTypes \(cityStateTypes.count) " + cityStateTypes.values.sorted { $0.name < $1.name }.map { "\(esc($0.name)):\($0.uniques.count):\($0.friendBonusUniques.count):\($0.allyBonusUniques.count)" }.joined(separator: " "))
        out.append("RS specialists \(specialists.count) " + specialists.keys.sorted().map(esc).joined(separator: " "))
        out.append("RS events \(events.count) " + events.map { "\(esc($0.name)):\($0.choices.count)" }.joined(separator: " "))
        out.append("RS globalUniques " + globalUniques.map(\.text).joined(separator: " | "))
        out.append("RS globalUnitUniques " + globalUnitUniques.map(\.text).joined(separator: " | "))
        out.append("RS modOptions " + modOptionUniques.map(\.text).joined(separator: " | "))
        return out
    }
}
