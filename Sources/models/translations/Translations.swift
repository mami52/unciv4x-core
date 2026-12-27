// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation

/// Unciv's translation engine (core/models/translations/Translations.kt) reading the bundled Unciv `.properties` files:
/// `[placeholder]` keys, `{sub-sentence}` parts, `<conditional>` ordering and the per-language rules (space equivalent,
/// StartWithCapitalLetter, ConditionalsOrder / ConditionalsPlacement, EffectBeforeCause).
final class Translations {
    nonisolated(unsafe) static let shared = Translations()

    static let directory = "GameData/Translations"
    static let englishName = "English"
    private(set) var language: String = Translations.englishName
    /// The language's locale (Unciv LocaleCode.getLocale), whose number format the translated text uses.
    var numberLocale: Locale { LocaleCode.getLocale(language) }
    /// Unciv `Number.tr()`: `settings.getCurrentNumberFormat().format(this)`, java.text.NumberFormat.getInstance for the
    /// language's locale (LocaleCode.getNumberFormatFromLanguage) - grouped digits ("1,005", "1.005", "1 005"), at most
    /// three decimals rounded half-even, no trailing zeros.
    func numberTr(_ v: Double) -> String { LocaleCode.format(v, language: language) }
    /// Unciv `Number.tr()` of a Long/Int.
    func numberTr(_ v: Int) -> String { LocaleCode.format(v, language: language) }
    private var entries: [String: Entry] = [:]
    private var fallback: [String: Entry] = [:]     // Epochs' own strings (see L10n.turkish)
    /// Unciv Translations.modsWithTranslations: every installed mod's `jsons/translations/<language>.properties`, by mod name.
    private var modEntries: [String: [String: Entry]] = [:]
    private var loadedLanguage: String? = nil

    /// All languages that have a bundled translation file, plus their completion percentage (completionPercentages.properties).
    /// Unciv 5.0.1 (4c2f855e7) TranslationFileReader.readLanguagePercentages: each value a CompletionPercentage ("99.9",
    /// or the old whole "98"); a line whose value does not parse puts nothing in the map, so that language has no row.
    private(set) lazy var percentages: [String: CompletionPercentage] = {
        var out: [String: CompletionPercentage] = [:]
        if let url = Bundle.main.url(forResource: "completionPercentages", withExtension: "properties", subdirectory: Translations.directory),
           let text = try? String(contentsOf: url, encoding: .utf8) {
            // `line.split(keyValueSeparator)` with no limit: the value is what stands before a second " = "
            for (k, v) in Translations.parseProperties(text) { if let p = CompletionPercentage.parse(v.components(separatedBy: " = ")[0]) { out[k] = p } }
        }
        return out
    }()
    /// Unciv Translations.percentCompleteOfLanguages: readLanguagePercentages fills a java.util.HashMap from
    /// completionPercentages.properties, so its keys iterate in Java bucket order - the order LanguageTable's
    /// stable sort starts from. (5.0.1, 4c2f855e7: `HashMap<String, CompletionPercentage>(50)`, a table of 64.)
    private(set) lazy var percentageLanguages: [String] = {
        guard let url = Bundle.main.url(forResource: "completionPercentages", withExtension: "properties", subdirectory: Translations.directory),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        var keys: [String] = []
        for (k, _) in Translations.parseProperties(text) where percentages[k] != nil && !keys.contains(k) { keys.append(k) }
        return javaHashMapOrder(keys, tableLength: 64)
    }()
    /// Unciv LanguageTable.addLanguageTables: the rows come only from percentCompleteOfLanguages
    /// (TranslationFileReader.readLanguagePercentages), never from the bundled files, so template.properties is no language.
    private(set) lazy var languages: [String] = {
        var names = Array(percentages.keys)
        if !names.contains(Translations.englishName) { names.append(Translations.englishName) }
        return names.sorted { (percentages[$0]?.tenths ?? 0, $1) > (percentages[$1]?.tenths ?? 0, $0) }
    }()
    /// Unciv LanguageTable.addLanguageTables: `LanguageTable(it.key, if (it.key == Constants.english)
    /// CompletionPercentage.COMPLETE else it.value)` - English always reads 100%.
    func percentComplete(_ language: String) -> CompletionPercentage { language == Translations.englishName ? .complete : (percentages[language] ?? .zero) }

    // MARK: loading

    /// Unciv Translations.createTranslations: keys with square brackets (and no conditionals) are hashed by their placeholder text.
    static func hashKey(_ key: String) -> String {
        key.contains("[") && !key.contains("<") ? placeholderText(key) : key
    }

    func load(language: String) {
        self.language = language
        guard loadedLanguage != language else { return }
        loadedLanguage = language
        entries = [:]
        modEntries = Translations.readModTranslations(language: language)
        // Unciv tryReadTranslationForLanguage reads English.properties too: its few non-empty entries
        // ("Comment [comment] = [comment]", the Water* unit types …) apply in English as well.
        guard let url = Bundle.main.url(forResource: language, withExtension: "properties", subdirectory: Translations.directory),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return }
        for (k, v) in Translations.readTranslationEntries(text) where v.isEmpty || !v.trimmingCharacters(in: .whitespaces).isEmpty {
            // Unciv's generated files keep untranslated keys with an empty value; those fall back to English
            // (readTranslationEntries; a `""` value is an empty translation on purpose, 5.0.3)
            entries[Translations.hashKey(k)] = Entry(original: k, value: v)
        }
        // Unciv 4.22.13 TranslationFileReader.read (9b9f4b00b): "TFW avoids offering the template for UniqueType.Comment, so
        // we can hardcode this" - `translations[UniqueType.Comment.text] = "[comment]"` in every language's file read
        // (the files carry no "Comment [comment]" key since then)
        let comment = "Comment [comment]"
        entries[Translations.hashKey(comment)] = Entry(original: comment, value: "[comment]")
    }

    /// Epochs' own (non-Unciv) strings for the current language, used when the Unciv file has no entry.
    func setFallback(_ dict: [String: String]) {
        fallback = [:]
        for (k, v) in dict { fallback[Translations.hashKey(k)] = Entry(original: k, value: v) }
    }

    /// Strings that replace the language file's own entry (L10n.turkishOverUnciv): written over the loaded entries, so they
    /// win over Unciv's translation; the active mods' translations still come first.
    func setOverrides(_ dict: [String: String]) {
        for (k, v) in dict { entries[Translations.hashKey(k)] = Entry(original: k, value: v) }
    }

    /// Unciv tryReadTranslationForLanguage: the mods' files are read with the base one - each mod's entries kept apart
    /// (createTranslations on its own Translations), keys hashed the same way, empty values left out by the reader
    /// (TranslationFileReader.read: `if (splitLine[1].isNotEmpty())`). Unciv's reader decodes UTF-8 with the replacement
    /// character for a malformed byte (InputStreamReader); `String(contentsOf:encoding:)` gave nil and the whole file was skipped.
    static func readModTranslations(language: String) -> [String: [String: Entry]] {
        var out: [String: [String: Entry]] = [:]
        for mod in Ruleset.availableMods() {
            let url = Ruleset.modsDirectory.appendingPathComponent(mod).appendingPathComponent("jsons/translations/\(language).properties")
            guard let data = try? Data(contentsOf: url) else { continue }
            let text = String(decoding: data, as: UTF8.self)
            var modDict: [String: Entry] = [:]
            for (k, v) in Translations.readTranslationEntries(text) {
                modDict[Translations.hashKey(k)] = Entry(original: k, value: v)
            }
            if !modDict.isEmpty { out[mod] = modDict }
        }
        return out
    }
    /// Unciv ModManagementScreen.reloadCachesAfterModChange: `translations.tryReadTranslationForCurrentLanguage()` once a
    /// mod is downloaded or deleted, so its translations come and go with it.
    func reloadModTranslations() { modEntries = Translations.readModTranslations(language: language) }

    /// Unciv Translations.get(text, language, activeMods): the active mods' translations first - the game's mods, then its
    /// base ruleset (TranslationActiveModsCache) - and the base file after them.
    func entry(_ key: String) -> Entry? {
        entry(key, activeMods: modEntries.isEmpty ? [] : Ruleset.shared.mods + [Ruleset.currentBaseRuleset])
    }
    func entry(_ key: String, activeMods: [String]) -> Entry? {
        for mod in activeMods { if let e = modEntries[mod]?[key] { return e } }
        return entries[key] ?? fallback[key]
    }
    /// Whether the language's Unciv file itself has the (hashed) key - Epochs' own strings (L10n) not asked.
    func inUncivFile(_ key: String) -> Bool { entries[key] != nil }

    // MARK: missing-key log (debugging aid, off unless EPOCHS_LOG_MISSING_TR=1)

    /// `EPOCHS_LOG_MISSING_TR=1` in the app's environment (`SIMCTL_CHILD_EPOCHS_LOG_MISSING_TR=1 xcrun simctl launch …`):
    /// every key tr() looks up and finds neither in an active mod's file, nor in the language's Unciv file, nor among
    /// Epochs' own strings is printed once, as `MISSINGTR <kind>\t<key>\t<text>` - `ph` a placeholder key (`[]` for each parameter), `word` a plain one,
    /// the text the one tr() was asked to translate. Keys with no letter (numbers, icons) are left out. Without the
    /// variable nothing is looked up twice and nothing is printed.
    static let logMissing = ProcEnv["EPOCHS_LOG_MISSING_TR"] == "1"
    private static let missingLock = NSLock()
    nonisolated(unsafe) private static var missingSeen = Set<String>()
    private func noteMissing(_ kind: String, _ key: String, _ text: String) {
        guard !isEnglish, key.contains(where: { $0.isLetter }) else { return }
        Translations.missingLock.lock()
        let isNew = Translations.missingSeen.insert(key).inserted
        Translations.missingLock.unlock()
        guard isNew else { return }
        let esc = { (s: String) in s.replacingOccurrences(of: "\n", with: "\\n").replacingOccurrences(of: "\t", with: " ") }
        print("MISSINGTR \(kind)\t\(esc(key))\t\(esc(text))")
        fflush(stdout)
    }
    /// Unciv getText(key, language, null, default): the language rules are read without the mods' translations.
    func text(_ key: String, default def: String? = nil) -> String { (entries[key] ?? fallback[key])?.value ?? def ?? key }
    var isEnglish: Bool { language == Translations.englishName }

    // MARK: language rules

    var spaceEquivalent: String { let s = text("\" \"", default: "\" \""); return s.hasPrefix("\"") && s.hasSuffix("\"") && s.count >= 2 ? String(s.dropFirst().dropLast()) : s }
    // Kotlin String.toBoolean(): "true" ignoring case
    var shouldCapitalize: Bool { text("StartWithCapitalLetter", default: "true").lowercased() == "true" }
    var conditionalsAfterUnique: Bool { text("ConditionalsPlacement", default: "") != "before" }
    var effectBeforeCause: Bool { text("EffectBeforeCause", default: "true").lowercased() == "true" }
    static let defaultConditionalOrder = "<with a garrison> <for [mapUnitFilter] units> <when above [amount] HP> <when below [amount] HP> <vs cities> <vs [mapUnitFilter] units> <when fighting in [tileFilter] tiles> <when attacking> <when defending> <when at war> <when not at war> <while the empire is happy> <during a Golden Age> <during the [era]> <starting from the [era]> <before the [era]> <with [techOrPolicy]> <without [techOrPolicy]>"
    var conditionalOrder: String { text("ConditionalsOrder", default: Translations.defaultConditionalOrder) }

    // MARK: placeholder helpers (Unciv TranslationExtensions)

    /// `[anything]` → `[]`, only the outermost bracket level.
    static func placeholderText(_ s: String) -> String {
        var out = ""; var depth = 0
        for ch in s {
            if ch == "[" { if depth == 0 { out.append("[") }; depth += 1 }
            else if ch == "]" { depth = max(0, depth - 1); if depth == 0 { out.append("]") } }
            else if depth == 0 { out.append(ch) }
        }
        return out
    }
    /// Contents of the outermost `[…]` groups, in order.
    static func placeholderParameters(_ s: String) -> [String] {
        var out: [String] = []; var depth = 0; var cur = ""
        for ch in s {
            if ch == "[" { if depth > 0 { cur.append(ch) }; depth += 1 }
            else if ch == "]" { depth -= 1; if depth == 0 { out.append(cur); cur = "" } else if depth > 0 { cur.append(ch) } else { depth = 0 } }
            else if depth > 0 { cur.append(ch) }
        }
        return out
    }
    static func conditionals(_ s: String) -> [String] {
        var out: [String] = []; var cur = ""; var inside = false
        for ch in s {
            if ch == "<" { inside = true; cur = "" }
            else if ch == ">" && inside { out.append(cur); inside = false }
            else if inside { cur.append(ch) }
        }
        return out
    }
    static func removeConditionals(_ s: String) -> String {
        var out = ""; var inside = false
        for ch in s { if ch == "<" { inside = true } else if ch == ">" && inside { inside = false } else if !inside { out.append(ch) } }
        return out.replacingOccurrences(of: "  ", with: " ").trimmingCharacters(in: .whitespaces)
    }
    private static func hasPointy(_ s: String) -> Bool {
        guard let a = s.firstIndex(of: "<"), let b = s.lastIndex(of: ">") else { return false }
        return a < b
    }

    // MARK: String.tr()

    /// `hideIcons` / `hideStats`: Unciv's tr(hideIcons, hideStats) - false puts a ruleset object's FontRulesetIcons
    /// character (or a stat's font character) before its name, wherever a single word is translated (translateIndividualWord,
    /// Translations.kt:445-464), placeholder parameters and curly parts included. Ours defaults to hiding both: the screens
    /// ask for the icons where they draw them (L(_:icons:) / FontRulesetIcons.showing)
    func tr(_ text: String, hideIcons: Bool = true, hideStats: Bool = true) -> String {
        // Unciv's tr() never short-circuits: even with no translation entry it still strips the square and
        // curly brackets, which is what makes "Buy for [1500] gold" read as "Buy for 1500 gold" in English.
        let o = (hideIcons, hideStats)
        if Translations.hasPointy(text) { return translateConditionals(text, o) }
        let sq = text.firstIndex(of: "["), cu = text.firstIndex(of: "{")
        if let s = sq, cu == nil || cu! > s { return translatePlaceholders(text, o) }
        if let c = cu, sq == nil || sq! > c { return translateCurly(text, o) }
        return translateIndividualWord(text, o)
    }
    private typealias IconOptions = (hideIcons: Bool, hideStats: Bool)

    private func translateCurly(_ text: String, _ o: IconOptions) -> String {
        var out = ""; var cur = ""; var inside = false
        for ch in text {
            if ch == "{" && !inside { inside = true; cur = "" }
            else if ch == "}" && inside { inside = false; out += tr(cur, hideIcons: o.hideIcons, hideStats: o.hideStats) }
            else if inside { cur.append(ch) } else { out.append(ch) }
        }
        if inside { out += "{" + cur }
        return out
    }

    private func translatePlaceholders(_ text: String, _ o: IconOptions) -> String {
        let key = Translations.placeholderText(text)
        let terms = Translations.placeholderParameters(text)
        guard let e = entry(key) else {
            if Translations.logMissing { noteMissing("ph", key, text) }
            // No translation: still translate the parameters (Unciv keeps the English template).
            var out = text
            for t in terms { out = out.replacingOccurrences(of: "[\(t)]", with: tr(t, hideIcons: o.hideIcons, hideStats: o.hideStats)) }
            return out
        }
        let names = Translations.placeholderParameters(e.original)
        guard names.count == terms.count else { return text }
        var out = e.value
        for i in terms.indices { out = out.replacingOccurrences(of: "[\(names[i])]", with: tr(terms[i], hideIcons: o.hideIcons, hideStats: o.hideStats)) }
        return out
    }

    private func translateConditionals(_ text: String, _ o: IconOptions) -> String {
        let order = Translations.conditionals(conditionalOrder).map { Translations.placeholderText($0) }
        var priority: [String: Int] = [:]
        for (i, k) in order.enumerated() where priority[k] == nil { priority[k] = i }
        // Unciv sortedBy is a *stable* sort: conditionals the ConditionalsOrder does not list all
        // share Int.MAX_VALUE and must keep the order they were written in. Swift's sort is not
        // stable, so the original index is the tie-break.
        let conds = Translations.conditionals(text)
            .enumerated()
            .map { (Translations.placeholderText($0.element), $0.element, $0.offset) }
            .sorted { a, b in
                let pa = priority[a.0] ?? Int.max, pb = priority[b.0] ?? Int.max
                return pa != pb ? pa < pb : a.2 < b.2
            }
            .map { "<" + tr($0.1, hideIcons: o.hideIcons, hideStats: o.hideStats) + ">" }
            .map { String($0.dropFirst().dropLast()) }
        let base = tr(Translations.removeConditionals(text), hideIcons: o.hideIcons, hideStats: o.hideStats)
        // Unciv 5.0 TranslationExtensions (appendChangingFirstChar): the first character changes case in the LANGUAGE's
        // locale - `text.first().uppercase(locale)` / `.lowercase(locale)` - so a Turkish base "İmparatorluk ..." put after
        // its conditional reads "imparatorluk", not "i̇mparatorluk" (the root locale's i + combining dot), and a leading
        // "i" becomes "İ". The base first when the language puts conditionals after it, else the conditionals (the first
        // one capitalised) and the base in lower case last.
        let locale = (LocaleCode.find(language) ?? .English).locale
        func changingFirst(_ text: String, upper: Bool) -> String {
            guard shouldCapitalize, let f = text.first else { return text }
            return (upper ? String(f).uppercased(with: locale) : String(f).lowercased(with: locale)) + text.dropFirst()
        }
        var full = ""
        if conditionalsAfterUnique { full = changingFirst(base, upper: true) }
        var capitalizeOnce = !conditionalsAfterUnique
        for c in conds {
            if capitalizeOnce { full += changingFirst(c, upper: true); capitalizeOnce = false }
            else { full += spaceEquivalent + c }
        }
        if !conditionalsAfterUnique { full += spaceEquivalent + changingFirst(base, upper: false) }
        return full
    }

    private func translateIndividualWord(_ text: String, _ o: IconOptions = (true, true)) -> String {
        if Translations.isStats(text) { return Translations.translateStats(text, tr: { self.translateIndividualWord($0) }) }   // Unciv Stats.isStats → stats.toString()
        // Unciv: getText() returns the text itself when untranslated, and the digit regex still runs on it.
        let found = entry(text)
        if found == nil && Translations.logMissing { noteMissing("word", text, text) }
        let translation = Translations.formatDigitRuns(found?.value ?? text, language: language)
        // `if (!hideStatIcons && stat != null) return stat.character + translation`, then
        // `if (!hideIcons && FontRulesetIcons.rulesetObjectNameToChar.containsKey(this)) return char + translation`
        if !o.hideStats, let ch = Translations.statIcons[text] { return ch + translation }
        if !o.hideIcons, let ch = FontRulesetIcons.character(for: text) { return String(ch) + translation }
        return translation
    }
    static let statNames = ["Production", "Food", "Gold", "Science", "Culture", "Happiness", "Faith"]
    /// Unciv Stats.isStats: "+3 Culture" / "+1 Production, -1 Food" (every value signed). A stat name may carry its icon
    /// in front ("+500 ¤Gold", Stats.toString as the natural-wonder notification wrote it before 4.22.18 - 15aa902e7 writes
    /// toStringForNotifications, "+500 Gold" - and as saves made before then still hold it): Unciv's isStats refuses that and
    /// the player read "Gold" in English in every language; ours takes it as the same stats (statName drops the icon).
    static func isStats(_ s: String) -> Bool {
        guard let first = s.first, first == "+" || first == "-" else { return false }
        return s.components(separatedBy: ", ").allSatisfy { part in
            let bits = part.split(separator: " ", maxSplits: 1).map(String.init)
            guard bits.count == 2, let f = bits[0].first, f == "+" || f == "-", Int(bits[0].dropFirst()) != nil else { return false }
            return statName(bits[1]) != nil
        }
    }
    /// The stat a stats string's name part names, with or without the stat's icon in front
    static func statName(_ s: String) -> String? {
        if statNames.contains(s) { return s }
        return statIcons.first { s == $0.value + $0.key }?.key
    }
    /// Unciv Stat.character (Stat.kt:17-23, Fonts.kt:125-131): the font characters for the stats - Production is Fonts.production
    /// '⚙', not '⚒' (Fonts.greatEngineer), which drew "+2 Production" with the Great Engineer's hammer
    static let statIcons: [String: String] = ["Production": "⚙", "Food": "⁂", "Gold": "¤", "Science": "⍾", "Culture": "♪", "Happiness": "⌣", "Faith": "☮"]

    /// Unciv translateIndividualWord: a stats string is parsed and re-stringified, so it comes back in the
    /// canonical stat order with duplicates summed, zeroes dropped, and each name carrying its icon.
    static func translateStats(_ s: String, tr: (String) -> String) -> String {
        var amounts: [String: Int] = [:]
        for part in s.components(separatedBy: ", ") {
            let bits = part.split(separator: " ", maxSplits: 1).map(String.init)
            guard bits.count == 2, let v = Int(bits[0]), let name = statName(bits[1]) else { continue }
            amounts[name, default: 0] += v
        }
        return statNames.compactMap { name -> String? in
            guard let v = amounts[name], v != 0 else { return nil }
            return "\(v > 0 ? "+" : "")\(v) \(statIcons[name] ?? "")\(tr(name))"
        }.joined(separator: ", ")
    }

    /// Unciv translateIndividualWord: `.replace(numberRegex) { reformat(it.value) ?: it.value }` (4.22.11, c98d4934d, "fix
    /// locale-dependent number formatting messing up some numbers"; TranslationCache.getNumberRegex): a number is ASCII
    /// digits or the language's own, with the language's grouping separator between groups of three ("1,500" as well as
    /// "1500"), an optional negative prefix in front, and no ASCII letter, digit or underscore on either side; it is
    /// parsed and written again by the language's NumberFormat ("007" reads "7", "1500" reads "1,500" / "1.500" /
    /// "১,৫০০", "4,000" stays "4,000"). Before that every run of digits was formatted on its own, and an already
    /// grouped "4,000" came out as "4,0". A number too long for a Long is left as it is.
    static func formatDigitRuns(_ s: String, language: String) -> String {
        guard s.unicodeScalars.contains(where: { $0.properties.numericType != nil }) else { return s }
        let sy = (LocaleCode.find(language) ?? LocaleCode.systemLocaleCode ?? .English).javaNumberSymbols
        let u = Array(s.unicodeScalars)
        let zero = sy.zero, group = String(sy.group).unicodeScalars.first!, neg = Array(sy.negativePrefix.unicodeScalars)
        func digitValue(_ c: Unicode.Scalar) -> UInt32? {
            if c.value >= 0x30 && c.value <= 0x39 { return c.value - 0x30 }
            if zero != 0x30 && c.value >= zero && c.value <= zero + 9 { return c.value - zero }
            return nil
        }
        func isWord(_ c: Unicode.Scalar) -> Bool { c.isASCII && (c == "_" || (c.value >= 0x30 && c.value <= 0x39) || (c.value >= 0x41 && c.value <= 0x5A) || (c.value >= 0x61 && c.value <= 0x7A)) }
        var out = String.UnicodeScalarView()
        var i = 0
        while i < u.count {
            // (?<![A-Za-z0-9_]) negativePrefix? digit+ (?:group digit{3})* (?![A-Za-z0-9_])
            var j = i, negative = false
            if (i == 0 || !isWord(u[i - 1])) {
                if !neg.isEmpty, i + neg.count <= u.count, Array(u[i..<i + neg.count]) == neg, i + neg.count < u.count, digitValue(u[i + neg.count]) != nil { negative = true; j = i + neg.count }
                var digits: [UInt32] = []
                while j < u.count, let d = digitValue(u[j]) { digits.append(d); j += 1 }
                if !digits.isEmpty {
                    // the groups, greedily; given back one by one while what follows is a letter, digit or underscore
                    var ends = [(j, digits.count)]
                    var k = j, all = digits
                    while k + 3 < u.count, u[k] == group, let d1 = digitValue(u[k + 1]), let d2 = digitValue(u[k + 2]), let d3 = digitValue(u[k + 3]) {
                        all += [d1, d2, d3]; k += 4; ends.append((k, all.count))
                    }
                    var matched: (Int, Int)? = nil
                    for e in ends.reversed() where e.0 >= u.count || !isWord(u[e.0]) { matched = e; break }
                    if let (end, count) = matched {
                        let plain = all.prefix(count).map { String($0) }.joined()
                        if let v = Int64(plain) {
                            out.append(contentsOf: LocaleCode.format(negative ? -v : v, language: language).unicodeScalars)
                        } else { out.append(contentsOf: u[i..<end]) }
                        i = end
                        continue
                    }
                }
            }
            out.append(u[i]); i += 1
        }
        return String(out)
    }
}

extension String {
    /// Unciv `String.tr()`.
    var tr: String { Translations.mapFontIcons(Translations.shared.tr(self)) }
    /// Unciv `fillPlaceholders` (Translations.kt:521-531): every `[...]` (squareBraceRegex) becomes "[]", then the first
    /// "[]" is filled with "[value]" for each value in turn. Unciv throws when there are fewer values than placeholders;
    /// ours leaves the rest "[]".
    func fillPlaceholders(_ values: String...) -> String { Translations.fillPlaceholders(self, values) }
}

extension Translations {
    /// String.fillPlaceholders with the values as an array
    static func fillPlaceholders(_ text: String, _ values: [String]) -> String {
        var filled = text.replacingOccurrences(of: #"\[[^\]]*\]"#, with: "[]", options: .regularExpression)
        for v in values { if let r = filled.range(of: "[]") { filled.replaceSubrange(r, with: "[\(v)]") } }
        return filled
    }
}
