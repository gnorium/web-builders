import DOMBuilder
import HTMLBuilder
import Testing
import WebTypes

@Suite
struct HTMLContentTests {
  @Test func serializedTextContentReturnsTextOnlyForTextNodes() {
    let text = DOM.Text("ok")
    let element = DOM.Element(id: 1)
    let nodeFromText: DOM.Node = text
    let nodeFromElement: DOM.Node = element

    #expect(text.serializedTextContent == "ok")
    #expect(nodeFromText.serializedTextContent == "ok")
    #expect(element.serializedTextContent == nil)
    #expect(nodeFromElement.serializedTextContent == nil)
  }

  @Test func serializedTextContentDoesNotCollideWithTextContentName() {
    // Regression guard for Audit #11 P1-01: HTMLContent uses `serializedTextContent`
    // rather than an optional `textContent: String?`, so client-side `DOM.Node.textContent: String`
    // can never be silently shadowed in optional expressions (`el?.textContent ?? ""`, `let s: String? = el.textContent`).
    func readSerialized(_ content: some HTMLContent) -> String? {
      content.serializedTextContent
    }
    #expect(readSerialized(DOM.Text("hello")) == "hello")
    #expect(readSerialized(DOM.Element(id: 2)) == nil)
  }
}
