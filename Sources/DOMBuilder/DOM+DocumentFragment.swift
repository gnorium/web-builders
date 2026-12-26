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
      public override init(id: Int32) {
        self.children = []
        super.init(id: id)
      }
      public override func render(indent: Int = 0) -> String {
        IconSprite.rendering { out in write(to: &out, indent: indent) }
      }
      /// Its children compact as an element's are (`Element.spaced`): a
      /// space only beside what flows inline, unless enclosed in a packed or
      /// whitespace-preserving context (`<pre>`, `<textarea>`, inline/text).
      public override func write(to out: inout String, indent: Int) {
        write(to: &out, indent: indent, packed: false, preserveWhitespace: false)
      }
      public override func write(to out: inout String, indent: Int, packed: Bool) {
        write(to: &out, indent: indent, packed: packed, preserveWhitespace: packed)
      }
      override func write(to out: inout String, indent: Int, packed: Bool, preserveWhitespace: Bool) {
        if packed || preserveWhitespace {
          for node in children {
            let childPacked = (node is DocumentFragment) ? true : preserveWhitespace
            node.write(to: &out, indent: 0, packed: childPacked, preserveWhitespace: preserveWhitespace)
          }
          return
        }
        for (index, node) in children.enumerated() {
          node.write(to: &out, indent: indent, packed: false, preserveWhitespace: false)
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
        var bytes: [UInt8] = []
        appendRenderedHTML(self, to: &bytes)
        return String(decoding: bytes, as: UTF8.self)
      }
      public override var nodeType: HTML.NodeType { .documentFragmentNode }
    }
  #endif
}
