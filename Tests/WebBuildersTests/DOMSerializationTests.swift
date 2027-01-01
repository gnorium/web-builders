import CSSBuilder
import DOMBuilder
import HTMLBuilder
import JSONFormat
import JSONImportMapFormat
import JSONLDFormat
import WebTypes
import XCTest

final class DOMSerializationTests: XCTestCase {
  private final class MarkupNode: DOM.Node {
    let markup: String
    init(_ markup: String) {
      self.markup = markup
      super.init()
    }
    override func render(indent: Int = 0) -> String { markup }
  }

  func testScriptAndStyleSanitizeAcrossAllChildBoundaries() {
    let js = script {
      DOM.Text("</sc")
      DOM.DocumentFragment([MarkupNode("Ri"), DOM.Text("Pt>")])
      MarkupNode("<!--")
      DOM.Element(ns: .html, tag: "script")
    }
    XCTAssertEqual(js.render(), #"<script>< /scRiPt>\x3c!--<script>\x3c/script></script>"#)

    let css = style() {
      DOM.DocumentFragment([DOM.Text("</St"), DOM.Node()])
      DOM.Text("YlE>")
      MarkupNode("</style>")
      DOM.Element(ns: .html, tag: "style")
    }
    XCTAssertEqual(css.render(), #"<style><\2f StYlE><\2f style><style><\2f style></style>"#)
  }

  func testRawTextUsesFinalDOMChildrenAndScriptType() {
    let element = DOM.Element(ns: .html, tag: "ScRiPt", children: [
      DOM.Text(#"{"key":"<&</scr"#), MarkupNode(#"ipt>"}"#),
    ])
    element.attributes = [("TYPE", "application/json")]
    XCTAssertEqual(
      element.render(),
      #"<ScRiPt type="application/json">{"key":"\u003c\u0026\u003c/script\u003e"}</ScRiPt>"#
    )
    element.attributes = []
    XCTAssertEqual(element.render(), #"<ScRiPt>{"key":"<&<\/script>"}</ScRiPt>"#)

    let css = DOM.Element(ns: .html, tag: "STYLE", selfClosing: true)
    css.children = [DOM.Text("a > b"), MarkupNode("</STYLE>")]
    XCTAssertEqual(css.render(), #"<STYLE>a > b<\2f STYLE></STYLE>"#)
    let typed = script("old")
    typed.children = [DOM.Text("</scr"), DOM.Node(), DOM.Text("ipt>")]
    XCTAssertEqual(typed.type("module").render(), #"<script type="module">< /script></script>"#)
  }

  func testRawTextInterpolationAndOrdinaryHTMLUseDifferentEscaping() {
    let value = "a<&b>"
    let js = script { "if (x < 2 && y > 0) f('\(value)');" }
    XCTAssertEqual(js.render(), "<script>if (x < 2 && y > 0) f('a<&b>');</script>")
    let module = script().type("module")
    XCTAssertEqual(module { "f('\(value)')" }.render(), #"<script type="module">f('a<&b>')</script>"#)
    let css = style() { "a > b { content: '\(value)' }" }
    XCTAssertEqual(css.render(), "<style>a > b { content: 'a<&b>' }</style>")
    let sheet = style().media("screen")
    XCTAssertEqual(sheet { "/* \(value) */" }.render(), #"<style media="screen">/* a<&b> */</style>"#)
    XCTAssertEqual(div { "x:\(value)" }.render(), "<div>x:a&lt;&amp;b&gt;</div>")
    let end = "</script>"
    XCTAssertEqual(script { "'\(end)'" }.render(), #"<script>'<\/script>'</script>"#)
  }

  func testRawTextBuilderAcceptsTypedScriptsAndCSSRules() {
    let structured = script { [.context: "https://schema.org"] as JSONLD }.type("application/ld+json")
    XCTAssertTrue(structured.render().contains(#""@context":"https://schema.org""#))
    let imports = script {
      JSONImportMap(imports: [("widget", "/widget.js")])
    }.type("importmap")
    XCTAssertTrue(imports.render().contains(#""imports":{"widget":"/widget.js"}"#))
    let data = script { JSON.string("<&>") }.type("application/json")
    XCTAssertEqual(data.render(), #"<script type="application/json">"\u003c\u0026\u003e"</script>"#)
    let css = style { selector("a > b") { color("red") } }
    XCTAssertEqual(css.render(), "<style>a > b {\n  color: red;\n}\n</style>")
    let nodes: () -> [DOM.Node] = { [DOM.Text("x < y")] }
    XCTAssertEqual(HTML.HTMLScriptElement(content: nodes).render(), "<script>x < y</script>")
  }

  func testMarkupNamesRejectDelimitersControlsAndNoncharacters() {
    let invalid = [
      "", "a b", "a\t", "a\n", "a\0", "a\u{1F}", "a\u{7F}", "a\"", "a'", "<", ">", "/", "=",
      "a\u{80}", "a\u{9F}", "\u{FFFE}", "\u{FFFF}", "\u{1FFFE}", "\u{10FFFF}",
      String(decoding: [0xEF, 0xB7, 0x90], as: UTF8.self),  // U+FDD0
      String(decoding: [0xEF, 0xB7, 0xAF], as: UTF8.self),  // U+FDEF
    ]
    for name in invalid {
      XCTAssertFalse(DOM.Element.isValidTagName(name))
      XCTAssertFalse(DOM.Element.isValidAttributeName(name))
      let element = DOM.Element(ns: .html, tag: name, children: [DOM.Text("content")], selfClosing: true)
      XCTAssertEqual(element.render(), "")
    }
    for name in ["a-b", "é", "x\u{A0}", "x\u{FDCF}", "x\u{FDF0}", "x\u{10FFFD}", "svg:use"] {
      XCTAssertTrue(DOM.Element.isValidTagName(name))
      XCTAssertTrue(DOM.Element.isValidAttributeName(name))
    }
  }

  func testAttributeValidationAppliesAtConstructionMutationAndRendering() {
    let element = DOM.Element(ns: .html, tag: "input", attributes: [("a b", "bad"), ("ID", "good")],
                              selfClosing: true)
    element.addingAttribute("x=y", "bad")
    XCTAssertEqual(element.attributes.count, 1)
    element.attributes.append(("a\"b", "bad"))
    XCTAssertEqual(element.render(), #"<input id="good"/>"#)
    let html = div().data("", true).data("a b", 2).data("id", "good")
      .setAttribute("a/b", false).setAttribute("a>b", 1).setAttribute("a<b", 1.5)
      .setAttribute("a'b", "bad")
    XCTAssertEqual(html.render(), #"<div data-id="good"></div>"#)
    let svg = DOM.Element(ns: .svg, tag: "use", attributes: [("xlink:href", "icon")])
      .addingAttribute("xml:id", "a").addingAttribute("xmlns:xlink", "urn:x")
    svg.attributes.append(("bad name", "bad"))
    XCTAssertEqual(svg.render(), #"<use xlink:href="icon" xml:id="a" xmlns:xlink="urn:x"></use>"#)
  }

  func testCommentDelimitersRemainInertAfterNULRemoval() {
    for (input, expected) in [
      ("", ""), ("\0>hello", " >hello"), ("-\0>", " ->"), ("<!-", "<!- "),
      ("a-\0-->b--!>c-", "a- - ->b- -!>c- "), ("----", "- - - - "), ("é & > ok", "é & > ok"),
    ] {
      let safe = DOM.Comment.sanitizeHTMLComment(input)
      XCTAssertEqual(safe, expected)
      XCTAssertEqual(DOM.Comment.sanitizeHTMLComment(safe), safe)
    }
  }

  func testBridgeStringBoundsBeforeAndAfterGrowth() {
    let invalid: [Int32] = [.min, -Int32.max, -4, -1, 5, .max]
    for length in invalid {
      XCTAssertNil(readBridgeString(initialCapacity: 4) { _, _ in length })
    }
    XCTAssertNil(readBridgeString(initialCapacity: 4) { _, size in size == 4 ? -9 : 10 })
    XCTAssertNil(readBridgeString(initialCapacity: 4) { _, size in size == 4 ? -9 : .min })
    XCTAssertNil(readBridgeString(initialCapacity: 4) { _, _ in -9 })
    XCTAssertEqual(readBridgeString(initialCapacity: 1) { buffer, size in
      buffer[0] = 65
      return size
    }, "A")
    XCTAssertEqual(readBridgeString(initialCapacity: 4) { _, _ in 0 }, "")
    var sizes: [Int32] = []
    let result = readBridgeString(initialCapacity: 2) { buffer, capacity in
      sizes.append(capacity)
      if capacity < 4 { return -4 }
      buffer[0] = 0xE2
      buffer[1] = 0x82
      buffer[2] = 0xAC
      buffer[3] = 0
      return 3
    }
    XCTAssertEqual(sizes, [2, 4])
    XCTAssertEqual(result, "€")
  }
}
