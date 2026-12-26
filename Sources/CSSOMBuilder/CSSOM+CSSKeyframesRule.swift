import EmbeddedSwiftUtilities
import WebTypes

/// https://drafts.csswg.org/css-animations/#interface-csskeyframesrule
extension CSSOM {
  public final class CSSKeyframesRule: CSSOM.CSSRule, @unchecked Sendable {
    public var keyframesName: CSS.KeyframesName
    public var name: String {
      get { keyframesName.value }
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
      var body = ""
      for rule in items {
        body = "\(body)\(rule.cssText)\n"
      }
      return "@keyframes \(keyframesName.value) {\n\(body)}"
    }

    public func appendRule(_ rule: CSSOM.CSSKeyframeRule) {
      cssRules.append(rule)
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
