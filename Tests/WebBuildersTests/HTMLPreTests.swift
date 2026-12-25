import DOMBuilder
import HTMLBuilder
import WebTypes
import XCTest

final class HTMLPreTests: XCTestCase {
  func testLeadingNewlineIsDoubledForHTML5RoundTrip() {
    XCTAssertEqual(renderHTML { pre("\nabc") }, "<pre>\n\nabc</pre>")
    XCTAssertEqual(renderHTML { pre("\r\nabc") }, "<pre>\n\r\nabc</pre>")
    XCTAssertEqual(renderHTML { pre("\n") }, "<pre>\n\n</pre>")
    XCTAssertEqual(renderHTML { pre("\n\nabc") }, "<pre>\n\n\nabc</pre>")
    XCTAssertEqual(renderHTML { pre("\rabc") }, "<pre>\n\rabc</pre>")
    XCTAssertEqual(renderHTML { pre { "\nabc" } }, "<pre>\n\nabc</pre>")
    XCTAssertEqual(
      renderHTML { pre { DOM.DocumentFragment([DOM.Text("\nabc")]) } },
      "<pre>\n\nabc</pre>"
    )
    XCTAssertEqual(
      renderHTML {
        pre {
          DOM.Text("")
          DOM.Text("\nabc")
        }
      },
      "<pre>\n\nabc</pre>"
    )
    XCTAssertEqual(
      renderHTML {
        pre {
          "\n"
          code("abc")
        }
      },
      "<pre>\n\n<code>abc</code></pre>"
    )
  }

  func testNonLeadingNewlineAndNestedElementValuesRemainUnchanged() {
    XCTAssertEqual(renderHTML { pre("abc") }, "<pre>abc</pre>")
    XCTAssertEqual(renderHTML { pre("a\nb") }, "<pre>a\nb</pre>")
    XCTAssertEqual(renderHTML { pre(" \nabc") }, "<pre> \nabc</pre>")
    XCTAssertEqual(renderHTML { pre("") }, "<pre></pre>")
    XCTAssertEqual(renderHTML { pre() }, "<pre></pre>")
    XCTAssertEqual(renderHTML { pre("</pre>") }, "<pre>&lt;/pre&gt;</pre>")
    XCTAssertEqual(renderHTML { pre { code("\nabc") } }, "<pre><code>\nabc</code></pre>")
  }

  func testPrettyHTMLDoesNotIndentInsidePre() {
    let previous = DOM.prettyHTML
    DOM.prettyHTML = true
    defer { DOM.prettyHTML = previous }

    let element = DOM.Element(
      ns: .html,
      tag: "pre",
      children: [DOM.Text("\nline 1\nline 2")],
      inline: false
    )
    XCTAssertEqual(element.render(), "<pre>\n\nline 1\nline 2</pre>")
  }
}
