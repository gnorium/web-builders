import EmbeddedSwiftUtilities
import WebTypes

/// https://drafts.csswg.org/css-contain-3/#the-csscontainerrule-interface
extension CSSOM {
  public final class CSSContainerRule: CSSOM.CSSGroupingRule {
    public let conditionText: String

    public init(_ conditionText: String, rules: [CSSOM.CSSRule] = []) {
      self.conditionText = conditionText
      super.init()
      for rule in rules { self.cssRules.append(rule) }
    }

    public override var type: UInt16 { 0 }

    public override var cssText: String {
      renderFlattened(prefix: "")
    }

    public override func renderFlattened(prefix: String) -> String {
      let items = cssRules.items
      if items.isEmpty { return "" }
      var buffer: [UInt8] = []
      buffer.reserveCapacity(items.count * 64 + conditionText.utf8.count + 16)
      var wroteAny = false
      for rule in items {
        let text = rule.renderFlattened(prefix: prefix)
        if !stringIsEmpty(text) {
          if !wroteAny {
            buffer.append(contentsOf: "@container ".utf8)
            buffer.append(contentsOf: conditionText.utf8)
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
      CSSOM.CSSContainerRule(conditionText, rules: cssRules.items.map { $0.deepCopy() })
    }

    public override func applyingPrefix(_ prefix: String) -> CSSOM.CSSRule {
      CSSOM.CSSContainerRule(conditionText, rules: cssRules.items.map { $0.applyingPrefix(prefix) })
    }
  }
}
