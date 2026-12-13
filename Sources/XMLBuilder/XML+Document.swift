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
      if let ns = namespace, !root.attributes.contains(where: { stringEquals($0.0, "xmlns") }) {
        extra = [("xmlns", ns)]
      } else {
        extra = []
      }
      var lines: [String] = []
      if !stringIsEmpty(declaration) { lines.append(declaration) }
      lines.append(root.render(indent: 0, extraAttributes: extra))
      return stringJoin(lines, separator: "\n")
    }
  }
}
