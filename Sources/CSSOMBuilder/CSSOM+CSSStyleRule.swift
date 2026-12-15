import EmbeddedSwiftUtilities
import WebTypes

/// https://drafts.csswg.org/cssom/#the-cssstylerule-interface
extension CSSOM {
  public final class CSSStyleRule: CSSOM.CSSRule, @unchecked Sendable {
    #if CLIENT
      /// Shared sentinel returned by client-stripped CSS rule builders (`selector`,
      /// `descendant`, etc.). Non-empty `selectorText` ensures `processStyleBlock`
      /// never mistakes it for an inline-declaration sentinel (`""`).
      public static let clientIgnored = CSSOM.CSSStyleRule("!")
    #endif
    public var selectorText: String
    public let style: CSSOM.CSSStyleDeclaration
    public var nestedRules: [CSSOM.CSSRule]
    /// True once `applyPrefix` has already resolved `selectorText` against its
    /// ancestor prefix, so `renderFlattened` does not join it a second time.
    public var isPrefixed: Bool

    public init(
      _ selectorText: String,
      style: CSSOM.CSSStyleDeclaration = CSSOM.CSSStyleDeclaration(),
      nestedRules: [CSSOM.CSSRule] = [],
      isPrefixed: Bool = false
    ) {
      self.selectorText = selectorText
      self.style = style
      self.isPrefixed = isPrefixed
      // A declaration-context `@CSSBuilder` block stashes nested rules on the
      // declaration as a transient transport; move them onto the rule (where
      // they belong in CSSOM) and clear the declaration so it holds only
      // property declarations.
      self.nestedRules = nestedRules + style.nestedRules
      style.nestedRules = []
    }

    public override var type: UInt16 { 1 }

    public override var cssText: String {
      return renderFlattened(prefix: "")
    }

    /// Renders this rule and its nested rules as a sequence of flat rules, joining
    /// each nested rule's selector onto `prefix` (the resolved parent selector).
    /// E.g. `pseudoClass(.checked) { nextSibling(".checkbox-icon") { … } }` →
    /// `<prefix>:checked + .checkbox-icon { … }`.
    public override func renderFlattened(prefix: String) -> String {
      let full: String
      if stringIsEmpty(prefix) || isPrefixed {
        full = selectorText
      } else {
        full = CSSOM.joinSelectors(prefix, selectorText)
      }
      // Build each flat rule as its own part and join with a single newline.
      // Crucially, no trailing newline per rule: an internal "\n\n" would be
      // split by HTMLGlobalStyle's dedup (which splits blocks on "\n\n"),
      // severing closing braces—breaking @media blocks.
      var parts: [String] = []
      let decls = style.renderLines(indent: 1)
      if !stringIsEmpty(decls) {
        parts.append("\(full) {\n\(decls)}")
      }
      for rule in nestedRules {
        let text = rule.renderFlattened(prefix: full)
        if !stringIsEmpty(text) { parts.append(text) }
      }
      return stringJoin(parts, separator: "\n\n")
    }
  }

  /// Joins a parent selector with a child selector. `&` in the child is substituted
  /// with the parent selector itself (CSS nesting semantics—`&` can stand anywhere
  /// in the child, e.g. `&[data-x]`, `&:hover`, `.foo &`). If the child carries some
  /// other combinator/pseudo/attribute prefix (space, `>`, `+`, `~`, `:`, `[`), it is
  /// concatenated directly; otherwise a descendant combinator (space) is inserted.
  /// Substitutes `&` with `replacement` only outside `'...'` and `"..."` string literals.
  private static func replaceAmpersandOutsideQuotes(_ selector: String, with replacement: String)
    -> (result: String, replaced: Bool)
  {
    let bytes = Array(selector.utf8)
    let repBytes = Array(replacement.utf8)
    var out: [UInt8] = []
    out.reserveCapacity(bytes.count)
    var quote: UInt8 = 0
    var escaped = false
    var replaced = false
    for b in bytes {
      if escaped {
        out.append(b)
        escaped = false
        continue
      }
      if b == 0x5C {  // '\'
        out.append(b)
        escaped = true
        continue
      }
      if quote != 0 {
        out.append(b)
        if b == quote { quote = 0 }
        continue
      }
      if b == 0x22 || b == 0x27 {  // '"' or '\''
        quote = b
        out.append(b)
        continue
      }
      if b == 0x26 {  // '&'
        out.append(contentsOf: repBytes)
        replaced = true
      } else {
        out.append(b)
      }
    }
    return (String(decoding: out, as: UTF8.self), replaced)
  }

  public static func joinSelectors(_ parent: String, _ child: String) -> String {
    if stringIsEmpty(stringTrim(parent)) {
      let (stripped, replaced) = replaceAmpersandOutsideQuotes(child, with: "")
      return replaced ? stringTrim(stripped) : child
    }
    if stringIsEmpty(child) { return parent }

    let parents = splitSelectorList(parent)
    let children = splitSelectorList(child)

    if parents.count <= 1 && children.count <= 1 {
      let trimmedParent = stringTrim(parent)
      let trimmedChild = stringTrim(child)
      let (expanded, replaced) = replaceAmpersandOutsideQuotes(trimmedChild, with: trimmedParent)
      if replaced {
        return expanded
      }
      if stringStartsWith(trimmedChild, " ") || stringStartsWith(trimmedChild, ":")
        || stringStartsWith(trimmedChild, ">") || stringStartsWith(trimmedChild, "+")
        || stringStartsWith(trimmedChild, "~") || stringStartsWith(trimmedChild, "[")
      {
        return "\(trimmedParent)\(trimmedChild)"
      }
      return "\(trimmedParent) \(trimmedChild)"
    }

    var result: [String] = []
    for p in parents {
      let trimmedP = stringTrim(p)
      if stringIsEmpty(trimmedP) { continue }
      for c in children {
        let trimmedC = stringTrim(c)
        if stringIsEmpty(trimmedC) { continue }
        result.append(joinSelectors(trimmedP, trimmedC))
      }
    }
    return stringJoin(result, separator: ", ")
  }

  /// Splits a selector list on its top-level commas only: a comma inside
  /// `:is(…)`, `:where(…)`, `:not(…)`, `:has(…)`, an attribute selector or a
  /// quoted string belongs to that one selector, and splitting there would
  /// scope the inner list's later items as if they were selectors of their own.
  public static func splitSelectorList(_ list: String) -> [String] {
    let bytes = Array(list.utf8)
    var results: [String] = []
    var depth = 0
    var quote: UInt8 = 0
    var inComment = false
    var start = 0
    var i = 0
    while i < bytes.count {
      let byte = bytes[i]
      if inComment {
        if byte == 0x2A && i + 1 < bytes.count && bytes[i + 1] == 0x2F {  // '*/'
          inComment = false
          i += 2
          continue
        }
        i += 1
        continue
      }
      if quote != 0 {
        if byte == 0x5C { i += 2; continue }  // backslash escape
        if byte == quote { quote = 0 }
      } else if byte == 0x2F && i + 1 < bytes.count && bytes[i + 1] == 0x2A {  // '/*'
        inComment = true
        i += 2
        continue
      } else if byte == 0x5C {  // backslash escape in selector identifier
        i += 2
        continue
      } else if byte == 0x22 || byte == 0x27 {  // " '
        quote = byte
      } else if byte == 0x28 || byte == 0x5B {  // ( [
        depth += 1
      } else if (byte == 0x29 || byte == 0x5D) && depth > 0 {  // ) ]
        depth -= 1
      } else if byte == 0x2C && depth == 0 {  // ,
        results.append(String(decoding: bytes[start..<i], as: UTF8.self))
        start = i + 1
      }
      i += 1
    }
    results.append(String(decoding: bytes[start..<bytes.count], as: UTF8.self))
    return results
  }
}

/// Low-level rule-list variant. The declaration-oriented `@CSSBuilder`
/// overload is the preferred public DSL when both builders are imported.
@_disfavoredOverload
public func selector(_ sel: String, @CSSOMBuilder _ rules: () -> [CSSOM.CSSRule]) -> CSSOM.CSSStyleRule {
  CSSOM.CSSStyleRule(sel, nestedRules: rules())
}
