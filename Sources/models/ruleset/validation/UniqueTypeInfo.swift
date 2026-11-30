// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation

/// One of Unciv 4.22.1's UniqueType entries, as much of it as the mod checker asks (UniqueTypes.swift, generated from the jar
/// by tools/deprecation/gen_uniquetypes.py). A unique or a modifier has a type when its placeholder text is one of these
/// (Unique.type = UniqueType.uniqueTypeMap[placeholderText], Unique.kt:25) - our Unique.pattern is that placeholder text.
struct UniqueTypeInfo {
    let name: String
    let text: String
    /// UniqueType.placeholderText
    let placeholder: String
    /// flags.contains(UniqueFlag.NoConditionals)
    let noConditionals: Bool
    /// targetTypes.any { it.modifierType != ModifierType.None }: usable as a `<modifier>`
    let isModifier: Bool
    /// canAcceptUniqueTarget(UniqueTarget.MetaModifier)
    let acceptsMetaModifier: Bool
    /// UniqueType.targetTypes
    let targets: [UniqueTargetType]
    /// UniqueType.parameterTypeMap: per parameter, the UniqueParameterType entries it may be
    let paramTypes: [[UniqueParamType]]

    init(_ name: String, _ text: String, _ placeholder: String, _ noConditionals: Bool, _ isModifier: Bool, _ acceptsMetaModifier: Bool,
         _ targets: [UniqueTargetType], _ paramTypes: [[UniqueParamType]]) {
        self.name = name; self.text = text; self.placeholder = placeholder
        self.noConditionals = noConditionals; self.isModifier = isModifier; self.acceptsMetaModifier = acceptsMetaModifier
        self.targets = targets; self.paramTypes = paramTypes
    }
    /// UniqueType.canAcceptUniqueTarget(target): an object of `target` takes this type (`targetTypes.any { target.canAcceptUniqueTarget(it) }`)
    func canAccept(on target: UniqueTargetType) -> Bool { targets.contains { target.canAccept($0) } }
    /// UniqueType.valueOf
    static let byName: [String: UniqueTypeInfo] = {
        var d: [String: UniqueTypeInfo] = [:]
        for t in all { d[t.name] = t }
        return d
    }()

    /// UniqueType.uniqueTypeMap (`entries.associateBy { it.placeholderText }`)
    static let byPlaceholder: [String: UniqueTypeInfo] = {
        var d: [String: UniqueTypeInfo] = [:]
        for t in all { d[t.placeholder] = t }
        return d
    }()
    /// Unique.type: nil for an unknown or a removed (DeprecatedUniqueType) unique
    static func of(_ u: Unique) -> UniqueTypeInfo? { byPlaceholder[u.pattern] }

    /// RulesetCache.uniqueMisspellingThreshold (RulesetCache.kt:23): 0.15, which the Debug tab's "Unique misspelling
    /// threshold" slider changes for the app's run (not saved). Written on the main thread and read by the mod check's
    /// job, so it is behind a lock
    static var misspellingThreshold: Double {
        get { thresholdLock.lock(); defer { thresholdLock.unlock() }; return _misspellingThreshold }
        set { thresholdLock.lock(); _misspellingThreshold = newValue; thresholdLock.unlock() }
    }
    nonisolated(unsafe) private static var _misspellingThreshold = 0.15
    private static let thresholdLock = NSLock()
    /// The entries a placeholder text may be a misspelling of: `UniqueType.entries.filter { getRelativeTextDistance(
    /// it.placeholderText, placeholderText) <= uniqueMisspellingThreshold }` (UniqueValidator.kt:249-254, 466-471)
    static func similar(to placeholder: String) -> [UniqueTypeInfo] {
        let threshold = misspellingThreshold
        return all.filter { TextSimilarity.relativeTextDistance($0.placeholder, placeholder) <= threshold }
    }
}
