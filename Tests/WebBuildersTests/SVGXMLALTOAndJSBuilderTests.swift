import ALTOBuilder
import DOMBuilder
import Foundation
#if canImport(FoundationXML)
  import FoundationXML
#endif
import HTMLBuilder
import JSBuilder
#if canImport(JavaScriptCore)
  import JavaScriptCore
#endif
import MathMLBuilder
import SVGBuilder
import WebTypes
import XMLBuilder
import XCTest

private final class NamespaceCapturingXMLDelegate: NSObject, XMLParserDelegate {
  struct ParsedElement {
    let namespaceURI: String
    let localName: String
    let attributes: [String: String]
    var text: String
  }

  var elements: [ParsedElement] = []
  private var openIndices: [Int] = []

  func parser(
    _ parser: XMLParser,
    didStartElement elementName: String,
    namespaceURI: String?,
    qualifiedName qName: String?,
    attributes attributeDict: [String: String]
  ) {
    let idx = elements.count
    elements.append(
      ParsedElement(
        namespaceURI: namespaceURI ?? "",
        localName: elementName,
        attributes: attributeDict,
        text: ""
      )
    )
    openIndices.append(idx)
  }

  func parser(_ parser: XMLParser, foundCharacters string: String) {
    for idx in openIndices {
      elements[idx].text.append(string)
    }
  }

  func parser(
    _ parser: XMLParser,
    didEndElement elementName: String,
    namespaceURI: String?,
    qualifiedName qName: String?
  ) {
    _ = openIndices.popLast()
  }
}

private func parseXMLWithNamespaces(
  _ xml: String,
  file: StaticString = #filePath,
  line: UInt = #line
) -> [NamespaceCapturingXMLDelegate.ParsedElement] {
  let parser = XMLParser(data: Data(xml.utf8))
  parser.shouldProcessNamespaces = true
  let delegate = NamespaceCapturingXMLDelegate()
  parser.delegate = delegate
  let ok = parser.parse()
  XCTAssertTrue(
    ok,
    "XMLParser failed: \(String(describing: parser.parserError)) for:\n\(xml)",
    file: file,
    line: line
  )
  return delegate.elements
}

final class SVGXMLALTOAndJSBuilderTests: XCTestCase {

  // MARK: - Immutable XML.RenderedSnapshot

  func testXMLRenderedSnapshotIsSendableValueSnapshot() async {
    let root = XML.Element(name: "doc", text: "alpha")
    let doc = XML.Document(root: root, declaration: "")
    let snapshot = XML.RenderedSnapshot(doc)
    root.text = "mutated"

    let transferred = await Task.detached {
      snapshot
    }.value

    XCTAssertEqual(transferred.xml, "<doc>alpha</doc>")
  }

  // MARK: - SVG foreignObject XHTML namespace & nested SVG restoration

  func testSVGForeignObjectEmitsXHTMLNamespaceAndRestoresNestedSVG() throws {
    let tree = svg {
      foreignObject(htmlContent: {
        div {
          span("hello")
          svg {
            circle().cx(5).cy(5).r(4)
          }
        }
      })
    }
    let xml = try tree.asXMLDocument().render()
    XCTAssertTrue(
      xml.contains("<div xmlns=\"http://www.w3.org/1999/xhtml\">"),
      "Expected XHTML namespace on foreignObject HTML child: \(xml)"
    )
    XCTAssertTrue(
      xml.contains("<svg xmlns=\"http://www.w3.org/2000/svg\">"),
      "Expected SVG namespace restored on nested svg: \(xml)"
    )
  }

  // MARK: - Unbound XLink prefix declares xmlns:xlink

  func testSVGXLinkHrefEmitsNamespaceDeclarationWithoutDuplicatingExplicitBinding() throws {
    let autoDeclared = try svg {
      use().xlinkHref("#icon")
    }.asXMLDocument().render()
    XCTAssertTrue(
      autoDeclared.contains("xmlns:xlink=\"http://www.w3.org/1999/xlink\""),
      "Expected xmlns:xlink declaration: \(autoDeclared)"
    )
    XCTAssertTrue(autoDeclared.contains("xlink:href=\"#icon\""))

    let explicitOnUse = try svg {
      use()
        .addingAttribute("xmlns:xlink", "http://www.w3.org/1999/xlink")
        .xlinkHref("#icon")
    }.asXMLDocument().render()
    XCTAssertEqual(
      explicitOnUse.components(separatedBy: "xmlns:xlink=").count - 1,
      1,
      "Must not emit duplicate xmlns:xlink: \(explicitOnUse)"
    )
  }

  // MARK: - Sprite-backed SVGs materialize structured children in XML export

  func testSVGSpriteChildrenMaterializeDuringXMLDocumentExport() throws {
    let icon = svg().viewBox(0, 0, 24, 24)
    icon.spriteShapeBuilder = {
      [circle().cx(12).cy(12).r(10)]
    }
    let xml = try icon.asXMLDocument().render()
    XCTAssertTrue(xml.contains("<circle"), "Expected materialized sprite circle in XML: \(xml)")
  }

  // MARK: - SVG XML Export Validation, Interpolated HTMLText & Opaque XHTML Fragments

  func testSVGAsXMLDocumentThrowsValidationErrorInsteadOfTrappingOnInvalidXMLNames() throws {
    let frameworkAttrSVG = svg {
      rect().addingAttribute("@click", "toggle")
    }
    XCTAssertThrowsError(try frameworkAttrSVG.asXMLDocument()) { error in
      XCTAssertEqual(error as? XMLValidationError, .invalidAttributeName("@click"))
    }

    let invalidTagSVG = svg {
      DOM.Element(ns: .svg, tag: "1bad")
    }
    XCTAssertThrowsError(try invalidTagSVG.asXMLDocument()) { error in
      XCTAssertEqual(error as? XMLValidationError, .invalidElementName("1bad"))
    }

    // Valid duplicate attributes still resolve deterministically (last-write-wins) before validation.
    let duplicateAttrs = svg()
    duplicateAttrs.attributes.append(("id", "first"))
    duplicateAttrs.attributes.append(("id", "second"))
    duplicateAttrs.attributes.append(("xmlns:a", "urn:ns"))
    duplicateAttrs.attributes.append(("xmlns:b", "urn:ns"))
    duplicateAttrs.attributes.append(("a:k", "1"))
    duplicateAttrs.attributes.append(("b:k", "2"))
    let rendered = try duplicateAttrs.asXMLDocument().render()
    XCTAssertTrue(rendered.contains("id=\"second\""), rendered)
    XCTAssertFalse(rendered.contains("id=\"first\""), rendered)
    XCTAssertTrue(rendered.contains("b:k=\"2\""), rendered)
    XCTAssertFalse(rendered.contains("a:k=\"1\""), rendered)
  }

  func testSVGForeignObjectPreservesInterpolatedHTMLWithoutDoubleEscaping() throws {
    let textNode: HTMLText = "A & \(em("B"))"
    let wrapped = svg {
      foreignObject(htmlContent: {
        div { textNode }
      })
    }
    let wrappedXML = try wrapped.asXMLDocument().render()
    XCTAssertTrue(
      wrappedXML.contains("<div xmlns=\"http://www.w3.org/1999/xhtml\">A &amp; <em>B</em></div>"),
      "Unexpected wrapped foreignObject XML: \(wrappedXML)"
    )
    XCTAssertFalse(wrappedXML.contains("&amp;amp;"), wrappedXML)
    XCTAssertFalse(wrappedXML.contains("&lt;em&gt;"), wrappedXML)

    // Direct interpolated HTMLText inside foreignObject assigns XHTML namespace to interpolated HTML elements.
    let direct = svg {
      foreignObject(htmlContent: {
        "A & \(em("B"))"
      })
    }
    let directXML = try direct.asXMLDocument().render()
    XCTAssertTrue(
      directXML.contains("<foreignObject>A &amp; <em xmlns=\"http://www.w3.org/1999/xhtml\">B</em></foreignObject>"),
      "Unexpected direct foreignObject XML: \(directXML)"
    )

    // Nested HTMLText interpolation and HTML render stay consistent without double escaping.
    let nested: HTMLText = "X & \(textNode) (\(3))"
    XCTAssertEqual(div { nested }.render(), "<div>X &amp; A &amp; <em>B</em> (3)</div>")
    let nestedXML = try svg {
      foreignObject(htmlContent: {
        div { nested }
      })
    }.asXMLDocument().render()
    XCTAssertTrue(
      nestedXML.contains("<div xmlns=\"http://www.w3.org/1999/xhtml\">X &amp; A &amp; <em>B</em> (3)</div>"),
      nestedXML
    )
  }

  func testSVGForeignObjectValidatesExplicitRawXHTMLMarkup() throws {
    let validRaw = svg {
      foreignObject(htmlContent: {
        div {
          raw("A &amp; <em>B</em><br/><!-- note -->&#x26;")
        }
      })
    }
    let validXML = try validRaw.asXMLDocument().render()
    XCTAssertTrue(
      validXML.contains("<div xmlns=\"http://www.w3.org/1999/xhtml\">A &amp; <em>B</em><br></br><!-- note -->&amp;</div>"),
      validXML
    )

    let directRaw = svg {
      foreignObject(htmlContent: {
        raw("<span>ok</span>")
      })
    }
    let directXML = try directRaw.asXMLDocument().render()
    XCTAssertTrue(
      directXML.contains("<span xmlns=\"http://www.w3.org/1999/xhtml\">ok</span>"),
      directXML
    )

    let malformedCases = [
      "A & <em>B</em>",
      "<em>unclosed",
      "<br>",
      "<b><i></b></i>",
      "&nbsp;",
      "<!DOCTYPE html><p>x</p>",
      "<?xml version=\"1.0\"?><p>x</p>",
      "<!-- bad--comment -->",
      "<span class=unquoted>x</span>",
      "<span a=\"1\"b=\"2\">x</span>",
    ]
    for malformed in malformedCases {
      let badSVG = svg {
        foreignObject(htmlContent: {
          div { raw(malformed) }
        })
      }
      XCTAssertThrowsError(try badSVG.asXMLDocument(), "Expected rejection for malformed XHTML: \(malformed)") { error in
        guard case .invalidXHTMLFragment = error as? XMLValidationError else {
          XCTFail("Expected invalidXHTMLFragment for '\(malformed)', got: \(error)")
          return
        }
      }
    }

    let badRawAttr = svg {
      foreignObject(htmlContent: {
        div { raw("<span @click=\"x\">hi</span>") }
      })
    }
    XCTAssertThrowsError(try badRawAttr.asXMLDocument()) { error in
      XCTAssertEqual(error as? XMLValidationError, .invalidAttributeName("@click"))
    }
  }

  // MARK: - Validated XML.Element Bulk Attribute Replacement

  func testXMLElementSettingAttributesValidatesAtomically() throws {
    let el = XML.Element(name: "item", attributes: [("id", "1")])
    try el.settingAttributes([("id", "2"), ("lang", "en")])
    XCTAssertEqual(el.attributes.map(\.0), ["id", "lang"])
    XCTAssertEqual(el.render(), "<item id=\"2\" lang=\"en\"></item>")

    XCTAssertThrowsError(try el.settingAttributes([("bad name", "x")])) { error in
      XCTAssertEqual(error as? XMLValidationError, .invalidAttributeName("bad name"))
    }
    XCTAssertThrowsError(try el.settingAttributes([("id", "a"), ("id", "b")])) { error in
      XCTAssertEqual(error as? XMLValidationError, .duplicateAttributeName("id"))
    }
    XCTAssertThrowsError(
      try el.settingAttributes([
        ("xmlns:a", "urn:ns"),
        ("xmlns:b", "urn:ns"),
        ("a:x", "1"),
        ("b:x", "2"),
      ])
    ) { error in
      XCTAssertEqual(
        error as? XMLValidationError,
        .duplicateExpandedAttributeName(namespaceURI: "urn:ns", localName: "x")
      )
    }
    // Failed replacements leave existing attributes untouched.
    XCTAssertEqual(el.attributes.map(\.0), ["id", "lang"])
    XCTAssertEqual(el.attributes.map(\.1), ["2", "en"])
  }

  // MARK: - XML attribute name validation & expanded-name deduplication

  func testXMLAttributeValidationAndExpandedNamespaceDeduplication() throws {
    let dedup = XML.Element(name: "item", attributes: [("id", "a"), ("id", "b")])
    XCTAssertEqual(dedup.render(), "<item id=\"b\"></item>")

    let expanded = XML.Element(
      name: "item",
      attributes: [
        ("xmlns:a", "urn:ns"),
        ("xmlns:b", "urn:ns"),
        ("a:x", "1"),
        ("b:x", "2"),
      ]
    )
    XCTAssertEqual(
      expanded.render(),
      "<item xmlns:a=\"urn:ns\" xmlns:b=\"urn:ns\" b:x=\"2\"></item>"
    )

    XCTAssertThrowsError(
      try XML.Element(validatingName: "1bad")
    ) { error in
      XCTAssertEqual(error as? XMLValidationError, .invalidElementName("1bad"))
    }
    XCTAssertThrowsError(
      try XML.Element(validatingName: "item", attributes: [("a b", "1")])
    ) { error in
      XCTAssertEqual(error as? XMLValidationError, .invalidAttributeName("a b"))
    }
    XCTAssertThrowsError(
      try XML.Element(validatingName: "item", attributes: [("id", "a"), ("id", "b")])
    ) { error in
      XCTAssertEqual(error as? XMLValidationError, .duplicateAttributeName("id"))
    }
    XCTAssertThrowsError(
      try XML.Element(
        validatingName: "item",
        attributes: [
          ("xmlns:a", "urn:ns"),
          ("xmlns:b", "urn:ns"),
          ("a:x", "1"),
          ("b:x", "2"),
        ]
      )
    ) { error in
      XCTAssertEqual(
        error as? XMLValidationError,
        .duplicateExpandedAttributeName(namespaceURI: "urn:ns", localName: "x")
      )
    }
  }

  // MARK: - Mutable XML.Comment sanitization & invalid document roots

  func testXMLCommentMutationAndDocumentRootValidation() {
    let c = XML.Comment("ok")
    c.text = "a--b-"
    XCTAssertEqual(c.render(), "<!--a- -b- -->")

    XCTAssertThrowsError(try XML.Document(validatingRoot: XML.Text("hello"))) { error in
      XCTAssertEqual(error as? XMLValidationError, .invalidRootNode)
    }
    XCTAssertThrowsError(try XML.Document(validatingRoot: XML.Comment("note"))) { error in
      XCTAssertEqual(error as? XMLValidationError, .invalidRootNode)
    }
  }

  // MARK: - Prefixed SVG text container preserves whitespace

  func testXMLPrettyPrintPreservesPrefixedSVGTextContainers() {
    let root = XML.Element(name: "s:svg", attributes: [("xmlns:s", "http://www.w3.org/2000/svg")])
    let g = XML.Element(name: "s:g")
    let textEl = XML.Element(name: "s:text")
    textEl.children = [
      XML.Element(name: "s:tspan", text: "1"),
      XML.Element(name: "s:tspan", text: "2"),
    ]
    g.children = [textEl]
    root.children = [g]

    let xml = XML.Document(root: root, declaration: "").render()
    XCTAssertTrue(
      xml.contains("    <s:text><s:tspan>1</s:tspan><s:tspan>2</s:tspan></s:text>"),
      "Unexpected prefixed SVG output: \(xml)"
    )
  }

  // MARK: - Safe indentation bounds (Int.min / Int.max)

  func testXMLIndentationClampsNegativeAndExtremeDepths() {
    let el = XML.Element(name: "leaf", text: "ok")
    XCTAssertEqual(el.render(indent: Int.min), "<leaf>ok</leaf>")
    XCTAssertEqual(XML.Comment("note").render(indent: Int.min), "<!--note-->")
    XCTAssertEqual(XML.Text("hi").render(indent: Int.min), "hi")
    let deep = el.render(indent: Int.max)
    XCTAssertTrue(deep.hasSuffix("<leaf>ok</leaf>"))
  }

  // MARK: - ALTO validation, non-colliding IDs & PRINTED_IMG_NR

  func testALTOValidationIDReservationAndPrintedImageNumber() throws {
    let validWord = ALTO.String(content: "ok", confidence: 0.9, hpos: 0, vpos: 0, width: 10, height: 10)
    let validLine = ALTO.TextLine(strings: [validWord], hpos: 0, vpos: 0, width: 10, height: 10)

    XCTAssertThrowsError(try ALTOBuilder.render([])) { error in
      XCTAssertEqual(error as? ALTOValidationError, .emptyPages)
    }

    let emptyLinePage = ALTO.Page(
      identifier: "p1",
      imageWidth: 100,
      imageHeight: 100,
      textLines: [ALTO.TextLine(strings: [], hpos: 0, vpos: 0, width: 10, height: 10)]
    )
    XCTAssertThrowsError(try ALTOBuilder.render([emptyLinePage])) { error in
      XCTAssertEqual(error as? ALTOValidationError, .emptyTextLine(pageID: "p1", blockIndex: 0, lineIndex: 0))
    }

    for badConfidence in [2.0, -0.1, Double.nan, Double.infinity] {
      let badWord = ALTO.String(content: "x", confidence: badConfidence, hpos: 0, vpos: 0, width: 5, height: 5)
      let badPage = ALTO.Page(
        identifier: "p1",
        imageWidth: 100,
        imageHeight: 100,
        textLines: [ALTO.TextLine(strings: [badWord], hpos: 0, vpos: 0, width: 5, height: 5)]
      )
      XCTAssertThrowsError(try ALTOBuilder.render([badPage])) { error in
        XCTAssertEqual(error as? ALTOValidationError, .invalidConfidence(badConfidence))
      }
    }

    let badIDPage = ALTO.Page(identifier: "1invalid", imageWidth: 100, imageHeight: 100, textLines: [validLine])
    XCTAssertThrowsError(try ALTOBuilder.render([badIDPage])) { error in
      XCTAssertEqual(error as? ALTOValidationError, .invalidXMLID("1invalid"))
    }

    let dupA = ALTO.Page(identifier: "same", imageWidth: 100, imageHeight: 100, textLines: [validLine])
    let dupB = ALTO.Page(identifier: "same", imageWidth: 100, imageHeight: 100, textLines: [validLine])
    XCTAssertThrowsError(try ALTOBuilder.render([dupA, dupB])) { error in
      XCTAssertEqual(error as? ALTOValidationError, .duplicateXMLID("same"))
    }

    let collidingPage = ALTO.Page(
      identifier: "p1_tb_1",
      label: "iv",
      imageWidth: 100,
      imageHeight: 100,
      textLines: [validLine]
    )
    let xml = try ALTOBuilder.build([collidingPage])
    XCTAssertTrue(xml.contains("<Page ID=\"p1_tb_1\""), xml)
    XCTAssertTrue(xml.contains("PHYSICAL_IMG_NR=\"1\""), xml)
    XCTAssertTrue(xml.contains("PRINTED_IMG_NR=\"iv\""), xml)
    XCTAssertFalse(xml.contains("<TextBlock ID=\"p1_tb_1\""), xml)
    XCTAssertTrue(xml.contains("<TextBlock ID=\"p1_tb_1_2\""), xml)

    let printedOverride = ALTO.Page(
      identifier: "folio2",
      printedImgNr: "v",
      imageWidth: 100,
      imageHeight: 100,
      textLines: [validLine]
    )
    let xml2 = try ALTOBuilder.render([printedOverride])
    XCTAssertTrue(xml2.contains("PRINTED_IMG_NR=\"v\""), xml2)
  }

  // MARK: - Optional-binding catch & try validation

  func testJSTryOptionalCatchAndValidation() {
    let optionalCatch = JSStatement.tryBlock(
      [.expression(.call("risky", []))],
      nil,
      [.expression(.call("recover", []))]
    )
    XCTAssertEqual(
      optionalCatch.render(indent: 0),
      "try {\n  risky();\n} catch {\n  recover();\n}"
    )

    let chained = `try` {
      JSStatement.expression(.call("risky", []))
    }.catch {
      JSStatement.expression(.call("recover", []))
    }
    XCTAssertEqual(
      chained.render(indent: 0),
      "try {\n  risky();\n} catch {\n  recover();\n}"
    )

    let withFinally = `try` {
      JSStatement.expression(.call("risky", []))
    }.finally {
      JSStatement.expression(.call("cleanup", []))
    }
    XCTAssertEqual(
      withFinally.render(indent: 0),
      "try {\n  risky();\n} finally {\n  cleanup();\n}"
    )

    XCTAssertThrowsError(try JSStatement.validatedTry([.expression(.call("x", []))])) { error in
      XCTAssertEqual(error as? JSBuilderError, .tryWithoutCatchOrFinally)
    }
  }

  // MARK: - Standalone await termination

  func testJSStatementAwaitTerminatesBeforeParenthesizedAndBracketedStatements() {
    let code = JSBuilder.render {
      JSStatement.await(.call("f", []))
      JSStatement.expression(.callExpression(.anonymousFunction([], []), []))
      JSStatement.await(.call("g", []))
      JSStatement.expression(.methodCall(.array([.number(0)]), "forEach", [.identifier("use")]))
    }.render(indent: 0)
    XCTAssertTrue(code.contains("await f();\n(function()"), code)
    XCTAssertTrue(code.contains("await g();\n[0].forEach(use);"), code)
  }

  // MARK: - Expression statement parenthesization

  func testJSExpressionStatementsParenthesizeAmbiguousLeadingForms() {
    XCTAssertEqual(
      JSStatement.expression(.object([("a", .number(1)), ("b", .number(2))])).render(indent: 0),
      "({ a: 1, b: 2 });"
    )
    XCTAssertEqual(
      JSStatement.expression(.anonymousFunction([], [])).render(indent: 0),
      "(function() {\n\n});"
    )
    XCTAssertEqual(
      JSStatement.expression(.member(.anonymousFunction([], []), "call")).render(indent: 0),
      "(function() {\n\n}.call);"
    )
    XCTAssertEqual(
      JSStatement.expression(.arrayAccess(.identifier("let"), .number(0))).render(indent: 0),
      "(let[0]);"
    )
    XCTAssertEqual(
      JSStatement.expression(.call("functionName", [])).render(indent: 0),
      "functionName();"
    )
    XCTAssertEqual(
      JSStatement.expression(.member(.object([("a", .number(1))]), "a")).render(indent: 0),
      "({ a: 1 }).a;"
    )
  }

  // MARK: - Consistent object method shorthand vs anonymous function

  func testJSObjectSerializationPreservesMethodVsFunctionSemantics() {
    let compactMethod = JSExpression.object([
      ("f", .methodShorthand([], [.return(.number(1))])),
    ])
    XCTAssertEqual(compactMethod.build(), "{ f() {\n  return 1;\n} }")

    let compactFn = JSExpression.object([
      ("f", .anonymousFunction([], [.return(.number(1))])),
    ])
    XCTAssertEqual(compactFn.build(), "{ f: function() {\n  return 1;\n} }")

    let multiFn = JSExpression.objectMultiline([
      ("f", .anonymousFunction([], [.return(.null)])),
      ("m", .methodShorthand([], [.return(.null)])),
    ])
    XCTAssertEqual(
      multiFn.build(),
      "{\n  f: function() {\n    return null;\n  },\n  m() {\n    return null;\n  }\n}"
    )
  }

  // MARK: - Checked JS property & method identifier names

  func testJSPropertyAccessUsesBracketNotationForNonIdentifiers() {
    let table: JSExpression = .identifier("table")
    XCTAssertEqual(JSExpression.member(table, "foo-bar").build(), "table[\"foo-bar\"]")
    XCTAssertEqual(JSExpression.methodCall(table, "foo-bar", [.number(1)]).build(), "table[\"foo-bar\"](1)")
    XCTAssertEqual(JSExpression.optionalChain(table, "foo-bar", [.number(2)]).build(), "table?.[\"foo-bar\"](2)")
    XCTAssertEqual(
      JSExpression.methodCallMultiline(table, [("ok", []), ("foo-bar", [.number(3)])]).build(),
      "table\n.ok()\n[\"foo-bar\"](3)"
    )
  }

  // MARK: - Comma expressions parenthesized in assignment-expression slots

  func testJSCommaExpressionsAreParenthesizedInArgumentsArraysObjectsAndInitializers() {
    let comma = JSExpression.binary(",", .identifier("a"), .identifier("b"))
    XCTAssertEqual(JSExpression.call("f", [comma]).build(), "f((a, b))")
    XCTAssertEqual(JSExpression.array([comma]).build(), "[(a, b)]")
    XCTAssertEqual(JSExpression.object([("k", comma)]).build(), "{ k: (a, b) }")
    XCTAssertEqual(JSStatement.const(JSIdentifier("x"), comma).render(indent: 0), "const x = (a, b);")
    XCTAssertEqual(JSStatement.let(JSIdentifier("y"), comma).render(indent: 0), "let y = (a, b);")
    XCTAssertEqual(JSStatement.var(JSIdentifier("z"), comma).render(indent: 0), "var z = (a, b);")
  }

  // MARK: - Statement-only throw & lowered expression-context throw

  func testJSThrowStatementAndLoweredConditionalThrow() {
    let err = JSExpression.new("Error", [.string("boom")])
    XCTAssertEqual(`throw`(err).render(indent: 0), "throw new Error(\"boom\");")
    let lowered = JSExpression.ternary(.identifier("ok"), .number(1), JSExpression.throwValue(err)).build()
    XCTAssertEqual(
      lowered,
      "ok ? 1 : (error => {\n  throw error;\n})(new Error(\"boom\"))"
    )

    let awaitedThrow = JSExpression.throwValue(.awaitExpression(.call("load", [])))
    let asyncFn = asyncFunction("run", []) {
      `return`(JSExpression.ternary(.identifier("ok"), .number(1), awaitedThrow))
    }.render(indent: 0)
    XCTAssertTrue(
      asyncFn.contains("(error => {\n    throw error;\n  })(await load())"),
      asyncFn
    )
    XCTAssertFalse(asyncFn.contains("throw await"), asyncFn)

    let commaThrow = JSExpression.throwValue(.binary(",", .identifier("a"), .identifier("b"))).build()
    XCTAssertEqual(
      commaThrow,
      "(error => {\n  throw error;\n})((a, b))"
    )

    #if canImport(JavaScriptCore)
      let ctx = JSContext()!
      ctx.evaluateScript(asyncFn)
      XCTAssertNil(ctx.exception, "Generated async function failed to parse: \(String(describing: ctx.exception))")

      let thrownExpr = JSExpression.throwValue(.identifier("error")).build()
      let harness = """
      (function() {
        const error = 'outer-error-value';
        try {
          \(thrownExpr);
        } catch (caught) {
          return caught;
        }
        return 'no-throw';
      })()
      """
      let caught = ctx.evaluateScript(harness)?.toString()
      XCTAssertNil(ctx.exception)
      XCTAssertEqual(caught, "outer-error-value")
    #endif
  }

  // MARK: - Namespace-aware QName validation, reserved bindings & auto-XLink collisions

  func testXMLAndSVGValidationRejectsUnboundPrefixesMalformedQNamesAndReservedBindings() throws {
    // Unbound element and attribute prefixes in raw XHTML fragments.
    let unboundRawBoth = svg {
      foreignObject(htmlContent: {
        raw("<q:badge q:id='1'/>")
      })
    }
    XCTAssertThrowsError(try unboundRawBoth.asXMLDocument()) { error in
      XCTAssertEqual(error as? XMLValidationError, .unboundNamespacePrefix("q"))
    }

    let unboundRawElement = svg {
      foreignObject(htmlContent: {
        raw("<q:badge/>")
      })
    }
    XCTAssertThrowsError(try unboundRawElement.asXMLDocument()) { error in
      XCTAssertEqual(error as? XMLValidationError, .unboundNamespacePrefix("q"))
    }

    let unboundRawAttr = svg {
      foreignObject(htmlContent: {
        raw("<span q:id='1'/>")
      })
    }
    XCTAssertThrowsError(try unboundRawAttr.asXMLDocument()) { error in
      XCTAssertEqual(error as? XMLValidationError, .unboundNamespacePrefix("q"))
    }

    // Unbound prefixes in typed DOM elements and XML.Element / XML.Document.
    let unboundTypedAttr = svg {
      rect().addingAttribute("q:id", "1")
    }
    XCTAssertThrowsError(try unboundTypedAttr.asXMLDocument()) { error in
      XCTAssertEqual(error as? XMLValidationError, .unboundNamespacePrefix("q"))
    }

    let unboundTypedElement = svg {
      DOM.Element(ns: .svg, tag: "q:badge")
    }
    XCTAssertThrowsError(try unboundTypedElement.asXMLDocument()) { error in
      XCTAssertEqual(error as? XMLValidationError, .unboundNamespacePrefix("q"))
    }

    XCTAssertThrowsError(try XML.Element(validatingName: "q:item")) { error in
      XCTAssertEqual(error as? XMLValidationError, .unboundNamespacePrefix("q"))
    }
    XCTAssertThrowsError(try XML.Element(validatingName: "item", attributes: [("q:id", "1")])) { error in
      XCTAssertEqual(error as? XMLValidationError, .unboundNamespacePrefix("q"))
    }

    // Nested unbound prefix inside XML.Document(validatingRoot:).
    let docRoot = XML.Element(name: "root", attributes: [("xmlns:a", "urn:a")])
    docRoot.children = [XML.Element(name: "b:child")]
    XCTAssertThrowsError(try XML.Document(validatingRoot: docRoot)) { error in
      XCTAssertEqual(error as? XMLValidationError, .unboundNamespacePrefix("b"))
    }

    // Multi-colon and malformed QNames rejected for elements and attributes.
    for badName in ["a:b:c", ":a", "a:", "1a:b", "a:1b", "xmlns:foo"] {
      XCTAssertThrowsError(try XML.Element(validatingName: badName), "Expected rejection for \(badName)") { error in
        XCTAssertEqual(error as? XMLValidationError, .invalidElementName(badName))
      }
      let badRaw = svg {
        foreignObject(htmlContent: {
          raw("<\(badName)/>")
        })
      }
      XCTAssertThrowsError(try badRaw.asXMLDocument(), "Expected raw rejection for \(badName)") { error in
        XCTAssertEqual(error as? XMLValidationError, .invalidElementName(badName))
      }
    }

    for badAttr in ["a:b:c", ":a", "a:", "xmlns:", "xmlns:a:b", "xmlns:1a"] {
      XCTAssertThrowsError(
        try XML.Element(validatingName: "item", attributes: [(badAttr, "1")]),
        "Expected attribute rejection for \(badAttr)"
      ) { error in
        XCTAssertEqual(error as? XMLValidationError, .invalidAttributeName(badAttr))
      }
    }

    let multiColonRoot = XML.Element(name: "a:b:c")
    XCTAssertThrowsError(try XML.Document(validatingRoot: multiColonRoot)) { error in
      XCTAssertEqual(error as? XMLValidationError, .invalidElementName("a:b:c"))
    }

    // Illegal reserved xml / xmlns bindings and empty prefixed declarations.
    let illegalDeclarations: [(String, String, String)] = [
      ("xmlns:xml", "urn:wrong", "xml"),
      ("xmlns:xml", "", "xml"),
      ("xmlns:other", "http://www.w3.org/XML/1998/namespace", "other"),
      ("xmlns", "http://www.w3.org/XML/1998/namespace", ""),
      ("xmlns:xmlns", "http://www.w3.org/2000/xmlns/", "xmlns"),
      ("xmlns:xmlns", "urn:other", "xmlns"),
      ("xmlns:other", "http://www.w3.org/2000/xmlns/", "other"),
      ("xmlns", "http://www.w3.org/2000/xmlns/", ""),
      ("xmlns:p", "", "p"),
    ]
    for (attr, uri, expectedPrefix) in illegalDeclarations {
      XCTAssertThrowsError(
        try XML.Element(validatingName: "item", attributes: [(attr, uri)]),
        "Expected rejection for \(attr)=\"\(uri)\""
      ) { error in
        XCTAssertEqual(
          error as? XMLValidationError,
          .invalidNamespaceDeclaration(prefix: expectedPrefix, uri: uri)
        )
      }
    }

    XCTAssertThrowsError(
      try XML.Document(
        validatingRoot: XML.Element(name: "root"),
        namespace: "http://www.w3.org/XML/1998/namespace"
      )
    ) { error in
      XCTAssertEqual(
        error as? XMLValidationError,
        .invalidNamespaceDeclaration(prefix: "", uri: "http://www.w3.org/XML/1998/namespace")
      )
    }

    // Valid inherited declarations, declarations after use in start tag, local rebinding, and default reset.
    let validRoot = XML.Element(
      name: "root",
      attributes: [
        ("a:first", "1"),
        ("xmlns:a", "urn:one"),
        ("xmlns:xml", "http://www.w3.org/XML/1998/namespace"),
        ("xml:space", "preserve"),
      ]
    )
    let reboundChild = XML.Element(
      name: "a:child",
      attributes: [
        ("xmlns:a", "urn:two"),
        ("xmlns:b", "urn:one"),
        ("a:k", "1"),
        ("b:k", "2"),
        ("xmlns", ""),
      ]
    )
    validRoot.children = [reboundChild]
    let validDoc = try XML.Document(validatingRoot: validRoot, declaration: "")
    let parsedValid = parseXMLWithNamespaces(validDoc.render())
    XCTAssertEqual(parsedValid.count, 2)
    XCTAssertEqual(parsedValid[1].namespaceURI, "urn:two")
    XCTAssertEqual(parsedValid[1].localName, "child")

    // Auto-supplied XLink binding established before expanded-name uniqueness checks.
    let collidingRawXLink = svg {
      foreignObject(htmlContent: {
        raw("<a xmlns:xl='http://www.w3.org/1999/xlink' xl:href='#a' xlink:href='#b'/>")
      })
    }
    XCTAssertThrowsError(try collidingRawXLink.asXMLDocument()) { error in
      XCTAssertEqual(
        error as? XMLValidationError,
        .duplicateExpandedAttributeName(
          namespaceURI: "http://www.w3.org/1999/xlink",
          localName: "href"
        )
      )
    }

    let collidingTypedXLink = svg {
      use()
        .addingAttribute("xmlns:xl", "http://www.w3.org/1999/xlink")
        .addingAttribute("xl:href", "#a")
        .xlinkHref("#b")
    }
    let renderedTypedXLink = try collidingTypedXLink.asXMLDocument().render()
    XCTAssertTrue(renderedTypedXLink.contains("xmlns:xlink=\"http://www.w3.org/1999/xlink\""), renderedTypedXLink)
    XCTAssertTrue(renderedTypedXLink.contains("xlink:href=\"#b\""), renderedTypedXLink)
    XCTAssertFalse(renderedTypedXLink.contains("xl:href="), renderedTypedXLink)
    _ = parseXMLWithNamespaces(renderedTypedXLink)

    // Local rebinding of xlink remains distinct from automatic root xmlns:xlink.
    let locallyReboundXLink = svg {
      use().xlinkHref("#icon")
      foreignObject(htmlContent: {
        raw("<a xmlns:xlink='urn:custom' xmlns:xl='http://www.w3.org/1999/xlink' xl:href='#a' xlink:href='#b'/>")
      })
    }
    let renderedRebound = try locallyReboundXLink.asXMLDocument().render()
    _ = parseXMLWithNamespaces(renderedRebound)
  }

  // MARK: - Compact XHTML preformatted & inline containers in SVG XML export

  func testSVGForeignObjectPreservesCompactContentForTypedAndRawPreCodeAndBdi() throws {
    let typed = svg {
      foreignObject(htmlContent: {
        pre {
          span("A")
          span("B")
        }
        code {
          span("C")
          span("D")
        }
        bdi {
          span("E")
          span("F")
        }
        DOM.Element(
          ns: .html,
          tag: "pre",
          children: [
            DOM.Element(ns: .html, tag: "span", children: [DOM.Text("G")]),
            DOM.Element(ns: .html, tag: "span", children: [DOM.Text("H")]),
          ]
        )
      })
    }
    let typedXML = try typed.asXMLDocument().render()
    let typedElements = parseXMLWithNamespaces(typedXML)
    let pres = typedElements.filter { $0.localName == "pre" }
    XCTAssertEqual(pres.map(\.text), ["AB", "GH"])
    XCTAssertEqual(typedElements.first { $0.localName == "code" }?.text, "CD")
    XCTAssertEqual(typedElements.first { $0.localName == "bdi" }?.text, "EF")

    let rawXHTML = svg {
      foreignObject(htmlContent: {
        raw(
          "<pre><span>A</span><span>B</span></pre>"
            + "<code><span>C</span><span>D</span></code>"
            + "<bdi><span>E</span><span>F</span></bdi>"
            + "<h:pre xmlns:h='http://www.w3.org/1999/xhtml'><h:span>I</h:span><h:span>J</h:span></h:pre>"
        )
      })
    }
    let rawXML = try rawXHTML.asXMLDocument().render()
    let rawElements = parseXMLWithNamespaces(rawXML)
    XCTAssertEqual(rawElements.filter { $0.localName == "pre" }.map(\.text), ["AB", "IJ"])
    XCTAssertEqual(rawElements.first { $0.localName == "code" }?.text, "CD")
    XCTAssertEqual(rawElements.first { $0.localName == "bdi" }?.text, "EF")
  }

  // MARK: - Raw XHTML fragment namespace inheritance and resets

  func testRawXHTMLFragmentInheritsNestedSVGMathMLAndResetNamespaces() throws {
    let embeddedSVG = svg {
      foreignObject(htmlContent: {
        raw("<svg xmlns='http://www.w3.org/2000/svg'><circle/></svg>")
      })
    }
    let embeddedElements = parseXMLWithNamespaces(try embeddedSVG.asXMLDocument().render())
    let circleEl = embeddedElements.first { $0.localName == "circle" }
    XCTAssertEqual(circleEl?.namespaceURI, "http://www.w3.org/2000/svg")

    let mixedNamespaces = svg {
      foreignObject(htmlContent: {
        raw(
          "<div>"
            + "<svg xmlns='http://www.w3.org/2000/svg'><g><circle/></g></svg>"
            + "<math xmlns='http://www.w3.org/1998/Math/MathML'><mrow><mi>x</mi></mrow></math>"
            + "<section xmlns=''><span/><p xmlns='http://www.w3.org/1999/xhtml'><em/></p></section>"
            + "</div>"
        )
      })
    }
    let mixedElements = parseXMLWithNamespaces(try mixedNamespaces.asXMLDocument().render())
    let byLocal = Dictionary(
      mixedElements.map { ($0.localName, $0.namespaceURI) },
      uniquingKeysWith: { _, latest in latest }
    )
    XCTAssertEqual(byLocal["div"], "http://www.w3.org/1999/xhtml")
    XCTAssertEqual(byLocal["g"], "http://www.w3.org/2000/svg")
    XCTAssertEqual(byLocal["circle"], "http://www.w3.org/2000/svg")
    XCTAssertEqual(byLocal["math"], "http://www.w3.org/1998/Math/MathML")
    XCTAssertEqual(byLocal["mrow"], "http://www.w3.org/1998/Math/MathML")
    XCTAssertEqual(byLocal["mi"], "http://www.w3.org/1998/Math/MathML")
    XCTAssertEqual(byLocal["section"], "")
    XCTAssertEqual(byLocal["span"], "")
    XCTAssertEqual(byLocal["p"], "http://www.w3.org/1999/xhtml")
    XCTAssertEqual(byLocal["em"], "http://www.w3.org/1999/xhtml")
  }

  // MARK: - XML 1.0 EOL and attribute-value whitespace normalization in raw XHTML

  func testRawXHTMLNormalizesLiteralWhitespaceWhilePreservingNumericReferences() throws {
    let literalTree = svg {
      foreignObject(htmlContent: {
        raw("<span title=\"a\tb\nc\rd\r\ne\">a\r\nb\rc\td</span>")
      })
    }
    let literalXML = try literalTree.asXMLDocument().render()
    let literalParsed = parseXMLWithNamespaces(literalXML)
    let literalSpan = try XCTUnwrap(literalParsed.first { $0.localName == "span" })
    XCTAssertEqual(literalSpan.attributes["title"], "a b c d e")
    XCTAssertEqual(literalSpan.text, "a\nb\nc\td")

    let numericTree = svg {
      foreignObject(htmlContent: {
        raw(
          "<span title=\"a&#9;b&#10;c&#13;d&#13;&#10;e&#x9;f&#xA;g&#xD;h&#13;\ni\">"
            + "a&#13;b&#13;&#10;c&#xD;d"
            + "</span>"
        )
      })
    }
    let numericXML = try numericTree.asXMLDocument().render()
    let numericParsed = parseXMLWithNamespaces(numericXML)
    let numericSpan = try XCTUnwrap(numericParsed.first { $0.localName == "span" })
    XCTAssertEqual(numericSpan.attributes["title"], "a\tb\nc\rd\r\ne\tf\ng\rh\r i")
    XCTAssertEqual(numericSpan.text, "a\rb\r\nc\rd")

    let cdataTree = svg {
      foreignObject(htmlContent: {
        raw("<span><![CDATA[a\r\nb\rc\td]]></span>")
      })
    }
    let cdataParsed = parseXMLWithNamespaces(try cdataTree.asXMLDocument().render())
    let cdataSpan = try XCTUnwrap(cdataParsed.first { $0.localName == "span" })
    XCTAssertEqual(cdataSpan.text, "a\nb\nc\td")
  }

  // MARK: - Iterative deep XML and SVG serialization

  func testDeepCompactXMLAndSVGExportRenderIterativelyWithBalancedTags() throws {
    let depth = 10_000
    let xmlRoot = XML.Element(name: "w", attributes: [("xml:space", "preserve")])
    var currentXML = xmlRoot
    for _ in 0..<depth {
      let next = XML.Element(name: "a")
      currentXML.children = [next]
      currentXML = next
    }
    currentXML.text = "leaf"

    let renderedXML = try XML.Document(validatingRoot: xmlRoot, declaration: "").render()
    let expectedLength = "<w xml:space=\"preserve\">".utf8.count
      + depth * ("<a>".utf8.count + "</a>".utf8.count)
      + "leaf".utf8.count
      + "</w>".utf8.count
    XCTAssertEqual(renderedXML.utf8.count, expectedLength)
    XCTAssertTrue(renderedXML.hasPrefix("<w xml:space=\"preserve\"><a><a>"))
    XCTAssertTrue(renderedXML.contains("<a>leaf</a>"))
    XCTAssertTrue(renderedXML.hasSuffix("</a></a></w>"))

    // Deep typed SVG DOM tree conversion and serialization stay iterative.
    let svgDepth = 10_000
    let svgRoot = svg().xmlSpace("preserve")
    var currentSVG: DOM.Element = svgRoot
    for _ in 0..<svgDepth {
      let next = g()
      currentSVG.children = [next]
      currentSVG = next
    }
    currentSVG.children = [rect()]

    let renderedSVG = try svgRoot.asXMLDocument().render()
    XCTAssertTrue(renderedSVG.hasPrefix("<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<svg"))
    XCTAssertTrue(renderedSVG.contains("<rect></rect>"))
    XCTAssertTrue(renderedSVG.hasSuffix("</svg>"))
    XCTAssertEqual(renderedSVG.components(separatedBy: "<g>").count - 1, svgDepth)
    XCTAssertEqual(renderedSVG.components(separatedBy: "</g>").count - 1, svgDepth)

    // Non-compact deep SVG tree also renders iteratively with clamped indentation.
    let prettyDepth = 1_000
    let prettySVGRoot = svg()
    var currentPretty: DOM.Element = prettySVGRoot
    for _ in 0..<prettyDepth {
      let next = g()
      currentPretty.children = [next]
      currentPretty = next
    }
    currentPretty.children = [rect()]
    let renderedPrettySVG = try prettySVGRoot.asXMLDocument().render()
    XCTAssertTrue(renderedPrettySVG.contains("<rect></rect>"))
    XCTAssertEqual(renderedPrettySVG.components(separatedBy: "<g>").count - 1, prettyDepth)
    XCTAssertEqual(renderedPrettySVG.components(separatedBy: "</g>").count - 1, prettyDepth)
  }

  // MARK: - Linear-time SVG path and sibling rendering

  func testSVGPathDefinitionAndSiblingRenderProduceExactOutputAtScale() {
    XCTAssertEqual(SVG.SVGPathElement().d([]).attributes.first?.1, "")
    XCTAssertEqual(
      SVG.SVGPathElement().d([
        .move(x: 1, y: 2, relative: false),
        .line(x: 3, y: 4, relative: false),
        .close,
      ]).attributes.first?.1,
      "M 1,2 L 3,4 Z"
    )

    let count = 20_000
    var commands: [SVG.Path.Definition.Command] = []
    commands.reserveCapacity(count)
    for i in 0..<count {
      commands.append(.line(x: Double(i), y: 0, relative: false))
    }
    let pathValue = SVG.SVGPathElement().d(commands).attributes.first?.1 ?? ""
    XCTAssertTrue(pathValue.hasPrefix("L 0,0 L 1,0 "), String(pathValue.prefix(40)))
    XCTAssertTrue(pathValue.hasSuffix(" L 19998,0 L 19999,0"), String(pathValue.suffix(40)))
    XCTAssertEqual(pathValue.components(separatedBy: " L ").count, count)

    let emptySVG: String = SVGBuilder.render { [DOM.Node]() }
    XCTAssertEqual(emptySVG, "")
    let siblings: String = SVGBuilder.render {
      for i in 0..<5_000 {
        rect().x(i)
      }
    }
    XCTAssertTrue(siblings.hasPrefix("<rect x=\"0px\"></rect>\n<rect x=\"1px\"></rect>\n"))
    XCTAssertTrue(siblings.hasSuffix("\n<rect x=\"4999px\"></rect>"))
    XCTAssertEqual(siblings.split(separator: "\n").count, 5_000)
  }

  // MARK: - General expression-callee callFunc & callAsFunction

  func testJSCallFuncAndCallAsFunctionSupportArbitraryExpressionCallees() {
    let arrow = JSExpression.arrowFunction([JSIdentifier("x")], [.return(.identifier("x"))])
    XCTAssertEqual(arrow.callFunc(.number(42)).build(), "(x => {\n  return x;\n})(42)")
    XCTAssertEqual(arrow.callAsFunction(.number(7)).build(), "(x => {\n  return x;\n})(7)")
    XCTAssertEqual(
      JSExpression.binary("+", .identifier("f"), .identifier("g")).callFunc().build(),
      "(f + g)()"
    )
  }

  // MARK: - Deterministic UTF-8 byte-sorted JS dictionary objects

  func testJSDictionaryObjectSortsKeysByUTF8Bytes() {
    let obj = object([
      "z": .number(1),
      "a": .number(2),
      "B": .number(3),
    ])
    XCTAssertEqual(obj.build(), "{ B: 3, a: 2, z: 1 }")
  }

  // MARK: - Template literal CR and NUL escaping

  func testJSTemplateLiteralEscapesCRAndNUL() {
    let rendered = JSExpression.templateLiteral("a\rb\u{00}c", []).build()
    XCTAssertEqual(rendered, "`a\\rb\\u0000c`")
  }
}
