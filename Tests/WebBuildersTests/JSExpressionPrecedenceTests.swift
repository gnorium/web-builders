import JSBuilder
import WebTypes
import XCTest

final class JSExpressionPrecedenceTests: XCTestCase {
  private let a: JSExpression = .identifier("a")
  private let b: JSExpression = .identifier("b")
  private let c: JSExpression = .identifier("c")
  private let d: JSExpression = .identifier("d")
  private let e: JSExpression = .identifier("e")

  func testBinaryPrecedenceAndAssociativity() {
    XCTAssertEqual(JSExpression.binary("*", .binary("+", a, b), c).build(), "(a + b) * c")
    XCTAssertEqual(JSExpression.binary("*", a, .binary("+", b, c)).build(), "a * (b + c)")
    XCTAssertEqual(JSExpression.binary("+", a, .binary("*", b, c)).build(), "a + b * c")

    // Left-associative non-commutative operators parenthesize right-nested operands.
    XCTAssertEqual(JSExpression.binary("-", a, .binary("-", b, c)).build(), "a - (b - c)")
    XCTAssertEqual(JSExpression.binary("-", .binary("-", a, b), c).build(), "a - b - c")
    XCTAssertEqual(JSExpression.binary("/", a, .binary("/", b, c)).build(), "a / (b / c)")
    XCTAssertEqual(JSExpression.binary("/", .binary("/", a, b), c).build(), "a / b / c")
    XCTAssertEqual(JSExpression.binary("/", a, .binary("*", b, c)).build(), "a / (b * c)")

    // Right-associative exponentiation parenthesizes left-nested operands and unary bases.
    XCTAssertEqual(JSExpression.binary("**", .binary("**", a, b), c).build(), "(a ** b) ** c")
    XCTAssertEqual(JSExpression.binary("**", a, .binary("**", b, c)).build(), "a ** b ** c")
    XCTAssertEqual(JSExpression.binary("**", .unary("-", a), b).build(), "(-a) ** b")

    // Nullish coalescing cannot mix unparenthesized with && or ||.
    XCTAssertEqual(JSExpression.nullishCoalesce(.binary("||", a, b), c).build(), "(a || b) ?? c")
    XCTAssertEqual(JSExpression.nullishCoalesce(a, .binary("&&", b, c)).build(), "a ?? (b && c)")
    XCTAssertEqual(JSExpression.binary("||", .nullishCoalesce(a, b), c).build(), "(a ?? b) || c")
  }

  func testNestedTernaryParenthesization() {
    XCTAssertEqual(JSExpression.ternary(.ternary(a, b, c), d, e).build(), "(a ? b : c) ? d : e")
    XCTAssertEqual(JSExpression.ternary(a, .ternary(b, c, d), e).build(), "a ? (b ? c : d) : e")
    XCTAssertEqual(JSExpression.ternary(a, b, .ternary(c, d, e)).build(), "a ? b : c ? d : e")
    XCTAssertEqual(JSExpression.binary("+", .ternary(c, a, b), d).build(), "(c ? a : b) + d")
    XCTAssertEqual(JSExpression.binary("+", d, .ternary(c, a, b)).build(), "d + (c ? a : b)")
    XCTAssertEqual(JSExpression.ternary(.assign(a, b), c, d).build(), "(a = b) ? c : d")
  }

  func testUnaryAndAwaitParenthesization() {
    XCTAssertEqual(JSExpression.unary("!", .binary("&&", a, b)).build(), "!(a && b)")
    XCTAssertEqual(JSExpression.unary("-", .binary("+", a, b)).build(), "-(a + b)")
    XCTAssertEqual(JSExpression.unary("typeof", .binary("+", a, b)).build(), "typeof (a + b)")
    XCTAssertEqual(JSExpression.unary("-", .unary("-", a)).build(), "-(-a)")
    XCTAssertEqual(JSExpression.unary("-", .number(-1)).build(), "-(-1)")
    XCTAssertEqual(JSExpression.unary("+", .unary("+", a)).build(), "+(+a)")
    XCTAssertEqual(JSExpression.unary("!", .unary("!", a)).build(), "!!a")
    XCTAssertEqual(JSExpression.unary("!", .member(a, "flag")).build(), "!a.flag")
    XCTAssertEqual(JSExpression.awaitExpression(.binary("+", a, b)).build(), "await (a + b)")
  }

  func testMemberCallSubscriptAndOptionalChainReceivers() {
    XCTAssertEqual(JSExpression.member(.binary("+", a, b), "length").build(), "(a + b).length")
    XCTAssertEqual(JSExpression.methodCall(.unary("!", a), "toString", []).build(), "(!a).toString()")
    XCTAssertEqual(JSExpression.member(.ternary(c, a, b), "x").build(), "(c ? a : b).x")
    XCTAssertEqual(JSExpression.arrayAccess(.binary("+", a, b), .number(0)).build(), "(a + b)[0]")
    XCTAssertEqual(JSExpression.optionalChain(.binary("||", a, b), "run", []).build(), "(a || b)?.run()")
    XCTAssertEqual(JSExpression.methodCall(.number(1), "toString", []).build(), "(1).toString()")
    XCTAssertEqual(JSExpression.member(.object([("a", .number(1))]), "a").build(), "({ a: 1 }).a")
    XCTAssertEqual(JSExpression.member(.member(a, "b"), "c").build(), "a.b.c")
  }

  func testSwiftTernaryOperatorPrecedenceAndChaining() {
    XCTAssertEqual((a ?> b |> c).build(), "a ? b : c")
    XCTAssertEqual((a ?> b |> c ?> d |> e).build(), "a ? b : c ? d : e")
    XCTAssertEqual(((a > 0).expression ?> (b + 1).expression |> (c - 1).expression).build(), "(a > 0) ? b + 1 : c - 1")
  }

  func testMathAndTextCodecHelpersPreserveCommaExpressionArguments() {
    let pair = JSExpression.binary(",", .number(1.9), .number(3.2))
    XCTAssertEqual(JS.Math.floor(pair).build(), "Math.floor((1.9, 3.2))")
    XCTAssertEqual(JS.Math.ceil(pair).build(), "Math.ceil((1.9, 3.2))")
    XCTAssertEqual(JS.Math.min(pair, .number(2)).build(), "Math.min((1.9, 3.2), 2)")
    XCTAssertEqual(JS.Math.max(.number(1), pair).build(), "Math.max(1, (1.9, 3.2))")

    let bytePair = JSExpression.binary(",", a, b)
    XCTAssertEqual(TextDecoder().decode(bytePair).expression.build(), "new TextDecoder().decode((a, b))")
    XCTAssertEqual(TextEncoder().encode(bytePair).expression.build(), "new TextEncoder().encode((a, b))")
    XCTAssertEqual(TextDecoder().decode(a).expression.build(), "new TextDecoder().decode(a)")
    XCTAssertEqual(TextEncoder().encode(a).expression.build(), "new TextEncoder().encode(a)")
  }

  func testTypedClassicForInitializersParenthesizeExposedInOperators() {
    let inExpr = JSExpression.binary("in", .string("x"), .identifier("obj"))

    let letLoop = `for`(
      `let`(JSIdentifier("has"), inExpr),
      .identifier("has"),
      .assign(.identifier("has"), .bool(false))
    ) {}
    XCTAssertEqual(
      letLoop.render(indent: 0),
      "for (let has = (\"x\" in obj); has; has = false) {\n\n}"
    )

    let compoundInLoop = `for`(
      const(JSIdentifier("has"), .binary("&&", inExpr, .identifier("ready"))),
      .identifier("has"),
      .assign(.identifier("has"), .bool(false))
    ) {}
    XCTAssertEqual(
      compoundInLoop.render(indent: 0),
      "for (const has = (\"x\" in obj && ready); has; has = false) {\n\n}"
    )

    let varLoop = `for`(
      `var`(JSIdentifier("has"), .ternary(.identifier("ok"), .bool(false), inExpr)),
      .identifier("has"),
      .assign(.identifier("has"), .bool(false))
    ) {}
    XCTAssertEqual(
      varLoop.render(indent: 0),
      "for (var has = (ok ? false : \"x\" in obj); has; has = false) {\n\n}"
    )

    let exprLoop = `for`(
      .expression(.assign(.identifier("has"), inExpr)),
      .identifier("has"),
      .assign(.identifier("has"), .bool(false))
    ) {}
    XCTAssertEqual(
      exprLoop.render(indent: 0),
      "for ((has = \"x\" in obj); has; has = false) {\n\n}"
    )

    let letBracketLoop = `for`(
      .expression(.assign(.arrayAccess(.identifier("let"), .number(0)), .number(1))),
      .bool(false),
      .number(0)
    ) {}
    XCTAssertEqual(
      letBracketLoop.render(indent: 0),
      "for ((let[0] = 1); false; 0) {\n\n}"
    )

    // Non-exposed `in` (inside call arguments or unary parens) avoids redundant outer parentheses.
    let callLoop = `for`(
      `let`(JSIdentifier("has"), .call("check", [inExpr])),
      .identifier("has"),
      .assign(.identifier("has"), .bool(false))
    ) {}
    XCTAssertEqual(
      callLoop.render(indent: 0),
      "for (let has = check(\"x\" in obj); has; has = false) {\n\n}"
    )
  }

  func testLargeJSCollectionAndBodySerializationProducesExactOutput() {
    let count = 10_000
    let elements = Array(repeating: JSExpression.number(0), count: count)
    let renderedArray = JSExpression.array(elements).build()
    XCTAssertTrue(renderedArray.hasPrefix("[0, 0, "))
    XCTAssertTrue(renderedArray.hasSuffix(", 0, 0]"))
    XCTAssertEqual(renderedArray.utf8.count, 2 + count + (count - 1) * 2)

    var props: [(String, JSExpression)] = []
    props.reserveCapacity(1_000)
    for i in 0..<1_000 {
      props.append(("k\(i)", .number(Double(i))))
    }
    let renderedObj = JSExpression.object(props).build()
    XCTAssertTrue(renderedObj.hasPrefix("{ k0: 0, k1: 1, "))
    XCTAssertTrue(renderedObj.hasSuffix(", k999: 999 }"))

    let renderedMulti = JSExpression.objectMultiline(props).build()
    XCTAssertTrue(renderedMulti.hasPrefix("{\n  k0: 0,\n"))
    XCTAssertTrue(renderedMulti.hasSuffix("\n  k999: 999\n}"))

    let stmts = (0..<1_000).map { JSStatement.expression(.call("f", [.number(Double($0))])) }
    let renderedBlock = stmts.render(indent: 0)
    XCTAssertTrue(renderedBlock.hasPrefix("f(0);\nf(1);\n"))
    XCTAssertTrue(renderedBlock.hasSuffix("\nf(999);"))
  }

  func testTemplateLiteralPlaceholderMatchingPreservesLeftmostLongestOrderAndLinearScaling() {
    // Leftmost start beats a later-starting match even when the later match ends first or is longer.
    XCTAssertEqual(
      JSExpression.templateLiteral("abcdef", [("abcd", .number(1)), ("bc", .number(2))]).build(),
      "`${1}ef`"
    )
    XCTAssertEqual(
      JSExpression.templateLiteral(
        "xabcde",
        [("xabcdZ", .number(0)), ("ab", .number(1)), ("abc", .number(2)), ("bcde", .number(3))]
      ).build(),
      "`x${2}de`"
    )
    XCTAssertEqual(
      JSExpression.templateLiteral("abc", [("ab", .number(1)), ("bc", .number(2))]).build(),
      "`${1}c`"
    )

    // Overlapping prefix tower selects longest match at each leftmost position.
    XCTAssertEqual(
      JSExpression.templateLiteral(
        "aaaaaaaaa",
        [("a", .number(1)), ("aa", .number(2)), ("aaa", .number(3)), ("aaaa", .number(4))]
      ).build(),
      "`${4}${4}${1}`"
    )

    // Equal-length alternatives and first-listed duplicate tie-breaking.
    XCTAssertEqual(
      JSExpression.templateLiteral("tok tok", [("tok", .number(1)), ("tok", .number(2))]).build(),
      "`${1} ${1}`"
    )
    XCTAssertEqual(
      JSExpression.templateLiteral("abcd", [("ab", .number(1)), ("cd", .number(2))]).build(),
      "`${1}${2}`"
    )

    // Multibyte UTF-8 placeholders and empty/oversized placeholder edge cases.
    XCTAssertEqual(
      JSExpression.templateLiteral(
        "αβγδε📜αβ",
        [("αβ", .number(1)), ("αβγ", .number(2)), ("δε", .number(3)), ("📜", .string("scroll"))]
      ).build(),
      #"`${2}${3}${"scroll"}${1}`"#
    )
    XCTAssertEqual(
      JSExpression.templateLiteral("", [("a", .number(1))]).build(),
      "``"
    )
    XCTAssertEqual(
      JSExpression.templateLiteral("ab", [("", .number(0)), ("abcdef", .number(1))]).build(),
      "`ab`"
    )

    // Single-placeholder worst-case prefix backtracking input completes in linear time.
    let longA = String(repeating: "a", count: 32_768)
    let mismatchPattern = String(repeating: "a", count: 16_384) + "b"
    XCTAssertEqual(
      JSExpression.templateLiteral(longA, [(mismatchPattern, .number(1))]).build(),
      "`\(longA)`"
    )
    let matchInput = String(repeating: "a", count: 16_384) + mismatchPattern
    XCTAssertEqual(
      JSExpression.templateLiteral(matchInput, [(mismatchPattern, .number(42))]).build(),
      "`\(String(repeating: "a", count: 16_384))${42}`"
    )

    // Multi-placeholder adversarial backtracking input completes in linear time.
    let multiShort = String(repeating: "a", count: 10_000)
    let multiRendered = JSExpression.templateLiteral(
      multiShort,
      [("a", .number(1)), (String(repeating: "a", count: 4_096) + "b", .number(2))]
    ).build()
    XCTAssertEqual(multiRendered, "`\(String(repeating: "${1}", count: 10_000))`")
  }
}
