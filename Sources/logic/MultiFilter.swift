// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation

/// Mirror of Unciv `logic/MultiFilter.kt`: implements `and` and `not` logic on top of a single-filter function.
///
/// Syntax:
///   - `and`: `{filter1} {filter2}`... (can repeat as needed)
///   - `not`: `non-[filter]`
/// The process's environment, read once: `ProcessInfo.processInfo.environment` builds the whole dictionary anew on
/// every read, and the measuring switches (EVLOG, NOSTATCACHE, WT_CITY...) are asked for on the game's hottest paths.
/// Nothing in the app changes its own environment.
enum ProcEnv {
    private static let all = ProcessInfo.processInfo.environment
    static subscript(_ key: String) -> String? { all[key] }
}

enum MultiFilter {
    private static let andPrefix = "{"
    private static let andSeparator = "} {"
    private static let andSuffixChar: Character = "}"
    private static let notPrefix = "non-["
    private static let notSuffix = "]"

    /// - Parameters:
    ///   - input: The complex filtering term
    ///   - filterFunction: The single filter implementation, which receives the term as written
    static func multiFilter(_ input: String, _ filterFunction: (String) -> Bool) -> Bool {
        // A term that starts with neither '{' nor 'n' nor white space is neither an `and` nor a `not` however it is
        // trimmed - nearly every filter asked ("Farm", "in all cities", "Land") - and goes to the single filter as written.
        if let first = input.utf8.first, first != UInt8(ascii: "{"), first != UInt8(ascii: "n"), first > 0x20, first < 0x80 { return filterFunction(input) }
        let f = input.trimmingCharacters(in: .whitespaces)
        if isAnd(f) { return getAndFilters(f).allSatisfy { multiFilter($0, filterFunction) } }
        if isNot(f) { return !multiFilter(getNotFilter(f), filterFunction) }
        return filterFunction(input)
    }

    /// Unciv MultiFilter.isAnd: startsWith('{') && endsWith('}') && contains("} {") -
    /// without the separator the term is a plain filter, not an and-filter.
    static func isAnd(_ input: String) -> Bool { input.hasPrefix(andPrefix) && input.hasSuffix(String(andSuffixChar)) && input.contains(andSeparator) }

    static func getAndFilters(_ input: String) -> [String] {
        input.split(separator: andSuffixChar)
            .map { $0.replacingOccurrences(of: andPrefix, with: "").trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    static func isNot(_ input: String) -> Bool { input.hasPrefix(notPrefix) && input.hasSuffix(notSuffix) }

    static func getNotFilter(_ input: String) -> String { String(input.dropFirst(notPrefix.count).dropLast(notSuffix.count)) }

    /// Unciv MultiFilter.getAllSingleFilters (MultiFilter.kt:45-55): the single filters of a term, an `and` resolved and a
    /// `not` taken off - with Unciv's own getAndFilters, `removeSurrounding("{", "}")` split at "} {" (:58), nothing trimmed
    static func getAllSingleFilters(_ input: String) -> [String] {
        if isAnd(input) {
            let inner = String(input.dropFirst(andPrefix.count).dropLast(1))
            return inner.components(separatedBy: andSeparator).flatMap { getAllSingleFilters($0) }
        }
        if isNot(input) { return getAllSingleFilters(getNotFilter(input)) }
        return [input]
    }
}
