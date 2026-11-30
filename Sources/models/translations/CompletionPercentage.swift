// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation

/// Unciv 5.0.1 (4c2f855e7) models/translations/CompletionPercentage.kt: a completion percentage with exactly one
/// fraction digit (0.0 .. 100.0), stored as tenths. The file form is always "99.9" / "98.0" / "33.7"; the display form
/// rounds the fraction down except from 99% up to (not including) 100%, which keep it - a single missing translation is
/// always "99.9".
struct CompletionPercentage: Comparable, Hashable {
    let tenths: Int
    private init(tenths: Int) { self.tenths = tenths }

    static let zero = CompletionPercentage(tenths: 0)
    static let complete = CompletionPercentage(tenths: 1000)

    /// toWholeInt: the whole-percent part
    var wholeInt: Int { tenths / 10 }
    /// toFileString: always one fraction digit, "100.0", "99.9", "98.0"
    var fileString: String { "\(tenths / 10).\(tenths % 10)" }
    /// toDisplayString: "100", "99.9", "98" - `if (tenths in 990..<1000) toFileString() else (tenths / 10).toString()`
    var displayString: String { (990..<1000).contains(tenths) ? fileString : String(tenths / 10) }

    static func < (a: CompletionPercentage, b: CompletionPercentage) -> Bool { a.tenths < b.tenths }

    /// parse: "99.9", "98.0" and the legacy integer form "98"; extra fraction digits are truncated; nil when malformed
    /// or out of range (`toIntOrNull` on each half: an optional sign and decimal digits, a Kotlin Int)
    static func parse(_ text: String) -> CompletionPercentage? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        func int(_ s: Substring) -> Int? {
            let digits = s.hasPrefix("-") || s.hasPrefix("+") ? s.dropFirst() : s
            guard !digits.isEmpty, digits.unicodeScalars.allSatisfy({ CharacterSet.decimalDigits.contains($0) }), let v = Int32(String(s)) else { return nil }
            return Int(v)
        }
        let dot = trimmed.firstIndex(of: ".")
        guard let whole = int(dot.map { trimmed[..<$0] } ?? trimmed[...]) else { return nil }
        var fraction = 0
        if let dot {
            guard let f = int(trimmed[trimmed.index(after: dot)...].prefix(1)) else { return nil }
            fraction = f
        }
        if whole < 0 || fraction < 0 { return nil }
        let tenths = whole * 10 + fraction
        return tenths > 1000 ? nil : CompletionPercentage(tenths: tenths)
    }
}
