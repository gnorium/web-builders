import CSSBuilder
import DOMBuilder
import EmbeddedSwiftUtilities
import WebTypes

extension HTML {
  public class HTMLTitleElement: HTMLElement {
    public init(_ text: String? = nil) {
      super.init("title") {
        if let text, !stringIsEmpty(text) { [DOM.Text(text)] } else { [] }
      }
    }

    public init(_ content: () -> String) {
      let text = content()
      super.init("title") {
        if !stringIsEmpty(text) { [DOM.Text(text)] } else { [] }
      }
    }

    public override init(id: Int32) { super.init(id: id) }

    public func callAsFunction(_ text: String) -> Self {
      self.children = stringIsEmpty(text) ? [] : [DOM.Text(text)]
      return self
    }

    public func callAsFunction(_ content: () -> String) -> Self {
      self.callAsFunction(content())
    }

    @_disfavoredOverload
    public override func callAsFunction(@HTMLBuilder content: () -> [DOM.Node]) -> Self {
      self.children = content()
      return self
    }
  }
}

public func title(_ text: String = "") -> HTML.HTMLTitleElement {
  HTML.HTMLTitleElement(text)
}

public func title(_ content: () -> String) -> HTML.HTMLTitleElement {
  HTML.HTMLTitleElement(content)
}
