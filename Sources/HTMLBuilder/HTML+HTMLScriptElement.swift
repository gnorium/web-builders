import DOMBuilder
import WebTypes

extension HTML {
  public class HTMLScriptElement: HTMLElement {
    public init(_ text: String?) {
      super.init("script") {
        if let text { DOM.Text(text) }
      }
    }

    public init(@RawTextBuilder content: () -> [DOM.Node] = { [] }) {
      super.init("script", content: content)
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

extension HTML.HTMLScriptElement {
  public func src(_ value: String) -> Self { addingAttribute("src", value) }
  public func type(_ value: String) -> Self { addingAttribute("type", value) }
  public func async(_ value: Bool = true) -> Self {
    addingBooleanAttribute("async", value)
  }
  public func `defer`(_ value: Bool = true) -> Self {
    addingBooleanAttribute("defer", value)
  }
  public func integrity(_ value: String) -> Self { addingAttribute("integrity", value) }
  public func crossorigin(_ value: String) -> Self { addingAttribute("crossorigin", value) }
  public func nomodule(_ value: Bool = true) -> Self {
    addingBooleanAttribute("nomodule", value)
  }
}

public func script(_ text: String? = nil) -> HTML.HTMLScriptElement { HTML.HTMLScriptElement(text) }
public func script(@RawTextBuilder content: () -> [DOM.Node]) -> HTML.HTMLScriptElement {
  HTML.HTMLScriptElement(content: content)
}
