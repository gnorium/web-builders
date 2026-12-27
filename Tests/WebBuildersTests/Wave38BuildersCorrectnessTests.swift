import DOMBuilder
import Foundation
import HTMLBuilder
import JSBuilder
import XMLBuilder
import XCTest

final class Wave38BuildersCorrectnessTests: XCTestCase {

  // MARK: - #32 HTMLScriptElement context-aware JSON vs JS sanitization

  private func extractScriptBody(
    _ html: String,
    file: StaticString = #filePath,
    line: UInt = #line
  ) -> String {
    guard let openEnd = html.firstIndex(of: ">"),
      let closeRange = html.range(of: "</script>", options: .backwards)
    else {
      XCTFail("Expected <script>...</script> wrapper, got: \(html)", file: file, line: line)
      return ""
    }
    return String(html[html.index(after: openEnd)..<closeRange.lowerBound])
  }

  private func parseJSONObject(
    _ text: String,
    file: StaticString = #filePath,
    line: UInt = #line
  ) throws -> [String: String] {
    let data = Data(text.utf8)
    let obj = try JSONSerialization.jsonObject(with: data)
    guard let dict = obj as? [String: String] else {
      XCTFail("Expected JSON object of strings, got: \(obj)", file: file, line: line)
      return [:]
    }
    return dict
  }

  func testScriptJSONChainedTypeProducesValidEscapedJSON() throws {
    let chained = script(#"{"x":"<!--","y":"</script>"}"#)
      .type("application/json")
      .render()
    let chainedBody = extractScriptBody(chained)
    XCTAssertFalse(chainedBody.contains("<!--"))
    XCTAssertFalse(chainedBody.lowercased().contains("</script"))
    XCTAssertTrue(chainedBody.contains(#"\u003c!--"#))
    XCTAssertTrue(chainedBody.contains(#"\u003c/script\u003e"#))
    XCTAssertEqual(try parseJSONObject(chainedBody), ["x": "<!--", "y": "</script>"])

    let ldScript = script().type("application/ld+json; charset=utf-8")
    let ldJSON = ldScript {
      #"{"x":"<!--","y":"</SCRIPT>","z":"a&b"}"#
    }.render()
    let ldBody = extractScriptBody(ldJSON)
    XCTAssertFalse(ldBody.contains("<!--"))
    XCTAssertFalse(ldBody.lowercased().contains("</script"))
    XCTAssertEqual(
      try parseJSONObject(ldBody),
      ["x": "<!--", "y": "</SCRIPT>", "z": "a&b"]
    )

    let builderThenType = script {
      #"{"x":"<!--"}"#
    }.type("application/json").render()
    let builderBody = extractScriptBody(builderThenType)
    XCTAssertFalse(builderBody.contains("<!--"))
    XCTAssertEqual(try parseJSONObject(builderBody), ["x": "<!--"])
  }

  func testScriptJSONTypeVariantsAddingAttributeAndReSanitization() throws {
    let jsonTypes = [
      "application/json",
      " APPLICATION/JSON ; charset=utf-8 ",
      "text/json",
      "importmap",
      "ImportMap",
      "speculationrules",
      "application/manifest+json",
      "application/vnd.custom+json; version=1",
    ]
    for mime in jsonTypes {
      let rendered = script(#"{"x":"<!--"}"#).type(mime).render()
      let body = extractScriptBody(rendered)
      XCTAssertFalse(body.contains("<!--"), "Failed to neutralize <!-- for type \(mime)")
      XCTAssertEqual(
        try parseJSONObject(body),
        ["x": "<!--"],
        "Invalid JSON output for type \(mime): \(body)"
      )
    }

    let viaAddingAttribute = script(#"{"x":"<!--"}"#)
      .addingAttribute("type", "application/json")
      .render()
    XCTAssertEqual(try parseJSONObject(extractScriptBody(viaAddingAttribute)), ["x": "<!--"])

    let viaUppercaseTypeAttr = script(#"{"x":"<!--"}"#)
      .addingAttribute("TYPE", "application/json")
      .render()
    XCTAssertEqual(try parseJSONObject(extractScriptBody(viaUppercaseTypeAttr)), ["x": "<!--"])

    let splitNodes = script {
      DOM.DocumentFragment([DOM.Text(#"{"x":"<!"#), DOM.Text(#"--"}"#)])
    }.type("application/json").render()
    let splitBody = extractScriptBody(splitNodes)
    XCTAssertFalse(splitBody.contains("<!--"))
    XCTAssertEqual(try parseJSONObject(splitBody), ["x": "<!--"])

    // Switching back from JSON to JS re-sanitizes from raw content nodes using raw JS escaping.
    let switchedBack = script(#"const s = "<!--";"#)
      .type("application/json")
      .type("text/javascript")
      .render()
    XCTAssertEqual(
      switchedBack,
      #"<script type="text/javascript">const s = "<\!--";</script>"#
    )
  }

  func testScriptPlainJSUsesRawJSSanitization() {
    XCTAssertEqual(
      script("const s = '</script>'; const c = '<!--';").render(),
      "<script>const s = '<\\/script>'; const c = '<\\!--';</script>"
    )
    XCTAssertEqual(
      script("const s = '</script>';").type("module").render(),
      "<script type=\"module\">const s = '<\\/script>';</script>"
    )
    XCTAssertEqual(
      script("const s = '<!--';").type("+json").render(),
      "<script type=\"+json\">const s = '<\\!--';</script>"
    )
    XCTAssertEqual(
      script("const s = '<!--';").type("application/+json").render(),
      "<script type=\"application/+json\">const s = '<\\!--';</script>"
    )
  }

  // MARK: - #33 Precedence-aware JSStatement.await

  func testJSStatementAwaitParenthesizesLowPrecedenceExpressions() {
    XCTAssertEqual(
      JSStatement.await(.assign(.identifier("x"), .call("fetchValue", []))).render(indent: 0),
      "await (x = fetchValue());"
    )
    XCTAssertEqual(
      JSStatement.await(.compoundAssign("+", .identifier("x"), .call("delta", []))).render(indent: 0),
      "await (x += delta());"
    )
    XCTAssertEqual(
      JSStatement.await(.ternary(.identifier("ok"), .call("a", []), .call("b", []))).render(indent: 0),
      "await (ok ? a() : b());"
    )
    XCTAssertEqual(
      JSStatement.await(.binary("+", .identifier("a"), .identifier("b"))).render(indent: 0),
      "await (a + b);"
    )
    XCTAssertEqual(
      JSStatement.await(.nullishCoalesce(.identifier("a"), .identifier("b"))).render(indent: 0),
      "await (a ?? b);"
    )
    XCTAssertEqual(
      JSStatement.await(.arrowFunction([], [.return(.number(1))])).render(indent: 0),
      "await (() => {\n  return 1;\n});"
    )
  }

  func testJSStatementAwaitPreservesHighPrecedenceAndIndent() {
    XCTAssertEqual(
      JSStatement.await(.call("fetchValue", [])).render(indent: 0),
      "await fetchValue();"
    )
    XCTAssertEqual(
      JSStatement.await(.methodCall(.identifier("res"), "json", [])).render(indent: 0),
      "await res.json();"
    )
    XCTAssertEqual(
      JSStatement.await(.identifier("promise")).render(indent: 0),
      "await promise;"
    )
    XCTAssertEqual(
      JSStatement.await(.awaitExpression(.call("f", []))).render(indent: 0),
      "await await f();"
    )
    XCTAssertEqual(
      JSStatement.await(.assign(.identifier("x"), .call("fetchValue", []))).render(indent: 2),
      "    await (x = fetchValue());"
    )
  }

  // MARK: - #34 Compact mixed-content XML.Element rendering

  func testXMLElementMixedContentViaTextPropertyPreservesInlineWhitespace() {
    let p = XML.Element(name: "p", text: "A")
    p.children = [XML.Element(name: "b", text: "B")]
    XCTAssertEqual(p.render(), "<p>A<b>B</b></p>")

    let spaced = XML.Element(name: "p", text: " ")
    spaced.children = [XML.Element(name: "b", text: "B")]
    XCTAssertEqual(spaced.render(), "<p> <b>B</b></p>")

    let escaped = XML.Element(name: "p", text: "A & B")
    escaped.children = [XML.Element(name: "b", text: "C < D")]
    XCTAssertEqual(escaped.render(), "<p>A &amp; B<b>C &lt; D</b></p>")
  }

  func testXMLElementNestedMixedContentRecursesCompactMode() {
    let b = XML.Element(name: "b", text: "B")
    let span = XML.Element(name: "span")
    span.children = [b]
    let p = XML.Element(name: "p", text: "A")
    p.children = [span]
    XCTAssertEqual(p.render(), "<p>A<span><b>B</b></span></p>")

    let innerB = XML.Element(name: "b", text: "B")
    let innerI = XML.Element(name: "i", text: "I")
    let innerSpan = XML.Element(name: "span")
    innerSpan.children = [innerB, innerI]
    let textMixed = XML.Element(name: "p")
    textMixed.children = [XML.Text("A"), XML.Comment("note"), innerSpan, XML.Text("C")]
    XCTAssertEqual(textMixed.render(), "<p>A<!--note--><span><b>B</b><i>I</i></span>C</p>")

    let root = XML.Element(name: "root")
    root.children = [p]
    XCTAssertEqual(root.render(), "<root>\n  <p>A<span><b>B</b></span></p>\n</root>")
  }

  func testXMLElementOnlyContainersRetainBlockIndentation() {
    let root = XML.Element(name: "root")
    root.children = [XML.Element(name: "child", text: "text")]
    XCTAssertEqual(root.render(), "<root>\n  <child>text</child>\n</root>")

    let emptyTextRoot = XML.Element(name: "root", text: "")
    emptyTextRoot.children = [XML.Element(name: "child", text: "text")]
    XCTAssertEqual(emptyTextRoot.render(), "<root>\n  <child>text</child>\n</root>")

    let p = XML.Element(name: "p", text: "A")
    p.children = [XML.Element(name: "b", text: "B")]
    let doc = XML.Document(root: p, declaration: "", namespace: "urn:example")
    XCTAssertEqual(doc.render(), "<p xmlns=\"urn:example\">A<b>B</b></p>")
  }
}
