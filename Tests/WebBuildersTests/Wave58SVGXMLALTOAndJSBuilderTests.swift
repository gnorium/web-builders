import ALTOBuilder
import DOMBuilder
import HTMLBuilder
import JSBuilder
import MathMLBuilder
import SVGBuilder
import XMLBuilder
import XCTest

final class Wave58SVGXMLALTOAndJSBuilderTests: XCTestCase {

  // MARK: - F99: Immutable XML.RenderedSnapshot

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

  // MARK: - F126: SVG foreignObject XHTML namespace & nested SVG restoration

  func testSVGForeignObjectEmitsXHTMLNamespaceAndRestoresNestedSVG() {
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
    let xml = tree.asXMLDocument().render()
    XCTAssertTrue(
      xml.contains("<div xmlns=\"http://www.w3.org/1999/xhtml\">"),
      "Expected XHTML namespace on foreignObject HTML child: \(xml)"
    )
    XCTAssertTrue(
      xml.contains("<svg xmlns=\"http://www.w3.org/2000/svg\">"),
      "Expected SVG namespace restored on nested svg: \(xml)"
    )
  }

  // MARK: - F127: Unbound XLink prefix declares xmlns:xlink

  func testSVGXLinkHrefEmitsNamespaceDeclarationWithoutDuplicatingExplicitBinding() {
    let autoDeclared = svg {
      use().xlinkHref("#icon")
    }.asXMLDocument().render()
    XCTAssertTrue(
      autoDeclared.contains("xmlns:xlink=\"http://www.w3.org/1999/xlink\""),
      "Expected xmlns:xlink declaration: \(autoDeclared)"
    )
    XCTAssertTrue(autoDeclared.contains("xlink:href=\"#icon\""))

    let explicitOnUse = svg {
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

  // MARK: - F128: Sprite-backed SVGs materialize structured children in XML export

  func testSVGSpriteChildrenMaterializeDuringXMLDocumentExport() {
    let icon = svg().viewBox(0, 0, 24, 24)
    icon.spriteShapeBuilder = {
      [circle().cx(12).cy(12).r(10)]
    }
    let xml = icon.asXMLDocument().render()
    XCTAssertTrue(xml.contains("<circle"), "Expected materialized sprite circle in XML: \(xml)")
  }

  // MARK: - F129: XML attribute name validation & expanded-name deduplication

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

  // MARK: - F130: Mutable XML.Comment sanitization & invalid document roots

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

  // MARK: - F131: Prefixed SVG text container preserves whitespace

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

  // MARK: - F132: Safe indentation bounds (Int.min / Int.max)

  func testXMLIndentationClampsNegativeAndExtremeDepths() {
    let el = XML.Element(name: "leaf", text: "ok")
    XCTAssertEqual(el.render(indent: Int.min), "<leaf>ok</leaf>")
    XCTAssertEqual(XML.Comment("note").render(indent: Int.min), "<!--note-->")
    XCTAssertEqual(XML.Text("hi").render(indent: Int.min), "hi")
    let deep = el.render(indent: Int.max)
    XCTAssertTrue(deep.hasSuffix("<leaf>ok</leaf>"))
  }

  // MARK: - F133, F134, F135: ALTO validation, non-colliding IDs & PRINTED_IMG_NR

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

  // MARK: - F136: Optional-binding catch & try validation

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

  // MARK: - F137: Standalone await termination

  func testJSStatementAwaitTerminatesBeforeParenthesizedAndBracketedStatements() {
    let code = JSBuilder.render {
      JSStatement.await(.call("f", []))
      JSStatement.expression(.callExpression(.anonymousFunction([], []), []))
      JSStatement.await(.call("g", []))
      JSStatement.expression(.methodCall(.array([.number(0)]), "forEach", [.identifier("use")]))
    }
    XCTAssertTrue(code.contains("await f();\n(function()"), code)
    XCTAssertTrue(code.contains("await g();\n[0].forEach(use);"), code)
  }

  // MARK: - F138: Expression statement parenthesization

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

  // MARK: - F139: Consistent object method shorthand vs anonymous function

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

  // MARK: - F140: Checked JS property & method identifier names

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

  // MARK: - F141: Comma expressions parenthesized in assignment-expression slots

  func testJSCommaExpressionsAreParenthesizedInArgumentsArraysObjectsAndInitializers() {
    let comma = JSExpression.binary(",", .identifier("a"), .identifier("b"))
    XCTAssertEqual(JSExpression.call("f", [comma]).build(), "f((a, b))")
    XCTAssertEqual(JSExpression.array([comma]).build(), "[(a, b)]")
    XCTAssertEqual(JSExpression.object([("k", comma)]).build(), "{ k: (a, b) }")
    XCTAssertEqual(JSStatement.const(JSIdentifier("x"), comma).render(indent: 0), "const x = (a, b);")
    XCTAssertEqual(JSStatement.let(JSIdentifier("y"), comma).render(indent: 0), "let y = (a, b);")
    XCTAssertEqual(JSStatement.var(JSIdentifier("z"), comma).render(indent: 0), "var z = (a, b);")
  }

  // MARK: - F142: Statement-only throw & lowered expression-context throw

  func testJSThrowStatementAndLoweredConditionalThrow() {
    let err = JSExpression.new("Error", [.string("boom")])
    XCTAssertEqual(`throw`(err).render(indent: 0), "throw new Error(\"boom\");")
    let lowered = JSExpression.ternary(.identifier("ok"), .number(1), JSExpression.throwValue(err)).build()
    XCTAssertEqual(
      lowered,
      "ok ? 1 : (() => {\n  throw new Error(\"boom\");\n})()"
    )
  }

  // MARK: - F144: General expression-callee callFunc & callAsFunction

  func testJSCallFuncAndCallAsFunctionSupportArbitraryExpressionCallees() {
    let arrow = JSExpression.arrowFunction([JSIdentifier("x")], [.return(.identifier("x"))])
    XCTAssertEqual(arrow.callFunc(.number(42)).build(), "(x => {\n  return x;\n})(42)")
    XCTAssertEqual(arrow.callAsFunction(.number(7)).build(), "(x => {\n  return x;\n})(7)")
    XCTAssertEqual(
      JSExpression.binary("+", .identifier("f"), .identifier("g")).callFunc().build(),
      "(f + g)()"
    )
  }

  // MARK: - F145: Deterministic UTF-8 byte-sorted JS dictionary objects

  func testJSDictionaryObjectSortsKeysByUTF8Bytes() {
    let obj = object([
      "z": .number(1),
      "a": .number(2),
      "B": .number(3),
    ])
    XCTAssertEqual(obj.build(), "{ B: 3, a: 2, z: 1 }")
  }

  // MARK: - F146: Template literal CR and NUL escaping

  func testJSTemplateLiteralEscapesCRAndNUL() {
    let rendered = JSExpression.templateLiteral("a\rb\u{00}c", []).build()
    XCTAssertEqual(rendered, "`a\\rb\\u0000c`")
  }
}
