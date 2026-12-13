import CSSBuilder
import DOMBuilder
import EmbeddedSwiftUtilities
import WebTypes

extension HTML {
  public class HTMLScriptElement: HTMLElement, @unchecked Sendable {
    public init(_ text: String? = nil) {
      super.init("script") {
        if let text = text { return [DOM.Text(scriptSafeRawJS(text), isRaw: true)] }
        return []
      }
    }

    public init(@HTMLBuilder content: () -> [DOM.Node]) {
      super.init("script") { Self.sanitizeScriptNodes(content()) }
    }

    public override func callAsFunction(@HTMLBuilder content: () -> [DOM.Node]) -> Self {
      self.children = Self.sanitizeScriptNodes(content())
      return self
    }

    private static func sanitizeScriptNodes(_ nodes: [DOM.Node]) -> [DOM.Node] {
      nodes.map { node in
        if let text = node as? DOM.Text {
          return DOM.Text(scriptSafeRawJS(text.content), isRaw: true)
        }
        if let fragment = node as? DOM.DocumentFragment {
          return DOM.DocumentFragment(sanitizeScriptNodes(fragment.children))
        }
        return node
      }
    }

    public override init(id: Int32) {
      super.init(id: id)
    }
  }
}

extension HTML.HTMLScriptElement {
  public func src(_ value: String) -> Self { addingAttribute("src", value) }
  public func type(_ value: String) -> Self { addingAttribute("type", value) }
  public func async(_ value: Bool = true) -> Self {
    value ? addingAttribute("async", "async") : self
  }
  public func `defer`(_ value: Bool = true) -> Self {
    value ? addingAttribute("defer", "defer") : self
  }
  public func integrity(_ value: String) -> Self { addingAttribute("integrity", value) }
  public func crossorigin(_ value: String) -> Self { addingAttribute("crossorigin", value) }
  public func nomodule(_ value: Bool = true) -> Self {
    value ? addingAttribute("nomodule", "nomodule") : self
  }
}

public func script(_ text: String? = nil) -> HTML.HTMLScriptElement { HTML.HTMLScriptElement(text) }
public func script(@HTMLBuilder content: () -> [DOM.Node]) -> HTML.HTMLScriptElement {
  HTML.HTMLScriptElement(content: content)
}
