import EmbeddedSwiftUtilities
import WebTypes

extension XML {
  /// XML comment node.
  public final class Comment: XML.Element, @unchecked Sendable {
    public init(_ value: String) {
      // XML 1.0 §2.5 forbids `--` inside a comment and a trailing `-`.
      var safe = value
      while stringContains(safe, "--") { safe = stringReplace(safe, "--", "- -") }
      if stringEndsWith(safe, "-") { safe = "\(safe) " }
      super.init(name: "", text: safe)
    }

    public override func render(indent: Int = 0) -> String {
      let ind = stringRepeating(" ", count: indent * 2)
      if let t = text {
        return "\(ind)<!--\(t)-->"
      }
      return ""
    }
  }
}
