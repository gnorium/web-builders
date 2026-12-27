import WebTypes

/// https://drafts.csswg.org/cssom/#the-cssgroupingrule-interface
extension CSSOM {
  open class CSSGroupingRule: CSSOM.CSSRule {
    public let cssRules: CSSOM.CSSRuleList = CSSOM.CSSRuleList()

    public func insertRule(_ rule: CSSOM.CSSRule, index: Int) throws(CSSOMIndexError) {
      try cssRules.insert(rule, at: index)
    }

    public func deleteRule(_ index: Int) {
      cssRules.delete(at: index)
    }

    open override func deepCopy() -> CSSOM.CSSRule {
      let copy = CSSOM.CSSGroupingRule()
      for rule in cssRules.items {
        copy.cssRules.append(rule.deepCopy())
      }
      return copy
    }

    open override func applyingPrefix(_ prefix: String) -> CSSOM.CSSRule {
      let copy = CSSOM.CSSGroupingRule()
      for rule in cssRules.items {
        copy.cssRules.append(rule.applyingPrefix(prefix))
      }
      return copy
    }
  }
}
