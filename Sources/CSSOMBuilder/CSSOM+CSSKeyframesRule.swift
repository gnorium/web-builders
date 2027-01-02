import EmbeddedSwiftUtilities
import WebTypes

/// https://drafts.csswg.org/css-animations/#interface-csskeyframesrule
extension CSSOM {
  public final class CSSKeyframesRule: CSSOM.CSSRule {
    public var keyframesName: CSS.KeyframesName
    public var name: String {
      get {
        switch keyframesName {
        case .name(let raw):
          return raw
        }
      }
      set { keyframesName = .name(newValue) }
    }
    public let cssRules: CSSOM.CSSRuleList

    public init(_ name: CSS.KeyframesName, rules: [CSSOM.CSSRule] = []) {
      self.keyframesName = name
      self.cssRules = CSSOM.CSSRuleList(rules)
    }

    @_disfavoredOverload
    public convenience init(_ name: String, rules: [CSSOM.CSSRule] = []) {
      self.init(.name(name), rules: rules)
    }

    public override var type: UInt16 { 7 }

    public override var cssText: String {
      let items = cssRules.items
      if items.isEmpty { return "" }
      var buffer: [UInt8] = []
      buffer.reserveCapacity(items.count * 48 + 32)
      buffer.append(contentsOf: "@keyframes ".utf8)
      buffer.append(contentsOf: keyframesName.value.utf8)
      buffer.append(contentsOf: " {\n".utf8)
      for rule in items {
        let text = rule.cssText
        if !stringIsEmpty(text) {
          buffer.append(contentsOf: text.utf8)
          buffer.append(0x0A)  // '\n'
        }
      }
      buffer.append(0x7D)  // '}'
      return String(decoding: buffer, as: UTF8.self)
    }

    public func appendRule(_ rule: CSSOM.CSSKeyframeRule) {
      cssRules.append(rule)
    }

    public override func deepCopy() -> CSSOM.CSSRule {
      CSSOM.CSSKeyframesRule(keyframesName, rules: cssRules.items.map { $0.deepCopy() })
    }
  }
}

#if CLIENT
  @inlinable
  public func keyframes(_ name: CSS.KeyframesName, @CSSOMBuilder _ content: () -> [CSSOM.CSSRule])
    -> CSSOM.CSSKeyframesRule
  {
    CSSOM.CSSKeyframesRule(CSS.KeyframesName.name(""))
  }

  @_disfavoredOverload
  @inlinable
  public func keyframes(_ name: String, @CSSOMBuilder _ content: () -> [CSSOM.CSSRule])
    -> CSSOM.CSSKeyframesRule
  {
    CSSOM.CSSKeyframesRule(CSS.KeyframesName.name(""))
  }
#else
  public func keyframes(_ name: CSS.KeyframesName, @CSSOMBuilder _ content: () -> [CSSOM.CSSRule])
    -> CSSOM.CSSKeyframesRule
  {
    CSSOM.CSSKeyframesRule(name, rules: content())
  }

  @_disfavoredOverload
  public func keyframes(_ name: String, @CSSOMBuilder _ content: () -> [CSSOM.CSSRule])
    -> CSSOM.CSSKeyframesRule
  {
    CSSOM.CSSKeyframesRule(.name(name), rules: content())
  }
#endif
