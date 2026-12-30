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
