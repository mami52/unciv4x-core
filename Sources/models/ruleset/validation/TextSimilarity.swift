// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation

/// Unciv TextSimilarity.kt (4.22.1): getTextDistance / getRelativeTextDistance, the mod checker's misspelling measure.
/// Walked on UTF-16 code units, as Kotlin's String indexing is.
enum TextSimilarity {
    private static func lower(_ c: UInt16) -> UInt16 {   // Char.lowercaseChar
        if c >= 65 && c <= 90 { return c + 32 }
        if c < 128 { return c }
        guard let s = Unicode.Scalar(c) else { return c }
        let l = Array(String(Character(s)).lowercased().utf16)
        return l.count == 1 ? l[0] : c
    }
    /// getTextDistance (TextSimilarity.kt:26-75)
    static func textDistance(_ a: [UInt16], _ b: [UInt16]) -> Int {
        var dist = 0, i1 = 0, i2 = 0
        while i1 < a.count && i2 < b.count {
            let c1 = a[i1], c2 = b[i2]
            if c1 == c2 { i1 += 1; i2 += 1; continue }
            if lower(c1) == lower(c2) { dist += 1; i1 += 1; i2 += 1; continue }
            let m1 = (i1..<a.count).first { a[$0] == c2 }
            let m2 = (i2..<b.count).first { b[$0] == c1 }
            if m1 == nil && m2 == nil { dist += 1; i1 += 1; i2 += 1; continue }
            let o1 = m1.map { $0 - i1 }, o2 = m2.map { $0 - i2 }
            if o2 == nil || (o1 != nil && o1! < o2!) {
                dist += o1!; i1 = m1! + 1; i2 += 1
            } else {
                dist += o2!; i1 += 1; i2 = m2! + 1
            }
        }
        dist += ((a.count - i1) + (b.count - i2)) / 2
        return dist
    }
    /// getRelativeTextDistance (TextSimilarity.kt:82-85): relative to the average length, the smaller of the forward and
    /// the reversed walk
    static func relativeTextDistance(_ text1: String, _ text2: String) -> Double {
        let a = Array(text1.utf16), b = Array(text2.utf16)
        func rel(_ x: [UInt16], _ y: [UInt16]) -> Double { Double(textDistance(x, y)) / Double(a.count + b.count) * 2.0 }
        return min(rel(a, b), rel(a.reversed(), b.reversed()))
    }
}
