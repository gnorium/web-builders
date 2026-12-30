import CSSBuilder
import CSSOMBuilder
import DOMBuilder
import EmbeddedSwiftUtilities
import WebTypes

extension HTML {
  public class HTMLStyleElement: HTMLElement {
    public init(_ text: String?) {
      super.init("style") {
        if let text { DOM.Text(text) }
      }
    }

    public init(@CSSBuilder content: () -> [CSSOM.CSSRule] = { [] }) {
      let rendered = Self.renderRules(content())
      super.init("style") {
        if !stringIsEmpty(rendered) { DOM.Text(rendered) }
      }
    }

    private static func renderRules(_ rules: [CSSOM.CSSRule]) -> String {
      var css = StringBuffer()
      for rule in rules {
        let text = rule.cssText
        if !stringIsEmpty(text) {
          css.append(text)
          css.append("\n")
        }
      }
      return css.build()
    }

    @_disfavoredOverload
    public init(@RawTextBuilder content: () -> [DOM.Node]) {
      super.init("style", content: content)
    }

    public override func callAsFunction(@RawTextBuilder content: () -> [DOM.Node]) -> Self {
      children = content()
      return self
    }

    public override init(id: Int32) {
      super.init(id: id)
    }
  }
}
extension HTML.HTMLStyleElement {
  public func media(_ value: String) -> Self { addingAttribute("media", value) }
  public func type(_ value: String) -> Self { addingAttribute("type", value) }
}

public func style(_ text: String? = nil) -> HTML.HTMLStyleElement { HTML.HTMLStyleElement(text) }
public func style(@CSSBuilder content: () -> [CSSOM.CSSRule]) -> HTML.HTMLStyleElement {
  HTML.HTMLStyleElement(content: content)
}

@_disfavoredOverload
public func style(@RawTextBuilder content: () -> [DOM.Node]) -> HTML.HTMLStyleElement {
  HTML.HTMLStyleElement(content: content)
}
