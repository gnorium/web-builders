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

  func testMutatingNestedRulesPreservesInterleavedDeclarationPositions() throws {
    let rule = selector(".card") {
      color("red")
      media("print") {
        color("blue")
      }
      color("green")
    }
    let appended = selector("&:hover") {
      color("purple")
    }
    rule.nestedRules.append(appended)

    XCTAssertEqual(
      rule.cssText,
      """
      .card {
        color: red;
      }

      @media print {
        .card {
          color: blue;
        }
      }

      .card {
        color: green;
      }

      .card:hover {
        color: purple;
      }
      """
    )

    // In-place replacement keeps the replaced nested rule's cascade slot.
    let replacement = media("screen") {
      color("orange")
    }
    rule.nestedRules[0] = replacement
    XCTAssertEqual(
      rule.cssText,
      """
      .card {
        color: red;
      }

      @media screen {
        .card {
          color: orange;
        }
      }

      .card {
        color: green;
      }

      .card:hover {
        color: purple;
      }
      """
    )

    // Removing the first nested rule keeps the trailing nested rule after `color: green`.
    let removed = try rule.removeNestedRule(at: 0)
    XCTAssertTrue(removed === replacement)
    XCTAssertEqual(
      rule.cssText,
      """
      .card {
        color: red;
        color: green;
      }

      .card:hover {
        color: purple;
      }
      """
    )

    // Position-aware insertion places a rule at an exact cascade slot.
    let inserted = media("print") {
      color("navy")
    }
    try rule.insertNestedRule(inserted, atItemIndex: 1)
    XCTAssertEqual(
      rule.cssText,
      """
      .card {
        color: red;
      }

      @media print {
        .card {
          color: navy;
        }
      }

      .card {
        color: green;
      }

      .card:hover {
        color: purple;
      }
      """
    )

    XCTAssertThrowsError(try rule.insertNestedRule(appended, atItemIndex: -1)) { error in
      XCTAssertEqual(error as? CSSOMIndexError, .indexOutOfBounds(index: -1, count: 4))
    }
    XCTAssertThrowsError(try rule.removeNestedRule(at: 5)) { error in
      XCTAssertEqual(error as? CSSOMIndexError, .indexOutOfBounds(index: 5, count: 2))
    }

    // Declaration-level nestedRules mutation preserves slots as well.
    let decl = CSSOM.CSSStyleDeclaration()
    decl.appendProperty("color", "red")
    let printMedia = media("print") { color("blue") }
    decl.appendNestedRule(printMedia)
    decl.appendProperty("color", "green")
    decl.nestedRules.append(selector("&:focus") { color("teal") })
    XCTAssertEqual(
      CSSOM.CSSStyleRule(".box", style: decl).cssText,
      """
      .box {
        color: red;
      }

      @media print {
        .box {
          color: blue;
        }
      }

      .box {
        color: green;
      }

      .box:focus {
        color: teal;
      }
      """
    )

    let beforeFirst = selector("&.lead") { color("black") }
    try decl.insertNestedRule(beforeFirst, atItemIndex: 0)
    XCTAssertEqual(decl.items.count, 5)
    let removedFromDecl = try decl.removeNestedRule(at: 1)
    XCTAssertTrue(removedFromDecl === printMedia)
    XCTAssertEqual(decl.nestedRules.count, 2)
  }

  func testShorthandGetterReturnsEmptyWhenLonghandOverridePreventsUniformSerialization() {
    let borderDecl = CSSOM.CSSStyleDeclaration()
    borderDecl.appendProperty("border", "1px solid red")
    XCTAssertEqual(borderDecl.getPropertyValue("border"), "1px solid red")

    borderDecl.appendProperty("border-left-color", "blue")
    XCTAssertEqual(borderDecl.getPropertyValue("border"), "")
    XCTAssertEqual(borderDecl.getPropertyPriority("border"), "")
    XCTAssertEqual(borderDecl.getPropertyValue("border-left-color"), "blue")
    XCTAssertEqual(borderDecl.getPropertyValue("border-right-color"), "red")

    // Restoring uniform longhands allows shorthand reconstruction again.
    borderDecl.appendProperty("border-left-color", "red")
    XCTAssertEqual(borderDecl.getPropertyValue("border"), "1px solid red")

    // Overriding a pending-substitution variable shorthand clears the stale shorthand value.
    let varDecl = CSSOM.CSSStyleDeclaration()
    varDecl.appendProperty("margin", "var(--gap)")
    XCTAssertEqual(varDecl.getPropertyValue("margin"), "var(--gap)")
    varDecl.appendProperty("margin-left", "8px")
    XCTAssertEqual(varDecl.getPropertyValue("margin"), "")
    XCTAssertEqual(varDecl.getPropertyValue("margin-left"), "8px")

    // Mixing CSS-wide keywords with concrete longhands cannot serialize as a shorthand.
    let mixedKeyword = CSSOM.CSSStyleDeclaration()
    mixedKeyword.appendProperty("margin", "10px")
    mixedKeyword.appendProperty("margin-left", "inherit")
    XCTAssertEqual(mixedKeyword.getPropertyValue("margin"), "")

    // Border-radius longhand override updates serialized shorthand instead of returning stale input.
    let radiusDecl = CSSOM.CSSStyleDeclaration()
    radiusDecl.appendProperty("border-radius", "4px 8px")
    radiusDecl.appendProperty("border-top-left-radius", "12px")
    XCTAssertEqual(radiusDecl.getPropertyValue("border-radius"), "12px 8px 4px 8px")
  }

  func testFlexExponentShorthandPartialRemovalAndCheckedFailurePreservation() throws {
    let style = CSSOM.CSSStyleDeclaration()
    style.append(flex(1e-7, 1.0, px(20)))
    XCTAssertEqual(style.getPropertyValue("flex-grow"), "1e-7")
    XCTAssertEqual(style.getPropertyValue("flex-shrink"), "1")
    XCTAssertEqual(style.getPropertyValue("flex-basis"), "20px")

    let removedBasis = try style.removePropertyChecked("flex-basis")
    XCTAssertEqual(removedBasis, "20px")
    XCTAssertEqual(style.cssText, "flex-grow: 1e-7; flex-shrink: 1;")
    XCTAssertEqual(style.getPropertyValue("flex-grow"), "1e-7")
    XCTAssertEqual(style.getPropertyValue("flex-shrink"), "1")
    XCTAssertEqual(style.getPropertyValue("flex-basis"), "")

    // Signed positive exponent and fractional exponents also expand cleanly.
    let signedStyle = CSSOM.CSSStyleDeclaration()
    signedStyle.appendProperty("flex", "+1.5E-2 .5e+1 10%")
    XCTAssertEqual(signedStyle.removeProperty("flex-shrink"), ".5e+1")
    XCTAssertEqual(signedStyle.cssText, "flex-grow: +1.5E-2; flex-basis: 10%;")

    // Negative flex factors are invalid and never silently deleted on partial removal.
    let invalidFlex = CSSOM.CSSStyleDeclaration()
    invalidFlex.appendProperty("flex", "-1e-7 1 20px")
    invalidFlex.appendProperty("color", "red")
    XCTAssertThrowsError(try invalidFlex.removePropertyChecked("flex-basis")) { error in
      XCTAssertEqual(
        error as? CSSOMPropertyMutationError,
        .unexpandableShorthand(shorthand: "flex", value: "-1e-7 1 20px", removedProperty: "flex-basis")
      )
    }
    XCTAssertEqual(invalidFlex.cssText, "flex: -1e-7 1 20px; color: red;")

    // Non-throwing removeProperty preserves the original declaration when expansion fails.
    XCTAssertEqual(invalidFlex.removeProperty("flex-basis"), "")
    XCTAssertEqual(invalidFlex.cssText, "flex: -1e-7 1 20px; color: red;")

    // Full shorthand removal still succeeds without needing expansion.
    _ = try invalidFlex.removePropertyChecked("flex")
    XCTAssertEqual(invalidFlex.cssText, "color: red;")
  }
}
