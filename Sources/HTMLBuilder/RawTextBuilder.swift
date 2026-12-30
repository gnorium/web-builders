import DOMBuilder
import JSONFormat
import JSONImportMapFormat
import JSONLDFormat
import WebTypes

/// Script and style literals use Swift string interpolation. HTML escaping
/// would change operators and string values in these raw-text contexts.
@resultBuilder
public enum RawTextBuilder {
  public static func buildBlock(_ components: [DOM.Node]...) -> [DOM.Node] {
    components.flatMap { $0 }
  }

  public static func buildExpression(_ text: String) -> [DOM.Node] { [DOM.Text(text)] }
  public static func buildExpression(_ node: DOM.Node) -> [DOM.Node] { [node] }
  public static func buildExpression(_ nodes: [DOM.Node]) -> [DOM.Node] { nodes }
  public static func buildExpression(_ expression: ()) -> [DOM.Node] { [] }

  @_disfavoredOverload
  public static func buildExpression(_ content: some DOMNodeConvertible) -> [DOM.Node] {
    [content.build()]
  }

  public static func buildExpression<T: HTMLContent>(_ contents: [T]) -> [DOM.Node] {
    contents.map { $0.build() }
  }

  // JSON values can also occur as expressions inside JavaScript.
  @_disfavoredOverload
  public static func buildExpression(_ json: JSON) -> [DOM.Node] {
    HTMLBuilder.buildExpression(json)
  }

  public static func buildExpression(_ jsonLD: JSONLD) -> [DOM.Node] {
    HTMLBuilder.buildExpression(jsonLD)
  }

  public static func buildExpression(_ importMap: JSONImportMap) -> [DOM.Node] {
    HTMLBuilder.buildExpression(importMap)
  }

  public static func buildOptional(_ nodes: [DOM.Node]?) -> [DOM.Node] { nodes ?? [] }
  public static func buildEither(first nodes: [DOM.Node]) -> [DOM.Node] { nodes }
  public static func buildEither(second nodes: [DOM.Node]) -> [DOM.Node] { nodes }
  public static func buildArray(_ groups: [[DOM.Node]]) -> [DOM.Node] { groups.flatMap { $0 } }
  public static func buildLimitedAvailability(_ nodes: [DOM.Node]) -> [DOM.Node] { nodes }
}
