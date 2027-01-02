import EmbeddedSwiftUtilities
import WebTypes

extension DOM {
  open class Element: Node {
    public let ns: DOM.Namespace
    public let tag: String
    public var attributes: [(String, String)]
    public var children: [Node] {
      didSet {
        if Self.isHTMLVoidElement(tag: tag, ns: ns) {
          if !children.isEmpty {
            children = []
          }
        } else if Self.isHTMLRCDATAElement(tag: tag, ns: ns),
          let sanitized = Self.sanitizedRCDATAChildrenIfNeeded(children)
        {
          children = sanitized
        }
      }
    }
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
      let validTag: String
      switch ns {
      case .html:
        validTag = Self.isValidTagName(tag, ns: .html) ? tag : ""
      case .svg, .mathml:
        // Retain markup-safe foreign names so XML export can report the exact
        // invalid element name via XMLValidationError, while HTML serialization
        // and live DOM construction enforce their own tag validation rules.
        validTag = Self.isValidMarkupName(tag) ? tag : ""
      }
      let isHTMLVoid = Self.isHTMLVoidElement(tag: validTag, ns: ns)
      let isHTMLRCDATA = Self.isHTMLRCDATAElement(tag: validTag, ns: ns)
      self.ns = ns
      // An invalid name makes this node inert. Never emit a partial tag.
      self.tag = validTag
      self.attributes = Self.normalizedAttributes(attributes.filter { Self.isValidAttributeName($0.0) }, ns: ns)
      if isHTMLVoid {
        self.children = []
      } else if isHTMLRCDATA {
        self.children = Self.sanitizedRCDATAChildren(children)
      } else {
        self.children = children
      }
      if case .html = ns {
        self.selfClosing = isHTMLVoid
      } else {
        self.selfClosing = selfClosing
      }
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
      deinit {
        if !children.isEmpty {
          Self.releaseChildrenIteratively(&children)
        }
      }

      internal static func releaseChildrenIteratively(_ rootChildren: inout [Node]) {
        guard !rootChildren.isEmpty else { return }
        var pending: [Node] = []
        var next: Node? = nil
        if rootChildren.count == 1 {
          next = rootChildren.removeLast()
        } else {
          pending = rootChildren
          rootChildren = []
          next = pending.popLast()
        }
        while true {
          guard var current = next else {
            guard let popped = pending.popLast() else { break }
            next = popped
            continue
          }
          next = nil
          if isKnownUniquelyReferenced(&current) {
            if let el = current as? Element, !el.children.isEmpty {
              if el.children.count == 1 {
                next = el.children.removeLast()
                continue
              }
              pending.append(contentsOf: el.children)
              el.children = []
            } else if let frag = current as? DocumentFragment, !frag.children.isEmpty {
              if frag.children.count == 1 {
                next = frag.children.removeLast()
                continue
              }
              pending.append(contentsOf: frag.children)
              frag.children = []
            }
          }
        }
      }
    #endif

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
    private enum ServerWriteFrame {
      case node(DOM.Node, indent: Int, packed: Bool, preserveWhitespace: Bool)
      case literal(String)
      case closeTag(String)
      case prettyChildStart
      case prettyChildEnd
      case finishPrettyElement(tag: String, indent: Int)
      case finishBodyCompact(sprite: DOM.IconSprite, tag: String)
      case finishBodyPretty(sprite: DOM.IconSprite, tag: String, indent: Int)
      case finishDynamicSpriteSVG(element: DOM.Element, sprite: DOM.IconSprite)
    }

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
      Self.writeServerTree(self, to: &out, indent: indent, packed: packed, preserveWhitespace: preserveWhitespace)
    }

    @inline(__always)
    private static func appendServerString(
      _ text: String, to out: inout String, subBuffers: inout [String]
    ) {
      if subBuffers.isEmpty {
        out.append(text)
      } else {
        subBuffers[subBuffers.count - 1].append(text)
      }
    }

    @inline(__always)
    private static func appendServerIndent(
      _ level: Int, to out: inout String, subBuffers: inout [String]
    ) {
      let clamped = max(level, 0)
      guard clamped > 0 else { return }
      if subBuffers.isEmpty {
        for _ in 0..<clamped { out.append("  ") }
      } else {
        let idx = subBuffers.count - 1
        for _ in 0..<clamped { subBuffers[idx].append("  ") }
      }
    }

    @inline(__always)
    private static func currentServerUTF8Count(
      in out: String, subBuffers: [String]
    ) -> Int {
      subBuffers.isEmpty ? out.utf8.count : subBuffers[subBuffers.count - 1].utf8.count
    }

    @inline(__always)
    private static func removeLastServerScalar(
      from out: inout String, subBuffers: inout [String]
    ) {
      if subBuffers.isEmpty {
        out.unicodeScalars.removeLast()
      } else {
        subBuffers[subBuffers.count - 1].unicodeScalars.removeLast()
      }
    }

    @inline(__always)
    private static func writeServerAttributes(
      of element: DOM.Element, to out: inout String, subBuffers: inout [String]
    ) {
      if subBuffers.isEmpty {
        element.writeAttributes(to: &out)
      } else {
        element.writeAttributes(to: &subBuffers[subBuffers.count - 1])
      }
    }

    @inline(__always)
    private static func appendServerEscaped(
      _ value: String, quotes: Bool, to out: inout String, subBuffers: inout [String]
    ) {
      if subBuffers.isEmpty {
        appendEscapedHTML(value, quotes: quotes, to: &out)
      } else {
        appendEscapedHTML(value, quotes: quotes, to: &subBuffers[subBuffers.count - 1])
      }
    }

    /// Iteratively writes a server DOM subtree into `out` without call-stack
    /// recursion, supporting compact layout, `DOM.prettyHTML`, structured
    /// `HTMLText` interpolations, and `IconSprite` hoisting.
    internal static func writeServerTree(
      _ root: DOM.Node,
      to out: inout String,
      indent: Int,
      packed: Bool,
      preserveWhitespace: Bool
    ) {
      var stack: [ServerWriteFrame] = [
        .node(root, indent: indent, packed: packed, preserveWhitespace: preserveWhitespace)
      ]
      stack.reserveCapacity(64)
      var subBuffers: [String] = []
      var prettyWrittenCounts: [Int] = []
      var prettyChildStarts: [Int] = []

      while let frame = stack.popLast() {
        switch frame {
        case .literal(let text):
          appendServerString(text, to: &out, subBuffers: &subBuffers)

        case .closeTag(let tag):
          appendServerString("</", to: &out, subBuffers: &subBuffers)
          appendServerString(tag, to: &out, subBuffers: &subBuffers)
          appendServerString(">", to: &out, subBuffers: &subBuffers)

        case .prettyChildStart:
          appendServerString("\n", to: &out, subBuffers: &subBuffers)
          prettyChildStarts.append(currentServerUTF8Count(in: out, subBuffers: subBuffers))

        case .prettyChildEnd:
          let before = prettyChildStarts.removeLast()
          if currentServerUTF8Count(in: out, subBuffers: subBuffers) == before {
            removeLastServerScalar(from: &out, subBuffers: &subBuffers)
          } else {
            prettyWrittenCounts[prettyWrittenCounts.count - 1] += 1
          }

        case .finishPrettyElement(let tag, let elemIndent):
          let written = prettyWrittenCounts.removeLast()
          if written > 0 {
            appendServerString("\n", to: &out, subBuffers: &subBuffers)
            appendServerIndent(elemIndent, to: &out, subBuffers: &subBuffers)
          }
          appendServerString("</", to: &out, subBuffers: &subBuffers)
          appendServerString(tag, to: &out, subBuffers: &subBuffers)
          appendServerString(">", to: &out, subBuffers: &subBuffers)

        case .finishBodyCompact(let sprite, let tag):
          let bodyContent = subBuffers.removeLast()
          let needed =
            currentServerUTF8Count(in: out, subBuffers: subBuffers)
            + sprite.estimatedPendingBytes + bodyContent.utf8.count + 8
          if subBuffers.isEmpty {
            out.reserveCapacity(needed)
            sprite.writeRest(to: &out)
            out.append(bodyContent)
          } else {
            let idx = subBuffers.count - 1
            subBuffers[idx].reserveCapacity(needed)
            sprite.writeRest(to: &subBuffers[idx])
            subBuffers[idx].append(bodyContent)
          }
          appendServerString("</", to: &out, subBuffers: &subBuffers)
          appendServerString(tag, to: &out, subBuffers: &subBuffers)
          appendServerString(">", to: &out, subBuffers: &subBuffers)

        case .finishBodyPretty(let sprite, let tag, let elemIndent):
          let bodyContent = subBuffers.removeLast()
          var written = prettyWrittenCounts.removeLast()
          let needed =
            currentServerUTF8Count(in: out, subBuffers: subBuffers)
            + sprite.estimatedPendingBytes + bodyContent.utf8.count
            + max(elemIndent + 1, 0) * 2 + 16
          if subBuffers.isEmpty {
            out.reserveCapacity(needed)
          } else {
            subBuffers[subBuffers.count - 1].reserveCapacity(needed)
          }
          if sprite.hasPending {
            appendServerString("\n", to: &out, subBuffers: &subBuffers)
            appendServerIndent(elemIndent + 1, to: &out, subBuffers: &subBuffers)
            if subBuffers.isEmpty {
              sprite.writeRest(to: &out)
            } else {
              sprite.writeRest(to: &subBuffers[subBuffers.count - 1])
            }
            written += 1
          }
          appendServerString(bodyContent, to: &out, subBuffers: &subBuffers)
          if written > 0 {
            appendServerString("\n", to: &out, subBuffers: &subBuffers)
            appendServerIndent(elemIndent, to: &out, subBuffers: &subBuffers)
          }
          appendServerString("</", to: &out, subBuffers: &subBuffers)
          appendServerString(tag, to: &out, subBuffers: &subBuffers)
          appendServerString(">", to: &out, subBuffers: &subBuffers)

        case .finishDynamicSpriteSVG(let element, let sprite):
          let shapes = subBuffers.removeLast()
          let id = sprite.id(viewBox: element.currentAttributeValue("viewBox") ?? "", shapes: shapes)
          appendServerString("<svg", to: &out, subBuffers: &subBuffers)
          writeServerAttributes(of: element, to: &out, subBuffers: &subBuffers)
          appendServerString("><use href=\"#", to: &out, subBuffers: &subBuffers)
          appendServerEscaped(id, quotes: true, to: &out, subBuffers: &subBuffers)
          appendServerString("\"></use></svg>", to: &out, subBuffers: &subBuffers)

        case .node(let node, let nodeIndent, let nodePacked, let nodePreserve):
          if let text = node as? DOM.Text {
            if let structured = text.structuredNodes {
              var i = structured.count - 1
              while i >= 0 {
                stack.append(
                  .node(structured[i], indent: 0, packed: nodePreserve, preserveWhitespace: nodePreserve)
                )
                i -= 1
              }
            } else if text.isRaw {
              appendServerString(text.content, to: &out, subBuffers: &subBuffers)
            } else {
              appendServerEscaped(text.content, quotes: false, to: &out, subBuffers: &subBuffers)
            }
          } else if let fragment = node as? DOM.DocumentFragment {
            let layout = resolveChildLayout(
              children: fragment.children,
              parentPacked: nodePacked,
              parentPreserveWhitespace: nodePreserve,
              containerInline: false,
              containerPreservesWhitespace: false
            )
            if !layout.insertSpaces {
              var i = layout.flatChildren.count - 1
              while i >= 0 {
                stack.append(
                  .node(
                    layout.flatChildren[i],
                    indent: 0,
                    packed: layout.childPreserveWhitespace,
                    preserveWhitespace: layout.childPreserveWhitespace
                  )
                )
                i -= 1
              }
            } else {
              var i = layout.flatChildren.count - 1
              while i >= 0 {
                let child = layout.flatChildren[i]
                stack.append(.node(child, indent: nodeIndent, packed: false, preserveWhitespace: false))
                if i > 0 {
                  if DOM.prettyHTML {
                    stack.append(.literal("\n"))
                  } else if spaced(layout.flatChildren[i - 1], child) {
                    stack.append(.literal(" "))
                  }
                }
                i -= 1
              }
            }
          } else if let element = node as? DOM.Element {
            guard isValidHTMLSyntaxTagName(element.tag) else { continue }
            if let body = element.sanitizedRawText() {
              appendServerString("<", to: &out, subBuffers: &subBuffers)
              appendServerString(element.tag, to: &out, subBuffers: &subBuffers)
              writeServerAttributes(of: element, to: &out, subBuffers: &subBuffers)
              appendServerString(">", to: &out, subBuffers: &subBuffers)
              appendServerString(body, to: &out, subBuffers: &subBuffers)
              appendServerString("</", to: &out, subBuffers: &subBuffers)
              appendServerString(element.tag, to: &out, subBuffers: &subBuffers)
              appendServerString(">", to: &out, subBuffers: &subBuffers)
              continue
            }
            let preservesLeadingNewline = isWhitespacePreservingHTMLTag(element.tag, ns: element.ns)
            let layout = resolveChildLayout(
              children: element.children,
              parentPacked: nodePacked,
              parentPreserveWhitespace: nodePreserve,
              containerInline: element.inline,
              containerPreservesWhitespace: preservesLeadingNewline
            )
            if element.shouldRenderSelfClosing(flatChildren: layout.flatChildren) {
              appendServerString("<", to: &out, subBuffers: &subBuffers)
              appendServerString(element.tag, to: &out, subBuffers: &subBuffers)
              writeServerAttributes(of: element, to: &out, subBuffers: &subBuffers)
              appendServerString("/>", to: &out, subBuffers: &subBuffers)
              continue
            }
            // A static icon: its shapes once, as the page's symbol (`IconSprite`).
            if element.tag == "svg", let sprite = DOM.IconSprite.current {
              if let sym = element.staticSpriteSymbol, !DOM.IconSprite.optsOut(element) {
                if sprite.register(id: sym.id, viewBox: sym.viewBox, shapes: sym.shapes) {
                  appendServerString("<svg", to: &out, subBuffers: &subBuffers)
                  writeServerAttributes(of: element, to: &out, subBuffers: &subBuffers)
                  appendServerString("><use href=\"#", to: &out, subBuffers: &subBuffers)
                  appendServerEscaped(sym.id, quotes: true, to: &out, subBuffers: &subBuffers)
                  appendServerString("\"></use></svg>", to: &out, subBuffers: &subBuffers)
                  continue
                }
              } else if DOM.IconSprite.spritable(element) {
                var shapesBuf = ""
                shapesBuf.reserveCapacity(256)
                subBuffers.append(shapesBuf)
                stack.append(.finishDynamicSpriteSVG(element: element, sprite: sprite))
                var i = element.children.count - 1
                while i >= 0 {
                  stack.append(
                    .node(element.children[i], indent: 0, packed: false, preserveWhitespace: false)
                  )
                  i -= 1
                }
                continue
              }
            }
            if DOM.prettyHTML, layout.insertSpaces, !layout.flatChildren.isEmpty {
              appendServerIndent(nodeIndent, to: &out, subBuffers: &subBuffers)
              appendServerString("<", to: &out, subBuffers: &subBuffers)
              appendServerString(element.tag, to: &out, subBuffers: &subBuffers)
              writeServerAttributes(of: element, to: &out, subBuffers: &subBuffers)
              appendServerString(">", to: &out, subBuffers: &subBuffers)
              prettyWrittenCounts.append(0)
              if case .html = element.ns, element.tag == "body", let sprite = DOM.IconSprite.current {
                var bodyContent = ""
                bodyContent.reserveCapacity(min(max(4096, layout.flatChildren.count * 256), 65_536))
                subBuffers.append(bodyContent)
                stack.append(.finishBodyPretty(sprite: sprite, tag: element.tag, indent: nodeIndent))
              } else {
                stack.append(.finishPrettyElement(tag: element.tag, indent: nodeIndent))
              }
              var i = layout.flatChildren.count - 1
              while i >= 0 {
                stack.append(.prettyChildEnd)
                stack.append(
                  .node(layout.flatChildren[i], indent: nodeIndent + 1, packed: false, preserveWhitespace: false)
                )
                stack.append(.prettyChildStart)
                i -= 1
              }
              continue
            }
            appendServerString("<", to: &out, subBuffers: &subBuffers)
            appendServerString(element.tag, to: &out, subBuffers: &subBuffers)
            writeServerAttributes(of: element, to: &out, subBuffers: &subBuffers)
            appendServerString(">", to: &out, subBuffers: &subBuffers)
            // HTML5 strips a single leading LF immediately after `<pre>`, `<textarea>`,
            // or `<listing>` during parsing; CR is escaped as `&#13;`, so compensate for LF only.
            if preservesLeadingNewline, startsWithNewline(layout.flatChildren) {
              appendServerString("\n", to: &out, subBuffers: &subBuffers)
            }
            if element.tag == "svg", layout.flatChildren.isEmpty, let sym = element.staticSpriteSymbol {
              appendServerString(sym.shapes, to: &out, subBuffers: &subBuffers)
              appendServerString("</", to: &out, subBuffers: &subBuffers)
              appendServerString(element.tag, to: &out, subBuffers: &subBuffers)
              appendServerString(">", to: &out, subBuffers: &subBuffers)
              continue
            }
            if case .html = element.ns, element.tag == "body", let sprite = DOM.IconSprite.current {
              var bodyContent = ""
              bodyContent.reserveCapacity(min(max(4096, layout.flatChildren.count * 256), 65_536))
              subBuffers.append(bodyContent)
              stack.append(.finishBodyCompact(sprite: sprite, tag: element.tag))
            } else {
              stack.append(.closeTag(element.tag))
            }
            var i = layout.flatChildren.count - 1
            while i >= 0 {
              let child = layout.flatChildren[i]
              stack.append(
                .node(
                  child,
                  indent: 0,
                  packed: layout.childPreserveWhitespace,
                  preserveWhitespace: layout.childPreserveWhitespace
                )
              )
              if layout.insertSpaces, i > 0, spaced(layout.flatChildren[i - 1], child) {
                stack.append(.literal(" "))
              }
              i -= 1
            }
          } else {
            if subBuffers.isEmpty {
              node.write(to: &out, indent: nodeIndent, packed: nodePacked, preserveWhitespace: nodePreserve)
            } else {
              node.write(
                to: &subBuffers[subBuffers.count - 1],
                indent: nodeIndent,
                packed: nodePacked,
                preserveWhitespace: nodePreserve
              )
            }
          }
        }
      }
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
    #endif

    /// Shared child-layout decision used identically by server serialization,
    /// client virtual serialization, and live DOM materialization.
    internal struct ChildLayout {
      let flatChildren: [Node]
      let childPreserveWhitespace: Bool
      let insertSpaces: Bool
    }

    internal static func resolveChildLayout(
      children: [Node],
      parentPacked: Bool,
      parentPreserveWhitespace: Bool,
      containerInline: Bool,
      containerPreservesWhitespace: Bool
    ) -> ChildLayout {
      let flatChildren = flattenFragments(children)
      let preserves = parentPreserveWhitespace || containerPreservesWhitespace
      let isPacked = parentPacked || preserves || containerInline || containsDirectText(flatChildren)
      return ChildLayout(
        flatChildren: flatChildren,
        childPreserveWhitespace: preserves,
        insertSpaces: !isPacked
      )
    }

    /// The tags that flow inline by default (HTML's phrasing content):
    /// whitespace beside one is a visible space. Shared across server, client,
    /// and live DOM materialization without `Set<String>` / `String.==`.
    internal static func isPhrasingTag(_ tag: String) -> Bool {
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
      #if CLIENT
        if element.id >= 0 {
          return asciiLowercased(element.tagName)
        }
      #endif
      return element.tag
    }

    internal static func isPhrasing(_ node: Node) -> Bool {
      if let element = node as? Element {
        guard !isInertInHTML(element) else { return false }
        return isPhrasingTag(asciiLowercased(effectiveTag(of: element)))
      }
      return node is Text
    }

    /// Whether two siblings keep a space between them, peering through
    /// `DocumentFragment` boundaries and skipping inert virtual elements so
    /// empty, block, or invalid nodes never distort phrasing spacing.
    internal static func spaced(_ a: Node, _ b: Node) -> Bool {
      guard let left = lastEffectiveNode(a), let right = firstEffectiveNode(b) else { return false }
      return isPhrasing(left) || isPhrasing(right)
    }

    /// Standard namespace URIs for foreign XML, XLink, and XMLNS attributes.
    public static let xmlNamespaceURI = "http://www.w3.org/XML/1998/namespace"
    public static let xlinkNamespaceURI = "http://www.w3.org/1999/xlink"
    public static let xmlnsNamespaceURI = "http://www.w3.org/2000/xmlns/"

    /// Resolves the namespace URI for foreign XML, XLink, and XMLNS attributes
    /// on SVG/MathML elements, matching HTML5 foreign-attribute adjustment rules.
    internal static func foreignAttributeNamespaceURI(
      for name: String,
      ns: DOM.Namespace
    ) -> String? {
      if case .html = ns { return nil }
      return foreignAttributeNamespaceURI(for: name)
    }

    internal static func foreignAttributeNamespaceURI(for name: String) -> String? {
      if stringEquals(name, "xmlns") {
        return xmlnsNamespaceURI
      }
      let bytes = Array(name.utf8)
      var colonIndex = -1
      var i = 0
      while i < bytes.count {
        if bytes[i] == 0x3A {  // ':'
          if colonIndex >= 0 { return nil }
          colonIndex = i
        }
        i += 1
      }
      guard colonIndex > 0, colonIndex + 1 < bytes.count else { return nil }
      let local = String(decoding: bytes[(colonIndex + 1)..<bytes.count], as: UTF8.self)
      if colonIndex == 3
        && bytes[0] == 0x78 && bytes[1] == 0x6D && bytes[2] == 0x6C  // "xml"
      {
        return isValidXMLNCName(local) ? xmlNamespaceURI : nil
      }
      if colonIndex == 5
        && bytes[0] == 0x78 && bytes[1] == 0x6D && bytes[2] == 0x6C
        && bytes[3] == 0x6E && bytes[4] == 0x73  // "xmlns"
      {
        return isValidXMLNCName(local) ? xmlnsNamespaceURI : nil
      }
      if colonIndex == 5
        && bytes[0] == 0x78 && bytes[1] == 0x6C && bytes[2] == 0x69
        && bytes[3] == 0x6E && bytes[4] == 0x6B  // "xlink"
      {
        if stringEquals(local, "href")
          || stringEquals(local, "title")
          || stringEquals(local, "show")
          || stringEquals(local, "actuate")
          || stringEquals(local, "role")
          || stringEquals(local, "arcrole")
          || stringEquals(local, "type")
        {
          return xlinkNamespaceURI
        }
      }
      return nil
    }

    public static func isValidTagName(_ name: String) -> Bool {
      isValidTagName(name, ns: .html)
    }

    public static func isValidTagName(_ name: String, ns: DOM.Namespace) -> Bool {
      switch ns {
      case .html:
        return isValidHTMLSyntaxTagName(name)
      case .svg, .mathml:
        return isValidXMLName(name)
      }
    }

    /// HTML5 tag-open state requires an ASCII alphabetic first byte and no
    /// HTML syntax delimiters, controls, or Unicode noncharacters.
    internal static func isValidHTMLSyntaxTagName(_ name: String) -> Bool {
      guard let first = name.utf8.first,
        (first >= 0x41 && first <= 0x5A) || (first >= 0x61 && first <= 0x7A)
      else {
        return false
      }
      return isValidMarkupName(name)
    }

    private static func isXMLNameStartScalar(_ scalar: Unicode.Scalar) -> Bool {
      let v = scalar.value
      if v < 0x80 {
        return (v >= 0x41 && v <= 0x5A)
          || (v >= 0x61 && v <= 0x7A)
          || v == 0x3A
          || v == 0x5F
      }
      return (v >= 0xC0 && v <= 0xD6)
        || (v >= 0xD8 && v <= 0xF6)
        || (v >= 0xF8 && v <= 0x2FF)
        || (v >= 0x370 && v <= 0x37D)
        || (v >= 0x37F && v <= 0x1FFF)
        || (v >= 0x200C && v <= 0x200D)
        || (v >= 0x2070 && v <= 0x218F)
        || (v >= 0x2C00 && v <= 0x2FEF)
        || (v >= 0x3001 && v <= 0xD7FF)
        || (v >= 0xF900 && v <= 0xFDCF)
        || (v >= 0xFDF0 && v <= 0xFFFD)
        || (v >= 0x10000 && v <= 0xEFFFF)
    }

    private static func isXMLNameScalar(_ scalar: Unicode.Scalar) -> Bool {
      let v = scalar.value
      if v < 0x80 {
        return (v >= 0x41 && v <= 0x5A)
          || (v >= 0x61 && v <= 0x7A)
          || (v >= 0x30 && v <= 0x39)
          || v == 0x2D
          || v == 0x2E
          || v == 0x3A
          || v == 0x5F
      }
      return isXMLNameStartScalar(scalar)
        || v == 0xB7
        || (v >= 0x0300 && v <= 0x036F)
        || (v >= 0x203F && v <= 0x2040)
    }

    internal static func isValidXMLName(_ name: String) -> Bool {
      let scalars = name.unicodeScalars
      guard let first = scalars.first, isXMLNameStartScalar(first) else { return false }
      var idx = scalars.index(after: scalars.startIndex)
      while idx < scalars.endIndex {
        if !isXMLNameScalar(scalars[idx]) { return false }
        idx = scalars.index(after: idx)
      }
      return true
    }

    internal static func isValidXMLNCName(_ name: String) -> Bool {
      guard !stringIsEmpty(name) else { return false }
      for byte in name.utf8 where byte == 0x3A { return false }
      return isValidXMLName(name)
    }

    /// Whether `node` is an invalid virtual element that produces no output in
    /// HTML serialization and must be skipped during content and spacing scans.
    internal static func isInertInHTML(_ node: Node) -> Bool {
      guard let element = node as? Element else { return false }
      return element.id < 0 && !isValidHTMLSyntaxTagName(element.tag)
    }

    /// Whether an HTML element uses the RCDATA text-only content model
    /// (`<title>` and `<textarea>`).
    internal static func isHTMLRCDATAElement(tag: String, ns: DOM.Namespace) -> Bool {
      guard case .html = ns else { return false }
      let lower = asciiLowercased(tag)
      return stringEquals(lower, "title") || stringEquals(lower, "textarea")
    }

    /// Whether an element is an HTML `<template>` whose children live inside
    /// its `HTMLTemplateElement.content` document fragment.
    internal static func isHTMLTemplateElement(tag: String, ns: DOM.Namespace) -> Bool {
      guard case .html = ns else { return false }
      return stringEquals(asciiLowercased(tag), "template")
    }

    internal static func isPlainTextNode(_ node: Node) -> Bool {
      guard let text = node as? Text else { return false }
      return text.id >= 0 || (!text.isRaw && text.structuredNodes == nil)
    }

    internal static func sanitizedRCDATAChildrenIfNeeded(_ nodes: [Node]) -> [Node]? {
      var allPlain = true
      for node in nodes {
        if !isPlainTextNode(node) {
          allPlain = false
          break
        }
      }
      if allPlain { return nil }
      return sanitizedRCDATAChildren(nodes)
    }

    internal static func sanitizedRCDATAChildren(_ nodes: [Node]) -> [Node] {
      var allPlain = true
      for node in nodes {
        if !isPlainTextNode(node) {
          allPlain = false
          break
        }
      }
      if allPlain { return nodes }
      var result: [Node] = []
      var stack: [Node] = []
      var i = nodes.count - 1
      while i >= 0 {
        stack.append(nodes[i])
        i -= 1
      }
      while let current = stack.popLast() {
        if isPlainTextNode(current) {
          result.append(current)
        } else if let fragment = current as? DocumentFragment, fragment.id < 0 {
          var j = fragment.children.count - 1
          while j >= 0 {
            stack.append(fragment.children[j])
            j -= 1
          }
        }
      }
      return result
    }

    public static func isValidAttributeName(_ name: String) -> Bool {
      isValidMarkupName(name)
    }

    /// Whether `tag` is an HTML void element (ASCII case-insensitive), which
    /// cannot have children and never emits a closing tag.
    public static func isHTMLVoidTag(_ tag: String) -> Bool {
      let lower = asciiLowercased(tag)
      guard let first = lower.utf8.first else { return false }
      switch first {
      case 97:  // 'a'
        return stringEquals(lower, "area")
      case 98:  // 'b'
        return stringEquals(lower, "base")
          || stringEquals(lower, "basefont")
          || stringEquals(lower, "bgsound")
          || stringEquals(lower, "br")
      case 99:  // 'c'
        return stringEquals(lower, "col")
      case 101:  // 'e'
        return stringEquals(lower, "embed")
      case 102:  // 'f'
        return stringEquals(lower, "frame")
      case 104:  // 'h'
        return stringEquals(lower, "hr")
      case 105:  // 'i'
        return stringEquals(lower, "img") || stringEquals(lower, "input")
      case 107:  // 'k'
        return stringEquals(lower, "keygen")
      case 108:  // 'l'
        return stringEquals(lower, "link")
      case 109:  // 'm'
        return stringEquals(lower, "meta")
      case 112:  // 'p'
        return stringEquals(lower, "param")
      case 115:  // 's'
        return stringEquals(lower, "source")
      case 116:  // 't'
        return stringEquals(lower, "track")
      case 119:  // 'w'
        return stringEquals(lower, "wbr")
      default:
        return false
      }
    }

    internal static func isHTMLVoidElement(tag: String, ns: DOM.Namespace) -> Bool {
      guard case .html = ns else { return false }
      return isHTMLVoidTag(tag)
    }

    /// Centralized closing behavior shared across server and client serializers:
    /// HTML elements derive void status solely from their ASCII-lowercased tag name
    /// (non-void HTML elements always emit closing tags); foreign SVG/MathML elements
    /// use self-closing syntax only when requested and empty.
    internal final func shouldRenderSelfClosing(flatChildren: [Node]) -> Bool {
      if case .html = ns {
        return Self.isHTMLVoidTag(tag)
      }
      guard selfClosing && flatChildren.isEmpty else { return false }
      #if SERVER
        if stringEquals(tag, "svg"), staticSpriteSymbol != nil { return false }
      #endif
      return true
    }

    /// HTML syntax delimiters, controls and Unicode noncharacters are forbidden.
    /// Colons are valid in qualified names such as xlink:href.
    internal static func isValidMarkupName(_ name: String) -> Bool {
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
    internal final func normalizedAttributeName(_ key: String) -> String {
      if case .html = ns {
        return Self.asciiLowercased(key)
      }
      return key
    }

    @inline(__always)
    private static func attributeKeyBytes(_ name: String, foldASCII: Bool) -> [UInt8] {
      var bytes = Array(name.utf8)
      if foldASCII {
        var i = 0
        while i < bytes.count {
          let b = bytes[i]
          if b >= 65 && b <= 90 { bytes[i] = b + 32 }
          i += 1
        }
      }
      return bytes
    }

    /// Deduplicates attributes in O(N) keeping the last occurrence: ASCII-folded
    /// for HTML elements and exact UTF-8 for foreign (SVG/MathML) elements.
    package static func normalizedAttributes(
      _ attrs: [(String, String)], ns: DOM.Namespace
    ) -> [(String, String)] {
      guard !attrs.isEmpty else { return attrs }
      let foldASCII: Bool
      if case .html = ns { foldASCII = true } else { foldASCII = false }
      if attrs.count == 1 {
        guard foldASCII else { return attrs }
        let lower = asciiLowercased(attrs[0].0)
        return stringEquals(lower, attrs[0].0) ? attrs : [(lower, attrs[0].1)]
      }
      var seen: Set<[UInt8]> = []
      seen.reserveCapacity(attrs.count)
      var dedupReversed: [(String, String)] = []
      dedupReversed.reserveCapacity(attrs.count)
      var changed = false
      var idx = attrs.count - 1
      while idx >= 0 {
        let (key, value) = attrs[idx]
        let keyBytes = attributeKeyBytes(key, foldASCII: foldASCII)
        if seen.insert(keyBytes).inserted {
          if foldASCII {
            let lowered = asciiLowercased(key)
            if !stringEquals(lowered, key) { changed = true }
            dedupReversed.append((lowered, value))
          } else {
            dedupReversed.append((key, value))
          }
        } else {
          changed = true
        }
        idx -= 1
      }
      guard changed else { return attrs }
      return Array(dedupReversed.reversed())
    }

    /// Iteratively flattens non-live `DOM.DocumentFragment` nodes and skips
    /// inert invalid virtual elements so sibling spacing and leading-newline
    /// inspection see effective emitted children only.
    internal static func flattenFragments(_ nodes: [Node]) -> [Node] {
      var needsWork = false
      for node in nodes {
        if isInertInHTML(node) {
          needsWork = true
          break
        }
        if let fragment = node as? DocumentFragment {
          #if CLIENT
            if fragment.id < 0 { needsWork = true; break }
          #else
            needsWork = true; break
          #endif
        }
      }
      guard needsWork else { return nodes }
      var out: [Node] = []
      out.reserveCapacity(nodes.count)
      var stack: [Node] = []
      var i = nodes.count - 1
      while i >= 0 {
        stack.append(nodes[i])
        i -= 1
      }
      while let current = stack.popLast() {
        if isInertInHTML(current) {
          continue
        }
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

    internal static func firstEffectiveNode(_ node: Node) -> Node? {
      if isInertInHTML(node) { return nil }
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
        if isInertInHTML(current) { continue }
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

    internal static func lastEffectiveNode(_ node: Node) -> Node? {
      if isInertInHTML(node) { return nil }
      guard let fragment = node as? DocumentFragment else { return node }
      #if CLIENT
        if fragment.id >= 0 { return fragment }
      #endif
      var stack: [Node] = fragment.children
      while let current = stack.popLast() {
        if isInertInHTML(current) { continue }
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
    /// strip a single leading LF during parsing (`pre`, `textarea`, `listing`).
    /// Uses ASCII case-folding so mixed-case tag names match HTML5 rules (WASM-safe).
    internal static func isWhitespacePreservingHTMLTag(_ tag: String, ns: DOM.Namespace) -> Bool {
      guard case .html = ns else { return false }
      let lower = asciiLowercased(tag)
      return stringEquals(lower, "pre")
        || stringEquals(lower, "textarea")
        || stringEquals(lower, "listing")
    }

    /// Whether the first emitted byte of `nodes` is LF (`\n`). CR is escaped as
    /// `&#13;` in ordinary HTML text and RCDATA, so HTML5 leading-newline
    /// stripping only affects a literal leading LF. Inert virtual elements are
    /// skipped and structured `HTMLText` nodes are traversed in order.
    internal static func startsWithNewline(_ nodes: [Node]) -> Bool {
      var stack: [Node] = []
      var i = nodes.count - 1
      while i >= 0 {
        stack.append(nodes[i])
        i -= 1
      }
      while let node = stack.popLast() {
        if isInertInHTML(node) {
          continue
        } else if let text = node as? Text {
          if let structured = text.structuredNodes {
            var j = structured.count - 1
            while j >= 0 {
              stack.append(structured[j])
              j -= 1
            }
          } else if let first = text.effectiveText.utf8.first {
            return first == 0x0A
          }
        } else if let fragment = node as? DocumentFragment {
          let resolved = Element.effectiveFragmentChildren(fragment)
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

    #if !CLIENT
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
          if isInertInHTML(node) {
            continue
          } else if let text = node as? Text {
            if let structured = text.structuredNodes {
              var j = structured.count - 1
              while j >= 0 {
                stack.append(structured[j])
                j -= 1
              }
            } else if let first = textContent(text).utf8.first {
              return first == 0x0A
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
    #endif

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

    /// Returns the current value of attribute `name`, reading from the live
    /// browser DOM for hydrated client elements (`id >= 0`) and from stored
    /// `attributes` for virtual and server elements.
    open func currentAttributeValue(_ name: String) -> String? {
      #if CLIENT
        if id >= 0 {
          return getAttribute(name)
        }
      #endif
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

    /// Returns the element's DOM namespace URI (live `Element.namespaceURI` for
    /// hydrated client nodes, or `ns.rawValue` for virtual/server elements).
    public var namespaceURI: String? {
      #if CLIENT
        if id >= 0 {
          return readBridgeString(initialCapacity: 64) { element_getNamespaceURI(id, $0, $1) }
        }
      #endif
      return ns.rawValue
    }

    /// Sets an attribute with an explicit XML namespace URI (`Element.setAttributeNS`)
    /// on live browser nodes, or stores the qualified name on virtual/server elements.
    @discardableResult
    open func setAttributeNS(
      _ namespaceURI: String?,
      _ qualifiedName: String,
      _ value: String
    ) -> Self {
      guard Self.isValidAttributeName(qualifiedName) else { return self }
      #if CLIENT
        if id >= 0 {
          var nameBuffer = Array(qualifiedName.utf8)
          nameBuffer.append(0)
          var valueBuffer = Array(value.utf8)
          valueBuffer.append(0)
          if let nsURI = namespaceURI {
            var nsBuffer = Array(nsURI.utf8)
            nsBuffer.append(0)
            nsBuffer.withUnsafeBufferPointer { nsBufPtr in
              nsBufPtr.baseAddress!.withMemoryRebound(to: CChar.self, capacity: nsBuffer.count) { nsPtr in
                nameBuffer.withUnsafeBufferPointer { nameBufPtr in
                  nameBufPtr.baseAddress!.withMemoryRebound(to: CChar.self, capacity: nameBuffer.count) { namePtr in
                    valueBuffer.withUnsafeBufferPointer { valBufPtr in
                      valBufPtr.baseAddress!.withMemoryRebound(to: CChar.self, capacity: valueBuffer.count) { valPtr in
                        element_setAttributeNS(
                          id,
                          nsPtr, Int32(nsBuffer.count - 1),
                          namePtr, Int32(nameBuffer.count - 1),
                          valPtr, Int32(valueBuffer.count - 1)
                        )
                      }
                    }
                  }
                }
              }
            }
          } else {
            let emptyNS: [CChar] = [0]
            emptyNS.withUnsafeBufferPointer { nsBufPtr in
              nameBuffer.withUnsafeBufferPointer { nameBufPtr in
                nameBufPtr.baseAddress!.withMemoryRebound(to: CChar.self, capacity: nameBuffer.count) { namePtr in
                  valueBuffer.withUnsafeBufferPointer { valBufPtr in
                    valBufPtr.baseAddress!.withMemoryRebound(to: CChar.self, capacity: valueBuffer.count) { valPtr in
                      element_setAttributeNS(
                        id,
                        nsBufPtr.baseAddress!, -1,
                        namePtr, Int32(nameBuffer.count - 1),
                        valPtr, Int32(valueBuffer.count - 1)
                      )
                    }
                  }
                }
              }
            }
          }
          return self
        }
      #endif
      return addingAttribute(qualifiedName, value)
    }

    internal static func applyLiveAttribute(
      elementID: Int32,
      namespaceURI: String?,
      name: String,
      value: String,
      using bridge: inout ActiveLiveDOMMutator
    ) {
      guard isValidAttributeName(name) else { return }
      let isForeign: Bool
      if let liveNS = namespaceURI {
        isForeign = !stringEquals(liveNS, DOM.Namespace.html.rawValue)
      } else {
        isForeign = true
      }
      if isForeign, let attrNS = foreignAttributeNamespaceURI(for: name) {
        bridge.setAttributeNS(elementID, attrNS, name, value)
      } else {
        bridge.setAttribute(elementID, name, value)
      }
    }

    #if !CLIENT
      internal static func applyLiveAttribute<M: LiveDOMMutating>(
        elementID: Int32,
        namespaceURI: String?,
        name: String,
        value: String,
        using bridge: inout M
      ) {
        withUnsafeMutablePointer(to: &bridge) { ptr in
          var adapter = ActiveLiveDOMMutator(ptr)
          applyLiveAttribute(
            elementID: elementID,
            namespaceURI: namespaceURI,
            name: name,
            value: value,
            using: &adapter
          )
        }
      }
    #endif

    #if CLIENT
      package static func templateContentFragment(for elementID: Int32) -> DOM.DocumentFragment? {
        guard elementID >= 0 else { return nil }
        let contentID = dom_templateContent(elementID)
        return contentID >= 0 ? DOM.DocumentFragment(id: contentID) : nil
      }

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
        appendRenderedLiveNode(id: id, reader: BridgeLiveDOMReader(), to: &out)
      }

      public var outerHTML: String {
        guard id >= 0 else { return "" }
        return readBridgeString(initialCapacity: 16_384) { element_getOuterHTML(id, $0, $1) } ?? ""
      }

      @discardableResult
      open func setAttribute(_ name: String, _ value: String) -> Self {
        guard Self.isValidAttributeName(name) else { return self }
        if id < 0 { return addingAttribute(name, value) }
        if let attrNS = Self.foreignAttributeNamespaceURI(for: name) {
          let liveNS = self.namespaceURI
          let isForeign: Bool
          if let liveNS {
            isForeign = !stringEquals(liveNS, DOM.Namespace.html.rawValue)
          } else {
            isForeign = true
          }
          if isForeign {
            return setAttributeNS(attrNS, name, value)
          }
        }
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

      public func getAttributeNS(_ namespaceURI: String?, _ localName: String) -> String? {
        if id < 0 {
          return getAttribute(localName)
        }
        var localBuffer = Array(localName.utf8)
        localBuffer.append(0)
        let localLen = Int32(localBuffer.count - 1)
        if let nsURI = namespaceURI {
          var nsBuffer = Array(nsURI.utf8)
          nsBuffer.append(0)
          let nsLen = Int32(nsBuffer.count - 1)
          return nsBuffer.withUnsafeBufferPointer { nsBufPtr in
            nsBufPtr.baseAddress!.withMemoryRebound(to: CChar.self, capacity: nsBuffer.count) { nsPtr in
              localBuffer.withUnsafeBufferPointer { localBufPtr in
                localBufPtr.baseAddress!.withMemoryRebound(to: CChar.self, capacity: localBuffer.count) { localPtr in
                  readBridgeString(initialCapacity: 4096) {
                    element_getAttributeNS(id, nsPtr, nsLen, localPtr, localLen, $0, $1)
                  }
                }
              }
            }
          }
        } else {
          let emptyNS: [CChar] = [0]
          return emptyNS.withUnsafeBufferPointer { nsBufPtr in
            localBuffer.withUnsafeBufferPointer { localBufPtr in
              localBufPtr.baseAddress!.withMemoryRebound(to: CChar.self, capacity: localBuffer.count) { localPtr in
                readBridgeString(initialCapacity: 4096) {
                  element_getAttributeNS(id, nsBufPtr.baseAddress!, -1, localPtr, localLen, $0, $1)
                }
              }
            }
          }
        }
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

  @_extern(wasm, module: "env", name: "element_setAttributeNS")
  func element_setAttributeNS(
    _ elementID: Int32,
    _ nsPointer: UnsafePointer<CChar>, _ nsLen: Int32,
    _ namePointer: UnsafePointer<CChar>, _ nameLen: Int32,
    _ valuePointer: UnsafePointer<CChar>, _ valueLen: Int32)

  @_extern(wasm, module: "env", name: "element_getAttributeNS")
  func element_getAttributeNS(
    _ elementID: Int32,
    _ nsPointer: UnsafePointer<CChar>, _ nsLen: Int32,
    _ localPointer: UnsafePointer<CChar>, _ localLen: Int32,
    _ buffer: UnsafeMutablePointer<UInt8>, _ bufferLen: Int32
  ) -> Int32

  @_extern(wasm, module: "env", name: "element_getNamespaceURI")
  func element_getNamespaceURI(
    _ elementID: Int32, _ buffer: UnsafeMutablePointer<UInt8>, _ bufferLen: Int32
  ) -> Int32

  @_extern(wasm, module: "env", name: "processingInstruction_target")
  func dom_processingInstructionTarget(
    _ nodeID: Int32, _ buffer: UnsafeMutablePointer<UInt8>, _ bufferLen: Int32
  ) -> Int32

  @_extern(wasm, module: "env", name: "processingInstruction_data")
  func dom_processingInstructionData(
    _ nodeID: Int32, _ buffer: UnsafeMutablePointer<UInt8>, _ bufferLen: Int32
  ) -> Int32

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

internal func hasHTMLSpecialByte(_ value: String, quotes: Bool) -> Bool {
  for byte in value.utf8 where byte == 38 || byte == 60 || byte == 62 || byte == 13 || (quotes && byte == 34) {
    return true
  }
  return false
}

internal func appendEscapedHTMLBytesUnchecked(_ value: String, quotes: Bool, to out: inout [UInt8]) {
  out.reserveCapacity(out.count + value.utf8.count + (value.utf8.count >> 3) + 16)
  for byte in value.utf8 {
    if byte == 38 {
      out.append(38); out.append(97); out.append(109); out.append(112); out.append(59)  // &amp;
    } else if byte == 60 {
      out.append(38); out.append(108); out.append(116); out.append(59)  // &lt;
    } else if byte == 62 {
      out.append(38); out.append(103); out.append(116); out.append(59)  // &gt;
    } else if byte == 13 {
      out.append(38); out.append(35); out.append(49); out.append(51); out.append(59)  // &#13;
    } else if quotes && byte == 34 {
      out.append(38); out.append(113); out.append(117); out.append(111); out.append(116); out.append(59)  // &quot;
    } else {
      out.append(byte)
    }
  }
}

#if !SERVER
  internal func escapeHTMLBytes(_ value: String, quotes: Bool) -> String {
    guard hasHTMLSpecialByte(value, quotes: quotes) else { return value }
    var bytes: [UInt8] = []
    appendEscapedHTMLBytesUnchecked(value, quotes: quotes, to: &bytes)
    return String(decoding: bytes, as: UTF8.self)
  }
#endif

/// Appends `value`'s UTF-8 bytes to `out` with `&`, `<`, and `>` (and `"` and CR when
/// `quotes` is true) escaped in a single pass with zero intermediate copies.
internal func appendEscapedHTMLBytes(_ value: String, quotes: Bool, to out: inout [UInt8]) {
  if !hasHTMLSpecialByte(value, quotes: quotes) {
    out.append(contentsOf: value.utf8)
    return
  }
  appendEscapedHTMLBytesUnchecked(value, quotes: quotes, to: &out)
}

internal protocol LiveDOMReading {
  func nodeType(of id: Int32) -> Int32
  func tagName(of id: Int32) -> String
  func namespaceURI(of id: Int32) -> String?
  func attributeNames(of id: Int32) -> String?
  func attributeValue(of id: Int32, name: String) -> String?
  func textContent(of id: Int32) -> String
  func processingInstructionTarget(of id: Int32) -> String
  func processingInstructionData(of id: Int32) -> String
  func innerHTML(of id: Int32) -> String
  func childIDs(of id: Int32) -> [Int32]
}

#if CLIENT
internal typealias ActiveLiveDOMReader = BridgeLiveDOMReader
#else
internal struct ActiveLiveDOMReader: LiveDOMReading {
  private let base: any LiveDOMReading
  init(_ base: any LiveDOMReading) { self.base = base }
  func nodeType(of id: Int32) -> Int32 { base.nodeType(of: id) }
  func tagName(of id: Int32) -> String { base.tagName(of: id) }
  func namespaceURI(of id: Int32) -> String? { base.namespaceURI(of: id) }
  func attributeNames(of id: Int32) -> String? { base.attributeNames(of: id) }
  func attributeValue(of id: Int32, name: String) -> String? { base.attributeValue(of: id, name: name) }
  func textContent(of id: Int32) -> String { base.textContent(of: id) }
  func processingInstructionTarget(of id: Int32) -> String { base.processingInstructionTarget(of: id) }
  func processingInstructionData(of id: Int32) -> String { base.processingInstructionData(of: id) }
  func innerHTML(of id: Int32) -> String { base.innerHTML(of: id) }
  func childIDs(of id: Int32) -> [Int32] { base.childIDs(of: id) }
}

internal func appendRenderedLiveNode<R: LiveDOMReading>(
  id rootID: Int32,
  reader: R,
  to out: inout [UInt8]
) {
  appendRenderedLiveNode(id: rootID, reader: ActiveLiveDOMReader(reader), to: &out)
}
#endif

internal enum LiveRenderFrame {
  case node(Int32)
  case closeTag(String)
}

internal func liveChildrenStartWithNewline(_ childIDs: [Int32], reader: ActiveLiveDOMReader) -> Bool {
  var stack: [Int32] = []
  var i = childIDs.count - 1
  while i >= 0 {
    stack.append(childIDs[i])
    i -= 1
  }
  while let currentID = stack.popLast() {
    let kind = reader.nodeType(of: currentID)
    if kind == 3 || kind == 4 {
      let text = reader.textContent(of: currentID)
      if let first = text.utf8.first {
        return first == 0x0A
      }
    } else if kind == 11 {
      let nested = reader.childIDs(of: currentID)
      var j = nested.count - 1
      while j >= 0 {
        stack.append(nested[j])
        j -= 1
      }
    } else {
      return false
    }
  }
  return false
}

/// Serializes a live browser-backed DOM subtree iteratively without mutating
/// the live document, routing every descendant HTML `<script>` and `<style>`
/// (as well as `<template>` contents) through `DOM.Element.sanitizedRawText`
/// while keeping foreign SVG/MathML elements on escaped character data.
internal func appendRenderedLiveNode(
  id rootID: Int32,
  reader: ActiveLiveDOMReader,
  to out: inout [UInt8]
) {
  guard rootID >= 0 else { return }
  var stack: [LiveRenderFrame] = [.node(rootID)]
  stack.reserveCapacity(64)
  while let frame = stack.popLast() {
    switch frame {
    case .closeTag(let tag):
      out.append(60)  // '<'
      out.append(47)  // '/'
      out.append(contentsOf: tag.utf8)
      out.append(62)  // '>'
    case .node(let nodeID):
      let kind = reader.nodeType(of: nodeID)
      if kind == 3 || kind == 4 {
        appendEscapedHTMLBytes(reader.textContent(of: nodeID), quotes: false, to: &out)
      } else if kind == 7 {
        let target = reader.processingInstructionTarget(of: nodeID)
        guard !stringIsEmpty(target) else { continue }
        let data = reader.processingInstructionData(of: nodeID)
        out.append(60)  // '<'
        out.append(63)  // '?'
        out.append(contentsOf: target.utf8)
        out.append(32)  // ' '
        out.append(contentsOf: data.utf8)
        out.append(62)  // '>'
      } else if kind == 8 {
        let content = reader.textContent(of: nodeID)
        out.append(contentsOf: [60, 33, 45, 45])  // <!--
        out.append(contentsOf: DOM.Comment.sanitizeHTMLComment(content).utf8)
        out.append(contentsOf: [45, 45, 62])  // -->
      } else if kind == 11 {
        let children = reader.childIDs(of: nodeID)
        var i = children.count - 1
        while i >= 0 {
          stack.append(.node(children[i]))
          i -= 1
        }
      } else if kind == 1 {
        let rawTag = reader.tagName(of: nodeID)
        let liveNS = reader.namespaceURI(of: nodeID)
        let ns: DOM.Namespace
        let isForeign: Bool
        if let liveNS, stringEquals(liveNS, DOM.Namespace.html.rawValue) {
          ns = .html
          isForeign = false
        } else if let liveNS, stringEquals(liveNS, DOM.Namespace.mathml.rawValue) {
          ns = .mathml
          isForeign = true
        } else {
          ns = .svg
          isForeign = true
        }
        let tag = isForeign ? rawTag : DOM.Element.asciiLowercased(rawTag)
        guard DOM.Element.isValidHTMLSyntaxTagName(tag) else { continue }

        var rawAttrs: [(String, String)] = []
        if let names = reader.attributeNames(of: nodeID), !stringIsEmpty(names) {
          for name in stringSplit(names, separator: " ") where DOM.Element.isValidAttributeName(name) {
            if let value = reader.attributeValue(of: nodeID, name: name) {
              rawAttrs.append((name, value))
            }
          }
        }
        let attrs = DOM.Element.normalizedAttributes(rawAttrs, ns: ns)

        out.append(60)  // '<'
        out.append(contentsOf: tag.utf8)
        for attr in attrs {
          guard DOM.Element.isValidAttributeName(attr.0) else { continue }
          out.append(32)  // ' '
          out.append(contentsOf: attr.0.utf8)
          out.append(61)  // '='
          out.append(34)  // '"'
          appendEscapedHTMLBytes(attr.1, quotes: true, to: &out)
          out.append(34)  // '"'
        }

        if !isForeign && DOM.Element.isRawTextTag(tag, ns: ns) {
          let children = reader.childIDs(of: nodeID)
          var bodyBuf = StringBuffer()
          if children.isEmpty {
            let text = reader.textContent(of: nodeID)
            if !stringIsEmpty(text) { bodyBuf.append(text) }
          } else {
            for childID in children {
              let childKind = reader.nodeType(of: childID)
              if childKind == 3 || childKind == 4 {
                bodyBuf.append(reader.textContent(of: childID))
              } else {
                var childBytes: [UInt8] = []
                appendRenderedLiveNode(id: childID, reader: reader, to: &childBytes)
                bodyBuf.append(String(decoding: childBytes, as: UTF8.self))
              }
            }
          }
          let sanitized = DOM.Element.sanitizedRawText(
            tag: tag, ns: ns, attributes: attrs, body: bodyBuf.build()
          ) ?? ""
          out.append(62)  // '>'
          out.append(contentsOf: sanitized.utf8)
          out.append(60); out.append(47)  // "</"
          out.append(contentsOf: tag.utf8)
          out.append(62)  // '>'
          continue
        }

        if !isForeign && DOM.Element.isHTMLVoidTag(tag) {
          out.append(47)  // '/'
          out.append(62)  // '>'
          continue
        }

        out.append(62)  // '>'
        let children = reader.childIDs(of: nodeID)
        if !isForeign && stringEquals(tag, "template") && children.isEmpty {
          let rawInner = reader.innerHTML(of: nodeID)
          if !stringIsEmpty(rawInner) {
            let sanitizedInner = DOM.Element.sanitizeRawTextElementsInMarkup(rawInner)
            out.append(contentsOf: sanitizedInner.utf8)
          }
          out.append(60); out.append(47)
          out.append(contentsOf: tag.utf8)
          out.append(62)
          continue
        }

        if !isForeign && DOM.Element.isWhitespacePreservingHTMLTag(tag, ns: .html) {
          if liveChildrenStartWithNewline(children, reader: reader) {
            out.append(10)  // '\n'
          }
        }

        if children.isEmpty {
          out.append(60); out.append(47)
          out.append(contentsOf: tag.utf8)
          out.append(62)
        } else {
          stack.append(.closeTag(tag))
          var i = children.count - 1
          while i >= 0 {
            stack.append(.node(children[i]))
            i -= 1
          }
        }
      }
    }
  }
}

extension DOM.Element {
  internal static func isHTMLMarkupSpace(_ b: UInt8) -> Bool {
    b == 0x20 || b == 0x09 || b == 0x0A || b == 0x0D || b == 0x0C
  }

  internal static func isHTMLTagNameByte(_ b: UInt8) -> Bool {
    (b >= 0x41 && b <= 0x5A)
      || (b >= 0x61 && b <= 0x7A)
      || (b >= 0x30 && b <= 0x39)
      || b == 0x2D || b == 0x3A || b == 0x5F
  }

  internal static func matchesASCIIPrefixCaseInsensitive(
    _ bytes: [UInt8], at index: Int, literal: [UInt8]
  ) -> Bool {
    guard index + literal.count <= bytes.count else { return false }
    var k = 0
    while k < literal.count {
      let b = bytes[index + k]
      let lower = (b >= 0x41 && b <= 0x5A) ? (b + 32) : b
      if lower != literal[k] { return false }
      k += 1
    }
    return true
  }

  internal static func decodeBasicHTMLEntities(_ text: String) -> String {
    guard stringContains(text, "&") else { return text }
    var out = stringReplace(text, "&quot;", "\"")
    out = stringReplace(out, "&apos;", "'")
    out = stringReplace(out, "&#39;", "'")
    out = stringReplace(out, "&#34;", "\"")
    out = stringReplace(out, "&lt;", "<")
    out = stringReplace(out, "&gt;", ">")
    out = stringReplace(out, "&amp;", "&")
    return out
  }

  internal static func parseStartTagAttributes(_ bytes: [UInt8], from start: Int, to end: Int) -> [(String, String)] {
    var attrs: [(String, String)] = []
    var i = start
    while i < end {
      while i < end && (isHTMLMarkupSpace(bytes[i]) || bytes[i] == 0x2F) { i += 1 }
      guard i < end else { break }
      let nameStart = i
      while i < end && !isHTMLMarkupSpace(bytes[i]) && bytes[i] != 0x3D && bytes[i] != 0x2F && bytes[i] != 0x3E {
        i += 1
      }
      guard i > nameStart else { i += 1; continue }
      let name = String(decoding: bytes[nameStart..<i], as: UTF8.self)
      while i < end && isHTMLMarkupSpace(bytes[i]) { i += 1 }
      var value = ""
      if i < end && bytes[i] == 0x3D {
        i += 1
        while i < end && isHTMLMarkupSpace(bytes[i]) { i += 1 }
        if i < end && (bytes[i] == 0x22 || bytes[i] == 0x27) {
          let q = bytes[i]
          i += 1
          let valStart = i
          while i < end && bytes[i] != q { i += 1 }
          value = decodeBasicHTMLEntities(String(decoding: bytes[valStart..<i], as: UTF8.self))
          if i < end { i += 1 }
        } else {
          let valStart = i
          while i < end && !isHTMLMarkupSpace(bytes[i]) && bytes[i] != 0x3E { i += 1 }
          value = decodeBasicHTMLEntities(String(decoding: bytes[valStart..<i], as: UTF8.self))
        }
      }
      if isValidAttributeName(name) {
        attrs.append((name, value))
      }
    }
    return normalizedAttributes(attrs, ns: .html)
  }

  internal static func isOpaqueVerbatimTag(_ lowerTag: String) -> Bool {
    stringEquals(lowerTag, "textarea")
      || stringEquals(lowerTag, "title")
      || stringEquals(lowerTag, "xmp")
      || stringEquals(lowerTag, "iframe")
      || stringEquals(lowerTag, "noembed")
      || stringEquals(lowerTag, "noframes")
      || stringEquals(lowerTag, "noscript")
  }

  /// Sanitizes every `<script>` and `<style>` element inside serialized
  /// `<template>` innerHTML according to its final attributes so reparsing
  /// cannot prematurely close raw-text blocks.
  internal static func sanitizeRawTextElementsInMarkup(_ markup: String) -> String {
    let bytes = Array(markup.utf8)
    let scriptOpen: [UInt8] = [0x3C, 0x73, 0x63, 0x72, 0x69, 0x70, 0x74]  // "<script"
    let styleOpen: [UInt8] = [0x3C, 0x73, 0x74, 0x79, 0x6C, 0x65]         // "<style"

    var mayContainRawTag = false
    var scan = 0
    while scan < bytes.count {
      if bytes[scan] == 0x3C {
        if matchesASCIIPrefixCaseInsensitive(bytes, at: scan, literal: scriptOpen)
          || matchesASCIIPrefixCaseInsensitive(bytes, at: scan, literal: styleOpen)
        {
          mayContainRawTag = true
          break
        }
      }
      scan += 1
    }
    guard mayContainRawTag else { return markup }

    var out: [UInt8] = []
    out.reserveCapacity(bytes.count + 32)
    var i = 0
    while i < bytes.count {
      // Preserve HTML comments verbatim.
      if bytes[i] == 0x3C, i + 3 < bytes.count,
        bytes[i + 1] == 0x21, bytes[i + 2] == 0x2D, bytes[i + 3] == 0x2D
      {
        let start = i
        i += 4
        var closed = false
        while i + 2 < bytes.count {
          if bytes[i] == 0x2D && bytes[i + 1] == 0x2D && bytes[i + 2] == 0x3E {
            i += 3
            closed = true
            break
          }
          i += 1
        }
        if !closed { i = bytes.count }
        out.append(contentsOf: bytes[start..<i])
        continue
      }

      if bytes[i] == 0x3C, i + 1 < bytes.count, isHTMLTagNameByte(bytes[i + 1]) {
        let tagOpenStart = i
        var nameEnd = i + 1
        while nameEnd < bytes.count && isHTMLTagNameByte(bytes[nameEnd]) {
          nameEnd += 1
        }
        let rawTagName = String(decoding: bytes[(i + 1)..<nameEnd], as: UTF8.self)
        let lowerTag = asciiLowercased(rawTagName)

        // Find end of start tag respecting quoted attribute values.
        var tagEnd = nameEnd
        var attrQuote: UInt8 = 0
        while tagEnd < bytes.count {
          let b = bytes[tagEnd]
          if attrQuote != 0 {
            if b == attrQuote { attrQuote = 0 }
          } else if b == 0x22 || b == 0x27 {
            attrQuote = b
          } else if b == 0x3E {
            break
          }
          tagEnd += 1
        }
        guard tagEnd < bytes.count else {
          out.append(contentsOf: bytes[tagOpenStart..<bytes.count])
          break
        }
        let bodyStart = tagEnd + 1
        let isScript = stringEquals(lowerTag, "script")
        let isStyle = stringEquals(lowerTag, "style")

        if isScript || isStyle || isOpaqueVerbatimTag(lowerTag) {
          let closePrefix: [UInt8] = [0x3C, 0x2F] + Array(lowerTag.utf8)
          let attrs = (isScript || isStyle)
            ? parseStartTagAttributes(bytes, from: nameEnd, to: tagEnd)
            : []
          var isJSON = false
          if isScript {
            for (k, v) in attrs.reversed() where stringEquals(asciiLowercased(k), "type") {
              isJSON = isJSONScriptType(v)
              break
            }
          }

          enum RawTextLexState {
            case code
            case singleString
            case doubleString
            case templateText
            case lineComment
            case blockComment
            case regex(inCharClass: Bool)
          }

          func isJSIdentStart(_ byte: UInt8) -> Bool {
            (byte >= 0x41 && byte <= 0x5A)
              || (byte >= 0x61 && byte <= 0x7A)
              || byte == 0x5F
              || byte == 0x24
              || byte >= 0x80
          }

          func isJSIdentPart(_ byte: UInt8) -> Bool {
            isJSIdentStart(byte) || (byte >= 0x30 && byte <= 0x39)
          }

          func jsLineTerminatorLen(_ data: [UInt8], at index: Int) -> Int {
            let byte = data[index]
            if byte == 0x0A || byte == 0x0D { return 1 }
            if byte == 0xE2 && index + 2 < data.count && data[index + 1] == 0x80
              && (data[index + 2] == 0xA8 || data[index + 2] == 0xA9)
            {
              return 3
            }
            return 0
          }

          func jsUnicodeWhitespaceLen(_ data: [UInt8], at index: Int) -> Int {
            let byte = data[index]
            if byte == 0x20 || byte == 0x09 || byte == 0x0B || byte == 0x0C
              || byte == 0x0A || byte == 0x0D
            {
              return 1
            }
            if byte == 0xC2 && index + 1 < data.count && data[index + 1] == 0xA0 { return 2 }
            if index + 2 < data.count {
              let b1 = data[index + 1]
              let b2 = data[index + 2]
              if byte == 0xE1 && b1 == 0x9A && b2 == 0x80 { return 3 }
              if byte == 0xE2 {
                if b1 == 0x80
                  && ((b2 >= 0x80 && b2 <= 0x8A) || b2 == 0xA8 || b2 == 0xA9 || b2 == 0xAF)
                {
                  return 3
                }
                if b1 == 0x81 && b2 == 0x9F { return 3 }
              }
              if byte == 0xE3 && b1 == 0x80 && b2 == 0x80 { return 3 }
              if byte == 0xEF && b1 == 0xBB && b2 == 0xBF { return 3 }
            }
            return 0
          }

          func sliceEqualsASCII(_ data: [UInt8], from start: Int, to end: Int, _ word: [UInt8]) -> Bool {
            guard end - start == word.count else { return false }
            var offset = 0
            while offset < word.count {
              if data[start + offset] != word[offset] { return false }
              offset += 1
            }
            return true
          }

          func isConditionKeyword(_ data: [UInt8], from start: Int, to end: Int) -> Bool {
            sliceEqualsASCII(data, from: start, to: end, [0x69, 0x66])  // if
              || sliceEqualsASCII(data, from: start, to: end, [0x77, 0x68, 0x69, 0x6C, 0x65])  // while
              || sliceEqualsASCII(data, from: start, to: end, [0x66, 0x6F, 0x72])  // for
              || sliceEqualsASCII(data, from: start, to: end, [0x77, 0x69, 0x74, 0x68])  // with
          }

          func isRegexPrefixKeyword(_ data: [UInt8], from start: Int, to end: Int) -> Bool {
            sliceEqualsASCII(data, from: start, to: end, [0x72, 0x65, 0x74, 0x75, 0x72, 0x6E])  // return
              || sliceEqualsASCII(data, from: start, to: end, [0x74, 0x68, 0x72, 0x6F, 0x77])  // throw
              || sliceEqualsASCII(data, from: start, to: end, [0x63, 0x61, 0x73, 0x65])  // case
              || sliceEqualsASCII(data, from: start, to: end, [0x64, 0x65, 0x6C, 0x65, 0x74, 0x65])  // delete
              || sliceEqualsASCII(data, from: start, to: end, [0x76, 0x6F, 0x69, 0x64])  // void
              || sliceEqualsASCII(data, from: start, to: end, [0x74, 0x79, 0x70, 0x65, 0x6F, 0x66])  // typeof
              || sliceEqualsASCII(data, from: start, to: end, [0x79, 0x69, 0x65, 0x6C, 0x64])  // yield
              || sliceEqualsASCII(data, from: start, to: end, [0x61, 0x77, 0x61, 0x69, 0x74])  // await
              || sliceEqualsASCII(data, from: start, to: end, [0x69, 0x6E])  // in
              || sliceEqualsASCII(data, from: start, to: end, [0x69, 0x6E, 0x73, 0x74, 0x61, 0x6E, 0x63, 0x65, 0x6F, 0x66])  // instanceof
              || sliceEqualsASCII(data, from: start, to: end, [0x6F, 0x66])  // of
              || sliceEqualsASCII(data, from: start, to: end, [0x6E, 0x65, 0x77])  // new
              || sliceEqualsASCII(data, from: start, to: end, [0x65, 0x6C, 0x73, 0x65])  // else
              || sliceEqualsASCII(data, from: start, to: end, [0x64, 0x6F])  // do
          }

          func isStatementOnlyRegexKeyword(_ data: [UInt8], from start: Int, to end: Int) -> Bool {
            sliceEqualsASCII(data, from: start, to: end, [0x65, 0x6C, 0x73, 0x65])  // else
              || sliceEqualsASCII(data, from: start, to: end, [0x64, 0x6F])  // do
          }

          var closeStart = -1
          var closeEnd = -1
          var fallbackCloseStart = -1
          var fallbackCloseEnd = -1
          var j = bodyStart
          var lexState = RawTextLexState.code
          var expectRegex = true
          var canStartObjectLiteral = false
          var afterDot = false
          var lastKeywordTakesParenCondition = false
          var parenEndsCondition: [Bool] = []
          var braceIsExpression: [Bool] = []
          var templateBraceDepths: [Int] = []

          while j < bytes.count {
            let b = bytes[j]
            if b == 0x3C,
              matchesASCIIPrefixCaseInsensitive(bytes, at: j, literal: closePrefix)
            {
              let afterName = j + closePrefix.count
              if !isScript && !isStyle {
                if afterName < bytes.count
                  && (bytes[afterName] == 0x3E || isHTMLMarkupSpace(bytes[afterName]) || bytes[afterName] == 0x2F)
                {
                  var endOfClose = afterName
                  while endOfClose < bytes.count && bytes[endOfClose] != 0x3E { endOfClose += 1 }
                  if endOfClose < bytes.count {
                    closeStart = j
                    closeEnd = endOfClose + 1
                    break
                  }
                }
              } else if afterName < bytes.count
                && (bytes[afterName] == 0x3E || isHTMLMarkupSpace(bytes[afterName]))
              {
                var endOfClose = afterName
                while endOfClose < bytes.count && isHTMLMarkupSpace(bytes[endOfClose]) {
                  endOfClose += 1
                }
                if endOfClose < bytes.count && bytes[endOfClose] == 0x3E {
                  if fallbackCloseStart < 0 {
                    fallbackCloseStart = j
                    fallbackCloseEnd = endOfClose + 1
                  }
                  if case .code = lexState, templateBraceDepths.isEmpty {
                    closeStart = j
                    closeEnd = endOfClose + 1
                    break
                  }
                }
              }
            }

            if isScript || isStyle {
              switch lexState {
              case .lineComment:
                let lt = jsLineTerminatorLen(bytes, at: j)
                if lt > 0 {
                  lexState = .code
                  j += lt
                  continue
                }
              case .blockComment:
                if b == 0x2A && j + 1 < bytes.count && bytes[j + 1] == 0x2F {
                  lexState = .code
                  j += 2
                  continue
                }
              case .singleString, .doubleString:
                let quote: UInt8
                switch lexState {
                case .singleString: quote = 0x27
                default: quote = 0x22
                }
                if b == 0x5C {
                  if j + 2 < bytes.count && bytes[j + 1] == 0x0D && bytes[j + 2] == 0x0A {
                    j += 3
                  } else {
                    j += (j + 1 < bytes.count) ? 2 : 1
                  }
                  continue
                }
                if b == quote || b == 0x0A || b == 0x0D {
                  lexState = .code
                  expectRegex = false
                  canStartObjectLiteral = false
                  afterDot = false
                  lastKeywordTakesParenCondition = false
                }
              case .templateText:
                if b == 0x5C {
                  if j + 2 < bytes.count && bytes[j + 1] == 0x0D && bytes[j + 2] == 0x0A {
                    j += 3
                  } else {
                    j += (j + 1 < bytes.count) ? 2 : 1
                  }
                  continue
                }
                if b == 0x24 && j + 1 < bytes.count && bytes[j + 1] == 0x7B {
                  templateBraceDepths.append(0)
                  lexState = .code
                  expectRegex = true
                  canStartObjectLiteral = true
                  afterDot = false
                  lastKeywordTakesParenCondition = false
                  j += 2
                  continue
                }
                if b == 0x60 {
                  lexState = .code
                  expectRegex = false
                  canStartObjectLiteral = false
                  afterDot = false
                  lastKeywordTakesParenCondition = false
                }
              case .regex(let inCharClass):
                if b == 0x5C {
                  if j + 1 < bytes.count && jsLineTerminatorLen(bytes, at: j + 1) == 0 {
                    j += 2
                  } else {
                    j += 1
                  }
                  continue
                }
                let lt = jsLineTerminatorLen(bytes, at: j)
                if lt > 0 {
                  lexState = .code
                  expectRegex = false
                  canStartObjectLiteral = false
                  afterDot = false
                  lastKeywordTakesParenCondition = false
                  j += lt
                  continue
                }
                if inCharClass {
                  if b == 0x5D { lexState = .regex(inCharClass: false) }
                } else if b == 0x5B {
                  lexState = .regex(inCharClass: true)
                } else if b == 0x2F {
                  lexState = .code
                  expectRegex = false
                  canStartObjectLiteral = false
                  afterDot = false
                  lastKeywordTakesParenCondition = false
                }
              case .code:
                if isJSON {
                  if b == 0x22 { lexState = .doubleString }
                } else if isStyle {
                  if b == 0x22 {
                    lexState = .doubleString
                  } else if b == 0x27 {
                    lexState = .singleString
                  } else if b == 0x2F && j + 1 < bytes.count && bytes[j + 1] == 0x2A {
                    lexState = .blockComment
                    j += 2
                    continue
                  }
                } else {
                  let ws = jsUnicodeWhitespaceLen(bytes, at: j)
                  if ws > 0 {
                    j += ws
                    continue
                  }
                  if b == 0x22 {
                    lexState = .doubleString
                  } else if b == 0x27 {
                    lexState = .singleString
                  } else if b == 0x60 {
                    lexState = .templateText
                  } else if b == 0x2F && j + 1 < bytes.count && bytes[j + 1] == 0x2F {
                    lexState = .lineComment
                    j += 2
                    continue
                  } else if b == 0x2F && j + 1 < bytes.count && bytes[j + 1] == 0x2A {
                    lexState = .blockComment
                    j += 2
                    continue
                  } else if b == 0x2F {
                    if expectRegex {
                      lexState = .regex(inCharClass: false)
                    } else {
                      expectRegex = true
                      canStartObjectLiteral = true
                    }
                    afterDot = false
                    lastKeywordTakesParenCondition = false
                  } else if b == 0x3D && j + 1 < bytes.count && bytes[j + 1] == 0x3E {
                    expectRegex = true
                    canStartObjectLiteral = false
                    afterDot = false
                    lastKeywordTakesParenCondition = false
                    j += 2
                    continue
                  } else if b == 0x7B {
                    if !templateBraceDepths.isEmpty {
                      templateBraceDepths[templateBraceDepths.count - 1] += 1
                    }
                    braceIsExpression.append(canStartObjectLiteral)
                    expectRegex = true
                    canStartObjectLiteral = false
                    afterDot = false
                    lastKeywordTakesParenCondition = false
                  } else if b == 0x7D {
                    if !templateBraceDepths.isEmpty {
                      if templateBraceDepths[templateBraceDepths.count - 1] == 0 {
                        templateBraceDepths.removeLast()
                        lexState = .templateText
                        afterDot = false
                        lastKeywordTakesParenCondition = false
                        j += 1
                        continue
                      }
                      templateBraceDepths[templateBraceDepths.count - 1] -= 1
                    }
                    let wasExpr = braceIsExpression.popLast() ?? false
                    expectRegex = !wasExpr
                    canStartObjectLiteral = false
                    afterDot = false
                    lastKeywordTakesParenCondition = false
                  } else if b == 0x28 {
                    parenEndsCondition.append(lastKeywordTakesParenCondition)
                    expectRegex = true
                    canStartObjectLiteral = true
                    afterDot = false
                    lastKeywordTakesParenCondition = false
                  } else if b == 0x29 {
                    expectRegex = parenEndsCondition.popLast() ?? false
                    canStartObjectLiteral = false
                    afterDot = false
                    lastKeywordTakesParenCondition = false
                  } else if b == 0x5D {
                    expectRegex = false
                    canStartObjectLiteral = false
                    afterDot = false
                    lastKeywordTakesParenCondition = false
                  } else if b == 0x2E {
                    if j + 1 < bytes.count && bytes[j + 1] >= 0x30 && bytes[j + 1] <= 0x39 {
                      expectRegex = false
                      canStartObjectLiteral = false
                      afterDot = false
                    } else {
                      afterDot = true
                      expectRegex = false
                      canStartObjectLiteral = false
                    }
                    lastKeywordTakesParenCondition = false
                  } else if (b == 0x2B && j + 1 < bytes.count && bytes[j + 1] == 0x2B)
                    || (b == 0x2D && j + 1 < bytes.count && bytes[j + 1] == 0x2D)
                  {
                    afterDot = false
                    lastKeywordTakesParenCondition = false
                    j += 2
                    continue
                  } else if b >= 0x30 && b <= 0x39 {
                    var numEnd = j + 1
                    while numEnd < bytes.count {
                      let nb = bytes[numEnd]
                      if (nb >= 0x30 && nb <= 0x39)
                        || (nb >= 0x41 && nb <= 0x5A)
                        || (nb >= 0x61 && nb <= 0x7A)
                        || nb == 0x5F
                      {
                        numEnd += 1
                      } else {
                        break
                      }
                    }
                    expectRegex = false
                    canStartObjectLiteral = false
                    afterDot = false
                    lastKeywordTakesParenCondition = false
                    j = numEnd
                    continue
                  } else if isJSIdentStart(b) {
                    var identEnd = j + 1
                    while identEnd < bytes.count
                      && jsUnicodeWhitespaceLen(bytes, at: identEnd) == 0
                      && isJSIdentPart(bytes[identEnd])
                    {
                      identEnd += 1
                    }
                    if afterDot {
                      expectRegex = false
                      canStartObjectLiteral = false
                      lastKeywordTakesParenCondition = false
                    } else if isConditionKeyword(bytes, from: j, to: identEnd) {
                      expectRegex = false
                      canStartObjectLiteral = false
                      lastKeywordTakesParenCondition = true
                    } else if isRegexPrefixKeyword(bytes, from: j, to: identEnd) {
                      expectRegex = true
                      canStartObjectLiteral = !isStatementOnlyRegexKeyword(bytes, from: j, to: identEnd)
                      lastKeywordTakesParenCondition = false
                    } else {
                      expectRegex = false
                      canStartObjectLiteral = false
                      lastKeywordTakesParenCondition = false
                    }
                    afterDot = false
                    j = identEnd
                    continue
                  } else {
                    expectRegex = true
                    canStartObjectLiteral = b != 0x3B
                    afterDot = false
                    lastKeywordTakesParenCondition = false
                  }
                }
              }
            }
            j += 1
          }

          if closeStart < 0 {
            closeStart = fallbackCloseStart
            closeEnd = fallbackCloseEnd
          }

          out.append(contentsOf: bytes[tagOpenStart..<bodyStart])
          if isScript || isStyle {
            let bodySliceEnd = closeStart >= 0 ? closeStart : bytes.count
            let rawBody = String(decoding: bytes[bodyStart..<bodySliceEnd], as: UTF8.self)
            let safeBody = sanitizedRawText(tag: lowerTag, attributes: attrs, body: rawBody) ?? rawBody
            out.append(contentsOf: safeBody.utf8)
            if closeStart >= 0 {
              out.append(contentsOf: bytes[closeStart..<closeEnd])
              i = closeEnd
            } else {
              i = bytes.count
            }
          } else {
            let nextIndex = closeEnd >= 0 ? closeEnd : bytes.count
            out.append(contentsOf: bytes[bodyStart..<nextIndex])
            i = nextIndex
          }
          continue
        }

        out.append(contentsOf: bytes[tagOpenStart..<bodyStart])
        i = bodyStart
        continue
      }

      out.append(bytes[i])
      i += 1
    }
    return String(decoding: out, as: UTF8.self)
  }
}

#if CLIENT
  internal struct BridgeLiveDOMReader: LiveDOMReading {
    func nodeType(of id: Int32) -> Int32 {
      dom_nodeType(id)
    }

    func tagName(of id: Int32) -> String {
      readBridgeString(initialCapacity: 64) { element_getTagName(id, $0, $1) } ?? ""
    }

    func namespaceURI(of id: Int32) -> String? {
      readBridgeString(initialCapacity: 64) { element_getNamespaceURI(id, $0, $1) }
    }

    func attributeNames(of id: Int32) -> String? {
      readBridgeString(initialCapacity: 256) { dom_getAttributeNames(id, $0, $1) }
    }

    func attributeValue(of id: Int32, name: String) -> String? {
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

    func textContent(of id: Int32) -> String {
      DOM.Element.readNodeTextContent(id: id)
    }

    func processingInstructionTarget(of id: Int32) -> String {
      readBridgeString(initialCapacity: 64) { dom_processingInstructionTarget(id, $0, $1) } ?? ""
    }

    func processingInstructionData(of id: Int32) -> String {
      readBridgeString(initialCapacity: 256) { dom_processingInstructionData(id, $0, $1) } ?? ""
    }

    func innerHTML(of id: Int32) -> String {
      readBridgeString(initialCapacity: 4096) { element_getInnerHTML(id, $0, $1) } ?? ""
    }

    func childIDs(of id: Int32) -> [Int32] {
      guard id >= 0 else { return [] }
      let walker = dom_createTreeWalker(id, -1)
      guard walker >= 0 else { return [] }
      defer { dom_objectRelease(walker) }
      var children: [Int32] = []
      var childID = dom_treeWalkerFirstChild(walker)
      while childID >= 0 {
        children.append(childID)
        childID = dom_treeWalkerNextSibling(walker)
      }
      return children
    }
  }
#endif

#if CLIENT
  internal enum RenderFrame {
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
          } else if let structured = text.structuredNodes {
            var i = structured.count - 1
            while i >= 0 {
              stack.append(.node(structured[i], packed: parentPreserve, preserveWhitespace: parentPreserve))
              i -= 1
            }
          } else if text.isRaw {
            out.append(contentsOf: text.content.utf8)
          } else {
            appendEscapedHTMLBytes(text.content, quotes: false, to: &out)
          }
        } else if let element = node as? DOM.Element {
          if element.id >= 0 {
            appendRenderedLiveNode(id: element.id, reader: BridgeLiveDOMReader(), to: &out)
            continue
          }
          let effectiveTag = element.tag
          guard DOM.Element.isValidHTMLSyntaxTagName(effectiveTag) else { continue }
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
          } else {
            let preservesLeadingNewline =
              DOM.Element.isWhitespacePreservingHTMLTag(effectiveTag, ns: element.ns)
            let layout = DOM.Element.resolveChildLayout(
              children: element.children,
              parentPacked: parentPacked,
              parentPreserveWhitespace: parentPreserve,
              containerInline: element.inline,
              containerPreservesWhitespace: preservesLeadingNewline
            )
            let children = layout.flatChildren
            if element.shouldRenderSelfClosing(flatChildren: children) {
              out.append(47)  // '/'
              out.append(62)  // '>'
            } else {
              out.append(62)  // '>'
              if preservesLeadingNewline && DOM.Element.startsWithNewline(children) {
                out.append(10)  // '\n'
              }
              if children.isEmpty {
                out.append(60)  // '<'
                out.append(47)  // '/'
                out.append(contentsOf: effectiveTag.utf8)
                out.append(62)  // '>'
              } else if children.count == 1, let text = children[0] as? DOM.Text, text.structuredNodes == nil {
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
                var i = children.count - 1
                while i >= 0 {
                  let child = children[i]
                  stack.append(
                    .node(
                      child,
                      packed: layout.childPreserveWhitespace,
                      preserveWhitespace: layout.childPreserveWhitespace
                    )
                  )
                  if layout.insertSpaces && i > 0 && DOM.Element.spaced(children[i - 1], child) {
                    stack.append(.space)
                  }
                  i -= 1
                }
              }
            }
          }
        } else if let fragment = node as? DOM.DocumentFragment {
          if fragment.id >= 0 {
            DOM.Element.appendLiveFragmentHTML(id: fragment.id, to: &out)
          } else {
            let layout = DOM.Element.resolveChildLayout(
              children: fragment.children,
              parentPacked: parentPacked,
              parentPreserveWhitespace: parentPreserve,
              containerInline: false,
              containerPreservesWhitespace: false
            )
            var i = layout.flatChildren.count - 1
            while i >= 0 {
              let child = layout.flatChildren[i]
              stack.append(
                .node(
                  child,
                  packed: layout.childPreserveWhitespace,
                  preserveWhitespace: layout.childPreserveWhitespace
                )
              )
              if layout.insertSpaces && i > 0 && DOM.Element.spaced(layout.flatChildren[i - 1], child) {
                stack.append(.space)
              }
              i -= 1
            }
          }
        } else if node.id >= 0,
          node is DOM.Comment || node is DOM.CDATASection || node is DOM.ProcessingInstruction
        {
          appendRenderedLiveNode(id: node.id, reader: BridgeLiveDOMReader(), to: &out)
        } else {
          let rendered = node.render(indent: 0)
          out.append(contentsOf: rendered.utf8)
        }
      }
    }
  }
#endif

#if SERVER
  /// Appends `value` to `out` with `&`, `<`, `>`, CR (and `"` when `quotes`)
  /// escaped, in one pass. Text with none of them is appended as is.
  public func appendEscapedHTML(_ value: String, quotes: Bool, to out: inout String) {
    var clean = true
    for byte in value.utf8 where byte == 38 || byte == 60 || byte == 62 || byte == 13 || (quotes && byte == 34) {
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
      case 13: bytes.append(contentsOf: [38, 35, 49, 51, 59])  // &#13;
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
