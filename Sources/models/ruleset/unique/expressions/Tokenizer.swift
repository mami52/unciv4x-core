// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation

/// Mirror of Unciv `models/ruleset/unique/expressions/Tokenizer.kt`: the expression text as tokens - numbers,
/// identifiers (function names, unary words and named constants), `[countable]` terms with their braces nested,
/// and every other non-blank character on its own.
extension CountableExpression {
    enum Token: Equatable {
        case number(Double)
        case countable(String)
        case unary(UnaryOperator)
        case binary(BinaryOperator)
        case minus                      // Unciv UnaryOrBinaryOperators.Minus
        case function(Function)
        case openParen, closeParen, comma
        case start, end                 // Parser.StartToken / EndToken

        var canBeUnary: Bool { if case .unary = self { return true }; return self == .minus }
        var canBeBinary: Bool { if case .binary = self { return true }; return self == .minus }
        var unaryOperator: UnaryOperator? { if case .unary(let u) = self { return u }; return self == .minus ? .negation : nil }
        var binaryOperator: BinaryOperator? { if case .binary(let b) = self { return b }; return self == .minus ? .subtraction : nil }
    }

    /// Unciv `String.tokenize()` then `toToken()`; nil for what Unciv throws a ParsingError on.
    static func tokenize(_ text: String) -> [Token]? {
        let chars = Array(text)
        var raw: [String] = []
        var identStart = -1, numberStart = -1, braceStart = -1, braceLevel = 0
        func isNumberLiteral(_ c: Character) -> Bool { c == "." || ("0"..."9").contains(c) }
        for (pos, ch) in chars.enumerated() {
            if identStart >= 0 {
                if ch == "_" || ch.isLetter || ch.isNumber { continue }
                raw.append(String(chars[identStart..<pos])); identStart = -1
            } else if numberStart >= 0 {
                if isNumberLiteral(ch) { continue }
                let t = String(chars[numberStart..<pos])
                guard Double(t) != nil else { return nil }   // InvalidConstant
                raw.append(t); numberStart = -1
            }
            if ch.isWhitespace { continue }
            if braceStart >= 0 {
                if ch == "[" { braceLevel += 1 } else if ch == "]" { braceLevel -= 1 }
                if braceLevel == 0 {
                    if pos - braceStart <= 1 { return nil }   // EmptyBraces
                    raw.append(String(chars[braceStart...pos])); braceStart = -1
                }
            } else if ch.isLetter {
                identStart = pos
            } else if isNumberLiteral(ch) {
                numberStart = pos
            } else if ch == "[" {
                braceStart = pos; braceLevel += 1
            } else if ch == "]" {
                return nil   // UnmatchedBraces
            } else {
                raw.append(String(ch))
            }
        }
        if identStart >= 0 { raw.append(String(chars[identStart...])) }
        if numberStart >= 0 {
            let t = String(chars[numberStart...]); guard Double(t) != nil else { return nil }; raw.append(t)
        }
        if braceLevel > 0 { return nil }
        // toToken
        var out: [Token] = []
        for t in raw {
            guard let first = t.first else { return nil }   // EmptyExpression
            if isNumberLiteral(first) { guard let v = Double(t) else { return nil }; out.append(.number(v)); continue }
            if t == "," { out.append(.comma); continue }
            // Operator.of: the unary words and symbols, the binary symbols (with "-" the unary-or-binary minus),
            // the functions, the named constants and the parentheses
            if t == "-" { out.append(.minus); continue }
            if let u = UnaryOperator(rawValue: t) { out.append(.unary(u)); continue }
            if let b = BinaryOperator(rawValue: t) { out.append(.binary(b)); continue }
            if let f = Function(rawValue: t) { out.append(.function(f)); continue }
            if let c = namedConstants[t] { out.append(.number(c)); continue }
            if t == "(" { out.append(.openParen); continue }
            if t == ")" { out.append(.closeParen); continue }
            guard t.hasPrefix("["), t.hasSuffix("]") else { return nil }   // UnknownIdentifier
            out.append(.countable(String(t.dropFirst().dropLast())))
        }
        return out
    }
}
