import CSSBuilder
import CSSOMBuilder
import Foundation
import WebTypes
import XCTest

/// Verifies public CSS property builders (`textBox`, `textBoxTrim`,
/// `textBoxEdge`, `containIntrinsicSize`, `containIntrinsicBlockSize`)
/// serialize exact CSS values and obey the Embedded Swift / WASI safety
/// contract with zero unguarded `String.+` / `String.==` operations.
final class EmbeddedCSSBuildersTests: XCTestCase {

  func testTextBoxBuildersEmitExpectedProperties() {
    let trim = textBoxTrim(.trimBoth)
    XCTAssertEqual(trim.property, "text-box-trim")
    XCTAssertEqual(trim.value, "trim-both")

    let edgeAuto = textBoxEdge(.auto)
    XCTAssertEqual(edgeAuto.property, "text-box-edge")
    XCTAssertEqual(edgeAuto.value, "auto")

    let edgeMetrics = textBoxEdge(.edges(.cap, .alphabetic))
    XCTAssertEqual(edgeMetrics.property, "text-box-edge")
    XCTAssertEqual(edgeMetrics.value, "cap alphabetic")

    let shorthand = textBox(.trimBoth, .edges(.cap, .alphabetic))
    XCTAssertEqual(shorthand.property, "text-box")
    XCTAssertEqual(shorthand.value, "trim-both cap alphabetic")

    let shorthandAuto = textBox(.trimStart, .auto)
    XCTAssertEqual(shorthandAuto.property, "text-box")
    XCTAssertEqual(shorthandAuto.value, "trim-start auto")

    let shorthandIdeographic = textBox(.trimEnd, .edges(.ideographicInk, .ideographic))
    XCTAssertEqual(shorthandIdeographic.property, "text-box")
    XCTAssertEqual(shorthandIdeographic.value, "trim-end ideographic-ink ideographic")

    let rendered = CSSBuilder.render {
      selector(".label") {
        textBox(.trimBoth, .edges(.cap, .alphabetic))
      }
    }
    XCTAssertTrue(rendered.contains("text-box: trim-both cap alphabetic;"), rendered)
  }

  func testContainIntrinsicSizeBuildersEmitExpectedProperties() {
    let sizePx = containIntrinsicSize(auto: px(120))
    XCTAssertEqual(sizePx.property, "contain-intrinsic-size")
    XCTAssertEqual(sizePx.value, "auto 120px")

    let blockRem = containIntrinsicBlockSize(auto: rem(4))
    XCTAssertEqual(blockRem.property, "contain-intrinsic-block-size")
    XCTAssertEqual(blockRem.value, "auto 4rem")

    let sizeEm = containIntrinsicSize(auto: em(1.5))
    XCTAssertEqual(sizeEm.property, "contain-intrinsic-size")
    XCTAssertEqual(sizeEm.value, "auto 1.5em")

    let blockZero = containIntrinsicBlockSize(auto: px(0))
    XCTAssertEqual(blockZero.property, "contain-intrinsic-block-size")
    XCTAssertEqual(blockZero.value, "auto 0px")

    let rendered = CSSBuilder.render {
      selector(".skipped") {
        containIntrinsicSize(auto: px(120))
        containIntrinsicBlockSize(auto: rem(4))
      }
    }
    XCTAssertTrue(rendered.contains("contain-intrinsic-size: auto 120px;"), rendered)
    XCTAssertTrue(rendered.contains("contain-intrinsic-block-size: auto 4rem;"), rendered)
  }

  func testCSSPropertySourceContainsNoEmbeddedUnsafeStringOps() throws {
    let sourceURL = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .appendingPathComponent("Sources/CSSBuilder/CSS+Property.swift")
    let source = try String(contentsOf: sourceURL, encoding: .utf8)

    XCTAssertTrue(
      source.contains("import EmbeddedSwiftUtilities"),
      "CSS+Property.swift must import EmbeddedSwiftUtilities"
    )
    XCTAssertTrue(
      source.contains(#"CSS.Property("text-box", stringJoin([trim.value, edge.value], separator: " "))"#),
      "textBox(_:_:) must compose its shorthand value with stringJoin"
    )
    XCTAssertTrue(
      source.contains(#"CSS.Property("contain-intrinsic-size", stringJoin(["auto ", length.value], separator: ""))"#),
      "containIntrinsicSize(auto:) must compose its value with stringJoin"
    )
    XCTAssertTrue(
      source.contains(#"CSS.Property("contain-intrinsic-block-size", stringJoin(["auto ", length.value], separator: ""))"#),
      "containIntrinsicBlockSize(auto:) must compose its value with stringJoin"
    )
    XCTAssertFalse(
      source.contains("func borderRadius(_ value: CSS.Keyword.None)"),
      "border-radius does not accept the `none` keyword"
    )
    XCTAssertFalse(
      source.contains("func minWidth(_ value: CSS.Keyword.None)"),
      "min-width does not accept the `none` keyword"
    )
    XCTAssertFalse(
      source.contains("func minHeight(_ value: CSS.Keyword.None)"),
      "min-height does not accept the `none` keyword"
    )

    let forbidden = [
      " + ",
      " += ",
      " == ",
      " != ",
      ".joined(",
      ".isEmpty",
      ".contains(",
      ".hasPrefix(",
      ".hasSuffix(",
      ".lowercased(",
      ".uppercased(",
    ]

    var serverDepth = 0
    for (index, rawLine) in source.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
      let line = String(rawLine)
      let trimmed = line.trimmingCharacters(in: .whitespaces)
      if trimmed.hasPrefix("#if SERVER") {
        serverDepth += 1
        continue
      }
      if trimmed.hasPrefix("#endif"), serverDepth > 0 {
        serverDepth -= 1
        continue
      }
      guard serverDepth == 0 else { continue }
      let code = line.components(separatedBy: "//").first ?? ""
      for pattern in forbidden {
        if pattern == " == ", code.contains("func == (") { continue }
        XCTAssertFalse(
          code.contains(pattern),
          "CSS+Property.swift line \(index + 1) contains WASI-unsafe pattern `\(pattern)`: \(code)"
        )
      }
    }
  }
}
