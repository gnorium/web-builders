import EmbeddedSwiftUtilities
import WebTypes

/// https://drafts.csswg.org/cssom/#the-cssstyledeclaration-interface
extension CSSOM {
  open class CSSStyleDeclaration: @unchecked Sendable {
    private var entries: [(String, String, Bool)] = []  // property, value, important

    /// Nested rules captured when a declaration-context `@CSSBuilder` block (e.g.
    /// inside `pseudoClass`/`nextSibling`/`selector`) contains nested rules. These
    /// are flattened against the owning rule's selector by `CSSStyleRule.cssText`.
    public var nestedRules: [CSSOM.CSSRule] = []

    public init() {}

    public var length: Int { entries.count }

    public var cssText: String {
      var parts: [String] = []
      for (property, value, important) in entries {
        let suffix = important ? " !important" : ""
        parts.append("\(property): \(value)\(suffix);")
      }
      return stringJoin(parts, separator: " ")
    }

    private func winningEntryIndex(for property: String) -> Int? {
      var lastImportant: Int? = nil
      var lastNormal: Int? = nil
      for i in 0..<entries.count {
        if stringEquals(entries[i].0, property) {
          if entries[i].2 {
            lastImportant = i
          } else {
            lastNormal = i
          }
        }
      }
      return lastImportant ?? lastNormal
    }

    open func getPropertyValue(_ property: String) -> String {
      guard let index = winningEntryIndex(for: property) else { return "" }
      return entries[index].1
    }

    public func getPropertyPriority(_ property: String) -> String {
      guard let index = winningEntryIndex(for: property) else { return "" }
      return entries[index].2 ? "important" : ""
    }

    /// Appends a declaration in exact source order without overwriting or
    /// reordering earlier declarations. Used by `@CSSBuilder` so interleaved
    /// shorthand/longhand properties and `!important` precedence follow CSS
    /// Cascade Level 5 verbatim.
    open func appendProperty(_ property: String, _ value: String, _ priority: String = "") {
      let important = stringEquals(priority, "important")
      entries.append((property, value, important))
    }

    open func setProperty(_ property: String, _ value: String, _ priority: String = "") {
      let important = stringEquals(priority, "important")
      entries.removeAll { stringEquals($0.0, property) }
      entries.append((property, value, important))
    }

    open func removeProperty(_ property: String) -> String {
      let priorValue = getPropertyValue(property)
      entries.removeAll { stringEquals($0.0, property) }
      return priorValue
    }

    public func forEach(_ body: (String, String, String) -> Void) {
      for (prop, val, important) in entries {
        body(prop, val, important ? "important" : "")
      }
    }

    func renderLines(indent: Int) -> String {
      var result = ""
      let ind = stringRepeating("  ", count: indent)
      for (property, value, important) in entries {
        let suffix = important ? " !important" : ""
        result = "\(result)\(ind)\(property): \(value)\(suffix);\n"
      }
      return result
    }
  }
}
