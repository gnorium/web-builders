import DOMBuilder
import EmbeddedSwiftUtilities
import WebTypes
import XMLBuilder

extension SVG.SVGSVGElement {
  /// Converts this SVG element tree to a standalone XML.Document for SVG file output.
  /// Use this for server-side SVG file generation (OCR overlays, exports, etc.).
  /// For inline HTML or live WASM DOM use, render() or the DOM tree directly.
  public func asXMLDocument() -> XML.Document {
    XML.Document(
      root: domToXML(self),
      namespace: "http://www.w3.org/2000/svg"
    )
  }
}

private func domToXML(_ element: DOM.Element) -> XML.Element {
  let xmlEl = XML.Element(name: element.tag, attributes: element.attributes)
  var converted: [XML.Element] = []
  var hasElementChild = false
  func collect(_ nodes: [DOM.Node]) {
    for child in nodes {
      if let fragment = child as? DOM.DocumentFragment {
        collect(fragment.children)
      } else if let el = child as? DOM.Element {
        hasElementChild = true
        converted.append(domToXML(el))
      } else if let text = child as? DOM.Text {
        if !stringIsEmpty(text.content) {
          converted.append(XML.Text(text.content))
        }
      }
    }
  }
  collect(element.children)
  if !hasElementChild {
    var combined = StringBuffer()
    for item in converted {
      if let t = item.text { combined.append(t) }
    }
    let text = combined.build()
    if !stringIsEmpty(text) { xmlEl.text = text }
  } else {
    xmlEl.children = converted
  }
  return xmlEl
}
