import CSSBuilder
import CSSOMBuilder
import DOMBuilder
import HTMLBuilder
import JSBuilder
import WebTypes
import XMLBuilder
import XCTest

final class Wave21BuildersAuditTests: XCTestCase {

  // MARK: - #9 XML text vs attribute escaping

  func testXMLEscapeDifferentiatesTextAndAttributeContexts() {
    XCTAssertEqual(
      XML.Element.escape("a\tb\nc\rd&<>\"'\u{00}\u{0B}\u{1F}\u{FFFE}\u{FFFF}"),
      "a\tb\nc&#13;d&amp;&lt;&gt;&quot;&apos;"
    )
    XCTAssertEqual(
      XML.Element.escapeAttribute("a\tb\nc\rd&<>\"'\u{00}\u{0B}\u{1F}\u{FFFE}\u{FFFF}"),
      "a&#9;b&#10;c&#13;d&amp;&lt;&gt;&quot;&apos;"
    )
  }

  func testXMLElementAndDocumentUseContextAwareEscaping() {
    let el = XML.Element(
      name: "entry",
      attributes: [("title", "col1\tcol2\nline2\r&\"'<")],
      text: "body\tline1\r\nline2&<>"
    )
    XCTAssertEqual(
      el.render(),
      "<entry title=\"col1&#9;col2&#10;line2&#13;&amp;&quot;&apos;&lt;\">body\tline1&#13;\nline2&amp;&lt;&gt;</entry>"
    )

    let mixed = XML.Element(name: "p", attributes: [("k", "a\tb\nc\rd")])
    mixed.children = [XML.Text("x\ty\nz\rw")]
    XCTAssertEqual(
      mixed.render(),
      "<p k=\"a&#9;b&#10;c&#13;d\">x\ty\nz&#13;w</p>"
    )

    let doc = XML.Document(
      root: XML.Element(name: "root", text: "ok\r"),
      declaration: "",
      namespace: "urn:example\t\n\r"
    )
    XCTAssertEqual(
      doc.render(),
      "<root xmlns=\"urn:example&#9;&#10;&#13;\">ok&#13;</root>"
    )
  }

  // MARK: - #25 IconSprite symbol id escaping

  func testIconSpriteEscapesSymbolIDAttribute() {
    let html = DOM.IconSprite.renderingStandalone {
      DOM.IconSprite.current?.register(
        id: "x\" onclick=\"alert(1)&<>",
        viewBox: "0 0 10 10",
        shapes: "<path d=\"M0 0\"/>"
      )
      return "<svg><use href=\"#safe\"></use></svg>"
    }

    XCTAssertTrue(
      html.contains("<symbol id=\"x&quot; onclick=&quot;alert(1)&amp;&lt;&gt;\" viewBox=\"0 0 10 10\"><path d=\"M0 0\"/></symbol>"),
      "Expected escaped symbol id and intact shapes, got: \(html)"
    )
    XCTAssertFalse(html.contains("onclick=\"alert(1)"))
  }

  // MARK: - #26 Inline style semicolon separation

  func testInlineStyleMergeInsertsSemicolonOnlyWhenMissing() {
    let flexDecl = CSSOM.CSSStyleDeclaration()
    flexDecl.setProperty("display", "flex")
    let inlineRule = CSSOM.CSSStyleRule("", style: flexDecl)

    let missingSemi = processStyleBlock(
      cssItems: [inlineRule],
      prefix: true,
      className: "",
      existingStyle: "color:red"
    )
    XCTAssertEqual(missingSemi.inlineStyle, "color:red; display: flex;")

    let hasSemi = processStyleBlock(
      cssItems: [inlineRule],
      prefix: true,
      className: "",
      existingStyle: "color: red;"
    )
    XCTAssertEqual(hasSemi.inlineStyle, "color: red; display: flex;")

    let trailingSpacesNoSemi = processStyleBlock(
      cssItems: [inlineRule],
      prefix: true,
      className: "",
      existingStyle: "  color: red   "
    )
    XCTAssertEqual(trailingSpacesNoSemi.inlineStyle, "color: red; display: flex;")

    let trailingSpacesWithSemi = processStyleBlock(
      cssItems: [inlineRule],
      prefix: true,
      className: "",
      existingStyle: "  color: red;   "
    )
    XCTAssertEqual(trailingSpacesWithSemi.inlineStyle, "color: red; display: flex;")

    let whitespaceOnly = processStyleBlock(
      cssItems: [inlineRule],
      prefix: true,
      className: "",
      existingStyle: "  \t\n  "
    )
    XCTAssertEqual(whitespaceOnly.inlineStyle, "display: flex;")

    let nilExisting = processStyleBlock(
      cssItems: [inlineRule],
      prefix: true,
      className: "",
      existingStyle: nil
    )
    XCTAssertEqual(nilExisting.inlineStyle, "display: flex;")

    let rendered = div()
      .addingAttribute("style", "color:red")
      .style { display("flex") }
      .render()
    XCTAssertEqual(rendered, "<div style=\"color:red; display: flex;\"></div>")
  }

  // MARK: - #27 Quote-aware `&` replacement for classless roots

  func testClasslessRootAmpersandReplacementPreservesQuotedAmpersands() {
    let outerRule = selector("&[data-label=\"A&B\"]") {
      color("red")
    }
    let quotedOnlyRule = selector("[data-label='C&D']") {
      color("green")
    }

    var outerResult: (inlineStyle: String, didAppendGlobalStyles: Bool) = ("", false)
    let outerCollector = HTMLGlobalStyle.collecting {
      outerResult = processStyleBlock(
        cssItems: [outerRule, quotedOnlyRule],
        prefix: true,
        className: "",
        existingStyle: nil
      )
    }
    XCTAssertEqual(outerResult.inlineStyle, "")
    XCTAssertTrue(outerResult.didAppendGlobalStyles)
    let outerCSS = outerCollector.getAndReset()
    XCTAssertTrue(outerCSS.contains("[data-label=\"A&B\"] {"), "Unexpected CSS: \(outerCSS)")
    XCTAssertTrue(outerCSS.contains("[data-label='C&D'] {"), "Unexpected CSS: \(outerCSS)")

    let bareRootWithNested = selector("&") {
      display("flex")
      selector("&[data-x=\"1&2\"]") {
        color("blue")
      }
      selector("&[data-y='3&4']") {
        color("purple")
      }
      selector("&") {
        color("black")
      }
    }

    var nestedResult: (inlineStyle: String, didAppendGlobalStyles: Bool) = ("", false)
    let nestedCollector = HTMLGlobalStyle.collecting {
      nestedResult = processStyleBlock(
        cssItems: [bareRootWithNested],
        prefix: true,
        className: "",
        existingStyle: nil
      )
    }
    XCTAssertEqual(nestedResult.inlineStyle, "display: flex; color: black;")
    XCTAssertTrue(nestedResult.didAppendGlobalStyles)
    let nestedCSS = nestedCollector.getAndReset()
    XCTAssertTrue(nestedCSS.contains("[data-x=\"1&2\"] {"), "Unexpected CSS: \(nestedCSS)")
    XCTAssertTrue(nestedCSS.contains("[data-y='3&4'] {"), "Unexpected CSS: \(nestedCSS)")
  }

  // MARK: - #28 JS `for` initializer strips at most one trailing semicolon

  func testForLoopInitializerPreservesSemicolonsInsideStringLiterals() {
    let loop = `for`(
      `let`(JSIdentifier("s"), .string("a;b")),
      .binary("<", .identifier("i"), .number(10)),
      .postIncrement("i")
    ) {
      JSStatement.expression(.call("use", [.identifier("s")]))
    }
    XCTAssertEqual(
      loop.render(indent: 0),
      "for (let s = \"a;b\"; i < 10; i++) {\n  use(s);\n}"
    )

    let trailingInString = `for`(
      `let`(JSIdentifier("s"), .string("a;b;")),
      .binary("<", .identifier("i"), .number(1)),
      .postIncrement("i")
    ) {
      JSStatement.raw("break;")
    }
    XCTAssertEqual(
      trailingInString.render(indent: 0),
      "for (let s = \"a;b;\"; i < 1; i++) {\n  break;\n}"
    )

    let noTrailingSemicolon = `for`(
      .raw("let s = \"p;q\""),
      .binary("<", .identifier("i"), .number(1)),
      .postIncrement("i")
    ) {
      JSStatement.raw("break;")
    }
    XCTAssertEqual(
      noTrailingSemicolon.render(indent: 0),
      "for (let s = \"p;q\"; i < 1; i++) {\n  break;\n}"
    )
  }

  // MARK: - #29 Exponentiation left operand negative number literals

  func testExponentiationParenthesizesNegativeNumberLeftOperands() {
    XCTAssertEqual(JSExpression.binary("**", .number(-2), .number(2)).build(), "(-2) ** 2")
    XCTAssertEqual(JSExpression.binary("**", .number(-0.0), .number(2)).build(), "(-0) ** 2")
    XCTAssertEqual(
      JSExpression.binary("**", .number(-Double.infinity), .number(2)).build(),
      "(-Infinity) ** 2"
    )

    // Non-negative numbers and NaN do not emit a leading unary minus and need no parentheses.
    XCTAssertEqual(JSExpression.binary("**", .number(2), .number(3)).build(), "2 ** 3")
    XCTAssertEqual(JSExpression.binary("**", .number(0.0), .number(2)).build(), "0 ** 2")
    XCTAssertEqual(
      JSExpression.binary("**", .number(Double.infinity), .number(2)).build(),
      "Infinity ** 2"
    )
    XCTAssertEqual(JSExpression.binary("**", .number(Double.nan), .number(2)).build(), "NaN ** 2")
    XCTAssertEqual(JSExpression.binary("**", .number(-Double.nan), .number(2)).build(), "NaN ** 2")
    // Right-hand negative number is valid JS without parentheses.
    XCTAssertEqual(JSExpression.binary("**", .number(2), .number(-3)).build(), "2 ** -3")
  }

  // MARK: - #30 `__proto__` computed object key & shorthand exclusion

  func testProtoKeyUsesComputedPropertySyntaxAndDisablesShorthand() {
    let inlineObj = JSExpression.object([
      ("__proto__", .object([("polluted", .bool(true))])),
      ("safe", .number(1)),
    ])
    XCTAssertEqual(
      inlineObj.build(),
      "{ [\"__proto__\"]: { polluted: true }, safe: 1 }"
    )

    let multilineObj = JSExpression.objectMultiline([
      ("__proto__", .object([("polluted", .bool(true))])),
    ])
    XCTAssertEqual(
      multilineObj.build(),
      "{\n  [\"__proto__\"]: { polluted: true }\n}"
    )

    let multilineShorthandAttempt = JSExpression.objectMultiline([
      ("foo", .identifier("foo")),
      ("__proto__", .identifier("__proto__")),
    ])
    XCTAssertEqual(
      multilineShorthandAttempt.build(),
      "{\n  foo,\n  [\"__proto__\"]: __proto__\n}"
    )

    let multilineMethod = JSExpression.objectMultiline([
      ("__proto__", .anonymousFunction([], [.return(.null)])),
    ])
    XCTAssertEqual(
      multilineMethod.build(),
      "{\n  [\"__proto__\"]: function() {\n    return null;\n  }\n}"
    )
  }
}
