import EmbeddedSwiftUtilities
import WebTypes

extension XML {
  /// Text content node.
  public final class Text: XML.Element {
    public init(_ value: String) {
      super.init(specialNodeText: value)
    }

    public override func render(indent: Int = 0) -> String {
      let ind = XML.Element.safeIndentPrefix(indent)
      if let t = text, !stringIsEmpty(t) {
        return "\(ind)\(xmlEscape(t))"
      }
      return ""
    }
  }
}
