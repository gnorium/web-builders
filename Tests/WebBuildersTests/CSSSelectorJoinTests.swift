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
}
