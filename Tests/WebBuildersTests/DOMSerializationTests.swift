import CSSBuilder
@testable import DOMBuilder
import Foundation
import HTMLBuilder
import JSONFormat
import JSONImportMapFormat
import JSONLDFormat
import SVGBuilder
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
    let invalidForAll = [
      "", "a b", "a\t", "a\n", "a\0", "a\u{1F}", "a\u{7F}", "a\"", "a'", "<", ">", "/", "=",
      "a\u{80}", "a\u{9F}", "\u{FFFE}", "\u{FFFF}", "\u{1FFFE}", "\u{10FFFF}",
      String(decoding: [0xEF, 0xB7, 0x90], as: UTF8.self),  // U+FDD0
      String(decoding: [0xEF, 0xB7, 0xAF], as: UTF8.self),  // U+FDEF
    ]
    for name in invalidForAll {
      XCTAssertFalse(DOM.Element.isValidTagName(name))
      XCTAssertFalse(DOM.Element.isValidAttributeName(name))
      let element = DOM.Element(ns: .html, tag: name, children: [DOM.Text("content")], selfClosing: true)
      XCTAssertEqual(element.render(), "")
    }

    // HTML tag-open state requires an ASCII alphabetic first byte; attribute names stay independent.
    for invalidHTMLTag in ["1item", "-item", "é", "_item", ":item"] {
      XCTAssertFalse(DOM.Element.isValidTagName(invalidHTMLTag), "HTML tag must reject \(invalidHTMLTag)")
      XCTAssertFalse(DOM.Element.isValidTagName(invalidHTMLTag, ns: .html))
      XCTAssertTrue(DOM.Element.isValidAttributeName(invalidHTMLTag), "Attribute name may accept \(invalidHTMLTag)")
      let htmlEl = DOM.Element(ns: .html, tag: invalidHTMLTag, children: [DOM.Text("x")])
      XCTAssertEqual(htmlEl.render(), "")
    }
    // XML/foreign tag names accept non-ASCII XML NameStartChars like "é" while still rejecting leading digits/hyphens.
    XCTAssertTrue(DOM.Element.isValidTagName("é", ns: .svg))
    XCTAssertFalse(DOM.Element.isValidTagName("1item", ns: .svg))
    XCTAssertFalse(DOM.Element.isValidTagName("-item", ns: .svg))
    XCTAssertEqual(DOM.Element(ns: .svg, tag: "é", children: [DOM.Text("x")]).render(), "")

    for name in ["a-b", "my-card-1", "x-é", "x\u{A0}", "x\u{FDCF}", "x\u{FDF0}", "x\u{10FFFD}", "svg:use"] {
      XCTAssertTrue(DOM.Element.isValidTagName(name), "Valid HTML tag rejected: \(name)")
      XCTAssertTrue(DOM.Element.isValidAttributeName(name), "Valid attribute rejected: \(name)")
    }
    XCTAssertEqual(
      DOM.Element(ns: .html, tag: "my-card-1", children: [DOM.Text("ok")]).render(),
      "<my-card-1>ok</my-card-1>"
    )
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

  // MARK: - Live Subtree Serialization Sanitizes Descendant Scripts, Styles & Templates

  private struct MockLiveNode {
    var nodeType: Int32
    var tagName: String = ""
    var namespaceURI: String? = DOM.Namespace.html.rawValue
    var attributes: [(String, String)] = []
    var textContent: String = ""
    var processingInstructionTarget: String = ""
    var processingInstructionData: String = ""
    var innerHTML: String = ""
    var children: [Int32] = []
  }

  private struct MockLiveDOMReader: LiveDOMReading {
    let nodes: [Int32: MockLiveNode]

    func nodeType(of id: Int32) -> Int32 { nodes[id]?.nodeType ?? 0 }
    func tagName(of id: Int32) -> String { nodes[id]?.tagName ?? "" }
    func namespaceURI(of id: Int32) -> String? { nodes[id]?.namespaceURI }
    func attributeNames(of id: Int32) -> String? {
      guard let attrs = nodes[id]?.attributes else { return nil }
      return attrs.map(\.0).joined(separator: " ")
    }
    func attributeValue(of id: Int32, name: String) -> String? {
      nodes[id]?.attributes.last(where: { $0.0 == name })?.1
    }
    func textContent(of id: Int32) -> String { nodes[id]?.textContent ?? "" }
    func processingInstructionTarget(of id: Int32) -> String {
      nodes[id]?.processingInstructionTarget ?? ""
    }
    func processingInstructionData(of id: Int32) -> String {
      nodes[id]?.processingInstructionData ?? ""
    }
    func innerHTML(of id: Int32) -> String { nodes[id]?.innerHTML ?? "" }
    func childIDs(of id: Int32) -> [Int32] { nodes[id]?.children ?? [] }
  }

  private func renderLiveNode(_ id: Int32, in nodes: [Int32: MockLiveNode]) -> String {
    var bytes: [UInt8] = []
    appendRenderedLiveNode(id: id, reader: MockLiveDOMReader(nodes: nodes), to: &bytes)
    return String(decoding: bytes, as: UTF8.self)
  }

  func testLiveParentSerializationSanitizesDescendantScriptsStylesAndTemplates() {
    let tree: [Int32: MockLiveNode] = [
      1: MockLiveNode(nodeType: 1, tagName: "DIV", attributes: [("class", "host")], children: [2, 4, 6, 8, 9, 10]),
      2: MockLiveNode(
        nodeType: 1,
        tagName: "SCRIPT",
        attributes: [("type", "application/json")],
        children: [3]
      ),
      3: MockLiveNode(nodeType: 3, textContent: #"{"label":"</script>","comment":"<!--"}"#),
      4: MockLiveNode(nodeType: 1, tagName: "SCRIPT", children: [5]),
      5: MockLiveNode(nodeType: 3, textContent: #"const end = "</script>";"#),
      6: MockLiveNode(nodeType: 1, tagName: "STYLE", children: [7]),
      7: MockLiveNode(nodeType: 3, textContent: #"a { content: "</style>"; }"#),
      8: MockLiveNode(nodeType: 1, tagName: "BR"),
      9: MockLiveNode(nodeType: 8, textContent: "a--b-"),
      10: MockLiveNode(
        nodeType: 1,
        tagName: "TEMPLATE",
        innerHTML: #"<script type="application/json">{"nested":"</script>"}</script><style>b{content:"</style>"}</style>"#
      ),
    ]

    let rendered = renderLiveNode(1, in: tree)
    XCTAssertFalse(rendered.contains(#""</script>""#), rendered)
    XCTAssertTrue(
      rendered.contains(#"<script type="application/json">{"label":"\u003c/script\u003e","comment":"\u003c!--"}</script>"#),
      rendered
    )
    XCTAssertTrue(
      rendered.contains(#"<script>const end = "<\/script>";</script>"#),
      rendered
    )
    XCTAssertTrue(
      rendered.contains(#"<style>a { content: "<\2f style>"; }</style>"#),
      rendered
    )
    XCTAssertTrue(rendered.contains("<br/>"), rendered)
    XCTAssertTrue(rendered.contains("<!--a- -b- -->"), rendered)
    XCTAssertTrue(
      rendered.contains(#"<template><script type="application/json">{"nested":"\u003c/script\u003e"}</script><style>b{content:"<\2f style>"}</style></template>"#),
      rendered
    )
  }

  func testLiveTemplateSerializationHandlesRegexQuotesTemplatesCRLFAndUnclosedStrings() {
    let cases: [(label: String, innerHTML: String, expected: String)] = [
      (
        "regex containing single quote before sibling script",
        #"<script>const r = /'/;</script><script>const s = "</script>";</script>"#,
        #"<template><script>const r = /'/;</script><script>const s = "<\/script>";</script></template>"#
      ),
      (
        "regex after if-condition containing quote and closing script in string",
        #"<script>if (ok) /'/.test("</script>");</script><script>const x = 1;</script>"#,
        #"<template><script>if (ok) /'/.test("<\/script>");</script><script>const x = 1;</script></template>"#
      ),
      (
        "object literal division before string with closing script",
        #"<script>const q = { a: 1 } / 2; const s = "</script>";</script>"#,
        #"<template><script>const q = { a: 1 } / 2; const s = "<\/script>";</script></template>"#
      ),
      (
        "template interpolation containing backtick inside quoted string",
        #"<script>const t = `${"`"} </script>`;</script><script>const x = 1;</script>"#,
        #"<template><script>const t = `${"`"} <\/script>`;</script><script>const x = 1;</script></template>"#
      ),
      (
        "CRLF line continuation inside JS string before closing script",
        "<script>const s = \"a\\\r\n</script>\";</script>",
        "<template><script>const s = \"a\\\r\n<\\/script>\";</script></template>"
      ),
      (
        "unclosed JS string terminated by newline before closing script",
        "<script>const s = \"unclosed\n</script><script>const s2 = \"</script>\";</script>",
        "<template><script>const s = \"unclosed\n</script><script>const s2 = \"<\\/script>\";</script></template>"
      ),
      (
        "unclosed JS string on same line falls back to first closing script",
        #"<script>const s = "unclosed</script><script>const s2 = '</script>';</script>"#,
        #"<template><script>const s = "unclosed</script><script>const s2 = '<\/script>';</script></template>"#
      ),
      (
        "code-position comparison before regex literal is not split as closing tag",
        #"<script>console.log(0</script/.test("script"))</script>"#,
        #"<template><script>console.log(0< /script/.test("script"))</script></template>"#
      ),
    ]

    for item in cases {
      let tree: [Int32: MockLiveNode] = [
        1: MockLiveNode(nodeType: 1, tagName: "TEMPLATE", innerHTML: item.innerHTML),
      ]
      XCTAssertEqual(renderLiveNode(1, in: tree), item.expected, item.label)
    }
  }

  func testLiveSubtreeSerializationPreservesForeignSVGCaseAndPreLeadingNewline() {
    let tree: [Int32: MockLiveNode] = [
      1: MockLiveNode(nodeType: 1, tagName: "DIV", children: [2, 4]),
      2: MockLiveNode(
        nodeType: 1,
        tagName: "svg",
        namespaceURI: DOM.Namespace.svg.rawValue,
        attributes: [("viewBox", "0 0 10 10")],
        children: [3]
      ),
      3: MockLiveNode(
        nodeType: 1,
        tagName: "linearGradient",
        namespaceURI: DOM.Namespace.svg.rawValue,
        attributes: [("gradientUnits", "userSpaceOnUse")]
      ),
      4: MockLiveNode(nodeType: 1, tagName: "PRE", children: [5]),
      5: MockLiveNode(nodeType: 3, textContent: "\nline 1"),
    ]

    let rendered = renderLiveNode(1, in: tree)
    XCTAssertEqual(
      rendered,
      "<div><svg viewBox=\"0 0 10 10\"><linearGradient gradientUnits=\"userSpaceOnUse\"></linearGradient></svg><pre>\n\nline 1</pre></div>"
    )
  }

  func testForeignScriptAndStyleEscapeCharacterDataInBothVirtualAndLiveSerialization() {
    // Virtual SVG <style> and <script> escape `&`, `<`, `>`, and CR instead of using HTML raw-text rules.
    let svgStyle = DOM.Element(ns: .svg, tag: "style", children: [DOM.Text("A&amp;B\r")])
    XCTAssertEqual(svgStyle.render(), "<style>A&amp;amp;B&#13;</style>")

    let svgScript = DOM.Element(ns: .svg, tag: "script", children: [DOM.Text("if (a < b && c > d) 'A&amp;B'")])
    XCTAssertEqual(svgScript.render(), "<script>if (a &lt; b &amp;&amp; c &gt; d) 'A&amp;amp;B'</script>")

    // HTML <style> and <script> continue to use HTML raw-text rules.
    let htmlStyle = DOM.Element(ns: .html, tag: "style", children: [DOM.Text("A&amp;B")])
    XCTAssertEqual(htmlStyle.render(), "<style>A&amp;B</style>")
    let htmlScript = DOM.Element(ns: .html, tag: "script", children: [DOM.Text("if (a < b && c > d) 'A&amp;B'")])
    XCTAssertEqual(htmlScript.render(), "<script>if (a < b && c > d) 'A&amp;B'</script>")

    // Live serializer uses actual namespaceURI (not tag capitalization) to decide raw-text vs escaped text.
    let liveTree: [Int32: MockLiveNode] = [
      1: MockLiveNode(nodeType: 1, tagName: "DIV", children: [2, 6, 8]),
      2: MockLiveNode(
        nodeType: 1,
        tagName: "svg",
        namespaceURI: DOM.Namespace.svg.rawValue,
        children: [3, 4]
      ),
      3: MockLiveNode(
        nodeType: 1,
        tagName: "style",
        namespaceURI: DOM.Namespace.svg.rawValue,
        children: [5]
      ),
      4: MockLiveNode(
        nodeType: 1,
        tagName: "script",
        namespaceURI: DOM.Namespace.svg.rawValue,
        children: [10]
      ),
      5: MockLiveNode(nodeType: 3, textContent: "A&amp;B"),
      6: MockLiveNode(
        nodeType: 1,
        tagName: "style",
        namespaceURI: DOM.Namespace.html.rawValue,
        children: [7]
      ),
      7: MockLiveNode(nodeType: 3, textContent: "A&amp;B"),
      8: MockLiveNode(
        nodeType: 1,
        tagName: "G",
        namespaceURI: DOM.Namespace.svg.rawValue,
        children: [9]
      ),
      9: MockLiveNode(nodeType: 3, textContent: "A&B"),
      10: MockLiveNode(nodeType: 3, textContent: "if (a < b) 'A&amp;B'"),
    ]
    let rendered = renderLiveNode(1, in: liveTree)
    XCTAssertEqual(
      rendered,
      "<div><svg><style>A&amp;amp;B</style><script>if (a &lt; b) 'A&amp;amp;B'</script></svg><style>A&amp;B</style><G>A&amp;B</G></div>"
    )
  }

  func testLiveSubtreeSerializationPreservesCDATAAndProcessingInstructions() {
    let tree: [Int32: MockLiveNode] = [
      1: MockLiveNode(nodeType: 1, tagName: "svg", namespaceURI: DOM.Namespace.svg.rawValue, children: [2, 3, 4]),
      2: MockLiveNode(nodeType: 4, textContent: "A&B<C>\rD"),
      3: MockLiveNode(
        nodeType: 7,
        processingInstructionTarget: "xml-stylesheet",
        processingInstructionData: "type=\"text/xsl\" href=\"style.xsl\""
      ),
      4: MockLiveNode(nodeType: 1, tagName: "PRE", namespaceURI: DOM.Namespace.html.rawValue, children: [5]),
      5: MockLiveNode(nodeType: 4, textContent: "\nfirst"),
    ]
    XCTAssertEqual(
      renderLiveNode(1, in: tree),
      "<svg>A&amp;B&lt;C&gt;&#13;D<?xml-stylesheet type=\"text/xsl\" href=\"style.xsl\"><pre>\n\nfirst</pre></svg>"
    )
  }

  // MARK: - Generic HTML Void vs Non-Void & Self-Closing Serialization

  func testGenericHTMLElementsDeriveVoidStatusAndPreserveForeignSelfClosingRules() {
    // HTML void elements derive void status ASCII-case-insensitively and never emit end tags.
    XCTAssertEqual(HTML.HTMLElement("br").render(), "<br/>")
    XCTAssertEqual(HTML.HTMLElement("BR").render(), "<BR/>")
    XCTAssertEqual(HTML.HTMLElement("hr").render(), "<hr/>")
    XCTAssertEqual(HTML.HTMLElement("img").addingAttribute("src", "/a.png").render(), #"<img src="/a.png"/>"#)
    XCTAssertEqual(HTML.HTMLElement("area").render(), "<area/>")
    XCTAssertTrue(HTML.HTMLElement("br").selfClosing)

    // Non-void HTML elements ignore selfClosing: true and always emit closing tags.
    XCTAssertEqual(HTML.HTMLElement("div", selfClosing: true).render(), "<div></div>")
    XCTAssertFalse(HTML.HTMLElement("div", selfClosing: true).selfClosing)
    XCTAssertEqual(
      HTML.HTMLElement("div", selfClosing: true) { DOM.Text("kept") }.render(),
      "<div>kept</div>"
    )
    XCTAssertEqual(
      DOM.Element(ns: .html, tag: "span", children: [DOM.Text("ok")], selfClosing: true).render(),
      "<span>ok</span>"
    )

    // Void HTML elements reject children at construction, callAsFunction, and property mutation.
    let brWithInitChild = HTML.HTMLElement("br") { DOM.Text("dropped") }
    XCTAssertTrue(brWithInitChild.children.isEmpty)
    XCTAssertEqual(brWithInitChild.render(), "<br/>")

    let brAfterCall = HTML.HTMLElement("br") { DOM.Text("ignored") }
    _ = brAfterCall { span("also ignored") }
    XCTAssertTrue(brAfterCall.children.isEmpty)
    brAfterCall.children = [DOM.Text("mutated")]
    XCTAssertTrue(brAfterCall.children.isEmpty)
    XCTAssertEqual(brAfterCall.render(), "<br/>")

    // Empty SVG and MathML elements may self-close; non-empty ones emit closing tags so children survive.
    XCTAssertEqual(DOM.Element(ns: .svg, tag: "circle", selfClosing: true).render(), "<circle/>")
    XCTAssertEqual(
      DOM.Element(
        ns: .svg,
        tag: "circle",
        children: [DOM.Element(ns: .svg, tag: "title", children: [DOM.Text("dot")])],
        selfClosing: true
      ).render(),
      "<circle><title>dot</title></circle>"
    )
    XCTAssertEqual(DOM.Element(ns: .mathml, tag: "mspace", selfClosing: true).render(), "<mspace/>")
    XCTAssertEqual(
      DOM.Element(
        ns: .mathml,
        tag: "mrow",
        children: [DOM.Element(ns: .mathml, tag: "mi", children: [DOM.Text("x")])],
        selfClosing: true
      ).render(),
      "<mrow><mi>x</mi></mrow>"
    )
  }

  // MARK: - Live DOM Mutation Materialization & Reference Validation

  private struct RecordingDOMMutator: LiveDOMMutating {
    enum Op: Equatable {
      case createElement(id: Int32, tag: String)
      case createElementNS(id: Int32, ns: String, tag: String)
      case createText(id: Int32, content: String)
      case createFragment(id: Int32)
      case templateContent(templateID: Int32, contentID: Int32)
      case setAttribute(id: Int32, name: String, value: String)
      case setAttributeNS(id: Int32, ns: String, name: String, value: String)
      case appendChild(parent: Int32, child: Int32)
      case insertBefore(parent: Int32, newChild: Int32, reference: Int32)
      case forget(id: Int32)
    }

    var nextID: Int32 = 100
    var ops: [Op] = []
    var templateContentMap: [Int32: Int32] = [:]

    mutating func createElement(_ tag: String) -> Int32 {
      let id = nextID; nextID += 1
      ops.append(.createElement(id: id, tag: tag))
      return id
    }
    mutating func createElementNS(_ namespaceURI: String, _ tag: String) -> Int32 {
      let id = nextID; nextID += 1
      ops.append(.createElementNS(id: id, ns: namespaceURI, tag: tag))
      return id
    }
    mutating func createTextNode(_ content: String) -> Int32 {
      let id = nextID; nextID += 1
      ops.append(.createText(id: id, content: content))
      return id
    }
    mutating func createDocumentFragment() -> Int32 {
      let id = nextID; nextID += 1
      ops.append(.createFragment(id: id))
      return id
    }
    mutating func templateContent(_ elementID: Int32) -> Int32 {
      if let existing = templateContentMap[elementID] {
        ops.append(.templateContent(templateID: elementID, contentID: existing))
        return existing
      }
      let contentID = nextID; nextID += 1
      templateContentMap[elementID] = contentID
      ops.append(.templateContent(templateID: elementID, contentID: contentID))
      return contentID
    }
    mutating func setAttribute(_ elementID: Int32, _ name: String, _ value: String) {
      ops.append(.setAttribute(id: elementID, name: name, value: value))
    }
    mutating func setAttributeNS(
      _ elementID: Int32, _ namespaceURI: String, _ qualifiedName: String, _ value: String
    ) {
      ops.append(.setAttributeNS(id: elementID, ns: namespaceURI, name: qualifiedName, value: value))
    }
    mutating func appendChild(_ parentID: Int32, _ childID: Int32) {
      ops.append(.appendChild(parent: parentID, child: childID))
    }
    mutating func insertBefore(_ parentID: Int32, _ newChildID: Int32, _ referenceID: Int32) {
      ops.append(.insertBefore(parent: parentID, newChild: newChildID, reference: referenceID))
    }
    mutating func forgetIfDetached(_ nodeID: Int32) {
      ops.append(.forget(id: nodeID))
    }

    /// Replays recorded operations into an in-memory DOM graph and returns
    /// visible textContent starting from `rootID` (ignoring inert template contents
    /// unless `includeTemplateContent` is true).
    func replayTextContent(from rootID: Int32, includeTemplateContent: Bool = false) -> String {
      var childrenByParent: [Int32: [Int32]] = [:]
      var textByID: [Int32: String] = [:]
      var isFragment: Set<Int32> = []
      var templateContentByTemplate: [Int32: Int32] = [:]

      for op in ops {
        switch op {
        case .createText(let id, let content):
          textByID[id] = content
        case .createFragment(let id):
          isFragment.insert(id)
        case .templateContent(let templateID, let contentID):
          templateContentByTemplate[templateID] = contentID
          isFragment.insert(contentID)
        case .appendChild(let parent, let child):
          if isFragment.contains(child) {
            let moved = childrenByParent.removeValue(forKey: child) ?? []
            childrenByParent[parent, default: []].append(contentsOf: moved)
          } else {
            childrenByParent[parent, default: []].append(child)
          }
        case .insertBefore(let parent, let child, let ref):
          let nodes = isFragment.contains(child)
            ? (childrenByParent.removeValue(forKey: child) ?? [])
            : [child]
          var list = childrenByParent[parent, default: []]
          if ref >= 0, let idx = list.firstIndex(of: ref) {
            list.insert(contentsOf: nodes, at: idx)
          } else {
            list.append(contentsOf: nodes)
          }
          childrenByParent[parent] = list
        default:
          break
        }
      }

      func collect(_ id: Int32, into out: inout String) {
        if let text = textByID[id] {
          out.append(text)
        }
        for child in childrenByParent[id] ?? [] {
          collect(child, into: &out)
        }
        if includeTemplateContent, let contentID = templateContentByTemplate[id] {
          collect(contentID, into: &out)
        }
      }
      var result = ""
      collect(rootID, into: &result)
      return result
    }
  }

  func testLiveMutationMaterializesVirtualTextElementsFragmentsAndGuardsReferences() {
    let liveParent = DOM.Element(id: 1)
    let liveRef = DOM.Element(id: 2)
    var bridge = RecordingDOMMutator()

    // Virtual text node materializes before appendChild.
    liveParent.appendChild(DOM.Node.text("Hello"), using: &bridge)
    XCTAssertEqual(
      bridge.ops,
      [
        .createText(id: 100, content: "Hello"),
        .appendChild(parent: 1, child: 100),
      ]
    )

    // Virtual nested SVG/HTML/MathML elements preserve namespaces, attributes, and children.
    bridge = RecordingDOMMutator()
    let virtualTree = DOM.Element(
      ns: .svg,
      tag: "svg",
      attributes: [("viewBox", "0 0 10 10")],
      children: [
        DOM.Element(ns: .svg, tag: "circle", attributes: [("r", "4")]),
        DOM.Element(ns: .mathml, tag: "mi", children: [DOM.Text("x")]),
      ]
    )
    liveParent.appendChild(virtualTree, using: &bridge)
    XCTAssertEqual(
      bridge.ops,
      [
        .createElementNS(id: 100, ns: "http://www.w3.org/2000/svg", tag: "svg"),
        .setAttribute(id: 100, name: "viewBox", value: "0 0 10 10"),
        .createElementNS(id: 101, ns: "http://www.w3.org/2000/svg", tag: "circle"),
        .setAttribute(id: 101, name: "r", value: "4"),
        .appendChild(parent: 100, child: 101),
        .createElementNS(id: 102, ns: "http://www.w3.org/1998/Math/MathML", tag: "mi"),
        .appendChild(parent: 100, child: 102),
        .createText(id: 103, content: "x"),
        .appendChild(parent: 102, child: 103),
        .appendChild(parent: 1, child: 100),
      ]
    )

    // Virtual fragment materializes into a browser fragment, inserts before liveRef, and releases the temporary fragment.
    bridge = RecordingDOMMutator()
    let fragment = DOM.Node.fragment([DOM.Node.text("A"), span("B")])
    liveParent.insertBefore(fragment, liveRef, using: &bridge)
    XCTAssertEqual(
      bridge.ops,
      [
        .createFragment(id: 100),
        .createText(id: 101, content: "A"),
        .appendChild(parent: 100, child: 101),
        .createElement(id: 102, tag: "span"),
        .appendChild(parent: 100, child: 102),
        .createText(id: 103, content: "B"),
        .appendChild(parent: 102, child: 103),
        .insertBefore(parent: 1, newChild: 100, reference: 2),
        .forget(id: 100),
      ]
    )

    // Absent (`nil`) reference reserves sentinel -1.
    bridge = RecordingDOMMutator()
    liveParent.insertBefore(DOM.Node.text("Tail"), nil, using: &bridge)
    XCTAssertEqual(
      bridge.ops,
      [
        .createText(id: 100, content: "Tail"),
        .insertBefore(parent: 1, newChild: 100, reference: -1),
      ]
    )

    // Non-nil virtual reference (`id == -1`) reports invalid sentinel -2 without materializing newNode.
    bridge = RecordingDOMMutator()
    let unattachedRef = DOM.Element(ns: .html, tag: "span")
    liveParent.insertBefore(DOM.Node.text("MustNotMaterialize"), unattachedRef, using: &bridge)
    XCTAssertEqual(
      bridge.ops,
      [
        .insertBefore(parent: 1, newChild: -1, reference: -2),
      ]
    )

    // Interpolated HTMLText materializes its structured text and element parts into a fragment.
    bridge = RecordingDOMMutator()
    let richText: HTMLText = "A & \(em("B"))"
    liveParent.appendChild(richText, using: &bridge)
    XCTAssertEqual(
      bridge.ops,
      [
        .createFragment(id: 100),
        .createText(id: 101, content: "A & "),
        .appendChild(parent: 100, child: 101),
        .createElement(id: 102, tag: "em"),
        .appendChild(parent: 100, child: 102),
        .createText(id: 103, content: "B"),
        .appendChild(parent: 102, child: 103),
        .appendChild(parent: 1, child: 100),
        .forget(id: 100),
      ]
    )
  }

  func testLoaderJSBridgeSupportsFragmentCreationAndRejectsInvalidInsertBeforeReferences() throws {
    let loaderURL = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent()  // WebBuildersTests
      .deletingLastPathComponent()  // Tests
      .deletingLastPathComponent()  // web-builders
      .deletingLastPathComponent()  // Gnorium
      .appendingPathComponent("gnorium-web/Public/loader.js")
    guard FileManager.default.fileExists(atPath: loaderURL.path) else {
      throw XCTSkip("gnorium-web/Public/loader.js not present alongside web-builders")
    }
    let loader = try String(contentsOf: loaderURL, encoding: .utf8)
    XCTAssertTrue(loader.contains("document_createDocumentFragment()"))
    XCTAssertTrue(loader.contains("template_content(elementId)"))
    XCTAssertTrue(loader.contains("element_setAttributeNS("))
    XCTAssertTrue(loader.contains("element_getAttributeNS("))
    XCTAssertTrue(loader.contains("element_getNamespaceURI("))
    XCTAssertTrue(loader.contains("processingInstruction_target("))
    XCTAssertTrue(loader.contains("processingInstruction_data("))
    XCTAssertTrue(loader.contains("element_appendChild: unresolved DOM handle"))
    XCTAssertTrue(loader.contains("if (referenceChildId !== -1)"))
    XCTAssertTrue(loader.contains("element_insertBefore: invalid non-nil reference handle"))
    XCTAssertTrue(loader.contains("element_insertBefore: unresolved reference handle"))
    XCTAssertFalse(loader.contains("parent.insertBefore(newChild, refChild || null)"))
  }

  // MARK: - SSR / Live DOM Sibling Spacing Parity

  func testMaterializationMatchesHTMLSiblingSpacingAcrossContainersAndFragments() {
    let cases: [(label: String, node: DOM.Node, expectedHTML: String, expectedText: String)] = [
      (
        "block parent with phrasing siblings",
        div {
          span("New")
          span("York")
        },
        "<div><span>New</span> <span>York</span></div>",
        "New York"
      ),
      (
        "nested fragments inside block parent",
        div {
          span("New")
          DOM.DocumentFragment([DOM.DocumentFragment([span("York")]), span("City")])
        },
        "<div><span>New</span> <span>York</span> <span>City</span></div>",
        "New York City"
      ),
      (
        "inline parent suppresses phrasing spacing",
        span {
          span("New")
          span("York")
        },
        "<span><span>New</span><span>York</span></span>",
        "NewYork"
      ),
      (
        "pre parent suppresses phrasing spacing including nested blocks",
        pre {
          div {
            span("New")
            span("York")
          }
        },
        "<pre><div><span>New</span><span>York</span></div></pre>",
        "NewYork"
      ),
      (
        "direct text packs outer block without affecting nested non-pre block",
        div {
          "City:"
          div {
            span("New")
            span("York")
          }
        },
        "<div>City:<div><span>New</span> <span>York</span></div></div>",
        "City:New York"
      ),
      (
        "inert invalid element skipped between phrasing siblings",
        div {
          span("New")
          DOM.Element(ns: .html, tag: "bad name")
          DOM.DocumentFragment([DOM.Element(ns: .html, tag: "1item")])
          span("York")
        },
        "<div><span>New</span> <span>York</span></div>",
        "New York"
      ),
    ]

    for item in cases {
      XCTAssertEqual(item.node.render(), item.expectedHTML, "HTML mismatch for \(item.label)")
      let liveParent = DOM.Element(id: 1)
      var bridge = RecordingDOMMutator()
      liveParent.appendChild(item.node, using: &bridge)
      XCTAssertEqual(
        bridge.replayTextContent(from: 1),
        item.expectedText,
        "Live DOM visible text mismatch for \(item.label)"
      )
    }
  }

  // MARK: - HTMLTemplateElement Content Materialization

  func testMaterializingTemplatesPopulatesContentFragmentRecursively() {
    let simple = template { span("Example") }
    XCTAssertEqual(simple.content.children.count, 1)
    XCTAssertEqual(simple.render(), "<template><span>Example</span></template>")

    let liveParent = DOM.Element(id: 1)
    var bridge = RecordingDOMMutator()
    liveParent.appendChild(simple, using: &bridge)
    // Template element (100) has 0 direct children; its content fragment (101) receives <span>Example</span>.
    XCTAssertEqual(
      bridge.ops,
      [
        .createElement(id: 100, tag: "template"),
        .templateContent(templateID: 100, contentID: 101),
        .createElement(id: 102, tag: "span"),
        .appendChild(parent: 101, child: 102),
        .createText(id: 103, content: "Example"),
        .appendChild(parent: 102, child: 103),
        .appendChild(parent: 1, child: 100),
      ]
    )
    XCTAssertFalse(bridge.ops.contains { if case .appendChild(parent: 100, child: _) = $0 { return true }; return false })
    XCTAssertEqual(bridge.replayTextContent(from: 1, includeTemplateContent: false), "")
    XCTAssertEqual(bridge.replayTextContent(from: 1, includeTemplateContent: true), "Example")

    // Nested templates recursively populate each template's own content fragment.
    let nested = template {
      span("Outer")
      template {
        span("Inner")
      }
    }
    bridge = RecordingDOMMutator()
    liveParent.appendChild(nested, using: &bridge)
    XCTAssertEqual(bridge.replayTextContent(from: 1, includeTemplateContent: false), "")
    XCTAssertEqual(bridge.replayTextContent(from: 1, includeTemplateContent: true), "Outer Inner")
    let templateContentCalls = bridge.ops.filter {
      if case .templateContent = $0 { return true }
      return false
    }
    XCTAssertEqual(templateContentCalls.count, 2)
  }

  // MARK: - Namespaced Foreign Attributes During Materialization & Live Mutation

  func testForeignAttributesUseSetAttributeNSOnMaterializationAndLiveMutation() {
    let iconUse = use()
      .xlinkHref("#icon")
      .xmlSpace("preserve")
      .xmlnsXlink("http://www.w3.org/1999/xlink")
      .addingAttribute("href", "#plain")

    let liveParent = DOM.Element(id: 1)
    var bridge = RecordingDOMMutator()
    liveParent.appendChild(iconUse, using: &bridge)
    XCTAssertEqual(
      bridge.ops,
      [
        .createElementNS(id: 100, ns: "http://www.w3.org/2000/svg", tag: "use"),
        .setAttributeNS(
          id: 100,
          ns: "http://www.w3.org/1999/xlink",
          name: "xlink:href",
          value: "#icon"
        ),
        .setAttributeNS(
          id: 100,
          ns: "http://www.w3.org/XML/1998/namespace",
          name: "xml:space",
          value: "preserve"
        ),
        .setAttributeNS(
          id: 100,
          ns: "http://www.w3.org/2000/xmlns/",
          name: "xmlns:xlink",
          value: "http://www.w3.org/1999/xlink"
        ),
        .setAttribute(id: 100, name: "href", value: "#plain"),
        .appendChild(parent: 1, child: 100),
      ]
    )

    // Subsequent live mutations on a foreign element route through setAttributeNS,
    // while live HTML elements continue using null-namespace setAttribute.
    bridge = RecordingDOMMutator()
    DOM.Element.applyLiveAttribute(
      elementID: 20,
      namespaceURI: DOM.Namespace.svg.rawValue,
      name: "xlink:href",
      value: "#updated",
      using: &bridge
    )
    DOM.Element.applyLiveAttribute(
      elementID: 20,
      namespaceURI: DOM.Namespace.svg.rawValue,
      name: "xml:space",
      value: "preserve",
      using: &bridge
    )
    DOM.Element.applyLiveAttribute(
      elementID: 20,
      namespaceURI: DOM.Namespace.svg.rawValue,
      name: "xmlns:xlink",
      value: "http://www.w3.org/1999/xlink",
      using: &bridge
    )
    DOM.Element.applyLiveAttribute(
      elementID: 21,
      namespaceURI: DOM.Namespace.html.rawValue,
      name: "xlink:href",
      value: "#html-attr",
      using: &bridge
    )
    XCTAssertEqual(
      bridge.ops,
      [
        .setAttributeNS(id: 20, ns: "http://www.w3.org/1999/xlink", name: "xlink:href", value: "#updated"),
        .setAttributeNS(id: 20, ns: "http://www.w3.org/XML/1998/namespace", name: "xml:space", value: "preserve"),
        .setAttributeNS(id: 20, ns: "http://www.w3.org/2000/xmlns/", name: "xmlns:xlink", value: "http://www.w3.org/1999/xlink"),
        .setAttribute(id: 21, name: "xlink:href", value: "#html-attr"),
      ]
    )
  }

  // MARK: - Live Structured HTMLText Interpolation & Bounded Capacity Hints

  func testInterpolatedHTMLTextReflectsLateMutationsAndPreContextAcrossAllTargets() throws {
    let element = em("before")
    let text = HTMLText(parts: [.node(element)])
    _ = element.id("late")

    XCTAssertEqual(text.render(), #"<em id="late">before</em>"#)
    XCTAssertEqual(div { text }.render(), #"<div><em id="late">before</em></div>"#)

    let liveParent = DOM.Element(id: 1)
    var bridge = RecordingDOMMutator()
    liveParent.appendChild(text, using: &bridge)
    XCTAssertTrue(bridge.ops.contains(.setAttribute(id: 101, name: "id", value: "late")))

    let xml = try svg {
      foreignObject(htmlContent: {
        div { text }
      })
    }.asXMLDocument().render()
    XCTAssertTrue(xml.contains(#"<em id="late">before</em>"#), xml)

    // Two-span fragment interpolated into HTMLText honors enclosing <pre> vs <div> spacing.
    let frag = DOM.DocumentFragment([span("New"), span("York")])
    let interpolatedFrag = HTMLText(parts: [.node(frag)])
    XCTAssertEqual(div { interpolatedFrag }.render(), "<div><span>New</span> <span>York</span></div>")
    XCTAssertEqual(pre { interpolatedFrag }.render(), "<pre><span>New</span><span>York</span></pre>")

    bridge = RecordingDOMMutator()
    liveParent.appendChild(pre { interpolatedFrag }, using: &bridge)
    XCTAssertEqual(bridge.replayTextContent(from: 1), "NewYork")

    bridge = RecordingDOMMutator()
    liveParent.appendChild(div { interpolatedFrag }, using: &bridge)
    XCTAssertEqual(bridge.replayTextContent(from: 1), "New York")
  }

  func testHTMLTextStringInterpolationClampsLargeCapacityHints() {
    for count in [-5, 0, 8, 1_073_741_824, Int.max] {
      var interp = HTMLText.StringInterpolation(literalCapacity: 16, interpolationCount: count)
      interp.appendLiteral("a & b")
      let text = HTMLText(stringInterpolation: interp)
      XCTAssertEqual(text.render(), "a &amp; b")
    }
  }

  // MARK: - Title & Textarea Text-Only Content Model

  func testTitleEnforcesTextOnlyContentAndEscapesSpecialCharacters() {
    XCTAssertEqual(title("A < B & C > D\rE").render(), "<title>A &lt; B &amp; C &gt; D&#13;E</title>")
    XCTAssertEqual(title { "Page <1> & 2" }.render(), "<title>Page &lt;1&gt; &amp; 2</title>")
    XCTAssertEqual(title().render(), "<title></title>")

    // Element-valued and raw children cannot enter title or textarea serialization paths.
    let rawTitle = DOM.Element(ns: .html, tag: "title", children: [em("Example"), DOM.Text("kept"), raw("<b>raw</b>")])
    XCTAssertEqual(rawTitle.render(), "<title>kept</title>")

    let typedTitle = title("before")
    typedTitle.children = [em("Example")]
    XCTAssertEqual(typedTitle.render(), "<title></title>")

    _ = typedTitle { "after" }
    XCTAssertEqual(typedTitle.render(), "<title>after</title>")

    var bridge = RecordingDOMMutator()
    typedTitle.appendChild(em("blocked"), using: &bridge)
    typedTitle.insertBefore(em("blocked"), nil, using: &bridge)
    XCTAssertEqual(typedTitle.render(), "<title>after</title>")
  }

  // MARK: - Foreign Duplicate Attribute Deduplication

  func testForeignDuplicateAttributesKeepLastOccurrenceAcrossAllConsumers() throws {
    let fromInit = DOM.Element(
      ns: .svg,
      tag: "rect",
      attributes: [("x", "1"), ("viewBox", "0 0 10 10"), ("x", "2")]
    )
    XCTAssertEqual(fromInit.render(), #"<rect viewBox="0 0 10 10" x="2"></rect>"#)
    XCTAssertEqual(fromInit.currentAttributeValue("x"), "2")

    // Direct mutation keeps last value while preserving SVG casing and case-distinct names.
    let mutated = rect()
    mutated.attributes.append(("x", "1"))
    mutated.attributes.append(("x", "2"))
    mutated.attributes.append(("viewBox", "0 0 24 24"))
    mutated.attributes.append(("viewbox", "lower"))
    XCTAssertEqual(mutated.render(), #"<rect x="2" viewBox="0 0 24 24" viewbox="lower"></rect>"#)

    let liveParent = DOM.Element(id: 1)
    var bridge = RecordingDOMMutator()
    liveParent.appendChild(fromInit, using: &bridge)
    XCTAssertEqual(
      bridge.ops,
      [
        .createElementNS(id: 100, ns: "http://www.w3.org/2000/svg", tag: "rect"),
        .setAttribute(id: 100, name: "viewBox", value: "0 0 10 10"),
        .setAttribute(id: 100, name: "x", value: "2"),
        .appendChild(parent: 1, child: 100),
      ]
    )

    let xml = try svg { fromInit }.asXMLDocument().render()
    XCTAssertTrue(xml.contains(#"x="2""#), xml)
    XCTAssertFalse(xml.contains(#"x="1""#), xml)
  }

  // MARK: - Virtual insertBefore Node Identity Matching

  func testVirtualInsertBeforeMatchesLiveBackedNodesByNumericID() {
    var bridge = RecordingDOMMutator()

    // Virtual Element parent containing a live-backed child (id: 7).
    let liveChildA = DOM.Element(id: 7)
    let liveChildB = DOM.Element(id: 7)  // distinct Swift wrapper for same live DOM node
    let differentLive = DOM.Element(id: 8)
    let virtualParent = div { liveChildA }

    let inserted = span("before")
    virtualParent.insertBefore(inserted, liveChildB, using: &bridge)
    XCTAssertEqual(virtualParent.children.count, 2)
    XCTAssertTrue(virtualParent.children[0] === inserted)
    XCTAssertTrue(virtualParent.children[1] === liveChildA)

    let rejected = span("nope")
    virtualParent.insertBefore(rejected, differentLive, using: &bridge)
    XCTAssertEqual(virtualParent.children.count, 2)

    // Virtual DocumentFragment parent uses identical ID matching for live-backed children.
    let fragLiveA = DOM.Element(id: 12)
    let fragLiveB = DOM.Element(id: 12)
    let virtualFragment = DOM.DocumentFragment([fragLiveA])
    let fragInserted = span("first")
    virtualFragment.insertBefore(fragInserted, fragLiveB, using: &bridge)
    XCTAssertEqual(virtualFragment.children.count, 2)
    XCTAssertTrue(virtualFragment.children[0] === fragInserted)

    virtualFragment.insertBefore(span("missing"), DOM.Element(id: 13), using: &bridge)
    XCTAssertEqual(virtualFragment.children.count, 2)

    // Genuinely virtual children (id < 0) still match strictly by Swift reference identity.
    let v1 = span("v1")
    let v2 = span("v2")
    let virtualOnlyParent = div { v1 }
    virtualOnlyParent.insertBefore(span("miss"), v2, using: &bridge)
    XCTAssertEqual(virtualOnlyParent.children.count, 1)
    let vHit = span("hit")
    virtualOnlyParent.insertBefore(vHit, v1, using: &bridge)
    XCTAssertEqual(virtualOnlyParent.children.count, 2)
    XCTAssertTrue(virtualOnlyParent.children[0] === vHit)
  }
}
