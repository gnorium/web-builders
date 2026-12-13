import CSSBuilder
import CSSOMBuilder
import DOMBuilder
import EmbeddedSwiftUtilities
import WebTypes

extension HTML {
  public class HTMLStyleElement: HTMLElement, @unchecked Sendable {
    public init(_ text: String? = nil) {
      super.init("style") {
        if let text = text { return [DOM.Text(styleSafeCSS(text), isRaw: true)] }
        return []
      }
    }

    public init(@CSSBuilder content: () -> [CSSOM.CSSRule]) {
      super.init("style") { [DOM.Text(styleSafeCSS(Self.renderRules(content())), isRaw: true)] }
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

    private static func sanitizeStyleNodes(_ nodes: [DOM.Node]) -> [DOM.Node] {
      nodes.map { node in
        if let text = node as? DOM.Text {
          return DOM.Text(styleSafeCSS(text.content), isRaw: true)
        }
        if let fragment = node as? DOM.DocumentFragment {
          return DOM.DocumentFragment(sanitizeStyleNodes(fragment.children))
        }
        return node
      }
    }

    public override func callAsFunction(@HTMLBuilder content: () -> [DOM.Node]) -> Self {
      self.children = Self.sanitizeStyleNodes(content())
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
