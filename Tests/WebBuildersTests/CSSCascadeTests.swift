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
    XCTAssertEqual(style.getPropertyValue("border-image-source"), "none")
    XCTAssertEqual(style.length, 15)
    _ = style.removeProperty("border-top")
    XCTAssertEqual(style.length, 11)
    XCTAssertEqual(style.getPropertyValue("border-top-width"), "")
    XCTAssertEqual(style.getPropertyValue("border-image-source"), "none")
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
    XCTAssertEqual(radiusDecl.getPropertyValue("border-radius"), "12px 8px 4px")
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

  func testClasslessSelfSelectorsRejectDescendantAmpersands() {
    XCTAssertFalse(CSSOM.isBareSelfSelector("& &"))
    XCTAssertFalse(CSSOM.isBareSelfSelector("& /* note */ &"))
    XCTAssertFalse(CSSOM.isBareSelfSelector("&/* note */ &"))
    XCTAssertFalse(CSSOM.isBareSelfSelector("& /* note */&"))
    XCTAssertTrue(CSSOM.isBareSelfSelector(" /* note */ & "))
    XCTAssertTrue(CSSOM.isBareSelfSelector("&&"))
    XCTAssertTrue(CSSOM.isBareSelfSelector("&/**/&"))

    let descendantSelf = selector("& &") { color("blue") }
    let commentedDescendantSelf = selector("& /* note */ &") { color("purple") }
    let commentedSelf = selector(" /* note */ & ") { color("red") }
    let adjacentSelf = selector("&&") { color("green") }

    var classlessResult: (inlineStyle: String, didAppendGlobalStyles: Bool) = ("", false)
    let classlessCollector = HTMLGlobalStyle.collecting {
      classlessResult = processStyleBlock(
        cssItems: [descendantSelf, commentedDescendantSelf, commentedSelf, adjacentSelf],
        prefix: true,
        className: "",
        existingStyle: nil
      )
    }
    XCTAssertEqual(classlessResult.inlineStyle, "color: red; color: green;")
    XCTAssertFalse(classlessResult.didAppendGlobalStyles)
    XCTAssertEqual(classlessCollector.getAndReset(), "")

    let scopedCollector = HTMLGlobalStyle.collecting {
      let scopedResult = processStyleBlock(
        cssItems: [descendantSelf],
        prefix: true,
        className: "card",
        existingStyle: nil
      )
      XCTAssertEqual(scopedResult.inlineStyle, "")
      XCTAssertTrue(scopedResult.didAppendGlobalStyles)
    }
    XCTAssertEqual(scopedCollector.getAndReset(), ".card .card {\n  color: blue;\n}\n")
  }

  func testNestedRuleSlotReconciliationHandlesThresholdAndLargeDisjointArrays() {
    // Exercise both sides of the 65,536-cell DP threshold on CSSStyleRule and CSSStyleDeclaration.
    let anchor = selector("&.anchor") { color("navy") }
    let oldFiller = selector("&.old") { color("red") }
    let newFiller = selector("&.new") { color("blue") }

    for (oldMid, newMid) in [(256, 256), (256, 257), (257, 256)] {
      let oldAnchorIndex = oldMid / 2
      let decl = CSSOM.CSSStyleDeclaration()
      decl.appendProperty("color", "black")
      for idx in 0..<oldMid {
        decl.appendNestedRule(idx == oldAnchorIndex ? anchor : oldFiller)
      }
      decl.appendProperty("color", "green")

      let rule = CSSOM.CSSStyleRule(".box", style: decl)
      let ruleAnchor = rule.nestedRules[oldAnchorIndex]
      let newAnchorIndex = newMid / 2
      var ruleReplacement = Array(repeating: newFiller as CSSOM.CSSRule, count: newMid)
      ruleReplacement[newAnchorIndex] = ruleAnchor
      rule.nestedRules = ruleReplacement
      XCTAssertEqual(rule.nestedRules.count, newMid)
      XCTAssertTrue(rule.nestedRules[newAnchorIndex] === ruleAnchor)
      let ruleAnchorItemIndex = rule.orderedItems.firstIndex {
        if case .nestedRule(let r) = $0 { return r === ruleAnchor }
        return false
      }
      let ruleTrailingDeclIndex = rule.orderedItems.lastIndex {
        if case .declaration(let prop, let val, _) = $0 {
          return prop == "color" && val == "green"
        }
        return false
      }
      XCTAssertNotNil(ruleAnchorItemIndex)
      XCTAssertNotNil(ruleTrailingDeclIndex)
      if let anchorPos = ruleAnchorItemIndex, let trailingPos = ruleTrailingDeclIndex {
        XCTAssertLessThan(anchorPos, trailingPos)
      }
      if newMid <= oldMid {
        XCTAssertEqual(ruleTrailingDeclIndex, rule.orderedItems.count - 1)
      } else {
        // Extra new rules beyond the old slot count land after the trailing declaration.
        XCTAssertEqual(ruleTrailingDeclIndex, rule.orderedItems.count - 1 - (newMid - oldMid))
      }

      var declReplacement = Array(repeating: newFiller as CSSOM.CSSRule, count: newMid)
      declReplacement[newAnchorIndex] = anchor
      decl.nestedRules = declReplacement
      XCTAssertEqual(decl.nestedRules.count, newMid)
      XCTAssertTrue(decl.nestedRules[newAnchorIndex] === anchor)
      let declAnchorItemIndex = decl.items.firstIndex {
        if case .nestedRule(let r) = $0 { return r === anchor }
        return false
      }
      let declTrailingDeclIndex = decl.items.lastIndex {
        if case .declaration(let prop, let val, _) = $0 {
          return prop == "color" && val == "green"
        }
        return false
      }
      XCTAssertNotNil(declAnchorItemIndex)
      XCTAssertNotNil(declTrailingDeclIndex)
      if let anchorPos = declAnchorItemIndex, let trailingPos = declTrailingDeclIndex {
        XCTAssertLessThan(anchorPos, trailingPos)
      }
      if newMid <= oldMid {
        XCTAssertEqual(declTrailingDeclIndex, decl.items.count - 1)
      } else {
        XCTAssertEqual(declTrailingDeclIndex, decl.items.count - 1 - (newMid - oldMid))
      }
    }

    // Disjoint 46,341-element replacement exceeds Int32.max if multiplied naively (46,341^2 = 2,147,488,281).
    let hugeCount = 46_341
    let repeatedOld: [CSSOM.CSSRule] = Array(repeating: oldFiller, count: hugeCount)
    let repeatedNew: [CSSOM.CSSRule] = Array(repeating: newFiller, count: hugeCount)

    let hugeDecl = CSSOM.CSSStyleDeclaration()
    hugeDecl.appendProperty("color", "black")
    for r in repeatedOld {
      hugeDecl.appendNestedRule(r)
    }
    hugeDecl.appendProperty("color", "green")

    let hugeRule = CSSOM.CSSStyleRule(".huge", style: hugeDecl)
    hugeRule.nestedRules = repeatedNew
    XCTAssertEqual(hugeRule.nestedRules.count, hugeCount)
    XCTAssertTrue(hugeRule.nestedRules.first === newFiller)
    XCTAssertTrue(hugeRule.nestedRules.last === newFiller)
    if case .declaration(let prop, let val, _) = hugeRule.orderedItems.last {
      XCTAssertEqual(prop, "color")
      XCTAssertEqual(val, "green")
    } else {
      XCTFail("Expected in-place large replacement to preserve trailing declaration slot")
    }

    hugeDecl.nestedRules = repeatedNew
    XCTAssertEqual(hugeDecl.nestedRules.count, hugeCount)
    XCTAssertTrue(hugeDecl.nestedRules.first === newFiller)
    XCTAssertTrue(hugeDecl.nestedRules.last === newFiller)
    if case .declaration(let prop, let val, _) = hugeDecl.items.last {
      XCTAssertEqual(prop, "color")
      XCTAssertEqual(val, "green")
    } else {
      XCTFail("Expected declaration large replacement to preserve trailing declaration slot")
    }
  }

  func testPartialShorthandRemovalRejectsAmbiguousVariableShorthandsAtomically() throws {
    let cases: [(shorthand: String, value: String, removed: String)] = [
      ("margin", "var(--m)", "margin-left"),
      ("margin", "var(--v) 10px", "margin-left"),
      ("margin", "1px var(--mid) 3px", "margin-bottom"),
      ("padding", "var(--p)", "padding-top"),
      ("border-radius", "var(--r)", "border-top-left-radius"),
      ("border-radius", "var(--a) 8px", "border-top-left-radius"),
      ("border-radius", "var(--h) / 8px", "border-top-left-radius"),
      ("gap", "var(--g)", "column-gap"),
      ("gap", "var(--r) var(--c)", "column-gap"),
      ("border", "var(--b)", "border-left-color"),
      ("border", "1px var(--rest)", "border-left-color"),
      ("flex", "var(--f)", "flex-basis"),
      ("flex", "1 var(--rest)", "flex-basis"),
    ]

    for testCase in cases {
      let decl = CSSOM.CSSStyleDeclaration()
      decl.appendProperty("color", "red")
      decl.appendProperty(testCase.shorthand, testCase.value)
      decl.appendNestedRule(selector("&:hover") { color("blue") })
      decl.appendProperty("opacity", "0.5")
      let rule = CSSOM.CSSStyleRule(".box", style: decl)
      let originalCSS = rule.cssText
      let originalDeclText = decl.cssText

      XCTAssertThrowsError(try decl.removePropertyChecked(testCase.removed)) { error in
        XCTAssertEqual(
          error as? CSSOMPropertyMutationError,
          .unexpandableShorthand(
            shorthand: testCase.shorthand,
            value: testCase.value,
            removedProperty: testCase.removed
          )
        )
      }
      XCTAssertEqual(decl.cssText, originalDeclText)
      XCTAssertEqual(CSSOM.CSSStyleRule(".box", style: decl).cssText, originalCSS)

      XCTAssertEqual(decl.removeProperty(testCase.removed), "")
      XCTAssertEqual(decl.cssText, originalDeclText)

      // Full shorthand removal succeeds without expanding.
      _ = try decl.removePropertyChecked(testCase.shorthand)
      XCTAssertEqual(decl.cssText, "color: red; opacity: 0.5;")
      XCTAssertEqual(decl.nestedRules.count, 1)
    }

    // Independently resolvable full-arity single-variable and calc(var()) shorthands still expand.
    let fourSide = CSSOM.CSSStyleDeclaration()
    fourSide.appendProperty("margin", "var(--t) 2px 3px 4px")
    XCTAssertEqual(try fourSide.removePropertyChecked("margin-left"), "")
    XCTAssertEqual(fourSide.cssText, "margin-top: var(--t); margin-right: 2px; margin-bottom: 3px;")

    let lineVar = CSSOM.CSSStyleDeclaration()
    lineVar.appendProperty("border-top", "1px solid var(--accent)")
    _ = try lineVar.removePropertyChecked("border-top-width")
    XCTAssertEqual(lineVar.cssText, "border-top-style: solid; border-top-color: var(--accent);")

    let calcVar = CSSOM.CSSStyleDeclaration()
    calcVar.appendProperty("margin", "calc(var(--step) * 2)")
    _ = try calcVar.removePropertyChecked("margin-left")
    XCTAssertEqual(
      calcVar.cssText,
      "margin-top: calc(var(--step) * 2); margin-right: calc(var(--step) * 2); margin-bottom: calc(var(--step) * 2);"
    )
  }

  func testPendingShorthandTracksOriginatingDeclarationProvenance() {
    let mixedBorder = CSSOM.CSSStyleDeclaration()
    mixedBorder.appendProperty("border", "var(--base)")
    mixedBorder.appendProperty("border-color", "var(--accent)")
    XCTAssertEqual(mixedBorder.getPropertyValue("border"), "")
    XCTAssertEqual(mixedBorder.getPropertyValue("border-color"), "var(--accent)")
    XCTAssertEqual(mixedBorder.getPropertyValue("border-top"), "")

    let mixedSide = CSSOM.CSSStyleDeclaration()
    mixedSide.appendProperty("border", "var(--base)")
    mixedSide.appendProperty("border-top", "var(--top)")
    XCTAssertEqual(mixedSide.getPropertyValue("border"), "")
    XCTAssertEqual(mixedSide.getPropertyValue("border-top"), "var(--top)")
    XCTAssertEqual(mixedSide.getPropertyValue("border-bottom"), "")

    mixedSide.appendProperty("border-color", "var(--accent)")
    XCTAssertEqual(mixedSide.getPropertyValue("border"), "")
    XCTAssertEqual(mixedSide.getPropertyValue("border-top"), "")
    XCTAssertEqual(mixedSide.getPropertyValue("border-color"), "var(--accent)")

    // Priority rules preserve provenance across normal and !important pending shorthands.
    let importantColorFirst = CSSOM.CSSStyleDeclaration()
    importantColorFirst.appendProperty("border-color", "var(--accent)", "important")
    importantColorFirst.appendProperty("border", "var(--base)")
    XCTAssertEqual(importantColorFirst.getPropertyValue("border"), "")
    XCTAssertEqual(importantColorFirst.getPropertyPriority("border"), "")
    XCTAssertEqual(importantColorFirst.getPropertyValue("border-color"), "var(--accent)")
    XCTAssertEqual(importantColorFirst.getPropertyPriority("border-color"), "important")

    let importantBorderOverrides = CSSOM.CSSStyleDeclaration()
    importantBorderOverrides.appendProperty("border-color", "var(--accent)", "important")
    importantBorderOverrides.appendProperty("border", "var(--base)", "important")
    XCTAssertEqual(importantBorderOverrides.getPropertyValue("border"), "var(--base)")
    XCTAssertEqual(importantBorderOverrides.getPropertyPriority("border"), "important")
    XCTAssertEqual(importantBorderOverrides.getPropertyValue("border-color"), "")
    XCTAssertEqual(importantBorderOverrides.getPropertyPriority("border-color"), "")
  }

  func testBorderShorthandResetsBorderImageLonghandsAcrossExpansionAndReconstruction() {
    let decl = CSSOM.CSSStyleDeclaration()
    decl.appendProperty("border-image-source", "url(frame.png)")
    decl.appendProperty("border", "1px solid red")
    XCTAssertEqual(decl.getPropertyValue("border-image-source"), "none")
    XCTAssertEqual(decl.getPropertyValue("border-image-slice"), "100%")
    XCTAssertEqual(decl.getPropertyValue("border-image-width"), "1")
    XCTAssertEqual(decl.getPropertyValue("border-image-outset"), "0")
    XCTAssertEqual(decl.getPropertyValue("border-image-repeat"), "stretch")
    XCTAssertEqual(decl.getPropertyValue("border"), "1px solid red")

    // Partial removal expands border while preserving its reset-only border-image declarations.
    XCTAssertEqual(decl.removeProperty("border-left-color"), "red")
    XCTAssertEqual(decl.getPropertyValue("border-image-source"), "none")
    XCTAssertEqual(decl.getPropertyValue("border"), "")

    // Overriding border-image-source prevents border shorthand reconstruction until reset to initial.
    let overrideDecl = CSSOM.CSSStyleDeclaration()
    overrideDecl.appendProperty("border", "1px solid red")
    overrideDecl.appendProperty("border-image-source", "url(frame.png)")
    XCTAssertEqual(overrideDecl.getPropertyValue("border"), "")
    overrideDecl.appendProperty("border-image-source", "none")
    XCTAssertEqual(overrideDecl.getPropertyValue("border"), "1px solid red")

    // An !important border-image-source resists normal border but yields to !important border.
    let normalBorder = CSSOM.CSSStyleDeclaration()
    normalBorder.appendProperty("border-image-source", "url(frame.png)", "important")
    normalBorder.appendProperty("border", "1px solid red")
    XCTAssertEqual(normalBorder.getPropertyValue("border-image-source"), "url(frame.png)")
    XCTAssertEqual(normalBorder.getPropertyPriority("border-image-source"), "important")
    XCTAssertEqual(normalBorder.getPropertyValue("border"), "")

    let importantBorder = CSSOM.CSSStyleDeclaration()
    importantBorder.appendProperty("border-image-source", "url(frame.png)", "important")
    importantBorder.appendProperty("border", "1px solid red", "important")
    XCTAssertEqual(importantBorder.getPropertyValue("border-image-source"), "none")
    XCTAssertEqual(importantBorder.getPropertyPriority("border-image-source"), "important")
    XCTAssertEqual(importantBorder.getPropertyValue("border"), "1px solid red")
    XCTAssertEqual(importantBorder.getPropertyPriority("border"), "important")
    _ = importantBorder.removeProperty("border-left-color")
    XCTAssertEqual(importantBorder.getPropertyValue("border-image-source"), "none")
    XCTAssertEqual(importantBorder.getPropertyPriority("border-image-source"), "important")
  }

  func testShorthandTokenizationPreservesHexadecimalEscapes() {
    let spaceTerminated = CSSOM.CSSStyleDeclaration()
    spaceTerminated.appendProperty("margin", "1\\70 x 2px")
    XCTAssertEqual(spaceTerminated.getPropertyValue("margin-top"), "1\\70 x")
    XCTAssertEqual(spaceTerminated.getPropertyValue("margin-right"), "2px")
    XCTAssertEqual(spaceTerminated.getPropertyValue("margin-bottom"), "1\\70 x")
    XCTAssertEqual(spaceTerminated.getPropertyValue("margin-left"), "2px")
    XCTAssertEqual(spaceTerminated.removeProperty("margin-left"), "2px")
    XCTAssertEqual(
      spaceTerminated.cssText,
      "margin-top: 1\\70 x; margin-right: 2px; margin-bottom: 1\\70 x;"
    )

    let crlfTerminated = CSSOM.CSSStyleDeclaration()
    crlfTerminated.appendProperty("margin", "1\\70\r\nx 2px")
    XCTAssertEqual(crlfTerminated.getPropertyValue("margin-top"), "1\\70\r\nx")
    XCTAssertEqual(crlfTerminated.getPropertyValue("margin-right"), "2px")
    XCTAssertEqual(crlfTerminated.removeProperty("margin-right"), "2px")
    XCTAssertEqual(
      crlfTerminated.cssText,
      "margin-top: 1\\70\r\nx; margin-bottom: 1\\70\r\nx; margin-left: 2px;"
    )

    let sixDigitHex = CSSOM.CSSStyleDeclaration()
    sixDigitHex.appendProperty("margin", "1\\000070x 2px")
    XCTAssertEqual(sixDigitHex.getPropertyValue("margin-top"), "1\\000070x")
    XCTAssertEqual(sixDigitHex.getPropertyValue("margin-right"), "2px")
  }
}
