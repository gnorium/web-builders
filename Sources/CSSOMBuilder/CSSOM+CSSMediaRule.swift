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

  /// Appends `text` with every non-empty syntactic line indented by two spaces
  /// into `buffer` in a single pass, preserving backslash-continued CSS string
  /// lines and escape-terminated newlines verbatim so string values are never
  /// altered. Preserves the no-trailing-newline contract so dedup splits on
  /// "\n\n" remain intact.
  static func appendIndentedLines(_ text: String, to buffer: inout [UInt8]) {
    let bytes = Array(text.utf8)
    var i = 0
    var atLineStart = true
    var quote: UInt8 = 0
    var inComment = false
    var continuedAcrossNewline = false

    @inline(__always)
    func maybeIndentLine() {
      if atLineStart {
        if quote == 0 && !continuedAcrossNewline {
          buffer.append(0x20)
          buffer.append(0x20)
        }
        atLineStart = false
        continuedAcrossNewline = false
      }
    }

    while i < bytes.count {
      let b = bytes[i]
      if b == 0x0A {
        buffer.append(0x0A)
        if quote != 0 {
          // An unescaped LF terminates a CSS string token (bad-string).
          quote = 0
        }
        atLineStart = true
        continuedAcrossNewline = false
        i += 1
        continue
      }

      maybeIndentLine()

      if inComment {
        buffer.append(b)
        if b == 0x2A && i + 1 < bytes.count && bytes[i + 1] == 0x2F {
          buffer.append(0x2F)
          inComment = false
          i += 2
          continue
        }
        i += 1
        continue
      }

      if quote != 0 {
        if b == 0x5C {
          if i + 1 < bytes.count {
            let next = bytes[i + 1]
            if next == 0x0A {
              buffer.append(0x5C)
              buffer.append(0x0A)
              atLineStart = true
              continuedAcrossNewline = true
              i += 2
              continue
            }
            if next == 0x0D && i + 2 < bytes.count && bytes[i + 2] == 0x0A {
              buffer.append(0x5C)
              buffer.append(0x0D)
              buffer.append(0x0A)
              atLineStart = true
              continuedAcrossNewline = true
              i += 3
              continue
            }
            if next == 0x0D || next == 0x0C {
              buffer.append(0x5C)
              buffer.append(next)
              i += 2
              continue
            }
            let escEnd = CSSOM.advanceCSSEscape(bytes, from: i)
            buffer.append(contentsOf: bytes[i..<escEnd])
            if escEnd > i && bytes[escEnd - 1] == 0x0A {
              atLineStart = true
              continuedAcrossNewline = true
            }
            i = escEnd
            continue
          }
          buffer.append(0x5C)
          i += 1
          continue
        }
        buffer.append(b)
        if b == quote {
          quote = 0
        }
        i += 1
        continue
      }

      if b == 0x2F && i + 1 < bytes.count && bytes[i + 1] == 0x2A {
        inComment = true
        buffer.append(0x2F)
        buffer.append(0x2A)
        i += 2
        continue
      }
      if b == 0x5C {
        let escEnd = CSSOM.advanceCSSEscape(bytes, from: i)
        buffer.append(contentsOf: bytes[i..<escEnd])
        if escEnd > i && bytes[escEnd - 1] == 0x0A {
          atLineStart = true
          continuedAcrossNewline = true
        }
        i = escEnd
        continue
      }
      if b == 0x22 || b == 0x27 {
        quote = b
      }
      buffer.append(b)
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
