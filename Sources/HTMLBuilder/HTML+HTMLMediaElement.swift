import CSSBuilder
import DOMBuilder
import EmbeddedSwiftUtilities
import WebTypes

extension HTML {
  public class HTMLMediaElement: HTMLElement, @unchecked Sendable {
    public init(_ name: String, @HTMLBuilder content: () -> [DOM.Node] = { [] }) {
      super.init(name) { content() }
    }

    public override init(id: Int32) {
      super.init(id: id)
    }
  }
}

extension HTML.HTMLMediaElement {
  public func src(_ value: String) -> Self { addingAttribute("src", value) }
  public func preload(_ value: String) -> Self { addingAttribute("preload", value) }
  public func autoplay(_ value: Bool = true) -> Self {
    addingBooleanAttribute("autoplay", value)
  }
  public func loop(_ value: Bool = true) -> Self { addingBooleanAttribute("loop", value) }
  public func muted(_ value: Bool = true) -> Self {
    addingBooleanAttribute("muted", value)
  }
  public func controls(_ value: Bool = true) -> Self {
    addingBooleanAttribute("controls", value)
  }
}
