import DOMBuilder
import HTMLBuilder
import WebTypes
import XCTest

final class HTMLPreTests: XCTestCase {
  func testLeadingNewlineIsDoubledForHTML5RoundTrip() {
    XCTAssertEqual(renderHTML { pre("\nabc") }, "<pre>\n\nabc</pre>")
    XCTAssertEqual(renderHTML { pre("\r\nabc") }, "<pre>&#13;\nabc</pre>")
    XCTAssertEqual(renderHTML { pre("\n") }, "<pre>\n\n</pre>")
    XCTAssertEqual(renderHTML { pre("\n\nabc") }, "<pre>\n\n\nabc</pre>")
    XCTAssertEqual(renderHTML { pre("\rabc") }, "<pre>&#13;abc</pre>")
    XCTAssertEqual(renderHTML { pre("a\rb") }, "<pre>a&#13;b</pre>")
    XCTAssertEqual(renderHTML { pre("a\r\nb") }, "<pre>a&#13;\nb</pre>")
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
          DOM.Element(ns: .html, tag: "bad name")
          "\nx"
        }
      },
      "<pre>\n\nx</pre>"
    )
    XCTAssertEqual(
      renderHTML {
        pre {
          DOM.DocumentFragment([DOM.Element(ns: .html, tag: "1item")])
          "\nx"
        }
      },
      "<pre>\n\nx</pre>"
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

  func testNestedDocumentFragmentsInsidePreEmitNoInsertedWhitespace() {
    let directFragment = pre {
      DOM.DocumentFragment([
        DOM.Text("12"),
        DOM.Text("34"),
      ])
    }
    XCTAssertEqual(directFragment.render(), "<pre>1234</pre>")

    let nestedFragment = pre {
      DOM.DocumentFragment([
        DOM.DocumentFragment([DOM.Text("1"), DOM.Text("2")]),
        DOM.DocumentFragment([DOM.Text("3"), DOM.Text("4")]),
      ])
    }
    XCTAssertEqual(nestedFragment.render(), "<pre>1234</pre>")

    let mixedElementFragment = pre {
      DOM.DocumentFragment([
        span("a"),
        span("b"),
      ])
    }
    XCTAssertEqual(mixedElementFragment.render(), "<pre><span>a</span><span>b</span></pre>")

    let previous = DOM.prettyHTML
    DOM.prettyHTML = true
    defer { DOM.prettyHTML = previous }

    XCTAssertEqual(directFragment.render(), "<pre>1234</pre>")
    XCTAssertEqual(nestedFragment.render(), "<pre>1234</pre>")
    XCTAssertEqual(mixedElementFragment.render(), "<pre><span>a</span><span>b</span></pre>")
  }
}
