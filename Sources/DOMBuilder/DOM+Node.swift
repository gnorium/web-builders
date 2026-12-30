import EmbeddedSwiftUtilities
import WebTypes

extension DOM {
  public struct RenderedSnapshot: Sendable, Equatable {
    public let html: String

    public init(_ node: DOM.Node, indent: Int = 0) {
      self.html = node.render(indent: indent)
    }

    public static func == (lhs: RenderedSnapshot, rhs: RenderedSnapshot) -> Bool {
      stringEquals(lhs.html, rhs.html)
    }
  }

  open class Node: DOMNodeConvertible, CustomStringConvertible {
    public var description: String {
      return render()
    }
    public static func fragment(@DOMBuilder _ content: () -> [DOM.Node]) -> DocumentFragment {
      DocumentFragment(content())
    }

    public static func fragment(_ content: [Node]) -> DocumentFragment {
      DocumentFragment(content)
    }

    public static func text(_ content: String, isRaw: Bool = false) -> Text {
      Text(content, isRaw: isRaw)
    }

    public func build() -> DOM.Node { self }
    public let id: Int32

    public init() {
      self.id = -1
    }

    public init(id: Int32) {
      self.id = id
    }

    open func render(indent: Int = 0) -> String { "" }

    #if SERVER
      /// Appends what `render(indent:)` returns to `out`. A page renders into
      /// one buffer this way: returning a String from every element and
      /// concatenating it into its parent's copied each subtree once per
      /// level above it, and each sibling list once per sibling.
      open func write(to out: inout String, indent: Int) {
        out.append(render(indent: indent))
      }

      /// Appends rendered HTML to `out` while propagating packed /
      /// whitespace-preserving context transparently through composition
      /// boundaries such as `DOM.DocumentFragment`.
      open func write(to out: inout String, indent: Int, packed: Bool) {
        write(to: &out, indent: indent)
      }

      internal func write(to out: inout String, indent: Int, packed: Bool, preserveWhitespace: Bool) {
        write(to: &out, indent: indent, packed: packed || preserveWhitespace)
      }
    #endif

    open var nodeType: HTML.NodeType {
      #if CLIENT
        if id >= 0 {
          return HTML.NodeType(rawValue: Int(dom_nodeType(id))) ?? .textNode
        }
      #endif
      return .textNode
    }

    public nonisolated(unsafe) static var elementFactory: (@Sendable (Int32) -> DOM.Element)? = nil

    public static func bridgedElement(id: Int32) -> DOM.Element? {
      guard id >= 0 else { return nil }
      if let factory = elementFactory { return factory(id) }
      return DOM.Element(id: id)
    }

    public static func bridged(nodeType: Int32, id: Int32) -> DOM.Node? {
      guard id >= 0 else { return nil }
      switch nodeType {
      case 1: return bridgedElement(id: id)
      case 3: return DOM.Text(id: id)
      case 4: return DOM.CDATASection(id: id)
      case 7: return DOM.ProcessingInstruction(id: id)
      case 8: return DOM.Comment(id: id)
      case 9: return DOM.DocumentNode(id: id)
      case 10: return DOM.DocumentType(id: id)
      case 11: return DOM.DocumentFragment(id: id)
      default: return DOM.Node(id: id)
      }
    }

    #if CLIENT
      public static func bridged(id: Int32) -> DOM.Node? {
        guard id >= 0 else { return nil }
        return bridged(nodeType: dom_nodeType(id), id: id)
      }

      public var parentNode: Node? {
        DOM.Node.bridged(id: dom_parentNode(id))
      }
      public var parentElement: Element? {
        DOM.Node.bridgedElement(id: node_parentElement(id))
      }
      public func contains(_ other: Node) -> Bool {
        return node_contains(id, other.id) != 0
      }
      public func appendChild(_ child: Node) {
        node_appendChild(id, child.id)
      }
      public func remove() {
        node_remove(id)
      }
      public func insertBefore(_ newNode: Node, _ referenceNode: Node?) {
        node_insertBefore(id, newNode.id, referenceNode?.id ?? -1)
      }
    #endif
  }

  open class Comment: Node {
    public override var nodeType: HTML.NodeType { .commentNode }

    /// Separate every adjacent pair of hyphens, including pairs exposed
    /// by stripping NULs, and protect both comment delimiters.
    public static func sanitizeHTMLComment(_ content: String) -> String {
      var bytes: [UInt8] = []
      bytes.reserveCapacity(content.utf8.count)
      for byte in content.utf8 where byte != 0 {
        if byte == 0x2D, bytes.last == 0x2D { bytes.append(0x20) }
        if byte == 0x3E, bytes.isEmpty || (bytes.count == 1 && bytes[0] == 0x2D) {
          bytes.insert(0x20, at: 0)
        }
        bytes.append(byte)
      }
      if bytes.last == 0x2D { bytes.append(0x20) }
      return String(decoding: bytes, as: UTF8.self)
    }

    #if CLIENT
      public override func render(indent: Int = 0) -> String {
        guard id >= 0 else { return "" }
        let content = DOM.Element.readNodeTextContent(id: id)
        var bytes: [UInt8] = [60, 33, 45, 45]
        bytes.append(contentsOf: Self.sanitizeHTMLComment(content).utf8)
        bytes.append(contentsOf: [45, 45, 62])
        return String(decoding: bytes, as: UTF8.self)
      }
    #endif
  }

  open class DocumentNode: Node {
    public override var nodeType: HTML.NodeType { .documentNode }
  }

  open class DocumentType: Node {
    public override var nodeType: HTML.NodeType { .documentTypeNode }
  }

  open class ProcessingInstruction: Node {
    public override var nodeType: HTML.NodeType { .processingInstructionNode }
  }

  open class CDATASection: Node {
    public override var nodeType: HTML.NodeType { .cdataSectionNode }
  }
}

#if CLIENT
  @_extern(wasm, module: "env", name: "node_nodeType")
  func dom_nodeType(_ nodeID: Int32) -> Int32

  @_extern(wasm, module: "env", name: "node_parentNode")
  func dom_parentNode(_ nodeID: Int32) -> Int32

  @_extern(wasm, module: "env", name: "element_insertBefore")
  func node_insertBefore(_ parentID: Int32, _ childID: Int32, _ referenceID: Int32)

  @_extern(wasm, module: "env", name: "element_parentElement")
  func node_parentElement(_ elementID: Int32) -> Int32

  @_extern(wasm, module: "env", name: "element_contains")
  func node_contains(_ parentID: Int32, _ childID: Int32) -> Int32

  @_extern(wasm, module: "env", name: "element_appendChild")
  func node_appendChild(_ parentID: Int32, _ childID: Int32)

  @_extern(wasm, module: "env", name: "element_remove")
  func node_remove(_ elementID: Int32)

  // Embedded Swift WASI (`wasm32-unknown-wasip1`) executes strictly single-threaded
  // on the browser main thread. Multi-threaded server/host builds (`#if !CLIENT`)
  // keep `DOM.Node` non-`Sendable` so request handlers cannot share mutable trees.
  extension DOM.Node: @unchecked Sendable {}
#endif
