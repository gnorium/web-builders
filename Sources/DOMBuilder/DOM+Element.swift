import EmbeddedSwiftUtilities
import WebTypes

extension DOM {
  open class Element: Node, @unchecked Sendable {
    public let ns: DOM.Namespace
    public let tag: String
    public var attributes: [(String, String)]
    public var children: [Node]
    public let selfClosing: Bool
    public let inline: Bool
    #if SERVER
      /// Pre-registered static icon symbol (`id`, `viewBox`, `shapes`). When set
      /// on an `<svg>` element rendered under an active `IconSprite` (unless
      /// opted out via `data-sprite="false"`), serialization registers this
      /// symbol in O(1) and emits `<use href="#...">` without traversing children
      /// or computing an FNV-1a hash.
      public var staticSpriteSymbol: (id: String, viewBox: String, shapes: String)? = nil
    #endif

    public init(
      ns: DOM.Namespace,
      tag: String,
      attributes: [(String, String)] = [],
      children: [Node] = [],
      selfClosing: Bool = false,
      inline: Bool = false
    ) {
      self.ns = ns
      self.tag = tag
      self.attributes = attributes
      self.children = children
      self.selfClosing = selfClosing
      self.inline = inline
      super.init()
    }

    public override init(id: Int32) {
      self.ns = .html
      self.tag = ""
      self.attributes = []
      self.children = []
      self.selfClosing = false
      self.inline = false
      super.init(id: id)
    }

    /// Attaches a pre-registered static SVG sprite symbol on the server so
    /// repeated icon renders skip child geometry traversal and FNV-1a hashing.
    /// No-op on `CLIENT` (zero WASM overhead).
    @discardableResult
    public func spriteSymbol(id: String, viewBox: String, shapes: String) -> Self {
      #if SERVER
        staticSpriteSymbol = (id: id, viewBox: viewBox, shapes: shapes)
      #endif
      return self
    }

    #if SERVER
    public override func render(indent: Int = 0) -> String {
      let hint = tag == "html" ? 32_768 : (tag == "body" ? 16_384 : 0)
      return IconSprite.rendering(initialCapacity: hint) { out in write(to: &out, indent: indent) }
    }

    /// `render(indent:)`, appended to `out`: the same bytes, without building
    /// a String per element (`Node.write(to:indent:)`).
    public override func write(to out: inout String, indent: Int) {
      write(to: &out, indent: indent, packed: false, preserveWhitespace: false)
    }

    public override func write(to out: inout String, indent: Int, packed: Bool) {
      write(to: &out, indent: indent, packed: packed, preserveWhitespace: packed)
    }

    override func write(to out: inout String, indent: Int, packed: Bool, preserveWhitespace: Bool) {
      if selfClosing {
        out.append("<"); out.append(tag); writeAttributes(to: &out); out.append("/>")
        return
      }
      // Compact (user, 2026-11-15): no indentation or line breaks, which
      // were 4 in 10 of a revision page's nodes. A space stays between two
      // children where either flows inline (`isPhrasing`): there it is the
      // gap between words a reader sees ("madhavik submitted …"); between
      // blocks, and in an SVG, whitespace draws nothing and is dropped.
      // An inline element, or one holding text, ran its children together
      // as written, and still does.
      let preserves = preserveWhitespace || tag == "textarea" || tag == "pre"
      let isPacked = packed || preserves || inline || Self.containsDirectText(children)
      // A static icon: its shapes once, as the page's symbol (`IconSprite`).
      if tag == "svg", let sprite = IconSprite.current {
        if let sym = staticSpriteSymbol, !IconSprite.optsOut(self) {
          sprite.register(id: sym.id, viewBox: sym.viewBox, shapes: sym.shapes)
          out.append("<svg"); writeAttributes(to: &out); out.append("><use href=\"#")
          appendEscapedHTML(sym.id, quotes: true, to: &out)
          out.append("\"></use></svg>")
          return
        }
        if IconSprite.spritable(self) {
          var shapes = ""
          shapes.reserveCapacity(256)
          for child in children {
            child.write(to: &shapes, indent: 0, packed: false, preserveWhitespace: false)
          }
          let id = sprite.id(viewBox: attributes.first { $0.0 == "viewBox" }?.1 ?? "", shapes: shapes)
          out.append("<svg"); writeAttributes(to: &out); out.append("><use href=\"#")
          appendEscapedHTML(id, quotes: true, to: &out)
          out.append("\"></use></svg>")
          return
        }
      }
      if DOM.prettyHTML, !isPacked, !children.isEmpty {
        writePretty(to: &out, indent: indent)
        return
      }
      out.append("<"); out.append(tag); writeAttributes(to: &out); out.append(">")
      // HTML5 strips a single leading newline immediately after `<textarea>` or `<pre>`
      // during parsing; emit an extra LF when the content begins with LF or CR.
      if (tag == "textarea" || tag == "pre"), Self.startsWithNewline(children) {
        out.append("\n")
      }
      if tag == "svg", children.isEmpty, let sym = staticSpriteSymbol {
        out.append(sym.shapes)
      } else if tag == "body", let sprite = IconSprite.current {
        var bodyContent = ""
        bodyContent.reserveCapacity(min(max(4096, children.count * 256), 65_536))
        for (index, child) in children.enumerated() {
          if !isPacked, index > 0, Self.spaced(children[index - 1], child) { bodyContent.append(" ") }
          let childPacked = (child is DocumentFragment) ? isPacked : preserves
          child.write(to: &bodyContent, indent: 0, packed: childPacked, preserveWhitespace: preserves)
        }
        out.reserveCapacity(out.utf8.count + sprite.estimatedPendingBytes + bodyContent.utf8.count + 8)
        sprite.writeRest(to: &out)
        out.append(bodyContent)
      } else {
        for (index, child) in children.enumerated() {
          if !isPacked, index > 0, Self.spaced(children[index - 1], child) { out.append(" ") }
          let childPacked = (child is DocumentFragment) ? isPacked : preserves
          child.write(to: &out, indent: 0, packed: childPacked, preserveWhitespace: preserves)
        }
      }
      out.append("</"); out.append(tag); out.append(">")
    }

    /// `DOM.prettyHTML`'s form: each element child on its own line, indented
    /// two spaces a level, as the source reads best (a child that renders
    /// nothing takes no line).
    private func writePretty(to out: inout String, indent: Int) {
      for _ in 0..<max(indent, 0) { out.append("  ") }
      out.append("<"); out.append(tag); writeAttributes(to: &out); out.append(">")
      var written = 0
      if tag == "body", let sprite = IconSprite.current {
        var bodyContent = ""
        bodyContent.reserveCapacity(min(max(4096, children.count * 256), 65_536))
        for child in children {
          bodyContent.append("\n")
          let before = bodyContent.utf8.count
          child.write(to: &bodyContent, indent: indent + 1)
          if bodyContent.utf8.count == before { bodyContent.unicodeScalars.removeLast() } else { written += 1 }
        }
        out.reserveCapacity(
          out.utf8.count + sprite.estimatedPendingBytes + bodyContent.utf8.count + max(indent + 1, 0) * 2 + 16)
        if sprite.hasPending {
          out.append("\n")
          for _ in 0..<max(indent + 1, 0) { out.append("  ") }
          sprite.writeRest(to: &out)
          written += 1
        }
        out.append(bodyContent)
      } else {
        for child in children {
          out.append("\n")
          let before = out.utf8.count
          child.write(to: &out, indent: indent + 1)
          if out.utf8.count == before { out.unicodeScalars.removeLast() } else { written += 1 }
        }
      }
      if written > 0 {
        out.append("\n")
        for _ in 0..<max(indent, 0) { out.append("  ") }
      }
      out.append("</"); out.append(tag); out.append(">")
    }

    /// The tags that flow inline by default (HTML's phrasing content):
    /// whitespace beside one is a visible space.
    static let phrasing: Set<String> = [
      "a", "abbr", "b", "bdi", "bdo", "br", "button", "cite", "code", "data", "dfn", "em", "i", "img", "input",
      "kbd", "label", "mark", "meter", "output", "progress", "q", "s", "samp", "select", "small", "span", "strong",
      "sub", "sup", "svg", "textarea", "time", "u", "var", "wbr",
    ]

    static func isPhrasing(_ node: Node) -> Bool {
      if let element = node as? Element { return phrasing.contains(element.tag) }
      return node is Text || node is DocumentFragment
    }

    /// Whether the two siblings keep a space between them, as the line
    /// break the renderer wrote between them made one.
    static func spaced(_ a: Node, _ b: Node) -> Bool {
      isPhrasing(a) || isPhrasing(b)
    }

    private func writeAttributes(to out: inout String) {
      for attr in attributes {
        out.append(" "); out.append(attr.0); out.append("=\"")
        appendEscapedHTML(attr.1, quotes: true, to: &out)
        out.append("\"")
      }
    }
    #endif

    #if CLIENT
    public override func render(indent: Int = 0) -> String {
      var bytes: [UInt8] = []
      appendRenderedHTML(self, to: &bytes)
      return String(decoding: bytes, as: UTF8.self)
    }

    /// The tags that flow inline by default (HTML's phrasing content), matching
    /// `#if SERVER`'s `phrasing` set without `Set<String>` / `String.==`.
    private static func isPhrasingTag(_ tag: String) -> Bool {
      guard let first = tag.utf8.first else { return false }
      switch first {
      case 97:  // 'a'
        return stringEquals(tag, "a") || stringEquals(tag, "abbr")
      case 98:  // 'b'
        return stringEquals(tag, "b") || stringEquals(tag, "bdi") || stringEquals(tag, "bdo")
          || stringEquals(tag, "br") || stringEquals(tag, "button")
      case 99:  // 'c'
        return stringEquals(tag, "cite") || stringEquals(tag, "code")
      case 100:  // 'd'
        return stringEquals(tag, "data") || stringEquals(tag, "dfn")
      case 101:  // 'e'
        return stringEquals(tag, "em")
      case 105:  // 'i'
        return stringEquals(tag, "i") || stringEquals(tag, "img") || stringEquals(tag, "input")
      case 107:  // 'k'
        return stringEquals(tag, "kbd")
      case 108:  // 'l'
        return stringEquals(tag, "label")
      case 109:  // 'm'
        return stringEquals(tag, "mark") || stringEquals(tag, "meter")
      case 111:  // 'o'
        return stringEquals(tag, "output")
      case 112:  // 'p'
        return stringEquals(tag, "progress")
      case 113:  // 'q'
        return stringEquals(tag, "q")
      case 115:  // 's'
        return stringEquals(tag, "s") || stringEquals(tag, "samp") || stringEquals(tag, "select")
          || stringEquals(tag, "small") || stringEquals(tag, "span") || stringEquals(tag, "strong")
          || stringEquals(tag, "sub") || stringEquals(tag, "sup") || stringEquals(tag, "svg")
      case 116:  // 't'
        return stringEquals(tag, "textarea") || stringEquals(tag, "time")
      case 117:  // 'u'
        return stringEquals(tag, "u")
      case 118:  // 'v'
        return stringEquals(tag, "var")
      case 119:  // 'w'
        return stringEquals(tag, "wbr")
      default:
        return false
      }
    }

    /// ASCII-lowercases a tag name without pulling in Unicode normalization
    /// tables (unsafe in Embedded Swift WASM).
    private static func asciiLowercased(_ value: String) -> String {
      var hasUpper = false
      for byte in value.utf8 where byte >= 65 && byte <= 90 {
        hasUpper = true
        break
      }
      if !hasUpper { return value }
      var bytes: [UInt8] = []
      bytes.reserveCapacity(value.utf8.count)
      for byte in value.utf8 {
        bytes.append(byte >= 65 && byte <= 90 ? byte + 32 : byte)
      }
      return String(decoding: bytes, as: UTF8.self)
    }

    /// The tag name to emit: `element.tag` when built in Swift, or the
    /// ASCII-lowercased browser `tagName` for hydrated/browser-backed nodes
    /// (where HTML `Element.tagName` returns uppercase names like `"BUTTON"`).
    internal static func effectiveTag(of element: Element) -> String {
      stringIsEmpty(element.tag) ? asciiLowercased(element.tagName) : element.tag
    }

    static func isPhrasing(_ node: Node) -> Bool {
      if let element = node as? Element {
        return isPhrasingTag(asciiLowercased(effectiveTag(of: element)))
      }
      return node is Text || node is DocumentFragment
    }

    /// Whether the two siblings keep a space between them (matching `#if SERVER`).
    static func spaced(_ a: Node, _ b: Node) -> Bool {
      isPhrasing(a) || isPhrasing(b)
    }
    #endif

    /// Whether the first emitted byte of `nodes` is LF (`\n`) or CR (`\r`).
    /// Used to preserve a leading newline in `<textarea>` and `<pre>` across HTML5 parsing.
    internal static func startsWithNewline(_ nodes: [Node]) -> Bool {
      var stack: [Node] = []
      var i = nodes.count - 1
      while i >= 0 {
        stack.append(nodes[i])
        i -= 1
      }
      while let node = stack.popLast() {
        if let text = node as? Text {
          if let first = text.content.utf8.first {
            return first == 0x0A || first == 0x0D
          }
        } else if let fragment = node as? DocumentFragment {
          var j = fragment.children.count - 1
          while j >= 0 {
            stack.append(fragment.children[j])
            j -= 1
          }
        } else {
          return false
        }
      }
      return false
    }

    /// Whether `nodes` contains a direct `DOM.Text` node, peering transparently
    /// through nested `DOM.DocumentFragment` composition boundaries.
    internal static func containsDirectText(_ nodes: [Node]) -> Bool {
      var stack = nodes
      while let node = stack.popLast() {
        if node is Text { return true }
        if let fragment = node as? DocumentFragment {
          stack.append(contentsOf: fragment.children)
        }
      }
      return false
    }

    public override var nodeType: HTML.NodeType { .elementNode }

    @discardableResult
    open func addingAttribute(_ key: String, _ value: String) -> Self {
      #if CLIENT
        if id >= 0 {
          setAttribute(key, value)
          return self
        }
      #endif
      attributes.removeAll { stringEquals($0.0, key) }
      attributes.append((key, value))
      return self
    }

    @discardableResult
    open func removingAttribute(_ key: String) -> Self {
      #if CLIENT
        if id >= 0 {
          removeAttribute(key)
          return self
        }
      #endif
      attributes.removeAll { stringEquals($0.0, key) }
      return self
    }

    @discardableResult
    open func addingBooleanAttribute(_ key: String, _ value: Bool) -> Self {
      value ? addingAttribute(key, key) : removingAttribute(key)
    }

    #if CLIENT
      public var innerHTML: String {
        get {
          // Grow-and-retry via `writeStringGrowable`: at most two bridge calls
          // instead of repeated exponential DOM serializations.
          var capacity = 1024 * 16
          while true {
            let buffer = UnsafeMutablePointer<Int8>.allocate(capacity: capacity)
            defer { buffer.deallocate() }
            let len = element_getInnerHTML(id, buffer, Int32(capacity))
            if len < -1 {
              let needed = Int(-len)
              if needed <= capacity { return "" }
              capacity = needed
              continue
            }
            let filled = Int(len)
            if filled <= 0 { return "" }
            return buffer.withMemoryRebound(to: UInt8.self, capacity: filled) { ptr in
              String(decoding: UnsafeBufferPointer(start: ptr, count: filled), as: UTF8.self)
            }
          }
        }
        set {
          var buffer = Array(newValue.utf8)
          buffer.append(0)
          buffer.withUnsafeBufferPointer { bufferPtr in
            bufferPtr.baseAddress!.withMemoryRebound(to: CChar.self, capacity: buffer.count) {
              pointer in
              element_setInnerHTML(id, pointer, Int32(buffer.count - 1))
            }
          }
        }
      }

      public func insertAdjacentHTML(_ position: DOM.InsertAdjacent.Position, _ html: String) {
        var posBuffer = Array(position.rawValue.utf8); posBuffer.append(0)
        var htmlBuffer = Array(html.utf8); htmlBuffer.append(0)
        posBuffer.withUnsafeBufferPointer { posBufPtr in
          posBufPtr.baseAddress!.withMemoryRebound(to: CChar.self, capacity: posBuffer.count) { posPtr in
            htmlBuffer.withUnsafeBufferPointer { htmlBufPtr in
              htmlBufPtr.baseAddress!.withMemoryRebound(to: CChar.self, capacity: htmlBuffer.count) { htmlPtr in
                element_insertAdjacentHTML(id, posPtr, Int32(posBuffer.count - 1), htmlPtr, Int32(htmlBuffer.count - 1))
              }
            }
          }
        }
      }

      public var outerHTML: String {
        var capacity = 1024 * 16
        while true {
          let buffer = UnsafeMutablePointer<Int8>.allocate(capacity: capacity + 1)
          let len = element_getOuterHTML(id, buffer, Int32(capacity))
          if len >= 0 {
            let result = buffer.withMemoryRebound(to: UInt8.self, capacity: Int(len)) { ptr in
              String(decoding: UnsafeBufferPointer(start: ptr, count: Int(len)), as: UTF8.self)
            }
            buffer.deallocate()
            return result
          }
          buffer.deallocate()
          guard len < -1 else { return "" }
          let needed = Int(-len) - 1 + 16
          guard needed > capacity else { return "" }
          capacity = needed
        }
      }

      @discardableResult
      open func setAttribute(_ name: String, _ value: String) -> Self {
        var nameBuffer = Array(name.utf8)
        nameBuffer.append(0)
        nameBuffer.withUnsafeBufferPointer { nameBufPtr in
          nameBufPtr.baseAddress!.withMemoryRebound(to: CChar.self, capacity: nameBuffer.count) {
            namePointer in
            var buffer = Array(value.utf8)
            buffer.append(0)
            buffer.withUnsafeBufferPointer { bufferPtr in
              bufferPtr.baseAddress!.withMemoryRebound(to: CChar.self, capacity: buffer.count) {
                valuePointer in
                element_setAttribute(
                  id, namePointer, Int32(nameBuffer.count - 1), valuePointer, Int32(buffer.count - 1))
              }
            }
          }
        }
        return self
      }

      @discardableResult
      public func setAttribute(_ name: HTMLAttributeName, _ value: String) -> Self {
        return setAttribute(name.rawValue, value)
      }

      @discardableResult
      public func setAttribute(_ name: SVGAttributeName, _ value: String) -> Self {
        return setAttribute(name.rawValue, value)
      }

      @discardableResult
      public func setAttribute(_ name: SVGAttributeName, _ value: Double) -> Self {
        return setAttribute(name.rawValue, doubleToString(value))
      }

      @discardableResult
      public func setAttribute(_ name: HTMLAttributeName, _ value: Bool) -> Self {
        if name.isBooleanAttribute {
          if id < 0 { return addingBooleanAttribute(name.rawValue, value) }
          if value {
            return setAttribute(name.rawValue, "")
          } else {
            removeAttribute(name.rawValue)
            return self
          }
        }
        let text = value ? "true" : "false"
        if id < 0 { return addingAttribute(name.rawValue, text) }
        return setAttribute(name.rawValue, text)
      }

      @discardableResult
      open func setAttribute(_ name: String, _ value: Bool) -> Self {
        if HTMLAttributeName.isHTMLBooleanAttribute(name) {
          if id < 0 { return addingBooleanAttribute(name, value) }
          if value {
            return setAttribute(name, "")
          } else {
            removeAttribute(name)
            return self
          }
        }
        let text = value ? "true" : "false"
        if id < 0 { return addingAttribute(name, text) }
        return setAttribute(name, text)
      }

      public func contains(_ other: Element) -> Bool {
        return element_contains(id, other.id) != 0
      }

      open var scrollTop: Double {
        get { element_getScrollTop(id) }
        set { element_setScrollTop(id, newValue) }
      }

      open var scrollHeight: Double { element_getScrollHeight(id) }

      open var offsetHeight: Double { element_getOffsetHeight(id) }

      open var offsetTop: Double { element_getOffsetTop(id) }

      open var offsetWidth: Double { element_getOffsetWidth(id) }

      open var scrollLeft: Double {
        get { element_getScrollLeft(id) }
        set { element_setScrollLeft(id, newValue) }
      }

      open var scrollWidth: Double { element_getScrollWidth(id) }

      open var clientWidth: Double { element_clientWidth(id) }

      open var clientHeight: Double { element_clientHeight(id) }

      /// The width of its left border (`clientLeft`): where its padding box
      /// starts within its border box.
      open var clientLeft: Double { element_clientLeft(id) }

      /// The width of its top border (`clientTop`).
      open var clientTop: Double { element_clientTop(id) }

      public var firstElementChild: Element? {
        DOM.Node.bridgedElement(id: element_firstElementChild(id))
      }

      public var lastElementChild: Element? {
        DOM.Node.bridgedElement(id: element_lastElementChild(id))
      }

      public var previousElementSibling: Element? {
        DOM.Node.bridgedElement(id: element_previousElementSibling(id))
      }

      public var nextElementSibling: Element? {
        DOM.Node.bridgedElement(id: element_nextElementSibling(id))
      }

      public var firstChild: Element? {
        DOM.Node.bridgedElement(id: element_firstChild(id))
      }

      open func scrollBy(x: Double, y: Double) { element_scrollBy(id, x, y) }

      open func scrollTo(x: Double, y: Double, behavior: Int32 = 0) { element_scrollTo(id, x, y, behavior) }

      public var tagName: String {
        var capacity = 64
        while true {
          let buffer = UnsafeMutablePointer<Int8>.allocate(capacity: capacity)
          let len = element_getTagName(id, buffer, Int32(capacity))
          if len >= 0 {
            let count = Int(len)
            if count == 0 {
              buffer.deallocate()
              return ""
            }
            let result = buffer.withMemoryRebound(to: UInt8.self, capacity: count) { ptr in
              String(decoding: UnsafeBufferPointer(start: ptr, count: count), as: UTF8.self)
            }
            buffer.deallocate()
            return result
          }
          buffer.deallocate()
          guard len < -1, len > Int32.min else { return "" }
          let needed = Int(-len)
          guard needed > capacity else { return "" }
          capacity = needed
        }
      }

      public func getAttribute(_ name: String) -> String? {
        var nameBuffer = Array(name.utf8)
        nameBuffer.append(0)
        return nameBuffer.withUnsafeBufferPointer { nameBufPtr in
          nameBufPtr.baseAddress!.withMemoryRebound(to: CChar.self, capacity: nameBuffer.count) {
            pointer in
            let nameLen = Int32(nameBuffer.count - 1)
            let initialSize = 1024 * 4
            var currentBuffer = UnsafeMutablePointer<Int8>.allocate(capacity: initialSize + 1)
            var len = element_getAttribute(id, pointer, nameLen, currentBuffer, Int32(initialSize))
            if len < -1 {
              currentBuffer.deallocate()
              let neededSize = Int(-len) + 16
              currentBuffer = UnsafeMutablePointer<Int8>.allocate(capacity: neededSize)
              len = element_getAttribute(id, pointer, nameLen, currentBuffer, Int32(neededSize))
            }
            if len >= 0 {
              let result = currentBuffer.withMemoryRebound(to: UInt8.self, capacity: Int(len)) {
                ptr in
                String(decoding: UnsafeBufferPointer(start: ptr, count: Int(len)), as: UTF8.self)
              }
              currentBuffer.deallocate()
              return result
            }
            currentBuffer.deallocate()
            return nil
          }
        }
      }

      public func getAttribute(_ name: HTMLAttributeName) -> String? {
        return getAttribute(name.rawValue)
      }

      public func getAttribute(_ name: SVGAttributeName) -> String? {
        return getAttribute(name.rawValue)
      }

      public func hasAttribute(_ name: String) -> Bool {
        var nameBuffer = Array(name.utf8)
        nameBuffer.append(0)
        return nameBuffer.withUnsafeBufferPointer { nameBufPtr in
          nameBufPtr.baseAddress!.withMemoryRebound(to: CChar.self, capacity: nameBuffer.count) {
            pointer in
            return element_hasAttribute(id, pointer, Int32(nameBuffer.count - 1)) != 0
          }
        }
      }

      public func hasAttribute(_ name: HTMLAttributeName) -> Bool {
        return hasAttribute(name.rawValue)
      }

      public func removeAttribute(_ name: String) {
        var nameBuffer = Array(name.utf8)
        nameBuffer.append(0)
        nameBuffer.withUnsafeBufferPointer { nameBufPtr in
          nameBufPtr.baseAddress!.withMemoryRebound(to: CChar.self, capacity: nameBuffer.count) {
            pointer in
            element_removeAttribute(id, pointer, Int32(nameBuffer.count - 1))
          }
        }
      }

      public func removeAttribute(_ name: HTMLAttributeName) {
        removeAttribute(name.rawValue)
      }

      public func removeAttribute(_ name: SVGAttributeName) {
        removeAttribute(name.rawValue)
      }

      public func appendText(_ text: String) {
        var buffer = Array(text.utf8)
        buffer.append(0)
        buffer.withUnsafeBufferPointer { ptr in
          ptr.baseAddress!.withMemoryRebound(to: CChar.self, capacity: buffer.count) { cCharPtr in
            element_appendText(id, cCharPtr, Int32(buffer.count - 1))
          }
        }
      }

      public func beginElement() { element_beginElement(id) }

      public func endElement() { element_endElement(id) }
    #endif
  }
}

#if CLIENT
  @_extern(wasm, module: "env", name: "element_appendText")
  func element_appendText(_ elementID: Int32, _ pointer: UnsafePointer<CChar>, _ len: Int32)

  @_extern(wasm, module: "env", name: "element_getInnerHTML")
  func element_getInnerHTML(
    _ elementID: Int32, _ buffer: UnsafeMutablePointer<Int8>, _ bufferLen: Int32
  ) -> Int32

  @_extern(wasm, module: "env", name: "element_getOuterHTML")
  func element_getOuterHTML(
    _ elementID: Int32, _ buffer: UnsafeMutablePointer<Int8>, _ bufferLen: Int32
  ) -> Int32

  @_extern(wasm, module: "env", name: "element_insertAdjacentHTML")
  func element_insertAdjacentHTML(
    _ elementID: Int32,
    _ positionPointer: UnsafePointer<CChar>, _ positionLen: Int32,
    _ htmlPointer: UnsafePointer<CChar>, _ htmlLen: Int32
  )


  @_extern(wasm, module: "env", name: "element_setInnerHTML")
  func element_setInnerHTML(_ elementID: Int32, _ pointer: UnsafePointer<CChar>, _ len: Int32)

  @_extern(wasm, module: "env", name: "element_setAttribute")
  func element_setAttribute(
    _ elementID: Int32, _ namePointer: UnsafePointer<CChar>, _ nameLen: Int32,
    _ valuePointer: UnsafePointer<CChar>, _ valueLen: Int32)

  @_extern(wasm, module: "env", name: "element_getAttribute")
  func element_getAttribute(
    _ elementID: Int32, _ namePointer: UnsafePointer<CChar>, _ nameLen: Int32,
    _ buffer: UnsafeMutablePointer<Int8>, _ bufferLen: Int32
  ) -> Int32

  @_extern(wasm, module: "env", name: "element_hasAttribute")
  func element_hasAttribute(
    _ elementID: Int32, _ namePointer: UnsafePointer<CChar>, _ nameLen: Int32
  ) -> Int32

  @_extern(wasm, module: "env", name: "element_removeAttribute")
  func element_removeAttribute(
    _ elementID: Int32, _ namePointer: UnsafePointer<CChar>, _ nameLen: Int32)

  @_extern(wasm, module: "env", name: "element_contains")
  func element_contains(_ elementID: Int32, _ otherID: Int32) -> Int32

  @_extern(wasm, module: "env", name: "element_getScrollTop")
  func element_getScrollTop(_ elementID: Int32) -> Double

  @_extern(wasm, module: "env", name: "element_setScrollTop")
  func element_setScrollTop(_ elementID: Int32, _ value: Double)

  @_extern(wasm, module: "env", name: "element_getScrollLeft")
  func element_getScrollLeft(_ elementID: Int32) -> Double

  @_extern(wasm, module: "env", name: "element_setScrollLeft")
  func element_setScrollLeft(_ elementID: Int32, _ value: Double)

  @_extern(wasm, module: "env", name: "element_getScrollWidth")
  func element_getScrollWidth(_ elementID: Int32) -> Double

  @_extern(wasm, module: "env", name: "element_scrollBy")
  func element_scrollBy(_ elementID: Int32, _ x: Double, _ y: Double)

  @_extern(wasm, module: "env", name: "element_scrollTo")
  func element_scrollTo(_ elementID: Int32, _ x: Double, _ y: Double, _ behavior: Int32)

  @_extern(wasm, module: "env", name: "element_getScrollHeight")
  func element_getScrollHeight(_ elementID: Int32) -> Double

  @_extern(wasm, module: "env", name: "element_getOffsetHeight")
  func element_getOffsetHeight(_ elementID: Int32) -> Double

  @_extern(wasm, module: "env", name: "element_clientWidth")
  func element_clientWidth(_ elementID: Int32) -> Double

  @_extern(wasm, module: "env", name: "element_clientHeight")
  func element_clientHeight(_ elementID: Int32) -> Double

  @_extern(wasm, module: "env", name: "element_clientLeft")
  func element_clientLeft(_ elementID: Int32) -> Double

  @_extern(wasm, module: "env", name: "element_clientTop")
  func element_clientTop(_ elementID: Int32) -> Double

  @_extern(wasm, module: "env", name: "element_firstElementChild")
  func element_firstElementChild(_ elementID: Int32) -> Int32

  @_extern(wasm, module: "env", name: "element_lastElementChild")
  func element_lastElementChild(_ elementID: Int32) -> Int32

  @_extern(wasm, module: "env", name: "element_previousElementSibling")
  func element_previousElementSibling(_ elementID: Int32) -> Int32

  @_extern(wasm, module: "env", name: "element_nextElementSibling")
  func element_nextElementSibling(_ elementID: Int32) -> Int32

  @_extern(wasm, module: "env", name: "element_firstChild")
  func element_firstChild(_ elementID: Int32) -> Int32

  @_extern(wasm, module: "env", name: "element_getOffsetTop")
  func element_getOffsetTop(_ elementID: Int32) -> Double

  @_extern(wasm, module: "env", name: "element_getOffsetWidth")
  func element_getOffsetWidth(_ elementID: Int32) -> Double

  @_extern(wasm, module: "env", name: "element_getTagName")
  func element_getTagName(_ elementID: Int32, _ buffer: UnsafeMutablePointer<Int8>, _ maxLen: Int32)
    -> Int32

  @_extern(wasm, module: "env", name: "element_getIndeterminate")
  func element_getIndeterminate(_ elementID: Int32) -> Int32

  @_extern(wasm, module: "env", name: "element_setIndeterminate")
  func element_setIndeterminate(_ elementID: Int32, _ value: Int32)

@_extern(wasm, module: "env", name: "element_beginElement")
  func element_beginElement(_ elementID: Int32)

  @_extern(wasm, module: "env", name: "element_endElement")
  func element_endElement(_ elementID: Int32)
#endif

public func escapeHTMLAttributeValue(_ value: String) -> String {
  #if SERVER
    var out = ""
    appendEscapedHTML(value, quotes: true, to: &out)
    return out
  #else
    return escapeHTMLBytes(value, quotes: true)
  #endif
}

public func escapeHTMLTextContent(_ value: String) -> String {
  #if SERVER
    var out = ""
    appendEscapedHTML(value, quotes: false, to: &out)
    return out
  #else
    return escapeHTMLBytes(value, quotes: false)
  #endif
}

#if !SERVER
  private func hasHTMLSpecialByte(_ value: String, quotes: Bool) -> Bool {
    for byte in value.utf8 where byte == 38 || byte == 60 || byte == 62 || (quotes && byte == 34) {
      return true
    }
    return false
  }

  private func appendEscapedHTMLBytesUnchecked(_ value: String, quotes: Bool, to out: inout [UInt8]) {
    out.reserveCapacity(out.count + value.utf8.count + (value.utf8.count >> 3) + 16)
    for byte in value.utf8 {
      if byte == 38 {
        out.append(38); out.append(97); out.append(109); out.append(112); out.append(59)  // &amp;
      } else if byte == 60 {
        out.append(38); out.append(108); out.append(116); out.append(59)  // &lt;
      } else if byte == 62 {
        out.append(38); out.append(103); out.append(116); out.append(59)  // &gt;
      } else if quotes && byte == 34 {
        out.append(38); out.append(113); out.append(117); out.append(111); out.append(116); out.append(59)  // &quot;
      } else {
        out.append(byte)
      }
    }
  }

  private func escapeHTMLBytes(_ value: String, quotes: Bool) -> String {
    guard hasHTMLSpecialByte(value, quotes: quotes) else { return value }
    var bytes: [UInt8] = []
    appendEscapedHTMLBytesUnchecked(value, quotes: quotes, to: &bytes)
    return String(decoding: bytes, as: UTF8.self)
  }

  /// Appends `value`'s UTF-8 bytes to `out` with `&`, `<`, and `>` (and `"` when
  /// `quotes` is true) escaped in a single pass with zero intermediate copies.
  internal func appendEscapedHTMLBytes(_ value: String, quotes: Bool, to out: inout [UInt8]) {
    if !hasHTMLSpecialByte(value, quotes: quotes) {
      out.append(contentsOf: value.utf8)
      return
    }
    appendEscapedHTMLBytesUnchecked(value, quotes: quotes, to: &out)
  }
#endif

#if CLIENT
  private enum RenderFrame {
    case node(DOM.Node, packed: Bool, preserveWhitespace: Bool)
    case space
    case closeTag(String)
  }

  /// Appends compact HTML for `root` into `out` iteratively (zero call-stack
  /// recursion) with single-pass escaping and `#if SERVER`-identical spacing.
  internal func appendRenderedHTML(_ root: DOM.Node, to out: inout [UInt8]) {
    var stack: [RenderFrame] = [.node(root, packed: false, preserveWhitespace: false)]
    stack.reserveCapacity(64)
    while let frame = stack.popLast() {
      switch frame {
      case .space:
        out.append(32)  // ' '
      case .closeTag(let tag):
        out.append(60)  // '<'
        out.append(47)  // '/'
        out.append(contentsOf: tag.utf8)
        out.append(62)  // '>'
      case .node(let node, let parentPacked, let parentPreserve):
        if let text = node as? DOM.Text {
          if text.isRaw {
            out.append(contentsOf: text.content.utf8)
          } else {
            appendEscapedHTMLBytes(text.content, quotes: false, to: &out)
          }
        } else if let element = node as? DOM.Element {
          let effectiveTag = DOM.Element.effectiveTag(of: element)
          out.append(60)  // '<'
          out.append(contentsOf: effectiveTag.utf8)
          for attr in element.attributes {
            out.append(32)  // ' '
            out.append(contentsOf: attr.0.utf8)
            out.append(61)  // '='
            out.append(34)  // '"'
            appendEscapedHTMLBytes(attr.1, quotes: true, to: &out)
            out.append(34)  // '"'
          }
          if element.selfClosing {
            out.append(47)  // '/'
            out.append(62)  // '>'
          } else {
            out.append(62)  // '>'
            let children = element.children
            let preservesLeadingNewline =
              stringEquals(effectiveTag, "textarea") || stringEquals(effectiveTag, "pre")
            if preservesLeadingNewline && DOM.Element.startsWithNewline(children) {
              out.append(10)  // '\n'
            }
            if children.isEmpty {
              out.append(60)  // '<'
              out.append(47)  // '/'
              out.append(contentsOf: effectiveTag.utf8)
              out.append(62)  // '>'
            } else if children.count == 1, let text = children[0] as? DOM.Text {
              if text.isRaw {
                out.append(contentsOf: text.content.utf8)
              } else {
                appendEscapedHTMLBytes(text.content, quotes: false, to: &out)
              }
              out.append(60)  // '<'
              out.append(47)  // '/'
              out.append(contentsOf: effectiveTag.utf8)
              out.append(62)  // '>'
            } else {
              stack.append(.closeTag(effectiveTag))
              let preserves = parentPreserve || preservesLeadingNewline
              let isPacked =
                parentPacked || preserves || element.inline
                || DOM.Element.containsDirectText(children)
              var i = children.count - 1
              while i >= 0 {
                let child = children[i]
                let childPacked = (child is DOM.DocumentFragment) ? isPacked : preserves
                stack.append(.node(child, packed: childPacked, preserveWhitespace: preserves))
                if !isPacked && i > 0 && DOM.Element.spaced(children[i - 1], child) {
                  stack.append(.space)
                }
                i -= 1
              }
            }
          }
        } else if let fragment = node as? DOM.DocumentFragment {
          let children = fragment.children
          let isPacked = parentPacked || parentPreserve
          var i = children.count - 1
          while i >= 0 {
            let child = children[i]
            let childPacked = (child is DOM.DocumentFragment) ? isPacked : parentPreserve
            stack.append(.node(child, packed: childPacked, preserveWhitespace: parentPreserve))
            if !isPacked && i > 0 && DOM.Element.spaced(children[i - 1], child) {
              stack.append(.space)
            }
            i -= 1
          }
        } else {
          let rendered = node.render(indent: 0)
          out.append(contentsOf: rendered.utf8)
        }
      }
    }
  }
#endif

#if SERVER
  /// Appends `value` to `out` with `&`, `<` and `>` (and `"` when `quotes`)
  /// escaped, in one pass: what the chained replacements above give, without
  /// copying the text four times. Text with none of them is appended as is.
  public func appendEscapedHTML(_ value: String, quotes: Bool, to out: inout String) {
    var clean = true
    for byte in value.utf8 where byte == 38 || byte == 60 || byte == 62 || (quotes && byte == 34) {
      clean = false
      break
    }
    if clean {
      out.append(value)
      return
    }
    var bytes: [UInt8] = []
    bytes.reserveCapacity(value.utf8.count + 16)
    for byte in value.utf8 {
      switch byte {
      case 38: bytes.append(contentsOf: [38, 97, 109, 112, 59])  // &amp;
      case 60: bytes.append(contentsOf: [38, 108, 116, 59])  // &lt;
      case 62: bytes.append(contentsOf: [38, 103, 116, 59])  // &gt;
      case 34 where quotes: bytes.append(contentsOf: [38, 113, 117, 111, 116, 59])  // &quot;
      default: bytes.append(byte)
      }
    }
    out.append(String(decoding: bytes, as: UTF8.self))
  }

  extension DOM.Node {
    /// Renders the subtree into a pre-reserved UTF-8 `String` buffer to avoid
    /// repeated geometric reallocations on large server-rendered pages.
    public func render(initialCapacity: Int, indent: Int = 0) -> String {
      DOM.IconSprite.rendering(initialCapacity: initialCapacity) { out in
        write(to: &out, indent: indent)
      }
    }

    /// Renders the subtree into UTF-8 bytes using a pre-reserved backing buffer.
    public func renderUTF8(initialCapacity: Int = 4096, indent: Int = 0) -> [UInt8] {
      Array(render(initialCapacity: initialCapacity, indent: indent).utf8)
    }
  }
#endif
