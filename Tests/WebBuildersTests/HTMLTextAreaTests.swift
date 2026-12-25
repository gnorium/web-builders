import HTMLBuilder
import XCTest

final class HTMLTextAreaTests: XCTestCase {
  func testLeadingNewlineIsDoubledForHTML5RoundTrip() {
    XCTAssertEqual(renderHTML { textarea("\nabc") }, "<textarea>\n\nabc</textarea>")
    XCTAssertEqual(renderHTML { textarea("\r\nabc") }, "<textarea>\n\r\nabc</textarea>")
    XCTAssertEqual(renderHTML { textarea("\n") }, "<textarea>\n\n</textarea>")
    XCTAssertEqual(renderHTML { textarea("\n\nabc") }, "<textarea>\n\n\nabc</textarea>")
    XCTAssertEqual(renderHTML { textarea("\rabc") }, "<textarea>\n\rabc</textarea>")
  }

  func testNonLeadingNewlineValuesRemainUnchanged() {
    XCTAssertEqual(renderHTML { textarea("abc") }, "<textarea>abc</textarea>")
    XCTAssertEqual(renderHTML { textarea("a\nb") }, "<textarea>a\nb</textarea>")
    XCTAssertEqual(renderHTML { textarea(" \nabc") }, "<textarea> \nabc</textarea>")
    XCTAssertEqual(renderHTML { textarea("") }, "<textarea></textarea>")
    XCTAssertEqual(renderHTML { textarea() }, "<textarea></textarea>")
    XCTAssertEqual(renderHTML { textarea("</textarea>") }, "<textarea>&lt;/textarea&gt;</textarea>")
  }
}
