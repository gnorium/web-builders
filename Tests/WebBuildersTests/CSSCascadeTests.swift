import CSSBuilder
import CSSOMBuilder
import HTMLBuilder
import WebTypes
import XCTest

final class CSSCascadeTests: XCTestCase {
  func testClasslessSelfSelectorsIgnoreCommentsAndRespectInlineOrder() {
    let root = selector(" /* before */ & /* after */ ") {
      color("red")
      selector("&/**/") { color("blue").important() }
      color("green")
    }
    let last = selector("") { color("black") }
    let result = processStyleBlock(cssItems: [root, last], prefix: true, className: "", existingStyle: nil)
    XCTAssertEqual(result.inlineStyle, "color: red; color: blue !important; color: green; color: black;")
    XCTAssertFalse(result.didAppendGlobalStyles)
  }

  func testRewrittenAndLiteralAmpersandsPreserveNestedRuleSlots() {
    let root = selector("& .card") {
      color("red")
      selector("&:hover") { color("blue") }
      color("green")
    }
    let literal = selector("[data-id='&'] /* & */") {
      color("orange")
      selector("&:focus") { color("purple") }
      color("cyan")
    }
    let original = root.cssText
    let collector = HTMLGlobalStyle.collecting {
      let result = processStyleBlock(cssItems: [root, literal], prefix: true, className: "", existingStyle: nil)
      XCTAssertEqual(result.inlineStyle, "")
      XCTAssertTrue(result.didAppendGlobalStyles)
    }
    XCTAssertEqual(collector.getAndReset(), """
      .card {
        color: red;
      }

      .card:hover {
        color: blue;
      }

      .card {
        color: green;
      }

      [data-id='&'] /* & */ {
        color: orange;
      }

      [data-id='&'] /* & */:focus {
        color: purple;
      }

      [data-id='&'] /* & */ {
        color: cyan;
      }

      """)
    XCTAssertEqual(root.cssText, original)
  }

  func testRemoveShorthandClearsDirectLonghandsAndSubShorthands() {
    let style = CSSOM.CSSStyleDeclaration()
    style.appendProperty("border", "1px solid red")
    style.appendProperty("border-width", "2px", "important")
    style.appendProperty("border-bottom", "3px dotted blue")
    style.appendProperty("border-top-color", "green")
    style.appendProperty("border-radius", "6px")
    style.appendProperty("padding-left", "1px", "important")
    style.appendProperty("padding-right", "2px")
    _ = style.removeProperty("BORDER")
    XCTAssertEqual(style.cssText, "border-radius: 6px; padding-left: 1px !important; padding-right: 2px;")
    XCTAssertEqual(style.getPropertyValue("border-bottom-width"), "")
    style.setProperty("padding", "")
    XCTAssertEqual(style.cssText, "border-radius: 6px;")
    XCTAssertEqual(style.items.count, 1)
  }

  func testRemovalIntersectsOverlappingBorderShorthands() {
    let style = CSSOM.CSSStyleDeclaration()
    style.appendProperty("border", "1px solid red")
    style.appendProperty("border-top", "2px dotted blue", "important")
    style.appendProperty("border-color", "black")
    style.setProperty("border-color", "")
    XCTAssertEqual(style.getPropertyValue("border-top-color"), "")
    XCTAssertEqual(style.getPropertyValue("border-bottom-color"), "")
    XCTAssertEqual(style.getPropertyValue("border-top-width"), "2px")
    XCTAssertEqual(style.getPropertyPriority("border-top-style"), "important")
    XCTAssertEqual(style.getPropertyValue("border-left-style"), "solid")
    XCTAssertEqual(style.length, 10)
    _ = style.removeProperty("border-top")
    XCTAssertEqual(style.length, 6)
    XCTAssertEqual(style.getPropertyValue("border-top-width"), "")
  }

  func testLonghandRemovalPreservesSiblingsDuplicatesPriorityAndSlots() {
    let style = CSSOM.CSSStyleDeclaration()
    style.appendProperty("color", "blue")
    style.appendProperty("margin", "1px 2px 3px 4px", "important")
    style.appendNestedRule(selector("&:hover") { color("green") })
    style.appendProperty("margin-left", "8px")
    style.appendProperty("margin", "0")
    let rule = CSSOM.CSSStyleRule(".box", style: style)
    XCTAssertEqual(rule.style.removeProperty("Margin-Left"), "4px")
    XCTAssertEqual(rule.style.getPropertyValue("margin"), "")
    XCTAssertEqual(rule.style.getPropertyValue("margin-left"), "")
    XCTAssertEqual(rule.style.getPropertyPriority("margin-right"), "important")
    XCTAssertEqual(rule.cssText, """
      .box {
        color: blue;
        margin-top: 1px !important;
        margin-right: 2px !important;
        margin-bottom: 3px !important;
      }

      .box:hover {
        color: green;
      }

      .box {
        margin-top: 0;
        margin-right: 0;
        margin-bottom: 0;
      }
      """)
    style.setProperty("margin-left", "")
    XCTAssertEqual(CSSOM.CSSStyleRule(".box", style: style).cssText, rule.cssText)
    XCTAssertEqual(rule.deepCopy().cssText, rule.cssText)
  }

  func testEmptySetExpandsTwoValueAndVariableShorthands() {
    let style = CSSOM.CSSStyleDeclaration()
    style.appendProperty("gap", "var(--row) 10px", "important")
    style.appendProperty("overflow", "auto hidden")
    style.appendProperty("--Gap", "1")
    style.setProperty("column-gap", "")
    style.setProperty("overflow-x", "")
    XCTAssertEqual(style.cssText, "row-gap: var(--row) !important; overflow-y: hidden; --Gap: 1;")
    XCTAssertEqual(style.getPropertyValue("row-gap"), "var(--row)")
    XCTAssertEqual(style.getPropertyValue("overflow-x"), "")
  }
}
