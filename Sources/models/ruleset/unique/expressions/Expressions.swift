// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation

/// Mirror of Unciv `models/ruleset/unique/expressions/Expressions.kt`: the countable that accepts arithmetic
/// over numbers and `[countable]` terms, e.g. `([[Melee] Units] + 1) / [Cities]` or `max([Cities], 2) - 1`.
enum CountableExpression {
    /// Unciv Expressions.eval: `parse(parameterText).node?.eval(gameContext)?.roundToInt()` - nil when the text does
    /// not parse (Countables.Expression does not match it). A `[countable]` term is resolved through `resolve` while
    /// the tree is evaluated, and one that resolves to nothing counts 0 (Node.Countable's "surprised pikachu face").
    static func eval(_ text: String, resolve: (String) -> Int?) -> Int? {
        guard let node = parse(text) else { return nil }
        let v = node.eval(resolve)
        // Kotlin Double.roundToInt(): Math.round, clamped to the Int range (the infinities too); NaN throws there (an `x % 0`), nil here
        return try? Stats.kotlinRoundToInt(v)
    }

    /// Unciv Node: the expression tree, evaluated in Double.
    indirect enum Node {
        case constant(Double)
        case countable(String)
        case unary(UnaryOperator, Node)
        case binary(BinaryOperator, Node, Node)
        case function(Function, [Node])

        func eval(_ resolve: (String) -> Int?) -> Double {
            switch self {
            case .constant(let v): return v
            case .countable(let text): return resolve(text).map(Double.init) ?? 0
            case .unary(let op, let operand): return op.apply(operand.eval(resolve))
            case .binary(let op, let l, let r): return op.apply(l.eval(resolve), r.eval(resolve))
            case .function(let f, let args): return f.apply(args.map { $0.eval(resolve) })
            }
        }
    }

    /// Unciv Operator.UnaryOperators
    enum UnaryOperator: String {
        case negation = "-", ciel = "√", abs = "abs", sqrt2 = "sqrt", floor = "floor", ceil = "ceil"
        func apply(_ x: Double) -> Double {
            switch self {
            case .negation: return -x
            case .ciel, .sqrt2: return x.squareRoot()
            case .abs: return Swift.abs(x)
            case .floor: return x.rounded(.down)
            case .ceil: return x.rounded(.up)
            }
        }
    }

    /// Unciv Operator.BinaryOperators: precedence (higher first) and associativity
    enum BinaryOperator: String {
        case addition = "+", subtraction = "-", multiplication = "*", division = "/", remainder = "%", exponent = "^"
        var precedence: Int {
            switch self {
            case .addition, .subtraction: return 2
            case .multiplication, .division, .remainder: return 3
            case .exponent: return 4
            }
        }
        var isLeftAssociative: Bool { self != .exponent }
        func apply(_ l: Double, _ r: Double) -> Double {
            switch self {
            case .addition: return l + r
            case .subtraction: return l - r
            case .multiplication: return l * r
            case .division: return r == 0 ? 0 : l / r
            // true modulo, always non-negative: `((left % right) + right) % right` (Kotlin's % is truncatingRemainder)
            case .remainder: return (l.truncatingRemainder(dividingBy: r) + r).truncatingRemainder(dividingBy: r)
            case .exponent: return Foundation.pow(l, r)
            }
        }
    }

    /// Unciv Operator.Functions: `max` and `min` of two or more arguments
    enum Function: String {
        case max, min
        func apply(_ args: [Double]) -> Double {
            switch self {
            case .max: return args.max() ?? 0
            case .min: return args.min() ?? 0
            }
        }
    }

    /// Unciv Operator.NamedConstants
    static let namedConstants: [String: Double] = ["pi": Double.pi, "π": Double.pi, "e": M_E]
}
