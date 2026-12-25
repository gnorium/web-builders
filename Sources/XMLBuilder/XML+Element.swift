import EmbeddedSwiftUtilities
import WebTypes

extension XML {
  /// A single XML element node.
  public class Element: XMLElementBuildable, @unchecked Sendable {
    public let name: String
    public var attributes: [(String, String)]
    public var children: [XML.Element]
    public var text: String?

    public init(name: String, attributes: [(String, String)] = [], text: String? = nil) {
      self.name = name
      self.attributes = attributes
      self.text = text
      self.children = []
    }

    public func addingAttribute(_ key: String, _ value: String) -> Self {
      attributes.removeAll { stringEquals($0.0, key) }
      attributes.append((key, value))
      return self
    }

    public func render(indent: Int = 0) -> String {
      render(indent: indent, extraAttributes: [])
    }

    func render(indent: Int, extraAttributes: [(String, String)]) -> String {
      let ind = stringRepeating(" ", count: indent * 2)
      let attrStr = attributeString(extraAttributes: extraAttributes)
      if let t = text, !stringIsEmpty(t), children.isEmpty {
        return "\(ind)<\(name)\(attrStr)>\(xmlEscape(t))</\(name)>"
      }
      var hasTextChild = false
      for child in children {
        if child is XML.Text {
          hasTextChild = true
          break
        }
      }
      if hasTextChild {
        var inner = StringBuffer()
        if let t = text { inner.append(xmlEscape(t)) }
        for child in children {
          inner.append(child.render(indent: 0))
        }
        return "\(ind)<\(name)\(attrStr)>\(inner.build())</\(name)>"
      }
      var out = StringBuffer()
      out.append(ind)
      out.append("<")
      out.append(name)
      out.append(attrStr)
      out.append(">")
      if let t = text { out.append(xmlEscape(t)) }
      if !children.isEmpty {
        out.append("\n")
        for (idx, child) in children.enumerated() {
          if idx > 0 { out.append("\n") }
          out.append(child.render(indent: indent + 1))
        }
        out.append("\n")
        out.append(ind)
      }
      out.append("</")
      out.append(name)
      out.append(">")
      return out.build()
    }

    func attributeString(extraAttributes: [(String, String)] = []) -> String {
      guard !attributes.isEmpty || !extraAttributes.isEmpty else { return "" }
      var result = StringBuffer()
      for (key, value) in attributes {
        result.append(" ")
        result.append(key)
        result.append("=\"")
        result.append(XML.Element.escapeAttribute(value))
        result.append("\"")
      }
      for (key, value) in extraAttributes {
        result.append(" ")
        result.append(key)
        result.append("=\"")
        result.append(XML.Element.escapeAttribute(value))
        result.append("\"")
      }
      return result.build()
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
