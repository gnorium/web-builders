import DOMBuilder
import EmbeddedSwiftUtilities
import WebTypes
import XMLBuilder

private let svgNamespaceURI = "http://www.w3.org/2000/svg"
private let xhtmlNamespaceURI = "http://www.w3.org/1999/xhtml"
private let mathMLNamespaceURI = "http://www.w3.org/1998/Math/MathML"
private let xlinkNamespaceURI = "http://www.w3.org/1999/xlink"

extension SVG.SVGSVGElement {
  /// Converts this SVG element tree to a standalone XML.Document for SVG file output.
  /// Use this for server-side SVG file generation (OCR overlays, exports, etc.).
  /// For inline HTML or live WASM DOM use, render() or the DOM tree directly.
  public func asXMLDocument() -> XML.Document {
    var needsRootXLink = false
    let root = domToXML(
      self,
      parentNamespace: svgNamespaceURI,
      isRoot: true,
      hasXLinkInScope: false,
      needsRootXLink: &needsRootXLink
    )
    if needsRootXLink {
      let hasExplicitXLink = root.attributes.contains { stringEquals($0.0, "xmlns:xlink") }
      if !hasExplicitXLink {
        root.attributes.append(("xmlns:xlink", xlinkNamespaceURI))
      }
    }
    return XML.Document(
      root: root,
      namespace: svgNamespaceURI
    )
  }
}

private func namespaceURI(for ns: DOM.Namespace) -> String {
  switch ns {
  case .html: return xhtmlNamespaceURI
  case .svg: return svgNamespaceURI
  case .mathml: return mathMLNamespaceURI
  }
}

private func domToXML(
  _ element: DOM.Element,
  parentNamespace: String,
  isRoot: Bool,
  hasXLinkInScope: Bool,
  needsRootXLink: inout Bool
) -> XML.Element {
  var attrs = element.attributes
  var explicitXMLNS: String? = nil
  var declaresXLink = hasXLinkInScope
  var usesXLinkAttr = false
  for (key, value) in attrs {
    if stringEquals(key, "xmlns") {
      explicitXMLNS = value
    } else if stringEquals(key, "xmlns:xlink") {
      declaresXLink = true
    } else if stringStartsWith(key, "xlink:") {
      usesXLinkAttr = true
    }
  }
  if usesXLinkAttr && !declaresXLink {
    needsRootXLink = true
  }

  let effectiveNamespace: String
  if let explicit = explicitXMLNS {
    effectiveNamespace = explicit
  } else {
    effectiveNamespace = namespaceURI(for: element.ns)
    if !isRoot && !stringEquals(effectiveNamespace, parentNamespace) {
      attrs.append(("xmlns", effectiveNamespace))
    }
  }

  let xmlEl = XML.Element(name: element.tag, attributes: attrs)
  var converted: [XML.Element] = []
  var hasElementChild = false
  func collect(_ nodes: [DOM.Node]) {
    for child in nodes {
      if let fragment = child as? DOM.DocumentFragment {
        collect(fragment.children)
      } else if let el = child as? DOM.Element {
        hasElementChild = true
        converted.append(
          domToXML(
            el,
            parentNamespace: effectiveNamespace,
            isRoot: false,
            hasXLinkInScope: declaresXLink,
            needsRootXLink: &needsRootXLink
          )
        )
      } else if let text = child as? DOM.Text {
        if !stringIsEmpty(text.content) {
          converted.append(XML.Text(text.content))
        }
      }
    }
  }
  let effectiveChildren: [DOM.Node]
  if !element.children.isEmpty {
    effectiveChildren = element.children
  } else if let spriteChildren = element.spriteChildElements, !spriteChildren.isEmpty {
    var nodes: [DOM.Node] = []
    nodes.reserveCapacity(spriteChildren.count)
    for child in spriteChildren {
      nodes.append(child)
    }
    effectiveChildren = nodes
  } else if let builder = element.spriteShapeBuilder {
    let built = builder()
    var nodes: [DOM.Node] = []
    nodes.reserveCapacity(built.count)
    for child in built {
      nodes.append(child)
    }
    effectiveChildren = nodes
  } else {
    effectiveChildren = []
  }
  collect(effectiveChildren)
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
