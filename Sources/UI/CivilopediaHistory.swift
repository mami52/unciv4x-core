// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation

/// Mirror of Unciv 4.22.15 `ui/screens/civilopediascreen/CivilopediaHistory.kt` (8349837c0): the pages the Civilopedia
/// has shown, kept for as long as the app runs, so the back button (and its long-press menu, CivilopediaHistoryMenu)
/// can return to them and a plain re-open resumes where the pedia was left.
/// `scroll` is where the entry's text was scrolled to: Unciv keeps flavourScroll.scrollY, we keep the index of the
/// text line at the top (nil = the top of the page).
enum CivilopediaHistory {
    private static let maxDepth = 50

    struct Entry: Equatable {
        let category: String
        let entry: String
        var scroll: Int?
        func sameEntry(_ category: String, _ entry: String) -> Bool { self.category == category && self.entry == entry }
    }

    nonisolated(unsafe) private static var stack: [Entry] = []
    nonisolated(unsafe) private(set) static var position = 0
    nonisolated(unsafe) private static var navigatingAwayFrom = -1
    nonisolated(unsafe) private static var context: [String]? = nil

    static var entries: [Entry] { stack }

    /// Unciv setContext(ruleset): `ruleset.mods.ifEmpty { listOf(ruleset.name) }` - the history starts over when the
    /// ruleset's composition changes
    static func setContext(_ rulesets: [String]) {
        if context == rulesets { return }
        clear()
        context = rulesets
    }

    static func clear() {
        stack.removeAll()
        position = 0
        navigatingAwayFrom = -1
        context = nil
    }

    /// Unciv push: the same entry as the current one only updates its scroll; entries ahead of the position are pruned;
    /// at most 50 are kept, the oldest dropped. Ignored (Unciv: `check` fails) while navigateTo runs.
    static func push(_ category: String, _ entry: String, scroll: Int?) {
        guard navigatingAwayFrom == -1 else { return }
        if stack.indices.contains(position) && stack[position].sameEntry(category, entry) { return updateScroll(at: position, scroll) }
        if position + 1 < stack.count { stack.removeSubrange((position + 1)...) }
        stack.append(Entry(category: category, entry: entry, scroll: scroll))
        if stack.count > maxDepth { stack.removeFirst() }
        position = stack.count - 1
    }

    /// Unciv updateScroll(category, entry, scroll): the current entry's, or the one being left while navigateTo runs;
    /// silently ignored when category/entry are not that entry
    static func updateScroll(_ category: String, _ entry: String, _ scroll: Int?) {
        let index = navigatingAwayFrom < 0 ? position : navigatingAwayFrom
        guard stack.indices.contains(index), stack[index].sameEntry(category, entry) else { return }
        updateScroll(at: index, scroll)
    }

    /// Unciv back: one step back, skipping entries `isValid` rejects; false when there is none
    @discardableResult
    static func back(isValid: (Entry) -> Bool = { _ in true }, _ action: (Entry) -> Void) -> Bool {
        let index = findPosition(-1, isValid)
        if index < 0 { return false }
        navigateTo(index, stack[index], action)
        return true
    }
    static func hasBack(isValid: (Entry) -> Bool = { _ in true }) -> Bool { findPosition(-1, isValid) >= 0 }

    static func forward(isValid: (Entry) -> Bool = { _ in true }, _ action: (Entry) -> Void) {
        let index = findPosition(1, isValid)
        if index < 0 { return }
        navigateTo(index, stack[index], action)
    }
    static func hasForward(isValid: (Entry) -> Bool = { _ in true }) -> Bool { findPosition(1, isValid) >= 0 }

    private static func findPosition(_ direction: Int, _ isValid: (Entry) -> Bool) -> Int {
        var index = position + direction
        while stack.indices.contains(index) {
            if isValid(stack[index]) { return index }
            index += direction
        }
        return -1
    }

    static func current() -> Entry? { stack.indices.contains(position) ? stack[position] : nil }
    static var isEmpty: Bool { stack.isEmpty }

    /// Unciv navigateTo: the position moves first; while `action` runs push is refused and updateScroll goes to the
    /// entry being left
    static func navigateTo(_ index: Int, _ entry: Entry, _ action: (Entry) -> Void) {
        guard stack.indices.contains(index), stack[index].sameEntry(entry.category, entry.entry) else { return }
        navigatingAwayFrom = position
        position = index
        defer { navigatingAwayFrom = -1 }
        action(entry)
    }

    private static func updateScroll(at index: Int, _ scroll: Int?) {
        if stack[index].scroll == scroll { return }
        stack[index].scroll = scroll
    }
}
