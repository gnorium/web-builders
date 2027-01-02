import EmbeddedSwiftUtilities
import WebTypes

public enum XMLValidationError: Error, Sendable, Equatable {
  case invalidElementName(String)
  case invalidAttributeName(String)
  case duplicateAttributeName(String)
  case duplicateExpandedAttributeName(namespaceURI: String, localName: String)
  case unboundNamespacePrefix(String)
  case invalidNamespaceDeclaration(prefix: String, uri: String)
  case invalidRootNode
  case invalidXHTMLFragment(String)

  public static func == (lhs: XMLValidationError, rhs: XMLValidationError) -> Bool {
    switch (lhs, rhs) {
    case (.invalidElementName(let a), .invalidElementName(let b)):
      return stringEquals(a, b)
    case (.invalidAttributeName(let a), .invalidAttributeName(let b)):
      return stringEquals(a, b)
    case (.duplicateAttributeName(let a), .duplicateAttributeName(let b)):
      return stringEquals(a, b)
    case (
      .duplicateExpandedAttributeName(let aURI, let aLocal),
      .duplicateExpandedAttributeName(let bURI, let bLocal)
    ):
      return stringEquals(aURI, bURI) && stringEquals(aLocal, bLocal)
    case (.unboundNamespacePrefix(let a), .unboundNamespacePrefix(let b)):
      return stringEquals(a, b)
    case (
      .invalidNamespaceDeclaration(let aPrefix, let aURI),
      .invalidNamespaceDeclaration(let bPrefix, let bURI)
    ):
      return stringEquals(aPrefix, bPrefix) && stringEquals(aURI, bURI)
    case (.invalidRootNode, .invalidRootNode):
      return true
    case (.invalidXHTMLFragment(let a), .invalidXHTMLFragment(let b)):
      return stringEquals(a, b)
    default:
      return false
    }
  }
}

extension XML {
  /// A single XML element node.
  public class Element: XMLElementBuildable {
    public static let maxIndentDepth = 512
    package static let xmlNamespaceURI = "http://www.w3.org/XML/1998/namespace"
    package static let xmlnsNamespaceURI = "http://www.w3.org/2000/xmlns/"
    private static let svgNamespaceURI = "http://www.w3.org/2000/svg"
    package static let baseNamespaceBindings: [(String, String)] = [("xml", xmlNamespaceURI)]

    public let name: String
    public private(set) var attributes: [(String, String)]
    public var children: [XML.Element]
    public var text: String?
    package var compactContent: Bool = false

    init(specialNodeText: String?) {
      self.name = ""
      self.attributes = []
      self.text = specialNodeText
      self.children = []
    }

    public init(name: String, attributes: [(String, String)] = [], text: String? = nil) {
      precondition(Self.isValidName(name), "Invalid XML element name")
      for (key, _) in attributes {
        precondition(Self.isValidName(key), "Invalid XML attribute name")
      }
      self.name = name
      self.attributes = Self.deduplicatedAttributes(
        attributes, extraAttributes: [], inheritedNamespaces: Self.baseNamespaceBindings)
      self.text = text
      self.children = []
    }

    public convenience init(
      validatingName name: String,
      attributes: [(String, String)] = [],
      text: String? = nil
    ) throws {
      try self.init(
        validatingName: name,
        attributes: attributes,
        text: text,
        inheritedNamespaces: Self.baseNamespaceBindings
      )
    }

    package convenience init(
      validatingName name: String,
      attributes: [(String, String)] = [],
      text: String? = nil,
      inheritedNamespaces: [(String, String)]
    ) throws {
      try Self.validateElementAndAttributes(
        name: name,
        attributes: attributes,
        inheritedNamespaces: inheritedNamespaces
      )
      self.init(name: name, attributes: attributes, text: text)
    }

    @discardableResult
    public func addingAttribute(_ key: String, _ value: String) -> Self {
      precondition(Self.isValidName(key), "Invalid XML attribute name")
      attributes.append((key, value))
      attributes = Self.deduplicatedAttributes(
        attributes, extraAttributes: [], inheritedNamespaces: Self.baseNamespaceBindings)
      return self
    }

    @discardableResult
    public func addingAttribute(validating key: String, _ value: String) throws -> Self {
      guard let (prefix, localName) = Self.parseQName(key) else {
        throw XMLValidationError.invalidAttributeName(key)
      }
      if stringEquals(key, "xmlns") {
        try Self.validateNamespaceDeclaration(prefix: "", uri: value)
      } else if stringEquals(prefix, "xmlns") {
        try Self.validateNamespaceDeclaration(prefix: localName, uri: value)
      }
      return addingAttribute(key, value)
    }

    /// Replaces all attributes after validating every XML attribute name and
    /// rejecting raw or expanded-name duplicates.
    @discardableResult
    public func settingAttributes(
      _ newAttributes: [(String, String)],
      inheritedNamespaces: [(String, String)]? = nil
    ) throws -> Self {
      try Self.validateAttributes(
        newAttributes,
        inheritedNamespaces: inheritedNamespaces ?? Self.baseNamespaceBindings
      )
      attributes = newAttributes
      return self
    }

    public func render(indent: Int = 0) -> String {
      render(
        indent: indent,
        extraAttributes: [],
        compact: false,
        preserveSpace: false,
        namespaceBindings: Self.baseNamespaceBindings
      )
    }

    func render(
      indent: Int,
      extraAttributes: [(String, String)],
      namespaceBindings: [(String, String)] = baseNamespaceBindings
    ) -> String {
      render(
        indent: indent,
        extraAttributes: extraAttributes,
        compact: false,
        preserveSpace: false,
        namespaceBindings: namespaceBindings
      )
    }

    public static func isValidXML10Scalar(_ scalar: Unicode.Scalar) -> Bool {
      let v = scalar.value
      return v == 0x09 || v == 0x0A || v == 0x0D
        || (v >= 0x20 && v <= 0xD7FF)
        || (v >= 0xE000 && v <= 0xFFFD)
        || (v >= 0x10000 && v <= 0x10FFFF)
    }

    public static func isValidName(_ name: String) -> Bool {
      let scalars = name.unicodeScalars
      guard let first = scalars.first, isNameStartScalar(first) else { return false }
      var idx = scalars.index(after: scalars.startIndex)
      while idx < scalars.endIndex {
        if !isNameScalar(scalars[idx]) { return false }
        idx = scalars.index(after: idx)
      }
      return true
    }

    public static func isValidNCName(_ name: String) -> Bool {
      guard !stringIsEmpty(name) else { return false }
      for b in name.utf8 {
        if b == 0x3A { return false }
      }
      return isValidName(name)
    }

    public static func isValidQName(_ name: String) -> Bool {
      if case .some = parseQName(name) { return true }
      return false
    }

    package static func parseQName(_ name: String) -> (prefix: String, localName: String)? {
      let bytes = Array(name.utf8)
      guard !bytes.isEmpty else { return nil }
      var colonIndex = -1
      var i = 0
      while i < bytes.count {
        if bytes[i] == 0x3A {
          if colonIndex >= 0 { return nil }
          colonIndex = i
        }
        i += 1
      }
      if colonIndex < 0 {
        guard isValidNCName(name) else { return nil }
        return ("", name)
      }
      guard colonIndex > 0 && colonIndex + 1 < bytes.count else { return nil }
      let prefix = String(decoding: bytes[0..<colonIndex], as: UTF8.self)
      let localName = String(decoding: bytes[(colonIndex + 1)..<bytes.count], as: UTF8.self)
      guard isValidNCName(prefix) && isValidNCName(localName) else { return nil }
      return (prefix, localName)
    }

    private static func isNameStartScalar(_ scalar: Unicode.Scalar) -> Bool {
      let v = scalar.value
      if v < 0x80 {
        return (v >= 0x41 && v <= 0x5A)
          || (v >= 0x61 && v <= 0x7A)
          || v == 0x3A
          || v == 0x5F
      }
      return (v >= 0xC0 && v <= 0xD6)
        || (v >= 0xD8 && v <= 0xF6)
        || (v >= 0xF8 && v <= 0x2FF)
        || (v >= 0x370 && v <= 0x37D)
        || (v >= 0x37F && v <= 0x1FFF)
        || (v >= 0x200C && v <= 0x200D)
        || (v >= 0x2070 && v <= 0x218F)
        || (v >= 0x2C00 && v <= 0x2FEF)
        || (v >= 0x3001 && v <= 0xD7FF)
        || (v >= 0xF900 && v <= 0xFDCF)
        || (v >= 0xFDF0 && v <= 0xFFFD)
        || (v >= 0x10000 && v <= 0xEFFFF)
    }

    private static func isNameScalar(_ scalar: Unicode.Scalar) -> Bool {
      let v = scalar.value
      if v < 0x80 {
        return (v >= 0x41 && v <= 0x5A)
          || (v >= 0x61 && v <= 0x7A)
          || (v >= 0x30 && v <= 0x39)
          || v == 0x2D
          || v == 0x2E
          || v == 0x3A
          || v == 0x5F
      }
      return isNameStartScalar(scalar)
        || v == 0xB7
        || (v >= 0x0300 && v <= 0x036F)
        || (v >= 0x203F && v <= 0x2040)
    }

    static func normalizedIndent(_ indent: Int) -> Int {
      if indent <= 0 { return 0 }
      return indent > maxIndentDepth ? maxIndentDepth : indent
    }

    static func safeIndentPrefix(_ indent: Int) -> String {
      let clamped = normalizedIndent(indent)
      return clamped == 0 ? "" : stringRepeating("  ", count: clamped)
    }

    static func nextIndent(_ indent: Int) -> Int {
      let clamped = normalizedIndent(indent)
      return clamped >= maxIndentDepth ? maxIndentDepth : clamped + 1
    }

    static func appendIndent(_ indent: Int, to out: inout StringBuffer) {
      let clamped = normalizedIndent(indent)
      guard clamped > 0 else { return }
      var remaining = clamped
      while remaining >= 8 {
        out.append("                ")
        remaining -= 8
      }
      while remaining > 0 {
        out.append("  ")
        remaining -= 1
      }
    }

    package static func validateNamespaceDeclaration(prefix: String, uri: String) throws {
      if stringIsEmpty(prefix) {
        if stringEquals(uri, xmlNamespaceURI) || stringEquals(uri, xmlnsNamespaceURI) {
          throw XMLValidationError.invalidNamespaceDeclaration(prefix: "", uri: uri)
        }
        return
      }
      if stringEquals(prefix, "xmlns") {
        throw XMLValidationError.invalidNamespaceDeclaration(prefix: prefix, uri: uri)
      }
      if stringEquals(prefix, "xml") {
        if !stringEquals(uri, xmlNamespaceURI) {
          throw XMLValidationError.invalidNamespaceDeclaration(prefix: prefix, uri: uri)
        }
        return
      }
      if stringIsEmpty(uri)
        || stringEquals(uri, xmlNamespaceURI)
        || stringEquals(uri, xmlnsNamespaceURI)
      {
        throw XMLValidationError.invalidNamespaceDeclaration(prefix: prefix, uri: uri)
      }
    }

    package static func extendingNamespaceBindings(
      _ inherited: [(String, String)],
      with attributes: [(String, String)]
    ) -> [(String, String)] {
      var bindings = inherited
      for (key, value) in attributes {
        if stringEquals(key, "xmlns") {
          bindings.removeAll { stringEquals($0.0, "") }
          bindings.append(("", value))
        } else if stringStartsWith(key, "xmlns:"),
          let (prefix, local) = parseQName(key),
          stringEquals(prefix, "xmlns")
        {
          if !stringEquals(local, "xml") && !stringEquals(local, "xmlns") {
            bindings.removeAll { stringEquals($0.0, local) }
            bindings.append((local, value))
          }
        }
      }
      return bindings
    }

    package static func resolveNamespace(prefix: String, in bindings: [(String, String)]) -> String? {
      var i = bindings.count - 1
      while i >= 0 {
        if stringEquals(bindings[i].0, prefix) {
          return stringIsEmpty(bindings[i].1) ? nil : bindings[i].1
        }
        i -= 1
      }
      return nil
    }

    @discardableResult
    package static func validateAttributesAndExtendBindings(
      _ attributes: [(String, String)],
      inheritedNamespaces: [(String, String)]
    ) throws -> [(String, String)] {
      var parsedKeys: [(prefix: String, localName: String)] = []
      parsedKeys.reserveCapacity(attributes.count)
      for (key, _) in attributes {
        guard let parsed = parseQName(key) else {
          throw XMLValidationError.invalidAttributeName(key)
        }
        parsedKeys.append(parsed)
      }

      var seenRaw: [[UInt8]] = []
      seenRaw.reserveCapacity(attributes.count)
      for (key, _) in attributes {
        let keyBytes = Array(key.utf8)
        if seenRaw.contains(where: { $0 == keyBytes }) {
          throw XMLValidationError.duplicateAttributeName(key)
        }
        seenRaw.append(keyBytes)
      }

      for idx in 0..<attributes.count {
        let (key, value) = attributes[idx]
        let (prefix, localName) = parsedKeys[idx]
        if stringEquals(key, "xmlns") {
          try validateNamespaceDeclaration(prefix: "", uri: value)
        } else if stringEquals(prefix, "xmlns") {
          try validateNamespaceDeclaration(prefix: localName, uri: value)
        }
      }

      let bindings = extendingNamespaceBindings(inheritedNamespaces, with: attributes)

      var seenExpanded: [([UInt8], [UInt8])] = []
      for idx in 0..<attributes.count {
        let (key, _) = attributes[idx]
        let (prefix, localName) = parsedKeys[idx]
        if stringEquals(key, "xmlns") || stringEquals(prefix, "xmlns") {
          continue
        }
        if !stringIsEmpty(prefix) {
          guard let uri = resolveNamespace(prefix: prefix, in: bindings) else {
            throw XMLValidationError.unboundNamespacePrefix(prefix)
          }
          let expanded = (Array(uri.utf8), Array(localName.utf8))
          if seenExpanded.contains(where: { $0.0 == expanded.0 && $0.1 == expanded.1 }) {
            throw XMLValidationError.duplicateExpandedAttributeName(
              namespaceURI: uri, localName: localName)
          }
          seenExpanded.append(expanded)
        }
      }
      return bindings
    }

    package static func validateAttributes(
      _ attributes: [(String, String)],
      inheritedNamespaces: [(String, String)]
    ) throws {
      _ = try validateAttributesAndExtendBindings(
        attributes,
        inheritedNamespaces: inheritedNamespaces
      )
    }

    @discardableResult
    package static func validateElementAndAttributes(
      name: String,
      attributes: [(String, String)],
      inheritedNamespaces: [(String, String)]
    ) throws -> [(String, String)] {
      guard let (elemPrefix, _) = parseQName(name), !stringEquals(elemPrefix, "xmlns") else {
        throw XMLValidationError.invalidElementName(name)
      }
      let bindings = try validateAttributesAndExtendBindings(
        attributes,
        inheritedNamespaces: inheritedNamespaces
      )
      if !stringIsEmpty(elemPrefix) {
        guard let _ = resolveNamespace(prefix: elemPrefix, in: bindings) else {
          throw XMLValidationError.unboundNamespacePrefix(elemPrefix)
        }
      }
      return bindings
    }

    package static func deduplicatedAttributes(
      _ attributes: [(String, String)],
      extraAttributes: [(String, String)],
      inheritedNamespaces: [(String, String)]
    ) -> [(String, String)] {
      let combined = extraAttributes.isEmpty ? attributes : attributes + extraAttributes
      guard combined.count > 1 else { return combined }

      // Step 1: Collapse raw duplicate attribute names (including xmlns declarations),
      // keeping the latest value at its last occurrence position.
      var rawDedupReversed: [(String, String)] = []
      rawDedupReversed.reserveCapacity(combined.count)
      var seenRaw: [[UInt8]] = []
      seenRaw.reserveCapacity(combined.count)
      var idx = combined.count - 1
      while idx >= 0 {
        let entry = combined[idx]
        let keyBytes = Array(entry.0.utf8)
        if !seenRaw.contains(where: { $0 == keyBytes }) {
          seenRaw.append(keyBytes)
          rawDedupReversed.append(entry)
        }
        idx -= 1
      }
      let rawDedup: [(String, String)] = rawDedupReversed.reversed()

      // Step 2: Resolve effective in-scope namespace declarations and collapse
      // attributes sharing the same expanded `(namespaceURI, localName)`, keeping latest.
      let bindings = extendingNamespaceBindings(inheritedNamespaces, with: rawDedup)
      var expandedDedupReversed: [(String, String)] = []
      expandedDedupReversed.reserveCapacity(rawDedup.count)
      var seenExpanded: [([UInt8], [UInt8])] = []
      seenExpanded.reserveCapacity(rawDedup.count)
      idx = rawDedup.count - 1
      while idx >= 0 {
        let entry = rawDedup[idx]
        if stringEquals(entry.0, "xmlns") {
          expandedDedupReversed.append(entry)
        } else if let (prefix, localName) = parseQName(entry.0) {
          if stringEquals(prefix, "xmlns") || stringIsEmpty(prefix) {
            expandedDedupReversed.append(entry)
          } else if let uri = resolveNamespace(prefix: prefix, in: bindings) {
            let expanded = (Array(uri.utf8), Array(localName.utf8))
            if !seenExpanded.contains(where: { $0.0 == expanded.0 && $0.1 == expanded.1 }) {
              seenExpanded.append(expanded)
              expandedDedupReversed.append(entry)
            }
          } else {
            expandedDedupReversed.append(entry)
          }
        } else {
          expandedDedupReversed.append(entry)
        }
        idx -= 1
      }
      return expandedDedupReversed.reversed()
    }

    private static func latestXMLSpaceValue(
      in effectiveAttributes: [(String, String)],
      bindings: [(String, String)]
    ) -> String? {
      var found: String? = nil
      for (attrKey, attrValue) in effectiveAttributes {
        if stringEquals(attrKey, "xml:space") {
          found = attrValue
          continue
        }
        if let (prefix, localName) = parseQName(attrKey),
          !stringIsEmpty(prefix),
          stringEquals(localName, "space"),
          let uri = resolveNamespace(prefix: prefix, in: bindings),
          stringEquals(uri, xmlNamespaceURI)
        {
          found = attrValue
        }
      }
      return found
    }

    private static func isSVGTextContainerLocalName(_ localName: String) -> Bool {
      stringEquals(localName, "text")
        || stringEquals(localName, "tspan")
        || stringEquals(localName, "textPath")
        || stringEquals(localName, "tref")
        || stringEquals(localName, "altGlyph")
    }

    private enum RenderFrame {
      case enter(
        element: XML.Element,
        extraAttributes: [(String, String)],
        indent: Int,
        compact: Bool,
        preserveSpace: Bool,
        namespaceBindings: [(String, String)],
        prependNewline: Bool
      )
      case exit(
        name: String,
        indent: Int,
        appendTrailingNewlineAndIndent: Bool
      )
    }

    func render(
      indent: Int,
      extraAttributes: [(String, String)],
      compact: Bool,
      preserveSpace: Bool = false,
      namespaceBindings: [(String, String)] = baseNamespaceBindings
    ) -> String {
      var out = StringBuffer()
      appendRendered(
        to: &out,
        indent: indent,
        extraAttributes: extraAttributes,
        compact: compact,
        preserveSpace: preserveSpace,
        namespaceBindings: namespaceBindings
      )
      return out.build()
    }

    func appendRendered(
      to out: inout StringBuffer,
      indent: Int,
      extraAttributes: [(String, String)],
      compact: Bool,
      preserveSpace: Bool,
      namespaceBindings: [(String, String)]
    ) {
      var stack: [RenderFrame] = [
        .enter(
          element: self,
          extraAttributes: extraAttributes,
          indent: indent,
          compact: compact,
          preserveSpace: preserveSpace,
          namespaceBindings: namespaceBindings,
          prependNewline: false
        )
      ]

      while let frame = stack.popLast() {
        switch frame {
        case .exit(let closingName, let closingIndent, let appendTrailingNewlineAndIndent):
          if appendTrailingNewlineAndIndent {
            out.append("\n")
            Self.appendIndent(closingIndent, to: &out)
          }
          out.append("</")
          out.append(closingName)
          out.append(">")

        case .enter(
          let el,
          let extra,
          let currentIndent,
          let isCompact,
          let currentPreserveSpace,
          let currentInheritedBindings,
          let prependNewline
        ):
          if prependNewline {
            out.append("\n")
          }
          if el is XML.Text {
            if let t = el.text, !stringIsEmpty(t) {
              if !isCompact { Self.appendIndent(currentIndent, to: &out) }
              out.append(Self.escape(t))
            }
            continue
          }
          if el is XML.Comment {
            if let t = el.text {
              if !isCompact { Self.appendIndent(currentIndent, to: &out) }
              out.append("<!--")
              out.append(XML.Comment.sanitize(t))
              out.append("-->")
            }
            continue
          }

          let effectiveAttributes: [(String, String)]
          if extra.isEmpty && el.attributes.count <= 1 {
            effectiveAttributes = el.attributes
          } else {
            effectiveAttributes = Self.deduplicatedAttributes(
              el.attributes,
              extraAttributes: extra,
              inheritedNamespaces: currentInheritedBindings
            )
          }
          let currentBindings = Self.extendingNamespaceBindings(
            currentInheritedBindings,
            with: effectiveAttributes
          )

          let isSVGElement: Bool
          let elementLocalName: String
          if let (elementPrefix, parsedLocalName) = Self.parseQName(el.name) {
            elementLocalName = parsedLocalName
            if let ns = Self.resolveNamespace(prefix: elementPrefix, in: currentBindings) {
              isSVGElement = stringEquals(ns, Self.svgNamespaceURI)
            } else {
              isSVGElement = false
            }
          } else {
            elementLocalName = el.name
            isSVGElement = false
          }

          var effectivePreserveSpace = currentPreserveSpace
          if let xmlSpace = Self.latestXMLSpaceValue(
            in: effectiveAttributes,
            bindings: currentBindings
          ) {
            if stringEquals(xmlSpace, "preserve") {
              effectivePreserveSpace = true
            } else if stringEquals(xmlSpace, "default") {
              effectivePreserveSpace = false
            }
          }

          let isSVGTextContainer =
            isSVGElement && Self.isSVGTextContainerLocalName(elementLocalName)
          let hasOwnText: Bool
          if let t = el.text, !stringIsEmpty(t) {
            hasOwnText = true
          } else {
            hasOwnText = false
          }
          var hasTextChild = false
          if !isCompact && !effectivePreserveSpace && !isSVGTextContainer && !el.compactContent
            && !hasOwnText
          {
            for child in el.children {
              if child is XML.Text {
                hasTextChild = true
                break
              }
            }
          }

          let isCompactBody =
            isCompact || effectivePreserveSpace || isSVGTextContainer || el.compactContent
            || hasOwnText || hasTextChild

          if !isCompact { Self.appendIndent(currentIndent, to: &out) }
          out.append("<")
          out.append(el.name)
          Self.appendFormattedAttributes(effectiveAttributes, to: &out)
          out.append(">")

          if isCompactBody {
            if let t = el.text, !stringIsEmpty(t) {
              out.append(Self.escape(t))
            }
            if el.children.isEmpty {
              out.append("</")
              out.append(el.name)
              out.append(">")
            } else {
              stack.append(
                .exit(name: el.name, indent: 0, appendTrailingNewlineAndIndent: false)
              )
              var childIdx = el.children.count - 1
              while childIdx >= 0 {
                stack.append(
                  .enter(
                    element: el.children[childIdx],
                    extraAttributes: [],
                    indent: 0,
                    compact: true,
                    preserveSpace: effectivePreserveSpace,
                    namespaceBindings: currentBindings,
                    prependNewline: false
                  )
                )
                childIdx -= 1
              }
            }
          } else if el.children.isEmpty {
            out.append("</")
            out.append(el.name)
            out.append(">")
          } else {
            let childIndent = Self.nextIndent(currentIndent)
            out.append("\n")
            stack.append(
              .exit(name: el.name, indent: currentIndent, appendTrailingNewlineAndIndent: true)
            )
            var childIdx = el.children.count - 1
            while childIdx >= 0 {
              stack.append(
                .enter(
                  element: el.children[childIdx],
                  extraAttributes: [],
                  indent: childIndent,
                  compact: false,
                  preserveSpace: effectivePreserveSpace,
                  namespaceBindings: currentBindings,
                  prependNewline: childIdx > 0
                )
              )
              childIdx -= 1
            }
          }
        }
      }
    }

    private static func appendFormattedAttributes(
      _ effectiveAttributes: [(String, String)],
      to out: inout StringBuffer
    ) {
      for (key, value) in effectiveAttributes {
        out.append(" ")
        out.append(key)
        out.append("=\"")
        out.append(XML.Element.escapeAttribute(value))
        out.append("\"")
      }
    }

    private static func formatAttributes(_ effectiveAttributes: [(String, String)]) -> String {
      guard !effectiveAttributes.isEmpty else { return "" }
      var result = StringBuffer()
      appendFormattedAttributes(effectiveAttributes, to: &result)
      return result.build()
    }

    func attributeString(
      extraAttributes: [(String, String)] = [],
      inheritedNamespaces: [(String, String)] = baseNamespaceBindings
    ) -> String {
      let effective = Self.deduplicatedAttributes(
        attributes,
        extraAttributes: extraAttributes,
        inheritedNamespaces: inheritedNamespaces
      )
      return Self.formatAttributes(effective)
    }

    func xmlEscape(_ s: String) -> String {
      XML.Element.escape(s)
    }

    public static func escape(_ s: String) -> String {
      escapeBytes(s, attribute: false)
    }

    public static func escapeAttribute(_ s: String) -> String {
      escapeBytes(s, attribute: true)
    }

    private static func escapeBytes(_ s: String, attribute: Bool) -> String {
      let bytes = Array(s.utf8)
      var out: [UInt8] = []
      out.reserveCapacity(bytes.count)
      var i = 0
      while i < bytes.count {
        let b = bytes[i]
        // Strip XML 1.0 illegal C0 control characters (only HT, LF, CR are legal).
        // Escape CR everywhere so XML EOL normalization preserves it; in attribute values,
        // also escape HT and LF so attribute-value normalization does not fold them to spaces.
        if b < 0x20 {
          if b == 0x0D {
            out.append(contentsOf: "&#13;".utf8)
          } else if b == 0x09 {
            if attribute {
              out.append(contentsOf: "&#9;".utf8)
            } else {
              out.append(b)
            }
          } else if b == 0x0A {
            if attribute {
              out.append(contentsOf: "&#10;".utf8)
            } else {
              out.append(b)
            }
          }
          i += 1
          continue
        }
        // Strip XML 1.0 illegal noncharacters U+FFFE (EF BF BE) and U+FFFF (EF BF BF).
        if b == 0xEF, i + 2 < bytes.count, bytes[i + 1] == 0xBF,
          bytes[i + 2] == 0xBE || bytes[i + 2] == 0xBF
        {
          i += 3
          continue
        }
        switch b {
        case 0x26: out.append(contentsOf: "&amp;".utf8)
        case 0x3C: out.append(contentsOf: "&lt;".utf8)
        case 0x3E: out.append(contentsOf: "&gt;".utf8)
        case 0x22: out.append(contentsOf: "&quot;".utf8)
        case 0x27: out.append(contentsOf: "&apos;".utf8)
        default: out.append(b)
        }
        i += 1
      }
      return String(decoding: out, as: UTF8.self)
    }
  }
}
