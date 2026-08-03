import Foundation

/// The Swift replacement for the book's SymPy equivalence check (ch. 3
/// amendment — no SymPy in Swift). A small exact-arithmetic evaluator over
/// the grammar the book's normalizer actually emits:
///
///   integers, decimals, rationals `(a)/(b)`, `sqrt(n)`, `**` powers with
///   integer exponents, factorials, unary minus, `+ - * /`, implicit
///   multiplication (`2x`, `(x+1)(x-1)`, `2sqrt(2)`), and `pi` (or any other
///   identifier) as an opaque symbol. Tuple-likes are split into parts by the
///   grader BEFORE parsing (Listing 3.9), so a comma here is a parse failure.
///
/// Arithmetic is exact-rational on overflow-checked `Int`; finite decimals
/// rationalize exactly in base 10 (0.5 == 1/2, but 0.333 != 1/3). Square
/// roots of nonnegative rationals reduce square factors (sqrt(8) == 2sqrt(2))
/// and division rationalizes single-radical divisors (1/sqrt(2) == sqrt(2)/2);
/// sqrt of anything non-numeric is an opaque atom compared structurally.
/// Anything outside the grammar parses to nil — including any backslash
/// (sympy chokes on `\pi`), `=`/`|`/`:`/`,`, leading-zero integers ("042"),
/// trailing-dot decimals ("3."), arithmetic overflow, and the
/// >2000-character garbage guard from `sympy_parser` (Listing 3.7:
/// `len(expr) > 2000 → None`) — mirroring the book's "parser returns None →
/// not equal unless strings matched" behavior.
///
/// The contract is NOT "reimplement SymPy" — it is "agree with the book's
/// grader on realistic inputs", which `verifier_corpus.json` pins (Ch03
/// parity test; target: zero exclusions in docs/divergences.md).
public struct MathExpr: Sendable, Equatable {
    /// Inputs longer than this parse to nil (book's garbage guard, §3.6).
    public static let maxParseLength = 2000

    /// Canonical form: combined, sorted sum of rational-coefficient terms.
    let canon: Canon

    /// Parses one normalized expression; nil when outside the grammar or over
    /// the length guard. Never throws on garbage — boundedness is a test
    /// (Ch03 test 8: 5,000-char input answers in < 50 ms).
    public static func parse(_ text: String) throws -> MathExpr? {
        guard text.count <= maxParseLength else { return nil }
        guard let canon = Parser.run(text) else { return nil }
        return MathExpr(canon: canon)
    }

    /// Exact symbolic equality of two parsed expressions: canonical forms are
    /// fully combined, so equivalence is equality of the canonical sums
    /// (the book's `simplify(gtruth - pred) == 0`).
    public func isEquivalent(to other: MathExpr) throws -> Bool {
        canon == other.canon
    }
}

// MARK: - Overflow-checked helpers

private func mulChecked(_ a: Int, _ b: Int) -> Int? {
    let (r, overflow) = a.multipliedReportingOverflow(by: b)
    return overflow ? nil : r
}

private func addChecked(_ a: Int, _ b: Int) -> Int? {
    let (r, overflow) = a.addingReportingOverflow(b)
    return overflow ? nil : r
}

/// gcd over nonnegative inputs; gcd(0, x) == x.
private func gcd(_ a: Int, _ b: Int) -> Int {
    var a = a, b = b
    while b != 0 { (a, b) = (b, a % b) }
    return a
}

private func pow10(_ k: Int) -> Int? {
    guard k >= 0 else { return nil }
    var r = 1
    for _ in 0..<k {
        guard let next = mulChecked(r, 10) else { return nil }
        r = next
    }
    return r
}

// MARK: - Exact rational arithmetic

extension MathExpr {
    /// Fully reduced exact rational: den > 0, gcd(|num|, den) == 1, and num is
    /// never Int.min (so negation is always safe). Every operation is
    /// overflow-checked and fails to nil, which surfaces as a parse failure.
    struct Rational: Equatable, Sendable {
        let num: Int
        let den: Int

        static let zero = Rational(num: 0, den: 1)
        static let one = Rational(num: 1, den: 1)

        static func make(_ n: Int, _ d: Int) -> Rational? {
            guard d != 0, n != Int.min, d != Int.min else { return nil }
            var n = n, d = d
            if d < 0 {
                n = -n
                d = -d
            }
            let g = Swift.max(gcd(abs(n), d), 1)
            return Rational(num: n / g, den: d / g)
        }

        var negated: Rational { Rational(num: -num, den: den) }
        var isZero: Bool { num == 0 }
        var isInteger: Bool { den == 1 }

        var inverted: Rational? {
            guard num != 0 else { return nil }
            return Rational.make(den, num)
        }

        func times(_ other: Rational) -> Rational? {
            // Cross-reduce first to keep intermediates small.
            let g1 = Swift.max(gcd(abs(num), other.den), 1)
            let g2 = Swift.max(gcd(abs(other.num), den), 1)
            guard let n = mulChecked(num / g1, other.num / g2),
                  let d = mulChecked(den / g2, other.den / g1)
            else { return nil }
            return Rational.make(n, d)
        }

        func plus(_ other: Rational) -> Rational? {
            guard let a = mulChecked(num, other.den),
                  let b = mulChecked(other.num, den),
                  let n = addChecked(a, b),
                  let d = mulChecked(den, other.den)
            else { return nil }
            return Rational.make(n, d)
        }
    }
}

// MARK: - Canonical form

extension MathExpr {
    /// An irreducible non-rational factor. Compared structurally — but the
    /// payloads are canonical forms, so e.g. sqrt(x+1) == sqrt(1+x).
    indirect enum Atom: Equatable, Sendable {
        case symbol(String)
        /// sqrt of a non-numeric expression (numeric radicands reduce into
        /// `Term.radicand` instead).
        case squareRoot(Canon)
        /// base ** exponent with a non-integer or symbolic exponent.
        case power(Canon, Canon)

        /// Stable sort/merge key.
        var key: String {
            switch self {
            case .symbol(let name): return "s:\(name)"
            case .squareRoot(let v): return "q:(\(v.key))"
            case .power(let base, let exp): return "p:(\(base.key))^(\(exp.key))"
            }
        }
    }

    struct AtomPower: Equatable, Sendable {
        var atom: Atom
        var exp: Int
    }

    /// coeff · sqrt(radicand) · ∏ atomᵢ^expᵢ, with radicand squarefree ≥ 1
    /// and atoms sorted by key.
    struct Term: Equatable, Sendable {
        var coeff: Rational
        var radicand: Int
        var atoms: [AtomPower]

        var monomialKey: String {
            "r\(radicand)|" + atoms.map { "\($0.atom.key)^\($0.exp)" }.joined(separator: "*")
        }
    }

    /// A sum of terms with like terms combined, zero coefficients dropped,
    /// and terms sorted by monomial key — so synthesized == is semantic
    /// equality within the supported algebra.
    struct Canon: Equatable, Sendable {
        var terms: [Term]

        static let zero = Canon(terms: [])

        static func constant(_ r: Rational) -> Canon {
            r.isZero ? .zero : Canon(terms: [Term(coeff: r, radicand: 1, atoms: [])])
        }

        static func atom(_ a: Atom) -> Canon {
            Canon(terms: [Term(coeff: .one, radicand: 1, atoms: [AtomPower(atom: a, exp: 1)])])
        }

        /// Combine like terms; nil on coefficient overflow.
        static func normalized(_ terms: [Term]) -> Canon? {
            var byKey: [String: Term] = [:]
            for term in terms where !term.coeff.isZero {
                let key = term.monomialKey
                if let existing = byKey[key] {
                    guard let sum = existing.coeff.plus(term.coeff) else { return nil }
                    var merged = existing
                    merged.coeff = sum
                    byKey[key] = merged
                } else {
                    byKey[key] = term
                }
            }
            let combined = byKey.filter { !$0.value.coeff.isZero }
            let sorted = combined.sorted { $0.key < $1.key }.map(\.value)
            return Canon(terms: sorted)
        }

        var key: String {
            terms.map { "\($0.coeff.num)/\($0.coeff.den)·\($0.monomialKey)" }.joined(separator: "+")
        }

        /// The plain rational value, when the whole sum is one.
        var asConstant: Rational? {
            if terms.isEmpty { return .zero }
            guard terms.count == 1, terms[0].radicand == 1, terms[0].atoms.isEmpty else { return nil }
            return terms[0].coeff
        }

        /// The single atom-free term (rational × radical), when that is the
        /// whole sum — the invertible shape division requires.
        var singleConstantTerm: Term? {
            guard terms.count == 1, terms[0].atoms.isEmpty else { return nil }
            return terms[0]
        }
    }
}

// MARK: - Tokenizer + recursive-descent parser/evaluator

extension MathExpr {
    enum Token: Equatable {
        case number(Rational)
        case name(String)
        case plus, minus, star, slash, starStar, lparen, rparen, bang
    }

    struct Parser {
        private let tokens: [Token]
        private var pos = 0
        /// Work budget: decremented on distribution and factor extraction so
        /// pathological inputs fail to nil instead of hanging.
        private var fuel = 200_000
        private var depth = 0

        static func run(_ text: String) -> Canon? {
            guard let tokens = tokenize(text) else { return nil }
            guard !tokens.isEmpty else { return nil }
            var parser = Parser(tokens: tokens)
            guard let value = parser.expression(), parser.pos == tokens.count else { return nil }
            return value
        }

        // MARK: Tokenizing

        private static func isDigit(_ c: Character) -> Bool { c.isASCII && c.isNumber }

        private static func digitsToInt(_ digits: [Character]) -> Int? {
            var value = 0
            for c in digits {
                guard let d = c.wholeNumberValue,
                      let shifted = mulChecked(value, 10),
                      let next = addChecked(shifted, d)
                else { return nil }
                value = next
            }
            return value
        }

        static func tokenize(_ text: String) -> [Token]? {
            let chars = Array(text)
            var tokens: [Token] = []
            var i = 0
            while i < chars.count {
                let c = chars[i]
                if c.isWhitespace {
                    i += 1
                } else if c.isLetter || c == "_" {
                    var j = i
                    while j < chars.count, chars[j].isLetter || chars[j] == "_" || isDigit(chars[j]) {
                        j += 1
                    }
                    tokens.append(.name(String(chars[i..<j])))
                    i = j
                } else if isDigit(c) || c == "." {
                    guard let (rational, next) = scanNumber(chars, from: i) else { return nil }
                    tokens.append(.number(rational))
                    i = next
                } else {
                    switch c {
                    case "+": tokens.append(.plus)
                    case "-": tokens.append(.minus)
                    case "/": tokens.append(.slash)
                    case "(": tokens.append(.lparen)
                    case ")": tokens.append(.rparen)
                    case "!": tokens.append(.bang)
                    case "*":
                        if i + 1 < chars.count, chars[i + 1] == "*" {
                            tokens.append(.starStar)
                            i += 1
                        } else {
                            tokens.append(.star)
                        }
                    default:
                        // Everything else — backslash, '=', '|', ':', ',',
                        // '[', ']', '^', '$', … — is outside the grammar.
                        return nil
                    }
                    i += 1
                }
            }
            return tokens
        }

        /// Scans one numeric literal starting at `start` (a digit or '.').
        /// Python literal rules apply: ".5" is fine, "3." is not (trailing
        /// dot), "042" is not (leading zero on an integer), "042.5"/"0e5" are
        /// fine. The value is the EXACT base-10 rational.
        private static func scanNumber(
            _ chars: [Character], from start: Int
        ) -> (Rational, next: Int)? {
            var i = start
            var intDigits: [Character] = []
            var fracDigits: [Character] = []
            while i < chars.count, isDigit(chars[i]) {
                intDigits.append(chars[i])
                i += 1
            }
            if i < chars.count, chars[i] == "." {
                i += 1
                while i < chars.count, isDigit(chars[i]) {
                    fracDigits.append(chars[i])
                    i += 1
                }
                guard !fracDigits.isEmpty else { return nil } // "3." / "."
            }
            // Exponent part only counts with at least one digit after e[+-]?;
            // otherwise the 'e' belongs to a following identifier ("2east").
            var expDigits: [Character] = []
            var expNegative = false
            var hasExponent = false
            if i < chars.count, chars[i] == "e" || chars[i] == "E" {
                var j = i + 1
                var negative = false
                if j < chars.count, chars[j] == "+" || chars[j] == "-" {
                    negative = chars[j] == "-"
                    j += 1
                }
                var digits: [Character] = []
                while j < chars.count, isDigit(chars[j]) {
                    digits.append(chars[j])
                    j += 1
                }
                if !digits.isEmpty {
                    hasExponent = true
                    expNegative = negative
                    expDigits = digits
                    i = j
                }
            }
            let isPlainInteger = fracDigits.isEmpty && !hasExponent
            if isPlainInteger, intDigits.count > 1, intDigits.first == "0",
               intDigits.contains(where: { $0 != "0" }) {
                return nil // Python rejects "042" (but "00" is 0)
            }
            guard var num = digitsToInt(intDigits + fracDigits),
                  var den = pow10(fracDigits.count)
            else { return nil }
            if hasExponent {
                guard let e = digitsToInt(expDigits), let scale = pow10(e) else { return nil }
                if expNegative {
                    guard let d = mulChecked(den, scale) else { return nil }
                    den = d
                } else {
                    guard let n = mulChecked(num, scale) else { return nil }
                    num = n
                }
            }
            guard let rational = Rational.make(num, den) else { return nil }
            return (rational, i)
        }

        // MARK: Grammar (Python precedence: + - < * / implicit < unary < ** < ! < primary)

        private func peek() -> Token? { pos < tokens.count ? tokens[pos] : nil }

        private mutating func match(_ token: Token) -> Bool {
            guard peek() == token else { return false }
            pos += 1
            return true
        }

        private mutating func expression() -> Canon? {
            depth += 1
            defer { depth -= 1 }
            guard depth <= 256 else { return nil } // CPython nesting limit-ish
            guard var left = term() else { return nil }
            while true {
                if match(.plus) {
                    guard let right = term(), let sum = add(left, right) else { return nil }
                    left = sum
                } else if match(.minus) {
                    guard let right = term(), let sum = add(left, negate(right)) else { return nil }
                    left = sum
                } else {
                    return left
                }
            }
        }

        private mutating func term() -> Canon? {
            guard var left = unary() else { return nil }
            while true {
                if match(.star) {
                    guard let right = unary(), let product = multiply(left, right) else { return nil }
                    left = product
                } else if match(.slash) {
                    guard let right = unary(), let quotient = divide(left, right) else { return nil }
                    left = quotient
                } else if startsOperand(peek()) {
                    // Implicit multiplication: "2x", "(x+1)(x-1)", "2sqrt(2)".
                    guard let right = unary(), let product = multiply(left, right) else { return nil }
                    left = product
                } else {
                    return left
                }
            }
        }

        private func startsOperand(_ token: Token?) -> Bool {
            switch token {
            case .number, .name, .lparen: return true
            default: return false
            }
        }

        private mutating func unary() -> Canon? {
            if match(.minus) {
                guard let value = unary() else { return nil }
                return negate(value)
            }
            if match(.plus) {
                return unary()
            }
            return power()
        }

        private mutating func power() -> Canon? {
            guard let base = postfix() else { return nil }
            if match(.starStar) {
                // Right-associative; the exponent is a unary so "2**-1" works.
                guard let exponent = unary() else { return nil }
                return raise(base, to: exponent)
            }
            return base
        }

        private mutating func postfix() -> Canon? {
            guard let value = primary() else { return nil }
            var bangs = 0
            while match(.bang) { bangs += 1 }
            switch bangs {
            case 0: return value
            case 1: return factorial(value, step: 1)
            case 2: return factorial(value, step: 2) // sympy's factorial2 ("3!!" == 3)
            default: return nil
            }
        }

        private mutating func primary() -> Canon? {
            switch peek() {
            case .number(let r):
                pos += 1
                return Canon.constant(r)
            case .name(let name):
                pos += 1
                if name == "sqrt" {
                    guard match(.lparen), let arg = expression(), match(.rparen) else { return nil }
                    return squareRoot(arg)
                }
                return Canon.atom(.symbol(name))
            case .lparen:
                pos += 1
                guard let value = expression(), match(.rparen) else { return nil }
                return value
            default:
                return nil
            }
        }

        // MARK: Algebra on canonical forms

        private func negate(_ v: Canon) -> Canon {
            Canon(terms: v.terms.map { term in
                var t = term
                t.coeff = t.coeff.negated
                return t
            })
        }

        private func add(_ a: Canon, _ b: Canon) -> Canon? {
            Canon.normalized(a.terms + b.terms)
        }

        private mutating func multiply(_ a: Canon, _ b: Canon) -> Canon? {
            fuel -= a.terms.count * b.terms.count
            guard fuel >= 0 else { return nil }
            var products: [Term] = []
            products.reserveCapacity(a.terms.count * b.terms.count)
            for x in a.terms {
                for y in b.terms {
                    guard let product = multiplyTerms(x, y) else { return nil }
                    products.append(product)
                }
            }
            return Canon.normalized(products)
        }

        private func multiplyTerms(_ x: Term, _ y: Term) -> Term? {
            guard var coeff = x.coeff.times(y.coeff) else { return nil }
            // sqrt(r₁)·sqrt(r₂) = g·sqrt((r₁/g)(r₂/g)) with g = gcd(r₁, r₂);
            // the co-prime squarefree parts keep the product squarefree.
            let g = Swift.max(gcd(x.radicand, y.radicand), 1)
            guard let radicand = mulChecked(x.radicand / g, y.radicand / g) else { return nil }
            if g > 1 {
                guard let scaled = coeff.times(Rational(num: g, den: 1)) else { return nil }
                coeff = scaled
            }
            // Merge-join the sorted atom lists, adding exponents.
            var atoms: [AtomPower] = []
            var i = 0, j = 0
            while i < x.atoms.count || j < y.atoms.count {
                if j == y.atoms.count {
                    atoms.append(x.atoms[i]); i += 1
                } else if i == x.atoms.count {
                    atoms.append(y.atoms[j]); j += 1
                } else {
                    let a = x.atoms[i], b = y.atoms[j]
                    let ka = a.atom.key, kb = b.atom.key
                    if ka < kb {
                        atoms.append(a); i += 1
                    } else if kb < ka {
                        atoms.append(b); j += 1
                    } else {
                        guard let exp = addChecked(a.exp, b.exp) else { return nil }
                        if exp != 0 { atoms.append(AtomPower(atom: a.atom, exp: exp)) }
                        i += 1; j += 1
                    }
                }
            }
            return Term(coeff: coeff, radicand: radicand, atoms: atoms)
        }

        /// 1/(c·sqrt(r)) = sqrt(r)/(c·r). Only atom-free single terms are
        /// invertible here; dividing by anything symbolic is a parse failure
        /// (the book's sympy handles those, but no corpus case needs it).
        private func inverse(_ v: Canon) -> Canon? {
            guard let t = v.singleConstantTerm, !t.coeff.isZero,
                  let scaled = t.coeff.times(Rational(num: t.radicand, den: 1)),
                  let coeff = scaled.inverted
            else { return nil }
            return Canon(terms: [Term(coeff: coeff, radicand: t.radicand, atoms: [])])
        }

        private mutating func divide(_ a: Canon, _ b: Canon) -> Canon? {
            guard let inv = inverse(b) else { return nil }
            return multiply(a, inv)
        }

        private mutating func intPower(_ base: Canon, _ exponent: Int) -> Canon? {
            precondition(exponent >= 0)
            var result = Canon.constant(.one)
            var square = base
            var k = exponent
            while k > 0 {
                if k & 1 == 1 {
                    guard let next = multiply(result, square) else { return nil }
                    result = next
                }
                k >>= 1
                if k > 0 {
                    guard let next = multiply(square, square) else { return nil }
                    square = next
                }
            }
            return result
        }

        private mutating func raise(_ base: Canon, to exponent: Canon) -> Canon? {
            if let e = exponent.asConstant {
                if e.isInteger {
                    if e.num >= 0 { return intPower(base, e.num) }
                    guard let inv = inverse(base) else { return nil }
                    return intPower(inv, -e.num)
                }
                if e.den == 2 {
                    // Half-integer exponent: v^(p/2) = sqrt(v)^p.
                    guard let root = squareRoot(base) else { return nil }
                    if e.num >= 0 { return intPower(root, e.num) }
                    guard let inv = inverse(root) else { return nil }
                    return intPower(inv, -e.num)
                }
            }
            // Symbolic (or other fractional) exponent: compare structurally.
            return Canon.atom(.power(base, exponent))
        }

        private mutating func squareRoot(_ v: Canon) -> Canon? {
            if v.terms.isEmpty { return .zero }
            if let t = v.singleConstantTerm, t.radicand == 1, t.coeff.num >= 0 {
                return squareRootOfRational(t.coeff)
            }
            // Non-numeric (or negative / nested-radical) radicand: opaque atom.
            return Canon.atom(.squareRoot(v))
        }

        /// sqrt(p/q) = (s/q)·sqrt(m) where p·q = s²·m with m squarefree.
        private mutating func squareRootOfRational(_ c: Rational) -> Canon? {
            if c.isZero { return .zero }
            guard let n = mulChecked(c.num, c.den) else { return nil }
            var m = n
            var s = 1
            var d = 2
            while d <= m / d {
                fuel -= 1
                guard fuel >= 0 else { return nil }
                if m % (d * d) == 0 {
                    m /= d * d
                    s *= d
                } else {
                    d += 1
                }
            }
            guard let coeff = Rational.make(s, c.den) else { return nil }
            if m == 1 { return Canon.constant(coeff) }
            return Canon(terms: [Term(coeff: coeff, radicand: m, atoms: [])])
        }

        /// n! (step 1) or sympy's factorial2 n!! (step 2), nonnegative
        /// integers only; anything else is a parse failure.
        private func factorial(_ v: Canon, step: Int) -> Canon? {
            guard let c = v.asConstant, c.isInteger, c.num >= 0, c.num <= 40 else { return nil }
            var product = 1
            var k = c.num
            while k > 1 {
                guard let next = mulChecked(product, k) else { return nil }
                product = next
                k -= step
            }
            return Canon.constant(Rational(num: product, den: 1))
        }
    }
}
