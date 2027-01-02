import CSSBuilder
import CSSOMBuilder
import WebTypes
import XCTest

final class CSSAndCSSOMBuilderTests: XCTestCase {

  // MARK: - Typed CSS Grid track & flex overloads

  func testGridTemplateOverloadsAcceptFlexRepeatAndTrackSizes() {
    XCTAssertEqual(gridTemplateRows(fr(0)).value, "0fr")
    XCTAssertEqual(gridTemplateRows(fr(1), fr(2)).value, "1fr 2fr")
    XCTAssertEqual(gridTemplateColumns(fr(1), fr(3)).value, "1fr 3fr")
    XCTAssertEqual(gridTemplateColumns(`repeat`(2, fr(1))).value, "repeat(2, 1fr)")
    XCTAssertEqual(gridTemplateColumns(`repeat`(.autoFill, px(40))).value, "repeat(auto-fill, 40px)")
    XCTAssertEqual(gridTemplateColumns(minmax(px(100), fr(1))).value, "minmax(100px, 1fr)")
    XCTAssertEqual(gridTemplateRows(minmax(perc(20), fr(1))).value, "minmax(20%, 1fr)")
  }

  // MARK: - lineHeight transition property

  func testTransitionPropertyUsesLineHeight() {
    XCTAssertEqual(transitionProperty(.lineHeight).value, "line-height")
  }

  // MARK: - Immutable RenderedSnapshot

  func testCSSOMRenderedSnapshotCapturesImmutableText() {
    let sheet = CSSOM.CSSStyleSheet(rules: [
      selector(".a") { color(.red) }
    ])
    let snapshot: any Sendable = CSSOM.RenderedSnapshot(sheet)
    sheet.deleteRule(0)
    XCTAssertEqual(sheet.cssText, "")
    guard let rendered = snapshot as? CSSOM.RenderedSnapshot else {
      return XCTFail("Expected CSSOM.RenderedSnapshot")
    }
    XCTAssertEqual(rendered.cssText, ".a {\n  color: red;\n}\n")
    XCTAssertEqual(rendered, rendered)
  }

  // MARK: - Bare self-selector detection

  func testBareSelfSelectorDetection() {
    XCTAssertTrue(CSSOM.isBareSelfSelector("&"))
    XCTAssertTrue(CSSOM.isBareSelfSelector("  &  "))
    XCTAssertTrue(CSSOM.isBareSelfSelector("& /* self */"))
    XCTAssertTrue(CSSOM.isBareSelfSelector("/* self */ &"))
    XCTAssertTrue(CSSOM.isBareSelfSelector(" /* note */ & "))
    XCTAssertTrue(CSSOM.isBareSelfSelector("&&"))
    XCTAssertTrue(CSSOM.isBareSelfSelector("&/**/&"))

    XCTAssertFalse(CSSOM.isBareSelfSelector(""))
    XCTAssertFalse(CSSOM.isBareSelfSelector(".card"))
    XCTAssertFalse(CSSOM.isBareSelfSelector("&:hover"))
    XCTAssertFalse(CSSOM.isBareSelfSelector("&[data-open]"))
    XCTAssertFalse(CSSOM.isBareSelfSelector("/* & */"))
    XCTAssertFalse(CSSOM.isBareSelfSelector("\\&"))
    XCTAssertFalse(CSSOM.isBareSelfSelector("& &"))
    XCTAssertFalse(CSSOM.isBareSelfSelector("& /* note */ &"))
    XCTAssertFalse(CSSOM.isBareSelfSelector("&/* note */ &"))
    XCTAssertFalse(CSSOM.isBareSelfSelector("& /* note */&"))
  }

  // MARK: - Ordered nested declarations & rules

  func testNestedDeclarationsPreserveExactCascadeOrder() {
    let css = CSSBuilder.render {
      selector(".box") {
        color(.green)
        selector("&") {
          color(.red)
        }
        color(.blue)
      }
    }
    XCTAssertEqual(
      css,
      """
      .box {
        color: green;
      }

      .box {
        color: red;
      }

      .box {
        color: blue;
      }

      """
    )

    let ruleFirst = CSSBuilder.render {
      selector(".box") {
        selector("&") {
          color(.red)
        }
        color(.blue)
      }
    }
    XCTAssertEqual(
      ruleFirst,
      """
      .box {
        color: red;
      }

      .box {
        color: blue;
      }

      """
    )

    let mediaRule = media("(min-width: 600px)") {
      selector("&") { color(.red) }
      color(.blue)
    }
    XCTAssertEqual(
      mediaRule.renderFlattened(prefix: ".box"),
      """
      @media (min-width: 600px) {
        .box {
          color: red;
        }
        .box {
          color: blue;
        }
      }
      """
    )

    // applyingPrefix preserves interleaved order as well.
    let unprefixed = selector("&") {
      selector("&") { color(.red) }
      color(.blue)
    }
    let prefixed = unprefixed.applyingPrefix(".card")
    XCTAssertEqual(
      prefixed.cssText,
      """
      .card {
        color: red;
      }

      .card {
        color: blue;
      }
      """
    )
  }

  // MARK: - Non-mutating deep copy when composing CSSStyleDeclaration

  func testReusingDeclarationPreservesNestedRulesWithoutMutation() {
    let shared = CSSOM.CSSStyleDeclaration()
    shared.appendProperty("color", "green")
    shared.appendNestedRule(
      selector(":hover") { color(.red) }
    )

    let first = CSSOM.CSSStyleRule(".a", style: shared)
    let second = CSSOM.CSSStyleRule(".b", style: shared)

    XCTAssertEqual(shared.length, 1)
    XCTAssertEqual(shared.nestedRules.count, 1)
    XCTAssertTrue(first.cssText.contains(".a:hover {\n  color: red;\n}"))
    XCTAssertTrue(second.cssText.contains(".b:hover {\n  color: red;\n}"))

    // Mutating first rule's nested selector must not affect shared or second.
    if let firstNested = first.nestedRules.first as? CSSOM.CSSStyleRule {
      firstNested.selectorText = ":focus"
    }
    XCTAssertTrue(second.cssText.contains(".b:hover"))
    XCTAssertFalse(second.cssText.contains(":focus"))

    // Composing shared inside @CSSBuilder copies nested rules and leaves shared intact.
    let composed = CSSBuilder.render {
      selector(".c") {
        shared
      }
    }
    XCTAssertTrue(composed.contains(".c {\n  color: green;\n}"))
    XCTAssertTrue(composed.contains(".c:hover {\n  color: red;\n}"))
    XCTAssertEqual(shared.nestedRules.count, 1)

    // Removing a property from rule.style stays consistent with renderFlattened.
    let mutable = selector(".m") {
      color(.red)
      selector("&") { backgroundColor(.yellow) }
      fontSize(px(14))
    }
    XCTAssertEqual(mutable.style.removeProperty("color"), "red")
    XCTAssertFalse(mutable.cssText.contains("color: red"))
    XCTAssertTrue(mutable.cssText.contains("background-color: yellow"))
    XCTAssertTrue(mutable.cssText.contains("font-size: 14px"))
  }

  // MARK: - Comment-aware lexical scanner & :is() nesting

  func testContainsNestingSelectorSkipsCommentsQuotesAndEscapes() {
    XCTAssertFalse(CSSOM.containsNestingSelector(".child /* & */"))
    XCTAssertFalse(CSSOM.containsNestingSelector("[data-x=\"a&b\"]"))
    XCTAssertFalse(CSSOM.containsNestingSelector("[data-x='a&b']"))
    XCTAssertFalse(CSSOM.containsNestingSelector("\\&escaped"))
    XCTAssertTrue(CSSOM.containsNestingSelector("/* & */ &"))
    XCTAssertTrue(CSSOM.containsNestingSelector("& + &"))
  }

  // MARK: - CSSOM property name & priority normalization

  func testPropertyNameAndPriorityNormalization() {
    let decl = CSSOM.CSSStyleDeclaration()
    decl.setProperty("COLOR", "red", "IMPORTANT")
    XCTAssertEqual(decl.cssText, "color: red !important;")
    XCTAssertEqual(decl.getPropertyValue("color"), "red")
    XCTAssertEqual(decl.getPropertyValue("COLOR"), "red")
    XCTAssertEqual(decl.getPropertyPriority("color"), "important")

    // Invalid non-empty priority rejects without mutating state.
    decl.setProperty("color", "blue", "invalid")
    XCTAssertEqual(decl.getPropertyValue("color"), "red")
    XCTAssertEqual(decl.getPropertyPriority("color"), "important")
    decl.appendProperty("display", "block", "bogus")
    XCTAssertEqual(decl.getPropertyValue("display"), "")

    // Custom properties preserve exact case.
    decl.setProperty("--MyToken", "12px")
    XCTAssertEqual(decl.getPropertyValue("--MyToken"), "12px")
    XCTAssertEqual(decl.getPropertyValue("--mytoken"), "")

    // Empty value removes existing declaration.
    decl.setProperty("color", "")
    XCTAssertEqual(decl.getPropertyValue("color"), "")
    XCTAssertEqual(decl.length, 1)
    XCTAssertEqual(decl.cssText, "--MyToken: 12px;")

    // appendProperty skips empty values.
    decl.appendProperty("color", "")
    XCTAssertEqual(decl.length, 1)
  }

  // MARK: - Shorthand-expanded effective longhand queries

  func testShorthandExpansionUpdatesEffectiveLonghandQueries() {
    let decl = CSSOM.CSSStyleDeclaration()
    decl.appendProperty("margin-left", "1px")
    decl.appendProperty("margin", "0")
    XCTAssertEqual(decl.getPropertyValue("margin-left"), "0")
    XCTAssertEqual(decl.getPropertyValue("margin-top"), "0")
    XCTAssertEqual(decl.getPropertyValue("margin"), "0")

    let impDecl = CSSOM.CSSStyleDeclaration()
    impDecl.appendProperty("margin-left", "1px", "important")
    impDecl.appendProperty("margin", "0")
    XCTAssertEqual(impDecl.getPropertyValue("margin-left"), "1px")
    XCTAssertEqual(impDecl.getPropertyPriority("margin-left"), "important")
    XCTAssertEqual(impDecl.getPropertyValue("margin-right"), "0")
    XCTAssertEqual(impDecl.getPropertyValue("margin"), "")

    let partial = CSSOM.CSSStyleDeclaration()
    partial.appendProperty("margin", "10px 20px")
    partial.appendProperty("margin-left", "5px")
    XCTAssertEqual(partial.getPropertyValue("margin-left"), "5px")
    XCTAssertEqual(partial.getPropertyValue("margin"), "10px 20px 10px 5px")

    let varShadow = CSSOM.CSSStyleDeclaration()
    varShadow.appendProperty("margin-left", "1px")
    varShadow.appendProperty("margin", "var(--gap)")
    XCTAssertEqual(varShadow.getPropertyValue("margin-left"), "")

    let borderDecl = CSSOM.CSSStyleDeclaration()
    borderDecl.appendProperty("border-left-width", "4px")
    borderDecl.appendProperty("border", "1px solid red")
    XCTAssertEqual(borderDecl.getPropertyValue("border-left-width"), "1px")
    XCTAssertEqual(borderDecl.getPropertyValue("border-top-style"), "solid")
    XCTAssertEqual(borderDecl.getPropertyValue("border-bottom-color"), "red")

    let flexDecl = CSSOM.CSSStyleDeclaration()
    flexDecl.appendProperty("flex", "1")
    XCTAssertEqual(flexDecl.getPropertyValue("flex-grow"), "1")
    XCTAssertEqual(flexDecl.getPropertyValue("flex-shrink"), "1")
    XCTAssertEqual(flexDecl.getPropertyValue("flex-basis"), "0%")

    let radiusDecl = CSSOM.CSSStyleDeclaration()
    radiusDecl.appendProperty("border-radius", "4px 8px")
    XCTAssertEqual(radiusDecl.getPropertyValue("border-top-left-radius"), "4px")
    XCTAssertEqual(radiusDecl.getPropertyValue("border-bottom-left-radius"), "8px")
  }

  // MARK: - Typed index error on out-of-bounds rule insertion

  func testRuleInsertionThrowsTypedErrorWithoutMutating() throws {
    let list = CSSOM.CSSRuleList()
    let r1 = selector(".a") { color(.red) }
    let r2 = selector(".b") { color(.blue) }
    try list.insert(r1, at: 0)
    try list.insert(r2, at: 1)
    XCTAssertEqual(list.length, 2)

    XCTAssertThrowsError(try list.insert(selector(".bad") { color(.green) }, at: -1)) { error in
      XCTAssertEqual(error as? CSSOMIndexError, .indexOutOfBounds(index: -1, count: 2))
    }
    XCTAssertThrowsError(try list.insert(selector(".bad") { color(.green) }, at: 3)) { error in
      XCTAssertEqual(error as? CSSOMIndexError, .indexOutOfBounds(index: 3, count: 2))
    }
    XCTAssertEqual(list.length, 2)

    let sheet = CSSOM.CSSStyleSheet(rules: [r1])
    XCTAssertThrowsError(try sheet.insertRule(r2, index: 5)) { error in
      XCTAssertEqual(error as? CSSOMIndexError, .indexOutOfBounds(index: 5, count: 1))
    }
    XCTAssertEqual(sheet.cssRules.length, 1)

    let mediaRule = CSSOM.CSSMediaRule("screen", rules: [r1])
    XCTAssertThrowsError(try mediaRule.insertRule(r2, index: -2)) { error in
      XCTAssertEqual(error as? CSSOMIndexError, .indexOutOfBounds(index: -2, count: 1))
    }
    XCTAssertEqual(mediaRule.cssRules.length, 1)
  }

  // MARK: - MediaList parsing & live sync with CSSMediaRule

  func testMediaListSplitsTopLevelQueriesAndSyncsWithMediaRule() {
    let rule = CSSOM.CSSMediaRule(
      "screen, (min-width: 600px), print",
      rules: [selector(".a") { color(.red) }]
    )
    XCTAssertEqual(rule.media.length, 3)
    XCTAssertEqual(rule.media[0], "screen")
    XCTAssertEqual(rule.media[1], "(min-width: 600px)")
    XCTAssertEqual(rule.media[2], "print")

    rule.media.appendMedium("speech")
    rule.media.appendMedium("SPEECH")  // duplicate ignored
    XCTAssertEqual(rule.media.length, 4)
    XCTAssertEqual(rule.conditionText, "screen, (min-width: 600px), print, speech")
    XCTAssertTrue(rule.cssText.hasPrefix("@media screen, (min-width: 600px), print, speech {\n"))

    rule.media.deleteMedium(" PRINT ")
    XCTAssertEqual(rule.media.length, 3)
    XCTAssertEqual(rule.conditionText, "screen, (min-width: 600px), speech")
  }

  // MARK: - CSSContainerRule.type == 0

  func testContainerRuleUsesNonLegacyZeroType() {
    let container = CSSOM.CSSContainerRule("(min-width: 40rem)")
    XCTAssertEqual(container.type, 0)
    XCTAssertNotEqual(container.type, CSSOM.CSSMediaRule("screen").type)
  }

  // MARK: - Valid grammar & counter escaping

  func testValidTransformBorderOutlineTabSizeAndCounterEscaping() {
    XCTAssertEqual(transform(translateX(px(2))).value, "translateX(2px)")
    XCTAssertEqual(borderRadius(0).value, "0")
    XCTAssertEqual(borderRadius(perc(50)).value, "50%")
    XCTAssertEqual(minWidth(0).value, "0")
    XCTAssertEqual(minWidth(.auto).value, "auto")
    XCTAssertEqual(minHeight(0).value, "0")
    XCTAssertEqual(minHeight(.auto).value, "auto")
    XCTAssertEqual(borderWidth(px(2)).value, "2px")
    XCTAssertEqual(outlineWidth(px(1)).value, "1px")
    XCTAssertEqual(outlineOffset(px(2)).value, "2px")
    XCTAssertEqual(tabSize(4).value, "4")
    XCTAssertEqual(tabSize(px(16)).value, "16px")

    XCTAssertEqual(counterReset("part one").value, "part\\ one")
    XCTAssertEqual(counterIncrement("1st").value, "\\31 st")
    XCTAssertEqual(counterSet("a.b").value, "a\\.b")
    XCTAssertEqual(counterReset(.none).value, "none")
    XCTAssertEqual(counterIncrement(.inherit).value, "inherit")
    XCTAssertEqual(counterSet(.none).value, "none")

    let c = counter("part one")
    XCTAssertEqual(content(c).value, "counter(part\\ one)")
    XCTAssertEqual(counterReset(c).value, "part\\ one")
  }

  // MARK: - Boolean vs ARIA attribute selectors & ident escaping

  func testAttributeSelectorsMatchHTMLBooleanARIAAndEscapeNames() {
    XCTAssertEqual(attribute(.disabled, true), "[disabled]")
    XCTAssertEqual(attribute(.disabled, false), ":not([disabled])")
    XCTAssertEqual(attribute(.checked, true), "[checked]")
    XCTAssertEqual(attribute(.checked, false), ":not([checked])")
    XCTAssertEqual(attribute(.ariaPressed, true), "[aria-pressed=\"true\"]")
    XCTAssertEqual(attribute(.ariaPressed, false), "[aria-pressed=\"false\"]")
    XCTAssertEqual(attribute(.translate, true), "[translate=\"yes\"]")
    XCTAssertEqual(attribute(.translate, false), "[translate=\"no\"]")
    XCTAssertEqual(attribute("disabled", true), "[disabled]")
    XCTAssertEqual(attribute("disabled", false), ":not([disabled])")
    XCTAssertEqual(attribute("foo.bar", "x"), "[foo\\.bar=\"x\"]")
    XCTAssertEqual(attribute("foo]bar"), "[foo\\]bar]")
  }

  // MARK: - Linear-time emission for 10,000 rules

  func testLargeStylesheetEmissionScalesLinearly() {
    let count = 10_000
    var rules: [CSSOM.CSSRule] = []
    rules.reserveCapacity(count)
    for i in 0..<count {
      let decl = CSSOM.CSSStyleDeclaration()
      decl.appendProperty("color", "red")
      rules.append(CSSOM.CSSStyleRule(".r\(i)", style: decl))
    }
    let sheet = CSSOM.CSSStyleSheet(rules: rules)
    let css = sheet.cssText
    XCTAssertTrue(css.hasPrefix(".r0 {\n  color: red;\n}\n"))
    XCTAssertTrue(css.hasSuffix(".r9999 {\n  color: red;\n}\n"))

    let rendered = CSSBuilder.render { rules }
    XCTAssertEqual(rendered, css)
  }

  // MARK: - Grouping-rule indentation preserves continued CSS strings

  func testMediaAndContainerIndentationPreservesContinuedCSSStrings() {
    let lfDecl = CSSOM.CSSStyleDeclaration()
    lfDecl.appendProperty("content", "\"A\\\nB\"")
    let lfRule = CSSOM.CSSStyleRule(".box", style: lfDecl)

    let mediaLF = CSSOM.CSSMediaRule("screen", rules: [lfRule])
    XCTAssertEqual(
      mediaLF.cssText,
      "@media screen {\n  .box {\n    content: \"A\\\nB\";\n  }\n}"
    )

    let crlfDecl = CSSOM.CSSStyleDeclaration()
    crlfDecl.appendProperty("content", "\"A\\\r\nB\"")
    let crlfRule = CSSOM.CSSStyleRule(".box", style: crlfDecl)

    let containerCRLF = CSSOM.CSSContainerRule("(min-width: 40rem)", rules: [crlfRule])
    XCTAssertEqual(
      containerCRLF.cssText,
      "@container (min-width: 40rem) {\n  .box {\n    content: \"A\\\r\nB\";\n  }\n}"
    )

    let singleQuotedDecl = CSSOM.CSSStyleDeclaration()
    singleQuotedDecl.appendProperty("content", "'A\\\nB\\\r\nC'")
    let singleQuotedRule = CSSOM.CSSStyleRule(".box", style: singleQuotedDecl)

    let nestedContainerInMedia = CSSOM.CSSMediaRule(
      "screen",
      rules: [
        CSSOM.CSSContainerRule("(min-width: 40rem)", rules: [lfRule, crlfRule, singleQuotedRule])
      ]
    )
    XCTAssertEqual(
      nestedContainerInMedia.cssText,
      "@media screen {\n  @container (min-width: 40rem) {\n    .box {\n      content: \"A\\\nB\";\n    }\n    .box {\n      content: \"A\\\r\nB\";\n    }\n    .box {\n      content: 'A\\\nB\\\r\nC';\n    }\n  }\n}"
    )

    let nestedMediaInContainer = CSSOM.CSSContainerRule(
      "(min-width: 40rem)",
      rules: [CSSOM.CSSMediaRule("screen", rules: [lfRule])]
    )
    XCTAssertEqual(
      nestedMediaInContainer.cssText,
      "@container (min-width: 40rem) {\n  @media screen {\n    .box {\n      content: \"A\\\nB\";\n    }\n  }\n}"
    )

    let hexEscapeLFDecl = CSSOM.CSSStyleDeclaration()
    hexEscapeLFDecl.appendProperty("content", "\"A\\41\nB\"")
    let mediaHexLF = CSSOM.CSSMediaRule(
      "screen",
      rules: [CSSOM.CSSStyleRule(".box", style: hexEscapeLFDecl)]
    )
    XCTAssertEqual(
      mediaHexLF.cssText,
      "@media screen {\n  .box {\n    content: \"A\\41\nB\";\n  }\n}"
    )
  }

  // MARK: - Variadic animation serialization

  func testVariadicAnimationSerializesCommaSeparatedList() {
    let first = CSS.SingleAnimation(
      duration: .time(s(1)),
      easingFunction: .ease,
      name: .name("fade")
    )
    let second = CSS.SingleAnimation(
      duration: .time(s(2)),
      easingFunction: .linear,
      name: .name("slide")
    )
    let third = CSS.SingleAnimation(
      duration: .time(s(3)),
      easingFunction: .easeIn,
      name: .name("fade in")
    )
    XCTAssertEqual(animation(first).value, "1s ease fade")
    XCTAssertEqual(animation(first, second).value, "1s ease fade, 2s linear slide")
    XCTAssertEqual(animation(first, second, third).value, "1s ease fade, 2s linear slide, 3s ease-in \"fade in\"")
  }
}
