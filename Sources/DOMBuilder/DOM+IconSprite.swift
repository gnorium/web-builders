import EmbeddedSwiftUtilities
import WebTypes

#if SERVER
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
    /// Each top-level render collects its own (`IconSprite.rendering`) and
    /// writes them at the start of a page's `<body>`, else at the start of a
    /// fragment, so every `<symbol>` is parsed before the first `<use>` that
    /// references it—preventing streaming pop-in and browser forward-reference
    /// `<use>` failures on large pages.
    public final class IconSprite: @unchecked Sendable {
      @TaskLocal public static var current: IconSprite?

      private var defs: [(id: String, markup: String)] = []
      private var defsWritten = 0
      private var symbols: [(id: String, viewBox: String, shapes: String)] = []
      private var ids: Set<String> = []
      private var written = 0

      /// Whether any collected definitions or symbols have not been written yet.
      var hasPending: Bool { defsWritten < defs.count || written < symbols.count }

      /// `node` rendered by `write`, its sprite written before any `<use>`
      /// that references it (at the start of `<body>` for full pages, else at
      /// the start of the fragment); a render inside another's adds to the
      /// outer's.
      static func rendering(_ write: (inout String) -> Void) -> String {
        var out = ""
        if current != nil {
          write(&out)
          return out
        }
        let sprite = IconSprite()
        var body = ""
        $current.withValue(sprite) { write(&body) }
        if sprite.hasPending {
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
      public static func renderingStandalone(_ body: () -> String) -> String {
        let sprite = IconSprite()
        let content = $current.withValue(sprite) { body() }
        guard sprite.hasPending else { return content }
        var out = ""
        sprite.writeRest(to: &out)
        out.append(content)
        return out
      }

      /// Registers a reusable SVG definition (such as a `<clipPath>`) emitted
      /// directly inside `<svg class="icon-sprite">` before any `<symbol>`
      /// referencing it, so `url(#...)` resolves across `<use>` shadow trees.
      public func registerDef(id: String, markup: String) {
        if ids.insert(id).inserted { defs.append((id, markup)) }
      }

      /// Registers a reusable `<symbol>` under an explicit `id`, emitted once
      /// per render.
      public func register(id: String, viewBox: String, shapes: String) {
        if ids.insert(id).inserted { symbols.append((id, viewBox, shapes)) }
      }

      /// The id of the symbol of these shapes, made the first time.
      func id(viewBox: String, shapes: String) -> String {
        let id = "i" + Self.hash(viewBox + "|" + shapes)
        if ids.insert(id).inserted { symbols.append((id, viewBox, shapes)) }
        return id
      }

      /// The definitions and symbols not yet written, in a box that draws nothing.
      func writeRest(to out: inout String) {
        guard hasPending else { return }
        out.append("<svg xmlns=\"http://www.w3.org/2000/svg\" aria-hidden=\"true\" class=\"icon-sprite\"")
        out.append(" style=\"position:absolute;width:0;height:0;overflow:hidden\">")
        for def in defs[defsWritten...] {
          out.append(def.markup)
        }
        defsWritten = defs.count
        for symbol in symbols[written...] {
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
        written = symbols.count
      }

      /// FNV-1a, 64 bits, as hex: a symbol's id from what it draws.
      static func hash(_ text: String) -> String {
        var value: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in text.utf8 {
          value ^= UInt64(byte)
          value = value &* 0x0000_0100_0000_01b3
        }
        let digits = Array("0123456789abcdef".utf8)
        var out: [UInt8] = []
        for shift in stride(from: 60, through: 0, by: -4) { out.append(digits[Int((value >> UInt64(shift)) & 0xf)]) }
        return String(decoding: out, as: UTF8.self)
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
        guard !svg.children.isEmpty else { return false }
        var iconClass = false
        for (name, value) in svg.attributes {
          if name == "data-sprite", value == "false" { return false }
          if name == "class" {
            for token in value.split(separator: " ") where token.hasSuffix("-icon-view") { iconClass = true }
          }
        }
        return iconClass && svg.children.allSatisfy(plainShape)
      }

      private static func plainShape(_ node: Node) -> Bool {
        guard let element = node as? Element, shapeTags.contains(element.tag) else { return false }
        for (name, _) in element.attributes where !shapeAttributes.contains(name) { return false }
        return element.children.allSatisfy(plainShape)
      }
    }
  }
#endif
