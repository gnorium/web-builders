import EmbeddedSwiftUtilities
import WebTypes

public enum XMLValidationError: Error, Sendable, Equatable {
  case invalidElementName(String)
  case invalidAttributeName(String)
  case duplicateAttributeName(String)
  case duplicateExpandedAttributeName(namespaceURI: String, localName: String)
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
    private static let xmlNamespaceURI = "http://www.w3.org/XML/1998/namespace"
    private static let xmlnsNamespaceURI = "http://www.w3.org/2000/xmlns/"
    private static let svgNamespaceURI = "http://www.w3.org/2000/svg"
    package static let baseNamespaceBindings: [(String, String)] = [("xml", xmlNamespaceURI)]

    public let name: String
    public private(set) var attributes: [(String, String)]
    public var children: [XML.Element]
    public var text: String?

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
      guard Self.isValidName(name) else {
        throw XMLValidationError.invalidElementName(name)
      }
      try Self.validateAttributes(attributes, inheritedNamespaces: inheritedNamespaces)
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
      guard Self.isValidName(key) else {
        throw XMLValidationError.invalidAttributeName(key)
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

    static func splitQName(_ name: String) -> (prefix: String, localName: String) {
      let bytes = Array(name.utf8)
      var i = 0
      while i < bytes.count {
        if bytes[i] == 0x3A {
          return (
            String(decoding: bytes[0..<i], as: UTF8.self),
            String(decoding: bytes[(i + 1)..<bytes.count], as: UTF8.self)
          )
        }
        i += 1
      }
      return ("", name)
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
        } else if stringStartsWith(key, "xmlns:") {
          let (_, prefix) = splitQName(key)
          if !stringIsEmpty(prefix) {
            bindings.removeAll { stringEquals($0.0, prefix) }
            bindings.append((prefix, value))
          }
        }
      }
      return bindings
    }

    static func resolveNamespace(prefix: String, in bindings: [(String, String)]) -> String? {
      var i = bindings.count - 1
      while i >= 0 {
        if stringEquals(bindings[i].0, prefix) {
          return stringIsEmpty(bindings[i].1) ? nil : bindings[i].1
        }
        i -= 1
      }
      return nil
    }

    package static func validateAttributes(
      _ attributes: [(String, String)],
      inheritedNamespaces: [(String, String)]
    ) throws {
      for (key, _) in attributes {
        guard isValidName(key) else {
          throw XMLValidationError.invalidAttributeName(key)
        }
      }
      var seenRaw: [[UInt8]] = []
      for (key, _) in attributes {
        let keyBytes = Array(key.utf8)
        if seenRaw.contains(where: { $0 == keyBytes }) {
          throw XMLValidationError.duplicateAttributeName(key)
        }
        seenRaw.append(keyBytes)
      }
      let bindings = extendingNamespaceBindings(inheritedNamespaces, with: attributes)
      var seenExpanded: [([UInt8], [UInt8])] = []
      for (key, _) in attributes {
        if stringEquals(key, "xmlns") || stringStartsWith(key, "xmlns:") {
          continue
        }
        let (prefix, localName) = splitQName(key)
        let uri: String
        if stringIsEmpty(prefix) {
          uri = ""
        } else if let resolved = resolveNamespace(prefix: prefix, in: bindings) {
          uri = resolved
        } else {
          uri = ""
        }
        if !stringIsEmpty(uri) {
          let expanded = (Array(uri.utf8), Array(localName.utf8))
          if seenExpanded.contains(where: { $0.0 == expanded.0 && $0.1 == expanded.1 }) {
            throw XMLValidationError.duplicateExpandedAttributeName(
              namespaceURI: uri, localName: localName)
          }
          seenExpanded.append(expanded)
        }
      }
    }

    package static func deduplicatedAttributes(
      _ attributes: [(String, String)],
      extraAttributes: [(String, String)],
      inheritedNamespaces: [(String, String)]
    ) -> [(String, String)] {
      let combined = attributes + extraAttributes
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
        if stringEquals(entry.0, "xmlns") || stringStartsWith(entry.0, "xmlns:") {
          expandedDedupReversed.append(entry)
        } else {
          let (prefix, localName) = splitQName(entry.0)
          let uri: String
          if stringIsEmpty(prefix) {
            uri = ""
          } else if let resolved = resolveNamespace(prefix: prefix, in: bindings) {
            uri = resolved
          } else {
            uri = ""
          }
          if !stringIsEmpty(uri) {
            let expanded = (Array(uri.utf8), Array(localName.utf8))
            if !seenExpanded.contains(where: { $0.0 == expanded.0 && $0.1 == expanded.1 }) {
              seenExpanded.append(expanded)
              expandedDedupReversed.append(entry)
            }
          } else {
            expandedDedupReversed.append(entry)
          }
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
        let (prefix, localName) = splitQName(attrKey)
        if !stringIsEmpty(prefix), stringEquals(localName, "space"),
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

    func render(
      indent: Int,
      extraAttributes: [(String, String)],
      compact: Bool,
      preserveSpace: Bool = false,
      namespaceBindings: [(String, String)] = baseNamespaceBindings
    ) -> String {
      let ind = compact ? "" : Self.safeIndentPrefix(indent)
      let effectiveAttributes = Self.deduplicatedAttributes(
        attributes,
        extraAttributes: extraAttributes,
        inheritedNamespaces: namespaceBindings
      )
      let currentBindings = Self.extendingNamespaceBindings(
        namespaceBindings, with: effectiveAttributes)
      let attrStr = Self.formatAttributes(effectiveAttributes)

      let (elementPrefix, elementLocalName) = Self.splitQName(name)
      let elementNamespace = Self.resolveNamespace(prefix: elementPrefix, in: currentBindings)
      let isSVGElement: Bool
      if let ns = elementNamespace {
        isSVGElement = stringEquals(ns, Self.svgNamespaceURI)
      } else {
        isSVGElement = false
      }

      var effectivePreserveSpace = preserveSpace
      if let xmlSpace = Self.latestXMLSpaceValue(
        in: effectiveAttributes, bindings: currentBindings)
      {
        if stringEquals(xmlSpace, "preserve") {
          effectivePreserveSpace = true
        } else if stringEquals(xmlSpace, "default") {
          effectivePreserveSpace = false
        }
      }

      let isSVGTextContainer = isSVGElement && Self.isSVGTextContainerLocalName(elementLocalName)

      let hasOwnText: Bool
      if let t = text, !stringIsEmpty(t) {
        hasOwnText = true
      } else {
        hasOwnText = false
      }
      var hasTextChild = false
      if !compact && !effectivePreserveSpace && !isSVGTextContainer && !hasOwnText {
        for child in children {
          if child is XML.Text {
            hasTextChild = true
            break
          }
        }
      }
      if compact || effectivePreserveSpace || isSVGTextContainer || hasOwnText || hasTextChild {
        var out = StringBuffer()
        if !compact { out.append(ind) }
        out.append("<")
        out.append(name)
        out.append(attrStr)
        out.append(">")
        if let t = text, !stringIsEmpty(t) {
          out.append(xmlEscape(t))
        }
        for child in children {
          if child is XML.Text || child is XML.Comment {
            out.append(child.render(indent: 0))
          } else {
            out.append(
              child.render(
                indent: 0,
                extraAttributes: [],
                compact: true,
                preserveSpace: effectivePreserveSpace,
                namespaceBindings: currentBindings
              )
            )
          }
        }
        out.append("</")
        out.append(name)
        out.append(">")
        return out.build()
      }
      var out = StringBuffer()
      out.append(ind)
      out.append("<")
      out.append(name)
      out.append(attrStr)
      out.append(">")
      if !children.isEmpty {
        let childIndent = Self.nextIndent(indent)
        out.append("\n")
        for (idx, child) in children.enumerated() {
          if idx > 0 { out.append("\n") }
          if child is XML.Text || child is XML.Comment {
            out.append(child.render(indent: childIndent))
          } else {
            out.append(
              child.render(
                indent: childIndent,
                extraAttributes: [],
                compact: false,
                preserveSpace: effectivePreserveSpace,
                namespaceBindings: currentBindings
              )
            )
          }
        }
        out.append("\n")
        out.append(ind)
      }
      out.append("</")
      out.append(name)
      out.append(">")
      return out.build()
    }

    private static func formatAttributes(_ effectiveAttributes: [(String, String)]) -> String {
      guard !effectiveAttributes.isEmpty else { return "" }
      var result = StringBuffer()
      for (key, value) in effectiveAttributes {
        result.append(" ")
        result.append(key)
        result.append("=\"")
        result.append(XML.Element.escapeAttribute(value))
        result.append("\"")
      }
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
