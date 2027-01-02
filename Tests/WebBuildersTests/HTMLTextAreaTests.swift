import DOMBuilder
import HTMLBuilder
import WebTypes
import XCTest

final class HTMLTextAreaTests: XCTestCase {
  func testLeadingNewlineIsDoubledAndCarriageReturnsAreEncodedForHTML5RoundTrip() {
    XCTAssertEqual(renderHTML { textarea("\nabc") }, "<textarea>\n\nabc</textarea>")
    XCTAssertEqual(renderHTML { textarea("\r\nabc") }, "<textarea>&#13;\nabc</textarea>")
    XCTAssertEqual(renderHTML { textarea("\n") }, "<textarea>\n\n</textarea>")
    XCTAssertEqual(renderHTML { textarea("\n\nabc") }, "<textarea>\n\n\nabc</textarea>")
    XCTAssertEqual(renderHTML { textarea("\rabc") }, "<textarea>&#13;abc</textarea>")
    XCTAssertEqual(renderHTML { textarea("a\rb") }, "<textarea>a&#13;b</textarea>")
    XCTAssertEqual(renderHTML { textarea("a\r\nb") }, "<textarea>a&#13;\nb</textarea>")
  }

  func testNonLeadingNewlineValuesRemainUnchangedAndRejectElementChildren() {
    XCTAssertEqual(renderHTML { textarea("abc") }, "<textarea>abc</textarea>")
    XCTAssertEqual(renderHTML { textarea("a\nb") }, "<textarea>a\nb</textarea>")
    XCTAssertEqual(renderHTML { textarea(" \nabc") }, "<textarea> \nabc</textarea>")
    XCTAssertEqual(renderHTML { textarea("") }, "<textarea></textarea>")
    XCTAssertEqual(renderHTML { textarea() }, "<textarea></textarea>")
    XCTAssertEqual(renderHTML { textarea("</textarea>") }, "<textarea>&lt;/textarea&gt;</textarea>")
    XCTAssertEqual(renderHTML { textarea { "a < b & c" } }, "<textarea>a &lt; b &amp; c</textarea>")

    let area = textarea("initial")
    area.children = [em("ignored"), DOM.Text("plain")]
    XCTAssertEqual(area.render(), "<textarea>plain</textarea>")
    let rawArea = DOM.Element(ns: .html, tag: "textarea", children: [em("ignored")])
    XCTAssertEqual(rawArea.render(), "<textarea></textarea>")
  }
}
