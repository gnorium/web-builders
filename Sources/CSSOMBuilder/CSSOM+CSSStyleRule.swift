import EmbeddedSwiftUtilities
import WebTypes

/// https://drafts.csswg.org/cssom/#the-cssstylerule-interface
extension CSSOM {
  public final class CSSStyleRule: CSSOM.CSSRule {
    #if CLIENT
      /// Shared sentinel returned by client-stripped CSS rule builders (`selector`,
      /// `descendant`, etc.). Non-empty `selectorText` ensures `processStyleBlock`
      /// never mistakes it for an inline-declaration sentinel (`""`).
      public nonisolated(unsafe) static let clientIgnored = CSSOM.CSSStyleRule("!")
    #endif

    private struct SlottedNestedRule {
      let beforeOrderID: Int
      let rule: CSSOM.CSSRule
    }

    public var selectorText: String
    /// Declaration-only storage owned by this rule (never mutates the caller's
    /// supplied `CSSStyleDeclaration` and never exposes nested rules on `style`,
    /// avoiding double-emission when callers rebuild a rule with `(style: r.style, nestedRules: r.nestedRules)`).
    public let style: CSSOM.CSSStyleDeclaration
    private var slottedNestedRules: [SlottedNestedRule]
    /// True once `applyPrefix` / `applyingPrefix` has already resolved `selectorText`
    /// against its ancestor prefix, so `renderFlattened` does not join it a second time.
    public var isPrefixed: Bool

    public var nestedRules: [CSSOM.CSSRule] {
      get { slottedNestedRules.map { $0.rule } }
      set {
        slottedNestedRules = newValue.map { SlottedNestedRule(beforeOrderID: Int.max, rule: $0) }
      }
    }

    /// Source-ordered stream combining this rule's declarations and nested rules
    /// in exact CSS Cascade order.
    public var orderedItems: [CSSOM.StyleItem] {
      let entries = style.orderedEntries
      var result: [CSSOM.StyleItem] = []
      result.reserveCapacity(entries.count + slottedNestedRules.count)
      var ruleIndex = 0
      for entry in entries {
        while ruleIndex < slottedNestedRules.count
          && slottedNestedRules[ruleIndex].beforeOrderID <= entry.orderID
        {
          result.append(.nestedRule(slottedNestedRules[ruleIndex].rule))
          ruleIndex += 1
        }
        result.append(
          .declaration(property: entry.property, value: entry.value, isImportant: entry.isImportant)
        )
      }
      while ruleIndex < slottedNestedRules.count {
        result.append(.nestedRule(slottedNestedRules[ruleIndex].rule))
        ruleIndex += 1
      }
      return result
    }

    public init(
      _ selectorText: String,
      style: CSSOM.CSSStyleDeclaration = CSSOM.CSSStyleDeclaration(),
      nestedRules: [CSSOM.CSSRule] = [],
      isPrefixed: Bool = false
    ) {
      self.selectorText = selectorText
      self.isPrefixed = isPrefixed
      let styleCopy = CSSOM.CSSStyleDeclaration()
      var slotted: [SlottedNestedRule] = []
      var declIndex = 0
      for item in style.items {
        switch item {
        case .declaration(let property, let value, let isImportant):
          styleCopy.appendProperty(property, value, isImportant ? "important" : "")
          declIndex += 1
        case .nestedRule(let rule):
          slotted.append(SlottedNestedRule(beforeOrderID: declIndex, rule: rule.deepCopy()))
        }
      }
      for rule in nestedRules {
        slotted.append(SlottedNestedRule(beforeOrderID: Int.max, rule: rule.deepCopy()))
      }
      self.style = styleCopy
      self.slottedNestedRules = slotted
    }

    public override var type: UInt16 { 1 }

    public override var cssText: String {
      renderFlattened(prefix: "")
    }

    /// Renders this rule and its nested rules as a sequence of flat rules in
    /// exact source order, flushing contiguous declaration runs around nested
    /// rules so CSS Nested Declarations cascade order is preserved verbatim.
    public override func renderFlattened(prefix: String) -> String {
      let full: String
      if stringIsEmpty(prefix) || isPrefixed {
        full = selectorText
      } else {
        full = CSSOM.joinSelectors(prefix, selectorText)
      }
      let entries = style.orderedEntries
      var parts: [String] = []
      var pendingDecls: [CSSOM.OrderedDeclaration] = []
      var ruleIndex = 0

      func flushDecls() {
        guard !pendingDecls.isEmpty else { return }
        let declText = CSSOM.CSSStyleDeclaration.renderDeclarationEntries(pendingDecls, indent: 1)
        if !stringIsEmpty(declText) {
          parts.append("\(full) {\n\(declText)}")
        }
        pendingDecls.removeAll(keepingCapacity: true)
      }

      for entry in entries {
        if ruleIndex < slottedNestedRules.count
          && slottedNestedRules[ruleIndex].beforeOrderID <= entry.orderID
        {
          flushDecls()
          while ruleIndex < slottedNestedRules.count
            && slottedNestedRules[ruleIndex].beforeOrderID <= entry.orderID
          {
            let nestedText = slottedNestedRules[ruleIndex].rule.renderFlattened(prefix: full)
            if !stringIsEmpty(nestedText) { parts.append(nestedText) }
            ruleIndex += 1
          }
        }
        pendingDecls.append(entry)
      }
      flushDecls()
      while ruleIndex < slottedNestedRules.count {
        let nestedText = slottedNestedRules[ruleIndex].rule.renderFlattened(prefix: full)
        if !stringIsEmpty(nestedText) { parts.append(nestedText) }
        ruleIndex += 1
      }
      return stringJoin(parts, separator: "\n\n")
    }

    private func remapSlots(
      transform: (CSSOM.CSSRule) -> CSSOM.CSSRule
    ) -> [SlottedNestedRule] {
      let entries = style.orderedEntries
      var remapped: [SlottedNestedRule] = []
      remapped.reserveCapacity(slottedNestedRules.count)
      var ruleIndex = 0
      for (idx, entry) in entries.enumerated() {
        while ruleIndex < slottedNestedRules.count
          && slottedNestedRules[ruleIndex].beforeOrderID <= entry.orderID
        {
          remapped.append(
            SlottedNestedRule(beforeOrderID: idx, rule: transform(slottedNestedRules[ruleIndex].rule))
          )
          ruleIndex += 1
        }
      }
      while ruleIndex < slottedNestedRules.count {
        remapped.append(
          SlottedNestedRule(beforeOrderID: Int.max, rule: transform(slottedNestedRules[ruleIndex].rule))
        )
        ruleIndex += 1
      }
      return remapped
    }

    public override func deepCopy() -> CSSOM.CSSRule {
      copy(replacingSelectorWith: selectorText)
    }

    /// Change only this selector, preserving the cascade slots of its descendants.
    package func copy(replacingSelectorWith selector: String) -> CSSOM.CSSStyleRule {
      let copy = CSSOM.CSSStyleRule(selector, style: style, isPrefixed: isPrefixed)
      copy.slottedNestedRules = remapSlots { $0.deepCopy() }
      return copy
    }

    public override func applyingPrefix(_ prefix: String) -> CSSOM.CSSRule {
      if stringIsEmpty(prefix) { return deepCopy() }
      let sel: String
      if stringIsEmpty(selectorText) {
        sel = prefix
      } else if isPrefixed {
        sel = selectorText
      } else {
        sel = CSSOM.joinSelectors(prefix, selectorText)
      }
      let copy = CSSOM.CSSStyleRule(sel, style: style, isPrefixed: true)
      copy.slottedNestedRules = remapSlots { $0.applyingPrefix(sel) }
      return copy
    }
  }

  // MARK: - Shared ASCII & CSS Lexical Helpers

  static func isASCIIWhitespace(_ byte: UInt8) -> Bool {
    byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0C || byte == 0x0D
  }

  static func trimASCIIWhitespace(_ text: String) -> String {
    let bytes = Array(text.utf8)
    var start = 0
    var end = bytes.count
    while start < end && isASCIIWhitespace(bytes[start]) { start += 1 }
    while end > start && isASCIIWhitespace(bytes[end - 1]) { end -= 1 }
    if start == 0 && end == bytes.count { return text }
    return String(decoding: bytes[start..<end], as: UTF8.self)
  }

  static func asciiLowercased(_ text: String) -> String {
    let bytes = Array(text.utf8)
    var hasUpper = false
    for b in bytes {
      if b >= 0x41 && b <= 0x5A { hasUpper = true; break }
    }
    guard hasUpper else { return text }
    var out = bytes
    for i in 0..<out.count {
      if out[i] >= 0x41 && out[i] <= 0x5A { out[i] &+= 0x20 }
    }
    return String(decoding: out, as: UTF8.self)
  }

  /// Shared lexical scanner substituting unescaped `&` outside comments and
  /// quoted string literals.
  private static func scanAmpersands(_ selector: String, replacingWith replacement: String)
    -> (result: String, replaced: Bool)
  {
    let bytes = Array(selector.utf8)
    let repBytes = Array(replacement.utf8)
    var out: [UInt8] = []
    out.reserveCapacity(bytes.count)
    var quote: UInt8 = 0
    var inComment = false
    var replaced = false
    var i = 0
    while i < bytes.count {
      let b = bytes[i]
      if inComment {
        out.append(b)
        if b == 0x2A && i + 1 < bytes.count && bytes[i + 1] == 0x2F {  // '*/'
          out.append(0x2F)
          inComment = false
          i += 2
          continue
        }
        i += 1
        continue
      }
      if quote != 0 {
        out.append(b)
        if b == 0x5C {  // backslash escape inside string
          if i + 1 < bytes.count {
            out.append(bytes[i + 1])
            i += 2
          } else {
            i += 1
          }
          continue
        }
        if b == quote { quote = 0 }
        i += 1
        continue
      }
      if b == 0x2F && i + 1 < bytes.count && bytes[i + 1] == 0x2A {  // '/*'
        inComment = true
        out.append(0x2F)
        out.append(0x2A)
        i += 2
        continue
      }
      if b == 0x5C {  // backslash escape outside string
        out.append(b)
        if i + 1 < bytes.count {
          out.append(bytes[i + 1])
          i += 2
        } else {
          i += 1
        }
        continue
      }
      if b == 0x22 || b == 0x27 {  // '"' or '\''
        quote = b
        out.append(b)
        i += 1
        continue
      }
      if b == 0x26 {  // '&'
        out.append(contentsOf: repBytes)
        replaced = true
      } else {
        out.append(b)
      }
      i += 1
    }
    return (String(decoding: out, as: UTF8.self), replaced)
  }

  /// True iff `selector` contains at least one lexical nesting selector `&`
  /// outside comments, quoted strings, and backslash escapes.
  public static func containsNestingSelector(_ selector: String) -> Bool {
    scanAmpersands(selector, replacingWith: "").replaced
  }

  /// True iff `selector` consists solely of lexical `&` nesting selector(s)
  /// plus optional ASCII whitespace and CSS comments (e.g. `"&"`, `" & "`).
  public static func isBareSelfSelector(_ selector: String) -> Bool {
    let bytes = Array(selector.utf8)
    var sawAmpersand = false
    var inComment = false
    var i = 0
    while i < bytes.count {
      let b = bytes[i]
      if inComment {
        if b == 0x2A && i + 1 < bytes.count && bytes[i + 1] == 0x2F {
          inComment = false
          i += 2
          continue
        }
        i += 1
        continue
      }
      if b == 0x2F && i + 1 < bytes.count && bytes[i + 1] == 0x2A {
        inComment = true
        i += 2
        continue
      }
      if isASCIIWhitespace(b) {
        i += 1
        continue
      }
      if b == 0x26 {  // '&'
        sawAmpersand = true
        i += 1
        continue
      }
      return false
    }
    return sawAmpersand && !inComment
  }

  /// Joins a parent selector with a child selector following CSS Nesting Level 1.
  /// Multi-selector parent lists are wrapped in `:is(...)` so mixed combinations
  /// (e.g. `.a, .b` + `& + &` -> `:is(.a, .b) + :is(.a, .b)`) and maximum-specificity
  /// behavior (e.g. `#id, .a`) are preserved. `&` is recognized only outside CSS
  /// comments, quoted strings, and backslash escapes.
  public static func joinSelectors(_ parent: String, _ child: String) -> String {
    let trimmedParent = trimASCIIWhitespace(parent)
    if stringIsEmpty(trimmedParent) {
      let (stripped, replaced) = scanAmpersands(child, replacingWith: "")
      return replaced ? trimASCIIWhitespace(stripped) : child
    }
    if stringIsEmpty(child) { return parent }

    var nonEmptyParents: [String] = []
    for p in splitSelectorList(trimmedParent) {
      let tp = trimASCIIWhitespace(p)
      if !stringIsEmpty(tp) { nonEmptyParents.append(tp) }
    }
    if nonEmptyParents.isEmpty {
      let (stripped, replaced) = scanAmpersands(child, replacingWith: "")
      return replaced ? trimASCIIWhitespace(stripped) : child
    }

    let parentExpr: String
    if nonEmptyParents.count == 1 {
      parentExpr = nonEmptyParents[0]
    } else {
      parentExpr = ":is(\(stringJoin(nonEmptyParents, separator: ", ")))"
    }

    var nonEmptyChildren: [String] = []
    for c in splitSelectorList(child) {
      let tc = trimASCIIWhitespace(c)
      if !stringIsEmpty(tc) { nonEmptyChildren.append(tc) }
    }
    if nonEmptyChildren.isEmpty { return parent }

    var result: [String] = []
    result.reserveCapacity(nonEmptyChildren.count)
    for trimmedChild in nonEmptyChildren {
      let (expanded, replaced) = scanAmpersands(trimmedChild, replacingWith: parentExpr)
      if replaced {
        result.append(expanded)
      } else if stringStartsWith(trimmedChild, ":") || stringStartsWith(trimmedChild, "[") {
        result.append("\(parentExpr)\(trimmedChild)")
      } else {
        result.append("\(parentExpr) \(trimmedChild)")
      }
    }
    return stringJoin(result, separator: ", ")
  }

  /// Splits `list` on top-level commas outside comments, quoted strings,
  /// backslash escapes, and balanced `(...)`/`[...]` groups.
  static func splitTopLevelCommas(_ list: String) -> [String] {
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

  /// Splits a selector list on its top-level commas only: a comma inside
  /// `:is(…)`, `:where(…)`, `:not(…)`, `:has(…)`, an attribute selector or a
  /// quoted string belongs to that one selector, and splitting there would
  /// scope the inner list's later items as if they were selectors of their own.
  public static func splitSelectorList(_ list: String) -> [String] {
    splitTopLevelCommas(list)
  }
}

/// Low-level rule-list variant. The declaration-oriented `@CSSBuilder`
/// overload is the preferred public DSL when both builders are imported.
@_disfavoredOverload
public func selector(_ sel: String, @CSSOMBuilder _ rules: () -> [CSSOM.CSSRule]) -> CSSOM.CSSStyleRule {
  CSSOM.CSSStyleRule(sel, nestedRules: rules())
}
