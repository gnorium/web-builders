import EmbeddedSwiftUtilities
import WebTypes

extension XML {
  /// Immutable serialized XML snapshot safe for cross-task transfer.
  public struct RenderedSnapshot: Sendable, Equatable {
    public let xml: String

    public init(_ document: XML.Document) {
      self.xml = document.render()
    }

    public static func == (lhs: RenderedSnapshot, rhs: RenderedSnapshot) -> Bool {
      stringEquals(lhs.xml, rhs.xml)
    }
  }

  /// Top-level XML document.
  public struct Document {
    public let root: XML.Element
    public let declaration: String
    public let namespace: String?

    static func isValidRootElement(_ root: XML.Element) -> Bool {
      !(root is XML.Text) && !(root is XML.Comment) && XML.Element.isValidName(root.name)
    }

    public init(
      root: XML.Element,
      declaration: String = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>",
      namespace: String? = nil
    ) {
      precondition(
        Self.isValidRootElement(root),
        "XML.Document root must be a valid XML element, not XML.Text or XML.Comment"
      )
      self.root = root
      self.declaration = declaration
      self.namespace = namespace
    }

    public init(
      validatingRoot root: XML.Element,
      declaration: String = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>",
      namespace: String? = nil
    ) throws {
      guard Self.isValidRootElement(root) else {
        throw XMLValidationError.invalidRootNode
      }
      self.root = root
      self.declaration = declaration
      self.namespace = namespace
    }

    public func render() -> String {
      var hasRootXMLNS = false
      for (key, _) in root.attributes {
        if stringEquals(key, "xmlns") {
          hasRootXMLNS = true
          break
        }
      }
      let extra: [(String, String)]
      if let ns = namespace, !hasRootXMLNS {
        extra = [("xmlns", ns)]
      } else {
        extra = []
      }
      var lines: [String] = []
      if !stringIsEmpty(declaration) { lines.append(declaration) }
      lines.append(
        root.render(
          indent: 0,
          extraAttributes: extra,
          namespaceBindings: XML.Element.baseNamespaceBindings
        )
      )
      return stringJoin(lines, separator: "\n")
    }
  }
}
