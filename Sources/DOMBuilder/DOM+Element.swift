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

    #if SERVER
    public override func render(indent: Int = 0) -> String {
      IconSprite.rendering { out in write(to: &out, indent: indent) }
    }

    /// `render(indent:)`, appended to `out`: the same bytes, without building
    /// a String per element (`Node.write(to:indent:)`).
    public override func write(to out: inout String, indent: Int) {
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
      let packed = inline || children.contains { $0 is Text }
      // A static icon: its shapes once, as the page's symbol (`IconSprite`).
      if tag == "svg", let sprite = IconSprite.current, IconSprite.spritable(self) {
        var shapes = ""
        for child in children { child.write(to: &shapes, indent: 0) }
        let id = sprite.id(viewBox: attributes.first { $0.0 == "viewBox" }?.1 ?? "", shapes: shapes)
        out.append("<svg"); writeAttributes(to: &out); out.append("><use href=\"#"); out.append(id)
        out.append("\"></use></svg>")
        return
      }
      if DOM.prettyHTML, !packed, !children.isEmpty {
        writePretty(to: &out, indent: indent)
        return
      }
      out.append("<"); out.append(tag); writeAttributes(to: &out); out.append(">")
      if tag == "body", let sprite = IconSprite.current {
        var bodyContent = ""
        for (index, child) in children.enumerated() {
          if !packed, index > 0, Self.spaced(children[index - 1], child) { bodyContent.append(" ") }
          child.write(to: &bodyContent, indent: 0)
        }
        sprite.writeRest(to: &out)
        out.append(bodyContent)
      } else {
        for (index, child) in children.enumerated() {
          if !packed, index > 0, Self.spaced(children[index - 1], child) { out.append(" ") }
          child.write(to: &out, indent: 0)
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
        for child in children {
          bodyContent.append("\n")
          let before = bodyContent.utf8.count
          child.write(to: &bodyContent, indent: indent + 1)
          if bodyContent.utf8.count == before { bodyContent.unicodeScalars.removeLast() } else { written += 1 }
        }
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
      #if SERVER
        let effectiveTag = tag
      #endif
      #if CLIENT
        let effectiveTag = stringIsEmpty(tag) ? tagName : tag
      #endif
      let ind = indent > 0 ? stringRepeating("  ", count: indent) : ""
      let attrString = buildAttributes(attributes)
      if selfClosing { return "<\(effectiveTag)\(attrString)/>" }
      let open = "<\(effectiveTag)\(attrString)>"
      let close = "</\(effectiveTag)>"
      if children.isEmpty { return "\(ind)\(open)\(close)" }
      if children.count == 1, let text = children[0] as? Text {
        let rendered = text.isRaw ? text.content : escapeHTMLTextContent(text.content)
        return "\(ind)\(open)\(rendered)\(close)"
      }
      var hasTextChild = false
      for child in children {
        if child is Text {
          hasTextChild = true
          break
        }
      }
      if inline || hasTextChild {
        var inner = StringBuffer()
        for child in children { inner.append(child.render(indent: 0)) }
        return "\(ind)\(open)\(inner.build())\(close)"
      }
      var inner = StringBuffer()
      var actualCount = 0
      for child in children {
        let rendered = child.render(indent: indent + 1)
        if !stringIsEmpty(rendered) {
          if actualCount > 0 { inner.append("\n") }
          inner.append(rendered)
          actualCount += 1
        }
      }
      if actualCount == 0 { return "\(ind)\(open)\(close)" }
      return "\(ind)\(open)\n\(inner.build())\n\(ind)\(close)"
    }
    #endif

    private func buildAttributes(_ attrs: [(String, String)]) -> String {
      guard !attrs.isEmpty else { return "" }
      var result = StringBuffer()
      for attr in attrs {
        result.append(" ")
        result.append(attr.0)
        result.append("=\"")
        result.append(escapeHTMLAttributeValue(attr.1))
        result.append("\"")
      }
      return result.build()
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

    #if CLIENT
      public var innerHTML: String {
        get {
          // Grows to fit. `writeString` clamps to the buffer and returns the
          // clamped length rather than signaling truncation, so a full buffer is
          // the only evidence available: when the result fills `bufferSize - 1`
          // bytes it may have been cut, and the read is retried larger. A fixed
          // 16KB buffer silently truncated anything bigger.
          var bufferSize = 1024 * 16
          while true {
            let buffer = UnsafeMutablePointer<Int8>.allocate(capacity: bufferSize + 1)
            defer { buffer.deallocate() }
            let len = element_getInnerHTML(id, buffer, Int32(bufferSize))
            let filled = Int(len)
            if filled <= 0 { return "" }
            let text = buffer.withMemoryRebound(to: UInt8.self, capacity: filled) { ptr in
              String(decoding: UnsafeBufferPointer(start: ptr, count: filled), as: UTF8.self)
            }
            if filled < bufferSize - 1 { return text }
            bufferSize *= 2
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
        return setAttribute(name.rawValue, value ? "true" : "false")
      }

      @discardableResult
      open func setAttribute(_ name: String, _ value: Bool) -> Self {
        return setAttribute(name, value ? "true" : "false")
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
        let resultID = element_firstElementChild(id)
        return resultID >= 0 ? Element(id: resultID) : nil
      }

      public var lastElementChild: Element? {
        let resultID = element_lastElementChild(id)
        return resultID >= 0 ? Element(id: resultID) : nil
      }

      public var previousElementSibling: Element? {
        let resultID = element_previousElementSibling(id)
        return resultID >= 0 ? Element(id: resultID) : nil
      }

      public var nextElementSibling: Element? {
        let resultID = element_nextElementSibling(id)
        return resultID >= 0 ? Element(id: resultID) : nil
      }

      public var firstChild: Element? {
        let childID = element_firstChild(id)
        return childID >= 0 ? Element(id: childID) : nil
      }

      open func scrollBy(x: Double, y: Double) { element_scrollBy(id, x, y) }

      open func scrollTo(x: Double, y: Double, behavior: Int32 = 0) { element_scrollTo(id, x, y, behavior) }

      public var tagName: String {
        let bufferSize = 64
        let buffer = UnsafeMutablePointer<Int8>.allocate(capacity: bufferSize)
        defer { buffer.deallocate() }
        let len = element_getTagName(id, buffer, Int32(bufferSize))
        if len > 0 {
          return buffer.withMemoryRebound(to: UInt8.self, capacity: Int(len)) { ptr in
            String(decoding: UnsafeBufferPointer(start: ptr, count: Int(len)), as: UTF8.self)
          }
        }
        return ""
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
    let s1 = stringReplace(value, "&", "&amp;")
    let s2 = stringReplace(s1, "\"", "&quot;")
    let s3 = stringReplace(s2, "<", "&lt;")
    return stringReplace(s3, ">", "&gt;")
  #endif
}

public func escapeHTMLTextContent(_ value: String) -> String {
  #if SERVER
    var out = ""
    appendEscapedHTML(value, quotes: false, to: &out)
    return out
  #else
    let s1 = stringReplace(value, "&", "&amp;")
    let s2 = stringReplace(s1, "<", "&lt;")
    return stringReplace(s2, ">", "&gt;")
  #endif
}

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
#endif
