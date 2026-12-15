import CSSOMBuilder
import EmbeddedSwiftUtilities
import WebTypes

#if CLIENT
  @inlinable
  public func container(_ condition: String, @CSSBuilder _ content: () -> [CSSOM.CSSRule]) -> CSSOM.CSSContainerRule {
    CSSOM.CSSContainerRule("")
  }
#else
  public func container(_ condition: String, @CSSBuilder _ content: () -> [CSSOM.CSSRule]) -> CSSOM.CSSContainerRule {
    CSSOM.CSSContainerRule(condition, rules: content())
  }
#endif
