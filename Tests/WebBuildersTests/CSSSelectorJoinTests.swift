import CSSOMBuilder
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
}
