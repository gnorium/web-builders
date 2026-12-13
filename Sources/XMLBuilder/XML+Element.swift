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
        result.append(xmlEscape(value))
        result.append("\"")
      }
      for (key, value) in extraAttributes {
        result.append(" ")
        result.append(key)
        result.append("=\"")
        result.append(xmlEscape(value))
        result.append("\"")
      }
      return result.build()
    }

    func xmlEscape(_ s: String) -> String {
      XML.Element.escape(s)
    }

    public static func escape(_ s: String) -> String {
      var r = s
      r = stringReplace(r, "&", "&amp;")
      r = stringReplace(r, "<", "&lt;")
      r = stringReplace(r, ">", "&gt;")
      r = stringReplace(r, "\"", "&quot;")
      r = stringReplace(r, "'", "&apos;")
      return r
    }
  }
}
