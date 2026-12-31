// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation

/// Unciv CliInput (devconsole/CliInput.kt): one console parameter. A parameter starting with a quote is `Quoted` - its
/// content titlecased, without the outer quotes, repeated blanks squeezed, compared ignoring case; any other is `Dashed`
/// - lowercased with blanks as dashes, compared as is. A Dashed and a Quoted parameter compare in the dashed form.
struct CliInput: CustomStringConvertible {
    enum Method {
        case dashed, quoted
        /// Unciv `Method.or`: Dashed only when both are
        static func | (a: Method, b: Method) -> Method { a == .dashed && b == .dashed ? .dashed : .quoted }
    }
    let method: Method
    /// the 'massaged' parameter text
    let content: String
    /// the parameter as typed
    private let original: String

    init(_ parameter: String, _ method: Method? = nil) {
        let m = method ?? (parameter.hasPrefix("\"") ? .quoted : .dashed)
        self.method = m
        self.original = parameter
        content = m == .dashed ? CliInput.dashed(parameter) : CliInput.quoted(parameter)
    }
    static let empty = CliInput("")

    /// Unciv toString: the content, quoted for a Quoted parameter (what error texts and "Matching completions" show)
    var description: String { method == .dashed ? content : "\"\(content)\"" }
    var dashedRepresentation: String { method == .dashed ? content : CliInput.dashed(original) }

    /// Unciv compareTo(other) == 0
    func matches(_ other: CliInput) -> Bool {
        switch (method, other.method) {
        case (.dashed, .dashed): return content == other.content
        case (.quoted, .quoted): return content.lowercased() == other.content.lowercased()
        case (.dashed, .quoted): return content == CliInput.dashed(other.original)
        case (.quoted, .dashed): return CliInput.dashed(original) == other.content
        }
    }
    /// Unciv equals(String): the string without its square brackets, read the way this parameter was typed
    func equals(_ other: String) -> Bool {
        matches(CliInput(other.replacingOccurrences(of: "[", with: "").replacingOccurrences(of: "]", with: ""), method))
    }
    /// Unciv startsWith: the same comparison over the common prefix
    func startsWith(_ other: CliInput) -> Bool {
        switch (method, other.method) {
        case (.dashed, .dashed): return content.hasPrefix(other.content)
        case (.quoted, .quoted): return content.lowercased().hasPrefix(other.content.lowercased())
        case (.dashed, .quoted): return content.hasPrefix(CliInput.dashed(other.original))
        case (.quoted, .dashed): return CliInput.dashed(original).hasPrefix(other.content)
        }
    }
    var isEmpty: Bool { content.isEmpty }
    /// length of the original parameter, for autocomplete replacing
    var originalLength: Int { original.count }
    /// original parameter with any outer quotes removed (filters, names, countables, trigger parameters)
    var originalUnquoted: String { CliInput.removeOuterQuotes(original) }
    func toMethod(_ m: Method) -> CliInput { m == method ? self : CliInput(original, m) }

    /// Unciv toInt: `content.toIntOrNull()` - a Kotlin Int, 32 bits
    func toInt() throws -> Int {
        guard let v = DevConsole.parseInt(content) else { throw ConsoleErrorException("'\(self)' is not a valid number.") }
        return v
    }
    /// Unciv toFloat: `content.toFloatOrNull()`
    func toFloat() throws -> Float {
        guard let v = Float(content) else { throw ConsoleErrorException("'\(self)' is not a valid number.") }
        return v
    }
    /// Unciv toBoolean: `content.toBooleanStrictOrNull()` - exactly "true" or "false"
    func toBoolean() throws -> Bool {
        switch content { case "true": return true; case "false": return false
        default: throw ConsoleErrorException("'\(self)' is not a valid boolean value.") }
    }
    /// Unciv toStat: the Stat named so
    func toStat() throws -> String {
        guard let s = DevConsole.statNames.first(where: { equals($0) }) else { throw ConsoleErrorException("'\(self)' is not an acceptable Stat.") }
        return s
    }
    /// Unciv enumValue<T>: "'x' is not a valid T. Options are: [A, B]." (a Kotlin list's toString)
    func enumValue(_ typeName: String, _ names: [String]) throws -> String {
        guard let n = names.first(where: { equals($0) }) else {
            throw ConsoleErrorException("'\(self)' is not a valid \(typeName). Options are: [\(names.joined(separator: ", "))].")
        }
        return n
    }
    /// Unciv findOrNull: the first option this parameter equals
    func findOrNull(_ names: [String]) -> String? { names.first { equals($0) } }
    /// Unciv find(options: Iterable<INamed>): "'x' is not a valid T. Options are: a, b, … (n not shown)."
    func find(_ names: [String], _ typeName: String) throws -> String {
        guard let n = findOrNull(names) else {
            throw ConsoleErrorException("'\(self)' is not a valid \(typeName). Options are: \(CliInput.joinLimited(names)).")
        }
        return n
    }
    /// Unciv toStringAsPlaceholder: `[content]`, or for a Quoted parameter `"[original unquoted]"`
    var asPlaceholder: String { method == .dashed ? "[\(content)]" : "\"[\(originalUnquoted)]\"" }

    /// Unciv getAutocompleteString(paramMethod, upTo, toAppend): this option as the typed parameter's method writes it,
    /// cut after `upTo` characters; a Quoted one opens its quote, and closes it only with something appended.
    func autocompleteString(_ paramMethod: Method, upTo: Int? = nil, toAppend: String = "") -> String {
        if paramMethod == .dashed && method == .dashed { return String(content.prefix(upTo ?? content.count)) + toAppend }
        let source = method == .quoted ? content : CliInput.quoted(original)
        let suffix = toAppend.isEmpty ? "" : "\"" + toAppend
        return "\"" + String(source.prefix(upTo ?? source.count)) + suffix
    }

    // MARK: helpers (Unciv CliInput.Companion)
    private static func removeOuterQuotes(_ s: String) -> String {
        var t = Substring(s)
        if t.hasPrefix("\"") { t = t.dropFirst() }
        if t.hasSuffix("\"") { t = t.dropLast() }
        return String(t)
    }
    private static func dashed(_ s: String) -> String { removeOuterQuotes(s).lowercased().replacingOccurrences(of: " ", with: "-") }
    /// Kotlin Char.titlecaseChar (Java Character.toTitleCase), CliInput.kt:215: one UTF-16 unit's simple titlecase - "ǆ" is
    /// "ǅ", not "Ǆ"; "ß" and "ŉ", whose titlecase is more than one character, stay as they are (uppercased() made "SS");
    /// a character outside the BMP (a surrogate to Kotlin) and any combining marks after the first scalar are untouched
    private static func titlecaseChar(_ c: Character) -> String {
        var scalars = Array(c.unicodeScalars)
        let mapping = scalars[0].properties.titlecaseMapping.unicodeScalars
        if scalars[0].value <= 0xFFFF, mapping.count == 1, let t = mapping.first, t.value <= 0xFFFF { scalars[0] = t }
        var view = String.UnicodeScalarView()
        view.append(contentsOf: scalars)
        return String(view)
    }
    /// Java's `\s`
    private static func isBlank(_ c: Character) -> Bool { c == " " || c == "\t" || c == "\n" || c == "\u{0B}" || c == "\u{0C}" || c == "\r" }
    /// Unciv toQuotedRepresentation: from the first to the last character that is not a quote, the first titlecased,
    /// a blank following a blank dropped; the rest only when there is more than that first character (`if (end > start + 1)`,
    /// CliInput.kt:214-216) - `"g` + Tab, `"a"`, or a one-letter option or trigger parameter turned Quoted
    private static func quoted(_ s: String) -> String {
        let chars = Array(s)
        guard let start = chars.firstIndex(where: { $0 != "\"" }), let last = chars.lastIndex(where: { $0 != "\"" }) else { return "" }
        var out = titlecaseChar(chars[start])
        guard last > start else { return out }
        let rest = Array(chars[(start + 1)...last])
        for (i, c) in rest.enumerated() where !(isBlank(c) && i > 0 && isBlank(rest[i - 1])) { out.append(c) }
        return out
    }
    /// Unciv splitStringRegex: a quoted phrase (its closing quote optional at the end), a run of non-blanks, or a
    /// final empty parameter after a trailing blank - the last two for autocomplete
    private static let splitRegex = try! NSRegularExpression(pattern: #""[^"]+(?:"|$)|\S+|(?:(?<=\s)$)"#)
    static func split(_ text: String) -> [CliInput] {
        let ns = text as NSString
        return splitRegex.matches(in: text, range: NSRange(location: 0, length: ns.length)).map { CliInput(ns.substring(with: $0.range)) }
    }
    /// Unciv joinToStringLimited: ", " between, at most 42, then "... (n not shown)"
    static func joinLimited(_ items: [String], prefix: String = "") -> String {
        prefix + (items.prefix(42) + (items.count > 42 ? ["... (\(items.count - 42) not shown)"] : [])).joined(separator: ", ")
    }

    /// Unciv CliInput.getAutocompleteString(lastWord, allOptions, console): the response label cleared; no option
    /// starting so is nil, one is that option and a blank; several are listed as "Matching completions: …" (sorted,
    /// in lime-olive) and complete only as far as they all agree.
    @MainActor static func autocomplete(_ lastWord: CliInput, _ allOptions: [CliInput], _ console: DevConsole?) -> String? {
        console?.showResponse(nil)
        let matching = allOptions.filter { $0.startsWith(lastWord) }
        guard let first = matching.first else { return nil }
        if matching.count == 1 { return first.autocompleteString(lastWord.method, toAppend: " ") }
        let showMethod = lastWord.method | first.method
        let shown = matching.map { $0.toMethod(showMethod) }.enumerated()
            .sorted { $0.element.content.utf16.lexicographicallyPrecedes($1.element.content.utf16) || ($0.element.content == $1.element.content && $0.offset < $1.offset) }
            .map { $0.element.description }
        console?.showResponse(DevConsole.Response(kind: .completions, message: joinLimited(shown, prefix: "Matching completions: ")))
        let dashedOptions = matching.map { Array($0.dashedRepresentation) }
        for (index, char) in dashedOptions[0].enumerated() where dashedOptions.contains(where: { $0.count - 1 < index || $0[index] != char }) {
            return first.autocompleteString(lastWord.method, upTo: index)
        }
        return first.autocompleteString(lastWord.method)   // no blank: drill-i may be meant as drill-ii
    }
}

/// Unciv ConsoleHintException: a minor user error, shown as a gold hint
struct ConsoleHintException: Error { let hint: String; init(_ h: String) { hint = h } }
/// Unciv ConsoleErrorException: a user error, shown in red
struct ConsoleErrorException: Error { let error: String; init(_ e: String) { error = e } }

/// Unciv ConsoleCommand: a node or an action, each handling the parameters after its own name.
@MainActor
protocol ConsoleCommand: AnyObject {
    func handle(_ console: DevConsole, _ params: [CliInput]) -> DevConsole.Response
    /// The string to replace the last parameter with; nil is no change. A blank at its end only for an unambiguous match.
    func autocomplete(_ console: DevConsole, _ params: [CliInput]) throws -> String?
}

/// Unciv ConsoleAction: a format ("unit add <civName> <unitName>") and the action; the format is checked first - a wrong
/// number of parameters is the hint "Format: …" - and its parameter types give the autocomplete options.
@MainActor
final class ConsoleAction: ConsoleCommand {
    let format: String
    let action: (DevConsole, [CliInput]) throws -> DevConsole.Response
    /// an action's own autocomplete override (unit addpromotion / removepromotion)
    let customAutocomplete: ((DevConsole, [CliInput]) throws -> String?)?
    init(_ format: String, autocomplete: ((DevConsole, [CliInput]) throws -> String?)? = nil, _ action: @escaping (DevConsole, [CliInput]) throws -> DevConsole.Response) {
        self.format = format; self.action = action; customAutocomplete = autocomplete
    }
    func handle(_ console: DevConsole, _ params: [CliInput]) -> DevConsole.Response {
        do {
            try validateFormat(params)
            return try action(console, params)
        } catch let e as ConsoleHintException { return .hint(e.hint) }
        catch let e as ConsoleErrorException { return .error(e.error) }
        catch { return .error("\(error)") }
    }
    func autocomplete(_ console: DevConsole, _ params: [CliInput]) throws -> String? {
        if let customAutocomplete { return try customAutocomplete(console, params) }
        func strip(_ s: String, _ a: String, _ b: String) -> String {
            s.count >= a.count + b.count && s.hasPrefix(a) && s.hasSuffix(b) ? String(s.dropFirst(a.count).dropLast(b.count)) : s
        }
        let formatParams = format.split(separator: " ").dropFirst(2).map { strip(strip(strip(String($0), "<", ">"), "[", "]"), "\"", "\"") }
        if formatParams.isEmpty { return nil }                    // nothing to autocomplete - for example "history " + tab
        if formatParams.count < params.count { return nil }      // the format has no definition, so there are no options to choose from
        // `tile addriver` and Tab: another format parameter but no parameter yet - the caller replaces the second word
        let lastParam: CliInput? = params.indices.contains(params.count - 1) && formatParams.indices.contains(params.count - 1) ? params.last : nil
        let formatParam = lastParam != nil ? formatParams[params.count - 1] : formatParams[0]
        let result = CliInput.autocomplete(lastParam ?? .empty, console.parameterOptions(formatParam), console)
        if lastParam != nil || result == nil { return result }
        return String(format.split(separator: " ")[1]) + " " + result!
    }
    /// Unciv validateFormat: the `<required>` and `[optional]` words (any number after "]..."), an empty last parameter
    /// from a trailing blank not counted
    private func validateFormat(_ params: [CliInput]) throws {
        let all = format.split(separator: " ")
        let required = all.filter { $0.hasPrefix("<") }.count
        let optional = format.hasSuffix("]...") ? 999_999 : all.filter { $0.hasPrefix("[") }.count
        let size = params.isEmpty ? 0 : params.last!.isEmpty ? params.count - 1 : params.count
        if size < required || size > required + optional { throw ConsoleHintException("Format: \(format)") }
    }
}

/// Unciv ConsoleCommandNode: its subcommands by name. No word is the hint "Available commands: a, b"; an unknown one
/// the error "Invalid command.\nAvailable commands:\n- a\n- b" (the names sorted).
@MainActor
final class ConsoleCommandNode: ConsoleCommand {
    let subcommands: [String: ConsoleCommand]
    init(_ subcommands: [String: ConsoleCommand]) { self.subcommands = subcommands }
    func handle(_ console: DevConsole, _ params: [CliInput]) -> DevConsole.Response {
        guard let first = params.first else { return .hint(availableCommands(invalid: false)) }
        guard let handler = subcommands[DevConsole.fold(first.description)] else { return .error(availableCommands(invalid: true)) }
        return handler.handle(console, Array(params.dropFirst()))
    }
    func autocomplete(_ console: DevConsole, _ params: [CliInput]) throws -> String? {
        let firstParam = params.first ?? .empty
        let key = DevConsole.fold(firstParam.description)
        // Deliberate departure: Unciv drills into a node whose name is typed without a blank ("unit" + Tab) and replaces
        // the word with its subcommands' common prefix, "" - the word was deleted. The name is completed with a blank.
        guard let handler = subcommands[key], params.count > 1 || !(handler is ConsoleCommandNode) else {
            return CliInput.autocomplete(firstParam, subcommands.keys.map { CliInput($0) }, console)
        }
        let result = try handler.autocomplete(console, Array(params.dropFirst()))
        // Deliberate departure: an action whose format names it otherwise ("civ addtech" - format "civ addtechnology ...")
        // completed to the format's word, which is no command; the typed key is kept
        if params.count == 1, let action = handler as? ConsoleAction, let result,
           let word = action.format.split(separator: " ").dropFirst().first, String(word) != key, result.hasPrefix(word + " ") {
            return key + result.dropFirst(word.count)
        }
        return result
    }
    private func availableCommands(invalid: Bool) -> String {
        let names = subcommands.keys.sorted()
        return invalid ? "Invalid command.\nAvailable commands:\n- " + names.joined(separator: "\n- ") : "Available commands: " + names.joined(separator: ", ")
    }
}

/// Unciv DevConsolePopup's logic and Console*Commands: `unit / city / tile / civ / game / diplomacy / history` with
/// Unciv's formats, parameters (CliInput), messages, autocomplete and history.
@MainActor
final class DevConsole {
    struct Response {
        enum Kind { case ok, error, hint, completions }
        let kind: Kind
        let message: String
        static let ok = Response(kind: .ok, message: "")
        static func error(_ m: String) -> Response { Response(kind: .error, message: m) }
        static func hint(_ m: String) -> Response { Response(kind: .hint, message: m) }
    }

    unowned let controller: GameController
    init(controller: GameController) { self.controller = controller }
    private var state: GameState { controller.state }

    /// Turkish keyboards type a dotless ı for i; command names fold it so they still match.
    static func fold(_ s: String) -> String { s.replacingOccurrences(of: "ı", with: "i").replacingOccurrences(of: "İ", with: "i") }
    /// Unciv Stat.entries, in order
    static let statNames = ["Production", "Food", "Gold", "Science", "Culture", "Happiness", "Faith"]
    /// Unciv Stat.statsWithCivWideField
    static let civWideStats: Set<String> = ["Gold", "Science", "Culture", "Faith", "Happiness"]
    /// Unciv RiverGenerator.RiverDirections: the six clock positions a river edge can be named by.
    static let riverDirections: [(String, Int)] = [("North", HexCoord.dirN), ("NorthEast", HexCoord.dirNE), ("SouthEast", HexCoord.dirSE), ("South", HexCoord.dirS), ("SouthWest", HexCoord.dirSW), ("NorthWest", HexCoord.dirNW)]
    /// Unciv UnitActionType.entries but TriggerUnique, in order
    static let unitActionTypes = ["StopEscortFormation", "EscortFormation", "Automate", "StopAutomation", "StopMovement", "Sleep", "SleepUntilHealed", "Fortify",
        "FortifyUntilHealed", "Guard", "Explore", "StopExploration", "Upgrade", "Transform", "Pillage", "Paradrop", "AirSweep", "SetUp", "FoundCity", "Repair",
        "CreateImprovement", "HurryResearch", "HurryPolicy", "HurryWonder", "HurryBuilding", "ConductTradeMission", "FoundReligion", "SpreadReligion", "RemoveHeresy",
        "EnhanceReligion", "GiftUnit", "Skip", "AddInCapital"]
    /// Unciv DiplomacyFlags.entries, in order
    static let diplomacyFlags = ["DeclinedLuxExchange", "DeclinedPeace", "DeclinedResearchAgreement", "DeclinedEmbassy", "DeclinedOpenBorders", "DeclaredWar", "DeclarationOfFriendship", "DeclinedDeclarationOfFriendship", "DefensivePact", "DeclinedDefensivePact", "DeclinedJoinWarOffer", "ResearchAgreement", "BorderConflict", "TilesStolen", "SettledCitiesNearUs", "AgreedToNotSettleNearUs", "IgnoreThemSettlingNearUs", "SpreadReligionInOurCities", "AgreedToNotSpreadReligion", "IgnoreThemSpreadingReligion", "DiscoveredSpiesInOurCities", "AgreedToNotSendSpies", "IgnoreThemSendingSpies", "AgreedToNotAttackUs", "MilitaryPresenceNearBorderOrAttackedUsDespitePromise", "IgnoreMilitaryPresenceNearBorder", "ProvideMilitaryUnit", "MarriageCooldown", "NotifiedAfraid", "RecentlyPledgedProtection", "RecentlyWithdrewProtection", "AngerFreeIntrusion", "RememberDestroyedProtectedMinor", "RememberAttackedProtectedMinor", "RememberBulliedProtectedMinor", "RememberSidedWithProtectedMinor", "Denunciation", "WaryOf", "Bullied", "RecentlyAttacked", "ResourceTradesCutShort"]

    /// Unciv CliInput.toInt: `content.toIntOrNull()` - a Kotlin Int, 32 bits - so a number outside Int32 is "not a valid
    /// number" as much as one that is no number at all (Swift's Int32(String) takes the same signs and digits). Our own
    /// Int is 64 bits, and taking 9223372036854775807 there stopped the app a step later: `game setturn` adding 1 to it,
    /// `civ addstat` adding it to the science or converting the Double it became back to Int.
    nonisolated static func parseInt(_ s: String) -> Int? { Int32(s).map { Int($0) } }

    // MARK: the response label during autocomplete (Unciv DevConsolePopup.showResponse)
    /// What autocomplete put on the response label: nil untouched, .some(nil) cleared, else the matches or an error.
    private(set) var autocompleteLabel: Response?? = nil
    func showResponse(_ r: Response?) { autocompleteLabel = .some(r) }
    /// Unciv `history`: DevConsolePopup.showHistory() opens the history list (when there is one).
    private(set) var historyRequested = false
    /// ConsoleTriggerAction.getUnique's `console.textField.text = ...` (cursor at the end): the line a deprecated unique's
    /// replacement puts on the console, nil for none.
    private(set) var textFieldReplacement: String? = nil

    // MARK: entry points
    /// Unciv DevConsolePopup.handleCommand: the trimmed line split into parameters, handled from the root.
    func handle(_ line: String) -> Response {
        historyRequested = false
        textFieldReplacement = nil
        let params = CliInput.split(line.trimmingCharacters(in: .whitespacesAndNewlines))
        let r = root.handle(self, params)
        if r.kind == .ok { controller.refresh() }
        return r
    }
    /// Unciv DevConsolePopup.getAutocomplete: how many characters to take off the end of the line (the last parameter as
    /// typed) and what to put there. A ConsoleErrorException (a promotion completion with no unit) is the red response.
    func autocomplete(_ line: String) -> (remove: Int, add: String)? {
        autocompleteLabel = nil
        let params = CliInput.split(line)
        do {
            guard let add = try root.autocomplete(self, params) else { return nil }
            return (params.last?.originalLength ?? 0, add)
        } catch let e as ConsoleErrorException { showResponse(.error(e.error)); return nil }
        catch { return nil }
    }

    // MARK: selection (Unciv DevConsolePopup)
    /// Unciv getSelectedTile: `screen.mapHolder.selectedTile` - the tile last tapped on the map, which our battle table
    /// keeps as its target (every tap sets it, explored or not).
    func selectedTile() throws -> HexCoord {
        if let t = controller.battleTarget ?? controller.infoTile, state.map.contains(t) { return t }
        throw ConsoleErrorException("Select tile")
    }
    /// Unciv getSelectedUnit: the unit table's selected unit if it stands on the selected tile, else the tile's first unit
    /// (Tile.getUnits: the military unit, the civilian, then the air units) - whoever owns it.
    func selectedUnit() throws -> Unit {
        let t = try selectedTile()
        let here = state.units(at: t)
        guard let first = here.first else { throw ConsoleErrorException("Select tile with units") }
        if let u = controller.selectedUnit, u.coord == t { return u }
        return first
    }
    /// Unciv getSelectedCity: `getSelectedTile().getCity()` - the city owning the selected tile.
    func selectedCity() throws -> City {
        guard let c = state.owningCity(try selectedTile()) else { throw ConsoleErrorException("Select tile belonging to city") }
        return c
    }
    /// Unciv getCivByNameOrNull: the first civilization whose civID the parameter equals
    func civByNameOrNull(_ name: CliInput) -> Civilization? { state.civs.first { name.equals($0.nation) } }
    /// Unciv getCivByName: "Unknown civ: x"
    func civByName(_ name: CliInput) throws -> Civilization {
        guard let c = civByNameOrNull(name) else { throw ConsoleErrorException("Unknown civ: \(name)") }
        return c
    }
    /// Unciv getCivByNameOrSelected: the named civ, else the world screen's selectedCiv
    func civByNameOrSelected(_ name: CliInput?) throws -> Civilization { try name.map { try civByName($0) } ?? state.player }
    /// Unciv getCity: `gameInfo.getCities()` - every civ's cities in civ order - "Unknown city: x"
    func cityNamed(_ name: CliInput) throws -> City {
        guard let c = state.civs.flatMap({ state.cities(of: $0.id) }).first(where: { name.equals($0.name) }) else { throw ConsoleErrorException("Unknown city: \(name)") }
        return c
    }

    // MARK: parameter types (Unciv ConsoleParameterType)
    /// Unciv ConsoleParameterType.multiOptions: the options of each `|`-separated type; the trigger templates as Quoted
    /// parameters (preferquoted), every other as typed names
    func parameterOptions(_ name: String) -> [CliInput] {
        name.split(separator: "|").flatMap { type -> [CliInput] in
            let quoted = type == "triggeredCivUniqueTemplate" || type == "triggeredUnitUniqueTemplate"
            return optionNames(String(type)).map { CliInput($0, quoted ? .quoted : nil) }
        }
    }
    private func optionNames(_ type: String) -> [String] {
        let rs = state.rs
        switch type {
        case "civName": return state.civs.map { $0.nation }
        case "unitName": return rs.unitOrder
        case "promotionName": return rs.promotionOrder.map { $0.name }
        case "improvementName": return rs.improvementOrder
        case "featureName": return rs.terrainOrder.filter { rs.terrains[$0]?.type == .terrainFeature }
        case "terrainName": return rs.terrainOrder.filter { rs.terrains[$0].map { $0.type == .land || $0.type == .water || $0.type == .naturalWonder } ?? false }
        case "resourceName": return rs.resourceOrder
        case "stat": return DevConsole.statNames
        case "religionName": return religionKeys
        case "buildingName": return rs.buildingOrder
        case "direction": return DevConsole.riverDirections.map { $0.0 }
        case "policyName": return rs.policyBranches.map { $0.name } + rs.policyOrder
        case "techName": return rs.techOrder
        case "cityName": return state.civs.flatMap { state.cities(of: $0.id).map { $0.name } }
        case "triggeredCivUniqueTemplate": return ConsoleUniqueTypes.all.filter { $0.inTriggerable }.map { $0.text }
        case "triggeredUnitUniqueTemplate": return ConsoleUniqueTypes.all.filter { $0.inUnitTriggerable }.map { $0.text }
        case "difficulty": return rs.difficulties.map { $0.name }
        case "boolean": return ["true", "false"]
        case "diplomacyFlag": return DevConsole.diplomacyFlags
        case "diplomaticModifier": return DiploModifier.allCases.map { $0.rawValue }
        case "newCivName": return rs.nationOrder.filter { n in !state.civs.contains { $0.nation == n } }
        // Unciv 5.0.1 (f096e3278): gpName, quest and cityState
        case "gpName": return rs.unitOrder.filter { rs.units[$0]?.isGreatPerson == true }
        case "quest": return rs.quests.map { $0.name }
        case "cityState": return state.civs.filter { $0.isCityState }.map { $0.nation }
        case "unitAction": return DevConsole.unitActionTypes   // Unciv 5.0.6 (505c83314)
        default: return []
        }
    }
    /// Unciv `gameInfo.religions.keys`: a HashMap of the pantheons (under their belief) and the founded religions
    private var religionKeys: [String] {
        var keys: [String] = []
        for civ in state.civs { for k in [civ.pantheonBelief, civ.religionName].compactMap({ $0 }) where !keys.contains(k) { keys.append(k) } }
        var table = 16
        while Double(keys.count) > Double(table) * 0.75 { table *= 2 }
        return javaHashMapOrder(keys, tableLength: table)
    }

    // MARK: the command tree (Unciv ConsoleCommandRoot)
    private lazy var root = ConsoleCommandNode([
        "unit": unitCommands(),
        "city": cityCommands(),
        "tile": tileCommands(),
        "civ": civCommands(),
        // Unciv: console.showHistory(), then hint("") - "Trick console into staying open"
        "history": ConsoleAction("history") { c, _ in c.historyRequested = true; return .hint("") },
        "game": gameCommands(),
        "diplomacy": diplomacyCommands(),
    ])

    // MARK: unit (Unciv ConsoleUnitCommands)
    private func unitCommands() -> ConsoleCommandNode {
        ConsoleCommandNode([
            "checkfilter": ConsoleAction("unit checkfilter <unitFilter>") { c, p in
                let u = try c.selectedUnit()
                return .hint("\(c.state.unitMatches(u, p[0].originalUnquoted))")
            },
            "add": ConsoleAction("unit add <civName> <unitName>") { c, p in
                // Unciv: civ.units.placeUnitNearTile(selectedTile.position, baseUnit) - OK whether or not there was room
                let t = try c.selectedTile()
                let civ = try c.civByName(p[0])
                let name = try p[1].find(c.state.rs.unitOrder, "BaseUnit")
                _ = c.state.spawnUnit(name, civId: civ.id, at: t)
                return .ok
            },
            "remove": ConsoleAction("unit remove [all]") { c, p in
                // Unciv: `unit.destroy()` - for "all", every unit of every civ (a carrier's cargo goes with it, and is then skipped)
                if let first = p.first, first.equals("all") {
                    for civ in c.state.civs { for u in c.state.units(of: civ.id) { c.state.destroyUnit(u.id) } }
                    c.controller.selectedUnitId = nil
                    return .ok
                }
                let u = try c.selectedUnit(); c.state.destroyUnit(u.id)
                if c.controller.selectedUnitId == u.id { c.controller.selectedUnitId = nil }
                return .ok
            },
            // Unciv: `unit.promotions.addPromotion(promotion.name, isFree = true)` - its triggers, one-shot effects,
            // updateUniques and updateVisibleTiles. Its autocomplete offers the promotions the unit lacks, brackets removed
            // ("Note: filtering by unit.type.name in promotion.unitTypes sounds good ... but would also prevent promotions
            // that can be legally obtained like Morale and Rejuvenation")
            "addpromotion": ConsoleAction("unit addpromotion <promotionName>", autocomplete: { c, p in
                let has = try c.selectedUnit().promotions
                let options = c.state.rs.promotionOrder.map { $0.name }.filter { !has.contains($0) }
                    .map { $0.replacingOccurrences(of: "[", with: "").replacingOccurrences(of: "]", with: "") }
                return CliInput.autocomplete(p.last ?? .empty, options.map { CliInput($0) }, c)
            }) { c, p in
                let u = try c.selectedUnit()
                let name = try p[0].find(c.state.rs.promotionOrder.map { $0.name }, "Promotion")
                c.state.addPromotion(unitId: u.id, name, isFree: true)
                return .ok
            },
            // Unciv: only a promotion the unit has; "No such action in-game so we need to manually update" - the
            // promotion goes, then updateUniques and updateVisibleTiles, and no "upon losing" trigger fires
            "removepromotion": ConsoleAction("unit removepromotion <promotionName>", autocomplete: { c, p in
                CliInput.autocomplete(p.last ?? .empty, try c.selectedUnit().promotions.map { CliInput($0) }, c)
            }) { c, p in
                let u = try c.selectedUnit()
                guard let name = p[0].findOrNull(u.promotions) else { throw ConsoleErrorException("Promotion not found on unit") }
                guard let i = c.state.unitIndex(u.id) else { return .ok }
                if let k = c.state.units[i].promotions.firstIndex(of: name) { c.state.units[i].promotions.remove(at: k) }
                c.state.updateUnitUniquesCache(u.id)
                c.state.updateVisibleTilesAfterPromotionChange(u.id)
                return .ok
            },
            "setmovement": ConsoleAction("unit setmovement [amount]") { c, p in
                // Unciv: amount defaults to maxMovement but is not limited by it; a Float, never below 0
                let u = try c.selectedUnit()
                var movement = c.state.maxMovement(of: u)   // Unciv MapUnit.getMaxMovement: embarked 2, civ and conditional uniques
                if let s = p.first, !s.isEmpty { movement = Double(try s.toFloat()) }
                if movement < 0 { throw ConsoleErrorException("Number out of range") }
                if let i = c.state.unitIndex(u.id) { c.state.units[i].movementLeft = movement }
                return .ok
            },
            "sethealth": ConsoleAction("unit sethealth [amount]") { c, p in
                // Unciv: `params.firstOrNull()?.takeIf { !it.isEmpty() }?.toInt() ?: 100`, checked before the unit
                var h = 100
                if let s = p.first, !s.isEmpty { h = try s.toInt() }
                guard (1...100).contains(h) else { throw ConsoleErrorException("Number out of range") }
                let u = try c.selectedUnit()
                if let i = c.state.unitIndex(u.id) { c.state.units[i].health = h }
                return .ok
            },
            "setxp": ConsoleAction("unit setxp [amount]") { c, p in
                // Unciv: `params.firstOrNull()?.toInt() ?: throw "No XP provided"`, then "Number out of range" below 0
                guard let s = p.first else { throw ConsoleErrorException("No XP provided") }
                let xp = try s.toInt()
                if xp < 0 { throw ConsoleErrorException("Number out of range") }
                let u = try c.selectedUnit()
                if let i = c.state.unitIndex(u.id) { c.state.units[i].xp = xp }
                return .ok
            },
            "activatetrigger": triggerAction("unit"),
            // Unciv 5.0.6 (505c83314): `unit action <unitAction>` - UnitActions.invokeUnitAction: the first enabled action of
            // that type, of a unit of any civ; the autocomplete offers the types the unit has now
            "action": ConsoleAction("unit action <unitAction>", autocomplete: { c, p in
                let u = try c.selectedUnit()
                let types = UnitPanel.actions(c.state, unit: u, controller: c.controller).compactMap { UnitPanel.uncivType($0.id) }.filter { DevConsole.unitActionTypes.contains($0) }
                return CliInput.autocomplete(p.last ?? .empty, types.map { CliInput($0) }, c)
            }) { c, p in
                let type = try p[0].enumValue("UnitActionType", DevConsole.unitActionTypes)
                let u = try c.selectedUnit()
                guard c.controller.invokeUnitAction(u, type) else { return .error("\(u.name) did not perform \(type) successfully") }
                return .ok
            },
        ])
    }

    // MARK: city (Unciv ConsoleCityCommands)
    private func cityCommands() -> ConsoleCommandNode {
        ConsoleCommandNode([
            // Unciv: `city.matchesFilter(params[0].originalUnquoted())` - MultiFilter, viewingCiv the owner
            "checkfilter": ConsoleAction("city checkfilter <cityFilter>") { c, p in
                let city = try c.selectedCity()
                return .hint("\(c.state.cityMatchesFilter(p[0].originalUnquoted, city: city, viewer: city.civId))")
            },
            "add": ConsoleAction("city add <civName>") { c, p in
                // Unciv: major civs and city-states only; any tile that is not already a city centre - water or foreign land
                // included - gets `civ.addCity(position)`: CityFounder.foundCity without a unit, then chooseNextConstruction
                let civ = try c.civByName(p[0])
                guard civ.isMajor || civ.isCityState else { throw ConsoleErrorException("Can only add cities to major civs or city states") }
                let t = try c.selectedTile()
                if c.state.map[t]?.isCityCenter == true { throw ConsoleErrorException("Tile already contains a city center") }
                if let cityId = c.state.foundCity(civId: civ.id, at: t, unitId: nil) { c.state.chooseNextConstructionIfAutomated(cityId: cityId) }
                return .ok
            },
            "remove": ConsoleAction("city remove") { c, _ in
                let city = try c.selectedCity(); c.state.destroyCity(cityId: city.id, overrideSafeties: true)   // Unciv: destroyCity(overrideSafeties = true)
                c.controller.selectedCityId = nil
                return .ok
            },
            "setpop": ConsoleAction("city setpop <amount>") { c, p in
                // Unciv: population.setPopulation(n) = addPopulation(n - population) - religion pressure and the citizens follow
                let city = try c.selectedCity(); let n = try p[0].toInt()
                guard n >= 1 else { throw ConsoleErrorException("Population must be at least 1") }
                if let i = c.state.cityIndex(city.id) { c.state.addPopulation(cityIndex: i, n - c.state.cities[i].population) }
                return .ok
            },
            "setname": ConsoleAction("city setname <\"name\">") { c, p in
                let city = try c.selectedCity()
                if let i = c.state.cityIndex(city.id) { c.state.cities[i].name = p[0].originalUnquoted }
                return .ok
            },
            "addtile": ConsoleAction("city addtile <cityName> [radius]") { c, p in
                // Unciv: the selected tile must border a tile of the city and not be a city centre; every tile in the radius
                // that is not the city's own nor a city centre goes through city.expansion.takeOwnership
                let t = try c.selectedTile()
                let city = try c.cityNamed(p[0])
                if !c.state.map.neighbors(of: t).contains(where: { c.state.owningCity($0)?.id == city.id }) {
                    throw ConsoleErrorException("Tile is not adjacent to any tile already owned by the city")
                }
                if c.state.map[t]?.isCityCenter == true { throw ConsoleErrorException("Cannot transfer city center") }
                let radius = p.count > 1 ? try p[1].toInt() : 0
                for tile in c.state.map.tilesWithin(t, radius: radius) where c.state.owningCity(tile)?.id != city.id && c.state.map[tile]?.isCityCenter != true {
                    c.state.takeOwnership(cityId: city.id, tile)
                }
                return .ok
            },
            "removetile": ConsoleAction("city removetile") { c, _ in
                // Unciv: the selected city (the one owning the tile) relinquishes it
                let t = try c.selectedTile(); let city = try c.selectedCity()
                c.state.relinquishOwnership(cityId: city.id, t)
                return .ok
            },
            "religion": ConsoleAction("city religion <religionName> <±pressure>") { c, p in
                // Unciv: `params[0].findOrNull(gameInfo.religions.keys) ?: throw "'x' is not a known religion"`
                let city = try c.selectedCity()
                guard let religion = p[0].findOrNull(c.religionKeys) else { throw ConsoleErrorException("'\(p[0])' is not a known religion") }
                let amount = try p[1].toInt()
                guard let i = c.state.cityIndex(city.id) else { return .ok }
                // Unciv: addPressure(religion, pressure.coerceAtLeast(-current)); updatePressureOnPopulationChange(0)
                c.state.addPressure(cityIndex: i, religion, max(amount, -Int(c.state.cities[i].religionPressure[religion] ?? 0)))
                if c.state.cities[i].religionPressure[religion] == 0 { c.state.cities[i].religionPressure[religion] = nil }
                c.state.updatePressureOnPopulationChange(cityIndex: i, 0)
                return .ok
            },
            "sethealth": ConsoleAction("city sethealth [amount]") { c, p in
                // Unciv: City.getMaxHealth() - 200 plus the buildings' cityHealth (Walls give 50)
                let city = try c.selectedCity(); let maxHealth = c.state.cityMaxHealth(city)
                let h = p.isEmpty ? maxHealth : try p[0].toInt()
                guard (1...maxHealth).contains(h) else { throw ConsoleErrorException("Number out of range") }
                if let i = c.state.cityIndex(city.id) { c.state.cities[i].health = h }
                return .ok
            },
            "addbuilding": ConsoleAction("city addbuilding <buildingName>") { c, p in
                // Unciv: cityConstructions.addBuilding(building) - free buildings, triggers and the stats update with it
                let city = try c.selectedCity()
                guard let name = p[0].findOrNull(c.state.rs.buildingOrder), let i = c.state.cityIndex(city.id) else { throw ConsoleErrorException("Unknown building") }
                c.state.addBuilding(cityIndex: i, name)
                return .ok
            },
            "removebuilding": ConsoleAction("city removebuilding <buildingName>") { c, p in
                let city = try c.selectedCity()
                guard let name = p[0].findOrNull(c.state.rs.buildingOrder), let i = c.state.cityIndex(city.id) else { throw ConsoleErrorException("Unknown building") }
                c.state.removeBuilding(cityIndex: i, name)
                return .ok
            },
            "setpuppet": ConsoleAction("city setpuppet <boolean>") { c, p in
                // Unciv: `city.isPuppet = params.getOrNull(0)?.toBoolean() ?: true` - the flag only, no puppet or annex chain
                let city = try c.selectedCity(); let on = try p.first.map { try $0.toBoolean() } ?? true
                if let i = c.state.cityIndex(city.id) { c.state.cities[i].isPuppet = on }
                return .ok
            },
        ])
    }

    // MARK: civ (Unciv ConsoleCivCommands)
    private func civCommands() -> ConsoleCommandNode {
        ConsoleCommandNode([
            "addstat": ConsoleAction("civ addstat <stat> <amount> [civ]") { c, p in
                // Unciv: the Stat, then "<Stat> is not civ-wide" outside Stat.statsWithCivWideField, the amount, the civ;
                // Civilization.addStat - culture through the policy manager and the contest totals, faith likewise,
                // happiness does nothing
                let stat = try p[0].toStat()
                guard DevConsole.civWideStats.contains(stat) else { throw ConsoleErrorException("\(stat) is not civ-wide") }
                let amount = try p[1].toInt()
                let civ = try c.civByNameOrSelected(p.count > 2 ? p[2] : nil)
                c.state.applyStatGain(civId: civ.id, stat: stat, amount: Double(amount))
                return .ok
            },
            "setplayertype": ConsoleAction("civ setplayertype <civName> <ai/human>") { c, p in
                let civ = try c.civByName(p[0])
                guard civ.isMajor else { throw ConsoleErrorException("Can only change player type for major civs") }
                let type = try p[1].enumValue("PlayerType", ["AI", "Human"])
                if let i = c.state.civIndex(civ.id) {
                    c.state.civs[i].isPlayer = type == "Human"
                    // Unciv 4.22.17 (6b43652a1): "Current one is empty (AI's don't update it) or stale (earlier civ
                    // setplayertype)" - exploredRegion.rebuildFor(tileMap, civ)
                    if type == "Human" { c.state.rebuildExploredRegion(i) }
                }
                return .ok
            },
            "revealmap": ConsoleAction("civ revealmap [civName]") { c, p in
                let civ = try c.civByNameOrSelected(p.first)
                if let i = c.state.civIndex(civ.id) { c.state.civs[i].explored = Set(c.state.map.tiles.map { $0.coord }); c.state.checkExploredRegionForWholeMap(i) }
                return .ok
            },
            "activatetrigger": triggerAction("civ"),
            "addpolicy": ConsoleAction("civ addpolicy <civName> <policyName>") { c, p in
                // Unciv: a policy or branch (findCliInput<Policy>); adopted already → a hint; else freePolicies++ and adopt,
                // with its triggers, the branch completion and the city stats refresh
                let civ = try c.civByName(p[0]); guard let i = c.state.civIndex(civ.id) else { return .ok }
                let branch = p[1].findOrNull(c.state.rs.policyBranches.map { $0.name })
                guard let name = branch ?? p[1].findOrNull(c.state.rs.policyOrder) else { throw ConsoleErrorException("Unrecognized policy") }
                if c.state.civs[i].policies.contains(name) { return .hint("\(civ.nation) already has adopted \(name)") }
                c.state.civs[i].freePolicies += 1
                if branch != nil { c.state.adopt(civId: civ.id, branch: name, ignoringRequirements: true) } else { c.state.adopt(civId: civ.id, policy: name, ignoringRequirements: true) }
                return .ok
            },
            "removepolicy": ConsoleAction("civ removepolicy <civName> <policyName>") { c, p in
                // Unciv: removePolicy(policy, assumeWasFree = true) - "See UniqueType.OneTimeRemovePolicy"
                let civ = try c.civByName(p[0]); guard let i = c.state.civIndex(civ.id) else { return .ok }
                guard let name = p[1].findOrNull(c.state.rs.policyBranches.map { $0.name }) ?? p[1].findOrNull(c.state.rs.policyOrder) else { throw ConsoleErrorException("Unrecognized policy") }
                if !c.state.civs[i].policies.contains(name) { return .hint("\(civ.nation) does not have \(name)") }
                c.state.removePolicy(civId: civ.id, name, assumeWasFree: true)
                return .ok
            },
            // Unciv's key is "addtech", its format "civ addtechnology ..." (and the same for removetech)
            "addtech": ConsoleAction("civ addtechnology <civName> <techName>") { c, p in
                let civ = try c.civByName(p[0]); guard let i = c.state.civIndex(civ.id) else { return .ok }
                guard let t = p[1].findOrNull(c.state.rs.techOrder) else { throw ConsoleErrorException("Unrecognized technology") }
                if c.state.civs[i].techs.contains(t) { return .hint("\(civ.nation) already has researched \(t)") }
                c.state.addTechnology(civId: c.state.civs[i].id, tech: t, showNotification: false)   // Unciv: addTechnology(tech.name, false)
                return .ok
            },
            "removetech": ConsoleAction("civ removetechnology <civName> <techName>") { c, p in
                let civ = try c.civByName(p[0]); guard let i = c.state.civIndex(civ.id) else { return .ok }
                guard let t = p[1].findOrNull(c.state.rs.techOrder) else { throw ConsoleErrorException("Unrecognized technology") }
                if !c.state.civs[i].techs.contains(t) { return .hint("\(civ.nation) does not have \(t)") }
                c.state.civs[i].techs.remove(t)
                return .ok
            },
            // Unciv: `Countables.getCountableAmount(params[0].originalUnquoted(), GameContext(civ))` as a hint, the
            // civ the named one or the selected
            "checkcountable": ConsoleAction("civ checkcountable <countable> [civName]") { c, p in
                let civ = try c.civByNameOrSelected(p.count > 1 ? p[1] : nil)
                let amount = c.state.countable(p[0].originalUnquoted, GameState.UniqueContext(civId: civ.id))
                return .hint(amount.map { "\($0)" } ?? "Invalid countable")
            },
            "add": ConsoleAction("civ add <newCivName>") { c, p in
                // Unciv "meant for Scenario building": a nation not yet in the game, as one settler-like unit near the
                // selected tile (a city-state is set up by initCityState first); no room for it takes the civ out again
                let present = Set(c.state.civs.map { $0.nation })
                let nation = try p[0].find(c.state.rs.nationOrder.filter { !present.contains($0) }, "Nation")
                let t = try c.selectedTile()
                // "Not random - getting a Conquistador might be unfair"
                guard let settler = c.state.rs.unitOrder.compactMap({ c.state.rs.units[$0] }).first(where: { ($0.uniqueTo == nil || $0.uniqueTo == nation) && $0.isSettler }) else {
                    throw ConsoleErrorException("No allowed Settler units in the ruleset")
                }
                var civ = c.state.newCivilization(nation: nation)
                if c.state.rs.nations[nation]?.isCityState == true {
                    var rng = c.state.stateBasedRandom("DevConsole civ add", GameState.UniqueContext(civId: -1))   // GameContext(gameInfo = gameInfo)
                    if !c.state.initCityState(&civ, usedMajorCivs: Set(c.state.civs.filter { $0.isMajor }.map { $0.nation }), rng: &rng) {
                        throw ConsoleErrorException("City-state not allowed in this game")
                    }
                }
                c.state.civs.append(civ)
                let placed = c.state.spawnUnit(settler.name, civId: civ.id, at: t)
                c.state.updateExploration(for: civ.id)   // civ.cache.updateViewableTiles()
                if placed == nil {
                    c.state.civs.removeAll { $0.id == civ.id }
                    return .error("No place for new Settler found")
                }
                return .ok
            },
            "remove": ConsoleAction("civ remove <civName>") { c, p in
                // Unciv: never the current player; a defeated civ is annihilated at once, any other only after the
                // "Do you really want to annihilate the poor buggers?" confirmation
                let civ = try c.civByName(p[0])
                if civ.id == c.state.currentHumanId { throw ConsoleErrorException("Suicide is not yet supported") }
                if c.state.isDefeated(civ) { c.state.annihilateCiv(civ.id) }
                else {
                    let message = "\(civ.nation) has \(c.state.cities(of: civ.id).count) cities and \(c.state.units(of: civ.id).count) units.\n\nDo you really want to annihilate the poor buggers?"
                    c.controller.pendingAnnihilation = GameController.IdentifiedAnnihilation(civId: civ.id, message: message, confirmText: "Yes", removeSpectator: false)
                }
                return .ok
            },
            // Unciv 5.0.1 (f096e3278): civ addgpp - the civ first (named or selected), the great person among
            // greatPeople.getGreatPeople() (the ruleset's great people as this civ's equivalent units, those the settings
            // make unavailable left out), the amount; a "Great Person - [War]" one into greatGeneralPointsCounter, any other
            // through addGreatPersonPoints(name, amount). Both are Counters: an entry that reaches zero is dropped.
            "addgpp": ConsoleAction("civ addgpp <gpName> <amount> [civName]") { c, p in
                let civ = try c.civByNameOrSelected(p.count > 2 ? p[2] : nil)
                var greatPeople: [UnitDef] = []
                for name in c.state.rs.unitOrder {
                    guard let u = c.state.rs.units[name], u.isGreatPerson else { continue }
                    let eq = c.state.equivalentUnit(civ.id, u)
                    if !c.state.isUnavailableBySettings(unit: eq), !greatPeople.contains(where: { $0.name == eq.name }) { greatPeople.append(eq) }
                }
                let name = try p[0].find(greatPeople.map { $0.name }, "BaseUnit")
                let amount = try p[1].toInt()
                guard let i = c.state.civIndex(civ.id), let gp = greatPeople.first(where: { $0.name == name }) else { return .ok }
                if gp.uniqueObjects.contains(where: { $0.pattern == "Great Person - []" && $0.param(0) == "War" }) {   // isGreatPersonOfType("War")
                    let now = (c.state.civs[i].greatGeneralPoints[name] ?? 0) + amount
                    if now == 0 { c.state.civs[i].greatGeneralPoints[name] = nil; c.state.civs[i].greatGeneralOrder.removeAll { $0 == name } }
                    else {
                        if c.state.civs[i].greatGeneralPoints[name] == nil { c.state.civs[i].greatGeneralOrder.append(name) }
                        c.state.civs[i].greatGeneralPoints[name] = now
                    }
                } else {
                    let now = Int(c.state.civs[i].greatPersonPoints[name] ?? 0) + amount
                    if now == 0 { c.state.civs[i].greatPersonPoints[name] = nil; c.state.civs[i].greatPersonOrder.removeAll { $0 == name } }
                    else {
                        if c.state.civs[i].greatPersonPoints[name] == nil { c.state.civs[i].greatPersonOrder.append(name) }
                        c.state.civs[i].greatPersonPoints[name] = Double(now)
                    }
                }
                return .ok
            },
            // Unciv 5.0.1 (f096e3278): civ addquest - `require(cityState.isCityState)`; a global quest goes to every civ
            // the city-state canAssignAQuestTo, an individual one to the named or selected civ ("Cannot assign quest to
            // X" when it can not); QuestManager.assignNewQuest, with its notification. Unciv's failed `require` is an
            // uncaught IllegalArgumentException ("Failed requirement."); ours shows that message as the error.
            "addquest": ConsoleAction("civ addquest <cityState> <quest> [civName]") { c, p in
                let cityState = try c.civByName(p[0])
                guard cityState.isCityState else { throw ConsoleErrorException("Failed requirement.") }
                let questName = try p[1].find(c.state.rs.quests.map { $0.name }, "Quest")
                guard let quest = c.state.questDef(questName) else { return .ok }
                if quest.isGlobal {
                    let assignees = c.state.civs.filter { c.state.canAssignQuest(cityState, to: $0) }
                    c.state.assignQuest(quest, cityState.id, assignees)
                } else {
                    let assignee = try c.civByNameOrSelected(p.count > 2 ? p[2] : nil)
                    if !c.state.canAssignQuest(cityState, to: assignee) { return .error("Cannot assign quest to \(assignee.nation)") }
                    c.state.assignQuest(quest, cityState.id, [assignee])
                }
                return .ok
            },
            // Unciv 5.0.1 (f096e3278): civ removequests - questManager.removeQuestsFor(assignee): the quests the
            // city-state assigned to that civ and its individual quest countdown
            "removequests": ConsoleAction("civ removequests <cityState> [civName]") { c, p in
                let cityState = try c.civByName(p[0])
                guard cityState.isCityState else { throw ConsoleErrorException("Failed requirement.") }
                let assignee = try c.civByNameOrSelected(p.count > 1 ? p[1] : nil)
                if let i = c.state.civIndex(cityState.id) {
                    c.state.civs[i].quests.removeAll { $0.assigneeId == assignee.id }
                    c.state.civs[i].individualQuestCountdown[assignee.id] = nil
                }
                return .ok
            },
        ])
    }

    // MARK: activatetrigger (Unciv ConsoleTriggerAction)
    /// Unciv ConsoleTriggerAction(topLevelCommand): `<top> activatetrigger <triggeredUnique|triggered<Top>UniqueTemplate>
    /// [uniqueParam]...` - UniqueTriggerActivation.triggerUnique with the selected city, unit and tile where there are
    /// some (each required only by its own top-level command), "due to cheating".
    private func triggerAction(_ top: String) -> ConsoleAction {
        let capitalized = top.prefix(1).uppercased() + top.dropFirst()
        let unitTarget = top == "unit"
        return ConsoleAction("\(top) activatetrigger <triggeredUnique|triggered\(capitalized)UniqueTemplate> [uniqueParam]...") { c, params in
            var stack = params
            // "The city and tile blocks could be written shorter without try-catch, but this way the error message is easily kept in one place"
            func optional<T>(_ command: String, _ get: () throws -> T) throws -> T? {
                do { return try get() } catch let e as ConsoleErrorException { if top == command { throw e }; return nil }
            }
            let city = try optional("city") { try c.selectedCity() }
            let unit = try optional("unit") { try c.selectedUnit() }
            let tile = try optional("tile") { try c.selectedTile() }
            // getCiv: `civ activatetrigger` takes an optional civ name first, else the world screen's selected civ
            var civId: Int? = nil
            if top == "civ", let name = stack.first {
                if let named = c.civByNameOrNull(name) { civId = named.id; stack.removeFirst() } else { civId = c.state.playerId }
            }
            guard let civ = civId ?? city?.civId ?? unit?.civId ?? tile.flatMap({ c.state.map[$0]?.ownerCivId }) else {
                throw ConsoleErrorException("A trigger command needs a Civilization from some source")
            }
            let (unique, hint) = try c.triggerUnique(&stack, top: top, unitTarget: unitTarget)
            if !c.state.triggerUniques([unique], civId: civ, cityId: city?.id, unitId: unit?.id, triggerText: "due to cheating", tile: tile) {
                return .error("The `triggerUnique` call failed\n\(hint)")
            }
            return hint.isEmpty ? .ok : .hint(hint)
        }
    }
    /// Unciv ConsoleTriggerAction.getUnique: the first parameter as a Quoted unique; its UniqueType by placeholder text;
    /// the template text followed by more parameters is filled with them; then UniqueValidator.checkUnique on a
    /// ConsoleRulesetObject of the (Unit)Triggerable target: no problem (OK lines at most) runs it with those lines as the
    /// hint; problems other than an ErrorOptionsOnly deprecation alone are the error; a deprecation alone puts the
    /// annotation's replacement on the console's line and runs the unique with the deprecation as the hint.
    private func triggerUnique(_ stack: inout [CliInput], top: String, unitTarget: Bool) throws -> (Unique, String) {
        guard !stack.isEmpty else { throw ConsoleErrorException("Parameter triggeredUnique missing") }
        var uniqueText = stack.removeFirst().toMethod(.quoted)
        let type = try uniqueType(uniqueText, unitTarget: unitTarget)
        // Deliberate departure: Unciv's `uniqueText.equals(uniqueType.text)` drops the template's square brackets
        // ("Free unit appears"), so a typed template never matched and this path never ran; the brackets are kept
        if !stack.isEmpty && uniqueText.matches(CliInput(type.text, .quoted)) {
            // "Simplification: You either specify a fully formatted Unique as one parameter or the default text and a full set of replacements"
            var filled = Translations.placeholderText(type.text)
            let params = stack.map { $0.originalUnquoted }
            // String.fillPlaceholders (Translations.kt:521-524) throws when the template has more placeholders than
            // there are strings; Unciv's would be uncaught (a crash), ours answers with its text as the error
            let keys = filled.components(separatedBy: "[]").count - 1
            if keys > params.count {
                throw ConsoleErrorException("String \(filled) has a different number of placeholders \(Array(repeating: "", count: keys).joined(separator: ", ")) (\(keys)) than the substitutive strings \(params.joined(separator: ", ")) (\(params.count))!")
            }
            for v in params { if let r = filled.range(of: "[]") { filled.replaceSubrange(r, with: "[\(v)]") } }
            uniqueText = CliInput(filled, .quoted)
        }
        let unique = Unique(uniqueText.content)

        // "Validate the found Unique"
        let errors = RulesetValidator.checkUnique(unique.text, containerName: "DevConsole", target: unitTarget ? "UnitTriggerable" : "Triggerable", ruleset: state.rs)
        let errorText = RulesetValidator.errorText(errors, unfiltered: true)
        if RulesetValidator.finalSeverity(errors) == .OK { return (unique, errorText) }   // !errors.isNotOK()

        // "Errors - is deprecation the only problem?"
        let onlyDeprecated = errors.allSatisfy { $0.severity == .ErrorOptionsOnly && $0.text.contains("deprecated") }
        if !onlyDeprecated { throw ConsoleErrorException(errorText) }

        // "Yes: Replace console text field with the deprecation annotation's recommendation" - `unique.type?.
        // getDeprecationAnnotation()`: a UniqueType entry's own @Deprecated, never a removed one's
        if let d = UniqueDeprecation.of(unique), d.typed {
            var replaceWith = d.replaceWith
            let originalPlaceholders = UniqueDeprecation.placeholderParameters(unique.text)
            if originalPlaceholders.count == UniqueDeprecation.placeholderParameters(replaceWith).count {   // "not guaranteed!"
                // String.fillPlaceholders (Translations.kt:519-530): every `[...]` (squareBraceRegex) to "[]", then the
                // first "[]" filled in turn for each top-level parameter
                var filled = replaceWith.replacingOccurrences(of: #"\[([^\]]*)\]"#, with: "[]", options: .regularExpression)
                for p in originalPlaceholders { if let r = filled.range(of: "[]") { filled.replaceSubrange(r, with: "[\(p)]") } }
                replaceWith = filled
            }
            textFieldReplacement = "\(top) activatetrigger \"\(replaceWith)\""
        }
        // "... and return the Unique plus the error as hint"
        return (unique, errorText)
    }
    /// Unciv ConsoleTriggerAction.getUniqueType: the UniqueTypes whose placeholder text the parameter's is (at most 4
    /// looked at) - none, several, or one that is no (unit) triggerable are errors.
    private func uniqueType(_ param: CliInput, unitTarget: Bool) throws -> ConsoleUniqueTypes.Entry {
        let filterText = CliInput(Unique(param.content).pattern, param.method)
        let found = Array(ConsoleUniqueTypes.all.indices.lazy.filter { CliInput(ConsoleUniqueTypes.all[$0].placeholder, param.method).matches(filterText) }.prefix(4))
        let types = found.map { ConsoleUniqueTypes.all[$0] }
        if types.isEmpty { throw ConsoleErrorException("`\(param)` not found in UniqueTypes") }
        if types.count > 1 {
            // `joinToString(limit = 3) { it.text }`: UniqueType.text, which our table keeps for the (unit) triggerable
            // entries only - UniqueTypeInfo.all has every entry's, in the same UniqueType.entries order
            let listed = found.prefix(3).map { UniqueTypeInfo.all[$0].text } + (types.count > 3 ? ["..."] : [])
            throw ConsoleErrorException("`\(param)` has ambiguous UniqueType: \(listed.joined(separator: ", "))?")
        }
        if unitTarget ? types[0].acceptsUnitTriggerable : types[0].acceptsTriggerable { return types[0] }
        throw ConsoleErrorException("`\(param)` is not a Triggerable")
    }

    // MARK: tile (Unciv ConsoleTileCommands)
    /// "We *don't* call TileNormalizer.normalizeToRuleset - we want the console to allow invalid tile configurations."
    /// Every command but `find` acts on the selected tile, through the ported Tile functions, then (where Unciv does) the
    /// owning city reassigns its citizens.
    private func tileCommands() -> ConsoleCommandNode {
        /// Unciv `selectedTile.getCity()?.reassignPopulation()`
        func reassignPopulation(_ c: DevConsole, _ t: HexCoord) { if let city = c.state.owningCity(t) { c.state.assignWorkers(cityId: city.id, why: "DevConsole tile") } }
        /// Unciv getTerrainFeature: `param.find(terrains.values.filter { it.type == TerrainType.TerrainFeature })`
        func feature(_ c: DevConsole, _ p: CliInput) throws -> String {
            try p.find(c.state.rs.terrainOrder.filter { c.state.rs.terrains[$0]?.type == .terrainFeature }, "Terrain")
        }
        /// Unciv ConsoleRiverAction: the edge towards the named neighbour, which has to be land
        func river(_ format: String, _ newValue: Bool) -> ConsoleAction {
            ConsoleAction(format) { c, p in
                let t = try c.selectedTile()
                let name = try p[0].enumValue("RiverDirections", DevConsole.riverDirections.map { $0.0 })
                let d = DevConsole.riverDirections.first { $0.0 == name }!.1
                guard let other = c.state.map.neighbors(of: t).first(where: { t.wrappedDirection(to: $0) == d }) else { throw ConsoleErrorException("tile has no neighbor to the " + name) }
                guard c.state.map[other]?.isLand == true else { throw ConsoleErrorException("there's no land to the " + name) }
                c.state.map.setRiver(t, dir: d, newValue)
                for x in [other, t] {
                    let adjacent = (0..<6).contains { c.state.map.hasRiver(between: x, x.neighbor($0)) }
                    c.state.map.update(x) { $0.riverAdjacent = adjacent }
                }
                return .ok
            }
        }
        return ConsoleCommandNode([
            // Unciv: `selectedTile.matchesFilter(params[0].originalUnquoted())` - Tile.matchesFilter with no observing civ
            "checkfilter": ConsoleAction("tile checkfilter <tileFilter>") { c, p in
                let t = try c.selectedTile()
                guard let tile = c.state.map[t] else { throw ConsoleErrorException("Select tile") }
                return .hint("\(c.state.tileMatches(tile, p[0].originalUnquoted, civId: -1))")
            },
            "setimprovement": ConsoleAction("tile setimprovement <improvementName> [civName]") { c, p in
                // Unciv: `selectedTile.setImprovement(improvement, civ)` - the civ is only the one activating broader effects
                // (road owner, the improvement's uniques, the owning city's refresh), never the tile's owner
                let t = try c.selectedTile()
                let imp = try p[0].find(c.state.rs.improvementOrder, "TileImprovement")
                let civ = p.count > 1 ? try c.civByName(p[1]) : nil
                c.state.setImprovement(at: t, imp, civToActivateBroaderEffects: civ?.id)
                reassignPopulation(c, t)
                return .ok
            },
            "removeimprovement": ConsoleAction("tile removeimprovement") { c, _ in
                let t = try c.selectedTile()
                c.state.setImprovement(at: t, nil); reassignPopulation(c, t)
                return .ok
            },
            "setpillaged": ConsoleAction("tile setpillaged <boolean>") { c, p in
                // Unciv: Tile.setPillaged() / setRepaired()
                let t = try c.selectedTile()
                if try p[0].toBoolean() { c.state.setPillaged(at: t) } else { c.state.setRepaired(at: t) }
                return .ok
            },
            // Unciv: `selectedTile.removeRoad()` (the pillage flag and the neutral-road bookkeeping with it), then the owner's
            // updateCitiesConnectedToCapital
            "removeroad": ConsoleAction("tile removeroad") { c, _ in
                let t = try c.selectedTile()
                c.state.removeRoad(at: t)
                if let owner = c.state.map[t]?.ownerCivId { c.state.updateCitiesConnectedToCapital(owner) }
                return .ok
            },
            "addfeature": ConsoleAction("tile addfeature <featureName>") { c, p in
                // Unciv: a River grows on through RiverGenerator.continueRiverOn; any other feature is added when missing
                let t = try c.selectedTile()
                let f = try feature(c, p[0])
                if f == "River" { _ = c.state.continueRiverOn(t) }
                else { c.state.map.update(t) { if !$0.features.contains(f) { $0.features.append(f) } } }
                reassignPopulation(c, t)
                return .ok
            },
            "removefeature": ConsoleAction("tile removefeature <featureName>") { c, p in
                let t = try c.selectedTile()
                let f = try feature(c, p[0])
                if f == "River" { throw ConsoleHintException("Rivers cannot be removed like a terrain feature - use tile removeriver <direction>") }
                c.state.map.update(t) { if let k = $0.features.firstIndex(of: f) { $0.features.remove(at: k) } }   // Tile.removeTerrainFeature
                reassignPopulation(c, t)
                return .ok
            },
            "setterrain": ConsoleAction("tile setterrain <terrainName>") { c, p in
                let t = try c.selectedTile()
                guard let tile = c.state.map[t] else { throw ConsoleErrorException("Select tile") }
                let name = try p[0].find(c.state.rs.terrainOrder, "Terrain")
                guard let terrain = c.state.rs.terrains[name] else { return .ok }
                if terrain.type == .naturalWonder {
                    // Unciv setNaturalWonder: no features, the wonder, the base it turns into; then every civ that has explored
                    // the tile and lacks the wonder looks for it (discoverNaturalWonders) and updates its stats
                    c.state.map.update(t) { $0.features = []; $0.naturalWonder = name; $0.baseTerrain = terrain.turnsInto ?? $0.baseTerrain }
                    reassignPopulation(c, t)
                    for civ in c.state.civs where !civ.seenNaturalWonders.contains(name) && !c.state.isDefeated(civ) && !civ.isBarbarian && !civ.isSpectator && civ.explored.contains(t) {
                        c.state.discoverNaturalWonders(civId: civ.id)
                        c.state.updateStatsForNextTurn(civ.id)
                    }
                    return .ok
                }
                // Unciv setBaseTerrain: "Changing terrain type is not allowed" - land stays land, water stays water
                if terrain.type != c.state.rs.terrains[tile.baseTerrain]?.type { throw ConsoleErrorException("Changing terrain type is not allowed") }
                c.state.map.update(t) { $0.baseTerrain = name }
                reassignPopulation(c, t)
                return .ok
            },
            "setresource": ConsoleAction("tile setresource <resourceName> [amount]") { c, p in
                let t = try c.selectedTile()
                let r = try p[0].find(c.state.rs.resourceOrder, "TileResource")
                guard let resource = c.state.rs.resources[r] else { return .ok }
                // Unciv: an amount may only be given for a strategic resource, and must be positive.
                var amount: Int? = nil
                if p.count > 1, !p[1].isEmpty { amount = try p[1].toInt() }
                if amount != nil && resource.resourceType != "Strategic" { return .error("Can't set resource amount for \(resource.resourceType) resource") }
                if let a = amount, a <= 0 { return .error("Invalid resource amount") }
                // Unciv Tile.setTileResource(resource) with its default Random: no amount unless strategic, then the
                // "Deposits in [] tiles always provide [] resources" amount or a major/minor deposit of the map's setting
                let setting = c.state.settings.resourceSetting, rs = c.state.rs
                c.state.map.update(t) { tile in
                    tile.resource = r
                    if resource.resourceType != "Strategic" { tile.resourceAmount = 0; return }
                    if let u = resource.uniqueObjects.first(where: { $0.pattern == "Deposits in [] tiles always provide [] resources" && tile.matchesTerrainFilterForDeposits($0.param(0)) }) {
                        tile.resourceAmount = u.int(1); return
                    }
                    let major = Double.random(in: 0..<1) < tile.approximateMajorDepositDistribution(rs)
                    tile.resourceAmount = Tile.depositAmount(resource, on: tile, major: major, setting: setting)
                }
                if let a = amount { c.state.map.update(t) { $0.resourceAmount = a } }
                reassignPopulation(c, t)
                return .ok
            },
            "removeresource": ConsoleAction("tile removeresource") { c, _ in
                let t = try c.selectedTile()
                c.state.map.update(t) { $0.resource = nil }   // `tileResource = null` - the amount stays
                reassignPopulation(c, t)
                return .ok
            },
            "addriver": river("tile addriver <direction>", true),
            "removeriver": river("tile removeriver <direction>", false),
            "setowner": ConsoleAction("tile setowner [civName|cityName]") { c, p in
                // Unciv: the old owning city relinquishes the tile, the new one (a city by name, else a civ's nearest city -
                // one being razed counts 5 tiles further - none for a civ without cities) takes it
                let t = try c.selectedTile()
                let oldOwner = c.state.owningCity(t)
                var newOwner: City? = nil
                if let param = p.first, !param.isEmpty {
                    let allCities = c.state.civs.flatMap { c.state.cities(of: $0.id) }   // civilizations.flatMap { civ -> civ.cities }
                    if let named = allCities.first(where: { param.equals($0.name) }) { newOwner = named }
                    else {
                        guard let civ = c.civByNameOrNull(param) else { throw ConsoleErrorException("\(param) is neither a city nor a civilization") }
                        newOwner = c.state.cities(of: civ.id).min { a, b in
                            a.coord.distance(to: t) + (a.razing ? 5 : 0) < b.coord.distance(to: t) + (b.razing ? 5 : 0)
                        }
                    }
                }
                if let o = oldOwner { c.state.relinquishOwnership(cityId: o.id, t) }
                if let n = newOwner { c.state.takeOwnership(cityId: n.id, t) }
                return .ok
            },
            "find": ConsoleAction("tile find <tileFilter>") { c, p in
                // Unciv: no selected tile needed; the tileList tiles matching the filter (case sensitive, no observing civ);
                // none is a hint, otherwise a one-time notification "tile find [filter]: n matches" with a LocationAction for
                // each match, executed at once
                let filter = p[0]
                let hits = c.state.map.tilesInUncivOrder().filter { c.state.tileMatches($0, filter.originalUnquoted, civId: -1) }.map { $0.coord }
                if hits.isEmpty { return .hint("None found") }
                let item = NotificationItem(index: -1, text: "tile find \(filter.asPlaceholder): \(hits.count) matches", meta: NotificationMeta(category: .General, icons: ["Spy"], actions: hits.map { .location($0) }))
                c.controller.showOneTimeNotification(item, inList: false)
                return .ok
            },
            "spawn-barbarian-encampment": ConsoleAction("tile spawn-barbarian-encampment") { c, _ in
                // Unciv: `gameInfo.barbarians.createNewCamp(selectedTile)` - no check of the tile, a random camp-equivalent
                // improvement, the camp recorded
                c.state.createNewCamp(at: try c.selectedTile())
                return .ok
            },
        ])
    }

    // MARK: game (Unciv ConsoleGameCommands)
    private func gameCommands() -> ConsoleCommandNode {
        ConsoleCommandNode([
            "setdifficulty": ConsoleAction("game setdifficulty <difficulty>") { c, p in
                guard let d = p[0].findOrNull(c.state.rs.difficulties.map { $0.name }) else { throw ConsoleErrorException("Unrecognized difficulty") }
                c.state.settings.difficulty = d
                return .ok
            },
            "setturn": ConsoleAction("game setturn <nonNegativeAmount>") { c, p in
                // Unciv: `gameInfo.turns = params[0].toInt()` (zero-based, no range check), then setTransients - ours counts
                // one ahead of gameInfo.turns outside the barbarian phase (GameContext.uncivTurns)
                let n = try p[0].toInt()
                c.state.turn = n + (c.state.barbarianPhase ? 0 : 1)
                return .ok
            },
            // Unciv: `gameInfo.getSpectator("")` - GameInfo.createTemporarySpectatorCiv: a human Spectator civilization
            // added at the end, its viewable tiles set
            "add-spectator": ConsoleAction("game add-spectator") { c, _ in
                if c.state.civs.contains(where: { $0.isSpectator }) { throw ConsoleErrorException("Spectator already exists") }
                c.state.addSpectator()
                return .ok
            },
            // Unciv: ConfirmPopup("Warning: This needs to save and reload an autosave", "Do it anyway") → doRemoveSpectator
            "remove-spectator": ConsoleAction("game remove-spectator") { c, _ in
                guard let spectator = c.state.civs.first(where: { $0.isSpectator }) else { throw ConsoleErrorException("No Spectator in this game") }
                c.controller.pendingAnnihilation = GameController.IdentifiedAnnihilation(civId: spectator.id, message: "Warning: This needs to save and reload an autosave", confirmText: "Do it anyway", removeSpectator: true)
                return .ok
            },
        ])
    }

    // MARK: diplomacy (Unciv ConsoleDiplomacyCommands)
    private func diplomacyCommands() -> ConsoleCommandNode {
        /// Unciv getDiplomacy: both civs alive; every command but `list` makes them meet first (getDiplomacyManagerOrMeet →
        /// Civilization.makeCivilizationsMeet: first contact, a city-state's gift, the capital revealed)
        func pair(_ c: DevConsole, _ p: [CliInput], noMeet: Bool = false) throws -> (a: Civilization, b: Civilization, ai: Int) {
            if p.count < 2 { throw ConsoleErrorException("command needs two civ names") }
            let a = try c.civByName(p[0]), b = try c.civByName(p[1])
            guard a.isAlive, b.isAlive else { throw ConsoleErrorException("both civs must be alive") }
            guard let ai = c.state.civIndex(a.id) else { throw ConsoleErrorException("Unknown civ: \(p[0])") }
            if !noMeet, a.id != b.id, !c.state.civs[ai].metCivs.contains(b.id) { c.state.makeCivilizationsMeet(a.id, b.id) }
            return (a, b, ai)
        }
        let modifierNames = DiploModifier.allCases.map { $0.rawValue }
        return ConsoleCommandNode([
            "list": ConsoleAction("diplomacy list <civName> <civName>") { c, p in
                // Unciv: "not met" without a DiplomacyManager; else Relation, a city-state's Influence (the FIRST civ's), each
                // diplomatic modifier "<name> = <float>" and each flag "<name>: <n> turns", in their HashMaps' order
                let (a, b, ai) = try pair(c, p, noMeet: true)
                guard c.state.civs[ai].metCivs.contains(b.id) else { return .hint("not met") }
                let level = c.state.relationshipLevel(a.id, b.id)
                let levelNames = ["Unforgivable", "Enemy", "Afraid", "Competitor", "Neutral", "Favorable", "Friend", "Ally"]
                var lines = ["Relation: \(levelNames[level.rawValue])"]
                if a.isCityState { lines.append("Influence: \(Float(c.state.influence(of: b.id, with: a.id)))") }
                let modifiers = c.state.civs[ai].opinions[b.id] ?? [:]
                for k in javaHashMapOrder(Array(modifiers.keys)) { lines.append("\(k) = \(Float(modifiers[k] ?? 0))") }
                let flags = c.state.civs[ai].diploFlags[b.id] ?? [:]
                for k in javaHashMapOrder(Array(flags.keys)) { lines.append("\(k): \(flags[k] ?? 0) turns") }
                return .hint(lines.joined(separator: "\n") + "\n")   // buildString { appendLine(...) }
            },
            "meet": ConsoleAction("diplomacy meet <civName> <civName>") { c, p in _ = try pair(c, p); return .ok },
            "declare-war": ConsoleAction("diplomacy declare-war <civName> <civName>") { c, p in
                let (a, b, _) = try pair(c, p); c.state.declareWar(a.id, on: b.id); return .ok
            },
            "make-peace": ConsoleAction("diplomacy make-peace <civName> <civName>") { c, p in
                let (a, b, _) = try pair(c, p); c.state.makePeace(a.id, b.id, withTreaty: false); return .ok   // Unciv DiplomacyManager.makePeace: no Peace Treaty
            },
            "setflag": ConsoleAction("diplomacy setflag <civName> <civName> <diplomacyFlag> <amount>") { c, p in
                let (a, b, _) = try pair(c, p)
                let flag = try p[2].enumValue("DiplomacyFlags", DevConsole.diplomacyFlags)
                let n = try p[3].toInt()
                c.state.setFlag(a.id, b.id, flag, n); return .ok
            },
            "removeflag": ConsoleAction("diplomacy removeflag <civName> <civName> <diplomacyFlag>") { c, p in
                let (a, b, _) = try pair(c, p)
                let flag = try p[2].enumValue("DiplomacyFlags", DevConsole.diplomacyFlags)
                c.state.removeFlag(a.id, b.id, flag); return .ok
            },
            "addmodifier": ConsoleAction("diplomacy addmodifier <civName> <civName> <diplomaticModifier> <amount>") { c, p in
                let (a, b, _) = try pair(c, p)
                let name = try p[2].enumValue("DiplomaticModifiers", modifierNames)
                let amount = try p[3].toFloat()
                c.state.addModifier(a.id, b.id, DiploModifier(rawValue: name)!, Double(amount)); return .ok
            },
            "removemodifier": ConsoleAction("diplomacy removemodifier <civName> <civName> <diplomaticModifier>") { c, p in
                let (_, b, ai) = try pair(c, p)
                let name = try p[2].enumValue("DiplomaticModifiers", modifierNames)
                c.state.civs[ai].opinions[b.id]?[name] = nil; return .ok   // DiplomacyManager.removeModifier
            },
            "setinfluence": ConsoleAction("diplomacy setinfluence <civName> <civName> <amount>") { c, p in
                // Unciv: the first civ the city-state, the second a major; `params[2].toFloat()`; DiplomacyManager.setInfluence
                // (clamped at -60, the ally updated at once)
                let (a, b, _) = try pair(c, p)
                guard a.isCityState && b.isMajor else { throw ConsoleErrorException("first civ must be the city-state, second a major civ") }
                let amount = try p[2].toFloat()
                c.state.setInfluence(cityState: a.id, major: b.id, Double(amount)); return .ok
            },
            "denounce": ConsoleAction("diplomacy denounce <civName> <civName>") { c, p in
                let (a, b, _) = try pair(c, p); c.state.denounce(a.id, b.id); return .ok
            },
        ])
    }
}
// MARK: - Small helpers the console needs (Unciv City.matchesFilter / GameInfo.addCivilization)
extension GameState {
    /// Unciv `Civilization(nation)` as the console's `civ add` makes it: an AI civ with no techs, cities or units.
    func newCivilization(nation: String) -> Civilization {
        var c = Civilization(id: newId(), nation: nation, isPlayer: false)
        if let def = rs.nations[nation] { c.isCityState = def.isCityState; c.cityStateType = def.cityStateType }
        return c
    }

    /// Unciv CityStateFunctions.initCityState(ruleset, startingEra, usedMajorCivs, rng): the personality (the nation's
    /// own, else a draw), a Mercantile city-state's unique luxury, a Militaristic one's unique unit - each from `rng`.
    func initCityState(_ civ: inout Civilization, usedMajorCivs: Set<String>, rng: inout SeededRandom) -> Bool {
        guard let nation = rs.nations[civ.nation], let typeName = nation.cityStateType, let type = rs.cityStateTypes[typeName] else { return false }
        let bonusUniques = type.friendBonusUniques + type.allyBonusUniques
        let allMercantileResources = rs.resourcesInOrder.filter { $0.uniques.hasUnique("Can only be created by Mercantile City-States") }.map { $0.name }
        // CityStatePersonality.safeValueOf(nation.personality) ?: CityStatePersonality.entries.random(rng)
        let personalities = ["Friendly", "Neutral", "Hostile", "Irrational"]
        if let own = nation.personality, personalities.contains(own) { civ.cityStatePersonality = own }
        else { civ.cityStatePersonality = personalities[Int(rng.nextInt(until: Int32(personalities.count)))] }
        if bonusUniques.contains("Provides a unique luxury") {   // UniqueType.CityStateUniqueLuxury
            civ.cityStateResource = allMercantileResources.isEmpty ? nil : allMercantileResources[Int(rng.nextInt(until: Int32(allMercantileResources.count)))]
        }
        if bonusUniques.contains(where: { GameState.isCityStateMilitaryUnitsUnique($0) }) {   // UniqueType.CityStateMilitaryUnits / CityStateMilitaryUnitsOld (5.0.5)
            let startEraIndex = rs.eraIndex(settings.startingEra)
            let possibleUnits = rs.unitOrder.compactMap { rs.units[$0] }.filter { u in
                // unit.availableInEra(ruleset, startingEra): no tech, or a tech of the starting era or before
                guard let tech = u.requiredTech, let era = rs.techs[tech]?.era, rs.eraIndex(era) > startEraIndex else { return false }
                guard let owner = u.uniqueTo, let uniqueNation = rs.nations[owner], uniqueNation.isMajor else { return false }
                if usedMajorCivs.contains(owner) { return false }
                return u.isLand && (u.strength > 0 || u.rangedStrength > 0)
            }
            if !possibleUnits.isEmpty { civ.cityStateUniqueUnit = possibleUnits[Int(rng.nextInt(until: Int32(possibleUnits.count)))].name }
        }
        return true
    }

    /// Unciv PolicyManager.removePolicy(policy, branchCompletion, assumeWasFree): the policy goes (a policy paid for gives
    /// its slot back unless assumed free), a branch marked complete reverts to incomplete, then updateCivResources and
    /// every city's stats and citizens.
    func removePolicy(civId: Int, _ policy: String, branchCompletion: Bool = false, assumeWasFree: Bool = false) {
        guard let ci = civIndex(civId), civs[ci].policies.contains(policy) else { return }
        civs[ci].policies.remove(policy)
        civs[ci].openBranches.remove(policy)   // a branch is adopted as a policy there; ours also lists it as open
        if !assumeWasFree && civs[ci].numberOfAdoptedPolicies > 0 { civs[ci].numberOfAdoptedPolicies -= 1 }
        if !branchCompletion {
            // `policy.branch`: a branch is its own branch
            let branchName = rs.policyBranches.contains(where: { $0.name == policy }) ? policy : rs.policyBranchOf[policy]
            if let bn = branchName, let branch = rs.policyBranches.first(where: { $0.name == bn }), let last = branch.policies.last,
               branch.policies.filter({ civs[ci].policies.contains($0.name) }).count == branch.policies.count - 1 {
                removePolicy(civId: civId, last.name, branchCompletion: true)
            }
        }
        updateCivResources(civId)
        for c in cities(of: civId) { updateCityStats(c.id, reason: "PolicyManager.removePolicy"); reassignPopulationDeferred(cityIndex(c.id) ?? 0) }
        invalidateHappiness(civId)
    }

    /// Unciv ConsoleCivCommands `civ remove` → annihilate(): the units leave (removeUnit + removeFromTile, not destroy),
    /// every tile of every city is let go (Tile.setOwningCity(null)) and the centre loses its improvement, roads the
    /// civ owned elsewhere forget it, the civ leaves the game, and every other civ drops its diplomacy with it -
    /// a city-state its quests for it - and recalls the spies it had in its cities.
    func annihilateCiv(_ civId: Int) {
        for u in units(of: civId) { removeUnit(u.id) }
        let deadCities = cities(of: civId)
        for city in deadCities {
            for t in city.tiles {
                map.update(t) { tile in
                    if (tile.roads || tile.railroad) && tile.ownerCivId != nil { tile.roadOwner = nil }   // "Razing City! Remove owner"
                    tile.ownerCivId = nil; tile.workingCityId = nil; tile.cityId = nil
                }
            }
            removeImprovement(at: city.coord)   // city.getCenterTile().removeImprovement()
        }
        for i in map.tiles.indices where map.tiles[i].roadOwner == civId { map.tiles[i].roadOwner = nil }   // tile.removeRoadOwner()
        neutralRoads[civId] = nil
        let deadCityIds = Set(deadCities.map { $0.id })
        for id in deadCityIds { unregisterCity(id) }
        cities.removeAll { deadCityIds.contains($0.id) }
        civs.removeAll { $0.id == civId }
        for j in civs.indices {
            // otherCiv.diplomacy.remove(civ.civID)
            civs[j].atWarWith.remove(civId); civs[j].metCivs.remove(civId); civs[j].metOrder.removeAll { $0 == civId }
            civs[j].lastPeaceTurn[civId] = nil; civs[j].influence[civId] = nil; civs[j].warStartTurn[civId] = nil
            civs[j].openBorders.remove(civId); civs[j].hasOpenBordersWith.remove(civId)
            civs[j].opinions[civId] = nil; civs[j].friendships[civId] = nil; civs[j].denouncements[civId] = nil
            civs[j].defensivePacts.remove(civId); civs[j].embassiesWith.remove(civId)
            civs[j].protectedCityStates.remove(civId); civs[j].protectionPledgedTurn[civId] = nil
            civs[j].peaceTreatyUntil[civId] = nil; civs[j].peaceTreatySharedOffer.remove(civId); civs[j].peaceTreatyStartDuration[civId] = nil; civs[j].diploFlags[civId] = nil
            civs[j].smoothedOpinion[civId] = nil; civs[j].cachedSmoothedOpinion[civId] = nil; civs[j].totalOfScienceDuringRA[civId] = nil
            // questManager.removeQuestsFor(civ): its assigned quests and its individual quest countdown
            if civs[j].isCityState {
                civs[j].quests.removeAll { $0.assigneeId == civId }
                civs[j].individualQuestCountdown[civId] = nil
            }
            // espionageManager.recallAllSpiesFrom(civ)
            for si in civs[j].spies.indices where civs[j].spies[si].cityId.map({ deadCityIds.contains($0) }) ?? false { spyMoveToHideout(j, si) }
        }
        invalidateHappiness()
    }
}

extension GameState {
    /// Unciv GameInfo.createTemporarySpectatorCiv(""): a human Spectator civilization (no techs, no units), added at the
    /// end of the civilizations, its viewable tiles set (cache.updateViewableTiles).
    func addSpectator() {
        let spectator = Civilization(id: newId(), nation: "Spectator", isPlayer: true)
        civs.append(spectator)
        updateExploration(for: spectator.id)
    }
    /// Unciv ConsoleGameCommands.doRemoveSpectator before its save and reload: a Spectator whose turn it is leaves
    /// currentPlayer empty (the load then takes the first human), the civ leaves the game and every civ's diplomacy
    /// with it goes ("dunno why a spectator makes it into everybody's diplomacy maps").
    func removeSpectator(_ civId: Int) {
        let currentId = currentHumanId
        civs.removeAll { $0.id == civId }
        for j in civs.indices {
            civs[j].atWarWith.remove(civId); civs[j].metCivs.remove(civId); civs[j].metOrder.removeAll { $0 == civId }
            civs[j].opinions[civId] = nil; civs[j].diploFlags[civId] = nil; civs[j].influence[civId] = nil
        }
        // GameInfo.setTransients with currentPlayer "": `civilizations.first { it.isHuman() }` (a single-player game)
        currentHumanIndex = currentId == civId ? 0 : (humans.firstIndex { $0.id == currentId } ?? 0)
    }
}

/// Unciv UniqueType.entries (4.22.1, read off the jar; the four types of Unciv 5.0.1 - fcbde4152, 8a7c16ee8 - and 5.0.4's
/// "Cannot upgrade" - ad2ba56ff - added by hand in their place; 5.0.5's unit gift of a city-state - 2831b215d - likewise): each type's placeholder text, and for the (unit) triggerable
/// ones the flags and the text - what `activatetrigger` looks a unique up in and offers as templates.
enum ConsoleUniqueTypes {
    struct Entry {
        let placeholder: String
        let text: String
        /// UniqueType.canAcceptUniqueTarget(Triggerable / UnitTriggerable)
        let acceptsTriggerable: Bool, acceptsUnitTriggerable: Bool
        /// Triggerable / UnitTriggerable among its targetTypes (ConsoleParameterType.getTriggeredUniques)
        let inTriggerable: Bool, inUnitTriggerable: Bool
    }
    static let all: [Entry] = table.split(separator: "\n").map { line in
        let f = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
        let flags = Array(f[0]).map { $0 == "1" }
        if flags.count < 4 { return Entry(placeholder: f[1], text: f[1], acceptsTriggerable: false, acceptsUnitTriggerable: false, inTriggerable: false, inUnitTriggerable: false) }
        return Entry(placeholder: f[1], text: f[2], acceptsTriggerable: flags[0], acceptsUnitTriggerable: flags[1], inTriggerable: flags[2], inUnitTriggerable: flags[3])
    }
    /// flags (canAccept Triggerable, canAccept UnitTriggerable, in Triggerable, in UnitTriggerable; "0" for none), placeholder text, text
    private static let table = #"""
0	[]
0	[] []
0	[] from every specialist []
0	[] per [] population []
0	[] per [] social policies adopted
0	[] per every [] []
0	[] in cities on [] tiles
0	[] from all [] buildings
0	[] from [] tiles []
0	[] from [] tiles without [] []
0	[] from every []
0	[] from each Trade Route
0	[] for each global city following this religion
0	[] from every [] global followers []
0	[]% []
0	[]% [] []
0	[]% [] from every []
0	[]% of [] from every [] in the city added to []
0	[]% Yield from every []
0	[]% [] from every follower, up to []%
0	[]% [] from City-States
0	[]% [] from Trade Routes
0	Nullifies [] []
0	Nullifies Growth []
0	[]% Production when constructing [] buildings []
0	[]% Production when constructing [] units []
0	[]% Production when constructing [] wonders []
0	[]% Production towards any buildings that already exist in the Capital
0	[]% Yield from pillaging tiles
0	[]% Health from pillaging tiles
0	Provides [] units every ≈[] turns
0	Provides a unique luxury
0	Military Units gifted from City-States start with [] XP
0	Militaristic City-States grant units [] times as fast when you are at war with a common nation
0	Gifts of Gold to City-States generate []% more Influence
0	Can spend Gold to annex or puppet a City-State that has been your Ally for [] turns
0	City-State territory always counts as friendly territory
0	Allied City-States will occasionally gift Great People
0	[]% City-State Influence degradation
0	Resting point for Influence with City-States is increased by []
0	Allied City-States provide [] equal to []% of what they produce for themselves
0	[]% resources gifted by City-States
0	[]% Happiness from luxury resources gifted by City-States
0	City-State Influence recovers at twice the normal rate
0	Gain [] Influence per turn with City-States you could demand tribute from
0	Units are []% more effective at intimidating City-States
0	[]% growth []
0	[]% Food is carried over after population increases []
0	[]% Food consumption by [] []
0	[]% Food consumption by specialists []
0	[]% unhappiness from the number of cities
0	[]% Unhappiness from [] []
0	[] Happiness from each type of luxury resource
0	Retain []% of the happiness from a luxury after the last copy has been traded away
0	[]% of excess happiness converted to []
0	Cannot build [] units
0	Enables construction of Spaceship parts
0	May buy [] units for [] [] [] at an increasing price ([])
0	May buy [] buildings for [] [] [] at an increasing price ([])
0	May buy [] units for [] [] []
0	May buy [] buildings for [] [] []
0	May buy [] units with [] []
0	May buy [] buildings with [] []
0	May buy [] units with [] for [] times their normal Production cost
0	May buy [] buildings with [] for [] times their normal Production cost
0	[] cost of purchasing items in cities []%
0	[] cost of purchasing [] buildings []%
0	[] cost of purchasing [] units []%
0	Enables conversion of city production to []
0	Production to [] conversion in cities changed by []%
0	Improves movement speed on roads
0	Roads connect tiles across rivers
0	[]% maintenance on road & railroads
0	No Maintenance costs for improvements in [] tiles
0	[]% construction time for [] improvements
0	Can build [] improvements at a []% rate
1110	Gain a free [] []	Gain a free [buildingName] [inCityFilter]
0	[]% maintenance cost for [] buildings []
1110	Remove [] []	Remove [buildingFilter] [inCityFilter]
1110	Sell [] buildings []	Sell [buildingFilter] buildings [inCityFilter]
0	[]% Culture cost of natural border growth []
0	[]% Gold cost of acquiring tiles []
0	Each city founded increases culture cost of policies []% less than normal
0	[]% Culture cost of adopting new Policies
0	Each city founded increases Science cost of Technologies []% less than normal
0	[]% Science cost of researching new Technologies
0	[] for every known Natural Wonder
0	[] for discovering a Natural Wonder (bonus enhanced to [] if first to discover it)
0	[]% Great Person generation []
0	[]% Gold from Great Merchant trade missions
0	Great General provides double combat bonus
0	Receive a free Great Person at the end of every [] (every 394 years), after researching []. Each bonus person can only be chosen once.
0	Once The Long Count activates, the year on the world screen displays as the traditional Mayan Long Count.
0	[] Unit Supply
0	[] Unit Supply per [] population []
0	[] Unit Supply per city
0	[] units cost no maintenance
0	Units in cities cost no Maintenance
0	Enables embarkation for land units
0	Enables [] units to enter ocean tiles
0	Land units may cross [] tiles after the first [] is earned
0	Enemy [] units must spend [] extra movement points when inside your territory
0	New [] units start with [] XP []
0	All newly-trained [] units [] receive the [] promotion
0	[] Units adjacent to this city heal [] HP per turn when healing
0	[]% XP required for promotions
0	[]% City Strength from defensive buildings
0	[]% Strength for cities
0	Consumes [] []
0	Provides [] []
0	Costs [] []
0	[]% [] resource production
0	Enables establishment of embassies
0	Requires establishing embassies to conduct advanced diplomacy
0	Enables Open Borders agreements
0	Enables Research agreements
0	Science gained from research agreements []%
0	Enables Defensive Pacts
0	When declaring friendship, both parties gain a []% boost to great person generation
0	Influence of all other civilizations with all city-states degrades []% faster
0	Gain [] Influence with a [] gift to a City-State
0	Resting point for Influence with City-States following this religion []
0	Notified of new Barbarian encampments
0	Receive []% Gold from Barbarian encampments and pillaging Cities
0	When conquering an encampment, earn [] Gold and recruit a Barbarian unit
0	When defeating a [] unit, earn [] Gold and recruit it
0	Starting in this era disables religion
0	May choose [] additional [] beliefs when [] a religion
0	May choose [] additional belief(s) of any type when [] a religion
0	[] when a city adopts this religion for the first time
0	[]% Natural religion spread []
0	Religion naturally spreads to cities [] tiles away
0	May not generate great prophet equivalents naturally
0	[]% Faith cost of generating Great Prophet equivalents
0	[]% spy effectiveness []
0	[]% enemy spy effectiveness []
0	[]% counterintelligence effectiveness []
0	[]% enemy counterintelligence effectiveness []
0	New spies start with [] level(s)
0	Spies in [] cities act as though they have [] levels for []
0	Starting tech
0	Starts with []
0	Starts with [] adopted
0	Start bias []
0	Triggers victory
0	Triggers a Cultural Victory upon completion
0	May buy items in puppet cities
0	May not annex cities
0	"Borrows" city names from other civilizations in the game
0	Cities are razed [] times as fast
0	Receive a tech boost when scientific buildings/wonders are built in capital
0	Can be continually researched
0	[]% Golden Age length
0	Population loss from nuclear attacks []% []
0	Damage to garrison from nuclear attacks []% []
0	Rebel units may spawn
0	Unbuildable
0	Cannot be purchased
0	Can be purchased with [] []
0	Can be purchased for [] [] []
0	Limited to [] per Civilization
0	Only available
0	Unavailable
0	Cannot build [] buildings
0	Excess Food converted to Production when under construction
0	Requires at least [] population
0	Triggers a global alert upon build start
0	Triggers a global alert upon completion
0	Cost increases by [] per owned city
0	Cost increases by [] when built
0	[]% production cost
0	Can only be built
0	Must have an owned [] within [] tiles
0	Enables nuclear weapon
0	Must be on []
0	Must not be on []
0	Must be next to []
0	Must not be next to []
0	Unsellable
0	Obsolete with []
0	Indicates the capital city
0	Moves to new capital when capital changes
0	Provides 1 extra copy of each improved luxury resource near this City
0	Destroyed when the city is captured
0	Never destroyed when the city is captured
0	[]% Gold given to enemy if city is captured
0	Removes extra unhappiness from annexed cities
0	Connects trade routes over water
0	Automatically built in all cities where it is buildable
0	Creates a [] improvement on a specific tile
0	Founds a new city
0	Founds a new puppet city
0	Can instantly construct a [] improvement
0	May create improvements on water resources
0	Can build [] improvements on tiles
0	Can Spread Religion
0	Can remove other religions from cities
0	May found a religion
0	May enhance a religion
0	Can be added to [] in the Capital
0	Prevents spreading of religion to the city it is next to
0	Removes other religions when spreading religion
0	May Paradrop to [] tiles up to [] tiles away
0	Can perform Air Sweep
0	Can speed up construction of a building
0	Can speed up the construction of a wonder
0	Can hurry technology research
0	Can generate a large amount of culture
0	Can undertake a trade mission with City-State, giving a large sum of gold and [] Influence
0	Can transform to []
0	Automation is a primary action
0	[]% Strength
0	[] Strength
0	[]% Strength decreasing with distance from the capital
0	[]% to Flank Attack bonuses
0	[]% Strength for enemy [] units in adjacent [] tiles
0	[]% Strength bonus for [] units within [] tiles
0	[] additional attacks per turn
0	[] Movement
0	[] Sight
0	[] Range
0	[] Air Interception Range
0	[] HP when healing
0	Before engaging in combat performs an extra ranged attack with []% of melee combat strength
0	[]% Spread Religion Strength
0	When spreading religion to a city, gain [] times the amount of followers of other religions as []
0	Can only attack [] units
0	Can only attack [] tiles
0	Cannot attack
0	Must set up to ranged attack
0	Self-destructs when attacking
0	Eliminates combat penalty for attacking across a coast
0	May attack when embarked
0	Eliminates combat penalty for attacking over a river
0	Blast radius []
0	Ranged attacks may be performed over obstacles
0	Nuclear weapon of Strength []
0	No defensive terrain bonus
0	No defensive terrain penalty
0	No damage penalty for wounded units
0	Uncapturable
0	Withdraws before melee combat
0	Unable to capture cities
0	Unable to pillage tiles
0	Destroys [] cities instead of capturing
0	No movement cost to pillage
0	Can move after attacking
0	Transfer Movement to []
0	Can move immediately once bought
0	May heal outside of friendly territory
0	All healing effects doubled
0	Heals [] damage if it kills a unit
0	Can only heal by pillaging
0	Unit will heal every turn, even if it performs an action
0	All adjacent units heal [] HP when healing
0	No Sight
0	Can see over obstacles
0	Can carry [] [] units
0	Can carry [] extra [] units
0	Cannot be carried by [] units
0	[]% chance to intercept air attacks
0	Damage taken from interception reduced by []%
0	[]% Damage when intercepting
0	[] extra interceptions may be made per turn
0	Cannot be intercepted
0	Cannot intercept [] units
0	[]% Strength when performing Air Sweep
0	[]% maintenance costs
0	[]% Gold cost of upgrading
0	Earn []% of the damage done to [] units as []
0	Upon capturing a city, receive [] times its [] production as [] immediately
0	Earn []% of killed [] unit's [] as []
0	Earn []% of [] unit's [] as [] when killed within 4 tiles of a city following this religion
0	May capture killed [] units
0	[] XP gained from combat
0	[]% XP gained from combat
0	Can be earned through combat
0	[] is earned []% faster
0	Invisible to others
0	Invisible to non-adjacent units
0	Can see invisible [] units
0	May upgrade to [] through ruins-like effects
0	Can upgrade to []
0	Cannot upgrade
0	Destroys tile improvements when attacking
0	Cannot move
0	Double movement in []
0	All tiles cost 1 movement
0	May travel on Water tiles without embarking
0	Can pass through impassable tiles
0	Ignores terrain cost
0	Ignores Zone of Control
0	Rough terrain penalty
0	Can enter ice tiles
0	Cannot embark
0	Cannot enter ocean tiles
0	May enter foreign tiles without open borders
0	May enter foreign tiles without open borders, but loses [] religious strength each turn it ends there
0	[] Movement point cost to disembark
0	[] Movement point cost to embark
0	All units move through Forest and Jungle Tiles in friendly territory as if they have roads. These tiles can be used to establish City Connections upon researching the Wheel.
0	Units ignore terrain costs when moving into any tile with Hills
0	Never appears as a Barbarian unit
0	Religious Unit
0	Spaceship part
0	Takes your religion over the one in their birth city
0	Cannot be hurried
0	Great Person - []
0	Is part of Great Person group []
0	by consuming this unit
0	for [] movement
0	for all movement
0	requires [] movement
0	costs [] stats
0	costs [] []
0	removing the [] promotion/status
0	once
0	[] times
0	[] additional time(s)
0	after which this unit is consumed
0	Must be adjacent to [] [] tiles
0	Must be adjacent to [] to [] [] tiles
0	Must not be on [] largest landmasses
0	Must be on [] largest landmasses
0	Occurs on latitudes from [] to [] percent of distance equator to pole
0	Occurs in groups of [] to [] tiles
0	Neighboring tiles will convert to []
0	Grants [] to the first civilization to discover it
0	Units ending their turn on this terrain take [] damage
0	Grants [] ([]) to adjacent [] units for the rest of the game
0	[] Strength for cities built on this terrain
0	Provides a one-time bonus of [] to the closest city when cut down
0	Vegetation
0	Tile provides yield without assigned population
0	Nullifies all other stats this tile provides
0	Only [] improvements may be built on this tile
0	Blocks line-of-sight from tiles at same elevation
0	Has an elevation of [] for visibility calculations
0	Always Fertility [] for Map Generation
0	[] to Fertility for Map Generation
0	A Region is formed with at least []% [] tiles, with priority []
0	A Region is formed with at least []% [] tiles and [] tiles, with priority []
0	A Region can not contain more [] tiles than [] tiles
0	Base Terrain on this tile is not counted for Region determination
0	Starts in regions of this type receive an extra []
0	Never receives any resources
0	Becomes [] when adjacent to []
0	Considered [] when determining start locations
0	Doesn't generate naturally
0	Occurs at temperature between [] and [] and humidity between [] and []
0	Occurs in chains at high elevations
0	Occurs in groups around high elevations
0	Every [] tiles with this terrain will receive a major deposit of a strategic resource.
0	Rare feature
0	[]% Chance to be destroyed by nukes
0	Fresh water
0	Rough terrain
0	Coastal Water
0	Excluded from map editor
0	Deposits in [] tiles always provide [] resources
0	Can only be created by Mercantile City-States
0	Stockpiled
0	City-level resource
0	Cannot be traded
0	Not shown on world screen
0	Generated with weight []
0	Minor deposits generated with weight []
0	Generated near City States with weight []
0	Special placement during map generation
0	Generated on every [] tiles
0	Guaranteed with Strategic Balance resource option
0	AI will sell at [] Gold
0	AI will buy at [] Gold
0	Can also be built on tiles adjacent to fresh water
0	[] from [] tiles
0	[] for each adjacent []
0	Ensures a minimum tile yield of []
0	Can be built outside your borders
0	Can be built just outside your borders
0	Can only be built on [] tiles
0	Cannot be built on [] tiles
0	Can only be built to improve a resource
0	Does not need removal of []
0	Removes removable features when built
0	Gives a defensive bonus of []%
0	Costs [] [] per turn when in your territory
0	Costs [] [] per turn
0	Adjacent enemy units ending their turn take [] damage
0	Great Improvement
0	Provides a random bonus when entered
0	Marks a barbarian camp
0	Unpillagable
0	Pillaging this improvement yields approximately []
0	Pillaging this improvement yields []
0	Destroyed when pillaged
0	Irremovable
0	Will not be replaced by automated units
0	Improves [] resource in this tile
0	Will not build []
0	[]% weight to [] for AI decisions
0	every [] turns
0	before turn number []
0	after turn number []
0	on [] game speed
0	on [] difficulty
0	on [] difficulty or higher
0	on [] difficulty or lower
0	when [] Victory is enabled
0	when [] Victory is disabled
0	when religion is enabled
0	when religion is disabled
0	when espionage is enabled
0	when espionage is disabled
0	when nuclear weapons are enabled
0	when nuclear weapons are disabled
0	with []% chance
0	if tutorials are enabled
0	if tutorial [] is completed
0	for [] Civilizations
0	when at war
0	when not at war
0	during a Golden Age
0	when not in a Golden Age
0	during We Love The King Day
0	while the empire is happy
0	during the []
0	before the []
0	starting from the []
0	if starting in the []
0	if no other Civilization has researched this
0	after discovering []
0	before discovering []
0	while researching []
0	if no other Civilization has adopted this
0	if no Civilization has adopted []
0	after adopting []
0	before adopting []
0	before founding a Pantheon
0	after founding a Pantheon
0	before founding a religion
0	after founding a religion
0	before enhancing a religion
0	after enhancing a religion
0	after generating a Great Prophet
0	if [] is constructed
0	if [] is not constructed
0	if [] is constructed in all [] cities
0	if [] is constructed in at least [] of [] cities
0	if [] is constructed by anybody
0	if [] is not constructed by anybody
0	with []
0	without []
0	when above [] []
0	when below [] []
0	when between [] and [] []
0	in this city
0	in [] cities
0	in cities connected to the capital
0	in cities with a [] religion
0	in cities not following a [] religion
0	in cities with a major religion
0	in cities with an enhanced religion
0	in cities following our religion
0	in cities with a []
0	in cities without a []
0	in cities with at least [] []
0	in cities with [] []
0	in cities with between [] and [] []
0	in cities with less than [] []
0	with a garrison
0	for [] units
0	when []
0	for units with []
0	for units without []
0	vs cities
0	vs [] units
0	vs []
0	when fighting units from a Civilization with more Cities than you
0	when attacking
0	when defending
0	when fighting in [] tiles
0	on foreign continents
0	when adjacent to a [] unit
0	when above [] HP
0	when below [] HP
0	when below [] movement
0	when above [] movement
0	if it hasn't used other actions yet
0	when stacked with a [] unit
0	when not stacked with a [] unit
0	with [] to [] neighboring [] tiles
0	in [] tiles
0	in tiles without []
0	within [] tiles of a []
0	in tiles adjacent to [] tiles
0	in tiles not adjacent to [] tiles
0	on water maps
0	in [] Regions
0	in all except [] Regions
0	when number of [] is equal to []
0	when number of [] is different than []
0	when number of [] is more than []
0	when number of [] is less than []
0	when number of [] is between [] and []
0	when carried by [] units
1110	Free [] appears	Free [unit] appears
1110	[] free [] units appear	[positiveAmount] free [unit] units appear
1110	A [] rebels	A [unit] rebels
1110	[] []s rebel	[positiveAmount] [unit]s rebel
0	Free [] found in the ruins
1110	Free Social Policy	Free Social Policy
1110	[] Free Social Policies	[positiveAmount] Free Social Policies
1110	Empire enters golden age	Empire enters golden age
1110	Empire enters a []-turn Golden Age	Empire enters a [positiveAmount]-turn Golden Age
1110	Free Great Person	Free Great Person
1110	[] population []	[amount] population [inCityFilter]
1110	[] population in a random city	[amount] population in a random city
1110	Discover []	Discover [tech]
1110	Adopt []	Adopt [policy/belief]
1110	Remove []	Remove [policyFilter]
1110	Remove [] and refund []% of its cost	Remove [policyFilter] and refund [amount]% of its cost
1110	Free Technology	Free Technology
1110	[] Free Technologies	[positiveAmount] Free Technologies
1110	[] free random researchable Tech(s) from the []	[positiveAmount] free random researchable Tech(s) from the [eraFilter]
1110	Reveals the entire map	Reveals the entire map
1110	Gain a free [] belief	Gain a free [beliefType] belief
1110	Triggers voting for the Diplomatic Victory	Triggers voting for the Diplomatic Victory
1110	Instantly consumes [] []	Instantly consumes [positiveAmount] [stockpiledResource]
1110	Instantly provides [] []	Instantly provides [positiveAmount] [stockpiledResource]
1110	Set [] to []	Set [stockpile] to [countable]
1110	Instantly gain [] []	Instantly gain [amount] [stockpile]
1110	Gain [] []	Gain [amount] [civWideStat]
1110	Gain []-[] []	Gain [amount]-[amount] [civWideStat]
1110	Gain enough Faith for a Pantheon	Gain enough Faith for a Pantheon
1110	Gain enough Faith for []% of a Great Prophet	Gain enough Faith for [positiveAmount]% of a Great Prophet
1110	Research []% of []	Research [relativeAmount]% of [tech]
1110	Gain control over [] tiles in a []-tile radius	Gain control over [tileFilter] tiles in a [nonNegativeAmount]-tile radius
1110	Gain control over [] tiles []	Gain control over [positiveAmount] tiles [inCityFilter]
1110	Reveal up to [] [] within a [] tile radius	Reveal up to [positiveAmount/'all'] [tileFilter] within a [positiveAmount] tile radius
0	From a randomly chosen tile [] tiles away from the ruins, reveal tiles up to [] tiles away with []% chance
1110	Triggers the following global alert: []	Triggers the following global alert: [comment]
0	Every major Civilization gains a spy once a civilization enters this era
1110	Promotes all spies [] time(s)	Promotes all spies [positiveAmount] time(s)
1110	Gain an extra spy	Gain an extra spy
0	Doing so will consume this opportunity to choose a Promotion
0	This Promotion is free
1110	Turn this tile into a [] tile	Turn this tile into a [terrainName] tile
1110	Add [] to this tile	Add [resource] to this tile
1110	Remove [] resources from this tile	Remove [resourceFilter] resources from this tile
1110	Remove [] improvements from this tile	Remove [improvementFilter] improvements from this tile
1110	[] units gain the [] promotion	[mapUnitFilter] units gain the [promotion] promotion
1110	Provides the cheapest [] building in your first [] cities for free	Provides the cheapest [stat] building in your first [positiveAmount] cities for free
1110	Provides a [] in your first [] cities for free	Provides a [buildingName] in your first [positiveAmount] cities for free
1110	Triggers a [] event	Triggers a [event] event
1110	Mark tutorial [] complete	Mark tutorial [comment] complete
1110	Play [] sound	Play [comment] sound
1110	Get the leader title of []	Get the leader title of [leaderTitle]
1110	Choose a music track for [], [], []	Choose a music track for [param], [param], [param]
0101	[] heals [] HP	[unitTriggerTarget] heals [positiveAmount] HP
0101	[] takes [] damage	[unitTriggerTarget] takes [positiveAmount] damage
0101	[] gains [] XP	[unitTriggerTarget] gains [amount] XP
0101	[] upgrades for free	[unitTriggerTarget] upgrades for free
0101	[] upgrades for free including special upgrades	[unitTriggerTarget] upgrades for free including special upgrades
0101	[] gains the [] promotion	[unitTriggerTarget] gains the [promotion] promotion
0101	[] loses the [] promotion	[unitTriggerTarget] loses the [promotion] promotion
0101	[] gains [] movement	[unitTriggerTarget] gains [positiveAmount] movement
0101	[] loses [] movement	[unitTriggerTarget] loses [positiveAmount] movement
0101	[] gains the [] status for [] turn(s)	[unitTriggerTarget] gains the [promotion] status for [positiveAmount] turn(s)
0101	[] loses the [] status	[unitTriggerTarget] loses the [promotion] status
0101	[] is destroyed	[unitTriggerTarget] is destroyed
0101	[] gets a name from the [] group	[unitTriggerTarget] gets a name from the [unitNameGroup] group
0	upon discovering [] technology
0	upon entering the []
0	upon entering a new era
0	upon adopting []
0	upon declaring war on [] Civilizations
0	upon being declared war on by [] Civilizations
0	upon entering a war with [] Civilizations
0	upon signing a peace treaty with [] Civilizations
0	upon declaring friendship
0	upon declaring a defensive pact
0	upon entering a Golden Age
0	upon ending a Golden Age
0	upon conquering a city
0	upon losing a city
0	upon founding a city
0	upon building a [] improvement
0	upon discovering a Natural Wonder
0	upon constructing []
0	upon constructing [] []
0	upon gaining a [] unit
0	upon losing a [] unit
0	upon turn end
0	upon turn start
0	upon founding a Pantheon
0	upon founding a Religion
0	upon enhancing a Religion
0	upon entering combat
0	upon damaging a [] unit
0	upon defeating a [] unit
0	upon expending a [] unit
0	upon being defeated
0	upon being promoted
0	upon gaining the [] promotion
0	upon losing the [] promotion
0	upon gaining the [] status
0	upon losing the [] status
0	upon losing at least [] HP in a single attack
0	upon ending a turn in a [] tile
0	upon discovering a [] tile
0	upon entering a [] tile
0	for [] turns
0	[]% weight to this choice for AI decisions
0	with [] priority
0	Will not be displayed in Civilopedia
0	Shown while unbuilable
0	hidden from users
0	Will not be chosen for new games
0	for every []
0	for every adjacent []
0	for every [] []
0	(modified by game speed)
0	(modified by game progress up to []%)
0	Comment []
0	Civilopedia link []
0	Diplomatic relationships cannot change
0	Can convert gold to science with sliders
0	Allow City States to spawn with additional units
0	Can trade civilization introductions for [] Gold
0	Disable religion
0	Can only start games from the starting era
0	Allow raze capital
0	Allow raze holy city
0	City-states search for first city location
1110	Suppress warning []	Suppress warning [validationWarning]
0	Mod is incompatible with []
0	Mod requires []
0	Should only be used as permanent audiovisual mod
0	Can be used as permanent audiovisual mod
0	Cannot be used as permanent audiovisual mod
0	Mod preselects map []
0	if [] is enabled
0	if [] is not enabled
"""#
}
