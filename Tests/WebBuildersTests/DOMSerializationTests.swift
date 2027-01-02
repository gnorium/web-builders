import CSSBuilder
@testable import DOMBuilder
import Foundation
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

  // MARK: - Live Subtree Serialization Sanitizes Descendant Scripts, Styles & Templates

  private struct MockLiveNode {
    var nodeType: Int32
    var tagName: String = ""
    var attributes: [(String, String)] = []
    var textContent: String = ""
    var innerHTML: String = ""
    var children: [Int32] = []
  }

  private struct MockLiveDOMReader: LiveDOMReading {
    let nodes: [Int32: MockLiveNode]

    func nodeType(of id: Int32) -> Int32 { nodes[id]?.nodeType ?? 0 }
    func tagName(of id: Int32) -> String { nodes[id]?.tagName ?? "" }
    func attributeNames(of id: Int32) -> String? {
      guard let attrs = nodes[id]?.attributes else { return nil }
      return attrs.map(\.0).joined(separator: " ")
    }
    func attributeValue(of id: Int32, name: String) -> String? {
      nodes[id]?.attributes.last(where: { $0.0 == name })?.1
    }
    func textContent(of id: Int32) -> String { nodes[id]?.textContent ?? "" }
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
      2: MockLiveNode(nodeType: 1, tagName: "svg", attributes: [("viewBox", "0 0 10 10")], children: [3]),
      3: MockLiveNode(nodeType: 1, tagName: "linearGradient", attributes: [("gradientUnits", "userSpaceOnUse")]),
      4: MockLiveNode(nodeType: 1, tagName: "PRE", children: [5]),
      5: MockLiveNode(nodeType: 3, textContent: "\nline 1"),
    ]

    let rendered = renderLiveNode(1, in: tree)
    XCTAssertEqual(
      rendered,
      "<div><svg viewBox=\"0 0 10 10\"><linearGradient gradientUnits=\"userSpaceOnUse\"></linearGradient></svg><pre>\n\nline 1</pre></div>"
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
      case setAttribute(id: Int32, name: String, value: String)
      case appendChild(parent: Int32, child: Int32)
      case insertBefore(parent: Int32, newChild: Int32, reference: Int32)
      case forget(id: Int32)
    }

    var nextID: Int32 = 100
    var ops: [Op] = []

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
    mutating func setAttribute(_ elementID: Int32, _ name: String, _ value: String) {
      ops.append(.setAttribute(id: elementID, name: name, value: value))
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
    XCTAssertTrue(loader.contains("element_appendChild: unresolved DOM handle"))
    XCTAssertTrue(loader.contains("if (referenceChildId !== -1)"))
    XCTAssertTrue(loader.contains("element_insertBefore: invalid non-nil reference handle"))
    XCTAssertTrue(loader.contains("element_insertBefore: unresolved reference handle"))
    XCTAssertFalse(loader.contains("parent.insertBefore(newChild, refChild || null)"))
  }
}
