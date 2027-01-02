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

    private static func extraRootAttributes(
      for root: XML.Element,
      namespace: String?
    ) -> [(String, String)] {
      var hasRootXMLNS = false
      for (key, _) in root.attributes {
        if stringEquals(key, "xmlns") {
          hasRootXMLNS = true
          break
        }
      }
      if let ns = namespace, !hasRootXMLNS {
        return [("xmlns", ns)]
      }
      return []
    }

    public init(
      validatingRoot root: XML.Element,
      declaration: String = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>",
      namespace: String? = nil
    ) throws {
      guard !(root is XML.Text) && !(root is XML.Comment) else {
        throw XMLValidationError.invalidRootNode
      }
      let extra = Self.extraRootAttributes(for: root, namespace: namespace)
      var stack: [(element: XML.Element, extraAttributes: [(String, String)], inheritedNamespaces: [(String, String)])] = [
        (root, extra, XML.Element.baseNamespaceBindings)
      ]
      while let frame = stack.popLast() {
        let el = frame.element
        if el is XML.Text || el is XML.Comment {
          continue
        }
        let attrs = frame.extraAttributes.isEmpty
          ? el.attributes
          : el.attributes + frame.extraAttributes
        let bindings = try XML.Element.validateElementAndAttributes(
          name: el.name,
          attributes: attrs,
          inheritedNamespaces: frame.inheritedNamespaces
        )
        var childIdx = el.children.count - 1
        while childIdx >= 0 {
          let child = el.children[childIdx]
          if !(child is XML.Text) && !(child is XML.Comment) {
            stack.append((child, [], bindings))
          }
          childIdx -= 1
        }
      }
      self.root = root
      self.declaration = declaration
      self.namespace = namespace
    }

    public func render() -> String {
      let extra = Self.extraRootAttributes(for: root, namespace: namespace)
      var out = StringBuffer()
      if !stringIsEmpty(declaration) {
        out.append(declaration)
        out.append("\n")
      }
      root.appendRendered(
        to: &out,
        indent: 0,
        extraAttributes: extra,
        compact: false,
        preserveSpace: false,
        namespaceBindings: XML.Element.baseNamespaceBindings
      )
      return out.build()
    }
  }
}
