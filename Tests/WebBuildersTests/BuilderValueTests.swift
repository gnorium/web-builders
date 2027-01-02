import CSSBuilder
import DOMBuilder
import JSBuilder
import SVGBuilder
import WebTypes
import XCTest

final class BuilderValueTests: XCTestCase {
  func testFunctionalPseudoSelectorsEscapeOneIdentifier() {
    XCTAssertEqual(CSS.PseudoElement.highlight("1 a)b").rawValue, #"::highlight(\31 \ a\)b)"#)
    XCTAssertEqual(CSS.PseudoElement(rawValue: "::highlight(a,b)")?.rawValue, #"::highlight(a\,b)"#)
    XCTAssertEqual(CSS.PseudoClass.dir("rtl),x").rawValue, #":dir(rtl\)\,x)"#)
    XCTAssertEqual(CSS.PseudoClass.dir("ltr").rawValue, ":dir(ltr)")
    XCTAssertNil(CSS.PseudoElement(rawValue: "::highlight()"))
    XCTAssertNil(CSS.PseudoElement(rawValue: "::highlight(  )"))
  }

  func testPseudoElementHighlightRoundTripsEscapedIdentifiers() {
    let names = [
      "find-all",
      "a,b",
      "1 a)b",
      "1",
      "-2",
      "-",
      " ",
      " a ",
      "a<b",
      "café",
      "हिन्दी",
      "a😀b",
    ]
    for name in names {
      let value = CSS.PseudoElement.highlight(name)
      let parsed = CSS.PseudoElement(rawValue: value.rawValue)
      XCTAssertEqual(parsed, value, "Failed round-trip for \(name)")
      XCTAssertEqual(parsed?.rawValue, value.rawValue, "Double-escaped \(name)")
    }

    // Hex escapes with CRLF and six-digit hex sequences decode cleanly without double-escaping.
    XCTAssertEqual(CSS.PseudoElement(rawValue: "::highlight(\\31\r\nx)"), .highlight("1x"))
    XCTAssertEqual(CSS.PseudoElement(rawValue: "::highlight(\\0000e9 x)"), .highlight("éx"))
    XCTAssertNil(CSS.PseudoElement(rawValue: "::highlight(a) + ::highlight(b)"))
    XCTAssertNil(CSS.PseudoElement(rawValue: "::highlight(a"))
  }

  func testPseudoClassRoundTripsSimpleAndFunctionalCases() {
    let cases: [CSS.PseudoClass] = [
      .root,
      .hover,
      .focusVisible,
      .firstChild,
      .readWrite,
      .nthChild(2),
      .nthChild("2n+1 of .item"),
      .nthOfType(3),
      .nthOfType("odd"),
      .has("> .child"),
      .has(":not(:is(.a, .b))"),
      .not(".disabled"),
      .not("[title=\"a)b\"]"),
      .not(.hover),
      .is(".a, :not(.b)"),
      .is(.focusVisible),
      .dir("ltr"),
      .dir("rtl"),
      .dir("rtl),x"),
      .dir("1 rtl"),
      .dir("café"),
    ]
    for pseudo in cases {
      let parsed = CSS.PseudoClass(rawValue: pseudo.rawValue)
      XCTAssertEqual(parsed, pseudo, "Failed round-trip for \(pseudo.rawValue)")
      XCTAssertEqual(parsed?.rawValue, pseudo.rawValue, "Mismatch for \(pseudo.rawValue)")
    }

    for invalid in [
      ":not()",
      ":not(  )",
      ":dir()",
      ":dir(  )",
      ":nth-child()",
      ":nth-of-type()",
      ":has()",
      ":is()",
      ":not(.a):hover",
      ":is(.a)(.b)",
      ":not(.a",
      ":not([a)",
      ":unknown",
    ] {
      XCTAssertNil(CSS.PseudoClass(rawValue: invalid), "Expected nil for \(invalid)")
    }
  }

  func testFontDisplayKeywordRoundTrips() {
    let keywords: [(FontDisplay, String)] = [
      (.auto, "auto"), (.block, "block"), (.swap, "swap"),
      (.fallback, "fallback"), (.optional, "optional"),
    ]
    for (keyword, text) in keywords {
      XCTAssertEqual(FontDisplay(rawValue: text), keyword)
      XCTAssertEqual(fontDisplay(keyword).value, text)
    }
    XCTAssertNotEqual(FontDisplay.swap, .block)
    XCTAssertNil(FontDisplay(rawValue: "SWAP"))
  }

  func testSVGFloatDimensionsUseThePromotedDoubleValue() {
    let x: Float = 0.1
    let elements: [DOM.Element] = [
      SVG.SVGTextElement().x(x).y(x).dx(x).dy(x).textLength(x),
      SVG.SVGTSpanElement().x(x).y(x).dx(x).dy(x).textLength(x),
      SVG.SVGMaskElement().x(x).y(x).width(x).height(x),
      SVG.SVGFilterElement().x(x).y(x).width(x).height(x),
      SVGContainerElement(name: "switch").x(x).y(x).width(x).height(x),
      feOffset().x(x).y(x).width(x).height(x),
    ]
    XCTAssertEqual(elements.map { $0.attributes.count }, [5, 5, 4, 4, 4, 4])
    for element in elements {
      for (_, value) in element.attributes {
        XCTAssertEqual(value, "0.10000000149011612px")
      }
    }
  }

  func testOrderedObjectEntriesAndServerDictionaryAgree() {
    let ordered = JSExpression.object([("a", .bool(true)), ("z", .null)])
    XCTAssertEqual(ordered.build(), "{ a: true, z: null }")
    #if !CLIENT
      let dictionary = object(["z": JSExpression.null, "a": .bool(true)])
      XCTAssertEqual(dictionary.build(), ordered.build())
    #endif
  }

  func testReservedWordsNeverUsePropertyShorthand() {
    for word in ["this", "true", "false", "null", "default", "class", "await", "yield", "enum", "private"] {
      let expression = JSExpression.objectMultiline([(word, .identifier(word))])
      XCTAssertEqual(expression.build(), "{\n  \(word): \(word)\n}")
    }
    let expression = JSExpression.objectMultiline([("Class", .identifier("Class"))])
    XCTAssertEqual(expression.build(), "{\n  Class\n}")
  }

  func testOnlySingleOrdinaryArrowParametersOmitParentheses() {
    for param in ["{ x }", "[x]", "...items", "x = 1", "await", "let", "class"] {
      let arrow = JSExpression.arrowFunction([JSIdentifier(param)], [])
      XCTAssertEqual(arrow.build(), "(\(param)) => {\n\n}")
    }
    XCTAssertEqual(JSExpression.arrowFunction([JSIdentifier("$x_1")], []).build(), "$x_1 => {\n\n}")
    XCTAssertEqual(JSExpression.arrowFunction([], []).build(), "() => {\n\n}")
    let pair = JSExpression.arrowFunction([JSIdentifier("x"), JSIdentifier("y")], [])
    XCTAssertEqual(pair.build(), "(x, y) => {\n\n}")
  }
}
