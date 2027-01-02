import CSSBuilder
import CSSOMBuilder
import DOMBuilder
import EmbeddedSwiftUtilities
import HTMLBuilder
import WebTypes

extension SVG {
  public class SVGPathElement: SVGElement, SVGGraphicsElementBuildable {
    public init(@SVGBuilder content: () -> [DOM.Node] = { [] }) {
      super.init("path", children: content())
    }

    public override init(id: Int32) {
      super.init(id: id)
    }
  }
}

extension SVG.SVGPathElement {
  public func d(_ value: String) -> Self { addingAttribute("d", value) }

  public func d(_ commands: SVG.Path.Definition.Command...) -> Self {
    d(commands)
  }

  public func d(_ commands: [SVG.Path.Definition.Command]) -> Self {
    var out = StringBuffer()
    for (index, cmd) in commands.enumerated() {
      if index > 0 {
        out.append(" ")
      }
      out.append(cmd.pathString)
    }
    return addingAttribute("d", out.build())
  }

  public func pathLength(_ value: Double) -> Self {
    addingAttribute("pathLength", doubleToString(value))
  }
}

public func path(@SVGBuilder content: () -> [DOM.Node] = { [] }) -> SVG.SVGPathElement {
  SVG.SVGPathElement(content: content)
}
