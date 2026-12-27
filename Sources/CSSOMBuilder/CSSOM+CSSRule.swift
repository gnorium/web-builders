import EmbeddedSwiftUtilities
import WebTypes

/// https://drafts.csswg.org/cssom/#the-cssrule-interface
extension CSSOM {
  open class CSSRule {
    open var cssText: String { "" }
    open var type: UInt16 { 0 }

    public init() {}

    /// Renders this rule with an enclosing selector `prefix` applied to any
    /// nested selector rules (including those nested inside `@media` / `@container`).
    open func renderFlattened(prefix: String) -> String {
      cssText
    }

    /// Returns an independent copy of this rule (including nested declarations and rules).
    open func deepCopy() -> CSSOM.CSSRule {
      CSSOM.CSSRule()
    }

    /// Returns a prefixed copy of this rule while preserving interleaved
    /// declaration and nested-rule order.
    open func applyingPrefix(_ prefix: String) -> CSSOM.CSSRule {
      deepCopy()
    }
  }
}
