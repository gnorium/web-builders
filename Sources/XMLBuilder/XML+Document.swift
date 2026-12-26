import EmbeddedSwiftUtilities
import WebTypes

extension XML {
  /// Top-level XML document.
  public struct Document: Sendable {
    public let root: XML.Element
    public let declaration: String
    public let namespace: String?

    public init(
      root: XML.Element,
      declaration: String = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>",
      namespace: String? = nil
    ) {
      self.root = root
      self.declaration = declaration
      self.namespace = namespace
    }

    public func render() -> String {
      let extra: [(String, String)]
      var effectiveNamespace = namespace
      var hasRootXMLNS = false
      for (key, value) in root.attributes {
        if stringEquals(key, "xmlns") {
          hasRootXMLNS = true
          effectiveNamespace = value
        }
      }
      if let ns = namespace, !hasRootXMLNS {
        extra = [("xmlns", ns)]
      } else {
        extra = []
      }
      let isSVG: Bool
      if let ns = effectiveNamespace {
        isSVG = stringEquals(ns, "http://www.w3.org/2000/svg")
      } else {
        isSVG = false
      }
      var lines: [String] = []
      if !stringIsEmpty(declaration) { lines.append(declaration) }
      lines.append(root.render(indent: 0, extraAttributes: extra, isSVG: isSVG))
      return stringJoin(lines, separator: "\n")
    }
  }
}
