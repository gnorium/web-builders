import EmbeddedSwiftUtilities
import WebTypes

/// https://drafts.csswg.org/cssom/#the-cssstylesheet-interface
extension CSSOM {
  public struct RenderedSnapshot: Sendable, Equatable {
    public let cssText: String

    public init(_ sheet: CSSOM.CSSStyleSheet) {
      self.cssText = sheet.cssText
    }

    public static func == (lhs: RenderedSnapshot, rhs: RenderedSnapshot) -> Bool {
      stringEquals(lhs.cssText, rhs.cssText)
    }
  }

  public final class CSSStyleSheet: CSSOM.StyleSheet {
    public let cssRules: CSSOM.CSSRuleList

    public init(rules: [CSSOM.CSSRule] = []) {
      self.cssRules = CSSOM.CSSRuleList(rules)
    }

    public func insertRule(_ rule: CSSOM.CSSRule, index: Int) throws(CSSOMIndexError) {
      try cssRules.insert(rule, at: index)
    }

    public func deleteRule(_ index: Int) {
      cssRules.delete(at: index)
    }

    public var cssText: String {
      let items = cssRules.items
      if items.isEmpty { return "" }
      var buffer: [UInt8] = []
      buffer.reserveCapacity(items.count * 64)
      for rule in items {
        let text = rule.cssText
        if !stringIsEmpty(text) {
          buffer.append(contentsOf: text.utf8)
          buffer.append(0x0A)  // '\n'
        }
      }
      return String(decoding: buffer, as: UTF8.self)
    }
  }
}
