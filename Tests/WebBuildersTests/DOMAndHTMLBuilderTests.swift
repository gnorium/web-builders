import CSSBuilder
import CSSOMBuilder
@testable import DOMBuilder
import Foundation
import HTMLBuilder
import SVGBuilder
import WebTypes
import XCTest

final class DOMAndHTMLBuilderTests: XCTestCase {

  // MARK: - DOM.RenderedSnapshot & concurrent IconSprite safety

  func testRenderedSnapshotIsSendableAndEquatable() async {
    let node = div {
      span("Hello")
      span("World")
    }.class("greeting")
    let snapshot = DOM.RenderedSnapshot(node)
    let transferred = await Task.detached { snapshot }.value
    XCTAssertEqual(transferred, snapshot)
    XCTAssertEqual(transferred.html, "<div class=\"greeting\"><span>Hello</span> <span>World</span></div>")
  }

  func testIconSpriteHandlesConcurrentRegistrationAndDynamicHashing() async {
    let sprite = DOM.IconSprite()
    await DOM.IconSprite.$current.withValue(sprite) {
      await withTaskGroup(of: Void.self) { group in
        for i in 0..<64 {
          group.addTask {
            let id = "sym-\(i)"
            let shapes = "<circle cx=\"\(i)\" cy=\"0\" r=\"1\"/>"
            XCTAssertTrue(sprite.register(id: id, viewBox: "0 0 10 10", shapes: shapes))
            XCTAssertTrue(sprite.register(id: id, viewBox: "0 0 10 10", shapes: shapes))
            _ = svg {
              circle().cx(Double(i)).cy(1).r(1)
            }
            .class("concurrent-icon-view")
            .viewBox(0, 0, 10, 10)
            .render()
          }
        }
      }
    }

    let batchHTML = DOM.IconSprite.renderingStandalone {
      let body = (0..<16).map { i in
        svg {
          circle().cx(Double(i)).cy(0).r(2)
        }
        .class("batch-icon-view")
        .viewBox(0, 0, 10, 10)
      }
      return DOM.DocumentFragment(body).render()
    }
    for i in 0..<16 {
      XCTAssertTrue(batchHTML.contains("cx=\"\(i)\""))
    }
    var spriteBuffer = ""
    sprite.writeRest(to: &spriteBuffer)
    for i in 0..<64 {
      XCTAssertTrue(spriteBuffer.contains("<symbol id=\"sym-\(i)\""))
    }
    XCTAssertEqual(sprite.hashComputationCount, 64)
  }

  // MARK: - Case-insensitive HTML attribute replacement vs foreign-element casing

  func testHTMLAttributeNamesAreASCIINormalizedAndDeduplicated() {
    let replaced = div()
      .addingAttribute("TITLE", "A")
      .addingAttribute("title", "B")
    XCTAssertEqual(replaced.render(), "<div title=\"B\"></div>")

    let removed = div()
      .addingAttribute("TITLE", "A")
      .removingAttribute("title")
    XCTAssertEqual(removed.render(), "<div></div>")

    let initDedup = DOM.Element(
      ns: .html,
      tag: "div",
      attributes: [("TITLE", "A"), ("title", "B")]
    )
    XCTAssertEqual(initDedup.render(), "<div title=\"B\"></div>")

    let boolRemoved = input()
      .addingAttribute("DISABLED", "DISABLED")
      .addingBooleanAttribute("disabled", false)
    XCTAssertEqual(boolRemoved.render(), "<input/>")

    let directMutation = div()
    directMutation.attributes.append(("TITLE", "A"))
    directMutation.attributes.append(("title", "B"))
    XCTAssertEqual(directMutation.render(), "<div title=\"B\"></div>")

    // Foreign-element (SVG) attributes preserve exact casing.
    let vector = svg()
      .addingAttribute("viewBox", "0 0 24 24")
      .addingAttribute("preserveAspectRatio", "xMidYMid meet")
    XCTAssertEqual(
      vector.render(),
      "<svg viewBox=\"0 0 24 24\" preserveAspectRatio=\"xMidYMid meet\"></svg>"
    )
  }

  // MARK: - translate boolean serialization

  func testTranslateBooleanAttributesEmitYesOrNo() {
    XCTAssertEqual(div().translate(false).render(), "<div translate=\"no\"></div>")
    XCTAssertEqual(div().translate(true).render(), "<div translate=\"yes\"></div>")
    XCTAssertEqual(div().translate(.no).render(), "<div translate=\"no\"></div>")
    XCTAssertEqual(div().translate(.yes).render(), "<div translate=\"yes\"></div>")
    XCTAssertEqual(div().addingBooleanAttribute("translate", false).render(), "<div translate=\"no\"></div>")
    XCTAssertEqual(div().addingBooleanAttribute("TRANSLATE", true).render(), "<div translate=\"yes\"></div>")
    XCTAssertEqual(div().setAttribute("translate", false).render(), "<div translate=\"no\"></div>")
    XCTAssertEqual(div().setAttribute("TRANSLATE", true).render(), "<div translate=\"yes\"></div>")
    XCTAssertEqual(input().disabled(true).render(), "<input disabled=\"disabled\"/>")
    XCTAssertEqual(input().disabled(false).render(), "<input/>")
  }

  // MARK: - Attribute and text carriage return escaping

  func testAttributeAndTextCarriageReturnIsEscapedAsNumericReference() {
    XCTAssertEqual(escapeHTMLAttributeValue("a\rb"), "a&#13;b")
    XCTAssertEqual(div().title("a\rb").render(), "<div title=\"a&#13;b\"></div>")
    XCTAssertEqual(escapeHTMLTextContent("a\rb"), "a&#13;b")
  }

  // MARK: - DocumentFragment sibling spacing

  func testEmptyAndBlockFragmentsDoNotIntroduceSpuriousSpaces() {
    let emptyBetweenInline = div {
      span("a")
      DOM.DocumentFragment([])
      span("b")
    }
    XCTAssertEqual(emptyBetweenInline.render(), "<div><span>a</span> <span>b</span></div>")

    let nestedEmptyBetweenInline = div {
      span("a")
      DOM.DocumentFragment([DOM.DocumentFragment([])])
      span("b")
    }
    XCTAssertEqual(nestedEmptyBetweenInline.render(), "<div><span>a</span> <span>b</span></div>")

    let blockFragmentBetweenBlocks = div {
      div { "a" }
      DOM.DocumentFragment([div { "x" }])
      div { "b" }
    }
    XCTAssertEqual(blockFragmentBetweenBlocks.render(), "<div><div>a</div><div>x</div><div>b</div></div>")

    let emptyTopLevel = DOM.DocumentFragment([
      div { "a" },
      DOM.DocumentFragment([]),
      div { "b" },
    ])
    XCTAssertEqual(emptyTopLevel.render(), "<div>a</div><div>b</div>")
  }

  // MARK: - Exact UTF-8 sprite ID keying & conflict rejection

  func testIconSpriteDistinguishesNFCAndNFDIDsAndRejectsConflicts() {
    let nfc = "icon-\u{00E9}"        // é (precomposed)
    let nfd = "icon-e\u{0301}"        // e + combining acute (decomposed)
    XCTAssertNotEqual(Array(nfc.utf8), Array(nfd.utf8))

    var registeredNFC = false
    var registeredNFD = false
    var rejectedConflict = true
    var acceptedIdentical = false
    var rejectedDefCollision = true

    let html = DOM.IconSprite.renderingStandalone {
      guard let sprite = DOM.IconSprite.current else { return "" }
      registeredNFC = sprite.register(id: nfc, viewBox: "0 0 10 10", shapes: "<circle/>")
      registeredNFD = sprite.register(id: nfd, viewBox: "0 0 10 10", shapes: "<rect/>")
      acceptedIdentical = sprite.register(id: nfc, viewBox: "0 0 10 10", shapes: "<circle/>")
      rejectedConflict = sprite.register(id: nfc, viewBox: "0 0 10 10", shapes: "<path/>")
      rejectedDefCollision = sprite.registerDef(id: nfc, markup: "<clipPath id=\"x\"/>")
      return ""
    }

    XCTAssertTrue(registeredNFC)
    XCTAssertTrue(registeredNFD)
    XCTAssertTrue(acceptedIdentical)
    XCTAssertFalse(rejectedConflict)
    XCTAssertFalse(rejectedDefCollision)
    XCTAssertTrue(html.contains("<symbol id=\"\(nfc)\" viewBox=\"0 0 10 10\"><circle/></symbol>"))
    XCTAssertTrue(html.contains("<symbol id=\"\(nfd)\" viewBox=\"0 0 10 10\"><rect/></symbol>"))
    XCTAssertFalse(html.contains("<path/>"))
    XCTAssertFalse(html.contains("<clipPath"))

    // Conflicting staticSpriteSymbol on an SVG element falls back to its own shapes inline.
    let conflictRendered = DOM.IconSprite.renderingStandalone {
      guard let sprite = DOM.IconSprite.current else { return "" }
      _ = sprite.register(id: "shared-id", viewBox: "0 0 10 10", shapes: "<circle/>")
      return svg()
        .viewBox(0, 0, 10, 10)
        .spriteSymbol(id: "shared-id", viewBox: "0 0 10 10", shapes: "<rect/>")
        .render()
    }
    XCTAssertTrue(conflictRendered.contains("<rect/>"))
    XCTAssertFalse(conflictRendered.contains("<use href=\"#shared-id\"></use>"))
  }

  // MARK: - Structured sprite shape retention on DOM.Element

  func testSpriteSymbolRetainsChildElementsAndShapeBuilder() {
    let circleEl = circle().cx(512).cy(512).r(256)
    let withChildren = svg()
      .viewBox(0, 0, 1024, 1024)
      .spriteSymbol(
        id: "i-test-children",
        viewBox: "0 0 1024 1024",
        shapes: "<circle cx=\"512\" cy=\"512\" r=\"256\"/>",
        childElements: [circleEl]
      )
    XCTAssertEqual(withChildren.spriteChildElements?.count, 1)
    XCTAssertEqual(withChildren.spriteChildElements?.first?.tag, "circle")

    let withBuilder = svg()
      .viewBox(0, 0, 1024, 1024)
      .spriteSymbol(
        id: "i-test-builder",
        viewBox: "0 0 1024 1024",
        shapes: "<circle cx=\"512\" cy=\"512\" r=\"256\"/>",
        shapeBuilder: { [circle().cx(512).cy(512).r(256)] }
      )
    let built = withBuilder.spriteShapeBuilder?()
    XCTAssertEqual(built?.count, 1)
    XCTAssertEqual(built?.first?.tag, "circle")
  }

  // MARK: - Class-derived CSS selector escaping & HTML ASCII whitespace

  func testClassDerivedSelectorSplitsOnHTMLWhitespaceAndEscapesIdentifier() {
    let rule = selector("&:hover") {
      color(.red)
    }

    let dottedCollector = HTMLGlobalStyle.collecting {
      _ = processStyleBlock(
        cssItems: [rule],
        prefix: true,
        className: "foo.bar extra",
        existingStyle: nil
      )
    }
    XCTAssertTrue(dottedCollector.getAndReset().contains(".foo\\.bar:hover {"))

    let tabbedCollector = HTMLGlobalStyle.collecting {
      _ = processStyleBlock(
        cssItems: [rule],
        prefix: true,
        className: "\t\n foo.bar\rextra",
        existingStyle: nil
      )
    }
    XCTAssertTrue(tabbedCollector.getAndReset().contains(".foo\\.bar:hover {"))

    let whitespaceOnlyCollector = HTMLGlobalStyle.collecting {
      let result = processStyleBlock(
        cssItems: [selector("&") { color(.green) }],
        prefix: true,
        className: " \t\u{0C}\r\n ",
        existingStyle: nil
      )
      XCTAssertEqual(result.inlineStyle, "color: green;")
    }
    XCTAssertEqual(whitespaceOnlyCollector.getAndReset(), "")
  }

  // MARK: - Reusable style blocks do not mutate caller declarations & multiple sentinels merge

  func testReusableStyleBlockAccumulatesAllSentinelsWithoutMutation() {
    let firstDecl = CSSOM.CSSStyleDeclaration()
    firstDecl.appendProperty("display", "flex")
    let secondDecl = CSSOM.CSSStyleDeclaration()
    secondDecl.appendProperty("gap", "4px")
    let deepSelfRule = selector("&") {
      color(.red)
      selector("&") {
        selector("&") {
          opacity(0.5)
        }
      }
    }
    let items: [CSSOM.CSSRule] = [
      CSSOM.CSSStyleRule("", style: firstDecl),
      CSSOM.CSSStyleRule("", style: secondDecl),
      deepSelfRule,
    ]

    let firstRun = processStyleBlock(
      cssItems: items,
      prefix: true,
      className: "",
      existingStyle: nil
    )
    let secondRun = processStyleBlock(
      cssItems: items,
      prefix: true,
      className: "",
      existingStyle: nil
    )

    let expected = "display: flex; gap: 4px; color: red; opacity: 0.5;"
    XCTAssertEqual(firstRun.inlineStyle, expected)
    XCTAssertEqual(secondRun.inlineStyle, expected)
    XCTAssertEqual(firstDecl.length, 1)
    XCTAssertEqual(secondDecl.length, 1)
    XCTAssertEqual(deepSelfRule.style.length, 1)
  }

  // MARK: - Exact UTF-8 first-seen global stylesheet deduplication

  func testGlobalStyleDeduplicatesByExactUTF8BytesPreservingFirstSeenOrder() {
    let unicodeCollector = HTMLGlobalStyle.collecting {
      HTMLGlobalStyle.shared.append(".c-\u{00E9} { color: red; }")
      HTMLGlobalStyle.shared.append(".c-e\u{0301} { color: red; }")
    }
    let unicodeCSS = unicodeCollector.getAndReset()
    XCTAssertTrue(unicodeCSS.contains(".c-\u{00E9} { color: red; }"))
    XCTAssertTrue(unicodeCSS.contains(".c-e\u{0301} { color: red; }"))

    let repeatedCollector = HTMLGlobalStyle.collecting {
      for _ in 0..<20 {
        HTMLGlobalStyle.shared.append(".x { color: red; }")
        HTMLGlobalStyle.shared.append(".x { color: blue; }")
      }
    }
    let repeatedCSS = repeatedCollector.getAndReset()
    XCTAssertEqual(
      repeatedCSS,
      ".x { color: red; }\n\n.x { color: blue; }\n"
    )
  }

  // MARK: - Owner registry deduplication & full reset

  func testGlobalStyleOwnerRegistryDeduplicatesMergesAndClearsAllStateOnReset() async {
    let collector = HTMLGlobalStyle.collecting {
      HTMLGlobalStyle.shared.registerOwner("alpha-view")
      HTMLGlobalStyle.shared.registerOwner("alpha-view")
    }
    let other = HTMLGlobalStyle.collecting {
      HTMLGlobalStyle.shared.append(".a { color: red; }", styleSheet: "alpha-view")
      HTMLGlobalStyle.shared.append(".b { color: blue; }", styleSheet: "beta-view")
    }
    collector.append(other)
    collector.append(collector)  // self-append must not deadlock

    XCTAssertEqual(collector.currentStyleSheetOwners(), ["alpha-view", "beta-view"])

    let firstDrain = collector.getAndResetStyleSheets()
    XCTAssertEqual(firstDrain.map(\.owner), ["alpha-view", "beta-view"])

    // Re-registering after drain must succeed (ownersWithRules cleared atomically).
    collector.registerOwner("alpha-view")
    XCTAssertEqual(collector.currentStyleSheetOwners(), ["alpha-view"])
    collector.reset()
    XCTAssertEqual(collector.currentStyleSheetOwners(), [])

    await HTMLGlobalStyle.withRequestCollector(ownersOnly: true) {
      HTMLGlobalStyle.shared.registerOwner("card-view")
      XCTAssertEqual(HTMLGlobalStyle.shared.getAndResetStyleSheets().map(\.owner), ["card-view"])
      HTMLGlobalStyle.shared.registerOwner("card-view")
      XCTAssertEqual(HTMLGlobalStyle.shared.currentStyleSheets().map(\.owner), ["card-view"])
    }
  }

  // MARK: - Hydrated element `.style` preserves live inline styles & class scope

  private final class HydratedHTMLElementStub: DOM.Element, HTMLElementBuildable {
    var liveAttributes: [String: String]

    init(id: Int32, liveAttributes: [String: String]) {
      self.liveAttributes = liveAttributes
      super.init(id: id)
    }

    override func currentAttributeValue(_ name: String) -> String? {
      liveAttributes[name.lowercased()]
    }

    @discardableResult
    override func addingAttribute(_ key: String, _ value: String) -> Self {
      liveAttributes[key.lowercased()] = value
      return self
    }

    @discardableResult
    override func removingAttribute(_ key: String) -> Self {
      liveAttributes.removeValue(forKey: key.lowercased())
      return self
    }
  }

  func testHydratedElementStylePreservesExistingLiveInlineStyleAndClass() {
    let hydrated = HydratedHTMLElementStub(
      id: 42,
      liveAttributes: ["style": "color:red", "class": "card"]
    )
    XCTAssertTrue(hydrated.attributes.isEmpty)

    _ = hydrated.style {
      width(12)
    }
    XCTAssertEqual(hydrated.liveAttributes["style"], "color:red; width: 12px;")

    _ = hydrated.style {
      height(24)
    }
    XCTAssertEqual(hydrated.liveAttributes["style"], "color:red; width: 12px; height: 24px;")

    // Reading the live `class` attribute keeps `selector("&")` scoped to `.card`
    // rather than promoting it into inline style as a classless rule.
    let sheetCollector = HTMLGlobalStyle.collecting {
      _ = hydrated.style {
        selector("&") {
          opacity(0.8)
        }
      }
    }
    XCTAssertEqual(hydrated.liveAttributes["style"], "color:red; width: 12px; height: 24px;")
    let collectedCSS = sheetCollector.currentStyleSheets().map(\.css).joined(separator: "\n")
    XCTAssertTrue(collectedCSS.contains(".card {\n  opacity: 0.8;\n}"), collectedCSS)
  }

  // MARK: - Global CSS contribution deduplication preserves cascade order

  func testGlobalStylePreservesInterleavedRepeatedRulesAndDeduplicatesContributions() {
    let orderedCSS = """
    .card {
      color: red;
    }

    @media print {
      .card {
        color: blue;
      }
    }

    .card {
      color: red;
    }
    """

    func registerCardRules() {
      HTMLGlobalStyle.shared.append(orderedCSS, styleSheet: "card-view")
    }

    let collector = HTMLGlobalStyle.collecting {
      // Register the same component contribution twice; the trailing red rule
      // after @media print must survive, while the duplicate registration collapses.
      registerCardRules()
      registerCardRules()
    }
    let sheets = collector.currentStyleSheets()
    XCTAssertEqual(sheets.count, 1)
    XCTAssertEqual(sheets[0].owner, "card-view")
    XCTAssertEqual(sheets[0].css, orderedCSS + "\n")

    // End-to-end through `.style` with interleaved nested @media rule.
    let builderCollector = HTMLGlobalStyle.collecting {
      for _ in 0..<3 {
        _ = div().class("card").style {
          selector("&") {
            color(.red)
            media("print") {
              color(.blue)
            }
            color(.red)
          }
        }
      }
    }
    let builderCSS = builderCollector.currentStyleSheets().map(\.css).joined()
    XCTAssertEqual(builderCSS, orderedCSS + "\n")

    // Adjacent identical blocks collapse, while non-adjacent identical blocks survive merges.
    let adjacentCollector = HTMLGlobalStyle.collecting {
      HTMLGlobalStyle.shared.append(".a { color: red; }\n\n.a { color: red; }\n\n.b { color: blue; }")
    }
    XCTAssertEqual(
      adjacentCollector.getAndReset(),
      ".a { color: red; }\n\n.b { color: blue; }\n"
    )

    let left = HTMLGlobalStyle.collecting {
      registerCardRules()
    }
    let right = HTMLGlobalStyle.collecting {
      registerCardRules()
      HTMLGlobalStyle.shared.append(".badge { color: green; }", styleSheet: "card-view")
    }
    left.append(right)
    XCTAssertEqual(
      left.getAndResetStyleSheets().first?.css,
      orderedCSS + "\n\n.badge { color: green; }\n"
    )

    // Distinct registration sites emitting A-B-A preserve source order and the final override.
    let abaCollector = HTMLGlobalStyle.collecting {
      HTMLGlobalStyle.shared.append(".card { color: red; }", styleSheet: "aba-view")
      HTMLGlobalStyle.shared.append(".card { color: blue; }", styleSheet: "aba-view")
      HTMLGlobalStyle.shared.append(".card { color: red; }", styleSheet: "aba-view")
    }
    XCTAssertEqual(
      abaCollector.getAndResetStyleSheets().first?.css,
      ".card { color: red; }\n\n.card { color: blue; }\n\n.card { color: red; }\n"
    )

    // Separate `.style` registration sites preserve A-B-A while repeated rendering deduplicates.
    func renderABAComponent() {
      _ = div().class("card").style { selector("&") { color(.red) } }
      _ = div().class("card").style { selector("&") { color(.blue) } }
      _ = div().class("card").style { selector("&") { color(.red) } }
    }
    let componentLeft = HTMLGlobalStyle.collecting {
      renderABAComponent()
      renderABAComponent()
    }
    let componentRight = HTMLGlobalStyle.collecting {
      renderABAComponent()
    }
    componentLeft.append(componentRight)
    XCTAssertEqual(
      componentLeft.getAndResetStyleSheets().first?.css,
      ".card {\n  color: red;\n}\n\n.card {\n  color: blue;\n}\n\n.card {\n  color: red;\n}\n"
    )

    // Intervening raw `@supports` and `@layer` blocks keep distinct A overrides in source order across merges.
    let supportsBlock = "@supports (color: oklch(0 0 0)) {\n  .card { color: oklch(0.5 0.2 25); }\n}"
    let layerBlock = "@layer overrides {\n  .card { color: green; }\n}"
    let mergeLeft = HTMLGlobalStyle.collecting {
      HTMLGlobalStyle.shared.append(".card { color: red; }", styleSheet: "cascade-view")
      HTMLGlobalStyle.shared.append(supportsBlock, styleSheet: "cascade-view")
    }
    let mergeRight = HTMLGlobalStyle.collecting {
      HTMLGlobalStyle.shared.append(".card { color: red; }", styleSheet: "cascade-view")
      HTMLGlobalStyle.shared.append(layerBlock, styleSheet: "cascade-view")
      HTMLGlobalStyle.shared.append(".card { color: red; }", styleSheet: "cascade-view")
    }
    mergeLeft.append(mergeRight)
    XCTAssertEqual(
      mergeLeft.getAndResetStyleSheets().first?.css,
      ".card { color: red; }\n\n\(supportsBlock)\n\n.card { color: red; }\n\n\(layerBlock)\n\n.card { color: red; }\n"
    )
  }
}
