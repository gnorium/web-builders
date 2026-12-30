import DOMBuilder
import EmbeddedSwiftUtilities
import HTMLBuilder
import WebTypes

extension SVG {
  public class SVGTSpanElement: SVGElement, SVGGraphicsElementBuildable {
    public init(@SVGBuilder content: () -> [DOM.Node] = { [] }) {
      super.init("tspan", children: content())
    }
    public init(_ value: String) {
      super.init("tspan", children: [HTMLText(content: value)])
    }
    public override init(id: Int32) { super.init(id: id) }
  }
}

extension SVG.SVGTSpanElement: SVGTextContentElementAttributes {
  public func x(_ value: CSS.Length) -> Self { addingAttribute("x", value.value) }
  public func x(_ value: CSS.Percentage) -> Self { addingAttribute("x", value.value) }
  public func x(_ value: Int) -> Self { addingAttribute("x", "\(value)px") }
  public func x(_ value: Double) -> Self { addingAttribute("x", "\(value)px") }
  public func x(_ value: Float) -> Self { addingAttribute("x", "\(doubleToString(Double(value)))px") }
  public func y(_ value: CSS.Length) -> Self { addingAttribute("y", value.value) }
  public func y(_ value: CSS.Percentage) -> Self { addingAttribute("y", value.value) }
  public func y(_ value: Int) -> Self { addingAttribute("y", "\(value)px") }
  public func y(_ value: Double) -> Self { addingAttribute("y", "\(value)px") }
  public func y(_ value: Float) -> Self { addingAttribute("y", "\(doubleToString(Double(value)))px") }
  public func dx(_ value: CSS.Length) -> Self { addingAttribute("dx", value.value) }
  public func dx(_ value: CSS.Percentage) -> Self { addingAttribute("dx", value.value) }
  public func dx(_ value: Int) -> Self { addingAttribute("dx", "\(value)px") }
  public func dx(_ value: Double) -> Self { addingAttribute("dx", "\(value)px") }
  public func dx(_ value: Float) -> Self { addingAttribute("dx", "\(doubleToString(Double(value)))px") }
  public func dy(_ value: CSS.Length) -> Self { addingAttribute("dy", value.value) }
  public func dy(_ value: CSS.Percentage) -> Self { addingAttribute("dy", value.value) }
  public func dy(_ value: Int) -> Self { addingAttribute("dy", "\(value)px") }
  public func dy(_ value: Double) -> Self { addingAttribute("dy", "\(value)px") }
  public func dy(_ value: Float) -> Self { addingAttribute("dy", "\(doubleToString(Double(value)))px") }
  public func textLength(_ value: CSS.Length) -> Self { addingAttribute("textLength", value.value) }
  public func textLength(_ value: CSS.Percentage) -> Self { addingAttribute("textLength", value.value) }
  public func textLength(_ value: Int) -> Self { addingAttribute("textLength", "\(value)px") }
  public func textLength(_ value: Double) -> Self { addingAttribute("textLength", "\(value)px") }
  public func textLength(_ value: Float) -> Self { addingAttribute("textLength", "\(doubleToString(Double(value)))px") }
  public func rotate(_ value: String) -> Self { addingAttribute("rotate", value) }
  public func lengthAdjust(_ value: String) -> Self { addingAttribute("lengthAdjust", value) }
}

public func tspan(_ value: String) -> SVG.SVGTSpanElement { SVG.SVGTSpanElement(value) }
public func tspan(@SVGBuilder _ content: () -> [DOM.Node] = { [] }) -> SVG.SVGTSpanElement {
  SVG.SVGTSpanElement(content: content)
}
