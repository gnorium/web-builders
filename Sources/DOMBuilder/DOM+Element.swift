import EmbeddedSwiftUtilities
import WebTypes

extension DOM {
  open class Element: Node {
    public let ns: DOM.Namespace
    public let tag: String
    public var attributes: [(String, String)]
    public var children: [Node]
    public let selfClosing: Bool
    public let inline: Bool
    /// Structured child shape elements retained for non-HTML exports (e.g.
    /// `SVG.XMLDocument`) when a sprite-backed SVG omits ordinary `children`.
    public internal(set) var spriteChildElements: [DOM.Element]? = nil
    /// Lazy factory returning structured child shape elements for sprite-backed
    /// SVGs during non-HTML exports.
    public var spriteShapeBuilder: (() -> [DOM.Element])? = nil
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
      // An invalid name makes this node inert. Never emit a partial tag.
      self.tag = Self.isValidTagName(tag) ? tag : ""
      self.attributes = Self.normalizedAttributes(attributes.filter { Self.isValidAttributeName($0.0) }, ns: ns)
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

    /// Attaches a pre-registered static SVG sprite symbol on the server and
    /// optionally retains structured shape elements/builder for `SVG.XMLDocument`
    /// export across both server and client.
    @discardableResult
    public func spriteSymbol(
      id: String,
      viewBox: String,
      shapes: String,
      childElements: [DOM.Element]? = nil,
      shapeBuilder: (() -> [DOM.Element])? = nil
    ) -> Self {
      #if SERVER
        staticSpriteSymbol = (id: id, viewBox: viewBox, shapes: shapes)
      #endif
      if let childElements {
        self.spriteChildElements = childElements
      }
      if let shapeBuilder {
        self.spriteShapeBuilder = shapeBuilder
      }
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
      guard !stringIsEmpty(tag) else { return }
      if let body = sanitizedRawText() {
        out.append("<"); out.append(tag); writeAttributes(to: &out); out.append(">")
        out.append(body)
        out.append("</"); out.append(tag); out.append(">")
        return
      }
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
      let preservesLeadingNewline = Self.isWhitespacePreservingHTMLTag(tag, ns: ns)
      let preserves = preserveWhitespace || preservesLeadingNewline
      let flatChildren = Self.flattenFragments(children)
      let isPacked = packed || preserves || inline || Self.containsDirectText(flatChildren)
      // A static icon: its shapes once, as the page's symbol (`IconSprite`).
      if tag == "svg", let sprite = IconSprite.current {
        if let sym = staticSpriteSymbol, !IconSprite.optsOut(self) {
          if sprite.register(id: sym.id, viewBox: sym.viewBox, shapes: sym.shapes) {
            out.append("<svg"); writeAttributes(to: &out); out.append("><use href=\"#")
            appendEscapedHTML(sym.id, quotes: true, to: &out)
            out.append("\"></use></svg>")
            return
          }
        } else if IconSprite.spritable(self) {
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
      if DOM.prettyHTML, !isPacked, !flatChildren.isEmpty {
        writePretty(to: &out, indent: indent, children: flatChildren)
        return
      }
      out.append("<"); out.append(tag); writeAttributes(to: &out); out.append(">")
      // HTML5 strips a single leading newline immediately after `<pre>`, `<textarea>`,
      // or `<listing>` during parsing; emit an extra LF when the content begins with LF or CR.
      if preservesLeadingNewline, Self.startsWithNewline(flatChildren) {
        out.append("\n")
      }
      if tag == "svg", flatChildren.isEmpty, let sym = staticSpriteSymbol {
        out.append(sym.shapes)
      } else if tag == "body", let sprite = IconSprite.current {
        var bodyContent = ""
        bodyContent.reserveCapacity(min(max(4096, flatChildren.count * 256), 65_536))
        for (index, child) in flatChildren.enumerated() {
          if !isPacked, index > 0, Self.spaced(flatChildren[index - 1], child) { bodyContent.append(" ") }
          child.write(to: &bodyContent, indent: 0, packed: preserves, preserveWhitespace: preserves)
        }
        out.reserveCapacity(out.utf8.count + sprite.estimatedPendingBytes + bodyContent.utf8.count + 8)
        sprite.writeRest(to: &out)
        out.append(bodyContent)
      } else {
        for (index, child) in flatChildren.enumerated() {
          if !isPacked, index > 0, Self.spaced(flatChildren[index - 1], child) { out.append(" ") }
          child.write(to: &out, indent: 0, packed: preserves, preserveWhitespace: preserves)
        }
      }
      out.append("</"); out.append(tag); out.append(">")
    }

    /// `DOM.prettyHTML`'s form: each element child on its own line, indented
    /// two spaces a level, as the source reads best (a child that renders
    /// nothing takes no line).
    private func writePretty(to out: inout String, indent: Int, children flatChildren: [Node]) {
      for _ in 0..<max(indent, 0) { out.append("  ") }
      out.append("<"); out.append(tag); writeAttributes(to: &out); out.append(">")
      var written = 0
      if tag == "body", let sprite = IconSprite.current {
        var bodyContent = ""
        bodyContent.reserveCapacity(min(max(4096, flatChildren.count * 256), 65_536))
        for child in flatChildren {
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
        for child in flatChildren {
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
      return node is Text
    }

    /// Whether the two siblings keep a space between them, peering through
    /// `DocumentFragment` boundaries so empty or block fragments never insert
    /// spurious whitespace.
    static func spaced(_ a: Node, _ b: Node) -> Bool {
      guard let left = lastEffectiveNode(a), let right = firstEffectiveNode(b) else { return false }
      return isPhrasing(left) || isPhrasing(right)
    }

    private func writeAttributes(to out: inout String) {
      for attr in Self.normalizedAttributes(attributes, ns: ns) {
        guard Self.isValidAttributeName(attr.0) else { continue }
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

    /// The tag name to emit: `element.tag` when built in Swift, or the
    /// ASCII-lowercased browser `tagName` for hydrated/browser-backed nodes
    /// (where HTML `Element.tagName` returns uppercase names like `"BUTTON"`).
    internal static func effectiveTag(of element: Element) -> String {
      element.id >= 0 ? asciiLowercased(element.tagName) : element.tag
    }

    static func isPhrasing(_ node: Node) -> Bool {
      if let element = node as? Element {
        return isPhrasingTag(asciiLowercased(effectiveTag(of: element)))
      }
      return node is Text
    }

    /// Whether the two siblings keep a space between them (matching `#if SERVER`),
    /// peering through `DocumentFragment` boundaries.
    static func spaced(_ a: Node, _ b: Node) -> Bool {
      guard let left = lastEffectiveNode(a), let right = firstEffectiveNode(b) else { return false }
      return isPhrasing(left) || isPhrasing(right)
    }
    #endif

    public static func isValidTagName(_ name: String) -> Bool {
      isValidMarkupName(name)
    }

    public static func isValidAttributeName(_ name: String) -> Bool {
      isValidMarkupName(name)
    }

    /// HTML syntax delimiters, controls and Unicode noncharacters are forbidden.
    /// Colons are valid in qualified names such as xlink:href.
    private static func isValidMarkupName(_ name: String) -> Bool {
      guard !stringIsEmpty(name) else { return false }
      var bytes = name.utf8.makeIterator()
      while let byte = bytes.next() {
        switch byte {
        case 0...0x20, 0x22, 0x27, 0x2F, 0x3C...0x3E, 0x7F:
          return false
        case 0x80...0xFF:
          // String supplies well-formed UTF-8. Decode only non-ASCII scalars.
          let count = byte < 0xE0 ? 1 : (byte < 0xF0 ? 2 : 3)
          var scalar = UInt32(byte & (0x3F >> count))
          for _ in 0..<count {
            guard let next = bytes.next() else { return false }
            scalar = (scalar << 6) | UInt32(next & 0x3F)
          }
          if scalar <= 0x9F || (0xFDD0...0xFDEF).contains(scalar) || (scalar & 0xFFFF) >= 0xFFFE {
            return false
          }
        default:
          continue
        }
      }
      return true
    }

    /// ASCII-lowercases a string using raw UTF-8 bytes (WASM-safe; leaves non-ASCII bytes untouched).
    @usableFromInline
    internal static func asciiLowercased(_ value: String) -> String {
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

    /// Normalizes HTML attribute names to ASCII lowercase while preserving
    /// case-sensitive foreign-element (SVG/MathML) attribute names.
    @usableFromInline
    internal func normalizedAttributeName(_ key: String) -> String {
      if case .html = ns {
        return Self.asciiLowercased(key)
      }
      return key
    }

    /// Deduplicates HTML attributes case-insensitively (ASCII, last-write-wins)
    /// while leaving foreign-element attributes untouched.
    @usableFromInline
    internal static func normalizedAttributes(
      _ attrs: [(String, String)], ns: DOM.Namespace
    ) -> [(String, String)] {
      guard case .html = ns, !attrs.isEmpty else { return attrs }
      if attrs.count == 1 {
        let lower = asciiLowercased(attrs[0].0)
        return stringEquals(lower, attrs[0].0) ? attrs : [(lower, attrs[0].1)]
      }
      var needsWork = false
      for i in 0..<attrs.count {
        let lower = asciiLowercased(attrs[i].0)
        if !stringEquals(lower, attrs[i].0) {
          needsWork = true
          break
        }
        var j = i + 1
        while j < attrs.count {
          if stringEquals(lower, asciiLowercased(attrs[j].0)) {
            needsWork = true
            break
          }
          j += 1
        }
        if needsWork { break }
      }
      guard needsWork else { return attrs }
      var result: [(String, String)] = []
      result.reserveCapacity(attrs.count)
      for (key, value) in attrs {
        let normalized = asciiLowercased(key)
        result.removeAll { stringEquals($0.0, normalized) }
        result.append((normalized, value))
      }
      return result
    }

    /// Iteratively flattens non-live `DOM.DocumentFragment` nodes so sibling
    /// spacing is computed on effective child nodes only.
    internal static func flattenFragments(_ nodes: [Node]) -> [Node] {
      var hasFragment = false
      for node in nodes {
        if let fragment = node as? DocumentFragment {
          #if CLIENT
            if fragment.id < 0 { hasFragment = true; break }
          #else
            hasFragment = true; break
          #endif
        }
      }
      guard hasFragment else { return nodes }
      var out: [Node] = []
      out.reserveCapacity(nodes.count)
      var stack: [Node] = []
      var i = nodes.count - 1
      while i >= 0 {
        stack.append(nodes[i])
        i -= 1
      }
      while let current = stack.popLast() {
        if let fragment = current as? DocumentFragment {
          #if CLIENT
            if fragment.id >= 0 {
              out.append(fragment)
              continue
            }
          #endif
          var j = fragment.children.count - 1
          while j >= 0 {
            stack.append(fragment.children[j])
            j -= 1
          }
        } else {
          out.append(current)
        }
      }
      return out
    }

    private static func firstEffectiveNode(_ node: Node) -> Node? {
      guard let fragment = node as? DocumentFragment else { return node }
      #if CLIENT
        if fragment.id >= 0 { return fragment }
      #endif
      var stack: [Node] = []
      var i = fragment.children.count - 1
      while i >= 0 {
        stack.append(fragment.children[i])
        i -= 1
      }
      while let current = stack.popLast() {
        if let nested = current as? DocumentFragment {
          #if CLIENT
            if nested.id >= 0 { return nested }
          #endif
          var j = nested.children.count - 1
          while j >= 0 {
            stack.append(nested.children[j])
            j -= 1
          }
        } else {
          return current
        }
      }
      return nil
    }

    private static func lastEffectiveNode(_ node: Node) -> Node? {
      guard let fragment = node as? DocumentFragment else { return node }
      #if CLIENT
        if fragment.id >= 0 { return fragment }
      #endif
      var stack: [Node] = fragment.children
      while let current = stack.popLast() {
        if let nested = current as? DocumentFragment {
          #if CLIENT
            if nested.id >= 0 { return nested }
          #endif
          stack.append(contentsOf: nested.children)
        } else {
          return current
        }
      }
      return nil
    }

    /// Whether an HTML element preserves internal whitespace and has HTML5
    /// strip a single leading newline during parsing (`pre`, `textarea`, `listing`).
    /// Uses ASCII case-folding so mixed-case tag names match HTML5 rules (WASM-safe).
    internal static func isWhitespacePreservingHTMLTag(_ tag: String, ns: DOM.Namespace) -> Bool {
      guard case .html = ns else { return false }
      let lower = asciiLowercased(tag)
      return stringEquals(lower, "pre")
        || stringEquals(lower, "textarea")
        || stringEquals(lower, "listing")
    }

    /// Whether the first emitted byte of `nodes` is LF (`\n`) or CR (`\r`).
    /// Used to preserve a leading newline in `<pre>`, `<textarea>`, and `<listing>`
    /// across HTML5 parsing, inspecting the same effective text and fragment children
    /// used during serialization.
    internal static func startsWithNewline(
      _ nodes: [Node],
      textContent: (Text) -> String = { $0.effectiveText },
      fragmentChildren: (DocumentFragment) -> [Node] = { Element.effectiveFragmentChildren($0) }
    ) -> Bool {
      var stack: [Node] = []
      var i = nodes.count - 1
      while i >= 0 {
        stack.append(nodes[i])
        i -= 1
      }
      while let node = stack.popLast() {
        if let text = node as? Text {
          if let first = textContent(text).utf8.first {
            return first == 0x0A || first == 0x0D
          }
        } else if let fragment = node as? DocumentFragment {
          let resolved = fragmentChildren(fragment)
          var j = resolved.count - 1
          while j >= 0 {
            stack.append(resolved[j])
            j -= 1
          }
        } else {
          return false
        }
      }
      return false
    }

    internal static func effectiveFragmentChildren(_ fragment: DocumentFragment) -> [Node] {
      #if CLIENT
        if fragment.id >= 0 {
          return readLiveFragmentChildren(id: fragment.id)
        }
      #endif
      return fragment.children
    }

    /// Whether `nodes` contains a direct `DOM.Text` node, peering transparently
    /// through nested `DOM.DocumentFragment` composition boundaries.
    internal static func containsDirectText(_ nodes: [Node]) -> Bool {
      var stack = nodes
      while let node = stack.popLast() {
        if node is Text { return true }
        if let fragment = node as? DocumentFragment {
          stack.append(contentsOf: effectiveFragmentChildren(fragment))
        }
      }
      return false
    }

    public override var nodeType: HTML.NodeType { .elementNode }

    @discardableResult
    open func addingAttribute(_ key: String, _ value: String) -> Self {
      guard Self.isValidAttributeName(key) else { return self }
      #if CLIENT
        if id >= 0 {
          setAttribute(key, value)
          return self
        }
      #endif
      let normalizedKey = normalizedAttributeName(key)
      var idx = attributes.count
      while idx > 0 {
        idx -= 1
        if stringEquals(normalizedAttributeName(attributes[idx].0), normalizedKey) {
          attributes.remove(at: idx)
        }
      }
      attributes.append((normalizedKey, value))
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
      let normalizedKey = normalizedAttributeName(key)
      var idx = attributes.count
      while idx > 0 {
        idx -= 1
        if stringEquals(normalizedAttributeName(attributes[idx].0), normalizedKey) {
          attributes.remove(at: idx)
        }
      }
      return self
    }

    @discardableResult
    open func addingBooleanAttribute(_ key: String, _ value: Bool) -> Self {
      let normalizedKey = normalizedAttributeName(key)
      if case .html = ns, stringEquals(normalizedKey, "translate") {
        return addingAttribute("translate", value ? "yes" : "no")
      }
      return value ? addingAttribute(normalizedKey, normalizedKey) : removingAttribute(normalizedKey)
    }

    #if CLIENT
      public var innerHTML: String {
        get {
          readBridgeString(initialCapacity: 16_384) { element_getInnerHTML(id, $0, $1) } ?? ""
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

      internal static func readNodeTextContent(id: Int32) -> String {
        guard id >= 0 else { return "" }
        return readBridgeString(initialCapacity: 1024) { dom_getTextContent(id, $0, $1) } ?? ""
      }

      internal static func readLiveFragmentChildren(id: Int32) -> [Node] {
        guard id >= 0 else { return [] }
        let walker = dom_createTreeWalker(id, -1)
        guard walker >= 0 else { return [] }
        defer { dom_objectRelease(walker) }
        var children: [Node] = []
        var childID = dom_treeWalkerFirstChild(walker)
        while childID >= 0 {
          if let child = DOM.Node.bridged(id: childID) {
            children.append(child)
          }
          childID = dom_treeWalkerNextSibling(walker)
        }
        return children
      }

      internal static func appendLiveFragmentHTML(id: Int32, to out: inout [UInt8]) {
        for child in readLiveFragmentChildren(id: id) {
          appendRenderedHTML(child, to: &out)
        }
      }

      public var outerHTML: String {
        guard id >= 0 else { return "" }
        return readBridgeString(initialCapacity: 16_384) { element_getOuterHTML(id, $0, $1) } ?? ""
      }

      @discardableResult
      open func setAttribute(_ name: String, _ value: String) -> Self {
        guard Self.isValidAttributeName(name) else { return self }
        if id < 0 { return addingAttribute(name, value) }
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
        if case .translate = name {
          let text = value ? "yes" : "no"
          if id < 0 { return addingAttribute("translate", text) }
          return setAttribute("translate", text)
        }
        if HTMLAttributeName.isHTMLBooleanAttribute(name.rawValue) {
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
        if id < 0 {
          let normalized = normalizedAttributeName(name)
          if case .html = ns, stringEquals(normalized, "translate") {
            return addingAttribute("translate", value ? "yes" : "no")
          }
          if case .html = ns, HTMLAttributeName.isHTMLBooleanAttribute(normalized) {
            return addingBooleanAttribute(normalized, value)
          }
          return addingAttribute(normalized, value ? "true" : "false")
        }
        let lowered = Self.asciiLowercased(name)
        if stringEquals(lowered, "translate") {
          return setAttribute("translate", value ? "yes" : "no")
        }
        if HTMLAttributeName.isHTMLBooleanAttribute(lowered) {
          if value {
            return setAttribute(name, "")
          } else {
            removeAttribute(name)
            return self
          }
        }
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
        readBridgeString(initialCapacity: 64) { element_getTagName(id, $0, $1) } ?? ""
      }

      public func getAttribute(_ name: String) -> String? {
        if id < 0 {
          let normalized = normalizedAttributeName(name)
          var index = attributes.count - 1
          while index >= 0 {
            if stringEquals(normalizedAttributeName(attributes[index].0), normalized) {
              return attributes[index].1
            }
            index -= 1
          }
          return nil
        }
        var nameBuffer = Array(name.utf8)
        nameBuffer.append(0)
        return nameBuffer.withUnsafeBufferPointer { nameBufPtr in
          nameBufPtr.baseAddress!.withMemoryRebound(to: CChar.self, capacity: nameBuffer.count) {
            pointer in
            let nameLen = Int32(nameBuffer.count - 1)
            return readBridgeString(initialCapacity: 4096) {
              element_getAttribute(id, pointer, nameLen, $0, $1)
            }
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
        if id < 0 {
          let normalized = normalizedAttributeName(name)
          for attr in attributes {
            if stringEquals(normalizedAttributeName(attr.0), normalized) {
              return true
            }
          }
          return false
        }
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
        if id < 0 {
          _ = removingAttribute(name)
          return
        }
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
    _ elementID: Int32, _ buffer: UnsafeMutablePointer<UInt8>, _ bufferLen: Int32
  ) -> Int32

  @_extern(wasm, module: "env", name: "element_getOuterHTML")
  func element_getOuterHTML(
    _ elementID: Int32, _ buffer: UnsafeMutablePointer<UInt8>, _ bufferLen: Int32
  ) -> Int32

  @_extern(wasm, module: "env", name: "element_getTextContent")
  func dom_getTextContent(
    _ nodeID: Int32, _ buffer: UnsafeMutablePointer<UInt8>, _ bufferLen: Int32
  ) -> Int32

  @_extern(wasm, module: "env", name: "document_createTreeWalker")
  func dom_createTreeWalker(_ rootID: Int32, _ whatToShow: Int32) -> Int32

  @_extern(wasm, module: "env", name: "treeWalker_firstChild")
  func dom_treeWalkerFirstChild(_ handle: Int32) -> Int32

  @_extern(wasm, module: "env", name: "treeWalker_nextSibling")
  func dom_treeWalkerNextSibling(_ handle: Int32) -> Int32

  @_extern(wasm, module: "env", name: "domObject_release")
  func dom_objectRelease(_ handle: Int32)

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
    _ buffer: UnsafeMutablePointer<UInt8>, _ bufferLen: Int32
  ) -> Int32

  @_extern(wasm, module: "env", name: "element_getAttributeNames")
  func dom_getAttributeNames(
    _ elementID: Int32, _ buffer: UnsafeMutablePointer<UInt8>, _ bufferLen: Int32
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
  func element_getTagName(_ elementID: Int32, _ buffer: UnsafeMutablePointer<UInt8>, _ maxLen: Int32)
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
    for byte in value.utf8 where byte == 38 || byte == 60 || byte == 62 || (quotes && (byte == 34 || byte == 13)) {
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
      } else if quotes && byte == 13 {
        out.append(38); out.append(35); out.append(49); out.append(51); out.append(59)  // &#13;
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
          if text.id >= 0 {
            appendEscapedHTMLBytes(DOM.Element.readNodeTextContent(id: text.id), quotes: false, to: &out)
          } else if text.isRaw {
            out.append(contentsOf: text.content.utf8)
          } else {
            appendEscapedHTMLBytes(text.content, quotes: false, to: &out)
          }
        } else if let element = node as? DOM.Element {
          if element.id >= 0 {
            let tag = DOM.Element.effectiveTag(of: element)
            guard DOM.Element.isValidTagName(tag) else { continue }
            if stringEquals(tag, "script") || stringEquals(tag, "style") {
              // The browser's outerHTML writes live raw text verbatim. Route
              // the body through the same serializer as Swift-built nodes.
              guard let names = readBridgeString(initialCapacity: 256, {
                dom_getAttributeNames(element.id, $0, $1)
              }) else { continue }
              var attributes: [(String, String)] = []
              for name in stringSplit(names, separator: " ") where DOM.Element.isValidAttributeName(name) {
                if let value = element.getAttribute(name) { attributes.append((name, value)) }
              }
              let snapshot = DOM.Element(
                ns: .html, tag: tag, attributes: attributes, children: [DOM.Text(element.innerHTML)]
              )
              stack.append(.node(snapshot, packed: parentPacked, preserveWhitespace: parentPreserve))
            } else {
              out.append(contentsOf: element.outerHTML.utf8)
            }
            continue
          }
          let effectiveTag = element.tag
          guard !stringIsEmpty(effectiveTag) else { continue }
          out.append(60)  // '<'
          out.append(contentsOf: effectiveTag.utf8)
          for attr in DOM.Element.normalizedAttributes(element.attributes, ns: element.ns) {
            guard DOM.Element.isValidAttributeName(attr.0) else { continue }
            out.append(32)  // ' '
            out.append(contentsOf: attr.0.utf8)
            out.append(61)  // '='
            out.append(34)  // '"'
            appendEscapedHTMLBytes(attr.1, quotes: true, to: &out)
            out.append(34)  // '"'
          }
          if let body = element.sanitizedRawText() {
            out.append(62)
            out.append(contentsOf: body.utf8)
            stack.append(.closeTag(effectiveTag))
          } else if element.selfClosing {
            out.append(47)  // '/'
            out.append(62)  // '>'
          } else {
            out.append(62)  // '>'
            let children = DOM.Element.flattenFragments(element.children)
            let preservesLeadingNewline =
              DOM.Element.isWhitespacePreservingHTMLTag(effectiveTag, ns: element.ns)
            if preservesLeadingNewline && DOM.Element.startsWithNewline(children) {
              out.append(10)  // '\n'
            }
            if children.isEmpty {
              out.append(60)  // '<'
              out.append(47)  // '/'
              out.append(contentsOf: effectiveTag.utf8)
              out.append(62)  // '>'
            } else if children.count == 1, let text = children[0] as? DOM.Text {
              if text.id >= 0 {
                appendEscapedHTMLBytes(DOM.Element.readNodeTextContent(id: text.id), quotes: false, to: &out)
              } else if text.isRaw {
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
                stack.append(.node(child, packed: preserves, preserveWhitespace: preserves))
                if !isPacked && i > 0 && DOM.Element.spaced(children[i - 1], child) {
                  stack.append(.space)
                }
                i -= 1
              }
            }
          }
        } else if let fragment = node as? DOM.DocumentFragment {
          if fragment.id >= 0 {
            DOM.Element.appendLiveFragmentHTML(id: fragment.id, to: &out)
          } else {
            let children = DOM.Element.flattenFragments(fragment.children)
            let isPacked = parentPacked || parentPreserve
            var i = children.count - 1
            while i >= 0 {
              let child = children[i]
              stack.append(.node(child, packed: parentPreserve, preserveWhitespace: parentPreserve))
              if !isPacked && i > 0 && DOM.Element.spaced(children[i - 1], child) {
                stack.append(.space)
              }
              i -= 1
            }
          }
        } else if let comment = node as? DOM.Comment, comment.id >= 0 {
          let content = DOM.Element.readNodeTextContent(id: comment.id)
          out.append(contentsOf: [60, 33, 45, 45])  // <!--
          out.append(contentsOf: DOM.Comment.sanitizeHTMLComment(content).utf8)
          out.append(contentsOf: [45, 45, 62])  // -->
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
    for byte in value.utf8 where byte == 38 || byte == 60 || byte == 62 || (quotes && (byte == 34 || byte == 13)) {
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
      case 13 where quotes: bytes.append(contentsOf: [38, 35, 49, 51, 59])  // &#13;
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
