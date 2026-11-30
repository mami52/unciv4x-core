// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation

/// Unciv's deprecated uniques: a UniqueType entry with @Deprecated (still working - FoodConsumptionBySpecialists in 4.22.1)
/// and every DeprecatedUniqueType (removed from UniqueType, kept "so that UniqueValidator can still warn mod authors to update
/// them, and UniqueAutoUpdater can still auto-update them", DeprecatedUniques.kt:6-15). `all` and `rulesetFiles` are generated
/// from the 4.22.1 sources (tools/deprecation/gen_deprecated.py, UniqueDeprecations.swift).
struct UniqueDeprecation {
    let name: String
    /// The deprecated unique's own text, with its parameters' names ("[relativeAmount]% maintenance cost for buildings [cityFilter]")
    let text: String
    /// The annotation's message ("as of 4.16.13")
    let message: String
    /// ReplaceWith's expression - alternatives joined by Constants.uniqueOrDelimiter (`" OR "`), "" for none
    let replaceWith: String
    /// DeprecationLevel.ERROR (the mod checker's ErrorOptionsOnly), else WARNING (WarningOptionsOnly)
    let isError: Bool
    /// A UniqueType entry (its parameter types decide the sign handling), not a DeprecatedUniqueType
    let typed: Bool

    /// UniqueType.uniqueTypeMap / DeprecatedUniqueType.uniqueTypeMap: by placeholder text (`associateBy`, the last entry wins)
    static let byPattern: [String: UniqueDeprecation] = {
        var d: [String: UniqueDeprecation] = [:]
        for x in all { d[Unique(x.text).pattern] = x }
        return d
    }()

    /// Unciv Unique.getDeprecationAnnotation (Unique.kt:155-156): the annotation of the unique's UniqueType, else of the
    /// DeprecatedUniqueType its placeholder text names (Unique.deprecatedType, Unique.kt:26)
    static func of(_ u: Unique) -> UniqueDeprecation? { byPattern[u.pattern] }

    /// Unciv String.getPlaceholderParameters (Translations.kt:473-493): the top-level [...] of the text, conditionals removed
    static func placeholderParameters(_ s: String) -> [String] {
        guard s.contains("[") else { return [] }
        var text = s
        if text.contains("<") { text = text.replacingOccurrences(of: "<[^>]*>", with: "", options: .regularExpression) }   // removeConditionals
        let chars = Array(text)
        var out: [String] = [], depth = 0, start = 0
        for (i, c) in chars.enumerated() {
            if c == "[" { if depth == 0 { start = i + 1 }; depth += 1 }
            if c == "]" && depth > 0 { depth -= 1; if depth == 0 { out.append(String(chars[start..<i])) } }
        }
        return out
    }

    /// Unciv Unique.getReplacementText (Unique.kt:185-252): each alternative of ReplaceWith with the unique's own parameters
    /// put in - the n-th [x] of the replacement takes the n-th [x] of the deprecated text, a number's sign carried over
    /// ("-[33]" read as "[-33]") -; one alternative is the answer, several are narrowed to those `valid` accepts (Unciv:
    /// `UniqueValidator(ruleset).checkUnique(Unique(it), null).isEmpty()`, RulesetValidator.checkUniqueIsEmpty on the
    /// ruleset getReplacementText is given), one left is the answer, else all of them (or the unsubstituted ones) joined by
    /// `", "`.
    static func replacementText(_ u: Unique, _ d: UniqueDeprecation, valid: (String) -> Bool) -> String {
        let deprecatedPlaceholders = placeholderParameters(d.text)
        let possible = d.replaceWith.components(separatedBy: "\" OR \"")
        let source = Array(d.text)
        func charBefore(_ chars: [Character], _ needle: String) -> Character? {
            guard let r = String(chars).range(of: needle) else { return nil }
            let pos = String(chars).distance(from: String(chars).startIndex, to: r.lowerBound)
            return pos > 0 ? chars[pos - 1] : nil
        }
        var final: [String] = []
        for candidate in possible {
            var result = candidate
            var seen: [String: Int] = [:]
            let candidateChars = Array(candidate)
            for parameter in placeholderParameters(candidate.replacingOccurrences(of: "<", with: " ")) {
                let hasSign = parameter.hasPrefix("-") || parameter.hasPrefix("+")
                let unsigned = hasSign ? String(parameter.dropFirst()) : parameter
                let times = seen[unsigned] ?? 0
                // getNthIndex: the times-th occurrence of this name among the deprecated text's parameters
                var n = -1, count = 0
                for (i, p) in deprecatedPlaceholders.enumerated() where p == unsigned { if count == times { n = i; break }; count += 1 }
                guard u.params.indices.contains(n) else { continue }
                seen[unsigned, default: 0] += 1
                var replacement = u.params[n]
                // `type == null || UniqueParameterType.Number in type.parameterTypeMap[n]`: Number is the [amount] parameter
                if !d.typed || unsigned == "amount" {
                    let before = charBefore(source, "[\(unsigned)]")
                    let deprecatedHadPlus = before == "+", deprecatedHadMinus = before == "-"
                    let deprecatedHadSign = deprecatedHadPlus || deprecatedHadMinus
                    let newHasMinus = charBefore(candidateChars, "[\(parameter)]") == "-"
                    let replacementHasMinus = replacement.hasPrefix("-"), replacementHasPlus = replacement.hasPrefix("+")
                    let replacementIsSigned = replacementHasPlus || replacementHasMinus
                    let replacementUnsigned = replacementIsSigned ? String(replacement.dropFirst()) : replacement
                    let shouldBeNegative = deprecatedHadMinus == newHasMinus ? replacementHasMinus : !replacementHasMinus
                    let shouldBeSigned = deprecatedHadSign && !newHasMinus || hasSign
                    if !(deprecatedHadSign || newHasMinus || replacementIsSigned) { }
                    else if shouldBeNegative { replacement = "-" + replacementUnsigned }
                    else if shouldBeSigned { replacement = "+" + replacementUnsigned }
                    else { replacement = replacementUnsigned }
                }
                if let r = result.range(of: "[\(parameter)]") { result.replaceSubrange(r, with: "[\(replacement)]") }   // replaceFirst
            }
            final.append(result)
        }
        if final.count == 1 { return final[0] }
        let withNoErrors = final.filter(valid)
        if withNoErrors.count == 1 { return withNoErrors[0] }
        return (withNoErrors.isEmpty ? possible : withNoErrors).joined(separator: "\", \"")
    }

    /// Unciv UniqueValidator.getDeprecationAnnotationErrors (UniqueValidator.kt:341-358): "<prefix> is deprecated <message>,
    /// replace with "<replacement>"" - WarningOptionsOnly for DeprecationLevel.WARNING ("Not user-visible"), else ErrorOptionsOnly
    static func errorText(prefix: String, _ u: Unique, _ d: UniqueDeprecation, valid: (String) -> Bool) -> (String, RulesetErrorSeverity) {
        var text = "\(prefix) is deprecated \(d.message)"
        if !d.replaceWith.isEmpty { text += ", replace with \"\(replacementText(u, d, valid: valid))\"" }
        return (text, d.isError ? .ErrorOptionsOnly : .WarningOptionsOnly)
    }

    /// Unciv UniqueAutoUpdater.getDeprecatedReplaceableUniques (UniqueAutoUpdater.kt:36-76): for every deprecated unique and
    /// modifier of the mod (each text once), its replacement as getReplacementText gives it on `mod` - the mod's own
    /// ruleset, an extension mod's without its base (Ruleset(named:alone:)) - followed down the chain of deprecations, the
    /// deprecated unique's modifiers appended (" <...>"), kept only when a check of it on `rulesetForValidation` finds
    /// nothing ("errors means no autoreplace"): with all the parameter severities when that ruleset is a base ruleset
    /// (`validationIsBase`: a combined one is, checkCombinedModLinks sets it), else an extension mod's. Old text to new.
    static func replaceableUniques(_ uniqueTexts: [String], mod: Ruleset, rulesetForValidation: Ruleset, validationIsBase: Bool) -> [String: String] {
        let all = uniqueTexts.map(Unique.init)
        var seen = Set<String>(), out: [String: String] = [:]
        let deprecated = all.filter { of($0) != nil } + all.flatMap(\.conditionals).filter { of($0) != nil }
        // one validator per ruleset for the run (UniqueAutoUpdater.kt:45; getReplacementText's own validators give the same
        // answers - a validator's caches only remember what it computed)
        let onMod = RulesetValidator.EmptyCheck(mod)
        let onValidation = rulesetForValidation === mod ? onMod : RulesetValidator.EmptyCheck(rulesetForValidation)
        let validOnMod: (String) -> Bool = { onMod.isEmpty($0) }
        let severities = validationIsBase ? UniqueParamSeverity.all : UniqueParamSeverity.extensionMod
        for u in deprecated {
            guard !seen.contains(u.text), let d = of(u) else { continue }
            seen.insert(u.text)
            var replacement = replacementText(u, d, valid: validOnMod)
            var steps = 0
            while let next = of(Unique(replacement)), steps < 50 { replacement = replacementText(Unique(replacement), next, valid: validOnMod); steps += 1 }
            for c in u.conditionals { replacement += " <\(c.text)>" }
            guard onValidation.isEmpty(replacement, severities: severities) else { continue }
            out[u.text] = replacement
        }
        return out
    }

    /// Unciv ModCheckTab.addModResult's replacements (ModCheckTab.kt:276-280): UniqueAutoUpdater.getDeprecatedReplaceableUniques(
    /// mod, combinedRuleset) - `mod` the mod as RulesetCache holds it (read on its own), combinedRuleset the ruleset the check
    /// ran on: the mod itself for "-none-" (`base` nil), else the mod on `base` (checkCombinedModLinks; the mod itself when
    /// that cannot be built, ModCheckTab.kt:177-184). A mod that cannot be read is not in RulesetCache: none.
    /// `checked`: the ruleset the mod check just read (RulesetValidator.check) - the mod itself for "-none-", else the
    /// combined one - so it is not read again (Unciv hands its combinedRuleset over, ModCheckTab.kt:190, 276)
    static func modCheckReplaceable(mod: String, base: String?, checked: Ruleset? = nil) -> [String: String] {
        guard let own = base == nil ? (checked ?? (try? Ruleset(named: mod, alone: true))) : (try? Ruleset(named: mod, alone: true)) else { return [:] }
        let combined = base.flatMap { b in checked ?? (try? Ruleset(named: b, mods: [mod])) }
        let texts = modUniqueTexts(modRoot: Ruleset.modsDirectory.appendingPathComponent(mod))
        return replaceableUniques(texts, mod: own, rulesetForValidation: combined ?? own,
                                  validationIsBase: combined != nil || Ruleset.isBaseRulesetMod(mod))
    }

    /// Unciv UniqueAutoUpdater.autoupdateUniques (UniqueAutoUpdater.kt:15-32): in each RulesetFile of the mod's jsons folder,
    /// every `"old"` becomes `"new"` and every `<old>` `<new>` (modifiers); the files are written back.
    static func autoupdate(modRoot: URL, _ replaceable: [String: String]) {
        let jsons = modRoot.appendingPathComponent("jsons")
        for file in rulesetFiles {
            let url = jsons.appendingPathComponent(file)
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), !isDir.boolValue,
                  var text = try? String(contentsOf: url, encoding: .utf8) else { continue }
            for (original, replacement) in replaceable {
                text = text.replacingOccurrences(of: "\"\(original)\"", with: "\"\(replacement)\"")
                text = text.replacingOccurrences(of: "<\(original)>", with: "<\(replacement)>")
            }
            try? text.write(to: url, atomically: true, encoding: .utf8)
        }
    }

    /// Ruleset.allUniques() of a mod as its files hold them: every string of a "uniques" list in its RulesetFiles, and a
    /// city-state type's friend and ally bonus uniques too (RulesetFile.CityStateTypes.getUniques, Ruleset.kt:91-94).
    /// The RulesetFiles that give getINamed or getNames alone (Religions, Specialists, Difficulties, Quests; Ruleset.kt:59,
    /// 77, 100-101) have no uniques there (getUniques defaults to none), so a deprecated unique in Difficulties.json or
    /// Quests.json is never offered for the autoupdate (Ruleset.kt:366)
    static let filesWithoutUniques: Set<String> = ["Religions.json", "Specialists.json", "Difficulties.json", "Quests.json"]
    static func modUniqueTexts(modRoot: URL) -> [String] {
        var out: [String] = []
        var keys: Set<String> = ["uniques"]
        func walk(_ v: Any) {
            if let d = v as? [String: Any] {
                for (k, x) in d { if keys.contains(k), let us = x as? [String] { out += us } else { walk(x) } }
            } else if let a = v as? [Any] { a.forEach(walk) }
        }
        for file in rulesetFiles where !filesWithoutUniques.contains(file) {
            keys = file == "CityStateTypes.json" ? ["uniques", "friendBonusUniques", "allyBonusUniques"] : ["uniques"]
            guard let raw = try? Data(contentsOf: modRoot.appendingPathComponent("jsons").appendingPathComponent(file)),
                  let cleaned = Ruleset.cleanModJSON(raw), let json = try? JSONSerialization.jsonObject(with: cleaned) else { continue }
            walk(json)
        }
        return out
    }

    /// Unique.getReplacementText as the 4.22.1 jar answers it against Gods & Kings (epochs-tools/kar2/uprobe AUProbe repl):
    /// parameters by position, a sign before [amount] carried into the replacement, the typed FoodConsumptionBySpecialists,
    /// a unique that is not deprecated, and the "OR" replacements narrowed by `UniqueValidator(ruleset).checkUnique(...)
    /// .isEmpty()` (RulesetValidator.checkUniqueIsEmpty) - one alternative left, several joined, none left and the
    /// unsubstituted ones joined, a parameter name the deprecated text does not have left as it is. Then UniqueAutoUpdater.
    /// getDeprecatedReplaceableUniques on an extension mod written for the test (the uniques of epochs-tools/kar2/mkmods.py's
    /// AuExt) against Gods & Kings and on its own ("-none-"), each map the jar's (AUProbe auto): getReplacementText on the
    /// mod read alone - "+[15]% Strength vs [Mounted]" keeps "<vs cities>" only, the mod not knowing Mounted - the chains
    /// followed, the modifiers appended, a deprecated modifier left out, and on its own the extension mod's severities.
    static func selfTest() -> (ok: Int, total: Int, failed: [String]) {
        let cases: [(String, String?)] = [
            ("[-33]% maintenance cost for buildings [in all cities]", "[-33]% maintenance cost for [all] buildings [in all cities]"),
            ("Receive triple Gold from Barbarian encampments and pillaging Cities", "Receive [+200]% Gold from Barbarian encampments and pillaging Cities"),
            ("+[15]% Strength if within [2] tiles of a [Mountain]", "[+15]% Strength <within [2] tiles of a [Mountain]>"),
            ("-[25]% Culture cost of acquiring tiles [in all cities]", "[-25]% Culture cost of natural border growth [in all cities]"),
            ("-[-25]% Gold cost of acquiring tiles [in all cities]", "[+25]% Gold cost of acquiring tiles [in all cities]"),
            ("+[20]% attack strength to all [Melee] units for [3] turns", "[+20]% Strength <when attacking> <for [Melee] units> <for [3] turns>"),
            ("[+50]% Food consumption by specialists [in all cities]", "[+50]% Food consumption by [Specialists] [in all cities]"),
            ("[+2 Culture] [in all cities] <with [Monument]>", nil),
            ("Incompatible with [Writing]", "Only available <before discovering [Writing]>"),
            ("Incompatible with [Tradition]", "Only available <before adopting [Tradition]>"),
            ("Incompatible with [Shock I]", "Only available <for units without [Shock I]>"),
            ("Requires [Monument]", "Only available <if [Monument] is constructed>"),
            ("Requires [Writing]", "Only available <if [Writing] is constructed>\", \"Only available <after discovering [Writing]>"),
            ("Requires [Tradition]", "Only available <after adopting [Tradition]>"),
            ("Requires [Medieval era]", "Only available <if [Medieval era] is constructed>\", \"Only available <starting from the [Medieval era]>\", \"Only available <after discovering [Medieval era]>"),
            ("Not displayed as an available construction without [Iron]", "Only available <with [Iron]>"),
            ("Not displayed as an available construction unless [Monument] is built", "Not displayed as an available construction without [Monument]"),
            ("Unlocked with [Tradition]", "Only available <after adopting [Tradition]>"),
            ("Normal vision when embarked", "[+1] Sight <for [Embarked] units>\", \"[+1] Sight <when [Embarked]>"),
            ("+[15]% Strength vs [Mounted]", "[+15]% Strength <vs [Mounted] units>\", \"[+15]% Strength <vs cities>"),
            ("-[10]% Strength vs [Wounded]", "[-10]% Strength <vs [Wounded] units>\", \"[-10]% Strength <vs cities>"),
            ("[+10]% Natural religion spread [in all cities] with [Writing]", "[10]% Natural religion spread [in all cities] <after discovering [Writing]>"),
            ("[+1 Gold] per turn from cities before [Writing]", "[stats] [in all cities] <before discovering [tech]>\", \"[stats] [in all cities] <before adopting [policy]>"),
            ("Can [Spread Religion] [2] times", "Can Spread Religion <[2] times> <after which this unit is consumed>\", \"Can remove other religions from cities <in [Friendly] tiles> <once> <after which this unit is consumed>"),
            ("Incompatible with [Nonexistent Thing]", "Only available <before adopting [policy/tech/promotion]>\", \"Only available <before discovering [policy/tech/promotion]>\", \"Only available <for units without [policy/tech/promotion]>"),
        ]
        var failed: [String] = []
        let gk = "Civ V - Gods & Kings"
        guard let rs = try? Ruleset(named: gk) else { return (0, cases.count + 2, ["no \(gk)"]) }
        for (text, expect) in cases {
            let u = Unique(text)
            let got = of(u).map { replacementText(u, $0, valid: { RulesetValidator.checkUniqueIsEmpty($0, ruleset: rs) }) }
            if got != expect { failed.append("\(text) -> \(got ?? "nil")") }
        }
        // the auto-update of an extension mod, written into the mods folder for the run and taken out after it
        let mod = "Epochs Selftest Autoupdate Mod"
        let folder = Ruleset.modsDirectory.appendingPathComponent(mod), jsons = folder.appendingPathComponent("jsons")
        try? FileManager.default.createDirectory(at: jsons, withIntermediateDirectories: true)
        let hall = ["[-33]% maintenance cost for buildings [in all cities]", "Incompatible with [Writing]", "Requires [Monument]",
                    "Not displayed as an available construction without [Au Tech]", "Unlocked with [Tradition]",
                    "Not displayed as an available construction unless [Monument] is built", "[+1 Culture] <for [Major]>",
                    "Double quantity of [Iron] produced <when at war>", "Double quantity of [Horses] produced <for [Major]>",
                    "[+10]% Natural religion spread [in all cities] with [Writing]", "-[20]% maintenance cost for buildings [in all cities]",
                    "[+1 Gold] from every [Shrine] in cities where this religion has at least [3] followers",
                    "Only available after [5] turns", "-50% food consumption by specialists", "[-50]% Food consumption by specialists [in all cities]"]
        let shrine = ["Requires [Au Tech]", "Incompatible with [Au Tech]", "Unlocked with [Au Tech]", "Requires [Writing]"]
        let warrior = ["+[15]% Strength vs [Mounted]", "-[10]% Strength vs [Wounded]", "Normal vision when embarked", "Can [Spread Religion] [2] times",
                       "Can construct [Farm] if it hasn't used other actions yet", "Embarked units can defend themselves",
                       "Defense bonus when embarked", "[+1 Gold] <for [Barbarians]>"]
        let global = ["[+1 Gold] per turn from cities before [Writing]", "Receive free [Warrior] when you discover [Writing]",
                      "Units fight as though they were at full strength even when damaged", "Unhappiness from population decreased by [10]%"]
        let files: [(String, Any)] = [
            ("ModOptions", ["uniques": ["Mod requires [\(gk)]"]]),
            ("Techs", [["columnNumber": 1, "era": "Ancient era", "techCost": 20, "buildingCost": 40, "wonderCost": 185,
                        "techs": [["name": "Au Tech", "row": 9, "prerequisites": [String]()]]]]),
            ("Buildings", [["name": "Au Hall", "cost": 60, "maintenance": 1, "requiredTech": "Au Tech", "uniques": hall],
                           ["name": "Au Shrine", "cost": 40, "maintenance": 1, "requiredTech": "Au Tech", "uniques": shrine]]),
            ("Units", [["name": "Au Warrior", "unitType": "Melee", "movement": 2, "strength": 8, "cost": 40, "uniques": warrior]]),
            ("GlobalUniques", ["name": "Global Uniques", "uniques": global]),
        ]
        for (name, json) in files {
            if let data = try? JSONSerialization.data(withJSONObject: json) { try? data.write(to: jsons.appendingPathComponent(name + ".json")) }
        }
        let onBase: [String: String] = [
            "+[15]% Strength vs [Mounted]": "[+15]% Strength <vs cities>",
            "-50% food consumption by specialists": "[-50]% Food consumption by [Specialists] [in all cities]",
            "-[20]% maintenance cost for buildings [in all cities]": "[-20]% maintenance cost for [all] buildings [in all cities]",
            "Can construct [Farm] if it hasn't used other actions yet": "Can instantly construct a [Farm] improvement <by consuming this unit>",
            "Defense bonus when embarked": "[+100]% Strength <when defending> <when [Embarked]>",
            "Double quantity of [Iron] produced <when at war>": "[+100]% [Iron] resource production <when at war>",
            "Embarked units can defend themselves": "[+100]% Strength <when defending> <when [Embarked]>",
            "Incompatible with [Au Tech]": "Only available <before discovering [Au Tech]>",
            "Unhappiness from population decreased by [10]%": "[10]% Unhappiness from [Population] [in all cities]",
            "Units fight as though they were at full strength even when damaged": "No damage penalty for wounded units",
            "[-33]% maintenance cost for buildings [in all cities]": "[-33]% maintenance cost for [all] buildings [in all cities]",
            "[-50]% Food consumption by specialists [in all cities]": "[-50]% Food consumption by [Specialists] [in all cities]",
            "for [Barbarians]": "for [Barbarians] Civilizations",
            "for [Major]": "for [Major] Civilizations",
        ]
        // on its own: the same, less what an extension mod's severities find wrong without the base
        let alone = onBase.filter { !["Can construct [Farm] if it hasn't used other actions yet", "Double quantity of [Iron] produced <when at war>", "for [Barbarians]"].contains($0.key) }
        let gotBase = modCheckReplaceable(mod: mod, base: gk), gotAlone = modCheckReplaceable(mod: mod, base: nil)
        try? FileManager.default.removeItem(at: folder)
        func diff(_ got: [String: String], _ want: [String: String]) -> String {
            let keys = Set(got.keys).union(want.keys).filter { got[$0] != want[$0] }.sorted()
            return keys.map { "\($0): \(got[$0] ?? "-") / \(want[$0] ?? "-")" }.joined(separator: "; ")
        }
        if gotBase != onBase { failed.append("autoupdate on \(gk) \(gotBase.count)/\(onBase.count): " + diff(gotBase, onBase)) }
        if gotAlone != alone { failed.append("autoupdate alone \(gotAlone.count)/\(alone.count): " + diff(gotAlone, alone)) }
        return (cases.count + 2 - failed.count, cases.count + 2, failed)
    }
}
