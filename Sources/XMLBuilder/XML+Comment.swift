import EmbeddedSwiftUtilities
import WebTypes

extension XML {
  /// XML comment node.
  public final class Comment: XML.Element {
    public static func sanitize(_ value: String) -> String {
      // Strip XML 1.0 illegal C0 control characters (only HT, LF, CR are legal)
      // and noncharacters U+FFFE / U+FFFF before neutralizing `--` and trailing `-`.
      let bytes = Array(value.utf8)
      var cleaned: [UInt8] = []
      cleaned.reserveCapacity(bytes.count)
      var i = 0
      while i < bytes.count {
        let b = bytes[i]
        if b < 0x20 {
          if b == 0x09 || b == 0x0A || b == 0x0D { cleaned.append(b) }
          i += 1
          continue
        }
        if b == 0xEF, i + 2 < bytes.count, bytes[i + 1] == 0xBF,
          bytes[i + 2] == 0xBE || bytes[i + 2] == 0xBF
        {
          i += 3
          continue
        }
        cleaned.append(b)
        i += 1
      }
      var safe = String(decoding: cleaned, as: UTF8.self)
      // XML 1.0 §2.5 forbids `--` inside a comment and a trailing `-`.
      while stringContains(safe, "--") { safe = stringReplace(safe, "--", "- -") }
      if stringEndsWith(safe, "-") { safe = "\(safe) " }
      return safe
    }

    public override var text: String? {
      get { super.text }
      set { super.text = newValue.map(Self.sanitize) }
    }

    public init(_ value: String) {
      super.init(specialNodeText: Self.sanitize(value))
    }

    public override func render(indent: Int = 0) -> String {
      let ind = XML.Element.safeIndentPrefix(indent)
      if let t = text {
        return "\(ind)<!--\(Self.sanitize(t))-->"
      }
      return ""
    }
  }
}
