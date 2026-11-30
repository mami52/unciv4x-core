// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import SwiftUI

/// Unciv FontRulesetIcons (ui/components/fonts/FontRulesetIcons.kt): every ruleset object with a picture gets a character
/// no font uses, and tr() puts that character before the object's name (unless asked to hide icons); Unciv's font draws it
/// as the object's portrait. Ours: InlineIcons.text draws it with our art for the object; elsewhere (strip) it is taken out.
///
/// The characters: Unciv numbers them from U+E000 in the order addRulesetImages walks the ruleset - resources, buildings,
/// units, promotions, improvements, techs, nations, policies whose image exists, then (with the tileset loaded) terrains -
/// a later object of the same name taking the name over. Ours start at U+F0000 (Supplementary Private Use Area-A), as
/// L(_:verbatim:) already holds placeholders at U+E000; only which object a name stands for matters, and that keeps
/// Unciv's order.
enum FontRulesetIcons {
    static let firstCode: UInt32 = 0xF0000
    static let lastCode: UInt32 = 0xFFFFD

    private struct Table {
        let ruleset: ObjectIdentifier
        let tileSet: String
        var nameToChar: [String: Character] = [:]
        var charToImage: [Character: (folder: String, name: String)] = [:]
    }
    nonisolated(unsafe) private static var table: Table? = nil
    private static let lock = NSLock()

    /// Unciv addRulesetImages for the active ruleset (Ruleset.shared), rebuilt when it or the tileset changes
    private static func current() -> Table {
        let rs = Ruleset.shared
        let tileSet = Art.shared.tileSet
        lock.lock(); defer { lock.unlock() }
        if let t = table, t.ruleset == ObjectIdentifier(rs), t.tileSet == tileSet { return t }
        var t = Table(ruleset: ObjectIdentifier(rs), tileSet: tileSet)
        var next = firstCode
        func add(_ name: String, _ folder: String, _ image: String? = nil) {
            guard next <= lastCode, !name.isEmpty, let scalar = Unicode.Scalar(next) else { return }
            let ch = Character(scalar)
            next += 1
            t.nameToChar[name] = ch
            t.charToImage[ch] = (folder, image ?? name)
        }
        // (each ruleset dictionary in name order: the walk's own order only decides which object a shared name ends on)
        for name in rs.resources.keys.sorted() { add(name, "ResourceIcons") }
        // ImageGetter.getConstructionPortrait: a building's portrait, a unit's
        for name in rs.buildings.keys.sorted() { add(name, "BuildingIcons") }
        for name in rs.units.keys.sorted() { add(name, Art.shared.image(name, folder: "UnitIcons") != nil ? "UnitIcons" : "Units") }
        // ImageGetter.getPromotionPortrait (PortraitPromotion): the name's own image, else its base name's ("Accuracy II"
        // draws Accuracy)
        for name in rs.promotions.keys.sorted() {
            var image = name
            if Art.shared.image(name, folder: "PromotionIcons") == nil, let sp = name.lastIndex(of: " "),
               ["I", "II", "III", "IV", "V"].contains(String(name[name.index(after: sp)...])) { image = String(name[..<sp]) }
            add(name, "PromotionIcons", image)
        }
        for name in rs.improvements.keys.sorted() { add(name, "ImprovementIcons") }
        for name in rs.techs.keys.sorted() { add(name, "TechIcons") }
        for name in rs.nations.keys.sorted() { add(name, "NationIcons") }
        // `if (!ImageGetter.imageExists(fileLocation)) continue` - a branch's PolicyBranchIcons, a policy's PolicyIcons
        let branches = Set(rs.policyBranches.map(\.name))
        for name in rs.policies.keys.sorted() {
            let folder = branches.contains(name) ? "PolicyBranchIcons" : "PolicyIcons"
            if Art.shared.image(name, folder: folder) != nil { add(name, folder) }
        }
        // (terrains: Unciv draws the tileset's terrain image, CivilopediaImageGetters.terrainImage - ours have no such
        // small picture of a terrain, so a terrain's name gets no character; see MIRROR)
        table = t
        return t
    }

    /// `rulesetObjectNameToChar[name]`
    static func character(for name: String) -> Character? { current().nameToChar[name] }
    /// The art a character stands for (folder and image name), nil for any other character
    static func image(for ch: Character) -> (folder: String, name: String)? {
        guard let v = ch.unicodeScalars.first?.value, v >= firstCode, v <= lastCode else { return nil }
        return current().charToImage[ch]
    }
    /// Whether `ch` is one of these characters
    static func isIconCharacter(_ ch: Character) -> Bool {
        guard ch.unicodeScalars.count == 1, let v = ch.unicodeScalars.first?.value else { return false }
        return v >= firstCode && v <= lastCode
    }
    /// The text with the ruleset icons taken out - what tr(hideIcons = true) gives for the same text (a linked
    /// FormattedLine, whose own icon stands in front, FormattedLine.kt:320-322)
    static func strip(_ s: String) -> String {
        guard s.unicodeScalars.contains(where: { $0.value >= firstCode && $0.value <= lastCode }) else { return s }
        return String(s.filter { !isIconCharacter($0) })
    }

    // MARK: where the screens ask for them

    /// Main-thread depth of `showing` scopes: L() inside one translates with Unciv's default tr() - the ruleset icons and
    /// the stat characters in front of the names
    nonisolated(unsafe) private(set) static var depth = 0
    /// Runs `body` with L() putting the icons in, as Unciv's tr() does by default; on the main thread only (L() on the
    /// turn's thread is never affected)
    static func showing<T>(_ body: () -> T) -> T {
        guard Thread.isMainThread else { return body() }
        depth += 1
        defer { depth -= 1 }
        return body()
    }
    /// Whether L() puts the icons in here and now
    static var active: Bool { depth > 0 && Thread.isMainThread }

    // MARK: Unciv's default - the icons wherever a label shows the text

    /// Main-thread depth of `hiding` scopes: L() inside one is Unciv's tr(hideIcons = true) - nothing remembered
    nonisolated(unsafe) private static var hideDepth = 0
    static var hidden: Bool { hideDepth > 0 }
    static func hiding<T>(_ body: () -> T) -> T {
        guard Thread.isMainThread else { return body() }
        hideDepth += 1
        defer { hideDepth -= 1 }
        return body()
    }
    /// L()'s text without the icons -> the same text with them (main thread only)
    nonisolated(unsafe) private static var iconedTexts: [String: String] = [:]
    static func rememberIconed(_ plain: String, _ withIcons: String) {
        if iconedTexts.count > 20_000 { iconedTexts.removeAll(keepingCapacity: true) }
        iconedTexts[plain] = withIcons
    }
    /// The text with Unciv's icons when `s` is exactly a text L() gave out that has some
    static func iconed(_ s: String) -> String? {
        guard Thread.isMainThread, !s.isEmpty else { return nil }
        return iconedTexts[s]
    }
    /// Whether tr() could put a character in: a placeholder parameter, or the key itself a name (translateIndividualWord)
    static func mayHaveIcons(_ key: String) -> Bool {
        key.contains("[") || key.contains("{") || character(for: key) != nil || Translations.statIcons[key] != nil
    }
}


/// Unciv's `text.toLabel()`: a Text of a string L() gave out shows tr()'s icons (our art, InlineIcons); any other string,
/// and a label Unciv makes with hideIcons (`Text(verbatim:)` here), is drawn as it is
extension Text {
    init(_ content: String) {
        if let iconed = FontRulesetIcons.iconed(content) { self = InlineIcons.text(iconed, size: 13) } else { self.init(verbatim: content) }
    }
}

/// `text.toTextButton()`: the same for a button's title
extension Button where Label == Text {
    init(_ title: String, action: @escaping @MainActor () -> Void) {
        self.init(action: action) { Text(title) }
    }
    init(_ title: String, role: ButtonRole?, action: @escaping @MainActor () -> Void) {
        self.init(role: role, action: action) { Text(title) }
    }
}
