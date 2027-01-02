import DOMBuilder
import HTMLBuilder
import SVGBuilder
import WebTypes
import XCTest

final class IconSpriteAndSerializationTests: XCTestCase {

  private func occurrenceCount(of needle: String, in haystack: String) -> Int {
    guard !needle.isEmpty else { return 0 }
    var count = 0
    var cursor = haystack.startIndex
    while let range = haystack.range(of: needle, range: cursor..<haystack.endIndex) {
      count += 1
      cursor = range.upperBound
    }
    return count
  }

  private func makeDynamicInfoSVG() -> SVG.SVGSVGElement {
    svg {
      circle().cx(512).cy(512).r(465.45)
      path().d(M(512, 698.18), L(512, 512))
      path().d(M(465.69, 325.82), H(558.78))
    }
    .class("info-icon-view")
    .viewBox(0, 0, 1024, 1024)
    .xmlns("http://www.w3.org/2000/svg")
    .fill(.none)
    .stroke(.currentColor)
    .strokeWidth(93.09)
    .strokeLinecap(.butt)
    .strokeLinejoin(.miter)
    .ariaHidden(true)
  }

  // MARK: - Canonical symbol ID parity

  func testSymbolIDMatchesLegacyHashByteForByte() {
    let cases: [(String, String)] = [
      ("", "<path d=\"M 0,0\"></path>"),
      (
        "0 0 1024 1024",
        "<circle cx=\"512\" cy=\"512\" r=\"465.45\"/><path d=\"M 512,698.18 L 512,512\"></path><path d=\"M 465.69,325.82 H 558.78\"></path>"
      ),
      (
        "0 0 1024 1024",
        "<path d=\"M 512,977.45 L 512,325.82\"></path><path d=\"M 186.18,512 H 46.55 A 465.45,465.45 0 0 0 977.45,512 H 837.82\"></path><circle cx=\"512\" cy=\"186.18\" r=\"139.64\"/>"
      ),
      (
        "0 0 1024 210",
        "<circle cx=\"512\" cy=\"104.73\" r=\"58.18\"/><circle cx=\"919.27\" cy=\"104.73\" r=\"58.18\"/><circle cx=\"104.73\" cy=\"104.73\" r=\"58.18\"/>"
      ),
    ]

    for (viewBox, shapes) in cases {
      let direct = DOM.IconSprite.symbolID(viewBox: viewBox, shapes: shapes)
      let expected = "i" + DOM.IconSprite.hash(viewBox + "|" + shapes)
      XCTAssertEqual(direct, expected)
      XCTAssertEqual(direct.count, 17)
      XCTAssertTrue(direct.hasPrefix("i"))
    }
  }

  // MARK: - Pre-registered static sprite fast path & zero hashing

  func testPreRegisteredStaticSpriteMatchesDynamicAndHashesZeroTimesAcross1000Renders() {
    let viewBox = "0 0 1024 1024"
    let shapes =
      "<circle cx=\"512\" cy=\"512\" r=\"465.45\"/>"
      + "<path d=\"M 512,698.18 L 512,512\"></path>"
      + "<path d=\"M 465.69,325.82 H 558.78\"></path>"
    let expectedID = DOM.IconSprite.symbolID(viewBox: viewBox, shapes: shapes)

    let dynamicHTML = makeDynamicInfoSVG().render()

    let staticWithChildren = makeDynamicInfoSVG()
      .spriteSymbol(id: expectedID, viewBox: viewBox, shapes: shapes)
      .render()
    XCTAssertEqual(staticWithChildren, dynamicHTML)

    let staticEmptyChildren = svg()
      .class("info-icon-view")
      .viewBox(0, 0, 1024, 1024)
      .xmlns("http://www.w3.org/2000/svg")
      .fill(.none)
      .stroke(.currentColor)
      .strokeWidth(93.09)
      .strokeLinecap(.butt)
      .strokeLinejoin(.miter)
      .ariaHidden(true)
      .spriteSymbol(id: expectedID, viewBox: viewBox, shapes: shapes)
      .render()
    XCTAssertEqual(staticEmptyChildren, dynamicHTML)

    var staticHashCount = -1
    let repeatedStaticHTML = DOM.IconSprite.renderingStandalone {
      let container = div {
        for _ in 0..<1000 {
          svg()
            .class("info-icon-view")
            .viewBox(0, 0, 1024, 1024)
            .xmlns("http://www.w3.org/2000/svg")
            .ariaHidden(true)
            .spriteSymbol(id: expectedID, viewBox: viewBox, shapes: shapes)
        }
      }
      let body = container.render()
      staticHashCount = DOM.IconSprite.current?.hashComputationCount ?? -1
      return body
    }

    XCTAssertEqual(staticHashCount, 0, "Pre-registered static symbols must compute 0 dynamic FNV-1a hashes")
    XCTAssertEqual(occurrenceCount(of: "<symbol id=\"\(expectedID)\"", in: repeatedStaticHTML), 1)
    XCTAssertEqual(occurrenceCount(of: "<use href=\"#\(expectedID)\"></use>", in: repeatedStaticHTML), 1000)

    var dynamicHashCount = -1
    _ = DOM.IconSprite.renderingStandalone {
      let container = div {
        for _ in 0..<10 {
          makeDynamicInfoSVG()
        }
      }
      let body = container.render()
      dynamicHashCount = DOM.IconSprite.current?.hashComputationCount ?? -1
      return body
    }
    XCTAssertEqual(dynamicHashCount, 10, "Unregistered spritable icons still increment dynamic hash count")
  }

  // MARK: - Opt-out (`data-sprite="false"`) & outside-sprite rendering

  func testDataSpriteFalseOptsOutForDynamicAndPreRegisteredIcons() {
    let viewBox = "0 0 1024 1024"
    let shapes = "<circle cx=\"512\" cy=\"512\" r=\"465.45\"/>"
    let symbolID = DOM.IconSprite.symbolID(viewBox: viewBox, shapes: shapes)

    let dynamicOptOut = makeDynamicInfoSVG().data("sprite", "false").render()
    XCTAssertFalse(dynamicOptOut.contains("class=\"icon-sprite\""))
    XCTAssertFalse(dynamicOptOut.contains("<use"))
    XCTAssertTrue(dynamicOptOut.contains("<circle cx=\"512\" cy=\"512\" r=\"465.45\"/>"))

    let staticWithChildrenOptOut = svg {
      circle().cx(512).cy(512).r(465.45)
    }
    .class("info-icon-view")
    .viewBox(0, 0, 1024, 1024)
    .data("sprite", "false")
    .spriteSymbol(id: symbolID, viewBox: viewBox, shapes: shapes)
    .render()
    XCTAssertFalse(staticWithChildrenOptOut.contains("class=\"icon-sprite\""))
    XCTAssertFalse(staticWithChildrenOptOut.contains("<use"))
    XCTAssertTrue(staticWithChildrenOptOut.contains(shapes))

    let staticEmptyChildrenOptOut = svg()
      .class("info-icon-view")
      .viewBox(0, 0, 1024, 1024)
      .data("sprite", "false")
      .spriteSymbol(id: symbolID, viewBox: viewBox, shapes: shapes)
      .render()
    XCTAssertFalse(staticEmptyChildrenOptOut.contains("class=\"icon-sprite\""))
    XCTAssertFalse(staticEmptyChildrenOptOut.contains("<use"))
    XCTAssertTrue(staticEmptyChildrenOptOut.contains(shapes))

    // Direct `write(to:indent:)` outside any `IconSprite` context still emits inline shapes.
    var directOut = ""
    svg()
      .class("info-icon-view")
      .viewBox(0, 0, 1024, 1024)
      .spriteSymbol(id: symbolID, viewBox: viewBox, shapes: shapes)
      .write(to: &directOut, indent: 0)
    XCTAssertFalse(directOut.contains("<use"))
    XCTAssertTrue(directOut.contains(shapes))
  }

  // MARK: - Symbol ID escaping in both `<symbol>` and `<use>`

  func testPreRegisteredSymbolIDEscapesAttributesInBothSymbolAndUse() {
    let adversarialID = "x\" onclick=\"alert(1)&<>"
    let rendered = svg()
      .class("custom-icon-view")
      .viewBox(0, 0, 10, 10)
      .spriteSymbol(id: adversarialID, viewBox: "0 0 10 10", shapes: "<path d=\"M 0,0\"></path>")
      .render()

    let escaped = "x&quot; onclick=&quot;alert(1)&amp;&lt;&gt;"
    XCTAssertTrue(rendered.contains("<symbol id=\"\(escaped)\" viewBox=\"0 0 10 10\">"))
    XCTAssertTrue(rendered.contains("<use href=\"#\(escaped)\"></use>"))
    XCTAssertFalse(rendered.contains("onclick=\"alert(1)"))
  }

  // MARK: - Full-document hoisting (compact + pretty) & pre-reserved UTF-8 render

  func testFullDocumentHoistsSpriteBeforeUsesAndPreReservedRenderMatchesUTF8() throws {
    let viewBox = "0 0 1024 210"
    let shapes = "<circle cx=\"512\" cy=\"104.73\" r=\"58.18\"/>"
    let id = DOM.IconSprite.symbolID(viewBox: viewBox, shapes: shapes)

    let doc = html {
      head {}
      body {
        div {
          span { "लंगर — café" }
          for _ in 0..<50 {
            svg()
              .class("ellipsis-icon-view")
              .viewBox(0, 0, 1024, 210)
              .spriteSymbol(id: id, viewBox: viewBox, shapes: shapes)
          }
        }
      }
    }

    let compact = doc.render()
    let bodyOpen = try XCTUnwrap(compact.range(of: "<body>"))
    let spriteAt = try XCTUnwrap(compact.range(of: "class=\"icon-sprite\""))
    let firstUse = try XCTUnwrap(compact.range(of: "<use href=\"#\(id)\"></use>"))
    XCTAssertTrue(bodyOpen.upperBound < spriteAt.lowerBound)
    XCTAssertTrue(spriteAt.upperBound < firstUse.lowerBound)
    XCTAssertEqual(occurrenceCount(of: "<symbol id=\"\(id)\"", in: compact), 1)
    XCTAssertEqual(occurrenceCount(of: "<use href=\"#\(id)\"></use>", in: compact), 50)

    XCTAssertEqual(doc.render(initialCapacity: 8192), compact)
    XCTAssertEqual(doc.renderUTF8(initialCapacity: 8192), Array(compact.utf8))

    let previousPretty = DOM.prettyHTML
    DOM.prettyHTML = true
    defer { DOM.prettyHTML = previousPretty }
    let pretty = doc.render()
    let prettyBodyOpen = try XCTUnwrap(pretty.range(of: "<body>"))
    let prettySpriteAt = try XCTUnwrap(pretty.range(of: "class=\"icon-sprite\""))
    let prettyFirstUse = try XCTUnwrap(pretty.range(of: "<use href=\"#\(id)\"></use>"))
    XCTAssertTrue(prettyBodyOpen.upperBound < prettySpriteAt.lowerBound)
    XCTAssertTrue(prettySpriteAt.upperBound < prettyFirstUse.lowerBound)
    XCTAssertEqual(occurrenceCount(of: "<symbol id=\"\(id)\"", in: pretty), 1)
    XCTAssertEqual(occurrenceCount(of: "<use href=\"#\(id)\"></use>", in: pretty), 50)
  }

  // MARK: - Iterative Deep Tree & Deep SVG Group Serialization

  func testDeeplyNestedCompactHTMLAndSpritableSVGGroupsRenderWithoutStackExhaustion() {
    let htmlDepth = 50_000
    var current: DOM.Element = span("leaf")
    for _ in 0..<htmlDepth {
      current = DOM.Element(ns: .html, tag: "div", children: [current])
    }
    let renderedHTML = current.render()
    XCTAssertTrue(renderedHTML.hasPrefix("<div><div>"))
    XCTAssertTrue(renderedHTML.hasSuffix("</div></div>"))
    XCTAssertEqual(occurrenceCount(of: "<div>", in: renderedHTML), htmlDepth)
    XCTAssertEqual(occurrenceCount(of: "</div>", in: renderedHTML), htmlDepth)
    XCTAssertTrue(renderedHTML.contains("<span>leaf</span>"))

    let svgDepth = 20_000
    var groupNode: DOM.Element = path().d("M 0,0 L 10,10")
    for _ in 0..<svgDepth {
      groupNode = DOM.Element(ns: .svg, tag: "g", children: [groupNode])
    }
    let deepIcon = DOM.Element(
      ns: .svg,
      tag: "svg",
      attributes: [("class", "deep-icon-view"), ("viewBox", "0 0 10 10")],
      children: [groupNode]
    )
    let renderedSVG = deepIcon.render()
    XCTAssertTrue(renderedSVG.contains("class=\"icon-sprite\""))
    XCTAssertTrue(renderedSVG.contains("<use href=\"#i"))
    XCTAssertEqual(occurrenceCount(of: "<g>", in: renderedSVG), svgDepth)
    XCTAssertEqual(occurrenceCount(of: "</g>", in: renderedSVG), svgDepth)
    XCTAssertTrue(renderedSVG.contains("<path d=\"M 0,0 L 10,10\"></path>"))
  }
}
