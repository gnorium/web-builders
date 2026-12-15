import CSSOMBuilder
import EmbeddedSwiftUtilities
import WebTypes

#if CLIENT
  @inlinable
  public func fontFace(@CSSBuilder _ declarations: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSFontFaceRule {
    CSSOM.CSSFontFaceRule()
  }
#else
  public func fontFace(@CSSBuilder _ declarations: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSFontFaceRule {
    CSSOM.CSSFontFaceRule(style: declarations())
  }
#endif
