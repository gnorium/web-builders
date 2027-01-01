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
  public func asXMLDocument() throws -> XML.Document {
    var needsRootXLink = false
    let root = try domToXML(
      self,
      parentNamespace: svgNamespaceURI,
      isRoot: true,
      inheritedNamespaces: XML.Element.baseNamespaceBindings,
      hasXLinkInScope: false,
      needsRootXLink: &needsRootXLink
    )
    if needsRootXLink {
      let hasExplicitXLink = root.attributes.contains { stringEquals($0.0, "xmlns:xlink") }
      if !hasExplicitXLink {
        try root.addingAttribute(validating: "xmlns:xlink", xlinkNamespaceURI)
      }
    }
    return try XML.Document(
      validatingRoot: root,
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
  inheritedNamespaces: [(String, String)],
  hasXLinkInScope: Bool,
  needsRootXLink: inout Bool
) throws -> XML.Element {
  guard XML.Element.isValidName(element.tag) else {
    throw XMLValidationError.invalidElementName(element.tag)
  }

  var attrs = DOM.Element.normalizedAttributes(element.attributes, ns: element.ns)
  var explicitXMLNS: String? = nil
  var declaresXLink = hasXLinkInScope
  var usesXLinkAttr = false
  for (key, value) in attrs {
    guard XML.Element.isValidName(key) else {
      throw XMLValidationError.invalidAttributeName(key)
    }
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

  let dedupedAttrs = XML.Element.deduplicatedAttributes(
    attrs,
    extraAttributes: [],
    inheritedNamespaces: inheritedNamespaces
  )
  let xmlEl = try XML.Element(
    validatingName: element.tag,
    attributes: dedupedAttrs,
    inheritedNamespaces: inheritedNamespaces
  )
  let currentBindings = XML.Element.extendingNamespaceBindings(
    inheritedNamespaces,
    with: dedupedAttrs
  )

  var converted: [XML.Element] = []
  var hasNonTextChild = false
  func collect(_ nodes: [DOM.Node]) throws {
    for child in nodes {
      if let fragment = child as? DOM.DocumentFragment {
        try collect(fragment.children)
      } else if let el = child as? DOM.Element {
        hasNonTextChild = true
        converted.append(
          try domToXML(
            el,
            parentNamespace: effectiveNamespace,
            isRoot: false,
            inheritedNamespaces: currentBindings,
            hasXLinkInScope: declaresXLink,
            needsRootXLink: &needsRootXLink
          )
        )
      } else if let text = child as? DOM.Text {
        if let structured = text.structuredNodes {
          try collect(structured)
        } else if text.isRaw {
          let parsed = try parseValidatedXHTMLFragment(
            text.content,
            parentNamespace: effectiveNamespace,
            inheritedNamespaces: currentBindings,
            hasXLinkInScope: declaresXLink,
            needsRootXLink: &needsRootXLink
          )
          for node in parsed {
            if !(node is XML.Text) {
              hasNonTextChild = true
            }
            converted.append(node)
          }
        } else if !stringIsEmpty(text.content) {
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

  try collect(effectiveChildren)
  if !hasNonTextChild {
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

private func isValidXML10Scalar(_ scalar: Unicode.Scalar) -> Bool {
  let v = scalar.value
  return v == 0x09 || v == 0x0A || v == 0x0D
    || (v >= 0x20 && v <= 0xD7FF)
    || (v >= 0xE000 && v <= 0xFFFD)
    || (v >= 0x10000 && v <= 0x10FFFF)
}

private func isXMLWhitespace(_ b: UInt8) -> Bool {
  b == 0x20 || b == 0x09 || b == 0x0A || b == 0x0D
}

private func appendDecodedXMLReference(
  _ bytes: [UInt8],
  from ampIndex: Int,
  to out: inout [UInt8]
) throws -> Int {
  var semi = ampIndex + 1
  while semi < bytes.count {
    let b = bytes[semi]
    if b == 0x3B { break }  // ';'
    if b == 0x26 || b == 0x3C || isXMLWhitespace(b) {
      throw XMLValidationError.invalidXHTMLFragment("Unescaped '&' in XHTML fragment")
    }
    semi += 1
  }
  guard semi < bytes.count && semi > ampIndex + 1 else {
    throw XMLValidationError.invalidXHTMLFragment("Unterminated entity reference in XHTML fragment")
  }
  let start = ampIndex + 1
  if bytes[start] == 0x23 {  // '#'
    var pos = start + 1
    guard pos < semi else {
      throw XMLValidationError.invalidXHTMLFragment("Empty numeric character reference")
    }
    var codePoint: UInt32 = 0
    if bytes[pos] == 0x78 {  // 'x' (XML 1.0 hex char ref requires lowercase 'x')
      pos += 1
      guard pos < semi else {
        throw XMLValidationError.invalidXHTMLFragment("Empty hexadecimal character reference")
      }
      while pos < semi {
        let b = bytes[pos]
        let digit: UInt32
        if b >= 0x30 && b <= 0x39 {
          digit = UInt32(b - 0x30)
        } else if b >= 0x41 && b <= 0x46 {
          digit = UInt32(b - 0x41 + 10)
        } else if b >= 0x61 && b <= 0x66 {
          digit = UInt32(b - 0x61 + 10)
        } else {
          throw XMLValidationError.invalidXHTMLFragment("Invalid hexadecimal character reference")
        }
        codePoint = codePoint * 16 + digit
        if codePoint > 0x10FFFF {
          throw XMLValidationError.invalidXHTMLFragment("Character reference out of Unicode range")
        }
        pos += 1
      }
    } else {
      while pos < semi {
        let b = bytes[pos]
        guard b >= 0x30 && b <= 0x39 else {
          throw XMLValidationError.invalidXHTMLFragment("Invalid decimal character reference")
        }
        codePoint = codePoint * 10 + UInt32(b - 0x30)
        if codePoint > 0x10FFFF {
          throw XMLValidationError.invalidXHTMLFragment("Character reference out of Unicode range")
        }
        pos += 1
      }
    }
    guard let scalar = Unicode.Scalar(codePoint), isValidXML10Scalar(scalar) else {
      throw XMLValidationError.invalidXHTMLFragment("Illegal XML 1.0 character reference")
    }
    out.append(contentsOf: scalar.utf8)
    return semi + 1
  }

  let name = String(decoding: bytes[start..<semi], as: UTF8.self)
  if stringEquals(name, "amp") { out.append(0x26); return semi + 1 }
  if stringEquals(name, "lt") { out.append(0x3C); return semi + 1 }
  if stringEquals(name, "gt") { out.append(0x3E); return semi + 1 }
  if stringEquals(name, "quot") { out.append(0x22); return semi + 1 }
  if stringEquals(name, "apos") { out.append(0x27); return semi + 1 }
  throw XMLValidationError.invalidXHTMLFragment("Unknown XML entity reference: &\(name);")
}

private struct OpenXHTMLFrame {
  let element: XML.Element
  let name: String
  let effectiveNamespace: String
  let namespaceBindings: [(String, String)]
  let hasXLinkInScope: Bool
  var children: [XML.Element]
  var hasNonTextChild: Bool
}

/// Strictly parses and validates an opaque markup string as a well-formed
/// XML 1.0 / XHTML fragment before incorporating it into an `XML.Document`.
private func parseValidatedXHTMLFragment(
  _ markup: String,
  parentNamespace: String,
  inheritedNamespaces: [(String, String)],
  hasXLinkInScope: Bool,
  needsRootXLink: inout Bool
) throws -> [XML.Element] {
  guard !stringIsEmpty(markup) else { return [] }
  for scalar in markup.unicodeScalars {
    guard isValidXML10Scalar(scalar) else {
      throw XMLValidationError.invalidXHTMLFragment("Illegal XML 1.0 character in XHTML fragment")
    }
  }

  let bytes = Array(markup.utf8)
  let maxDepth = 256
  var rootNodes: [XML.Element] = []
  var stack: [OpenXHTMLFrame] = []

  func appendNode(_ node: XML.Element) {
    if stack.isEmpty {
      rootNodes.append(node)
    } else {
      let last = stack.count - 1
      if !(node is XML.Text) {
        stack[last].hasNonTextChild = true
      }
      stack[last].children.append(node)
    }
  }

  var i = 0
  while i < bytes.count {
    if bytes[i] == 0x3C {  // '<'
      guard i + 1 < bytes.count else {
        throw XMLValidationError.invalidXHTMLFragment("Unexpected '<' at end of XHTML fragment")
      }
      let next = bytes[i + 1]
      if next == 0x2F {  // '</'
        i += 2
        let nameStart = i
        while i < bytes.count && !isXMLWhitespace(bytes[i]) && bytes[i] != 0x3E {
          i += 1
        }
        let closeName = String(decoding: bytes[nameStart..<i], as: UTF8.self)
        while i < bytes.count && isXMLWhitespace(bytes[i]) { i += 1 }
        guard i < bytes.count && bytes[i] == 0x3E else {
          throw XMLValidationError.invalidXHTMLFragment("Malformed closing tag in XHTML fragment")
        }
        i += 1
        guard let frame = stack.popLast(), stringEquals(frame.name, closeName) else {
          throw XMLValidationError.invalidXHTMLFragment("Mismatched closing tag '</\(closeName)>'")
        }
        if !frame.hasNonTextChild {
          var combined = StringBuffer()
          for item in frame.children {
            if let t = item.text { combined.append(t) }
          }
          let text = combined.build()
          if !stringIsEmpty(text) { frame.element.text = text }
        } else {
          frame.element.children = frame.children
        }
        appendNode(frame.element)
        continue
      }

      if next == 0x21 {  // '<!'
        // XML comment: <!-- ... -->
        if i + 3 < bytes.count && bytes[i + 2] == 0x2D && bytes[i + 3] == 0x2D {
          i += 4
          let bodyStart = i
          var foundClose = false
          while i + 2 < bytes.count {
            if bytes[i] == 0x2D && bytes[i + 1] == 0x2D {
              if bytes[i + 2] == 0x3E {
                let body = String(decoding: bytes[bodyStart..<i], as: UTF8.self)
                appendNode(XML.Comment(body))
                i += 3
                foundClose = true
                break
              }
              throw XMLValidationError.invalidXHTMLFragment("Forbidden '--' inside XML comment")
            }
            i += 1
          }
          guard foundClose else {
            throw XMLValidationError.invalidXHTMLFragment("Unterminated XML comment in XHTML fragment")
          }
          continue
        }
        // CDATA section: <![CDATA[ ... ]]>
        if i + 8 < bytes.count
          && bytes[i + 2] == 0x5B && bytes[i + 3] == 0x43 && bytes[i + 4] == 0x44
          && bytes[i + 5] == 0x41 && bytes[i + 6] == 0x54 && bytes[i + 7] == 0x41
          && bytes[i + 8] == 0x5B
        {
          i += 9
          let bodyStart = i
          var foundClose = false
          while i + 2 < bytes.count {
            if bytes[i] == 0x5D && bytes[i + 1] == 0x5D && bytes[i + 2] == 0x3E {
              if i > bodyStart {
                let body = String(decoding: bytes[bodyStart..<i], as: UTF8.self)
                appendNode(XML.Text(body))
              }
              i += 3
              foundClose = true
              break
            }
            i += 1
          }
          guard foundClose else {
            throw XMLValidationError.invalidXHTMLFragment("Unterminated CDATA section in XHTML fragment")
          }
          continue
        }
        throw XMLValidationError.invalidXHTMLFragment("Unsupported markup declaration in XHTML fragment")
      }

      if next == 0x3F {  // '<?'
        throw XMLValidationError.invalidXHTMLFragment("Processing instructions are not allowed in XHTML fragment")
      }

      // Start or empty-element tag: <Name (S Attribute)* S? /?>
      i += 1
      let tagStart = i
      while i < bytes.count && !isXMLWhitespace(bytes[i]) && bytes[i] != 0x2F && bytes[i] != 0x3E {
        i += 1
      }
      let tagName = String(decoding: bytes[tagStart..<i], as: UTF8.self)
      guard XML.Element.isValidName(tagName) else {
        throw XMLValidationError.invalidElementName(tagName)
      }

      var attrs: [(String, String)] = []
      var isSelfClosing = false
      while true {
        var sawSpace = false
        while i < bytes.count && isXMLWhitespace(bytes[i]) {
          sawSpace = true
          i += 1
        }
        guard i < bytes.count else {
          throw XMLValidationError.invalidXHTMLFragment("Unterminated start tag '<\(tagName)'")
        }
        if bytes[i] == 0x3E {  // '>'
          i += 1
          break
        }
        if bytes[i] == 0x2F {  // '/'
          guard i + 1 < bytes.count && bytes[i + 1] == 0x3E else {
            throw XMLValidationError.invalidXHTMLFragment("Malformed empty-element tag '<\(tagName)'")
          }
          isSelfClosing = true
          i += 2
          break
        }
        guard sawSpace else {
          throw XMLValidationError.invalidXHTMLFragment("Missing whitespace before attribute in '<\(tagName)'")
        }
        let attrStart = i
        while i < bytes.count
          && !isXMLWhitespace(bytes[i])
          && bytes[i] != 0x3D
          && bytes[i] != 0x2F
          && bytes[i] != 0x3E
        {
          i += 1
        }
        let attrName = String(decoding: bytes[attrStart..<i], as: UTF8.self)
        guard !stringIsEmpty(attrName) else {
          throw XMLValidationError.invalidXHTMLFragment("Missing attribute name in '<\(tagName)'")
        }
        while i < bytes.count && isXMLWhitespace(bytes[i]) { i += 1 }
        guard i < bytes.count && bytes[i] == 0x3D else {
          throw XMLValidationError.invalidXHTMLFragment("Missing '=' after attribute '\(attrName)'")
        }
        i += 1
        while i < bytes.count && isXMLWhitespace(bytes[i]) { i += 1 }
        guard i < bytes.count && (bytes[i] == 0x22 || bytes[i] == 0x27) else {
          throw XMLValidationError.invalidXHTMLFragment("Unquoted attribute value for '\(attrName)'")
        }
        let quote = bytes[i]
        i += 1
        var valueBytes: [UInt8] = []
        var closedQuote = false
        while i < bytes.count {
          let b = bytes[i]
          if b == quote {
            i += 1
            closedQuote = true
            break
          }
          if b == 0x3C {
            throw XMLValidationError.invalidXHTMLFragment("Unescaped '<' in attribute '\(attrName)'")
          }
          if b == 0x26 {
            i = try appendDecodedXMLReference(bytes, from: i, to: &valueBytes)
            continue
          }
          valueBytes.append(b)
          i += 1
        }
        guard closedQuote else {
          throw XMLValidationError.invalidXHTMLFragment("Unterminated attribute value for '\(attrName)'")
        }
        attrs.append((attrName, String(decoding: valueBytes, as: UTF8.self)))
      }

      let currentParentNS = stack.last?.effectiveNamespace ?? parentNamespace
      let currentInherited = stack.last?.namespaceBindings ?? inheritedNamespaces
      let currentXLinkScope = stack.last?.hasXLinkInScope ?? hasXLinkInScope

      var explicitXMLNS: String? = nil
      var declaresXLink = currentXLinkScope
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

      // Validate user-supplied attributes strictly before adding any default XHTML xmlns.
      try XML.Element.validateAttributes(attrs, inheritedNamespaces: currentInherited)

      let elEffectiveNS: String
      if let explicit = explicitXMLNS {
        elEffectiveNS = explicit
      } else if !stringContains(tagName, ":") && !stringEquals(currentParentNS, xhtmlNamespaceURI) {
        attrs.append(("xmlns", xhtmlNamespaceURI))
        elEffectiveNS = xhtmlNamespaceURI
      } else {
        elEffectiveNS = currentParentNS
      }

      let el = try XML.Element(
        validatingName: tagName,
        attributes: attrs,
        inheritedNamespaces: currentInherited
      )
      if isSelfClosing {
        appendNode(el)
      } else {
        guard stack.count < maxDepth else {
          throw XMLValidationError.invalidXHTMLFragment("XHTML fragment exceeds maximum nesting depth")
        }
        let elBindings = XML.Element.extendingNamespaceBindings(currentInherited, with: attrs)
        stack.append(
          OpenXHTMLFrame(
            element: el,
            name: tagName,
            effectiveNamespace: elEffectiveNS,
            namespaceBindings: elBindings,
            hasXLinkInScope: declaresXLink,
            children: [],
            hasNonTextChild: false
          )
        )
      }
      continue
    }

    // Character data up to the next '<'
    var textBytes: [UInt8] = []
    while i < bytes.count && bytes[i] != 0x3C {
      let b = bytes[i]
      if b == 0x5D && i + 2 < bytes.count && bytes[i + 1] == 0x5D && bytes[i + 2] == 0x3E {
        throw XMLValidationError.invalidXHTMLFragment("Forbidden ']]>' in XHTML character data")
      }
      if b == 0x26 {
        i = try appendDecodedXMLReference(bytes, from: i, to: &textBytes)
        continue
      }
      textBytes.append(b)
      i += 1
    }
    if !textBytes.isEmpty {
      appendNode(XML.Text(String(decoding: textBytes, as: UTF8.self)))
    }
  }

  if let unclosed = stack.last {
    throw XMLValidationError.invalidXHTMLFragment("Unclosed element '<\(unclosed.name)>'")
  }
  return rootNodes
}
