// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import UIKit

/// Unciv RulesetValidator / RulesetErrorList: checks a mod (merged onto the base ruleset) for dangling references,
/// empty names, unknown uniques and missing files, with Unciv's severities.
enum RulesetErrorSeverity: Int, Comparable {
    case OK = 0, WarningOptionsOnly, Warning, ErrorOptionsOnly, Error
    static func < (a: RulesetErrorSeverity, b: RulesetErrorSeverity) -> Bool { a.rawValue < b.rawValue }
}
struct RulesetError: Identifiable { let id = UUID(); let text: String; let severity: RulesetErrorSeverity }

struct RulesetValidator {
    let ruleset: Ruleset
    let modName: String
    /// Unciv UniqueValidator's `RulesetSpecific in severityToReport`: true for a base ruleset or a mod checked with a base,
    /// false for an extension mod checked on its own ("-none-": getNonBaseRulesetErrorList's extensionModParameterSeverities)
    /// - a deprecated unique is reported as deprecated only with it (UniqueValidator.kt:97-100, 167-170); a deprecated
    /// modifier's line (:321) does not depend on it
    var rulesetSpecific = true
    /// The mod folder's files (unknown jsons, image folder spellings); off for a combined ruleset, which has no folder
    /// (Unciv's complex ruleset has no folderLocation, RulesetValidator.kt:683)
    var checkFiles = true
    /// Unciv UniqueValidator.tryFixUnknownUniques: on for ModCheckTab's check without a base (`mod.getErrorList(
    /// tryFixUnknownUniques = true)`, ModCheckTab.kt:179-180), off for every combined check (checkCombinedModLinks' default,
    /// RulesetCache.kt:191-200) - the new game's among them
    var tryFixUnknownUniques = false
    /// Unciv UniqueValidator.allUniqueParameters: every single filter in the parameters of the typed uniques of the ruleset's
    /// objects, filled only for a base ruleset (BaseRulesetValidator's init, BaseRulesetValidator.kt:44-49) - which is when
    /// rulesetSpecific is on
    private var allUniqueParameters = Set<String>()
    /// Unciv Ruleset.mods for the rulesets the checks build: a combined ruleset's base and mods (RulesetCache.
    /// getComplexRuleset, RulesetCache.kt:169-181), none for a ruleset loaded alone - what the "if [mod] is (not) enabled"
    /// modifiers are tested against (isDisabledByModConditionals)
    var rulesetModNames: [String] = []
    /// Unciv UniqueValidator.allNonTypedUniques: the placeholder text of every untyped unique of the ruleset's objects -
    /// a filtering parameter that names one fits (getComplianceErrors, UniqueValidator.kt:382-384)
    private var allNonTypedUniques = Set<String>()
    /// UniqueParameterType.getErrorSeverity on this ruleset, cached per parameter (getParamTypeErrorSeverityCached)
    private let paramCheckerBox = ParamCheckerBox()
    private var paramChecker: UniqueParameterChecker { paramCheckerBox.checker(ruleset) }
    /// Holds the validator's UniqueParameterChecker, made on first use (the validator is a struct its non-mutating checks read)
    final class ParamCheckerBox {
        private var made: UniqueParameterChecker?
        func checker(_ rs: Ruleset) -> UniqueParameterChecker {
            if let made { return made }
            let c = UniqueParameterChecker(rs); made = c; return c
        }
    }
    private var lines: [RulesetError] = []
    /// BaseRulesetValidator.prereqsHashMap
    private let prereqBox = PrereqBox()

    /// An extension mod checked on a base: Unciv's checkCombinedModLinks (RulesetCache.kt:191-205, ModCheckTab.kt:182) -
    /// the combined ruleset has no folder (no file lines, RulesetValidator.kt:683) and its GlobalUniques are built anew
    /// (origin ""); its mods are the base and the mod. `rulesetSpecific` off: the mod on its own (Unciv `mod.getErrorList()`,
    /// "-none-" and a mod just ticked) - the mod read alone, as RulesetCache holds it (Ruleset(named:alone:),
    /// RulesetCache.loadSingleRuleset), and checked by RulesetValidator without BaseRulesetValidator's ruleset-specific
    /// checks (RulesetValidator.create, RulesetValidator.kt:80-85: an extension mod's modOptions.isBaseRuleset is off), with
    /// the mod's folder checked, the mod's name as its GlobalUniques' origin and no mods (a ruleset loaded alone has none,
    /// so a "<if [mod] is enabled>" never holds). `base` is not read then.
    static func validate(mod: String, base: String? = nil, rulesetSpecific: Bool = true, tryFixUnknownUniques: Bool = false) -> [RulesetError] {
        check(mod: mod, base: base, rulesetSpecific: rulesetSpecific, tryFixUnknownUniques: tryFixUnknownUniques).lines
    }
    /// validate(mod:...) and the ruleset it checked (nil when it could not be read) - ModCheckTab's `combinedRuleset`, which
    /// the mod check hands on to UniqueAutoUpdater.getDeprecatedReplaceableUniques (ModCheckTab.kt:177-190, 276-280)
    static func check(mod: String, base: String? = nil, rulesetSpecific: Bool = true, tryFixUnknownUniques: Bool = false) -> (lines: [RulesetError], ruleset: Ruleset?) {
        do {
            let rs = rulesetSpecific ? try Ruleset(named: base ?? Ruleset.currentBaseRuleset, mods: [mod]) : try Ruleset(named: mod, alone: true)
            var v = RulesetValidator(ruleset: rs, modName: mod)
            v.rulesetModNames = rulesetSpecific ? [base ?? Ruleset.currentBaseRuleset, mod] : []
            v.checkFiles = !rulesetSpecific
            v.rulesetSpecific = rulesetSpecific
            v.tryFixUnknownUniques = tryFixUnknownUniques
            v.run()
            return (v.lines, rs)
        } catch {
            return ([RulesetError(text: "Failed to load ruleset: \(error.localizedDescription)", severity: .Error)], nil)
        }
    }
    /// A base ruleset on its own (Unciv ModCheckTab's `mod.getErrorList()` for a base ruleset): a shipped one or a base-ruleset mod
    static func validate(base: String, tryFixUnknownUniques: Bool = false) -> [RulesetError] {
        check(base: base, tryFixUnknownUniques: tryFixUnknownUniques).lines
    }
    static func check(base: String, tryFixUnknownUniques: Bool = false) -> (lines: [RulesetError], ruleset: Ruleset?) {
        do {
            let rs = try Ruleset(named: base, mods: [])
            var v = RulesetValidator(ruleset: rs, modName: base)
            v.tryFixUnknownUniques = tryFixUnknownUniques
            v.run()
            return (v.lines, rs)
        } catch {
            return ([RulesetError(text: "Failed to load ruleset: \(error.localizedDescription)", severity: .Error)], nil)
        }
    }
    /// `UniqueValidator(ruleset)` kept for a run of checks - UniqueAutoUpdater.getDeprecatedReplaceableUniques makes one
    /// validator for all its replacement tests (UniqueAutoUpdater.kt:45): checkUniqueIsEmpty on one validator, its parameter
    /// checker's sets read once
    final class EmptyCheck {
        private var v: RulesetValidator
        init(_ ruleset: Ruleset) { v = RulesetValidator(ruleset: ruleset, modName: "") }
        func isEmpty(_ text: String, severities: Set<UniqueParamSeverity> = UniqueParamSeverity.all) -> Bool {
            v.checkUnique(Unique(text), holder: nil, uniqueSource: nil, severities: severities).isEmpty
        }
    }
    /// ModManagerView's check of one mod, off the main thread, `done` called on `queue` with the result. Unciv's
    /// ModCheckTab.runModChecker runs its checker on `Concurrency.run("ModChecker")` against the base ruleset the tab
    /// holds (`base`, chosen in the tab's own select box), never against a global; ours reads the base on the calling
    /// (main) thread before the job leaves it - a global written on the main thread when a game is started or loaded
    /// (Ruleset.activate), which the player can do while a check is still running (the mod sheet closed). The job then
    /// reads only what it was given - its deprecation lines' validity test too, a check of its own ruleset
    /// (checkUniqueIsEmpty).
    /// `startGate` (ScenarioSelfTests.modCheckThread only) holds the job until the test has switched the globals.
    static func validateInBackground(mod: String, queue: DispatchQueue = .main, startGate: DispatchSemaphore? = nil, _ done: @escaping ([RulesetError]) -> Void) {
        let base = Ruleset.currentBaseRuleset
        DispatchQueue.global(qos: .userInitiated).async {
            startGate?.wait()
            let result = validate(mod: mod, base: base)
            queue.async { done(result) }
        }
    }
    /// Unciv RulesetCache.checkCombinedModLinks (RulesetCache.kt:191-205): the base ruleset and the mods as one ruleset,
    /// checked as a base ruleset (`modOptions.isBaseRuleset = true`); one that cannot be built is a single Error
    static func validateCombined(mods: [String], base: String) -> [RulesetError] {
        do {
            var v = RulesetValidator(ruleset: try Ruleset(named: base, mods: mods), modName: "")
            v.rulesetModNames = [base] + mods
            v.checkFiles = false
            v.run()
            return v.lines
        } catch {
            return [RulesetError(text: "Failed to load ruleset: \(error.localizedDescription)", severity: .Error)]
        }
    }
    /// validateCombined off the main thread (Unciv ModCheckboxTable runs it on `Concurrency.run`), `done` on the main queue
    static func validateCombinedInBackground(mods: [String], base: String, _ done: @escaping ([RulesetError]) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let result = validateCombined(mods: mods, base: base)
            DispatchQueue.main.async { done(result) }
        }
    }
    /// Unciv ModCheckboxTable.checkBoxChanged's checks, off the main thread as Unciv runs them (`Concurrency.run`), `done`
    /// on the main queue: a mod just ticked is first checked on its own (`mod.getErrorList()` - an extension mod without
    /// its base, as the mod checker's "-none-": rulesetSpecific off), and an Error there is all that comes back (`single`);
    /// else `mods` - the selection as the box leaves it - on `base` as one ruleset (checkCombinedModLinks, `combined`).
    /// The globals are read on the calling thread, as validateInBackground's.
    static func validateModToggleInBackground(mod: String, ticked: Bool, mods: [String], base: String, _ done: @escaping (_ single: [RulesetError]?, _ combined: [RulesetError]?) -> Void) {
        let currentBase = Ruleset.currentBaseRuleset
        DispatchQueue.global(qos: .userInitiated).async {
            if ticked {
                let single = validate(mod: mod, base: currentBase, rulesetSpecific: false)
                if finalSeverity(single) == .Error { DispatchQueue.main.async { done(single, nil) }; return }
            }
            let combined = validateCombined(mods: mods, base: base)
            DispatchQueue.main.async { done(nil, combined) }
        }
    }
    /// Unciv RulesetErrorList.isWarnUser: at least Warning - the new game screen warns or blocks
    static func isWarnUser(_ errors: [RulesetError]) -> Bool { finalSeverity(errors) >= .Warning }
    /// Unciv RulesetErrorList.getErrorText(): the lines above WarningOptionsOnly, most severe first, "Severity: text", the
    /// brackets swapped for look-alikes so the translation does not move them (RulesetErrorList.kt:105-118)
    static func errorText(_ errors: [RulesetError]) -> String {
        errors.filter { $0.severity > .WarningOptionsOnly }
            .enumerated().sorted { $0.element.severity != $1.element.severity ? $0.element.severity > $1.element.severity : $0.offset < $1.offset }
            .map { "\($0.element.severity): " + $0.element.text.replacingOccurrences(of: "<", with: "〈").replacingOccurrences(of: ">", with: "〉")
                .replacingOccurrences(of: "[", with: "⟦").replacingOccurrences(of: "]", with: "⟧") }
            .joined(separator: "\n")
    }
    /// Unciv RulesetErrorList.getErrorText(unfiltered = true): every line, OK and WarningOptionsOnly included, as
    /// ConsoleTriggerAction.getUnique shows them (ConsoleTriggerAction.kt:84-90)
    static func errorText(_ errors: [RulesetError], unfiltered: Bool) -> String {
        guard unfiltered else { return errorText(errors) }
        return errors.enumerated().sorted { $0.element.severity != $1.element.severity ? $0.element.severity > $1.element.severity : $0.offset < $1.offset }
            .map { "\($0.element.severity): " + $0.element.text.replacingOccurrences(of: "<", with: "〈").replacingOccurrences(of: ">", with: "〉")
                .replacingOccurrences(of: "[", with: "⟦").replacingOccurrences(of: "]", with: "⟧") }
            .joined(separator: "\n")
    }
    /// Unciv `UniqueValidator(ruleset).checkUnique(unique, uniqueContainer)` with every parameter severity reported, for one
    /// unique on a container Unciv builds itself - originRuleset "", so the prefix is ": (<target>) <name>'s unique" -
    /// as ConsoleTriggerAction.getUnique asks it of ConsoleRulesetObject (ConsoleTriggerAction.kt:81-83, 131-135). The
    /// lines are kept as RulesetErrorList.add keeps them: a repeated text only at a higher severity, moved to the end
    /// (removeLowerSeverityDuplicate, RulesetErrorList.kt:80-89). It reports what checkUniques has of checkUnique.
    static func checkUnique(_ text: String, containerName: String, target: String, ruleset: Ruleset) -> [RulesetError] {
        var v = RulesetValidator(ruleset: ruleset, modName: "")
        v.checkUniques([text], owner: containerName, target: target, origin: "")
        var out: [RulesetError] = []
        for e in v.lines {
            if let i = out.firstIndex(where: { $0.text == e.text }) {
                if out[i].severity >= e.severity { continue }
                out.remove(at: i)
            }
            out.append(e)
        }
        return out
    }
    #if DEBUG
    /// `--mod-real-test`: a ruleset already loaded (a base ruleset mod on its own, Unciv's `mod.getErrorList()`)
    static func validateLoaded(_ rs: Ruleset, modName: String) -> [RulesetError] { var v = RulesetValidator(ruleset: rs, modName: modName); v.run(); return v.lines }
    #endif
    static func finalSeverity(_ errors: [RulesetError]) -> RulesetErrorSeverity { errors.map { $0.severity }.max() ?? .OK }

    /// Unciv RulesetErrorList.add (RulesetErrorList.kt:51-65) on the run's own list, which getErrorListInternal makes with
    /// the ruleset (`RulesetErrorList(ruleset)`, RulesetValidator.kt:98): a duplicate text keeps the more severe line
    /// (removeLowerSeverityDuplicate - the lower one is taken out even when the new one is then suppressed), and a line below
    /// Error is dropped when a "Suppress warning" of the ruleset's ModOptions, of `holder` (the sourceObject) or among
    /// `unique`'s modifiers matches it (Suppression.isErrorSuppressed, Suppression.kt:78-103)
    private mutating func add(_ text: String, _ severity: RulesetErrorSeverity = .Error, _ holder: UniqueHolder? = nil, _ unique: Unique? = nil) {
        guard removeLowerSeverityDuplicate(text, severity) else { return }
        if severity < .Error && ErrorList.isSuppressed(globalSuppressionFilters, holder, unique, text, severity) { return }
        lines.append(RulesetError(text: text, severity: severity))
    }
    /// RulesetErrorList.removeLowerSeverityDuplicate (RulesetErrorList.kt:82-90)
    private mutating func removeLowerSeverityDuplicate(_ text: String, _ severity: RulesetErrorSeverity) -> Bool {
        guard let i = lines.firstIndex(where: { $0.text == text }) else { return true }
        if lines[i].severity >= severity { return false }
        lines.remove(at: i)
        return true
    }

    /// Unciv `UniqueValidator(ruleset).checkUnique(Unique(text), null, severityToReport).isEmpty()`: the validity test
    /// Unique.getReplacementText puts each "OR" alternative of a replacement to (all the severities, Unique.kt:243-247) and
    /// UniqueAutoUpdater.getDeprecatedReplaceableUniques the replacement it would write (UniqueAutoUpdater.kt:62-66) - a
    /// validator of its own on `ruleset` whose filtering sets were never filled (populateFilteringUniqueHashsets is not
    /// called there: no untyped unique counts as a filtering one, UniqueValidator.kt:380-384, 432-439), no misspelling
    /// hints, a unique built bare (no container, no sourceObjectType); a deprecated alternative asks its own replacement
    /// again, of the same ruleset (getDeprecationAnnotationErrors). The ruleset's ModOptions "Suppress warning"s apply, as
    /// to checkUnique's own list (RulesetErrorList(ruleset), UniqueValidator.kt:102).
    static func checkUniqueIsEmpty(_ text: String, ruleset: Ruleset, severities: Set<UniqueParamSeverity> = UniqueParamSeverity.all) -> Bool {
        var v = RulesetValidator(ruleset: ruleset, modName: "")
        return v.checkUnique(Unique(text), holder: nil, uniqueSource: nil, severities: severities).isEmpty
    }

    /// Unciv UniqueBuilderScreen's UniqueTable.updateUnique (UniqueBuilderScreen.kt:196-208): `UniqueValidator(ruleset,
    /// tryFixUnknownUniques = true).checkUnique(Unique(text), null)` - every parameter severity, no container, the misspelling
    /// hints on, a validator whose filtering sets were never filled (no populateFilteringUniqueHashsets)
    static func uniqueBuilderErrors(_ text: String, ruleset: Ruleset) -> [RulesetError] {
        var v = RulesetValidator(ruleset: ruleset, modName: "")
        v.tryFixUnknownUniques = true
        return v.checkUnique(Unique(text), holder: nil, uniqueSource: nil, severities: UniqueParamSeverity.all)
    }

    /// Unciv UniqueValidator.getUniqueContainerPrefix (UniqueValidator.kt:514-517): "<originRuleset>: (<UniqueTarget>)
    /// <name>'s unique \"...\"" - `origin` the ruleset the object came from (Ruleset.origin; "" for one Unciv builds
    /// itself, such as a combined ruleset's GlobalUniques or an event choice), nil for a container that is no
    /// IRulesetObject (ModOptions, the global unit uniques' stand-in); `target` its UniqueTarget's name; `owner` nil: a unique
    /// checked with no container, "The unique \"...\"". Unciv UniqueValidator.checkUniques (:49-60): each unique of the
    /// container with the ruleset-specific severities (all of them, or an extension mod's) - only the ruleset-invariant
    /// ones for a unique a mod conditional turns off in this ruleset (isDisabledByModConditionals, :62-85); `forceSpecific`
    /// for ModOptions (`reportRulesetSpecificErrors = true`, RulesetValidator.kt:291). With no container
    /// (`owner` nil: a city-state type's bonus uniques, RulesetValidator.kt:170-179) the base severities, no mod-conditional
    /// test; `source` is the unique's sourceObjectType (its object's target; nil for a unique built bare, such as the global
    /// unit uniques, RulesetValidator.kt:236).
    private mutating func checkUniques(_ uniques: [String], owner: String?, target: String = "", origin: String? = "", source: UniqueTargetType?? = .none, forceSpecific: Bool = false, direct: Bool = false) {
        let targetType = UniqueTargetType(rawValue: target)
        // `direct`: checkUnique called on each unique by RulesetValidator itself (the global unit uniques), not checkUniques -
        // a stand-in container with no uniques of its own and no mod-conditional test
        let holder = owner.map { UniqueHolder(name: $0, target: targetType ?? .global, origin: origin, uniques: direct ? [] : uniques) }
        let uniqueSource: UniqueTargetType? = source ?? targetType
        let base: Set<UniqueParamSeverity> = (rulesetSpecific || forceSpecific) ? UniqueParamSeverity.all : UniqueParamSeverity.extensionMod
        for u in uniques {
            let parsed = Unique(u)
            let severities = holder != nil && !direct && isDisabledByModConditionals(parsed) ? UniqueParamSeverity.disabledUnique : base
            addAll(checkUnique(parsed, holder: holder, uniqueSource: uniqueSource, severities: severities))
        }
    }
    /// IHasUniques as UniqueValidator reads it: the container's name, target, origin ruleset (nil: no IRulesetObject) and
    /// its uniques (for the "Suppress warning" uniques it hosts)
    struct UniqueHolder {
        let name: String
        let target: UniqueTargetType
        let origin: String?
        let uniques: [String]
    }
    /// Unciv RulesetErrorList (RulesetErrorList.kt): a duplicate text keeps the more severe line (removeLowerSeverityDuplicate,
    /// the lower one taken out and the new one appended), and `add` with a source object drops a line below Error that a
    /// "Suppress warning" of the ruleset's ModOptions (`globalFilters`, only for a list made with the ruleset), of the
    /// object or of the unique's own modifiers matches (Suppression.isErrorSuppressed). addAll checks duplicates only.
    struct ErrorList {
        var items: [RulesetError] = []
        let globalFilters: [String]
        init(globalFilters: [String] = []) { self.globalFilters = globalFilters }
        private mutating func removeLowerSeverityDuplicate(_ text: String, _ severity: RulesetErrorSeverity) -> Bool {
            guard let i = items.firstIndex(where: { $0.text == text }) else { return true }
            if items[i].severity >= severity { return false }
            items.remove(at: i)
            return true
        }
        mutating func add(_ text: String, _ severity: RulesetErrorSeverity, _ holder: UniqueHolder?, _ unique: Unique?) {
            guard removeLowerSeverityDuplicate(text, severity) else { return }
            if ErrorList.isSuppressed(globalFilters, holder, unique, text, severity) { return }
            items.append(RulesetError(text: text, severity: severity))
        }
        mutating func addAll(_ errors: [RulesetError]) {
            for e in errors where removeLowerSeverityDuplicate(e.text, e.severity) { items.append(e) }
        }
        static let suppressPattern = UniqueTypeInfo.byName["SuppressWarnings"]?.placeholder ?? "Suppress warning []"
        /// Suppression.isErrorSuppressed (Suppression.kt:73-96)
        static func isSuppressed(_ global: [String], _ holder: UniqueHolder?, _ unique: Unique?, _ text: String, _ severity: RulesetErrorSeverity) -> Bool {
            if severity >= .Error { return false }
            if holder == nil && global.isEmpty { return false }
            func wildcard(_ u: Unique) -> String { let p = u.params.first ?? ""; return p.hasPrefix("*") ? p : "*\(p)*" }
            var filters = global
            if let holder { filters += holder.uniques.map(Unique.init).filter { $0.pattern == suppressPattern }.map(wildcard) }
            if let unique { filters += unique.conditionals.filter { $0.pattern == suppressPattern }.map(wildcard) }
            return filters.contains { Suppression.matches(text, $0) }
        }
    }
    /// The run's own list: Unciv's `lines` take each container's errors through addAll (RulesetErrorList.kt:70-79), the
    /// duplicate check alone - those lists made their own suppression checks (UniqueValidator.checkUniques, :49-60)
    private mutating func addAll(_ errors: [RulesetError]) {
        for e in errors where removeLowerSeverityDuplicate(e.text, e.severity) { lines.append(e) }
    }
    /// The ruleset's ModOptions "Suppress warning [...]" parameters, verbatim (RulesetErrorList.globalSuppressionFilters)
    private var globalSuppressionFilters: [String] {
        ruleset.modOptionUniques.filter { $0.pattern == ErrorList.suppressPattern }.map { $0.params.first ?? "" }
    }
    private static func typePattern(_ name: String) -> String { UniqueTypeInfo.byName[name]?.placeholder ?? "\u{0}" }
    private static let modEnabledPattern = typePattern("ConditionalModEnabled"), modNotEnabledPattern = typePattern("ConditionalModNotEnabled")
    private static let timedPattern = typePattern("ConditionalTimedUnique"), ourUnitPattern = typePattern("ConditionalOurUnit")
    private static let ruinsUpgradePattern = typePattern("RuinsUpgrade"), ancientRuinsPattern = typePattern("IsAncientRuinsEquivalent")
    private static let heavyConditionals = Set(["ConditionalNeighborTiles", "ConditionalAdjacentTo", "ConditionalNotAdjacentTo"].map(typePattern))
    private static let resourceUniques = Set(["ProvidesResources", "ConsumesResources", "PercentResourceProduction", "StatPercentFromObjectToResource"].map(typePattern))
    private static let resourceConditionals = Set(["ConditionalWithResource", "ConditionalWithoutResource", "ConditionalWhenBetweenStatResource",
                                                   "ConditionalWhenAboveAmountStatResource", "ConditionalWhenBelowAmountStatResource"].map(typePattern))
    /// MapUnitCache.UnitMovementUniques (MapUnitCache.kt:131-153)
    private static let unitMovementUniques = Set(["AllTilesCost1Move", "CanPassImpassable", "IgnoresTerrainCost", "IgnoresZOC", "RoughTerrainPenalty",
        "CannotMove", "CanMoveOnWater", "DoubleMovementOnTerrain", "ReducedDisembarkCost", "ReducedEmbarkCost", "CanEnterIceTiles",
        "CanEnterForeignTiles", "CanEnterForeignTilesButLosesReligiousStrength", "ForestsAndJunglesAreRoads", "IgnoreHillMovementCost",
        "DamagesContainingUnits", "LandUnitEmbarkation", "LandUnitsCrossTerrainAfterUnitGained", "EnemyUnitsSpendExtraMovement"].map(typePattern))

    /// UniqueValidator.isDisabledByModConditionals (UniqueValidator.kt:62-85): a "if [mod] is (not) enabled" modifier the
    /// ruleset's mods do not satisfy (Ruleset.modNameFilter)
    private func isDisabledByModConditionals(_ unique: Unique) -> Bool {
        for m in unique.conditionals {
            if m.pattern == RulesetValidator.modEnabledPattern, let f = m.params.first, !rulesetModNames.contains(where: { Ruleset.modNameFilter($0, f) }) { return true }
            if m.pattern == RulesetValidator.modNotEnabledPattern, let f = m.params.first, rulesetModNames.contains(where: { Ruleset.modNameFilter($0, f) }) { return true }
        }
        return false
    }
    private static func prefix(_ holder: UniqueHolder?) -> String {
        guard let holder else { return "The unique " }
        return (holder.origin.map { "\($0): " } ?? "") + "(\(holder.target.rawValue)) \(holder.name)'s unique "
    }

    /// Unciv UniqueValidator.checkUnique (UniqueValidator.kt:88-172)
    private mutating func checkUnique(_ unique: Unique, holder: UniqueHolder?, uniqueSource: UniqueTargetType?, severities: Set<UniqueParamSeverity>) -> [RulesetError] {
        let reportSpecific = severities.contains(.rulesetSpecific)
        let prefix = RulesetValidator.prefix(holder) + "\"\(unique.text)\""
        guard let type = UniqueTypeInfo.of(unique) else {
            // a removed unique (a DeprecatedUniqueType) with the ruleset-specific severities: its deprecation alone (:97-99)
            if reportSpecific, UniqueDeprecation.of(unique) != nil { return deprecationErrors(unique, prefix: prefix, type: nil, holder: holder) }
            return checkUntypedUnique(unique, holder: holder, prefix: prefix, reportSpecific: reportSpecific)
        }
        var errors = ErrorList(globalFilters: globalSuppressionFilters)
        // :104-110 the object's target must take the unique's type - or "for X turns" makes it a trigger on a triggerable object
        if let holder, !(type.canAccept(on: holder.target)
                || unique.conditionals.contains { $0.pattern == RulesetValidator.timedPattern } && holder.target.canAccept(.triggerable)) {
            errors.add("\(prefix) is not allowed on its target type", .Warning, holder, unique)
        }
        // :112-126 the parameters' compliance
        for ce in complianceErrors(unique, type) where severities.contains(ce.severity) {
            var text = "\(prefix) contains parameter \"\(ce.parameter)\", which does not fit parameter type "
                + ce.types.map(\.parameterName).joined(separator: " or ") + " !"
            if tryFixUnknownUniques { text = possibleMisspellings(ce, text) }   // :121
            errors.add(text, ce.severity.rulesetErrorSeverity, holder, unique)
            errors.addAll(expressionParseErrors(ce, holder, unique))
        }
        // :128-130
        for m in unique.conditionals { errors.addAll(modifierErrors(m, prefix: prefix, unique: unique, type: type, holder: holder, uniqueSource: uniqueSource, severities: severities)) }
        // :132 getUniqueTypeSpecificErrors (:324-337): its own list, made without the ruleset - the ModOptions' filters do not
        // reach it, the container's and the unique's do
        var typeSpecific = ErrorList()
        if type.placeholder == RulesetValidator.ruinsUpgradePattern && reportSpecific && !anyAncientRuins {
            typeSpecific.add("\(prefix) is pointless - there are no ancient ruins", .Warning, holder, unique)
        }
        errors.addAll(typeSpecific.items)
        // :134-145 a performance-heavy conditional before a cheap one
        let conditionals = unique.conditionals.filter { UniqueTypeInfo.of($0)?.targets.contains(.conditional) == true }
        if conditionals.count > 1,
           let lastCheap = conditionals.lastIndex(where: { !RulesetValidator.heavyConditionals.contains($0.pattern) }),
           let firstExpensive = conditionals.firstIndex(where: { RulesetValidator.heavyConditionals.contains($0.pattern) }),
           lastCheap > firstExpensive {
            errors.add("\(prefix) contains multiple conditionals, of which \"\(conditionals[firstExpensive].text)\" is more expensive to calculate than \"\(conditionals[lastCheap].text)\". For performance, consider switching their locations.", .WarningOptionsOnly, holder, unique)
        }
        // :147-157 a conditional on a cached unit movement unique - silent for `<for [All] units>` alone
        if RulesetValidator.unitMovementUniques.contains(type.placeholder),
           unique.conditionals.contains(where: { $0.pattern != RulesetValidator.ourUnitPattern || !UniqueParameterChecker.all.contains($0.params.first ?? "") }) {
            errors.add("\(prefix) contains a conditional on a unit movement unique. Due to performance considerations, this unique is cached on the unit, and the conditional may not always limit the unique correctly.", .OK, holder, unique)
        }
        // :159-162 deprecation, with the ruleset-specific severities only
        if reportSpecific { errors.addAll(deprecationErrors(unique, prefix: prefix, type: type, holder: holder)) }
        return errors.items
    }

    /// UniqueValidator.anyAncientRuins: an improvement with "Provides a random bonus when entered"
    private var anyAncientRuins: Bool {
        ruleset.improvements.values.contains { $0.uniques.contains { Unique($0).pattern == RulesetValidator.ancientRuinsPattern } }
    }

    /// Unciv UniqueValidator.addPossibleMisspellings (UniqueValidator.kt:170-185): the known values of the parameter's
    /// acceptable types (getKnownValuesForAutocomplete, one type's after another's - a value two types know comes twice)
    /// within the misspelling threshold of its text, each in quotes
    private func possibleMisspellings(_ ce: ComplianceError, _ text: String) -> String {
        let similar = ce.types.flatMap { paramChecker.knownValues($0) }
            .filter { TextSimilarity.relativeTextDistance($0, ce.parameter) <= UniqueTypeInfo.misspellingThreshold }
        guard !similar.isEmpty else { return text }
        return text + " May be a misspelling of: " + similar.map { "\"\($0)\"" }.joined(separator: ", ")
    }
    /// Unciv UniqueComplianceError
    struct ComplianceError { let parameter: String; let types: [UniqueParamType]; let severity: UniqueParamSeverity }
    /// UniqueValidator.getComplianceErrors (UniqueValidator.kt:362-392): each parameter that fits none of its acceptable
    /// types, with the least severe of their severities - a possible filtering unique that some untyped unique of the
    /// ruleset is (allNonTypedUniques) is fine
    private mutating func complianceErrors(_ unique: Unique, _ type: UniqueTypeInfo) -> [ComplianceError] {
        var out: [ComplianceError] = []
        guard type.paramTypes.count == unique.params.count else { return out }   // Unciv throws (#11404); our parse keeps them equal
        for (i, p) in unique.params.enumerated() {
            let acceptable = type.paramTypes[i]
            if acceptable.isEmpty { continue }
            let severities = acceptable.map { paramChecker.severity($0, p) }
            if severities.contains(where: { $0 == nil }) { continue }
            if severities.contains(.possibleFilteringUnique) && allNonTypedUniques.contains(p) { continue }
            guard let least = severities.compactMap({ $0 }).min() else { continue }
            out.append(ComplianceError(parameter: p, types: acceptable, severity: least))
        }
        return out
    }

    /// UniqueValidator.getExpressionParseErrors (UniqueValidator.kt:189-218): for a countable parameter, the Parser's error
    /// with its position marked, or else the countables the expression names that the ruleset does not know - added with the
    /// container and the unique (the modified one, for a modifier's parameter: getModifierErrors passes `unique`), so their
    /// "Suppress warning"s apply, into a list made without the ruleset (no ModOptions filters)
    private func expressionParseErrors(_ ce: ComplianceError, _ holder: UniqueHolder?, _ unique: Unique) -> [RulesetError] {
        guard ce.types.contains(.countable) else { return [] }
        var errors = ErrorList()
        switch ExpressionCheck.check(ce.parameter) {
        case .failure(let e):
            let u = Array(ce.parameter.utf16), at = min(max(e.position, 0), u.count)
            let marked = String(utf16CodeUnits: Array(u[..<at]), count: at) + "HERE➡" + String(utf16CodeUnits: Array(u[at...]), count: u.count - at)
            errors.add("\"\(ce.parameter)\" could not be parsed as an expression due to: \(e.message). \n\(marked)", .WarningOptionsOnly, holder, unique)
        case .success(let terms):
            let unknown = terms.filter { UniqueParameterChecker.matchingCountable($0, paramChecker) == nil }
            guard !unknown.isEmpty else { return [] }
            errors.add("\"\(ce.parameter)\" was parsed as an expression, but has the following errors with this ruleset: "
                + unknown.map { "Unknown countable: \($0)" }.joined(separator: ", "), .WarningOptionsOnly, holder, unique)
        }
        return errors.items
    }

    /// Unciv UniqueValidator.getModifierErrors (UniqueValidator.kt:228-322) for one modifier of a typed unique
    private mutating func modifierErrors(_ modifier: Unique, prefix: String, unique: Unique, type: UniqueTypeInfo, holder: UniqueHolder?, uniqueSource: UniqueTargetType?, severities: Set<UniqueParamSeverity>) -> [RulesetError] {
        var errors = ErrorList()
        let modifierType = UniqueTypeInfo.of(modifier)
        // :237-244 a NoConditionals unique takes only MetaModifiers
        if type.noConditionals && modifierType?.acceptsMetaModifier != true {
            errors.add("\(prefix) contains the conditional \"\(modifier.text)\", but the unique does not accept conditionals!", .Error, holder, unique)
            return errors.items
        }
        // :246-262 an unknown type (a removed conditional too), with the unique types it may be a misspelling of
        guard let modifierType else {
            var text = "\(prefix) contains the conditional \"\(modifier.text)\", which is of an unknown type!"
            let similar = UniqueTypeInfo.similar(to: modifier.pattern)
            if !similar.isEmpty { text += " May be a misspelling of \"" + similar.map(\.text).joined(separator: "\", or \"") + "\"" }
            errors.add(text, .Warning, holder, unique)
            return errors.items
        }
        // :264-269
        if !modifierType.isModifier { errors.add("\(prefix) contains the modifier \"\(modifier.text)\", which is a Unique that is not a modifier.", .Warning, holder, unique) }
        // :271-277 Unique.isTriggerable (Unique.kt:38-42): a target that is (or inherits) Triggerable or UnitTriggerable, or "for X turns"
        let isTriggerable = type.targets.contains { $0.canAccept(.triggerable) || $0.canAccept(.unitTriggerable) }
            || unique.conditionals.contains { $0.pattern == RulesetValidator.timedPattern }
        if !modifierType.targets.contains(where: { $0.isAcceptableModifier(for: type, isTriggerable: isTriggerable, uniqueSource: uniqueSource) }) {
            errors.add("\(prefix) contains the modifier \"\(modifier.text)\", which is not an acceptable modifier for this unique.", .Warning, holder, unique)
        }
        // :279-286 a resource unique conditioned on a citywide resource
        if RulesetValidator.resourceUniques.contains(type.placeholder) && RulesetValidator.resourceConditionals.contains(modifierType.placeholder),
           let last = modifier.params.last, ruleset.resources[last]?.isCityWide == true {
            errors.add("\(prefix) contains the conditional \"\(modifier.text)\", which references a citywide resource. This is not a valid conditional for a resource uniques, as it causes a recursive evaluation loop.", .Error, holder, unique)
        }
        // :288-300 ... or counting one
        if RulesetValidator.resourceUniques.contains(type.placeholder) {
            for (i, p) in modifier.params.enumerated() {
                guard ruleset.resources[p]?.isCityWide == true, i < modifierType.paramTypes.count, modifierType.paramTypes[i].contains(.countable) else { continue }
                errors.add("\(prefix) contains the modifier \"\(modifier.text)\", which references a citywide resource as a countable. This is not a valid conditional for a resource uniques, as it causes a recursive evaluation loop.", .Error, holder, unique)
            }
        }
        // :302-319 the modifier's parameters
        for ce in complianceErrors(modifier, modifierType) where severities.contains(ce.severity) {
            var text = "\(prefix) contains modifier \"\(modifier.text)\". This contains the parameter \"\(ce.parameter)\" which does not fit parameter type "
                + ce.types.map(\.parameterName).joined(separator: " or ") + " !"
            if tryFixUnknownUniques { text = possibleMisspellings(ce, text) }   // :313
            errors.add(text, ce.severity.rulesetErrorSeverity, holder, unique)
            errors.addAll(expressionParseErrors(ce, holder, unique))
        }
        // :321 getDeprecationAnnotationErrors, whatever the severities
        // the modifier is the source unique there (its own modifiers, not the unique's, can suppress)
        errors.addAll(deprecationErrors(modifier, prefix: "\(prefix) contains modifier \"\(modifier.text)\" which", type: modifierType, holder: holder))
        return errors.items
    }

    /// Unciv UniqueValidator.getDeprecationAnnotationErrors (UniqueValidator.kt:340-380): the unique's own deprecation, then
    /// each deprecated Countable among its countable parameters - both added with the container and the unique (:357, :376),
    /// so their "Suppress warning"s apply, into a list made without the ruleset (no ModOptions filters)
    private func deprecationErrors(_ unique: Unique, prefix: String, type: UniqueTypeInfo?, holder: UniqueHolder?) -> [RulesetError] {
        var errors = ErrorList()
        if let d = UniqueDeprecation.of(unique) {
            // Unciv `unique.getReplacementText(ruleset)`: the alternatives tested on the ruleset this validator checks
            let rs = ruleset
            let (text, sev) = UniqueDeprecation.errorText(prefix: prefix, unique, d, valid: { RulesetValidator.checkUniqueIsEmpty($0, ruleset: rs) })
            errors.add(text, sev, holder, unique)
        }
        guard let type else { return errors.items }
        for (i, kinds) in type.paramTypes.enumerated() where kinds.contains(.countable) && i < unique.params.count {
            guard let c = UniqueParameterChecker.matchingCountable(unique.params[i], paramChecker),
                  let d = UniqueParameterChecker.deprecatedCountables[c] else { continue }
            errors.add("Countable `\(c.rawValue)` is deprecated \(d.message)" + (d.replaceWith.isEmpty ? "" : ", replace with \"\(d.replaceWith)\""), .ErrorOptionsOnly, holder, unique)
        }
        return errors.items
    }

    /// Unciv UniqueValidator.checkUntypedUnique (UniqueValidator.kt:408-430) for a unique of no type that is not a removed
    /// one (or one, without the ruleset-specific severities): a count of '<' other than of '>' is a Warning and nothing
    /// else is looked at; a unique with no parameters and no modifiers that another unique's parameter names (or any such one
    /// in an extension mod checked on its own) is a filtering unique and fine (isFilteringUniqueAllowed, :432-439); with
    /// tryFixUnknownUniques the unique types it may be a misspelling of take the place of the last line (tryFixUnknownUnique,
    /// :441-475); that line is a Warning only for a unique with parameters, OK without. Each line through a list made with
    /// the ruleset (RulesetErrorList.of), so the ModOptions' suppressions apply.
    private func checkUntypedUnique(_ unique: Unique, holder: UniqueHolder?, prefix: String, reportSpecific: Bool) -> [RulesetError] {
        var errors = ErrorList(globalFilters: globalSuppressionFilters)
        if unique.text.filter({ $0 == "<" }).count != unique.text.filter({ $0 == ">" }).count {
            errors.add("\(prefix) contains mismatched conditional braces!", .Warning, holder, unique)
            return errors.items
        }
        if unique.conditionals.isEmpty && unique.params.isEmpty && (!reportSpecific || allUniqueParameters.contains(unique.text)) { return [] }
        if tryFixUnknownUniques {
            let similar = UniqueTypeInfo.similar(to: unique.pattern)
            if similar.contains(where: { $0.placeholder == unique.pattern }) {
                errors.add("\(prefix) looks like it should be fine, but for some reason isn't recognized.", .OK, holder, unique)
                return errors.items
            }
            if !similar.isEmpty {
                let modifiers = unique.conditionals.isEmpty ? "" : " " + unique.conditionals.map { "<\($0.text)>" }.joined(separator: " ")
                // prependIndent("\t") over the joined lines
                let hints = similar.map { t in
                    "\t\"\(t.text)\(modifiers)\"" + (UniqueDeprecation.all.contains { $0.typed && $0.name == t.name } ? " (Deprecated)" : "")
                }
                errors.add("\(prefix) looks like it may be a misspelling of:\n" + hints.joined(separator: "\n"), .OK, holder, unique)
                return errors.items
            }
        }
        errors.add("\(prefix) not found in Unciv's unique types, and is not used as a filtering unique.", unique.params.isEmpty ? .OK : .Warning, holder, unique)
        return errors.items
    }
    /// Unciv UniqueValidator.populateFilteringUniqueHashsets / addToHashsets (UniqueValidator.kt:36-47): of every unique of
    /// the ruleset's objects (Ruleset.allRulesetObjects: not the city-state types' nor ModOptions' uniques), an untyped one's
    /// placeholder text (allNonTypedUniques), a typed one's single filters (MultiFilter.getAllSingleFilters) of every
    /// parameter, its modifiers' included (Unique.allParams)
    private mutating func populateFilteringUniqueHashsets() {
        let rs = ruleset
        var holders: [[String]] = []
        holders += rs.beliefs.values.map(\.uniques)
        holders += rs.buildings.values.map(\.uniques)
        holders += rs.eras.map(\.uniques)
        holders += rs.nations.values.map(\.uniques)
        for b in rs.policyBranches { holders.append(b.uniques); holders += b.policies.map(\.uniques) }
        holders += rs.techs.values.map(\.uniques)
        holders += rs.terrains.values.map(\.uniques)
        holders += rs.improvements.values.map(\.uniques)
        holders += rs.resources.values.map(\.uniques)
        holders += rs.units.values.map(\.uniques)
        holders += rs.promotions.values.map(\.uniques)
        holders += rs.unitTypes.values.map(\.uniques)
        holders += rs.personalities.values.map(\.uniques)
        for e in rs.events { holders.append(e.uniques); holders += e.choices.map(\.uniques) }
        holders.append(rs.globalUniques.map(\.text))
        holders += rs.speeds.map(\.uniques)
        holders += rs.ruins.map(\.uniques)
        holders += rs.unitNameGroupList.map(\.uniques)
        for us in holders {
            for u in us {
                let parsed = Unique(u)
                guard UniqueTypeInfo.of(parsed) != nil else { allNonTypedUniques.insert(parsed.pattern); continue }
                for p in parsed.params + parsed.conditionals.flatMap(\.params) { allUniqueParameters.formUnion(MultiFilter.getAllSingleFilters(p)) }
            }
        }
    }

    /// Unciv RulesetValidator.getErrorListInternal (RulesetValidator.kt:95-136), each kind's handler in its order - the
    /// ruleset-invariant checks of RulesetValidator itself, then (or, where BaseRulesetValidator's override says so, before)
    /// BaseRulesetValidator's ruleset-specific ones (BaseRulesetValidator.kt), which run only for a base or combined ruleset
    /// (`rulesetSpecific`: `RulesetValidator.create` picks BaseRulesetValidator when `modOptions.isBaseRuleset`, :80-85) - an
    /// extension mod read on its own gets the invariant checks alone, so a reference to an object of the base ruleset is no
    /// line there. Each kind walks the ruleset's own order (its LinkedHashMaps: the files' order, a name given again keeping
    /// its first place). A combined ruleset's tilesets are not checked, as the desktop game (run from its jar) does not.
    mutating func run() {
        let rs = ruleset
        let base = rulesetSpecific   // BaseRulesetValidator
        let combined = !checkFiles   // checkCombinedModLinks' ruleset: no name (`ruleset.name.isBlank()`), no folder
        if base { populateFilteringUniqueHashsets() }
        // addModOptionsErrors (:288-340): the uniques always with the ruleset-specific severities; ModOptions is no
        // RulesetObject (no origin in the prefix)
        checkUniques(rs.modOptionUniques.map(\.text), owner: "ModOptions", target: "ModOptions", origin: nil, forceSpecific: true)
        // checkConstant (:296-312): the constants that endanger stability out of range - Unciv's text with its stray "}"
        for (name, value, range) in [("cityExpandRange", rs.constants.cityExpandRange, 1...100), ("cityWorkRange", rs.constants.cityWorkRange, 1...100),
                                     ("minimalCityDistance", rs.constants.minimalCityDistance, 0...9),
                                     ("minimalCityDistanceOnDifferentContinents", rs.constants.minimalCityDistanceOnDifferentContinents, 0...9),
                                     ("baseCityBombardRange", rs.constants.baseCityBombardRange, 0...1000)] where !range.contains(value) {
            add("ModConstant '\(name)}' does not meet criteria 'Minimum \(range.lowerBound), Maximum \(range.upperBound)'.")
        }
        if !combined {
            let audioVisual = Set(["ModIsAudioVisual", "ModIsAudioVisualOnly", "ModIsNotAudioVisual"].map(RulesetValidator.typePattern))
            if rs.modOptionUniques.filter({ audioVisual.contains($0.pattern) }).count > 1 {
                add("A mod should only specify one of the 'can/should/cannot be used as permanent audiovisual mod' options.")
            }
            // :328-342 the maps the mod preselects: more than one, one its "maps" folder lacks (names compared lowercased), or
            // no such folder (getModFolder(ruleset.name) - a shipped ruleset's name too)
            let preselect = rs.modOptionUniques.filter { $0.pattern == RulesetValidator.typePattern("ModMapPreselection") }
            if preselect.count > 1 { add("Specifying more than one map as preselection makes no sense", .WarningOptionsOnly) }
            if !preselect.isEmpty {
                let mapsDir = Ruleset.modsDirectory.appendingPathComponent(modName.isEmpty ? Ruleset.currentBaseRuleset : modName).appendingPathComponent("maps")
                if RulesetValidator.isDirectory(mapsDir) || FileManager.default.fileExists(atPath: mapsDir.path) {
                    let maps = Set(((try? FileManager.default.contentsOfDirectory(atPath: mapsDir.path)) ?? []).map { $0.lowercased() })
                    for u in preselect where !maps.contains(u.param(0).lowercased()) {
                        add("Mod names map '\(u.param(0))' as preselection, which does not exist.", .WarningOptionsOnly)
                    }
                } else {
                    add("Mod option for map preselection exists but Mod has no 'maps' folder.", .WarningOptionsOnly)
                }
            }
        }
        // Base :150-158 - a combined ruleset (no name, more than one mod) does not complain about ModRequires
        if base && !(combined && !rs.mods.isEmpty) {
            for u in rs.modOptionUniques where u.pattern == RulesetValidator.typePattern("ModRequires") {
                add("Mod option '\(u.text)' is invalid for a base ruleset.")
            }
        }
        // addGlobalUniqueErrors (:224-243): GlobalUniques, read from the file of a ruleset alone - its name the file's
        // ("Global Uniques" unless it says otherwise), its origin that ruleset's - or built anew for a combined one ("Global
        // Uniques", origin "": GlobalUniques.combine); then the global unit uniques, each built bare (no source object type)
        // and checked on a stand-in IHasUniques "Global unit uniques" of target Unit
        let globalName = combined ? "Global Uniques" : (rs.mods.isEmpty ? rs.globalUniquesName : RulesetValidator.ownGlobalUniquesName(modName))
        checkUniques(rs.globalUniques.map { $0.text }, owner: globalName, target: "GlobalUniques", origin: combined ? "" : (modName.isEmpty ? Ruleset.currentBaseRuleset : modName))
        checkUniques(rs.globalUnitUniques.map(\.text), owner: "Global unit uniques", target: "Unit", origin: nil, source: .some(nil), direct: true)
        let units = rs.unitOrder.compactMap { rs.units[$0] }
        // addUnitErrors - Base :467-472 first
        if base && !units.contains(where: { RulesetValidator.has($0.uniques, "FoundCity") }) { add("No city-founding units in ruleset!") }
        for u in units {
            let holder = UniqueHolder(name: u.name, target: .unit, origin: rs.origin("Units", u.name), uniques: u.uniques)
            let upgrades = (u.upgradesTo.map { [$0] } ?? []) + RulesetValidator.objects(u.uniques, "CanUpgrade").map { $0.param(0) }
            // checkUnit (:484-506)
            for up in upgrades where up == u.name || up == u.replaces { add("\(u.name) upgrades to itself!", .Error, holder) }
            if let r = u.replaces, u.uniqueTo == nil { add("\(u.name) should replace \(r) but does not have uniqueTo assigned!") }
            if u.replaces == u.name { add("\(u.name) replaces itself!") }
            if u.rangedStrength > 0 && u.strength == 0 { add("\(u.name) is a military unit but has no assigned strength!", .Error, holder) }
            // :502-505 `Regex("TileSets/[^/]+/Units/${unit.name}")`, the name as a pattern, matching a whole extraImage
            if let pattern = try? NSRegularExpression(pattern: "^(?:TileSets/[^/]+/Units/\(u.name))$"),
               u.civilopediaText.contains(where: { line in
                   let image = line.extraImage ?? ""
                   return pattern.firstMatch(in: image, range: NSRange(image.startIndex..., in: image)) != nil
               }) {
                add("Unit \(u.name) includes the unit's UnitSet art in civilopediaText, which is superseded by the \"Size of Unitset art in Civilopedia\" option", .WarningOptionsOnly, holder)
            }
            if base {
                // Base checkUnit (:475-528)
                for t in RulesetValidator.requiredTechs(u.requiredTech, u.uniques) where rs.techs[t] == nil { add("\(u.name) requires tech \(t) which does not exist!", .Error, holder) }
                if let t = u.obsoleteTech, rs.techs[t] == nil { add("\(u.name) obsoletes at tech \(t) which does not exist!", .Error, holder) }
                for up in upgrades where rs.units[up] == nil { add("\(u.name) upgrades to unit \(up) which does not exist!", .Error, holder) }
                // :487-500 an upgrade whose techs may not be researched when the unit upgrades itself in production
                if let obsolete = u.obsoleteTech {
                    for up in upgrades {
                        guard let upgraded = rs.units[up], rs.techs[obsolete] != nil else { continue }
                        for t in RulesetValidator.requiredTechs(upgraded.requiredTech, upgraded.uniques) where t != obsolete && !prereqTree(obsolete).contains(t) {
                            add("\(u.name) is supposed to automatically upgrade at tech \(obsolete), and therefore \(t) for its upgrade \(upgraded.name) may not yet be researched!", .Warning, holder)
                        }
                    }
                }
                for res in RulesetValidator.resourceRequirements(u.requiredResource, u.uniques) where rs.resources[res] == nil { add("\(u.name) requires resource \(res) which does not exist!", .Error, holder) }
                if let r = u.replaces, rs.units[r] == nil { add("\(u.name) replaces \(r) which does not exist!", .Error, holder) }
                for p in javaHashMapOrder(u.promotions) where rs.promotions[p] == nil { add("\(u.name) contains promotion \(p) which does not exist!", .Error, holder) }
                if !unitTypeExists(u.unitType) { add("\(u.name) is of type \(u.unitType), which does not exist!", .Error, holder) }
                // :515-525 an instant improvement with no stats on a civilian that is no "War" great person
                for c in RulesetValidator.objects(u.uniques, "ConstructImprovementInstantly") {
                    guard let imp = rs.improvements[c.param(0)] else { continue }
                    let warGreatPerson = RulesetValidator.objects(u.uniques, "GreatPerson").contains { $0.param(0) == "War" }
                    if imp.stats.isEmpty && !(u.rangedStrength > 0 || u.strength > 0) && !warGreatPerson {
                        add("\(u.name) can place improvement \(imp.name) which has no stats, preventing unit automation!", .WarningOptionsOnly, holder)
                    }
                }
                checkUniqueToMisspelling(holder, u.uniqueTo)
            }
            checkUniques(u.uniques, owner: u.name, target: "Unit", origin: rs.origin("Units", u.name))
        }
        // addBuildingErrors (:150-168, Base :49-75)
        for b in rs.buildingOrder.compactMap({ rs.buildings[$0] }) {
            let holder = UniqueHolder(name: b.name, target: b.uniqueTargetType, origin: rs.origin("Buildings", b.name), uniques: b.uniques)
            let techs = RulesetValidator.requiredTechs(b.requiredTech, b.uniques)
            if techs.isEmpty && rs.cost(of: b) == -1 && !RulesetValidator.hasInEmptyState(b.uniques, "Unbuildable") {
                add("\(b.name) is buildable and therefore should either have an explicit cost or reference an existing tech!", .Warning, holder)
            }
            if let t = b.buildingType, BuildingDef.BuildingType(rawValue: t) == nil {
                add("\(b.name) has unknown buildingType '\(t)'! Valid values: \(BuildingDef.BuildingType.allCases.map(\.rawValue).joined(separator: ", "))", .Error, holder)
            }
            if let r = b.replaces, b.uniqueTo == nil { add("\(b.name) should replace \(r) but does not have uniqueTo assigned!") }
            if b.replaces == b.name { add("\(b.name) replaces itself!") }
            if base {
                for g in b.orderedGreatPersonPoints.map(\.name) where rs.units[g] == nil {
                    add("Building \(b.name) has greatPersonPoints for \(g), which is not a unit in the ruleset!", .Warning, holder)
                }
                for t in techs where rs.techs[t] == nil { add("\(b.name) requires tech \(t) which does not exist!", .Error, holder) }
                for sp in b.orderedSpecialistSlots.map(\.name) where rs.specialists[sp] == nil { add("\(b.name) provides specialist \(sp) which does not exist!", .Error, holder) }
                for res in RulesetValidator.resourceRequirements(b.requiredResource, b.uniques) where rs.resources[res] == nil { add("\(b.name) requires resource \(res) which does not exist!", .Error, holder) }
                if let r = b.replaces, rs.buildings[r] == nil { add("\(b.name) replaces \(r) which does not exist!", .Error, holder) }
                if let rb = b.requiredBuilding, rs.buildings[rb] == nil { add("\(b.name) requires \(rb) which does not exist!", .Error, holder) }
                checkUniqueToMisspelling(holder, b.uniqueTo)
            }
            checkUniques(b.uniques, owner: b.name, target: b.uniqueTargetType.rawValue, origin: rs.origin("Buildings", b.name))
        }
        // addSpecialistErrors - Base :381-393 (a Specialist is no IHasUniques: no source object)
        if base {
            for sp in rs.specialistOrder.compactMap({ rs.specialists[$0] }) {
                for g in sp.orderedGreatPersonPoints.map(\.name) where rs.units[g] == nil {
                    add("Specialist \(sp.name) has greatPersonPoints for \(g), which is not a unit in the ruleset!", .Warning)
                }
            }
        }
        // addResourceErrors: Base :353-366 - every resource's lines, then the uniques (super)
        let resources = rs.resourceOrder.compactMap { rs.resources[$0] }
        if base {
            for r in resources {
                let holder = UniqueHolder(name: r.name, target: .resource, origin: rs.origin("TileResources", r.name), uniques: r.uniques)
                if let t = r.revealedBy, rs.techs[t] == nil { add("\(r.name) revealed by tech \(t) which does not exist!", .Error, holder) }
                if let imp = r.improvement, rs.improvements[imp] == nil { add("\(r.name) improved by improvement \(imp) which does not exist!", .Error, holder) }
                for imp in r.improvedBy where rs.improvements[imp] == nil { add("\(r.name) improved by improvement \(imp) which does not exist!", .Error, holder) }
                for t in r.terrainsCanBeFoundOn where rs.terrains[t] == nil { add("\(r.name) can be found on terrain \(t) which does not exist!", .Error, holder) }
            }
        }
        for r in resources { checkUniques(r.uniques, owner: r.name, target: "Resource", origin: rs.origin("TileResources", r.name)) }
        // addImprovementErrors (:245-286): each improvement's own lines and uniques, then Base :128-145 for every improvement
        let improvements = rs.improvementOrder.compactMap { rs.improvements[$0] }
        for i in improvements {
            let holder = UniqueHolder(name: i.name, target: .improvement, origin: rs.origin("TileImprovements", i.name), uniques: i.uniques)
            if let r = i.replaces, i.uniqueTo == nil { add("\(i.name) should replace \(r) but does not have uniqueTo assigned!") }
            if i.replaces == i.name { add("\(i.name) replaces itself!") }
            if i.terrainsCanBeBuiltOn.isEmpty
                && !RulesetValidator.hasInEmptyState(i.uniques, "CanOnlyImproveResource") && !RulesetValidator.hasInEmptyState(i.uniques, "Unbuildable")
                && !i.name.hasPrefix("Remove ") && !["Remove Road", "Remove Railroad"].contains(i.name) && i.name != "Cancel improvement order" {
                add("\(i.name) has an empty `terrainsCanBeBuiltOn`, isn't allowed to only improve resources. As such it isn't buildable! Either give this the unique \"Unbuildable\", \"Can only be built to improve a resource\", or add \"Land\", \"Water\" or any other value to `terrainsCanBeBuiltOn`.", .Warning, holder)
            }
            for u in RulesetValidator.objects(i.uniques, "PillageYieldRandom") + RulesetValidator.objects(i.uniques, "PillageYieldFixed") {
                guard UniqueParameterChecker.isStats(u.param(0)), let st = u.stats else { continue }
                if UniqueParameterChecker.statNames.contains(where: { st[$0] < 0 }) { add("\(i.name) cannot have a negative value for a pillage yield!", .Error, holder) }
            }
            let pillage = !RulesetValidator.objects(i.uniques, "PillageYieldRandom").isEmpty || !RulesetValidator.objects(i.uniques, "PillageYieldFixed").isEmpty
            if pillage && !RulesetValidator.objects(i.uniques, "Unpillagable").isEmpty {
                add("\(i.name) has both an `Unpillagable` unique type and a `PillageYieldRandom` or `PillageYieldFixed` unique type!", .Warning, holder)
            }
            checkUniques(i.uniques, owner: i.name, target: "Improvement", origin: rs.origin("TileImprovements", i.name))
        }
        if base {
            for i in improvements {
                let holder = UniqueHolder(name: i.name, target: .improvement, origin: rs.origin("TileImprovements", i.name), uniques: i.uniques)
                if let t = i.techRequired, rs.techs[t] == nil { add("\(i.name) requires tech \(t) which does not exist!", .Error, holder) }
                if let r = i.replaces, rs.improvements[r] == nil { add("\(i.name) replaces \(r) which does not exist!", .Error, holder) }
                checkUniqueToMisspelling(holder, i.uniqueTo)
                for t in i.terrainsCanBeBuiltOn where rs.terrains[t] == nil && t != "Land" && t != "Water" { add("\(i.name) can be built on terrain \(t) which does not exist!", .Error, holder) }
            }
        }
        // addTerrainErrors: Base :441-466 - the passable land line and every terrain's lines, then the uniques (super)
        let terrains = rs.terrainOrder.compactMap { rs.terrains[$0] }
        if base {
            if !terrains.contains(where: { $0.type == .land && !$0.impassable && !RulesetValidator.hasInEmptyState($0.uniques, "NoNaturalGeneration") }) {
                add("No passable land terrains exist!")
            }
            for t in terrains {
                let holder = UniqueHolder(name: t.name, target: .terrain, origin: rs.origin("Terrains", t.name), uniques: t.uniques)
                if (t.type == .land || t.type == .water) && !t.occursOn.isEmpty { add("\(t.name) is a base terrain but has occursOn set - this is unsupported.", .WarningOptionsOnly, holder) }
                for o in t.occursOn {
                    if let ot = rs.terrains[o] {
                        if ot.type == .naturalWonder { add("\(t.name) occurs on natural wonder \(o): Unsupported.", .WarningOptionsOnly, holder) }
                    } else { add("\(t.name) occurs on terrain \(o) which does not exist!", .Error, holder) }
                }
                if t.type == .naturalWonder, let into = t.turnsInto {
                    if let it = rs.terrains[into] {
                        if !(it.type == .land || it.type == .water) { add("\(t.name) turns into terrain \(into) which is not a base terrain!", .Warning, holder) }
                    } else { add("\(t.name) turns into terrain \(into) which does not exist!", .Error, holder) }
                }
            }
        }
        for t in terrains { checkUniques(t.uniques, owner: t.name, target: "Terrain", origin: rs.origin("Terrains", t.name)) }
        // addTechErrors (:443-448): each tech's row and uniques; Base :413-438 then for every tech its prerequisites (missing,
        // implicit, mutual), its column's era and a tech of an earlier name in its row and column (Kotlin String order:
        // UTF-16 code units)
        let techList = RulesetValidator.distinct(rs.techColumns.flatMap { $0.techs.map(\.name) }).compactMap({ rs.techs[$0] })
        for t in techList {
            let holder = UniqueHolder(name: t.name, target: .tech, origin: rs.origin("Techs", t.name), uniques: t.uniques)
            if t.row < 1 { add("Tech \(t.name) has a row value below 1: \(t.row)", .Error, holder) }
            checkUniques(t.uniques, owner: t.name, target: "Tech", origin: rs.origin("Techs", t.name))
        }
        if base {
            let eraNames = Set(rs.eras.map(\.name))
            for t in techList {
                let holder = UniqueHolder(name: t.name, target: .tech, origin: rs.origin("Techs", t.name), uniques: t.uniques)
                for p in t.prerequisites {
                    if rs.techs[p] == nil { add("\(t.name) requires tech \(p) which does not exist!", .Error, holder) }
                    if t.prerequisites.contains(where: { $0 != p && prereqTree($0).contains(p) }) {
                        add("No need to add \(p) as a prerequisite of \(t.name) - it is already implicit from the other prerequisites!", .WarningOptionsOnly, holder)
                    }
                    if prereqTree(p).contains(t.name) { add("Techs \(t.name) and \(p) require each other!", .Error, holder) }
                }
                if !eraNames.contains(t.era) { add("Unknown era \(t.era) referenced in column of tech \(t.name)", .Error, holder) }
                for o in techList where o.name.utf16.lexicographicallyPrecedes(t.name.utf16) && o.column == t.column && o.row == t.row {
                    add("\(t.name) is in the same row and column as \(o.name)!", .Error, holder)
                }
            }
        }
        // addTechColumnErrors (:450-473): the buildings the legacy requiredTech puts in the column that are left without a
        // cost by Ruleset.updateBuildingCosts
        for col in rs.techColumns {
            if col.columnNumber < 0 { add("Tech Column number \(col.columnNumber) is negative") }
            let names = Set(col.techs.map(\.name))
            let withoutCost = rs.buildingOrder.compactMap { rs.buildings[$0] }.filter { b in rs.cost(of: b) == -1 && b.requiredTech.map(names.contains) == true }
            let nonWonders = withoutCost.filter { !$0.isAnyWonder }, wonders = withoutCost.filter(\.isAnyWonder)
            if col.buildingCost == -1 && !nonWonders.isEmpty {
                add("Tech Column number \(col.columnNumber) has no explicit building cost leaving " + nonWonders.map(\.name).joined(separator: ", ") + " unassigned", .Warning)
            }
            if col.wonderCost == -1 && !wonders.isEmpty {
                add("Tech Column number \(col.columnNumber) has no explicit wonder cost leaving " + wonders.map(\.name).joined(separator: ", ") + " unassigned", .Warning)
            }
        }
        // addEraErrors (:197-212): each era's numbers and uniques; Base :90-125 then the empty file and each era's objects
        for e in rs.eras {
            let holder = UniqueHolder(name: e.name, target: .era, origin: rs.origin("Eras", e.name), uniques: e.uniques)
            if e.researchAgreementCost < 0 || e.startingSettlerCount < 0 || e.startingWorkerCount < 0 || e.startingMilitaryUnitCount < 0 || e.startingGold < 0 || e.startingCulture < 0 {
                add("Unexpected negative number found while parsing era \(e.name)", .Error, holder)
            }
            if e.settlerPopulation <= 0 { add("Population in cities from settlers must be strictly positive! Found value \(e.settlerPopulation) for era \(e.name)", .Error, holder) }
            if e.hasCityStateBonuses {
                add("Era \(e.name) contains city-state bonuses. City-state bonuses are now defined in CityStateType.json", .WarningOptionsOnly, holder)
            }
            checkUniques(e.uniques, owner: e.name, target: "Era", origin: rs.origin("Eras", e.name))
        }
        if base {
            if rs.eras.isEmpty { add("Eras file is empty! This will likely lead to crashes. Ask the mod maker to update this mod!") }
            let difficultyUnits = Set(rs.difficulties.flatMap { $0.aiCityStateBonusStartingUnits + $0.aiMajorCivBonusStartingUnits + $0.playerBonusStartingUnits })
            let anyFounder = units.contains { RulesetValidator.has($0.uniques, "FoundCity") }
            let anyBuilder = units.contains { RulesetValidator.hasInEmptyState($0.uniques, "BuildImprovements") }
            for e in rs.eras {
                let holder = UniqueHolder(name: e.name, target: .era, origin: rs.origin("Eras", e.name), uniques: e.uniques)
                for w in e.startingObsoleteWonders where rs.buildings[w] == nil { add("Nonexistent wonder \(w) obsoleted when starting in \(e.name)!", .Error, holder) }
                for b in e.settlerBuildings where rs.buildings[b] == nil { add("Nonexistent building \(b) built by settlers when starting in \(e.name)", .Error, holder) }
                if rs.units[e.startingSettlerUnit] == nil && !anyFounder { add("Nonexistent unit \(e.startingSettlerUnit) marked as starting unit when starting in \(e.name)", .Error, holder) }
                if e.startingWorkerCount != 0 && rs.units[e.startingWorkerUnit] == nil && !anyBuilder {
                    add("Nonexistent unit \(e.startingWorkerUnit) marked as starting unit when starting in \(e.name)", .Error, holder)
                }
                if (e.startingMilitaryUnitCount != 0 || difficultyUnits.contains("Era Starting Unit")) && rs.units[e.startingMilitaryUnit] == nil {
                    add("Nonexistent unit \(e.startingMilitaryUnit) marked as starting unit when starting in \(e.name)", .Error, holder)
                }
            }
        }
        // addSpeedErrors (:396-420)
        for sp in rs.speeds {
            let holder = UniqueHolder(name: sp.name, target: .speed, origin: rs.origin("Speeds", sp.name), uniques: sp.uniques)
            if [sp.modifier, sp.barbarianModifier, sp.cultureCostModifier, sp.faithCostModifier, sp.goldCostModifier, sp.goldGiftModifier,
                sp.goldenAgeLengthModifier, sp.improvementBuildLengthModifier, sp.productionCostModifier, sp.scienceCostModifier].contains(where: { $0 < 0 }) {
                add("One or more negative speed modifier(s) for game speed \(sp.name)", .Error, holder)
            }
            if sp.dealDuration < 1 || sp.peaceDealDuration < 1 { add("Deal durations must be positive", .Error, holder) }
            if sp.religiousPressureAdjacentCity < 0 { add("'religiousPressureAdjacentCity' must not be negative", .Error, holder) }
            if sp.turns.isEmpty { add("Empty turn increment list for game speed \(sp.name)", .Error, holder) }
            var lastTurn = 0
            for step in sp.turns {
                if step.yearsPerTurn <= 0 { add("Negative year interval \(RulesetValidator.kotlinFloat(step.yearsPerTurn)) in turn increment list", .Error, holder) }
                if step.untilTurn <= lastTurn { add("The 'untilTurn' field in the turn increment list must be monotonously increasing, but \(step.untilTurn) is <= \(lastTurn)", .Error, holder) }
                lastTurn = step.untilTurn
            }
            checkUniques(sp.uniques, owner: sp.name, target: "Speed", origin: rs.origin("Speeds", sp.name))
        }
        // addPersonalityErrors (:372-376), Base :171-181 after
        let personalities = rs.personalityOrder.compactMap { rs.personalities[$0] }
        for p in personalities { checkUniques(p.uniques, owner: p.name, target: "Personality", origin: rs.origin("Personalities", p.name)) }
        if base {
            let victoryNames = Set(rs.victories.map(\.name))
            for p in personalities where p.preferredVictoryType != "Neutral" && !victoryNames.contains(p.preferredVictoryType) {
                add("Preferred victory type \(p.preferredVictoryType) does not exist in ruleset", .Warning,
                    UniqueHolder(name: p.name, target: .personality, origin: rs.origin("Personalities", p.name), uniques: p.uniques))
            }
        }
        // addBeliefErrors (:142-147)
        for b in rs.beliefList {
            if b.type == "Any" || b.type == "None" {
                add("\(b.name) type is \(b.type), which is not allowed!", .Error, UniqueHolder(name: b.name, target: ["Founder", "Enhancer"].contains(b.type) ? .founderBelief : .followerBelief, origin: rs.origin("Beliefs", b.name), uniques: b.uniques))
            }
            checkUniques(b.uniques, owner: b.name, target: ["Founder", "Enhancer"].contains(b.type) ? "FounderBelief" : "FollowerBelief", origin: rs.origin("Beliefs", b.name))
        }
        // addNationErrors (:342-370), Base checkNation :160-169 between the invariant lines and the uniques
        for n in rs.nationOrder.compactMap({ rs.nations[$0] }) {
            let holder = UniqueHolder(name: n.name, target: .nation, origin: rs.origin("Nations", n.name), uniques: n.uniques)
            if n.cities.isEmpty && n.name != "Spectator" && !n.isBarbarian { add("\(n.name) can settle cities, but has no city names!", .Error, holder) }
            func isColorFaulty(_ rgb: [Int]?) -> Bool { rgb.map { $0.count != 3 || $0.contains { !(0...255).contains($0) } } ?? false }
            let badInner = isColorFaulty(n.rawInnerColor), badOuter = isColorFaulty(n.rawOuterColor)
            if badInner { add("\(n.name)'s innerColor is not an array of three integers in the 0..255 range", .Error, holder) }
            if badOuter { add("\(n.name)'s outerColor is not an array of three integers in the 0..255 range", .Error, holder) }
            // Nation.getInnerColor (Nation.kt:150-158): CHARCOAL with no innerColor
            if !badInner && !badOuter, n.rawOuterColor.count >= 3 {
                checkContrasts(n.rawInnerColor.map(ContrastColor.init(rgb:)) ?? .charcoal, ContrastColor(rgb: n.rawOuterColor), holder)
            }
            if base {
                if n.preferredVictoryType != "Neutral" && !rs.victories.contains(where: { $0.name == n.preferredVictoryType }) {
                    add("\(n.name)'s preferredVictoryType is \(n.preferredVictoryType) which does not exist!", .Error, holder)
                }
                if let cst = n.cityStateType, rs.cityStateTypes[cst] == nil { add("\(n.name) is of city-state type \(cst) which does not exist!", .Error, holder) }
                if let r = n.favoredReligion, !rs.religionNames.contains(r) { add("\(n.name) has \(r) as their favored religion, which does not exist!", .Error, holder) }
                if let p = n.personality {
                    let unknown = n.isCityState ? !["Friendly", "Neutral", "Hostile", "Irrational"].contains(p) : rs.personalities[p] == nil
                    if unknown { add("\(n.name) has personality \(p), which does not exist!", .Error, holder) }
                }
            }
            checkUniques(n.uniques, owner: n.name, target: "Nation", origin: rs.origin("Nations", n.name))
        }
        // addPolicyErrors (:378-382): the uniques of every entry of Ruleset.policies (branches and policies, its order);
        // Base :183-213 then the prerequisites and the branches' eras
        let branchByName = Dictionary(rs.policyBranches.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
        for name in rs.policyOrder {
            if let p = rs.policies[name] { checkUniques(p.uniques, owner: p.name, target: "Policy", origin: rs.origin("Policies", p.name)) }
            else if let b = branchByName[name] { checkUniques(b.uniques, owner: b.name, target: "Policy", origin: rs.origin("Policies", b.name)) }
        }
        if base {
            for name in rs.policyOrder {
                guard let p = rs.policies[name] else { continue }
                for r in p.requires where rs.policies[r] == nil && branchByName[r] == nil {
                    add("\(p.name) requires policy \(r) which does not exist!", .Error, UniqueHolder(name: p.name, target: .policy, origin: rs.origin("Policies", p.name), uniques: p.uniques))
                }
            }
            for b in rs.policyBranches {
                if !rs.eras.contains(where: { $0.name == b.era }) {
                    add("\(b.name) requires era \(b.era) which does not exist!", .Error, UniqueHolder(name: b.name, target: .policy, origin: rs.origin("Policies", b.name), uniques: b.uniques))
                }
                // BaseRulesetValidator :200-208: two of the branch's policies (its finisher, named "<branch> Complete" by
                // Ruleset.load, too) at the same row and column
                var locations: [String: String] = [:]
                for (i, p) in b.policies.enumerated() {
                    let name = i == b.policies.count - 1 ? b.name + " Complete" : p.name
                    let location = "\(p.row)/\(p.column)"
                    guard let existing = locations[location] else { locations[location] = name; continue }
                    add("Policies \(name) and \(existing) in branch \(b.name) are both located at column \(p.column) row \(p.row)!", .Error,
                        UniqueHolder(name: name, target: .policy, origin: rs.origin("Policies", name), uniques: p.uniques))
                }
            }
            // :211-213 a policy or branch that is not the object Ruleset.policies holds under its name
            for d in rs.policyMapDuplicates {
                let uniques = rs.policies[d.name]?.uniques ?? branchByName[d.name]?.uniques ?? []
                add("More than one policy with the name \(d.name) exists!", .Error, UniqueHolder(name: d.name, target: .policy, origin: rs.origin("Policies", d.name), uniques: uniques))
            }
        }
        // addRuinsErrors (:406-411), Base :368-385 after
        for r in rs.ruins {
            let holder = UniqueHolder(name: r.name, target: .ruins, origin: rs.origin("Ruins", r.name), uniques: r.uniques)
            if r.weight < 0 { add("\(r.name) has a negative weight, which is not allowed!", .Error, holder) }
            checkUniques(r.uniques, owner: r.name, target: "Ruins", origin: rs.origin("Ruins", r.name))
        }
        if base {
            let difficultyNames = Set(rs.difficulties.map(\.name))
            for r in rs.ruins {
                for d in r.excludedDifficulties where !difficultyNames.contains(d) {
                    add("\(r.name) references difficulty \(d), which does not exist!", .Error, UniqueHolder(name: r.name, target: .ruins, origin: rs.origin("Ruins", r.name), uniques: r.uniques))
                }
            }
            if anyAncientRuins && rs.ruins.isEmpty { add("There are Ancient Ruins or equivalents, but not RuinRewards") }
            if !anyAncientRuins && !rs.ruins.isEmpty { add("There are RuinRewards, but no Ancient Ruins or equivalents", .Warning) }
        }
        // addPromotionErrors (:384-402): each promotion's uniques, its portrait's contrast, then checkPromotion (Base :262-279
        // adds the prerequisites and unit types, ErrorOptionsOnly); Base :257-260 then the circular references
        for p in rs.promotionOrder {
            let holder = UniqueHolder(name: p.name, target: .promotion, origin: rs.origin("UnitPromotions", p.name), uniques: p.uniques)
            checkUniques(p.uniques, owner: p.name, target: "Promotion", origin: rs.origin("UnitPromotions", p.name))
            // the portrait's colours, PortraitPromotion's defaults (Portrait.kt:311-312) where the promotion sets none (a colour
            // of fewer than three numbers throws in Unciv; skipped here)
            if (p.rawInnerColor?.count ?? 3) >= 3 && (p.rawOuterColor?.count ?? 3) >= 3 {
                checkContrasts(p.rawInnerColor.map(ContrastColor.init(rgb:)) ?? ContrastColor(rgb: [255, 226, 0]),
                               p.rawOuterColor.map(ContrastColor.init(rgb:)) ?? ContrastColor(rgb: [0, 12, 49]), holder)
            }
            if p.row < -1 { add("Promotion \(p.name) has invalid row value: \(p.row)", .Error, holder) }
            if p.column < 0 { add("Promotion \(p.name) has invalid column value: \(p.column)", .Error, holder) }
            if p.row != -1 {
                for o in rs.promotionOrder where o.name != p.name && o.column == p.column && o.row == p.row {
                    add("Promotions \(p.name) and \(o.name) have the same position: \(p.row)/\(p.column)", .Error, holder)
                }
            }
            if base {
                for pre in p.prerequisites where rs.promotions[pre] == nil { add("\(p.name) requires promotion \(pre) which does not exist!", .ErrorOptionsOnly, holder) }
                for ut in p.unitTypes where !unitTypeExists(ut) { add("\(p.name) references unit type \(ut), which does not exist!", .ErrorOptionsOnly, holder) }
            }
        }
        if base { checkPromotionCircularReferences() }
        // addUnitTypeErrors (:508-515)
        let movementTypes: Set<String> = ["Land", "Water", "Air"]
        for t in rs.unitTypeOrder.compactMap({ rs.unitTypes[$0] }) {
            if !movementTypes.contains(t.movementType) {
                add("Unit type \(t.name) has an invalid movement type \(t.movementType)", .Error, UniqueHolder(name: t.name, target: .unitType, origin: rs.origin("UnitTypes", t.name), uniques: t.uniques))
            }
            checkUniques(t.uniques, owner: t.name, target: "UnitType", origin: rs.origin("UnitTypes", t.name))
        }
        // addUnitNameGroupsErrors (:517-521): a group's uniques, an EventChoice's (UnitNameGroup.getUniqueTarget)
        for g in rs.unitNameGroupList { checkUniques(g.uniques, owner: g.name, target: "EventChoice", origin: rs.origin("UnitNameGroups", g.name)) }
        // addVictoryTypeErrors (:523-542): each victory's uniques, its milestones of no MilestoneType (Milestone.type: the
        // placeholder text of one of them) and the victories of a later name (Kotlin String order) with the same milestone
        // list; Base :531-557 then the spaceship parts and the milestones' buildings and countables
        let victories = Ruleset.uncivNamedOrder(rs.victories, \.name)
        for v in victories {
            let holder = UniqueHolder(name: v.name, target: .victory, origin: rs.origin("VictoryTypes", v.name), uniques: v.uniques)
            checkUniques(v.uniques, owner: v.name, target: "Victory", origin: rs.origin("VictoryTypes", v.name))
            for m in v.milestones where RulesetValidator.milestoneType(m) == nil {
                add("Victory type \(v.name) has milestone \"\(m)\" that is of an unknown type!", .Error, holder)
            }
            for o in victories where v.name.utf16.lexicographicallyPrecedes(o.name.utf16) && o.milestones == v.milestones {
                add("Victory types \(v.name) and \(o.name) have the same requirements!", .Warning, holder)
            }
        }
        if base {
            for v in victories {
                let holder = UniqueHolder(name: v.name, target: .victory, origin: rs.origin("VictoryTypes", v.name), uniques: v.uniques)
                for part in v.requiredSpaceshipParts where rs.units[part] == nil {
                    add("Victory type \(v.name) requires adding the non-existant unit \(part) to the capital to win!", .Warning, holder)
                }
                for m in v.milestones {
                    let type = RulesetValidator.milestoneType(m), params = Unique(m).params
                    if type == "Build [building]" || type == "Anyone should build [building]", rs.buildings[params.first ?? ""] == nil {
                        add("Victory type \(v.name) has milestone \"\(m)\" that references an unknown building \(params.first ?? "")!", .Error, holder)
                    }
                    if type == "Have at least [amount] [countable]",
                       params.count < 2 || RulesetValidator.kotlinToIntOrNull(params[0]) == nil || UniqueParameterChecker.matchingCountable(params[1], paramChecker) == nil {
                        add("Victory type \(v.name) has milestone \"\(m)\" with an invalid amount or an unknown countable!")
                    }
                }
            }
        }
        // addDifficultyErrors (:181-195; a Difficulty is no source object), Base :77-88 after
        for d in rs.difficulties {
            if [d.aiBuildingCostModifier, d.aiBuildingMaintenanceModifier, d.aiCityGrowthModifier, d.aiUnhappinessModifier, d.aiUnitCostModifier,
                d.aiUnitMaintenanceModifier, d.aiUnitSupplyModifier, d.aiWonderCostModifier, d.buildingCostModifier, d.policyCostModifier,
                d.researchCostModifier, d.unhappinessModifier, d.unitCostModifier].contains(where: { $0 < 0 }) {
                add("Difficulty \(d.name) contains one or more negative modifier(s)!")
            }
            if d.turnBarbariansCanEnterPlayerTiles < 0 { add("Difficulty \(d.name) has a negative turnBarbariansCanEnterPlayerTiles!", .Warning) }
            checkUniques(d.uniques, owner: d.name, target: "Difficulty", origin: rs.origin("Difficulties", d.name))   // RulesetValidator.kt:192
        }
        if base {
            let difficultyNames = Set(rs.difficulties.map(\.name))
            for d in rs.difficulties {
                for u in d.aiCityStateBonusStartingUnits + d.aiMajorCivBonusStartingUnits + d.playerBonusStartingUnits where u != "Era Starting Unit" && rs.units[u] == nil {
                    add("Difficulty \(d.name) contains starting unit \(u) which does not exist!")
                }
                if let l = d.aiDifficultyLevel, !difficultyNames.contains(l) { add("Difficulty \(d.name) contains aiDifficultyLevel \(l) which does not exist!", .Warning) }
                for t in d.aiFreeTechs where rs.techs[t] == nil { add("Difficulty \(d.name) contains AI free tech \(t) which does not exist!") }
            }
        }
        // addEventErrors (:214-222): each event's choices, then the event; Base :215-218 then the circular triggers
        for e in rs.events {
            for c in e.choices { checkUniques(c.uniques, owner: c.name, target: "EventChoice") }
            checkUniques(e.uniques, owner: e.name, target: "Event", origin: rs.origin("Events", e.name))
        }
        if base { checkEventCircularTriggers() }
        // addCityStateTypeErrors (:170-179): the ally and friend bonus uniques, each checked with no container ("The unique
        // ..."), then the type's own uniques. The bonus uniques come from UniqueMap.getAllUniques (UniqueMap.kt:146): the
        // lists of its HashMap by placeholder text, in that HashMap's order, each list in the file's order
        for cst in rs.cityStateTypeOrder.compactMap({ rs.cityStateTypes[$0] }) {
            checkUniques(uniqueMapOrder(cst.allyBonusUniques) + uniqueMapOrder(cst.friendBonusUniques), owner: nil, source: .some(.cityState))
            checkUniques(cst.uniques, owner: cst.name, target: "CityState", origin: rs.origin("CityStateTypes", cst.name))
        }
        checkFreeBuildingPossibleRecursions()
        addTranslationNameCollisionWarnings()
        addEmptyNamesErrors()
        // initTextureNamesCache (:677-680): AtlasPreview reads the atlases of the ruleset - a combined one's components that
        // are mods (a shipped ruleset's own atlases are whole) - and reports what is wrong with them
        let atlasMods = checkFiles ? [modName] : rulesetModNames.filter { !Ruleset.builtinBaseRulesets.contains($0) }
        let textureNames = atlasMods.flatMap { readAtlases(Ruleset.modsDirectory.appendingPathComponent($0)) }
        // checkTilesetSanity (:779-834): a ruleset with a folder - a combined or shipped one is skipped when run from the
        // jar, as the desktop game is
        if checkFiles { checkTilesetSanity(Ruleset.modsDirectory.appendingPathComponent(modName), textureNames) }
        checkCivilopediaText(textureNames: Set(textureNames), mods: checkFiles ? [modName] : rulesetModNames)
        // Files (checkFileNames, :682-690), for a ruleset with a folder: the jsons in the root folder, the misspelled folders,
        // the Images folders, the unknown jsons and the split atlases, in that order
        guard checkFiles else { return }
        let modRoot = Ruleset.modsDirectory.appendingPathComponent(modName)
        checkMisplacedJsonFiles(modRoot)
        checkMisspelledFolders(modRoot)
        checkImagesFolders(modRoot)
        // checkUnknownJsonFilenames (RulesetValidator.kt:748-764): each child of the jsons folder whose name ends in "json"
        // (FileHandle.list("json")) that no RulesetFile names is an OK line, with the RulesetFile names it may be a
        // misspelling of (getPossibleMisspellings, :621-627)
        let jsonDir = modRoot.appendingPathComponent("jsons")
        for f in (try? FileManager.default.contentsOfDirectory(atPath: jsonDir.path)) ?? [] where f.hasSuffix("json") && !RulesetValidator.rulesetFileNames.contains(f) {
            var text = "File \(f) is in the jsons folder but is not a recognized ruleset file"
            let misspellings = RulesetValidator.rulesetFileNames.filter { TextSimilarity.relativeTextDistance($0, f) <= UniqueTypeInfo.misspellingThreshold }
            if !misspellings.isEmpty { text += "\nPossible misspelling of: " + misspellings.joined(separator: "/") }
            add(text, .OK)
        }
        // warnSplitAtlasesPerformanceDegradation (:766-777): the mod's images packed into more than one atlas page
        if FileManager.default.fileExists(atPath: Ruleset.modsDirectory.appendingPathComponent(modName).appendingPathComponent("game2.png").path) {
            add("Your images are being generated into multiple atlas files - this can cause lag for players. "
                + "Please consult https://yairm210.github.io/Unciv/Modders/Images-and-Audio/#rendering-performance on how to improve rendering performance.", .WarningOptionsOnly)
        }
    }

    // MARK: BaseRulesetValidator's helpers

    /// Uniques of one UniqueType among `uniques`, conditionals ignored (getMatchingUniques(type, GameContext.IgnoreConditionals))
    private static func objects(_ uniques: [String], _ typeName: String) -> [Unique] {
        let pattern = typePattern(typeName)
        return uniques.map(Unique.init).filter { $0.pattern == pattern }
    }
    /// hasUnique(type, GameContext.IgnoreConditionals)
    private static func has(_ uniques: [String], _ typeName: String) -> Bool { !objects(uniques, typeName).isEmpty }
    /// hasUnique(type) in GameContext.EmptyState (UniqueParameterChecker.hasInEmptyState)
    private static func hasInEmptyState(_ uniques: [String], _ typeName: String) -> Bool {
        UniqueParameterChecker.hasInEmptyState(uniques, typePattern(typeName))
    }
    /// IHasUniques.requiredTechs (IHasUniques.kt:77-93): the legacy requiredTech, then the "after discovering" modifiers of
    /// the "Only available" and "Can only be built" uniques
    private static func requiredTechs(_ legacy: String?, _ uniques: [String]) -> [String] {
        let conditionalTech = typePattern("ConditionalTech")
        let availability = objects(uniques, "OnlyAvailable") + objects(uniques, "CanOnlyBeBuiltWhen")
        return (legacy.map { [$0] } ?? []) + availability.flatMap(\.conditionals).filter { $0.pattern == conditionalTech }.map { $0.param(0) }
    }
    /// getResourceRequirementsPerTurn(IgnoreConditionals).keys (BaseUnit.kt:491-497, Building.kt:580-590): the
    /// requiredResource, then each "Consumes [amount] [resource]"'s resource, each once (a Counter's keys)
    private static func resourceRequirements(_ required: String?, _ uniques: [String]) -> [String] {
        distinct((required.map { [$0] } ?? []) + objects(uniques, "ConsumesResources").map { $0.param(1) })
    }
    /// BaseRulesetValidator.checkUnitType (:572-577): a unit type of the ruleset - or of Vanilla when the ruleset has none
    private func unitTypeExists(_ type: String) -> Bool {
        if ruleset.unitTypes[type] != nil { return true }
        return ruleset.unitTypes.isEmpty && RulesetValidator.vanillaUnitTypes.contains(type)
    }
    private static let vanillaUnitTypes: Set<String> = Set((try? Ruleset(named: Ruleset.vanillaRulesetName, mods: []))?.unitTypes.keys.map { $0 } ?? [])
    /// BaseRulesetValidator.getPrereqTree (:580-591): a tech's direct and indirect prerequisites, cached per validator - the
    /// set is cached before the walk fills it, so a cycle ends with what it has
    private func prereqTree(_ name: String) -> Set<String> {
        if let hit = prereqBox.cache[name] { return hit.set }
        guard let tech = ruleset.techs[name] else { return [] }
        let entry = PrereqBox.Entry(Set(tech.prerequisites))
        prereqBox.cache[name] = entry
        for p in tech.prerequisites { entry.set.formUnion(prereqTree(p)) }
        return entry.set
    }
    final class PrereqBox {
        final class Entry { var set: Set<String>; init(_ s: Set<String>) { set = s } }
        var cache: [String: Entry] = [:]
    }
    /// BaseRulesetValidator.checkUniqueToMisspelling (:559-570): a uniqueTo that names no nation and no nation's unique, with
    /// the nations' uniques (each once, in the nations' order) and names it may be a misspelling of - an OK line
    private mutating func checkUniqueToMisspelling(_ holder: UniqueHolder, _ uniqueTo: String?) {
        guard let uniqueTo, ruleset.nations[uniqueTo] == nil else { return }
        let nations = ruleset.nationOrder.compactMap { ruleset.nations[$0] }
        let civUniques = RulesetValidator.distinct(nations.flatMap(\.uniques))
        if civUniques.contains(uniqueTo) { return }
        let possible = (civUniques + ruleset.nationOrder).filter { TextSimilarity.relativeTextDistance($0, uniqueTo) <= UniqueTypeInfo.misspellingThreshold }
        if possible.isEmpty { return }
        add("\(holder.name) has uniqueTo \"\(uniqueTo)\" does not match any nation/unique - may be a misspelling of " + possible.map { "\"\($0)\"" }.joined(separator: " OR "), .OK, holder)
    }
    /// BaseRulesetValidator.checkPromotionCircularReferences (:281-339): the promotions that no chain of prerequisites links
    /// to a promotion without any, each cycle found reported once (Warning) on the promotion the walk started from
    private mutating func checkPromotionCircularReferences() {
        let promos = ruleset.promotionOrder
        var unlockedBy: [String: [String]] = [:]
        for p in promos { for pre in p.prerequisites { unlockedBy[pre, default: []].append(p.name) } }
        var acyclic = Set<String>(), queue: [String] = []
        for p in promos where p.prerequisites.isEmpty { acyclic.insert(p.name); queue.append(p.name) }
        var head = 0
        while head < queue.count {
            let p = queue[head]; head += 1
            for u in unlockedBy[p] ?? [] where acyclic.insert(u).inserted { queue.append(u) }
        }
        var reported = Set<String>(), checked = Set<String>()
        func find(_ history: [String], _ name: String) -> [String]? {
            if let i = history.firstIndex(of: name) { return Array(history[i...]) + [name] }
            if checked.contains(name) || acyclic.contains(name) { return nil }
            let newHistory = history + [name]
            for pre in ruleset.promotions[name]?.prerequisites ?? [] {
                guard ruleset.promotions[pre] != nil else { continue }
                if let c = find(newHistory, pre) { return c }
            }
            checked.insert(name)
            return nil
        }
        for p in promos where !acyclic.contains(p.name) && !reported.contains(p.name) {
            guard let cycle = find([], p.name) else { continue }
            reported.formUnion(cycle)
            add("Circular Reference in Promotions: " + cycle.joined(separator: "→"), .Warning,
                UniqueHolder(name: p.name, target: .promotion, origin: ruleset.origin("UnitPromotions", p.name), uniques: p.uniques))
        }
    }
    /// BaseRulesetValidator.checkEventCircularTriggers (:220-255): from every event, the chains of "Triggers a [event] event"
    /// of the choices an AI can take (not weighted to nothing, not for human players only) - a chain that comes back to an
    /// event it passed is a Warning on that event; a branch point hands each branch its own copy of the history
    private mutating func checkEventCircularTriggers() {
        let civFilter = RulesetValidator.typePattern("ConditionalCivFilter")
        func humanOnly(_ u: Unique) -> Bool { u.pattern == civFilter && u.param(0) == "Human player" }
        func aiOnly(_ u: Unique) -> Bool { u.pattern == civFilter && u.param(0) == "AI player" }
        func unreachable(_ c: EventChoiceDef) -> Bool {
            var weight: Float = 1
            for u in RulesetValidator.objects(c.uniques, "AiChoiceWeight") where u.conditionals.isEmpty {
                weight *= (1 + (Float(u.param(0)) ?? 0) / 100)
            }
            if weight <= 0 { return true }
            if RulesetValidator.objects(c.uniques, "OnlyAvailable").contains(where: { $0.conditionals.contains(where: humanOnly) }) { return true }
            if RulesetValidator.objects(c.uniques, "Unavailable").contains(where: { $0.conditionals.count == 1 && aiOnly($0.conditionals[0]) }) { return true }
            return false
        }
        let events = Dictionary(ruleset.events.map { ($0.name, $0) }, uniquingKeysWith: { _, b in b })
        final class History { var names: [String] = []; var set = Set<String>(); init() {}; init(_ o: History) { names = o.names; set = o.set } }
        func check(_ history: History, _ name: String, _ level: Int) {
            if history.set.contains(name) {
                // Kotlin hashSetOf's joinToString: the names in the HashSet's order (JavaHash1Set mirrors it)
                let order = javaHashMapOrder(history.names)
                add("Circular trigger in Events: " + order.joined(separator: "→") + "→\(name) - will cause an infinite loop for AI!", .Warning,
                    events[name].map { UniqueHolder(name: $0.name, target: .event, origin: ruleset.origin("Events", $0.name), uniques: $0.uniques) })
                return
            }
            if level > 99 { return }
            guard let event = events[name] else { return }
            let triggers = event.choices.filter { !unreachable($0) }.flatMap { c in RulesetValidator.objects(c.uniques, "TriggerEvent").filter { !$0.conditionals.contains(where: humanOnly) } }
            if triggers.isEmpty { return }
            history.names.append(name); history.set.insert(name)
            for t in triggers { check(triggers.count == 1 ? history : History(history), t.param(0), level + 1) }
        }
        for e in RulesetValidator.distinct(ruleset.events.map(\.name)) { check(History(), e, 0) }
    }
    // MARK: RulesetValidator's whole-ruleset checks

    /// One unique of Ruleset.allUniques (RulesetFile's getUniques, file by file): its text, its object's name and the
    /// heading Unique.getSourceNameForUser gives its sourceObjectType (Unique.kt:159-169; nil: no source object)
    private struct SourcedUnique { let unique: Unique; let sourceName: String; let source: String? }
    /// Ruleset.allUniques (Ruleset.kt:366) in RulesetFile order: Beliefs, Buildings, Eras, Nations, Policies (Ruleset.policies,
    /// branches among them), Techs, Terrains, Tutorials, TileImprovements, TileResources, Units, UnitPromotions,
    /// UnitNameGroups, UnitTypes, VictoryTypes, CityStateTypes (ally, friend bonuses, own uniques), Personalities, Events
    /// (the events, then their choices), GlobalUniques, ModOptions, Speeds, Ruins
    private var allUniques: [SourcedUnique] {
        let rs = ruleset
        var out: [SourcedUnique] = []
        func add(_ uniques: [String], _ name: String, _ source: String?) { out += uniques.map { SourcedUnique(unique: Unique($0), sourceName: name, source: source) } }
        for b in rs.beliefList { add(b.uniques, b.name, ["Founder", "Enhancer"].contains(b.type) ? "FounderBelief" : "FollowerBelief") }
        for b in rs.buildingOrder.compactMap({ rs.buildings[$0] }) { add(b.uniques, b.name, b.isInternationalProject ? "International Projects" : b.isAnyWonder ? "Wonders" : "Buildings") }
        for e in rs.eras { add(e.uniques, e.name, "Era") }
        for n in rs.nationOrder.compactMap({ rs.nations[$0] }) { add(n.uniques, n.name, "Nation") }
        let branchByName = Dictionary(rs.policyBranches.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
        for name in rs.policyOrder {
            if let p = rs.policies[name] { add(p.uniques, p.name, "Policies") } else if let b = branchByName[name] { add(b.uniques, b.name, "Policies") }
        }
        for t in RulesetValidator.distinct(rs.techColumns.flatMap { $0.techs.map(\.name) }).compactMap({ rs.techs[$0] }) { add(t.uniques, t.name, "Tech") }
        for t in rs.terrainOrder.compactMap({ rs.terrains[$0] }) { add(t.uniques, t.name, "Terrain") }
        for t in tutorials { add(t.def.uniques, t.def.name, "Tutorial") }
        for i in rs.improvementOrder.compactMap({ rs.improvements[$0] }) { add(i.uniques, i.name, "Improvement") }
        for r in rs.resourceOrder.compactMap({ rs.resources[$0] }) { add(r.uniques, r.name, "Resource") }
        for u in rs.unitOrder.compactMap({ rs.units[$0] }) { add(u.uniques, u.name, "Unit") }
        for p in rs.promotionOrder { add(p.uniques, p.name, "Promotion") }
        for g in rs.unitNameGroupList { add(g.uniques, g.name, "EventChoice") }
        for t in rs.unitTypeOrder.compactMap({ rs.unitTypes[$0] }) { add(t.uniques, t.name, "UnitType") }
        for v in Ruleset.uncivNamedOrder(rs.victories, \.name) { add(v.uniques, v.name, "Victory") }
        for c in rs.cityStateTypeOrder.compactMap({ rs.cityStateTypes[$0] }) {
            add(uniqueMapOrder(c.allyBonusUniques) + uniqueMapOrder(c.friendBonusUniques) + c.uniques, c.name, "City-States")
        }
        for p in rs.personalityOrder.compactMap({ rs.personalities[$0] }) { add(p.uniques, p.name, "Personality") }
        for e in rs.events { add(e.uniques, e.name, "Event") }
        for e in rs.events { for c in e.choices { add(c.uniques, c.name, "EventChoice") } }
        add(rs.globalUniques.map(\.text), rs.globalUniquesName, "GlobalUniques")
        add(rs.modOptionUniques.map(\.text), "", "ModOptions")
        for s in rs.speeds { add(s.uniques, s.name, "Speed") }
        for r in rs.ruins { add(r.uniques, r.name, "Ruins") }
        return out
    }
    /// UniqueMap.getAllUniques (UniqueMap.kt:146): the lists of its HashMap by placeholder text, in that HashMap's order,
    /// each list in the file's order
    private func uniqueMapOrder(_ texts: [String]) -> [String] {
        var groups: [String: [String]] = [:], keys: [String] = []
        for t in texts { let p = Unique(t).pattern; if groups[p] == nil { keys.append(p) }; groups[p, default: []].append(t) }
        return javaHashMapOrder(keys).flatMap { groups[$0] ?? [] }
    }

    /// Unciv Building.matchesFilter without a state (Building.kt:509-535): its name, what it replaces, the wonder kinds,
    /// the techs it needs (their name or era), a stat it yields, or a tag unique of it that holds in GameContext.EmptyState
    private func buildingMatchesFilter(_ b: BuildingDef, _ filter: String) -> Bool {
        MultiFilter.multiFilter(filter) { f in
            switch f {
            case "all", "All": return true
            case "Building", "Buildings": return !b.isAnyWonder
            case "Wonder", "Wonders": return b.isWonder || b.isNationalWonder
            case "National Wonder", "National": return b.isNationalWonder
            case "World Wonder", "World": return b.isWonder
            case "International Project": return b.isInternationalProject
            default: break
            }
            if f == b.name || f == b.replaces { return true }
            for t in RulesetValidator.requiredTechs(b.requiredTech, b.uniques) {
                guard let tech = ruleset.techs[t] else { continue }
                if f == tech.name || f == tech.era || RulesetValidator.hasTagInEmptyState(tech.uniques, f) { return true }
            }
            if GameState.statNames.contains(f) && b.stats[f] > 0 { return true }
            return RulesetValidator.hasTagInEmptyState(b.uniques, f)
        }
    }
    /// UniqueMap.hasMatchingTagUnique(tag, EmptyState): a unique whose placeholder text is the tag and whose modifiers hold there
    private static func hasTagInEmptyState(_ uniques: [String], _ tag: String) -> Bool {
        uniques.map(Unique.init).contains { $0.pattern == tag && $0.conditionals.allSatisfy(UniqueParameterChecker.emptyStateHolds) }
    }

    /// RulesetValidator.checkFreeBuildingPossibleRecursions (:859-905): a building that a "Gain a free [building] [cityFilter]"
    /// somewhere grants and that a "Remove [buildingFilter] [cityFilter]" somewhere may remove - WarningOptionsOnly, with
    /// the building and the first grant as source (their "Suppress warning"s apply)
    private mutating func checkFreeBuildingPossibleRecursions() {
        let all = allUniques
        func index(_ typeName: String) -> (keys: [String], map: [String: [SourcedUnique]]) {
            let pattern = RulesetValidator.typePattern(typeName)
            var keys: [String] = [], map: [String: [SourcedUnique]] = [:]
            for u in all where u.unique.pattern == pattern {
                let k = u.unique.param(0)
                if map[k] == nil { keys.append(k) }
                map[k, default: []].append(u)
            }
            return (keys, map)
        }
        let grants = index("GainFreeBuildings"), removals = index("RemoveBuilding")
        var recursionKeys: [String] = [], recursions: [String: [SourcedUnique]] = [:]
        for name in grants.keys {
            guard let b = ruleset.buildings[name] else { continue }
            for filter in removals.keys {
                for r in removals.map[filter] ?? [] where buildingMatchesFilter(b, filter) {
                    if recursions[name] == nil { recursionKeys.append(name) }
                    recursions[name, default: []].append(r)
                }
            }
        }
        let suppressorKey = "is both granted free and could possibly be removed by triggers"
        for name in recursionKeys {
            let granting = grants.map[name] ?? []
            let text = "Building \"\(name)\" \(suppressorKey).\n"
                + "This can lead to infinite recursion if care is not taken that conditionals are mutually exclusive.\n"
                + "Grants: \(displayUniques(granting)),\n"
                + "Possible removals: \(displayUniques(recursions[name] ?? []))\n"
                + "If you're *SURE* this is safe, add the unique \"Suppress warning [\(suppressorKey)]\" to the building."
            let b = ruleset.buildings[name]
            add(text, .WarningOptionsOnly, b.map { UniqueHolder(name: $0.name, target: $0.uniqueTargetType, origin: ruleset.origin("Buildings", $0.name), uniques: $0.uniques) },
                granting.first?.unique)
        }
    }
    /// The displayUniques of checkFreeBuildingPossibleRecursions: `"<text>"`, then ` on <source heading> "<object name>"`
    private func displayUniques(_ list: [SourcedUnique]) -> String {
        list.map { u in "\"\(u.unique.text)\"" + (u.source.map { " on \($0) \"\(u.sourceName)\"" } ?? "") }.joined(separator: ", ")
    }

    /// One tutorial of the checked ruleset (Ruleset.tutorials) and the ruleset it was read into (its originRuleset)
    private struct SourcedTutorial { let def: Ruleset.TutorialDef; let origin: String }
    /// Ruleset.tutorials: a base ruleset (a shipped one, a base ruleset mod) reads the global Tutorials.json first, then its
    /// own (Ruleset.kt:543-556) - an extension mod only its own; a combined ruleset has its base's, then each mod's own
    /// (Ruleset.add's putAll: a name already there keeps its place, takes the new value). Each entry's origin the
    /// ruleset that read it.
    private var tutorials: [SourcedTutorial] {
        func own(_ mod: String) -> [Ruleset.TutorialDef] {
            guard let url = Ruleset.modFileURL(Ruleset.modsDirectory.appendingPathComponent(mod), "Tutorials"),
                  let raw = try? Data(contentsOf: url), let cleaned = Ruleset.cleanModJSON(raw),
                  let list = try? JSONDecoder().decode([Ruleset.TutorialDef].self, from: cleaned) else { return [] }
            return list
        }
        func read(_ name: String, isBase: Bool) -> [SourcedTutorial] {
            var list = isBase ? Ruleset.tutorials : []
            if !Ruleset.builtinBaseRulesets.contains(name) { list += own(name) }
            return list.map { SourcedTutorial(def: $0, origin: name) }
        }
        var entries: [SourcedTutorial]
        if !checkFiles, let base = rulesetModNames.first {
            entries = read(base, isBase: true)
            for m in rulesetModNames.dropFirst() { entries += read(m, isBase: false) }
        } else {
            entries = read(modName.isEmpty ? Ruleset.currentBaseRuleset : modName, isBase: rulesetSpecific)
        }
        return Ruleset.uncivNamedOrder(entries, \.def.name)
    }

    /// RulesetValidator.addTranslationNameCollisionWarnings (:544-608): Ruleset.allNames - every non-empty name of the
    /// ruleset's objects, the nations' leader, city and spy names, the religions and the unit name groups' names, each with
    /// its source (the object's class, or the field) and origin ruleset - grouped by name; a name of two or more sources is an
    /// OK line, unless all its origins are one shipped ruleset, or its sources are a known benign pair from shipped rulesets
    /// only. The lines by name, the sources sorted (Kotlin String order).
    private mutating func addTranslationNameCollisionWarnings() {
        let rs = ruleset
        let combined = !checkFiles
        // RulesetName.findOrigin for an INamed that is no IRulesetObject: the named ruleset itself, or the last of a combined
        // ruleset's components that has the name - a base ruleset mod's Vanilla fallbacks are its own there
        let ownName = modName.isEmpty ? Ruleset.currentBaseRuleset : modName
        func origin(_ file: String, _ name: String, rulesetObject: Bool) -> String {
            if !combined && !rulesetObject { return ownName }
            let o = rs.origin(file, name)
            if !rulesetObject, o == Ruleset.vanillaRulesetName, let base = rulesetModNames.first, base != o { return base }
            return o.isEmpty ? ownName : o
        }
        var names: [(name: String, source: String, origin: String)] = []
        func put(_ name: String, _ source: String, _ origin: String) { if !name.isEmpty { names.append((name, source, origin)) } }
        for b in rs.beliefList { put(b.name, "Belief", origin("Beliefs", b.name, rulesetObject: true)) }
        for b in rs.buildingOrder { put(b, "Building", origin("Buildings", b, rulesetObject: true)) }
        for e in rs.eras { put(e.name, "Era", origin("Eras", e.name, rulesetObject: true)) }
        for r in rs.religionNames { put(r, "Religion", combined ? "" : ownName) }
        for n in rs.nationOrder.compactMap({ rs.nations[$0] }) {
            let o = origin("Nations", n.name, rulesetObject: true)
            put(n.name, "Nation", o)
            put(n.leaderName ?? "", "Nation.leaderName", o)
            for c in n.cities { put(c, "Nation.cities", o) }
            for s in n.spyNames { put(s, "Nation.spyNames", o) }
        }
        let branchNames = Set(rs.policyBranches.map(\.name))
        for p in rs.policyOrder { put(p, branchNames.contains(p) && rs.policies[p] == nil ? "PolicyBranch" : "Policy", origin("Policies", p, rulesetObject: true)) }
        for t in rs.techOrder { put(t, "Technology", origin("Techs", t, rulesetObject: true)) }
        for t in rs.terrainOrder { put(t, "Terrain", origin("Terrains", t, rulesetObject: true)) }
        for t in tutorials { put(t.def.name, "Tutorial", t.origin) }
        for i in rs.improvementOrder { put(i, "TileImprovement", origin("TileImprovements", i, rulesetObject: true)) }
        for r in rs.resourceOrder { put(r, "TileResource", origin("TileResources", r, rulesetObject: true)) }
        for s in rs.specialistOrder { put(s, "Specialist", origin("Specialists", s, rulesetObject: false)) }
        for u in rs.unitOrder { put(u, "BaseUnit", origin("Units", u, rulesetObject: true)) }
        for p in rs.promotionOrder { put(p.name, "Promotion", origin("UnitPromotions", p.name, rulesetObject: true)) }
        for g in rs.unitNameGroupList {
            let o = origin("UnitNameGroups", g.name, rulesetObject: true)
            put(g.name, "UnitNameGroup", o)
            for n in g.unitNames { put(n, "UnitNameGroup.unitNames", o) }
        }
        for t in rs.unitTypeOrder { put(t, "UnitType", origin("UnitTypes", t, rulesetObject: true)) }
        for v in rs.victories { put(v.name, "Victory", origin("VictoryTypes", v.name, rulesetObject: true)) }
        for c in rs.cityStateTypeOrder { put(c, "CityStateType", origin("CityStateTypes", c, rulesetObject: false)) }
        for p in rs.personalityOrder { put(p, "Personality", origin("Personalities", p, rulesetObject: true)) }
        for e in rs.events {
            put(e.name, "Event", origin("Events", e.name, rulesetObject: true))
            for c in e.choices { put(c.name, "EventChoice", origin("Events", e.name, rulesetObject: false)) }
        }
        put(combined ? "Global Uniques" : rs.globalUniquesName, "GlobalUniques", combined ? "" : ownName)
        for s in rs.speeds { put(s.name, "Speed", origin("Speeds", s.name, rulesetObject: true)) }
        for d in rs.difficulties { put(d.name, "Difficulty", origin("Difficulties", d.name, rulesetObject: false)) }
        for q in rs.quests { put(q.name, "Quest", origin("Quests", q.name, rulesetObject: false)) }
        for r in rs.ruins { put(r.name, "RuinReward", origin("Ruins", r.name, rulesetObject: true)) }

        let builtIn = Set(Ruleset.builtinBaseRulesets)
        let benign: Set<Set<String>> = [["BaseUnit", "UnitType"], ["BaseUnit", "Difficulty"], ["BaseUnit", "Difficulty", "Tutorial"],
                                        ["BaseUnit", "UnitNameGroup"], ["Personality", "UnitNameGroup.unitNames"], ["Personality", "Nation.leaderName"],
                                        ["Specialist", "UnitNameGroup"]]
        var groups: [String: [(source: String, origin: String)]] = [:]
        for n in names { groups[n.name, default: []].append((n.source, n.origin)) }
        for name in groups.keys.sorted(by: { $0.utf16.lexicographicallyPrecedes($1.utf16) }) {
            let entries = groups[name] ?? []
            let sources = Set(entries.map(\.source))
            guard sources.count >= 2 else { continue }
            let origins = entries.map(\.origin)
            if !origins.contains(where: \.isEmpty), Set(origins).count == 1, builtIn.contains(origins[0]) { continue }
            if benign.contains(sources) && origins.allSatisfy({ builtIn.contains($0) }) { continue }
            let sorted = sources.sorted { $0.utf16.lexicographicallyPrecedes($1.utf16) }
            add("The name \"\(name)\" is used by several ruleset entries (\(sorted.joined(separator: ", "))) and may cause translation problems.", .OK)
        }
    }

    /// RulesetValidator.addEmptyNamesErrors (:610-616): every object of Ruleset.allRulesetObjects but an EventChoice whose
    /// name is empty - an Error naming its class and origin ruleset
    private mutating func addEmptyNamesErrors() {
        let rs = ruleset
        var empty: [(cls: String, file: String, target: UniqueTargetType, uniques: [String])] = []
        for b in rs.beliefList where b.name.isEmpty { empty.append(("Belief", "Beliefs", ["Founder", "Enhancer"].contains(b.type) ? .founderBelief : .followerBelief, b.uniques)) }
        for b in rs.buildingOrder.compactMap({ rs.buildings[$0] }) where b.name.isEmpty { empty.append(("Building", "Buildings", b.uniqueTargetType, b.uniques)) }
        for e in rs.eras where e.name.isEmpty { empty.append(("Era", "Eras", .era, e.uniques)) }
        for n in rs.nationOrder.compactMap({ rs.nations[$0] }) where n.name.isEmpty { empty.append(("Nation", "Nations", .nation, n.uniques)) }
        for t in rs.techOrder.compactMap({ rs.techs[$0] }) where t.name.isEmpty { empty.append(("Technology", "Techs", .tech, t.uniques)) }
        for t in rs.terrainOrder.compactMap({ rs.terrains[$0] }) where t.name.isEmpty { empty.append(("Terrain", "Terrains", .terrain, t.uniques)) }
        for i in rs.improvementOrder.compactMap({ rs.improvements[$0] }) where i.name.isEmpty { empty.append(("TileImprovement", "TileImprovements", .improvement, i.uniques)) }
        for r in rs.resourceOrder.compactMap({ rs.resources[$0] }) where r.name.isEmpty { empty.append(("TileResource", "TileResources", .resource, r.uniques)) }
        for u in rs.unitOrder.compactMap({ rs.units[$0] }) where u.name.isEmpty { empty.append(("BaseUnit", "Units", .unit, u.uniques)) }
        for p in rs.promotionOrder where p.name.isEmpty { empty.append(("Promotion", "UnitPromotions", .promotion, p.uniques)) }
        for t in rs.unitTypeOrder.compactMap({ rs.unitTypes[$0] }) where t.name.isEmpty { empty.append(("UnitType", "UnitTypes", .unitType, t.uniques)) }
        for v in rs.victories where v.name.isEmpty { empty.append(("Victory", "VictoryTypes", .victory, v.uniques)) }
        for p in rs.personalityOrder.compactMap({ rs.personalities[$0] }) where p.name.isEmpty { empty.append(("Personality", "Personalities", .personality, p.uniques)) }
        for e in rs.events where e.name.isEmpty { empty.append(("Event", "Events", .event, e.uniques)) }
        for s in rs.speeds where s.name.isEmpty { empty.append(("Speed", "Speeds", .speed, s.uniques)) }
        for r in rs.ruins where r.name.isEmpty { empty.append(("RuinReward", "Ruins", .ruins, r.uniques)) }
        for e in empty {
            let origin = rs.origin(e.file, "")
            add("There's a \(e.cls) with an empty name in \(origin)", .Error, UniqueHolder(name: "", target: e.target, origin: origin, uniques: e.uniques))
        }
    }

    /// RulesetValidator.checkMisplacedJsonFiles (:709-717): a json in the mod's root folder (Atlases.json and the like aside)
    private mutating func checkMisplacedJsonFiles(_ root: URL) {
        for f in (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? [] where f.hasSuffix("json") && !f.hasPrefix("Atlas") {
            add("File \(f) is located in the root folder - it should be moved to a 'jsons' folder")
        }
    }
    /// RulesetValidator.checkMisspelledFolders (:692-707): a folder of the mod's root that is no known one but close to one
    private mutating func checkMisspelledFolders(_ root: URL) {
        let known = ["jsons", "maps", "sounds", "Images", "fonts"]
        for f in (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? [] where RulesetValidator.isDirectory(root.appendingPathComponent(f)) && !known.contains(f) {
            let possible = known.filter { TextSimilarity.relativeTextDistance($0, f) <= UniqueTypeInfo.misspellingThreshold }
            if !possible.isEmpty { add("Folder \"\(f)\" is probably a misspelling of " + possible.joined(separator: "/"), .OK) }
        }
    }
    /// RulesetValidator.checkImagesFolders (:719-746): in each "Images…" child of the mod's root, a file (no subfolder) or a
    /// folder of a name close to a known image folder's - "mods/<mod>/<Images folder>" as libGDX's FileHandle prints it
    private mutating func checkImagesFolders(_ root: URL) {
        let known = ["Unit", "Building", "Tech", "Resource", "Improvement", "UnitPromotion", "Unique", "Nation", "Religion", "UnitAction"]
            .flatMap { [$0 + "Icons", $0 + "Portraits"] }
            + ["CityStateIcons", "PolicyBranchIcons", "PolicyIcons", "OtherIcons", "EmojiIcons", "StatIcons", "TileIcons", "TileSets"]
        for folder in (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? [] where folder.hasPrefix("Images") {
            let dir = root.appendingPathComponent(folder)
            for child in (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? [] {
                if !RulesetValidator.isDirectory(dir.appendingPathComponent(child)) {
                    add("File \"mods/\(modName)/\(folder)/\(child)\" is misplaced - Images folders should not contain any files directly - only subfolders", .OK)
                } else if !known.contains(child) {
                    let possible = known.filter { TextSimilarity.relativeTextDistance($0, child) <= UniqueTypeInfo.misspellingThreshold }
                    if !possible.isEmpty { add("Folder \"mods/\(modName)/\(folder)/\(child)\" is probably a misspelling of " + possible.joined(separator: "/"), .OK) }
                }
            }
        }
    }
    /// AtlasPreview.loadSingleRuleset (AtlasPreview.kt:42-66) for a mod folder: the atlases Atlases.json names ("game" too
    /// when it does not, for backwards compatibility), each one's region names - "Atlases.json is empty" (Warning), a named
    /// atlas missing (Error) with the files of its Images folder that are no png (WarningOptionsOnly) or no image
    /// (Error), an atlas without regions (Error)
    private mutating func readAtlases(_ root: URL) -> [String] {
        let control = root.appendingPathComponent("Atlases.json")
        let controlExists = FileManager.default.fileExists(atPath: control.path)
        var fileNames: [String] = []
        if controlExists {
            fileNames = RulesetValidator.lenientStringArray((try? String(contentsOf: control, encoding: .utf8)) ?? "")
            if fileNames.isEmpty { add("Atlases.json is empty", .Warning) }
        }
        let backwards = !fileNames.contains("game")
        if backwards { fileNames.append("game") }
        var regions: [String] = []
        var seen = Set<String>()
        for name in fileNames where seen.insert(name).inserted {
            let file = root.appendingPathComponent("\(name).atlas")
            guard let text = try? String(contentsOf: file, encoding: .utf8) else {
                if controlExists && (name != "game" || !backwards) { logMissingAtlas(name, root) }
                continue
            }
            let found = RulesetValidator.atlasRegionNames(text)
            if found.isEmpty { add("\(name).atlas contains no textures") }
            regions += found
        }
        return regions
    }
    /// RulesetValidator.checkCivilopediaText (:847-857): each line of every object's civilopediaText (Ruleset.
    /// allICivilopediaText: allRulesetObjects, RulesetFile's order) that FormattedLine.unsupportedReasons finds fault with -
    /// "(<class>) <name>'s civilopediaText line <n>: <reason>", WarningOptionsOnly, the object as source
    private mutating func checkCivilopediaText(textureNames: Set<String>, mods: [String]) {
        let rs = ruleset
        var objects: [(cls: String, name: String, lines: [CivilopediaLine], holder: UniqueHolder)] = []
        func put(_ cls: String, _ name: String, _ lines: [CivilopediaLine], _ target: UniqueTargetType, _ file: String, _ uniques: [String]) {
            if !lines.isEmpty { objects.append((cls, name, lines, UniqueHolder(name: name, target: target, origin: rs.origin(file, name), uniques: uniques))) }
        }
        for b in rs.beliefList { put("Belief", b.name, b.civilopediaText, ["Founder", "Enhancer"].contains(b.type) ? .founderBelief : .followerBelief, "Beliefs", b.uniques) }
        for b in rs.buildingOrder.compactMap({ rs.buildings[$0] }) { put("Building", b.name, b.civilopediaText, b.uniqueTargetType, "Buildings", b.uniques) }
        for e in rs.eras { put("Era", e.name, e.civilopediaText, .era, "Eras", e.uniques) }
        for n in rs.nationOrder.compactMap({ rs.nations[$0] }) { put("Nation", n.name, n.civilopediaText, .nation, "Nations", n.uniques) }
        let branchByName = Dictionary(rs.policyBranches.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
        for name in rs.policyOrder {
            if let p = rs.policies[name] { put("Policy", p.name, p.civilopediaText, .policy, "Policies", p.uniques) }
            else if let b = branchByName[name] { put("PolicyBranch", b.name, b.civilopediaText, .policy, "Policies", b.uniques) }
        }
        for t in rs.techOrder.compactMap({ rs.techs[$0] }) { put("Technology", t.name, t.civilopediaText, .tech, "Techs", t.uniques) }
        for t in rs.terrainOrder.compactMap({ rs.terrains[$0] }) { put("Terrain", t.name, t.civilopediaText, .terrain, "Terrains", t.uniques) }
        for t in tutorials { put("Tutorial", t.def.name, t.def.civilopediaText, .tutorial, "Tutorials", t.def.uniques) }
        for i in rs.improvementOrder.compactMap({ rs.improvements[$0] }) { put("TileImprovement", i.name, i.civilopediaText, .improvement, "TileImprovements", i.uniques) }
        for r in rs.resourceOrder.compactMap({ rs.resources[$0] }) { put("TileResource", r.name, r.civilopediaText, .resource, "TileResources", r.uniques) }
        for u in rs.unitOrder.compactMap({ rs.units[$0] }) { put("BaseUnit", u.name, u.civilopediaText, .unit, "Units", u.uniques) }
        for p in rs.promotionOrder { put("Promotion", p.name, p.civilopediaText, .promotion, "UnitPromotions", p.uniques) }
        for g in rs.unitNameGroupList { put("UnitNameGroup", g.name, g.civilopediaText, .eventChoice, "UnitNameGroups", g.uniques) }
        for t in rs.unitTypeOrder.compactMap({ rs.unitTypes[$0] }) { put("UnitType", t.name, t.civilopediaText, .unitType, "UnitTypes", t.uniques) }
        for v in Ruleset.uncivNamedOrder(rs.victories, \.name) { put("Victory", v.name, v.civilopediaText, .victory, "VictoryTypes", v.uniques) }
        for p in rs.personalityOrder.compactMap({ rs.personalities[$0] }) { put("Personality", p.name, p.civilopediaText, .personality, "Personalities", p.uniques) }
        for e in rs.events { put("Event", e.name, e.civilopediaText, .event, "Events", e.uniques) }
        for e in rs.events { for c in e.choices { put("EventChoice", c.name, c.civilopediaText, .eventChoice, "Events", c.uniques) } }
        put("GlobalUniques", rs.globalUniquesName, rs.globalUniquesCivilopediaText, .globalUniques, "GlobalUniques", rs.globalUniques.map(\.text))
        for s in rs.speeds { put("Speed", s.name, s.civilopediaText, .speed, "Speeds", s.uniques) }
        for r in rs.ruins { put("RuinReward", r.name, r.civilopediaText, .ruins, "Ruins", r.uniques) }
        guard !objects.isEmpty else { return }
        // ImageGetter.imageExists (the game's atlases), findExternalImage (the mods' and the game's ExtraImages, "", ".png" or
        // ".jpg" added) and uncachedImageExists (the checked ruleset's atlases - and, as the desktop game packs them, its mods'
        // Images folders)
        var textures = textureNames.union(RulesetValidator.uncivTextures.textures)
        var extra = RulesetValidator.uncivTextures.extra
        for m in mods where !Ruleset.builtinBaseRulesets.contains(m) {
            let root = Ruleset.modsDirectory.appendingPathComponent(m)
            for folder in (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? [] where folder.hasPrefix("Images") {
                let dir = root.appendingPathComponent(folder)
                for f in Art.pngPaths(in: dir, recursive: true) { textures.insert((f as NSString).deletingPathExtension) }
            }
            let extraDir = root.appendingPathComponent("ExtraImages")
            if let walker = FileManager.default.enumerator(atPath: extraDir.path) { for case let f as String in walker { extra.insert(f) } }
        }
        func imageExists(_ name: String) -> Bool {
            textures.contains(name) || ["", ".png", ".jpg"].contains { extra.contains(name + $0) }
        }
        for o in objects {
            for (i, line) in o.lines.enumerated() {
                for reason in RulesetValidator.unsupportedReasons(line, imageExists) {
                    add("(\(o.cls)) \(o.name)'s civilopediaText line \(i + 1): \(reason)", .WarningOptionsOnly, o.holder)
                }
            }
        }
    }
    /// UncivTextureNames.txt: Unciv's own texture names and ExtraImages files
    private static let uncivTextures: (textures: Set<String>, extra: Set<String>) = {
        guard let url = Bundle.main.url(forResource: "UncivTextureNames", withExtension: "txt", subdirectory: "GameData"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return ([], []) }
        var t = Set<String>(), e = Set<String>()
        for l in text.components(separatedBy: "\n") where !l.isEmpty && !l.hasPrefix("#") {
            if l.hasPrefix("extra:") { e.insert(String(l.dropFirst(6))) } else { t.insert(l) }
        }
        return (t, e)
    }()
    /// libGDX Colors' names (Colors.get takes the uppercased color)
    private static let gdxColorNames: Set<String> = ["CLEAR", "CLEAR_WHITE", "BLACK", "WHITE", "LIGHT_GRAY", "GRAY", "DARK_GRAY", "BLUE", "NAVY", "ROYAL",
        "SLATE", "SKY", "CYAN", "TEAL", "GREEN", "CHARTREUSE", "LIME", "FOREST", "OLIVE", "YELLOW", "GOLD", "GOLDENROD", "ORANGE", "BROWN", "TAN",
        "FIREBRICK", "RED", "SCARLET", "CORAL", "SALMON", "PINK", "MAGENTA", "PURPLE", "VIOLET", "MAROON"]
    /// FormattedLine.unsupportedReasons (FormattedLine.kt:127-163)
    static func unsupportedReasons(_ l: CivilopediaLine, _ imageExists: (String) -> Bool) -> [String] {
        let link = l.link ?? "", icon = l.icon ?? "", extraImage = l.extraImage ?? ""
        func hasProtocol(_ s: String) -> Bool { s.hasPrefix("http://") || s.hasPrefix("https://") || s.hasPrefix("mailto:") }
        func isValidInternalLink(_ s: String) -> Bool { s.range(of: "^[^/]+/[^/]+$", options: .regularExpression) != nil }
        func isHex(_ s: String, _ start: Int, _ length: Int) -> Bool {
            let chars = Array(s)
            guard length > 0, start + length <= chars.count else { return false }
            return chars[start..<start + length].allSatisfy { $0.isNumber || ("a"..."f").contains($0) || ("A"..."F").contains($0) }
        }
        func colorParses(_ c: String) -> Bool {
            if c.first == "#" && isHex(c, 1, 3) { return true }
            return gdxColorNames.contains(c.uppercased())
        }
        let hasNormalContent = !l.text.isEmpty || !link.isEmpty || !icon.isEmpty || !l.color.isEmpty || l.size != nil || l.header != 0 || l.starred
        var out: [String] = []
        if hasNormalContent && l.separator { out.append("separator and other options are incompatible") }
        if !link.isEmpty && !(isValidInternalLink(link) || hasProtocol(link)) { out.append("link is invalid - use internal category/name format or a https:// URL") }
        if !icon.isEmpty && !isValidInternalLink(link) { out.append("icon is invalid - use internal category/name format") }
        if l.header != 0 && l.size != nil { out.append("use either size or header but not both") }
        if !(0...8).contains(l.header) { out.append("header should be in the range 1..8") }
        if let size = l.size, !(1...100).contains(size) { out.append("size is out of sensible range") }
        if !(0...100).contains(l.indent) { out.append("indent is out of sensible range") }
        if !l.color.isEmpty {
            let textToDisplay = l.text.isEmpty && hasProtocol(link) ? link : l.text
            if !colorParses(l.color) { out.append("unknown color \"\(l.color)\"") }
            else if l.text.isEmpty && textToDisplay.isEmpty && !l.starred && !l.separator { out.append("color set but nothing to apply it to") }
        }
        if l.iconCrossed && link.isEmpty && icon.isEmpty { out.append("iconCrossed set without icon or link") }
        if !extraImage.isEmpty {
            if hasNormalContent || l.separator { out.append("extraImage and other options except imageSize are incompatible") }
            if !imageExists(extraImage) { out.append("extraImage not found as either atlas texture or in ExtraImages folder") }
        }
        if l.imageSize != nil && extraImage.isEmpty { out.append("imageSize is only valid for an extraImage") }
        return out
    }
    /// A json array of strings as libGDX's lenient JsonReader takes it - quoted or not (`[game]`, `["game"]`), on one line or
    /// several
    static func lenientStringArray(_ text: String) -> [String] {
        var t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.hasPrefix("[") else { return [] }
        t.removeFirst()
        if t.hasSuffix("]") { t.removeLast() }
        return t.components(separatedBy: CharacterSet(charactersIn: ",\n\r"))
            .map { $0.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\"")) }
            .filter { !$0.isEmpty }
    }
    /// libGDX TextureAtlasData's region names: the unindented lines that are neither a page's image file nor a "key: value"
    /// field (both the old and the 1.10 atlas format)
    static func atlasRegionNames(_ text: String) -> [String] {
        let imageSuffixes = [".png", ".jpg", ".jpeg"]
        return text.components(separatedBy: .newlines).compactMap { line in
            let l = line.trimmingCharacters(in: CharacterSet(charactersIn: "\r"))
            guard let first = l.first, first != " ", first != "\t", !l.contains(":") else { return nil }
            let t = l.trimmingCharacters(in: .whitespaces)
            if t.isEmpty || imageSuffixes.contains(where: { t.lowercased().hasSuffix($0) }) { return nil }
            return t
        }
    }
    /// AtlasPreview.logMissingAtlas (AtlasPreview.kt:86-110)
    private mutating func logMissingAtlas(_ name: String, _ root: URL) {
        add("Atlases.json contains \"\(name)\" but there is no corresponding atlas file.")
        let folderName = name == "game" ? "Images" : "Images.\(name)"
        let images = root.appendingPathComponent(folderName)
        guard RulesetValidator.isDirectory(images), let walker = FileManager.default.enumerator(at: images, includingPropertiesForKeys: [.isDirectoryKey, .isHiddenKey]) else { return }
        for case let file as URL in walker {
            let values = try? file.resourceValues(forKeys: [.isDirectoryKey, .isHiddenKey])
            if values?.isDirectory == true || values?.isHidden == true { continue }
            let relative = String(file.path.dropFirst(root.path.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            if file.pathExtension != "png" {
                add("\(folderName) contains \(relative) which does not have the png extension", .WarningOptionsOnly)
                continue
            }
            if UIImage(contentsOfFile: file.path) == nil { add("Cannot load \(relative): unreadable image") }
        }
    }
    /// RulesetValidator.checkTilesetSanity (:779-834) for a mod folder: its jsons/TileSets configs (each a parseable json),
    /// the tilesets its atlases draw (TileSets/<name>/..., unit art aside), and the fallbacks they name
    private mutating func checkTilesetSanity(_ root: URL, _ textureNames: [String]) {
        let folder = root.appendingPathComponent("jsons/TileSets")
        guard FileManager.default.fileExists(atPath: folder.path) else { return }
        var configs: [String] = [], fallbacks: [String] = [], bad = false
        for f in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] {
            let url = folder.appendingPathComponent(f)
            if RulesetValidator.isDirectory(url) || url.pathExtension != "json" { bad = true; continue }
            guard let raw = try? Data(contentsOf: url), let obj = (try? JSONSerialization.jsonObject(with: Ruleset.cleanModJSON(raw) ?? raw)) as? [String: Any] else {
                add("Tileset config '\(f)' cannot be loaded (unparseable json)", .Warning)
                continue
            }
            let base = (f as NSString).deletingPathExtension
            let name = base.hasSuffix("Config") ? String(base.dropLast("Config".count)) : base
            if !configs.contains(name) { configs.append(name) }
            if let fb = obj["fallbackTileSet"] as? String, !fb.isEmpty, !fallbacks.contains(fb) { fallbacks.append(fb) }
        }
        if bad { add("The Mod tileset config folder contains non-json files or subdirectories", .Warning) }
        if configs.isEmpty { add("The Mod tileset config folder contains no json files", .Warning) }
        var atlasTilesets: [String] = []
        for t in textureNames where t.hasPrefix("TileSets/") && !t.contains("/Units/") {
            let parts = t.components(separatedBy: "/")
            if parts.count > 1, !atlasTilesets.contains(parts[1]) { atlasTilesets.append(parts[1]) }
        }
        let configOnly = configs.filter { !atlasTilesets.contains($0) }
        if !configOnly.isEmpty { add("Mod has no graphics for configured tilesets: " + configOnly.joined(separator: ", "), .Warning) }
        let atlasOnly = atlasTilesets.filter { !configs.contains($0) }
        if !atlasOnly.isEmpty { add("Mod has no configuration for tileset graphics: " + atlasOnly.joined(separator: ", "), .Warning) }
        // TileSetCache.keys: the shipped tilesets and every installed mod's configured ones
        var known: Set<String> = ["FantasyHex", "HexaRealm", "Minimal"]
        for mod in (try? FileManager.default.contentsOfDirectory(atPath: Ruleset.modsDirectory.path)) ?? [] {
            let dir = Ruleset.modsDirectory.appendingPathComponent(mod).appendingPathComponent("jsons/TileSets")
            for f in (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? [] where f.hasSuffix(".json") {
                let base = (f as NSString).deletingPathExtension
                known.insert(base.hasSuffix("Config") ? String(base.dropLast("Config".count)) : base)
            }
        }
        let unknown = fallbacks.filter { !known.contains($0) }
        if !unknown.isEmpty { add("Fallback tileset invalid: " + unknown.joined(separator: ", "), .Warning) }
    }
    private static func isDirectory(_ url: URL) -> Bool {
        var dir: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &dir) && dir.boolValue
    }

    /// Unciv MilestoneType (Victory.kt:23-36): the type's text whose placeholder text a milestone's is (Milestone.type)
    private static let milestoneTypeTexts = ["Build [building]", "Anyone should build [building]", "Add all [comment] in capital",
        "Destroy all players", "Capture all capitals", "Complete [amount] Policy branches", "Become the world religion",
        "Win diplomatic vote", "Have highest score after max turns", "Have more [countable] than each player's [countable]",
        "Have at least [amount] [countable]"]
    private static let milestonePatterns = milestoneTypeTexts.map { (Unique($0).pattern, $0) }
    private static func milestoneType(_ milestone: String) -> String? {
        let p = Unique(milestone).pattern
        return milestonePatterns.first { $0.0 == p }?.1
    }
    /// Kotlin String.toIntOrNull: an optional sign and decimal digits, in Int range
    private static func kotlinToIntOrNull(_ s: String) -> Int32? {
        guard !s.isEmpty, s != "+", s != "-", s.dropFirst(s.first == "-" || s.first == "+" ? 1 : 0).allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return Int32(s)
    }
    /// Kotlin Float.toString of a value read as Float (the year interval of a turn increment)
    private static func kotlinFloat(_ v: Double) -> String { UncivSave.javaFloatString(Float(v)) }

    /// The names in their first order, each once (a LinkedHashMap's keys)
    private static func distinct(_ names: [String]) -> [String] { var seen = Set<String>(); return names.filter { seen.insert($0).inserted } }
    /// The name an extension mod's own GlobalUniques.json gives its GlobalUniques - Unciv's mod read alone, as the mod check
    /// without a base holds it - "Global Uniques" by default
    private static func ownGlobalUniquesName(_ mod: String) -> String {
        guard let url = Ruleset.modFileURL(Ruleset.modsDirectory.appendingPathComponent(mod), "GlobalUniques"),
              let raw = try? Data(contentsOf: url), let cleaned = Ruleset.cleanModJSON(raw),
              let def = try? JSONDecoder().decode(GlobalUniquesDef.self, from: cleaned) else { return "Global Uniques" }
        return def.name
    }
    /// libGDX Color as checkContrasts reads it: Float channels, clamped to 0...1 (Color's constructor and lerp clamp)
    struct ContrastColor {
        var r: Float, g: Float, b: Float
        init(r: Float, g: Float, b: Float) { self.r = min(max(r, 0), 1); self.g = min(max(g, 0), 1); self.b = min(max(b, 0), 1) }
        /// colorFromRGB (Scene2dExtensions.kt:101-104): each number / 255f
        init(rgb: [Int]) { self.init(r: Float(rgb[0]) / 255, g: Float(rgb[1]) / 255, b: Float(rgb[2]) / 255) }
        /// ImageGetter.CHARCOAL, Color(0x111111FF) (ImageGetter.kt:42)
        static let charcoal = ContrastColor(r: Float(0x11) / 255, g: Float(0x11) / 255, b: Float(0x11) / 255)
        static let white = ContrastColor(r: 1, g: 1, b: 1)
        /// Color.getRelativeLuminance (Scene2dExtensions.kt:593-604): each Float channel read as a Double
        var relativeLuminance: Double {
            func channel(_ c: Float) -> Double { Double(c) < 0.03928 ? Double(c) / 12.92 : pow((Double(c) + 0.055) / 1.055, 2.4) }
            return 0.2126 * channel(r) + 0.7152 * channel(g) + 0.0722 * channel(b)
        }
        /// Color.lerp (libGDX): `r += t * (target.r - r)` per channel in Float, then clamped
        func lerp(_ target: ContrastColor, _ t: Float) -> ContrastColor {
            ContrastColor(r: r + t * (target.r - r), g: g + t * (target.g - g), b: b + t * (target.b - b))
        }
        /// getContrastRatio (Scene2dExtensions.kt:608-615)
        static func contrastRatio(_ a: ContrastColor, _ b: ContrastColor) -> Double {
            let la = a.relativeLuminance, lb = b.relativeLuminance
            return la > lb ? (la + 0.05) / (lb + 0.05) : (lb + 0.05) / (la + 0.05)
        }
    }
    /// Unciv RulesetValidator.checkContrasts (RulesetValidator.kt:629-645): a WCAG contrast ratio below 3 is a WarningOptionsOnly
    /// line on its object, with getSuggestedColors' (:650-672): both colours moved 5% at a time (up to ten steps) away from
    /// each other - the brighter towards white, the other towards CHARCOAL - until the ratio is above 3, printed as
    /// `(channel * 255).toInt()`. Unciv throws when ten steps do not reach it (getErrorList then reports that exception alone);
    /// ours keeps the Error line it would start with.
    private mutating func checkContrasts(_ inner: ContrastColor, _ outer: ContrastColor, _ holder: UniqueHolder) {
        guard ContrastColor.contrastRatio(inner, outer) < 3 else { return }
        let innerBrighter = inner.relativeLuminance > outer.relativeLuminance
        let innerTarget: ContrastColor = innerBrighter ? .white : .charcoal, outerTarget: ContrastColor = innerBrighter ? .charcoal : .white
        for i in 1...10 {
            let t = Float(0.05) * Float(i)
            let newInner = inner.lerp(innerTarget, t), newOuter = outer.lerp(outerTarget, t)
            guard ContrastColor.contrastRatio(newInner, newOuter) > 3 else { continue }
            func ints(_ c: ContrastColor) -> String { "[\(Int(c.r * 255)), \(Int(c.g * 255)), \(Int(c.b * 255))]" }
            add("\(holder.name)'s colors do not contrast enough - it is unreadable!\nSuggested colors: \n\t\t\"outerColor\": \(ints(newOuter)),"
                + "\n\t\t\"innerColor\": \(ints(newInner)),", .WarningOptionsOnly, holder)
            return
        }
        add("Error while validating ruleset \(modName): Error getting suggested colors")
    }
    /// Unciv RulesetFile.entries' file names, in their order (Ruleset.kt:49-103)
    private static let rulesetFileNames = ["Beliefs", "Buildings", "Eras", "Religions", "Nations", "Policies", "Techs", "Terrains", "Tutorials",
        "TileImprovements", "TileResources", "Specialists", "Units", "UnitPromotions", "UnitNameGroups", "UnitTypes", "VictoryTypes", "CityStateTypes",
        "Personalities", "Events", "GlobalUniques", "ModOptions", "Speeds", "Difficulties", "Quests", "Ruins"].map { $0 + ".json" }
}

extension RulesetValidator {
    /// UniqueValidator.checkUnique against the 4.22.1 jar's, unique by unique on an object of Gods & Kings (tools/deprecation/
    /// UTProbe.java check2: `Unique(text, object.getUniqueTarget(), object.name)` checked on that object, the validator's
    /// filtering sets filled), with all the parameter severities and with an extension mod's: the removed conditionals, the
    /// NoConditionals uniques, the misspelling hints, the target type, the acceptable modifiers, the parameters' compliance
    /// (filters, numbers, stats, countables and expressions with the Parser's errors), the performance and unit movement lines,
    /// the deprecated countable, a "Suppress warning" modifier. Each expected line is the severity and the text after the
    /// prefix, exactly as the jar printed it (epochs-tools/dort2/uprobe/cases2*.out, cases3.out). Then the shipped base rulesets give no
    /// unique line at all, as the jar's RulesetValidator gives none for either (UTProbe errors).
    static func uniqueCheckSelfTest() -> (ok: Int, total: Int, failed: [String]) {
        let cases: [(String, String, String, [String], [String])] = [
            ("Building", "Monument", "[+1 Gold] <when above [5] Happiness>",
             ["Warning\t contains the conditional \"when above [5] Happiness\", which is of an unknown type!"],
             ["Warning\t contains the conditional \"when above [5] Happiness\", which is of an unknown type!"]),
            ("Building", "Monument", "[+1 Gold] <when between [1] and [5] Happiness>",
             ["Warning\t contains the conditional \"when between [1] and [5] Happiness\", which is of an unknown type!"],
             ["Warning\t contains the conditional \"when between [1] and [5] Happiness\", which is of an unknown type!"]),
            ("Building", "Monument", "[+1 Gold] <for [Major]>",
             ["Warning\t contains the conditional \"for [Major]\", which is of an unknown type!"],
             ["Warning\t contains the conditional \"for [Major]\", which is of an unknown type!"]),
            ("Building", "Monument", "[+1 Gold] <some totally unknown conditional>",
             ["Warning\t contains the conditional \"some totally unknown conditional\", which is of an unknown type!"],
             ["Warning\t contains the conditional \"some totally unknown conditional\", which is of an unknown type!"]),
            ("Building", "Monument", "[+1 Gold] <when above [5] Hapiness>",
             ["Warning\t contains the conditional \"when above [5] Hapiness\", which is of an unknown type!"],
             ["Warning\t contains the conditional \"when above [5] Hapiness\", which is of an unknown type!"]),
            ("Building", "Monument", "[+1 Gold] <when below [5] Happiness> <for [Major]>",
             ["Warning\t contains the conditional \"when below [5] Happiness\", which is of an unknown type!", "Warning\t contains the conditional \"for [Major]\", which is of an unknown type!"],
             ["Warning\t contains the conditional \"when below [5] Happiness\", which is of an unknown type!", "Warning\t contains the conditional \"for [Major]\", which is of an unknown type!"]),
            ("Building", "Monument", "[+10]% maintenance cost for buildings [in all cities] <when above [5] Happiness>",
             ["ErrorOptionsOnly\t is deprecated as of 4.16.13, replace with \"[10]% maintenance cost for [all] buildings [in all cities]\""],
             ["Warning\t not found in Unciv's unique types, and is not used as a filtering unique."]),
            ("Building", "Monument", "Totally unknown unique [5] <when above [5] Happiness>",
             ["Warning\t not found in Unciv's unique types, and is not used as a filtering unique."],
             ["Warning\t not found in Unciv's unique types, and is not used as a filtering unique."]),
            ("Building", "Monument", "[+1 Gold] <[-50]% Food consumption by specialists [in all cities]>",
             ["Warning\t contains the modifier \"[-50]% Food consumption by specialists [in all cities]\", which is a Unique that is not a modifier.", "WarningOptionsOnly\t contains modifier \"[-50]% Food consumption by specialists [in all cities]\" which is deprecated As of 4.19.10, replace with \"[-50]% Food consumption by [Specialists] [in all cities]\""],
             ["Warning\t contains the modifier \"[-50]% Food consumption by specialists [in all cities]\", which is a Unique that is not a modifier.", "WarningOptionsOnly\t contains modifier \"[-50]% Food consumption by specialists [in all cities]\" which is deprecated As of 4.19.10, replace with \"[-50]% Food consumption by [Specialists] [in all cities]\""]),
            ("Building", "Monument", "[-50]% Food consumption by specialists [in all cities]",
             ["WarningOptionsOnly\t is deprecated As of 4.19.10, replace with \"[-50]% Food consumption by [Specialists] [in all cities]\""],
             []),
            ("Building", "Monument", "[-50]% Food consumption by specialists [in all cities] <when above [5] Happiness>",
             ["Warning\t contains the conditional \"when above [5] Happiness\", which is of an unknown type!", "WarningOptionsOnly\t is deprecated As of 4.19.10, replace with \"[-50]% Food consumption by [Specialists] [in all cities]\""],
             ["Warning\t contains the conditional \"when above [5] Happiness\", which is of an unknown type!"]),
            ("Building", "Monument", "[+1 Gold] <upon declaring war with a major Civilization>",
             ["Warning\t contains the conditional \"upon declaring war with a major Civilization\", which is of an unknown type!"],
             ["Warning\t contains the conditional \"upon declaring war with a major Civilization\", which is of an unknown type!"]),
            ("Building", "Monument", "Improves [Iron] resource in this tile <when above [5] Happiness>",
             ["Warning\t is not allowed on its target type", "Error\t contains the conditional \"when above [5] Happiness\", but the unique does not accept conditionals!"],
             ["Warning\t is not allowed on its target type", "Error\t contains the conditional \"when above [5] Happiness\", but the unique does not accept conditionals!"]),
            ("Building", "Monument", "Improves [Iron] resource in this tile <hidden from users>",
             ["Warning\t is not allowed on its target type"],
             ["Warning\t is not allowed on its target type"]),
            ("Building", "Monument", "Improves [Iron] resource in this tile <for [Major] Civilisations>",
             ["Warning\t is not allowed on its target type", "Error\t contains the conditional \"for [Major] Civilisations\", but the unique does not accept conditionals!"],
             ["Warning\t is not allowed on its target type", "Error\t contains the conditional \"for [Major] Civilisations\", but the unique does not accept conditionals!"]),
            ("Building", "Monument", "[+1 Gold] <for [Major] Civilisations>",
             ["Warning\t contains the conditional \"for [Major] Civilisations\", which is of an unknown type! May be a misspelling of \"for [civFilter] Civilizations\""],
             ["Warning\t contains the conditional \"for [Major] Civilisations\", which is of an unknown type! May be a misspelling of \"for [civFilter] Civilizations\""]),
            ("Building", "Monument", "[+1 Gold] <when abve [5] [Happiness]>",
             ["Warning\t contains the conditional \"when abve [5] [Happiness]\", which is of an unknown type! May be a misspelling of \"when above [amount] [stat/resource]\""],
             ["Warning\t contains the conditional \"when abve [5] [Happiness]\", which is of an unknown type! May be a misspelling of \"when above [amount] [stat/resource]\""]),
            ("Building", "Monument", "[+1 Gold] <when above [5] [Happiness]> <hidden from users>",
             [],
             []),
            ("Building", "Monument", "[+1 Gold] <for [3] turns> <when below [5] Happiness>",
             ["Warning\t contains the conditional \"when below [5] Happiness\", which is of an unknown type!"],
             ["Warning\t contains the conditional \"when below [5] Happiness\", which is of an unknown type!"]),
            ("Building", "Monument", "Double quantity of [Iron] produced <for [Major]>",
             ["ErrorOptionsOnly\t is deprecated As of 4.16.18, replace with \"[+100]% [Iron] resource production\""],
             ["Warning\t not found in Unciv's unique types, and is not used as a filtering unique."]),
            ("Building", "Monument", "[+1 Gold] <[+1 Gold]>",
             ["Warning\t contains the modifier \"[+1 Gold]\", which is a Unique that is not a modifier."],
             ["Warning\t contains the modifier \"[+1 Gold]\", which is a Unique that is not a modifier."]),
            ("Building", "Monument", "May upgrade to [Warrior] through ruins-like effects",
             ["Warning\t is not allowed on its target type"],
             ["Warning\t is not allowed on its target type"]),
            ("Building", "Monument", "[+1 Gld]",
             ["Error\t contains parameter \"+1 Gld\", which does not fit parameter type stats !"],
             ["Error\t contains parameter \"+1 Gld\", which does not fit parameter type stats !"]),
            ("Building", "Monument", "[+1 Gold] [in all citties]",
             ["WarningOptionsOnly\t contains parameter \"in all citties\", which does not fit parameter type cityFilter !"],
             ["WarningOptionsOnly\t contains parameter \"in all citties\", which does not fit parameter type cityFilter !"]),
            ("Building", "Monument", "Consumes [1] [Unobtainium]",
             ["Warning\t contains parameter \"Unobtainium\", which does not fit parameter type resource !"],
             []),
            ("Building", "Monument", "[+1 Gold] <by consuming this unit>",
             ["Warning\t contains the modifier \"by consuming this unit\", which is not an acceptable modifier for this unique."],
             ["Warning\t contains the modifier \"by consuming this unit\", which is not an acceptable modifier for this unique."]),
            ("Building", "Monument", "[+1 Gold] <in tiles adjacent to [Mountain] tiles> <when at war>",
             ["WarningOptionsOnly\t contains multiple conditionals, of which \"in tiles adjacent to [Mountain] tiles\" is more expensive to calculate than \"when at war\". For performance, consider switching their locations."],
             ["WarningOptionsOnly\t contains multiple conditionals, of which \"in tiles adjacent to [Mountain] tiles\" is more expensive to calculate than \"when at war\". For performance, consider switching their locations."]),
            ("Building", "Monument", "[+1 Gold] <for every [Fake] Buildings>",
             ["Warning\t contains the conditional \"for every [Fake] Buildings\", which is of an unknown type!"],
             ["Warning\t contains the conditional \"for every [Fake] Buildings\", which is of an unknown type!"]),
            ("Building", "Monument", "[+1 Gold] <for every [Cities] + [Bogus]>",
             ["Warning\t contains the conditional \"for every [Cities] + [Bogus]\", which is of an unknown type! May be a misspelling of \"for every [countable]\", or \"for every [positiveAmount] [countable]\""],
             ["Warning\t contains the conditional \"for every [Cities] + [Bogus]\", which is of an unknown type! May be a misspelling of \"for every [countable]\", or \"for every [positiveAmount] [countable]\""]),
            ("Building", "Monument", "[+1 Gold] <for every [City-States]>",
             ["ErrorOptionsOnly\tCountable `CityStates` is deprecated because it was never actually supported, replace with \"Remaining [City-State] Civilizations\""],
             ["ErrorOptionsOnly\tCountable `CityStates` is deprecated because it was never actually supported, replace with \"Remaining [City-State] Civilizations\""]),
            ("Building", "Monument", "[+1 Gold] [in all citties] <Suppress warning [*in all citties*]>",
             [],
             []),
            ("Building", "Monument", "[+1 Gold] [in all citties] <Suppress warning [*all citties*]>",
             ["Error\t contains modifier \"Suppress warning [*all citties*]\". This contains the parameter \"*all citties*\" which does not fit parameter type validationWarning !"],
             ["Error\t contains modifier \"Suppress warning [*all citties*]\". This contains the parameter \"*all citties*\" which does not fit parameter type validationWarning !"]),
            ("Building", "Monument", "Consumes [1] [Unobtainium] <if [Some Mod] is enabled>",
             ["Warning\t contains parameter \"Unobtainium\", which does not fit parameter type resource !"],
             []),
            ("Building", "Monument", "[+1 Gold] <for [-3] turns>",
             ["Error\t contains modifier \"for [-3] turns\". This contains the parameter \"-3\" which does not fit parameter type nonNegativeAmount !"],
             ["Error\t contains modifier \"for [-3] turns\". This contains the parameter \"-3\" which does not fit parameter type nonNegativeAmount !"]),
            ("Building", "Monument", "[+1 Gold] <for every [2] [Cities]>",
             [],
             []),
            ("Building", "Monument", "[+1 Gold] <for every [[Melee] Units] * 2>",
             ["Warning\t contains the conditional \"for every [[Melee] Units] * 2\", which is of an unknown type! May be a misspelling of \"for every [countable]\", or \"for every [positiveAmount] [countable]\""],
             ["Warning\t contains the conditional \"for every [[Melee] Units] * 2\", which is of an unknown type! May be a misspelling of \"for every [countable]\", or \"for every [positiveAmount] [countable]\""]),
            ("Building", "Monument", "[+1 Gold] <when number of [[Bogus] Units] is more than [2]>",
             ["WarningOptionsOnly\t contains modifier \"when number of [[Bogus] Units] is more than [2]\". This contains the parameter \"[Bogus] Units\" which does not fit parameter type countable !", "WarningOptionsOnly\t\"[Bogus] Units\" could not be parsed as an expression due to: Unknown identifier: \"Units\". \n[Bogus] HERE➡Units"],
             ["WarningOptionsOnly\t contains modifier \"when number of [[Bogus] Units] is more than [2]\". This contains the parameter \"[Bogus] Units\" which does not fit parameter type countable !", "WarningOptionsOnly\t\"[Bogus] Units\" could not be parsed as an expression due to: Unknown identifier: \"Units\". \n[Bogus] HERE➡Units"]),
            ("Building", "Monument", "[+1 Gold] [{non-[Coastal]} {in capital}]",
             [],
             []),
            ("Building", "Monument", "[+1 Gold] [non-[Bogus]]",
             ["WarningOptionsOnly\t contains parameter \"non-[Bogus]\", which does not fit parameter type cityFilter !"],
             ["WarningOptionsOnly\t contains parameter \"non-[Bogus]\", which does not fit parameter type cityFilter !"]),
            ("Building", "Monument", "[+10]% [Gold] [in all cities] <for [Major] Civilizations>",
             [],
             []),
            ("Building", "Monument", "[+10]% [Gold] [in all cities] <for [Bogus] Civilizations>",
             ["WarningOptionsOnly\t contains modifier \"for [Bogus] Civilizations\". This contains the parameter \"Bogus\" which does not fit parameter type civFilter !"],
             ["WarningOptionsOnly\t contains modifier \"for [Bogus] Civilizations\". This contains the parameter \"Bogus\" which does not fit parameter type civFilter !"]),
            ("Building", "Monument", "Gain [50] [Gold] <upon discovering [Writing] technology>",
             [],
             []),
            ("Building", "Monument", "Gain [50] [Gold] <upon discovering [Wrting] technology>",
             ["WarningOptionsOnly\t contains modifier \"upon discovering [Wrting] technology\". This contains the parameter \"Wrting\" which does not fit parameter type techFilter !"],
             ["WarningOptionsOnly\t contains modifier \"upon discovering [Wrting] technology\". This contains the parameter \"Wrting\" which does not fit parameter type techFilter !"]),
            ("Building", "Monument", "[+1 Gold] <upon discovering [Writing] technology>",
             [],
             []),
            ("Building", "Monument", "Provides [1] [Iron] <with [Horses]>",
             [],
             []),
            ("Building", "Monument", "[+1 Gold] <when above [5] [Gold]>",
             [],
             []),
            ("Building", "Monument", "[+1 Gold] <when above [5] [Gld]>",
             ["Warning\t contains modifier \"when above [5] [Gld]\". This contains the parameter \"Gld\" which does not fit parameter type stat or resource !"],
             []),
            ("Building", "Monument", "[+25]% Production when constructing [Bogus] buildings [in all cities]",
             ["WarningOptionsOnly\t contains parameter \"Bogus\", which does not fit parameter type buildingFilter !"],
             ["WarningOptionsOnly\t contains parameter \"Bogus\", which does not fit parameter type buildingFilter !"]),
            ("Building", "Monument", "[+25]% Production when constructing [Culture] buildings [in all cities]",
             [],
             []),
            ("Building", "Monument", "Free [Great Bogus] appears",
             ["Warning\t contains parameter \"Great Bogus\", which does not fit parameter type unit !"],
             []),
            ("Building", "Monument", "Free [Great Artist] appears",
             [],
             []),
            ("Building", "Monument", "[1] free [Bogus] units appear",
             ["Warning\t contains parameter \"Bogus\", which does not fit parameter type unit !"],
             []),
            ("Building", "Monument", "[+1 Faith] from every [Shrine]",
             [],
             []),
            ("Building", "Monument", "[+1 Faith] from every [Bogus Thing]",
             ["WarningOptionsOnly\t contains parameter \"Bogus Thing\", which does not fit parameter type tileFilter or specialist or buildingFilter !"],
             ["WarningOptionsOnly\t contains parameter \"Bogus Thing\", which does not fit parameter type tileFilter or specialist or buildingFilter !"]),
            ("Building", "Monument", "Comment [anything at all]",
             [],
             []),
            ("Building", "Monument", "Can be used as permanent audiovisual mod",
             ["Warning\t is not allowed on its target type"],
             ["Warning\t is not allowed on its target type"]),
            ("Building", "Monument", "[+1 Gold] <for every [[Fake] Buildings]>",
             ["WarningOptionsOnly\t contains modifier \"for every [[Fake] Buildings]\". This contains the parameter \"[Fake] Buildings\" which does not fit parameter type countable !", "WarningOptionsOnly\t\"[Fake] Buildings\" could not be parsed as an expression due to: Unknown identifier: \"Buildings\". \n[Fake] HERE➡Buildings"],
             ["WarningOptionsOnly\t contains modifier \"for every [[Fake] Buildings]\". This contains the parameter \"[Fake] Buildings\" which does not fit parameter type countable !", "WarningOptionsOnly\t\"[Fake] Buildings\" could not be parsed as an expression due to: Unknown identifier: \"Buildings\". \n[Fake] HERE➡Buildings"]),
            ("Building", "Monument", "[+1 Gold] <for every [[Cities] + [Bogus]]>",
             ["Warning\t contains modifier \"for every [[Cities] + [Bogus]]\". This contains the parameter \"[Cities] + [Bogus]\" which does not fit parameter type countable !", "WarningOptionsOnly\t\"[Cities] + [Bogus]\" was parsed as an expression, but has the following errors with this ruleset: Unknown countable: Bogus"],
             []),
            ("Building", "Monument", "[+1 Gold] <for every [[Cities] +]>",
             ["Warning\t contains modifier \"for every [[Cities] +]\". This contains the parameter \"[Cities] +\" which does not fit parameter type countable !", "WarningOptionsOnly\t\"[Cities] +\" could not be parsed as an expression due to: Missing operand. \n[Cities] HERE➡+"],
             []),
            ("Building", "Monument", "[+1 Gold] <for every [([Cities]]>",
             ["Warning\t contains modifier \"for every [([Cities]]\". This contains the parameter \"([Cities]\" which does not fit parameter type countable !", "WarningOptionsOnly\t\"([Cities]\" could not be parsed as an expression due to: Unmatched opening parenthesis. \n([CitiesHERE➡]"],
             []),
            ("Building", "Monument", "[+1 Gold] <for every [max([Cities])]>",
             ["Warning\t contains modifier \"for every [max([Cities])]\". This contains the parameter \"max([Cities])\" which does not fit parameter type countable !", "WarningOptionsOnly\t\"max([Cities])\" could not be parsed as an expression due to: Function max at position 0 should get 2 arguments and up arguments, got 1. \nHERE➡max([Cities])"],
             []),
            ("Building", "Monument", "[+1 Gold] <for every [1.2.3]>",
             ["Warning\t contains modifier \"for every [1.2.3]\". This contains the parameter \"1.2.3\" which does not fit parameter type countable !", "WarningOptionsOnly\t\"1.2.3\" could not be parsed as an expression due to: Invalid constant: 1.2.3. \nHERE➡1.2.3"],
             []),
            ("Building", "Monument", "[+1 Gold] <for every [[Cities] ) + 1]>",
             ["Warning\t contains modifier \"for every [[Cities] ) + 1]\". This contains the parameter \"[Cities] ) + 1\" which does not fit parameter type countable !", "WarningOptionsOnly\t\"[Cities] ) + 1\" could not be parsed as an expression due to: Unmatched closing parenthesis. \n[Cities] HERE➡) + 1"],
             []),
            ("Building", "Monument", "[+1 Gold] <for every [[Cities] 2]>",
             ["Warning\t contains modifier \"for every [[Cities] 2]\". This contains the parameter \"[Cities] 2\" which does not fit parameter type countable !", "WarningOptionsOnly\t\"[Cities] 2\" could not be parsed as an expression due to: Unexpected token: 2.0 instead of end of expression. \n[Cities] HERE➡2"],
             []),
            ("Building", "Monument", "[+1 Gold] <for every [Bogus + 1]>",
             ["Warning\t contains modifier \"for every [Bogus + 1]\". This contains the parameter \"Bogus + 1\" which does not fit parameter type countable !", "WarningOptionsOnly\t\"Bogus + 1\" could not be parsed as an expression due to: Unknown identifier: \"Bogus\". \nHERE➡Bogus + 1"],
             []),
            ("Building", "Monument", "[+1 Gold] <for every [[Cities] * [[Melee] Units] - 2]>",
             [],
             []),
            ("Building", "Monument", "[+1 Gold] <for every [[Iron] Per Turn]>",
             [],
             []),
            ("Building", "Monument", "[+1 Gold] <for every [[Gld] Per Turn]>",
             ["Warning\t contains modifier \"for every [[Gld] Per Turn]\". This contains the parameter \"[Gld] Per Turn\" which does not fit parameter type countable !", "WarningOptionsOnly\t\"[Gld] Per Turn\" could not be parsed as an expression due to: Unknown identifier: \"Per\". \n[Gld] HERE➡Per Turn"],
             []),
            ("Building", "Monument", "[+1 Gold] <for every [Speed modifier for [Gld]]>",
             ["Error\t contains modifier \"for every [Speed modifier for [Gld]]\". This contains the parameter \"Speed modifier for [Gld]\" which does not fit parameter type countable !", "WarningOptionsOnly\t\"Speed modifier for [Gld]\" could not be parsed as an expression due to: Unknown identifier: \"Speed\". \nHERE➡Speed modifier for [Gld]"],
             ["Error\t contains modifier \"for every [Speed modifier for [Gld]]\". This contains the parameter \"Speed modifier for [Gld]\" which does not fit parameter type countable !", "WarningOptionsOnly\t\"Speed modifier for [Gld]\" could not be parsed as an expression due to: Unknown identifier: \"Speed\". \nHERE➡Speed modifier for [Gld]"]),
            ("Building", "Monument", "Provides [1] [Iron] <for every [Iron]>",
             [],
             []),
            ("Building", "Monument", "[+1 Gold] <for every [[Bogus] Units]>",
             ["WarningOptionsOnly\t contains modifier \"for every [[Bogus] Units]\". This contains the parameter \"[Bogus] Units\" which does not fit parameter type countable !", "WarningOptionsOnly\t\"[Bogus] Units\" could not be parsed as an expression due to: Unknown identifier: \"Units\". \n[Bogus] HERE➡Units"],
             ["WarningOptionsOnly\t contains modifier \"for every [[Bogus] Units]\". This contains the parameter \"[Bogus] Units\" which does not fit parameter type countable !", "WarningOptionsOnly\t\"[Bogus] Units\" could not be parsed as an expression due to: Unknown identifier: \"Units\". \n[Bogus] HERE➡Units"]),
            ("Unit", "Scout", "Ignores terrain cost <when at war>",
             ["OK\t contains a conditional on a unit movement unique. Due to performance considerations, this unique is cached on the unit, and the conditional may not always limit the unique correctly."],
             ["OK\t contains a conditional on a unit movement unique. Due to performance considerations, this unique is cached on the unit, and the conditional may not always limit the unique correctly."]),
            ("Unit", "Scout", "Ignores terrain cost <for [All] units>",
             [],
             []),
            ("Unit", "Scout", "Ignores terrain cost <for [Melee] units>",
             ["OK\t contains a conditional on a unit movement unique. Due to performance considerations, this unique is cached on the unit, and the conditional may not always limit the unique correctly."],
             ["OK\t contains a conditional on a unit movement unique. Due to performance considerations, this unique is cached on the unit, and the conditional may not always limit the unique correctly."]),
            ("Unit", "Scout", "[+1 Gold] <by consuming this unit>",
             ["Warning\t is not allowed on its target type", "Warning\t contains the modifier \"by consuming this unit\", which is not an acceptable modifier for this unique."],
             ["Warning\t is not allowed on its target type", "Warning\t contains the modifier \"by consuming this unit\", which is not an acceptable modifier for this unique."]),
            ("Unit", "Scout", "May upgrade to [Warrior] through ruins-like effects",
             [],
             []),
            // a unique's own "Suppress warning" reaches its deprecation line (UniqueValidator.kt:357) - a removed unique's too
            // (:97-99) - and the expression lines of a modifier's parameter (:205, :213, getModifierErrors passing the unique);
            // a modifier's deprecated Countable has the modifier as its source unique (:321 -> :376), which hosts no suppression
            ("Building", "Monument", "[-50]% Food consumption by specialists [in all cities] <Suppress warning [*Food consumption by specialists*]>",
             [],
             []),
            ("Building", "Monument", "[+10]% maintenance cost for buildings [in all cities] <Suppress warning [*maintenance cost for buildings*]>",
             [],
             []),
            ("Building", "Monument", "[+1 Gold] <for every [City-States]> <Suppress warning [*never actually supported*]>",
             ["ErrorOptionsOnly\tCountable `CityStates` is deprecated because it was never actually supported, replace with \"Remaining [City-State] Civilizations\""],
             ["ErrorOptionsOnly\tCountable `CityStates` is deprecated because it was never actually supported, replace with \"Remaining [City-State] Civilizations\""]),
            ("Building", "Monument", "[+1 Gold] <for every [Bogus + 1]> <Suppress warning [*could not be parsed as an expression*]>",
             [],
             []),
            ("Building", "Monument", "[+1 Gold] <for every [[Cities] + [Bogus]]> <Suppress warning [*has the following errors with this ruleset*]>",
             [],
             []),
            ("Building", "Monument", "[+1 Gold] <for every [[Cities] + [Bogus]]> <Suppress warning [*Unknown countable: Bogus*]>",
             [],
             []),
        ]
        var failed: [String] = [], total = 0
        guard let gk = try? Ruleset(named: "Civ V - Gods & Kings") else { return (0, 1, ["Gods & Kings not loaded"]) }
        var v = RulesetValidator(ruleset: gk, modName: "")
        v.populateFilteringUniqueHashsets()
        for (kind, object, u, all, ext) in cases {
            let target: UniqueTargetType = kind == "Unit" ? .unit : .building
            let uniques = kind == "Unit" ? (gk.units[object]?.uniques ?? []) : (gk.buildings[object]?.uniques ?? [])
            let holder = UniqueHolder(name: object, target: target, origin: "Civ V - Gods & Kings", uniques: uniques)
            let prefix = "Civ V - Gods & Kings: (\(target.rawValue)) \(object)'s unique \"\(u)\""
            for (severities, tag, expect) in [(UniqueParamSeverity.all, "all", all), (UniqueParamSeverity.extensionMod, "ext", ext)] {
                total += 1
                let got = v.checkUnique(Unique(u), holder: holder, uniqueSource: target, severities: severities)
                    .map { "\($0.severity)\t" + ($0.text.hasPrefix(prefix) ? String($0.text.dropFirst(prefix.count)) : $0.text) }
                if got != expect { failed.append("\(u) [\(tag)] -> \(got.joined(separator: " / ").replacingOccurrences(of: "\n", with: "\\n"))") }
            }
        }
        for base in Ruleset.builtinBaseRulesets {
            total += 1
            let uniqueLines = validate(base: base).filter { $0.text.contains(" unique \"") || $0.text.contains("Countable `") || $0.text.contains("as an expression") }
            if let first = uniqueLines.first { failed.append("\(base): \(uniqueLines.count) unique lines, first \(first.text)") }
        }
        return (total - failed.count, total, failed)
    }
}
