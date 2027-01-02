import EmbeddedSwiftUtilities
import WebTypes

#if SERVER
  import Foundation

  extension DOM {
    /// A page's icons drawn once (user, 2026-11-15): a static icon's shapes
    /// (an `<svg>` of a `…-icon-view` class whose children are plain
    /// geometry) are written once as a `<symbol>`, and each icon becomes
    /// `<svg …><use href="#…"/></svg>`, its own attributes (size, stroke,
    /// class) kept. An icon whose shapes something reaches into—a script
    /// that moves them, a rule on one of them—is never one (`spritable`):
    /// an animated chevron is no `…-icon-view`, and an icon may opt out
    /// (`data-sprite="false"`).
    ///
    /// Hot static icon views may pre-register their canonical symbol via
    /// `DOM.Element.spriteSymbol(id:viewBox:shapes:)` so rendering skips child
    /// geometry traversal, intermediate string serialization, and FNV-1a
    /// hashing entirely.
    ///
    /// Each top-level render collects its own (`IconSprite.rendering`) and
    /// writes them at the start of a page's `<body>`, else at the start of a
    /// fragment, so every `<symbol>` is parsed before the first `<use>` that
    /// references it—preventing streaming pop-in and browser forward-reference
    /// `<use>` failures on large pages.
    public final class IconSprite: @unchecked Sendable {
      @TaskLocal public static var current: IconSprite?

      private enum RegisteredEntry {
        case def(markup: String)
        case symbol(viewBox: String, shapes: String)
      }

      private let lock = NSLock()
      private var defs: [(id: String, markup: String)] = []
      private var defsWritten = 0
      private var symbols: [(id: String, viewBox: String, shapes: String)] = []
      private var registeredByUTF8ID: [[UInt8]: RegisteredEntry] = [:]
      private var written = 0
      private var pendingEstimatedBytes = 0
      private var _hashComputationCount = 0

      private func synchronized<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
      }

      /// Number of dynamic FNV-1a symbol hashes computed during this render.
      /// Icons registered via `DOM.Element.spriteSymbol(id:viewBox:shapes:)`
      /// bypass dynamic hashing and leave this counter untouched.
      public var hashComputationCount: Int {
        synchronized { _hashComputationCount }
      }

      /// Whether any collected definitions or symbols have not been written yet.
      var hasPending: Bool {
        synchronized { defsWritten < defs.count || written < symbols.count }
      }

      /// Conservative UTF-8 byte estimate for the pending `<svg class="icon-sprite">` block.
      var estimatedPendingBytes: Int {
        synchronized {
          (defsWritten < defs.count || written < symbols.count) ? pendingEstimatedBytes + 144 : 0
        }
      }

      /// `node` rendered by `write`, its sprite written before any `<use>`
      /// that references it (at the start of `<body>` for full pages, else at
      /// the start of the fragment); a render inside another's adds to the
      /// outer's.
      static func rendering(initialCapacity: Int = 0, _ write: (inout String) -> Void) -> String {
        if current != nil {
          var out = ""
          if initialCapacity > 0 { out.reserveCapacity(initialCapacity) }
          write(&out)
          return out
        }
        let sprite = IconSprite()
        var body = ""
        if initialCapacity > 0 { body.reserveCapacity(initialCapacity) }
        $current.withValue(sprite) { write(&body) }
        if sprite.hasPending {
          var out = ""
          out.reserveCapacity(body.utf8.count + sprite.estimatedPendingBytes)
          sprite.writeRest(to: &out)
          out.append(body)
          return out
        }
        return body
      }

      /// Renders a standalone HTML fragment (`?part=thread`, `?part=locution`)
      /// with its own `<svg class="icon-sprite">` even while an outer page
      /// render is active, so client-side `adoptIconSprites` receives every
      /// symbol the fragment references when the outer page HTML is discarded.
      public static func renderingStandalone(_ body: () throws -> String) rethrows -> String {
        let sprite = IconSprite()
        let content = try $current.withValue(sprite) { try body() }
        guard sprite.hasPending else { return content }
        var out = ""
        out.reserveCapacity(content.utf8.count + sprite.estimatedPendingBytes)
        sprite.writeRest(to: &out)
        out.append(content)
        return out
      }

      /// Registers a reusable SVG definition (such as a `<clipPath>`) emitted
      /// directly inside `<svg class="icon-sprite">` before any `<symbol>`
      /// referencing it, so `url(#...)` resolves across `<use>` shadow trees.
      /// Keyed by exact UTF-8 bytes so canonically equivalent IDs never collide;
      /// returns `false` without mutating state if `id` is already bound to a
      /// conflicting definition.
      @discardableResult
      public func registerDef(id: String, markup: String) -> Bool {
        let key = Array(id.utf8)
        return synchronized {
          if let existing = registeredByUTF8ID[key] {
            if case .def(let existingMarkup) = existing, stringEquals(existingMarkup, markup) {
              return true
            }
            return false
          }
          registeredByUTF8ID[key] = .def(markup: markup)
          defs.append((id, markup))
          pendingEstimatedBytes += markup.utf8.count
          return true
        }
      }

      /// Registers a reusable `<symbol>` under an explicit `id`, emitted once
      /// per render. Keyed by exact UTF-8 bytes so canonically equivalent IDs
      /// never collide; returns `false` without mutating state if `id` is
      /// already bound to a conflicting definition.
      @discardableResult
      public func register(id: String, viewBox: String, shapes: String) -> Bool {
        let key = Array(id.utf8)
        return synchronized {
          if let existing = registeredByUTF8ID[key] {
            if case .symbol(let existingViewBox, let existingShapes) = existing,
              stringEquals(existingViewBox, viewBox),
              stringEquals(existingShapes, shapes)
            {
              return true
            }
            return false
          }
          registeredByUTF8ID[key] = .symbol(viewBox: viewBox, shapes: shapes)
          symbols.append((id, viewBox, shapes))
          pendingEstimatedBytes += 40 + id.utf8.count + viewBox.utf8.count + shapes.utf8.count
          return true
        }
      }

      /// Canonical symbol identifier (`"i" + 16-hex FNV-1a`) for `viewBox` and
      /// `shapes`. Static icon views compute this once at type initialization
      /// so per-render calls avoid re-serializing and re-hashing geometry.
      public static func symbolID(viewBox: String, shapes: String) -> String {
        var value: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in viewBox.utf8 {
          value ^= UInt64(byte)
          value = value &* 0x0000_0100_0000_01b3
        }
        value ^= 0x7c  // '|'
        value = value &* 0x0000_0100_0000_01b3
        for byte in shapes.utf8 {
          value ^= UInt64(byte)
          value = value &* 0x0000_0100_0000_01b3
        }
        return formatSymbolID(value)
      }

      /// The id of the symbol of these shapes, made the first time. Resolves
      /// any exact-UTF-8 hash collision deterministically instead of aliasing
      /// distinct geometry to the same `<symbol>`.
      func id(viewBox: String, shapes: String) -> String {
        let baseID = Self.symbolID(viewBox: viewBox, shapes: shapes)
        return synchronized {
          _hashComputationCount += 1
          var candidate = baseID
          var attempt = 1
          while true {
            let key = Array(candidate.utf8)
            if let existing = registeredByUTF8ID[key] {
              if case .symbol(let existingViewBox, let existingShapes) = existing,
                stringEquals(existingViewBox, viewBox),
                stringEquals(existingShapes, shapes)
              {
                return candidate
              }
              attempt += 1
              candidate = "\(baseID)-\(intToString(attempt))"
              continue
            }
            registeredByUTF8ID[key] = .symbol(viewBox: viewBox, shapes: shapes)
            symbols.append((candidate, viewBox, shapes))
            pendingEstimatedBytes += 40 + candidate.utf8.count + viewBox.utf8.count + shapes.utf8.count
            return candidate
          }
        }
      }

      /// The definitions and symbols not yet written, in a box that draws nothing.
      func writeRest(to out: inout String) {
        let pending = synchronized { () -> ([(id: String, markup: String)], [(id: String, viewBox: String, shapes: String)]) in
          guard defsWritten < defs.count || written < symbols.count else { return ([], []) }
          let pendingDefs = Array(defs[defsWritten...])
          let pendingSymbols = Array(symbols[written...])
          defsWritten = defs.count
          written = symbols.count
          pendingEstimatedBytes = 0
          return (pendingDefs, pendingSymbols)
        }
        let pendingDefs = pending.0
        let pendingSymbols = pending.1
        guard !pendingDefs.isEmpty || !pendingSymbols.isEmpty else { return }
        out.append("<svg xmlns=\"http://www.w3.org/2000/svg\" aria-hidden=\"true\" class=\"icon-sprite\"")
        out.append(" style=\"position:absolute;width:0;height:0;overflow:hidden\">")
        for def in pendingDefs {
          out.append(def.markup)
        }
        for symbol in pendingSymbols {
          out.append("<symbol id=\"")
          appendEscapedHTML(symbol.id, quotes: true, to: &out)
          out.append("\"")
          if !symbol.viewBox.isEmpty {
            out.append(" viewBox=\"")
            appendEscapedHTML(symbol.viewBox, quotes: true, to: &out)
            out.append("\"")
          }
          out.append(">"); out.append(symbol.shapes); out.append("</symbol>")
        }
        out.append("</svg>")
      }

      private static let hexDigits: [UInt8] = Array("0123456789abcdef".utf8)

      private static func formatSymbolID(_ value: UInt64) -> String {
        let digits = hexDigits
        return String(unsafeUninitializedCapacity: 17) { buffer in
          buffer[0] = 0x69  // 'i'
          for index in 0..<16 {
            let shift = UInt64((15 - index) * 4)
            buffer[index + 1] = digits[Int((value >> shift) & 0xf)]
          }
          return 17
        }
      }

      /// FNV-1a, 64 bits, as hex: a symbol's id from what it draws.
      public static func hash(_ text: String) -> String {
        var value: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in text.utf8 {
          value ^= UInt64(byte)
          value = value &* 0x0000_0100_0000_01b3
        }
        let digits = hexDigits
        return String(unsafeUninitializedCapacity: 16) { buffer in
          for index in 0..<16 {
            let shift = UInt64((15 - index) * 4)
            buffer[index] = digits[Int((value >> shift) & 0xf)]
          }
          return 16
        }
      }

      /// Whether this `<svg>` explicitly opted out of icon spriting (`data-sprite="false"`).
      static func optsOut(_ svg: Element) -> Bool {
        if let value = svg.currentAttributeValue("data-sprite"), stringEquals(value, "false") {
          return true
        }
        return false
      }

      /// The shapes an icon's symbol may hold, and the attributes they may
      /// carry: geometry and paint, nothing a rule or a script could find.
      static let shapeTags: Set<String> = ["path", "circle", "ellipse", "line", "polyline", "polygon", "rect", "g"]
      static let shapeAttributes: Set<String> = [
        "d", "cx", "cy", "r", "rx", "ry", "x", "y", "x1", "y1", "x2", "y2", "width", "height", "points", "transform",
        "fill", "stroke", "stroke-width", "stroke-linecap", "stroke-linejoin", "stroke-dasharray", "stroke-miterlimit",
        "opacity", "fill-opacity", "stroke-opacity", "fill-rule", "clip-rule", "vector-effect",
      ]

      static func spritable(_ svg: Element) -> Bool {
        guard !svg.children.isEmpty, !optsOut(svg) else { return false }
        var iconClass = false
        if let classValue = svg.currentAttributeValue("class") {
          for token in classValue.split(separator: " ") where token.hasSuffix("-icon-view") {
            iconClass = true
            break
          }
        }
        guard iconClass else { return false }
        return allPlainShapes(svg.children)
      }

      private static func allPlainShapes(_ roots: [Node]) -> Bool {
        var stack: [Node] = []
        stack.reserveCapacity(roots.count)
        var i = roots.count - 1
        while i >= 0 {
          stack.append(roots[i])
          i -= 1
        }
        while let node = stack.popLast() {
          guard let element = node as? Element, shapeTags.contains(element.tag) else {
            return false
          }
          for (name, _) in element.attributes where !shapeAttributes.contains(name) {
            return false
          }
          var j = element.children.count - 1
          while j >= 0 {
            stack.append(element.children[j])
            j -= 1
          }
        }
        return true
      }
    }
  }
#endif
