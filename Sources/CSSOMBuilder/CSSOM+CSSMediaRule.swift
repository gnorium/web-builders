import EmbeddedSwiftUtilities
import WebTypes

/// https://drafts.csswg.org/cssom/#the-cssmediarule-interface
extension CSSOM {
  public final class CSSMediaRule: CSSOM.CSSGroupingRule {
    public let media: CSSOM.MediaList

    public var conditionText: String {
      media.mediaText
    }

    public init(_ conditionText: String, rules: [CSSOM.CSSRule] = []) {
      self.media = CSSOM.MediaList(conditionText)
      super.init()
      for rule in rules { self.cssRules.append(rule) }
    }

    public override var type: UInt16 { 4 }

    public override var cssText: String {
      renderFlattened(prefix: "")
    }

    public override func renderFlattened(prefix: String) -> String {
      let items = cssRules.items
      if items.isEmpty { return "" }
      let condition = media.mediaText
      var buffer: [UInt8] = []
      buffer.reserveCapacity(items.count * 64 + condition.utf8.count + 16)
      var wroteAny = false
      for rule in items {
        let text = rule.renderFlattened(prefix: prefix)
        if !stringIsEmpty(text) {
          if !wroteAny {
            buffer.append(contentsOf: "@media ".utf8)
            buffer.append(contentsOf: condition.utf8)
            buffer.append(contentsOf: " {\n".utf8)
            wroteAny = true
          } else {
            buffer.append(0x0A)  // '\n'
          }
          CSSOM.appendIndentedLines(text, to: &buffer)
        }
      }
      if !wroteAny { return "" }
      buffer.append(contentsOf: "\n}".utf8)
      return String(decoding: buffer, as: UTF8.self)
    }

    public override func deepCopy() -> CSSOM.CSSRule {
      CSSOM.CSSMediaRule(media.mediaText, rules: cssRules.items.map { $0.deepCopy() })
    }

    public override func applyingPrefix(_ prefix: String) -> CSSOM.CSSRule {
      CSSOM.CSSMediaRule(media.mediaText, rules: cssRules.items.map { $0.applyingPrefix(prefix) })
    }
  }

  /// Appends `text` with every non-empty line indented by two spaces into `buffer`
  /// in a single pass. Preserves the no-trailing-newline contract so dedup splits
  /// on "\n\n" remain intact.
  static func appendIndentedLines(_ text: String, to buffer: inout [UInt8]) {
    let bytes = Array(text.utf8)
    var lineStart = 0
    var i = 0
    var first = true
    while i <= bytes.count {
      if i == bytes.count || bytes[i] == 0x0A {
        if !first {
          buffer.append(0x0A)
        }
        first = false
        if i > lineStart {
          buffer.append(0x20)
          buffer.append(0x20)
          buffer.append(contentsOf: bytes[lineStart..<i])
        }
        lineStart = i + 1
      }
      i += 1
    }
  }

  /// Indents every non-empty line of `text` by two spaces (used to nest rules
  /// inside grouping rules like `@media`). Preserves the no-trailing-newline
  /// contract so the dedup split on "\n\n" stays intact.
  static func indentLines(_ text: String) -> String {
    var buffer: [UInt8] = []
    buffer.reserveCapacity(text.utf8.count + 16)
    appendIndentedLines(text, to: &buffer)
    return String(decoding: buffer, as: UTF8.self)
  }
}
