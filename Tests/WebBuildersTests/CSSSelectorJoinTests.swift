import CSSBuilder
import CSSOMBuilder
import HTMLBuilder
import WebTypes
import XCTest

final class CSSSelectorJoinTests: XCTestCase {
  func testSplitSelectorListKeepsFunctionalAndAttributeListsWhole() {
    XCTAssertEqual(
      CSSOM.splitSelectorList(".a:is([data-part='F'], [data-part='M']) > b, :is(td, th), [title='x,y'], .c"),
      [".a:is([data-part='F'], [data-part='M']) > b", " :is(td, th)", " [title='x,y']", " .c"]
    )
  }

  func testJoinSelectorsDoesNotScopeInsideIsList() {
    XCTAssertEqual(
      CSSOM.joinSelectors(".tei-view", "& .tei-block:is([data-part='F'], [data-part='M']) > :first-child"),
      ".tei-view .tei-block:is([data-part='F'], [data-part='M']) > :first-child"
    )
    XCTAssertEqual(
      CSSOM.joinSelectors(".tei-view", "& .tei-table :is(td, th) > .x, & :where(.a, .b):not(.c, .d)"),
      ".tei-view .tei-table :is(td, th) > .x, .tei-view :where(.a, .b):not(.c, .d)"
    )
  }

  func testJoinSelectorsUsesIsForTopLevelParentLists() {
    XCTAssertEqual(
      CSSOM.joinSelectors(".p, .q", "& .a, & .b"),
      ":is(.p, .q) .a, :is(.p, .q) .b"
    )
    XCTAssertEqual(
      CSSOM.joinSelectors(".a, .b", "& + &"),
      ":is(.a, .b) + :is(.a, .b)"
    )
    XCTAssertEqual(
      CSSOM.joinSelectors("#id, .a", "& .x"),
      ":is(#id, .a) .x"
    )
  }

  func testJoinSelectorsIgnoresAmpersandInCommentsStringsAndEscapes() {
    XCTAssertEqual(
      CSSOM.joinSelectors(".parent", ".child /* & */"),
      ".parent .child /* & */"
    )
    XCTAssertEqual(
      CSSOM.joinSelectors(".parent", "\\&foo"),
      ".parent \\&foo"
    )
    XCTAssertEqual(
      CSSOM.joinSelectors(".parent", "[data-x=\"a&b\"]"),
      ".parent[data-x=\"a&b\"]"
    )
  }

  func testJoinSelectorsWrapsComplexSingleParentsWithIsWhenNestingRequiresGrouping() {
    XCTAssertEqual(
      CSSOM.joinSelectors(".list .item", "& + &"),
      ":is(.list .item) + :is(.list .item)"
    )
    XCTAssertEqual(
      CSSOM.joinSelectors(".list > .item", "& + &"),
      ":is(.list > .item) + :is(.list > .item)"
    )
    XCTAssertEqual(
      CSSOM.joinSelectors(".list .item", "&&"),
      ":is(.list .item):is(.list .item)"
    )
    XCTAssertEqual(
      CSSOM.joinSelectors(".list .item", ".dark &"),
      ".dark :is(.list .item)"
    )
    XCTAssertEqual(
      CSSOM.joinSelectors(".list .item", ":not(&)"),
      ":not(:is(.list .item))"
    )
    XCTAssertEqual(
      CSSOM.joinSelectors("col.sel || td", "& + &"),
      ":is(col.sel || td) + :is(col.sel || td)"
    )

    // Single leading safe `&` keeps the exact semantically equivalent flat form.
    XCTAssertEqual(
      CSSOM.joinSelectors(".list .item", "&:hover"),
      ".list .item:hover"
    )
    XCTAssertEqual(
      CSSOM.joinSelectors(".list .item", "& + &, &:hover"),
      ":is(.list .item) + :is(.list .item), .list .item:hover"
    )

    // Combinator-like characters inside comments, quotes, brackets, escapes, and
    // functional selectors do not make a compound parent selector complex.
    XCTAssertEqual(
      CSSOM.joinSelectors(".a:is(.b .c)", "& + &"),
      ".a:is(.b .c) + .a:is(.b .c)"
    )
    XCTAssertEqual(
      CSSOM.joinSelectors("[data-x='a > b']", "& + &"),
      "[data-x='a > b'] + [data-x='a > b']"
    )
    XCTAssertEqual(
      CSSOM.joinSelectors(".a\\ b", "& + &"),
      ".a\\ b + .a\\ b"
    )
    XCTAssertEqual(
      CSSOM.joinSelectors(".a /* x > y */", "& + &"),
      ".a /* x > y */ + .a /* x > y */"
    )
    XCTAssertEqual(
      CSSOM.joinSelectors(".\\31 .item", "& + &"),
      ".\\31 .item + .\\31 .item"
    )
    XCTAssertEqual(
      CSSOM.joinSelectors(".\\31  .item", "& + &"),
      ":is(.\\31  .item) + :is(.\\31  .item)"
    )
  }

  func testJoinSelectorsWrapsTypeAndUniversalParentsInCompoundPositions() {
    XCTAssertEqual(CSSOM.joinSelectors("button", "&&"), ":is(button):is(button)")
    XCTAssertEqual(CSSOM.joinSelectors("button", ".active&"), ".active:is(button)")
    XCTAssertEqual(CSSOM.joinSelectors("button", "[disabled]&"), "[disabled]:is(button)")
    XCTAssertEqual(CSSOM.joinSelectors("button", ":hover&"), ":hover:is(button)")
    XCTAssertEqual(CSSOM.joinSelectors("button", "div&"), "div:is(button)")
    XCTAssertEqual(CSSOM.joinSelectors("button", "&:hover"), "button:hover")
    XCTAssertEqual(CSSOM.joinSelectors("button", "& + &"), "button + button")
    XCTAssertEqual(CSSOM.joinSelectors("button", ".dark &"), ".dark button")
    XCTAssertEqual(CSSOM.joinSelectors("button", ":not(&)"), ":not(button)")
    XCTAssertEqual(CSSOM.joinSelectors("button", ":not(.active&)"), ":not(.active:is(button))")
    XCTAssertEqual(CSSOM.joinSelectors("button", "& + .active&"), "button + .active:is(button)")
    XCTAssertEqual(CSSOM.joinSelectors("button", ".\\31 &"), ".\\31 :is(button)")
    XCTAssertEqual(CSSOM.joinSelectors("button", ".\\31  &"), ".\\31  button")

    XCTAssertEqual(
      CSSOM.joinSelectors("button.primary", "&&"),
      ":is(button.primary):is(button.primary)"
    )
    XCTAssertEqual(
      CSSOM.joinSelectors("button.primary", ".active&"),
      ".active:is(button.primary)"
    )
    XCTAssertEqual(CSSOM.joinSelectors("button.primary", "&:hover"), "button.primary:hover")

    XCTAssertEqual(CSSOM.joinSelectors("*", "&&"), ":is(*):is(*)")
    XCTAssertEqual(CSSOM.joinSelectors("*", ".active&"), ".active:is(*)")
    XCTAssertEqual(CSSOM.joinSelectors("*", "&:hover"), "*:hover")
    XCTAssertEqual(CSSOM.joinSelectors("*.foo", ".active&"), ".active:is(*.foo)")

    XCTAssertEqual(CSSOM.joinSelectors("svg|a", "&&"), ":is(svg|a):is(svg|a)")
    XCTAssertEqual(CSSOM.joinSelectors("svg|a", ".active&"), ".active:is(svg|a)")
    XCTAssertEqual(CSSOM.joinSelectors("svg|a", "&:hover"), "svg|a:hover")
    XCTAssertEqual(CSSOM.joinSelectors("|div", ".active&"), ".active:is(|div)")
    XCTAssertEqual(CSSOM.joinSelectors("*|*", ".active&"), ".active:is(*|*)")

    // Class parents never need :is() in compound positions.
    XCTAssertEqual(CSSOM.joinSelectors(".btn", "&&"), ".btn.btn")
    XCTAssertEqual(CSSOM.joinSelectors(".btn", ".active&"), ".active.btn")
    XCTAssertEqual(CSSOM.joinSelectors(".btn", "button&"), "button.btn")
  }

  func testJoinSelectorsPreservesEscapeTerminatorsForNumericClasses() {
    XCTAssertEqual(CSSOM.joinSelectors(".\\31 ", "& .item"), ".\\31  .item")
    XCTAssertEqual(CSSOM.joinSelectors(".\\31 ", ".item"), ".\\31  .item")
    XCTAssertEqual(CSSOM.joinSelectors(".\\31 ", "& span"), ".\\31  span")
    XCTAssertEqual(CSSOM.joinSelectors(".\\31 ", "& [data-x]"), ".\\31  [data-x]")
    XCTAssertEqual(CSSOM.joinSelectors(".\\31 ", ":hover"), ".\\31 :hover")
    XCTAssertEqual(CSSOM.joinSelectors(".\\31 ", "&:hover"), ".\\31 :hover")
    XCTAssertEqual(CSSOM.joinSelectors(".\\31 ", "[data-x]"), ".\\31 [data-x]")

    XCTAssertEqual(CSSOM.joinSelectors(".-\\32 ", "& .item"), ".-\\32  .item")
    XCTAssertEqual(CSSOM.joinSelectors(".-\\32 ", "& span"), ".-\\32  span")
    XCTAssertEqual(CSSOM.joinSelectors(".-\\32 ", "& [hidden]"), ".-\\32  [hidden]")
    XCTAssertEqual(CSSOM.joinSelectors(".-\\32 ", ":focus"), ".-\\32 :focus")
    XCTAssertEqual(CSSOM.joinSelectors(".a\\ ", "& .item"), ".a\\  .item")
    XCTAssertEqual(CSSOM.joinSelectors("  .\\31   ", "& .item"), ".\\31  .item")

    let collector = HTMLGlobalStyle.collecting {
      _ = div().class("1").style {
        descendant(".item") { color("red") }
        descendant("span") { color("blue") }
        descendant("[hidden]") { color("green") }
        pseudoClass(.hover) { color("black") }
      }
      _ = div().class("-2").style {
        descendant(".item") { color("orange") }
        descendant("span") { color("purple") }
        descendant("[data-open]") { color("teal") }
        pseudoClass(.focus) { color("gray") }
      }
    }
    let css = collector.getAndResetStyleSheets().map(\.css).joined(separator: "\n")
    XCTAssertTrue(css.contains(".\\31  .item {\n  color: red;\n}"), css)
    XCTAssertTrue(css.contains(".\\31  span {\n  color: blue;\n}"), css)
    XCTAssertTrue(css.contains(".\\31  [hidden] {\n  color: green;\n}"), css)
    XCTAssertTrue(css.contains(".\\31 :hover {\n  color: black;\n}"), css)
    XCTAssertTrue(css.contains(".-\\32  .item {\n  color: orange;\n}"), css)
    XCTAssertTrue(css.contains(".-\\32  span {\n  color: purple;\n}"), css)
    XCTAssertTrue(css.contains(".-\\32  [data-open] {\n  color: teal;\n}"), css)
    XCTAssertTrue(css.contains(".-\\32 :focus {\n  color: gray;\n}"), css)
  }

  func testCombinatorHelpersApplyRelationshipToEverySelectorAlternative() {
    let childList = selector(".panel") {
      child(".a, .b") { color("red") }
    }
    XCTAssertEqual(childList.cssText, ".panel > .a, .panel > .b {\n  color: red;\n}")

    let descendantAttr = selector(".panel") {
      descendant(".a, [hidden]") { color("red") }
    }
    XCTAssertEqual(descendantAttr.cssText, ".panel .a, .panel [hidden] {\n  color: red;\n}")

    let descendantPseudo = selector(".panel") {
      descendant(".a, :hover") { color("red") }
    }
    XCTAssertEqual(descendantPseudo.cssText, ".panel .a, .panel :hover {\n  color: red;\n}")

    let nextList = selector(".panel") {
      nextSibling(".a, .b") { color("red") }
    }
    XCTAssertEqual(nextList.cssText, ".panel + .a, .panel + .b {\n  color: red;\n}")

    let subsequentList = selector(".panel") {
      subsequentSibling(".a, .b") { color("red") }
    }
    XCTAssertEqual(subsequentList.cssText, ".panel ~ .a, .panel ~ .b {\n  color: red;\n}")

    let nestedAndQuoted = selector(".panel") {
      child(":is(.a, .b), [title='x,y']") { color("red") }
    }
    XCTAssertEqual(
      nestedAndQuoted.cssText,
      ".panel > :is(.a, .b), .panel > [title='x,y'] {\n  color: red;\n}"
    )

    // Multi-argument chains compose every segment in order.
    let descendantChain = selector(".panel") {
      descendant(".a", ".b", ".c") { color("red") }
    }
    XCTAssertEqual(descendantChain.cssText, ".panel .a .b .c {\n  color: red;\n}")

    let descendantMultiAlt = selector(".panel") {
      descendant(".a, .b", ".c") { color("red") }
    }
    XCTAssertEqual(descendantMultiAlt.cssText, ".panel .a .c, .panel .b .c {\n  color: red;\n}")

    let childChain = selector(".panel") {
      child(".a, .b", ".c, .d") { color("red") }
    }
    XCTAssertEqual(
      childChain.cssText,
      ".panel > .a > .c, .panel > .a > .d, .panel > .b > .c, .panel > .b > .d {\n  color: red;\n}"
    )

    let nextChain = selector(".panel") {
      nextSibling(".a, .b", ".c") { color("red") }
    }
    XCTAssertEqual(nextChain.cssText, ".panel + .a + .c, .panel + .b + .c {\n  color: red;\n}")

    let subsequentChain = selector(".panel") {
      subsequentSibling(".a", ".b, .c") { color("red") }
    }
    XCTAssertEqual(
      subsequentChain.cssText,
      ".panel ~ .a ~ .b, .panel ~ .a ~ .c {\n  color: red;\n}"
    )
  }
}
