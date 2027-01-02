import CSSBuilder
import DOMBuilder
import EmbeddedSwiftUtilities
import WebTypes

extension HTML {
  public class HTMLPreElement: HTMLElement {
    /// Creates a `<pre>` element. HTML serialization in `DOM.Element`
    /// escapes carriage returns as `&#13;` and prepends an extra `\n` when the
    /// content begins with `\n` so HTML5's leading-LF strip preserves exact values.
    public init(@HTMLBuilder content: () -> [DOM.Node] = { [] }) { super.init("pre", inline: true) { content() } }
    public override init(id: Int32) { super.init(id: id) }
  }
}

public func pre(@HTMLBuilder content: () -> [DOM.Node] = { [] }) -> HTML.HTMLPreElement {
  HTML.HTMLPreElement(content: content)
}
public func pre(_ text: String) -> HTML.HTMLPreElement { HTML.HTMLPreElement { DOM.Text(text) } }
