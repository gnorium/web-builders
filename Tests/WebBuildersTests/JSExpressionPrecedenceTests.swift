import JSBuilder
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
}
