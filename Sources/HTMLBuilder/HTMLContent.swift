import DOMBuilder
import WebTypes

public protocol HTMLContent: DOMNodeConvertible {
  var nodeType: HTML.NodeType { get }
  var serializedTextContent: String? { get }
}

extension HTMLContent {
  public var nodeType: HTML.NodeType { .elementNode }
  /// Content a node carries of itself during static HTML serialization—nil for everything
  /// except a text node. Named `serializedTextContent` so it never collides with the live
  /// browser `DOM.Node.textContent: String` bridge property in optional contexts.
  public var serializedTextContent: String? { nil }
}

extension DOM.Node: HTMLContent {
  public var serializedTextContent: String? {
    guard let text = self as? DOM.Text else { return nil }
    if text.structuredNodes != nil { return text.render() }
    return text.content
  }
}
