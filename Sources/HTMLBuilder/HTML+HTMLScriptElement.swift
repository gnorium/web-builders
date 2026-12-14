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
      var out: [DOM.Node] = []
      var pending = StringBuffer()
      var hasPending = false
      func flush() {
        guard hasPending else { return }
        out.append(DOM.Text(scriptSafeRawJS(pending.build()), isRaw: true))
        pending = StringBuffer()
        hasPending = false
      }
      func visit(_ list: [DOM.Node]) {
        for node in list {
          if let text = node as? DOM.Text {
            pending.append(text.content)
            hasPending = true
          } else if let fragment = node as? DOM.DocumentFragment {
            visit(fragment.children)
          } else {
            flush()
            out.append(node)
          }
        }
      }
      visit(nodes)
      flush()
      return out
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
