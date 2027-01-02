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
        var bridge = BridgeLiveDOMMutator()
        appendChild(child, using: &bridge)
      }
      public func remove() {
        node_remove(id)
      }
      public func insertBefore(_ newNode: Node, _ referenceNode: Node?) {
        var bridge = BridgeLiveDOMMutator()
        insertBefore(newNode, referenceNode, using: &bridge)
      }
    #endif

    #if !CLIENT
      internal final func appendChild<M: LiveDOMMutating>(_ child: Node, using bridge: inout M) {
        withUnsafeMutablePointer(to: &bridge) { ptr in
          var adapter = ActiveLiveDOMMutator(ptr)
          appendChild(child, using: &adapter)
        }
      }

      internal final func insertBefore<M: LiveDOMMutating>(
        _ newNode: Node,
        _ referenceNode: Node?,
        using bridge: inout M
      ) {
        withUnsafeMutablePointer(to: &bridge) { ptr in
          var adapter = ActiveLiveDOMMutator(ptr)
          insertBefore(newNode, referenceNode, using: &adapter)
        }
      }
    #endif

    @inline(__always)
    internal static func matchesNodeIdentity(_ lhs: Node, _ rhs: Node) -> Bool {
      if lhs.id >= 0 || rhs.id >= 0 {
        return lhs.id >= 0 && lhs.id == rhs.id
      }
      return lhs === rhs
    }

    internal final func appendChild(_ child: Node, using bridge: inout ActiveLiveDOMMutator) {
      if id < 0 {
        if let element = self as? Element {
          guard !Element.isHTMLVoidElement(tag: element.tag, ns: element.ns) else { return }
          if Element.isHTMLRCDATAElement(tag: element.tag, ns: element.ns) {
            let sanitized = Element.sanitizedRCDATAChildren([child])
            if !sanitized.isEmpty {
              element.children.append(contentsOf: sanitized)
            }
          } else {
            element.children.append(child)
          }
        } else if let fragment = self as? DocumentFragment {
          fragment.children.append(child)
        }
        return
      }
      let materialized = Self.materializeNode(child, using: &bridge)
      guard materialized.id >= 0 else { return }
      bridge.appendChild(id, materialized.id)
      if materialized.isTemporaryFragment {
        bridge.forgetIfDetached(materialized.id)
      }
    }

    internal final func insertBefore(
      _ newNode: Node,
      _ referenceNode: Node?,
      using bridge: inout ActiveLiveDOMMutator
    ) {
      if id < 0 {
        if let element = self as? Element {
          guard !Element.isHTMLVoidElement(tag: element.tag, ns: element.ns) else { return }
          let toInsert: [Node]
          if Element.isHTMLRCDATAElement(tag: element.tag, ns: element.ns) {
            toInsert = Element.sanitizedRCDATAChildren([newNode])
            guard !toInsert.isEmpty else { return }
          } else {
            toInsert = [newNode]
          }
          if let ref = referenceNode {
            for index in 0..<element.children.count
              where Self.matchesNodeIdentity(element.children[index], ref)
            {
              element.children.insert(contentsOf: toInsert, at: index)
              return
            }
          } else {
            element.children.append(contentsOf: toInsert)
          }
        } else if let fragment = self as? DocumentFragment {
          if let ref = referenceNode {
            for index in 0..<fragment.children.count
              where Self.matchesNodeIdentity(fragment.children[index], ref)
            {
              fragment.children.insert(newNode, at: index)
              return
            }
          } else {
            fragment.children.append(newNode)
          }
        }
        return
      }

      // Reserve -1 exclusively for an intentionally absent (`nil`) reference.
      // A non-nil virtual reference (`id < 0`) cannot exist in the live parent;
      // report it with sentinel -2 before materializing `newNode`.
      let referenceID: Int32
      if let ref = referenceNode {
        if ref.id < 0 {
          bridge.insertBefore(id, -1, -2)
          return
        }
        referenceID = ref.id
      } else {
        referenceID = -1
      }

      let materialized = Self.materializeNode(newNode, using: &bridge)
      guard materialized.id >= 0 else { return }
      bridge.insertBefore(id, materialized.id, referenceID)
      if materialized.isTemporaryFragment {
        bridge.forgetIfDetached(materialized.id)
      }
    }

    internal static func createLiveElement(
      _ element: Element,
      using bridge: inout ActiveLiveDOMMutator
    ) -> Int32 {
      guard Element.isValidTagName(element.tag, ns: element.ns) else { return -1 }
      let elementID: Int32
      switch element.ns {
      case .html:
        elementID = bridge.createElement(element.tag)
      case .svg:
        elementID = bridge.createElementNS("http://www.w3.org/2000/svg", element.tag)
      case .mathml:
        elementID = bridge.createElementNS("http://www.w3.org/1998/Math/MathML", element.tag)
      }
      guard elementID >= 0 else { return -1 }
      for (key, value) in Element.normalizedAttributes(element.attributes, ns: element.ns) {
        guard Element.isValidAttributeName(key) else { continue }
        if let attrNS = Element.foreignAttributeNamespaceURI(for: key, ns: element.ns) {
          bridge.setAttributeNS(elementID, attrNS, key, value)
        } else {
          bridge.setAttribute(elementID, key, value)
        }
      }
      return elementID
    }

    private enum MaterializeFrame {
      case node(parentID: Int32, node: Node, packed: Bool, preserveWhitespace: Bool)
      case space(parentID: Int32)
    }

    private static func pushMaterializedChildren(
      into parentID: Int32,
      children: [Node],
      parentPacked: Bool,
      parentPreserveWhitespace: Bool,
      containerInline: Bool,
      containerPreservesWhitespace: Bool,
      stack: inout [MaterializeFrame]
    ) {
      let layout = Element.resolveChildLayout(
        children: children,
        parentPacked: parentPacked,
        parentPreserveWhitespace: parentPreserveWhitespace,
        containerInline: containerInline,
        containerPreservesWhitespace: containerPreservesWhitespace
      )
      var idx = layout.flatChildren.count - 1
      while idx >= 0 {
        let child = layout.flatChildren[idx]
        stack.append(
          .node(
            parentID: parentID,
            node: child,
            packed: layout.childPreserveWhitespace,
            preserveWhitespace: layout.childPreserveWhitespace
          )
        )
        if layout.insertSpaces && idx > 0 && Element.spaced(layout.flatChildren[idx - 1], child) {
          stack.append(.space(parentID: parentID))
        }
        idx -= 1
      }
    }

    private static func drainMaterializationStack(
      _ stack: inout [MaterializeFrame],
      using bridge: inout ActiveLiveDOMMutator
    ) {
      while let frame = stack.popLast() {
        switch frame {
        case .space(let parentID):
          let spaceID = bridge.createTextNode(" ")
          if spaceID >= 0 {
            bridge.appendChild(parentID, spaceID)
          }
        case .node(let parentID, let child, let parentPacked, let parentPreserve):
          if child.id >= 0 {
            bridge.appendChild(parentID, child.id)
          } else if let fragment = child as? DocumentFragment {
            pushMaterializedChildren(
              into: parentID,
              children: fragment.children,
              parentPacked: parentPacked,
              parentPreserveWhitespace: parentPreserve,
              containerInline: false,
              containerPreservesWhitespace: false,
              stack: &stack
            )
          } else if let text = child as? Text {
            if let structured = text.structuredNodes {
              var j = structured.count - 1
              while j >= 0 {
                stack.append(
                  .node(
                    parentID: parentID,
                    node: structured[j],
                    packed: parentPreserve,
                    preserveWhitespace: parentPreserve
                  )
                )
                j -= 1
              }
            } else {
              let textID = bridge.createTextNode(text.content)
              if textID >= 0 {
                bridge.appendChild(parentID, textID)
              }
            }
          } else if let element = child as? Element {
            let elementID = createLiveElement(element, using: &bridge)
            guard elementID >= 0 else { continue }
            bridge.appendChild(parentID, elementID)
            if !Element.isHTMLVoidElement(tag: element.tag, ns: element.ns) {
              let childParentID: Int32
              if Element.isHTMLTemplateElement(tag: element.tag, ns: element.ns) {
                childParentID = bridge.templateContent(elementID)
              } else {
                childParentID = elementID
              }
              guard childParentID >= 0 else { continue }
              pushMaterializedChildren(
                into: childParentID,
                children: element.children,
                parentPacked: parentPacked,
                parentPreserveWhitespace: parentPreserve,
                containerInline: element.inline,
                containerPreservesWhitespace: Element.isWhitespacePreservingHTMLTag(
                  element.tag, ns: element.ns
                ),
                stack: &stack
              )
            }
          }
        }
      }
    }

    internal static func populateMaterializedChildren(
      into rootID: Int32,
      children: [Node],
      packed: Bool = false,
      preserveWhitespace: Bool = false,
      containerInline: Bool = false,
      containerPreservesWhitespace: Bool = false,
      using bridge: inout ActiveLiveDOMMutator
    ) {
      var stack: [MaterializeFrame] = []
      stack.reserveCapacity(children.count)
      pushMaterializedChildren(
        into: rootID,
        children: children,
        parentPacked: packed,
        parentPreserveWhitespace: preserveWhitespace,
        containerInline: containerInline,
        containerPreservesWhitespace: containerPreservesWhitespace,
        stack: &stack
      )
      drainMaterializationStack(&stack, using: &bridge)
    }

    internal static func materializeNode(
      _ node: Node,
      using bridge: inout ActiveLiveDOMMutator
    ) -> (id: Int32, isTemporaryFragment: Bool) {
      if node.id >= 0 {
        return (node.id, false)
      }
      if let text = node as? Text {
        if let structured = text.structuredNodes {
          let fragID = bridge.createDocumentFragment()
          guard fragID >= 0 else { return (-1, false) }
          var stack: [MaterializeFrame] = []
          stack.reserveCapacity(structured.count)
          var j = structured.count - 1
          while j >= 0 {
            stack.append(.node(parentID: fragID, node: structured[j], packed: false, preserveWhitespace: false))
            j -= 1
          }
          drainMaterializationStack(&stack, using: &bridge)
          return (fragID, true)
        }
        return (bridge.createTextNode(text.content), false)
      }
      if let element = node as? Element {
        let elementID = createLiveElement(element, using: &bridge)
        guard elementID >= 0 else { return (-1, false) }
        if !Element.isHTMLVoidElement(tag: element.tag, ns: element.ns) {
          let childParentID: Int32
          if Element.isHTMLTemplateElement(tag: element.tag, ns: element.ns) {
            childParentID = bridge.templateContent(elementID)
          } else {
            childParentID = elementID
          }
          if childParentID >= 0 {
            populateMaterializedChildren(
              into: childParentID,
              children: element.children,
              packed: false,
              preserveWhitespace: false,
              containerInline: element.inline,
              containerPreservesWhitespace: Element.isWhitespacePreservingHTMLTag(
                element.tag, ns: element.ns
              ),
              using: &bridge
            )
          }
        }
        return (elementID, false)
      }
      if let fragment = node as? DocumentFragment {
        let fragID = bridge.createDocumentFragment()
        guard fragID >= 0 else { return (-1, false) }
        populateMaterializedChildren(
          into: fragID,
          children: fragment.children,
          packed: false,
          preserveWhitespace: false,
          containerInline: false,
          containerPreservesWhitespace: false,
          using: &bridge
        )
        return (fragID, true)
      }
      return (-1, false)
    }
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

    #if CLIENT
      public var target: String {
        guard id >= 0 else { return "" }
        return readBridgeString(initialCapacity: 64) { dom_processingInstructionTarget(id, $0, $1) } ?? ""
      }

      public var data: String {
        guard id >= 0 else { return "" }
        return readBridgeString(initialCapacity: 256) { dom_processingInstructionData(id, $0, $1) } ?? ""
      }

      public override func render(indent: Int = 0) -> String {
        guard id >= 0 else { return "" }
        var bytes: [UInt8] = []
        appendRenderedLiveNode(id: id, reader: BridgeLiveDOMReader(), to: &bytes)
        return String(decoding: bytes, as: UTF8.self)
      }
    #endif
  }

  open class CDATASection: Node {
    public override var nodeType: HTML.NodeType { .cdataSectionNode }

    #if CLIENT
      public override func render(indent: Int = 0) -> String {
        guard id >= 0 else { return "" }
        return escapeHTMLTextContent(DOM.Element.readNodeTextContent(id: id))
      }
    #endif
  }
}

internal protocol LiveDOMMutating {
  mutating func createElement(_ tag: String) -> Int32
  mutating func createElementNS(_ namespaceURI: String, _ tag: String) -> Int32
  mutating func createTextNode(_ content: String) -> Int32
  mutating func createDocumentFragment() -> Int32
  mutating func templateContent(_ elementID: Int32) -> Int32
  mutating func setAttribute(_ elementID: Int32, _ name: String, _ value: String)
  mutating func setAttributeNS(
    _ elementID: Int32, _ namespaceURI: String, _ qualifiedName: String, _ value: String
  )
  mutating func appendChild(_ parentID: Int32, _ childID: Int32)
  mutating func insertBefore(_ parentID: Int32, _ newChildID: Int32, _ referenceID: Int32)
  mutating func forgetIfDetached(_ nodeID: Int32)
}

#if !CLIENT
  internal struct ActiveLiveDOMMutator: LiveDOMMutating {
    private let createElementFn: (String) -> Int32
    private let createElementNSFn: (String, String) -> Int32
    private let createTextNodeFn: (String) -> Int32
    private let createDocumentFragmentFn: () -> Int32
    private let templateContentFn: (Int32) -> Int32
    private let setAttributeFn: (Int32, String, String) -> Void
    private let setAttributeNSFn: (Int32, String, String, String) -> Void
    private let appendChildFn: (Int32, Int32) -> Void
    private let insertBeforeFn: (Int32, Int32, Int32) -> Void
    private let forgetIfDetachedFn: (Int32) -> Void

    init<M: LiveDOMMutating>(_ ptr: UnsafeMutablePointer<M>) {
      self.createElementFn = { ptr.pointee.createElement($0) }
      self.createElementNSFn = { ptr.pointee.createElementNS($0, $1) }
      self.createTextNodeFn = { ptr.pointee.createTextNode($0) }
      self.createDocumentFragmentFn = { ptr.pointee.createDocumentFragment() }
      self.templateContentFn = { ptr.pointee.templateContent($0) }
      self.setAttributeFn = { ptr.pointee.setAttribute($0, $1, $2) }
      self.setAttributeNSFn = { ptr.pointee.setAttributeNS($0, $1, $2, $3) }
      self.appendChildFn = { ptr.pointee.appendChild($0, $1) }
      self.insertBeforeFn = { ptr.pointee.insertBefore($0, $1, $2) }
      self.forgetIfDetachedFn = { ptr.pointee.forgetIfDetached($0) }
    }

    mutating func createElement(_ tag: String) -> Int32 { createElementFn(tag) }
    mutating func createElementNS(_ namespaceURI: String, _ tag: String) -> Int32 {
      createElementNSFn(namespaceURI, tag)
    }
    mutating func createTextNode(_ content: String) -> Int32 { createTextNodeFn(content) }
    mutating func createDocumentFragment() -> Int32 { createDocumentFragmentFn() }
    mutating func templateContent(_ elementID: Int32) -> Int32 { templateContentFn(elementID) }
    mutating func setAttribute(_ elementID: Int32, _ name: String, _ value: String) {
      setAttributeFn(elementID, name, value)
    }
    mutating func setAttributeNS(
      _ elementID: Int32, _ namespaceURI: String, _ qualifiedName: String, _ value: String
    ) {
      setAttributeNSFn(elementID, namespaceURI, qualifiedName, value)
    }
    mutating func appendChild(_ parentID: Int32, _ childID: Int32) { appendChildFn(parentID, childID) }
    mutating func insertBefore(_ parentID: Int32, _ newChildID: Int32, _ referenceID: Int32) {
      insertBeforeFn(parentID, newChildID, referenceID)
    }
    mutating func forgetIfDetached(_ nodeID: Int32) { forgetIfDetachedFn(nodeID) }
  }
#endif

#if CLIENT
  internal typealias ActiveLiveDOMMutator = BridgeLiveDOMMutator
  internal struct BridgeLiveDOMMutator: LiveDOMMutating {
    mutating func createElement(_ tag: String) -> Int32 {
      var buffer = Array(tag.utf8)
      buffer.append(0)
      return buffer.withUnsafeBufferPointer { ptr in
        ptr.baseAddress!.withMemoryRebound(to: CChar.self, capacity: buffer.count) { cPtr in
          dom_createElement(cPtr, Int32(buffer.count - 1))
        }
      }
    }

    mutating func createElementNS(_ namespaceURI: String, _ tag: String) -> Int32 {
      var nsBuffer = Array(namespaceURI.utf8)
      nsBuffer.append(0)
      var tagBuffer = Array(tag.utf8)
      tagBuffer.append(0)
      return nsBuffer.withUnsafeBufferPointer { nsPtr in
        nsPtr.baseAddress!.withMemoryRebound(to: CChar.self, capacity: nsBuffer.count) { nsCPtr in
          tagBuffer.withUnsafeBufferPointer { tagPtr in
            tagPtr.baseAddress!.withMemoryRebound(to: CChar.self, capacity: tagBuffer.count) { tagCPtr in
              dom_createElementNS(
                nsCPtr, Int32(nsBuffer.count - 1),
                tagCPtr, Int32(tagBuffer.count - 1)
              )
            }
          }
        }
      }
    }

    mutating func createTextNode(_ content: String) -> Int32 {
      var buffer = Array(content.utf8)
      buffer.append(0)
      return buffer.withUnsafeBufferPointer { ptr in
        ptr.baseAddress!.withMemoryRebound(to: CChar.self, capacity: buffer.count) { cPtr in
          dom_createTextNode(cPtr, Int32(buffer.count - 1))
        }
      }
    }

    mutating func createDocumentFragment() -> Int32 {
      dom_createDocumentFragment()
    }

    mutating func templateContent(_ elementID: Int32) -> Int32 {
      dom_templateContent(elementID)
    }

    mutating func setAttribute(_ elementID: Int32, _ name: String, _ value: String) {
      var nameBuffer = Array(name.utf8)
      nameBuffer.append(0)
      var valueBuffer = Array(value.utf8)
      valueBuffer.append(0)
      nameBuffer.withUnsafeBufferPointer { namePtr in
        namePtr.baseAddress!.withMemoryRebound(to: CChar.self, capacity: nameBuffer.count) { nameCPtr in
          valueBuffer.withUnsafeBufferPointer { valuePtr in
            valuePtr.baseAddress!.withMemoryRebound(to: CChar.self, capacity: valueBuffer.count) { valueCPtr in
              element_setAttribute(
                elementID,
                nameCPtr, Int32(nameBuffer.count - 1),
                valueCPtr, Int32(valueBuffer.count - 1)
              )
            }
          }
        }
      }
    }

    mutating func setAttributeNS(
      _ elementID: Int32, _ namespaceURI: String, _ qualifiedName: String, _ value: String
    ) {
      var nsBuffer = Array(namespaceURI.utf8)
      nsBuffer.append(0)
      var nameBuffer = Array(qualifiedName.utf8)
      nameBuffer.append(0)
      var valueBuffer = Array(value.utf8)
      valueBuffer.append(0)
      nsBuffer.withUnsafeBufferPointer { nsPtr in
        nsPtr.baseAddress!.withMemoryRebound(to: CChar.self, capacity: nsBuffer.count) { nsCPtr in
          nameBuffer.withUnsafeBufferPointer { namePtr in
            namePtr.baseAddress!.withMemoryRebound(to: CChar.self, capacity: nameBuffer.count) { nameCPtr in
              valueBuffer.withUnsafeBufferPointer { valuePtr in
                valuePtr.baseAddress!.withMemoryRebound(to: CChar.self, capacity: valueBuffer.count) { valueCPtr in
                  element_setAttributeNS(
                    elementID,
                    nsCPtr, Int32(nsBuffer.count - 1),
                    nameCPtr, Int32(nameBuffer.count - 1),
                    valueCPtr, Int32(valueBuffer.count - 1)
                  )
                }
              }
            }
          }
        }
      }
    }

    mutating func appendChild(_ parentID: Int32, _ childID: Int32) {
      node_appendChild(parentID, childID)
    }

    mutating func insertBefore(_ parentID: Int32, _ newChildID: Int32, _ referenceID: Int32) {
      node_insertBefore(parentID, newChildID, referenceID)
    }

    mutating func forgetIfDetached(_ nodeID: Int32) {
      dom_forgetIfDetached(nodeID)
    }
  }

  @_extern(wasm, module: "env", name: "document_createElement")
  func dom_createElement(_ tagPointer: UnsafePointer<CChar>, _ tagLen: Int32) -> Int32

  @_extern(wasm, module: "env", name: "document_createElementNS")
  func dom_createElementNS(
    _ nsPointer: UnsafePointer<CChar>, _ nsLen: Int32,
    _ tagPointer: UnsafePointer<CChar>, _ tagLen: Int32
  ) -> Int32

  @_extern(wasm, module: "env", name: "document_createTextNode")
  func dom_createTextNode(_ textPointer: UnsafePointer<CChar>, _ textLen: Int32) -> Int32

  @_extern(wasm, module: "env", name: "document_createDocumentFragment")
  func dom_createDocumentFragment() -> Int32

  @_extern(wasm, module: "env", name: "template_content")
  func dom_templateContent(_ elementID: Int32) -> Int32

  @_extern(wasm, module: "env", name: "node_forgetIfDetached")
  func dom_forgetIfDetached(_ nodeID: Int32)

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
