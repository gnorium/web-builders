import EmbeddedSwiftUtilities
import WebTypes

extension DOM {
  #if SERVER
    /// Whether pages render indented, a child a line (`GNORIUM_HTML_PRETTY=1`,
    /// read once at the server's start), for reading the source: off, they
    /// render compact (user, 2026-11-15). The page draws the same either way.
    public nonisolated(unsafe) static var prettyHTML = false

    public class DocumentFragment: Node, @unchecked Sendable {
      public var children: [Node]
      public init(_ children: [Node]) {
        self.children = children
        super.init()
      }
      public override func render(indent: Int = 0) -> String {
        IconSprite.rendering { out in write(to: &out, indent: indent) }
      }
      /// Its children compact as an element's are (`Element.spaced`): a
      /// space only beside what flows inline.
      public override func write(to out: inout String, indent: Int) {
        for (index, node) in children.enumerated() {
          node.write(to: &out, indent: indent)
          guard index < children.count - 1 else { continue }
          if DOM.prettyHTML { out.append("\n") } else if Element.spaced(node, children[index + 1]) { out.append(" ") }
        }
      }
      public override var nodeType: HTML.NodeType { .documentFragmentNode }
    }
  #endif

  #if CLIENT
    public class DocumentFragment: Node, @unchecked Sendable {
      public var children: [Node]
      public init(_ children: [Node]) {
        self.children = children
        super.init()
      }
      public override init(id: Int32) {
        self.children = []
        super.init(id: id)
      }
      public override func render(indent: Int = 0) -> String {
        var result = StringBuffer()
        for (index, node) in children.enumerated() {
          result.append(node.render(indent: indent))
          if index < children.count - 1 { result.append("\n") }
        }
        return result.build()
      }
      public override var nodeType: HTML.NodeType { .documentFragmentNode }
    }
  #endif
}
