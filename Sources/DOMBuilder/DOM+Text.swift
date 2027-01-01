import EmbeddedSwiftUtilities
import WebTypes

extension DOM {
  open class Text: Node {
    public let content: String
    public let isRaw: Bool

    public init(_ content: String, isRaw: Bool = false) {
      self.content = content
      self.isRaw = isRaw
      super.init()
    }

    public override init(id: Int32) {
      self.content = ""
      self.isRaw = false
      super.init(id: id)
    }

    /// Effective text value serialized for this node: reads live browser text
    /// for hydrated client nodes (`id >= 0`), or stored `content` otherwise.
    internal final var effectiveText: String {
      #if CLIENT
        if id >= 0 {
          return DOM.Element.readNodeTextContent(id: id)
        }
      #endif
      return content
    }

    public override func render(indent: Int = 0) -> String {
      #if CLIENT
        if id >= 0 {
          return escapeHTMLTextContent(effectiveText)
        }
      #endif
      return isRaw ? content : escapeHTMLTextContent(content)
    }

    #if SERVER
      public override func write(to out: inout String, indent: Int) {
        if isRaw { out.append(content) } else { appendEscapedHTML(content, quotes: false, to: &out) }
      }
    #endif

    /// Structured child nodes when this text node represents an interpolated
    /// composition (such as `HTMLText` containing embedded elements). Returns
    /// `nil` for plain or opaque raw text nodes.
    open var structuredNodes: [DOM.Node]? { nil }

    public override var nodeType: HTML.NodeType { .textNode }
  }
}
