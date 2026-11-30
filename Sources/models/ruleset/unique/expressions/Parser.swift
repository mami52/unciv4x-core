// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation

/// Mirror of Unciv `models/ruleset/unique/expressions/Parser.kt`: the StateEngine - precedence climbing over the
/// tokens, a unary operator taking the next operand only, functions with comma-separated arguments and their arity
/// checked, every token consumed or the text is no expression (nil for any ParsingError).
extension CountableExpression {
    static func parse(_ text: String) -> Node? {
        guard let tokens = tokenize(text) else { return nil }
        var engine = StateEngine(tokens: tokens)
        return engine.buildAST()
    }

    private struct StateEngine {
        let tokens: [Token]
        var index = -1
        var current: Token = .start
        var openParentheses = 0
        var failed = false

        init(tokens: [Token]) { self.tokens = tokens }

        mutating func next() {
            if current == .openParen { openParentheses += 1 }
            else if current == .closeParen {
                if openParentheses == 0 { failed = true; return }   // UnmatchedParentheses
                openParentheses -= 1
            }
            index += 1
            current = index < tokens.count ? tokens[index] : .end
        }

        mutating func expect(_ token: Token) -> Bool {
            if current == token { return true }
            failed = true
            return false
        }

        mutating func fetchOperand() -> Node? {
            if failed { return nil }
            if current == .start { next() }
            if current.canBeUnary, let op = current.unaryOperator {
                next()
                guard let operand = fetchOperand() else { return nil }
                return .unary(op, operand)
            }
            if case .function(let f) = current {
                next()
                guard expect(.openParen) else { return nil }
                next()
                var args: [Node] = []
                guard let first = expression(0) else { return nil }
                args.append(first)
                while current == .comma {
                    next()
                    guard let a = expression(0) else { return nil }
                    args.append(a)
                }
                guard expect(.closeParen) else { return nil }
                next()
                guard args.count >= 2 else { failed = true; return nil }   // Max / Min: 2..Int.MAX_VALUE
                return .function(f, args)
            }
            if current == .openParen {
                next()
                guard let node = expression(0), expect(.closeParen) else { return nil }
                next()
                return node
            }
            if case .number(let v) = current { next(); return failed ? nil : .constant(v) }
            if case .countable(let t) = current { next(); return failed ? nil : .countable(t) }
            failed = true   // MissingOperand
            return nil
        }

        mutating func expression(_ minPrecedence: Int) -> Node? {
            guard var result = fetchOperand() else { return nil }
            while !failed, current.canBeBinary, let op = current.binaryOperator {
                if op.precedence < minPrecedence { break }
                next()
                let newPrecedence = op.isLeftAssociative ? op.precedence + 1 : op.precedence
                guard let right = expression(newPrecedence) else { return nil }
                result = .binary(op, result, right)
            }
            return failed ? nil : result
        }

        mutating func buildAST() -> Node? {
            guard let node = expression(0), !failed, expect(.end) else { return nil }
            return node
        }
    }
}
