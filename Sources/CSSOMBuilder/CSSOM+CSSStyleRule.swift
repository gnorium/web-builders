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
        let oldSlots: [(slot: Int, rule: CSSOM.CSSRule)] = slottedNestedRules.map {
          (slot: $0.beforeOrderID, rule: $0.rule)
        }
        let assigned = CSSOM.assignNestedRuleSlots(old: oldSlots, new: newValue, endSlot: Int.max)
        slottedNestedRules = assigned.map { SlottedNestedRule(beforeOrderID: $0.slot, rule: $0.rule) }
      }
    }

    /// Appends a nested rule after all declarations and existing nested rules.
    public func appendNestedRule(_ rule: CSSOM.CSSRule) {
      slottedNestedRules.append(SlottedNestedRule(beforeOrderID: Int.max, rule: rule))
    }

    /// Inserts `rule` at `index` in `orderedItems` (`0...orderedItems.count`),
    /// preserving the cascade positions of existing declarations and nested rules.
    public func insertNestedRule(_ rule: CSSOM.CSSRule, atItemIndex index: Int)
      throws(CSSOMIndexError)
    {
      var entries = style.orderedEntries
      let totalCount = entries.count + slottedNestedRules.count
      guard index >= 0 && index <= totalCount else {
        throw CSSOMIndexError.indexOutOfBounds(index: index, count: totalCount)
      }

      var curItem = 0
      var entryIndex = 0
      var ruleIndex = 0
      while curItem < index {
        if ruleIndex < slottedNestedRules.count
          && (entryIndex >= entries.count
            || slottedNestedRules[ruleIndex].beforeOrderID <= entries[entryIndex].orderID)
        {
          ruleIndex += 1
        } else {
          entryIndex += 1
        }
        curItem += 1
      }

      if entryIndex > 0 && entryIndex < entries.count
        && entries[entryIndex - 1].orderID == entries[entryIndex].orderID
      {
        slottedNestedRules = remapSlots { $0 }
        style.renumberOrderIDs()
        entries = style.orderedEntries
      }

      let beforeOrderID: Int
      if entryIndex < entries.count {
        var slot = entries[entryIndex].orderID
        if ruleIndex < slottedNestedRules.count && slottedNestedRules[ruleIndex].beforeOrderID < slot
        {
          slot = slottedNestedRules[ruleIndex].beforeOrderID
        }
        beforeOrderID = slot
      } else if ruleIndex < slottedNestedRules.count {
        beforeOrderID = slottedNestedRules[ruleIndex].beforeOrderID
      } else {
        beforeOrderID = Int.max
      }

      slottedNestedRules.insert(
        SlottedNestedRule(beforeOrderID: beforeOrderID, rule: rule),
        at: ruleIndex
      )
    }

    /// Removes and returns the nested rule at `index` in `nestedRules`
    /// without shifting the positions of remaining nested rules.
    @discardableResult
    public func removeNestedRule(at index: Int) throws(CSSOMIndexError) -> CSSOM.CSSRule {
      guard index >= 0 && index < slottedNestedRules.count else {
        throw CSSOMIndexError.indexOutOfBounds(index: index, count: slottedNestedRules.count)
      }
      return slottedNestedRules.remove(at: index).rule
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
      if !CSSOM.hasSelectorToken(full) {
        return ""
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

  // MARK: - Nested Rule Slot Reconciliation

  /// Reconciles an updated `nestedRules` array against existing slotted rules
  /// so unchanged rules keep their cascade slots, in-place replacements inherit
  /// the replaced slot, and genuinely new trailing rules receive `endSlot`.
  static func assignNestedRuleSlots(
    old: [(slot: Int, rule: CSSOM.CSSRule)],
    new: [CSSOM.CSSRule],
    endSlot: Int
  ) -> [(slot: Int, rule: CSSOM.CSSRule)] {
    if new.isEmpty { return [] }
    if old.isEmpty {
      return new.map { (slot: endSlot, rule: $0) }
    }

    var prefix = 0
    while prefix < old.count && prefix < new.count && old[prefix].rule === new[prefix] {
      prefix += 1
    }

    var oldEnd = old.count
    var newEnd = new.count
    while oldEnd > prefix && newEnd > prefix && old[oldEnd - 1].rule === new[newEnd - 1] {
      oldEnd -= 1
      newEnd -= 1
    }

    var result: [(slot: Int, rule: CSSOM.CSSRule)] = []
    result.reserveCapacity(new.count)
    for i in 0..<prefix {
      result.append(old[i])
    }

    let midOldCount = oldEnd - prefix
    let midNewCount = newEnd - prefix
    var midMatches: [(oldIdx: Int, newIdx: Int)] = []

    if midOldCount > 0 && midNewCount > 0 {
      if midOldCount <= 65_536 / midNewCount {
        let cols = midNewCount + 1
        var dp = Array(repeating: 0, count: (midOldCount + 1) * cols)
        var oi = midOldCount - 1
        while oi >= 0 {
          var ni = midNewCount - 1
          while ni >= 0 {
            if old[prefix + oi].rule === new[prefix + ni] {
              dp[oi * cols + ni] = dp[(oi + 1) * cols + (ni + 1)] + 1
            } else {
              let down = dp[(oi + 1) * cols + ni]
              let right = dp[oi * cols + (ni + 1)]
              dp[oi * cols + ni] = down >= right ? down : right
            }
            ni -= 1
          }
          oi -= 1
        }
        var r = 0
        var c = 0
        while r < midOldCount && c < midNewCount {
          if old[prefix + r].rule === new[prefix + c] {
            midMatches.append((prefix + r, prefix + c))
            r += 1
            c += 1
          } else if dp[(r + 1) * cols + c] >= dp[r * cols + (c + 1)] {
            r += 1
          } else {
            c += 1
          }
        }
      } else {
        var positionsByRule: [ObjectIdentifier: [Int]] = [:]
        for oi in prefix..<oldEnd {
          positionsByRule[ObjectIdentifier(old[oi].rule), default: []].append(oi)
        }
        var cursorByRule: [ObjectIdentifier: Int] = [:]
        var searchOld = prefix
        for ni in prefix..<newEnd {
          let key = ObjectIdentifier(new[ni])
          guard let positions = positionsByRule[key] else { continue }
          var cursor = cursorByRule[key] ?? 0
          while cursor < positions.count && positions[cursor] < searchOld {
            cursor += 1
          }
          if cursor < positions.count {
            let found = positions[cursor]
            midMatches.append((found, ni))
            searchOld = found + 1
            cursor += 1
          }
          cursorByRule[key] = cursor
        }
      }
    }

    var prevOld = prefix - 1
    var prevNew = prefix - 1
    func fillGap(nextOld: Int, nextNew: Int) {
      let boundarySlot = nextOld < old.count ? old[nextOld].slot : endSlot
      let gapNewCount = nextNew - prevNew - 1
      let gapOldCount = nextOld - prevOld - 1
      for k in 0..<gapNewCount {
        let rule = new[prevNew + 1 + k]
        let slot = k < gapOldCount ? old[prevOld + 1 + k].slot : boundarySlot
        result.append((slot, rule))
      }
    }

    for match in midMatches {
      fillGap(nextOld: match.oldIdx, nextNew: match.newIdx)
      result.append((old[match.oldIdx].slot, new[match.newIdx]))
      prevOld = match.oldIdx
      prevNew = match.newIdx
    }
    fillGap(nextOld: oldEnd, nextNew: newEnd)

    let suffixCount = old.count - oldEnd
    for k in 0..<suffixCount {
      result.append(old[oldEnd + k])
    }
    return result
  }

  // MARK: - Shared ASCII & CSS Lexical Helpers

  static func isASCIIWhitespace(_ byte: UInt8) -> Bool {
    byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0C || byte == 0x0D
  }

  package static func trimASCIIWhitespace(_ text: String) -> String {
    let bytes = Array(text.utf8)
    var start = 0
    while start < bytes.count && isASCIIWhitespace(bytes[start]) {
      start += 1
    }
    guard start < bytes.count else { return "" }
    var i = start
    var end = start
    var quote: UInt8 = 0
    var inComment = false
    while i < bytes.count {
      let b = bytes[i]
      if inComment {
        if b == 0x2A && i + 1 < bytes.count && bytes[i + 1] == 0x2F {
          inComment = false
          i += 2
          end = i
          continue
        }
        i += 1
        end = i
        continue
      }
      if quote != 0 {
        if b == 0x5C {
          if i + 1 < bytes.count && bytes[i + 1] == 0x0D && i + 2 < bytes.count
            && bytes[i + 2] == 0x0A
          {
            i += 3
          } else if i + 1 < bytes.count
            && (bytes[i + 1] == 0x0A || bytes[i + 1] == 0x0D || bytes[i + 1] == 0x0C)
          {
            i += 2
          } else {
            i = advanceCSSEscape(bytes, from: i)
          }
          end = i
          continue
        }
        if b == quote { quote = 0 }
        i += 1
        end = i
        continue
      }
      if b == 0x2F && i + 1 < bytes.count && bytes[i + 1] == 0x2A {
        inComment = true
        i += 2
        end = i
        continue
      }
      if b == 0x5C {
        i = advanceCSSEscape(bytes, from: i)
        end = i
        continue
      }
      if b == 0x22 || b == 0x27 {
        quote = b
        i += 1
        end = i
        continue
      }
      if isASCIIWhitespace(b) {
        i += 1
        continue
      }
      i += 1
      end = i
    }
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
  /// quoted string literals. When `compoundWrappedReplacement` is provided,
  /// any `&` whose surrounding tokens would merge identifiers or violate
  /// compound-selector grammar for a type/universal parent uses the wrapped form.
  private static func scanAmpersands(
    _ selector: String,
    replacingWith replacement: String,
    compoundWrappedReplacement: String? = nil
  ) -> (result: String, replaced: Bool) {
    let bytes = Array(selector.utf8)
    let repBytes = Array(replacement.utf8)
    let wrappedBytes: [UInt8]
    let useCompoundGuard: Bool
    if let wrapped = compoundWrappedReplacement {
      wrappedBytes = Array(wrapped.utf8)
      useCompoundGuard = true
    } else {
      wrappedBytes = []
      useCompoundGuard = false
    }
    var out: [UInt8] = []
    out.reserveCapacity(bytes.count)
    var quote: UInt8 = 0
    var inComment = false
    var replaced = false
    var prevWasCompoundStartBoundary = true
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
        if b == 0x5C {  // backslash escape inside string
          if i + 1 < bytes.count && bytes[i + 1] == 0x0D && i + 2 < bytes.count
            && bytes[i + 2] == 0x0A
          {
            out.append(0x5C)
            out.append(0x0D)
            out.append(0x0A)
            i += 3
          } else if i + 1 < bytes.count
            && (bytes[i + 1] == 0x0A || bytes[i + 1] == 0x0D || bytes[i + 1] == 0x0C)
          {
            out.append(0x5C)
            out.append(bytes[i + 1])
            i += 2
          } else {
            let next = advanceCSSEscape(bytes, from: i)
            out.append(contentsOf: bytes[i..<next])
            i = next
          }
          continue
        }
        out.append(b)
        if b == quote {
          quote = 0
          prevWasCompoundStartBoundary = false
        }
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
        let next = advanceCSSEscape(bytes, from: i)
        out.append(contentsOf: bytes[i..<next])
        prevWasCompoundStartBoundary = false
        i = next
        continue
      }
      if b == 0x22 || b == 0x27 {  // '"' or '\''
        quote = b
        out.append(b)
        prevWasCompoundStartBoundary = false
        i += 1
        continue
      }
      if b == 0x7C && i + 1 < bytes.count && bytes[i + 1] == 0x7C {  // '||'
        out.append(0x7C)
        out.append(0x7C)
        prevWasCompoundStartBoundary = true
        i += 2
        continue
      }
      if b == 0x26 {  // '&'
        if useCompoundGuard {
          var after = i + 1
          while after + 1 < bytes.count && bytes[after] == 0x2F && bytes[after + 1] == 0x2A {
            after += 2
            while after + 1 < bytes.count
              && !(bytes[after] == 0x2A && bytes[after + 1] == 0x2F)
            {
              after += 1
            }
            if after + 1 < bytes.count {
              after += 2
            } else {
              after = bytes.count
            }
          }
          let afterSafe: Bool
          if after >= bytes.count {
            afterSafe = true
          } else {
            let next = bytes[after]
            afterSafe =
              isASCIIWhitespace(next)
              || next == 0x3E || next == 0x2B || next == 0x7E  // '>', '+', '~'
              || (next == 0x7C && after + 1 < bytes.count && bytes[after + 1] == 0x7C)  // '||'
              || next == 0x2E || next == 0x23 || next == 0x5B || next == 0x3A  // '.', '#', '[', ':'
              || next == 0x29 || next == 0x2C  // ')', ','
          }
          if prevWasCompoundStartBoundary && afterSafe {
            out.append(contentsOf: repBytes)
          } else {
            out.append(contentsOf: wrappedBytes)
          }
        } else {
          out.append(contentsOf: repBytes)
        }
        replaced = true
        prevWasCompoundStartBoundary = false
        i += 1
        continue
      }
      out.append(b)
      prevWasCompoundStartBoundary =
        isASCIIWhitespace(b)
        || b == 0x3E || b == 0x2B || b == 0x7E  // '>', '+', '~'
        || b == 0x28 || b == 0x2C  // '(', ','
      i += 1
    }
    return (String(decoding: out, as: UTF8.self), replaced)
  }

  /// True iff `selector` contains at least one lexical nesting selector `&`
  /// outside comments, quoted strings, and backslash escapes.
  public static func containsNestingSelector(_ selector: String) -> Bool {
    scanAmpersands(selector, replacingWith: "").replaced
  }

  /// True iff `selector` contains at least one non-whitespace selector token
  /// outside CSS comments.
  static func hasSelectorToken(_ selector: String) -> Bool {
    let bytes = Array(selector.utf8)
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
      return true
    }
    return false
  }

  /// True iff `selector` consists solely of one or more adjacent `&` nesting
  /// selectors (a single self compound) with optional leading/trailing ASCII
  /// whitespace and CSS comments (e.g. `"&"`, `" & "`, `"&&"`), rejecting
  /// internal descendant whitespace such as `"& &"` or `"& /* note */ &"`.
  public static func isBareSelfSelector(_ selector: String) -> Bool {
    let bytes = Array(selector.utf8)
    var sawAmpersand = false
    var sawWhitespaceAfterAmpersand = false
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
        if sawAmpersand {
          sawWhitespaceAfterAmpersand = true
        }
        i += 1
        continue
      }
      if b == 0x26 {  // '&'
        if sawWhitespaceAfterAmpersand {
          return false
        }
        sawAmpersand = true
        i += 1
        continue
      }
      return false
    }
    return sawAmpersand && !inComment
  }

  private struct AmpersandInspection {
    let count: Int
    let isSingleLeadingSafe: Bool
  }

  private static func isCSSHexDigit(_ b: UInt8) -> Bool {
    (b >= 0x30 && b <= 0x39) || (b >= 0x41 && b <= 0x46) || (b >= 0x61 && b <= 0x66)
  }

  /// Advances `index` past a CSS backslash escape starting at `bytes[index] == 0x5C`.
  /// Per CSS Syntax Level 3, a hex escape consumes up to 6 hex digits plus one
  /// optional trailing whitespace (treating CRLF as a single whitespace).
  package static func advanceCSSEscape(_ bytes: [UInt8], from index: Int) -> Int {
    var i = index + 1
    guard i < bytes.count else { return i }
    if isCSSHexDigit(bytes[i]) {
      var hexCount = 0
      while i < bytes.count && hexCount < 6 && isCSSHexDigit(bytes[i]) {
        i += 1
        hexCount += 1
      }
      if i < bytes.count && isASCIIWhitespace(bytes[i]) {
        if bytes[i] == 0x0D && i + 1 < bytes.count && bytes[i + 1] == 0x0A {
          i += 2
        } else {
          i += 1
        }
      }
      return i
    }
    if bytes[i] == 0x0A || bytes[i] == 0x0C || bytes[i] == 0x0D {
      return i
    }
    i += 1
    while i < bytes.count && (bytes[i] & 0xC0) == 0x80 {
      i += 1
    }
    return i
  }

  /// True iff the first selector token (skipping leading whitespace and comments)
  /// is a type selector, universal selector (`*`), or namespace-qualified
  /// type/universal selector (`svg|a`, `|div`, `*|*`).
  private static func startsWithTypeOrUniversalSelector(_ selector: String) -> Bool {
    let bytes = Array(selector.utf8)
    var i = 0
    while i < bytes.count {
      let b = bytes[i]
      if isASCIIWhitespace(b) {
        i += 1
        continue
      }
      if b == 0x2F && i + 1 < bytes.count && bytes[i + 1] == 0x2A {
        i += 2
        while i + 1 < bytes.count && !(bytes[i] == 0x2A && bytes[i + 1] == 0x2F) {
          i += 1
        }
        if i + 1 < bytes.count {
          i += 2
        } else {
          return false
        }
        continue
      }
      return b != 0x2E && b != 0x23 && b != 0x5B && b != 0x3A && b != 0x26
    }
    return false
  }

  /// True iff `selector` contains a top-level CSS combinator (`>`, `+`, `~`,
  /// `||`, or descendant whitespace between selector tokens) outside comments,
  /// quoted strings, backslash escapes, and `(...)`/`[...]` groups.
  static func isComplexSelector(_ selector: String) -> Bool {
    let bytes = Array(selector.utf8)
    var depth = 0
    var quote: UInt8 = 0
    var inComment = false
    var sawToken = false
    var sawWhitespaceAfterToken = false
    var i = 0
    while i < bytes.count {
      let b = bytes[i]
      if inComment {
        if b == 0x2A && i + 1 < bytes.count && bytes[i + 1] == 0x2F {  // '*/'
          inComment = false
          i += 2
          continue
        }
        i += 1
        continue
      }
      if quote != 0 {
        if b == 0x5C {
          i += (i + 1 < bytes.count) ? 2 : 1
          continue
        }
        if b == quote { quote = 0 }
        i += 1
        continue
      }
      if b == 0x2F && i + 1 < bytes.count && bytes[i + 1] == 0x2A {  // '/*'
        inComment = true
        i += 2
        continue
      }
      if depth > 0 {
        if b == 0x5C {
          i = advanceCSSEscape(bytes, from: i)
          continue
        }
        if b == 0x22 || b == 0x27 {
          quote = b
        } else if b == 0x28 || b == 0x5B {
          depth += 1
        } else if b == 0x29 || b == 0x5D {
          depth -= 1
        }
        i += 1
        continue
      }
      if isASCIIWhitespace(b) {
        if sawToken {
          sawWhitespaceAfterToken = true
        }
        i += 1
        continue
      }
      if b == 0x3E || b == 0x2B || b == 0x7E {  // '>', '+', '~'
        return true
      }
      if b == 0x7C && i + 1 < bytes.count && bytes[i + 1] == 0x7C {  // '||'
        return true
      }
      if sawWhitespaceAfterToken {
        return true
      }
      sawToken = true
      if b == 0x5C {
        i = advanceCSSEscape(bytes, from: i)
        continue
      }
      if b == 0x22 || b == 0x27 {
        quote = b
      } else if b == 0x28 || b == 0x5B {
        depth += 1
      }
      i += 1
    }
    return false
  }

  /// Counts unescaped lexical `&` nesting selectors and detects whether a
  /// single `&` appears safely at the top-level start of the selector.
  private static func inspectAmpersands(_ selector: String) -> AmpersandInspection {
    let bytes = Array(selector.utf8)
    var quote: UInt8 = 0
    var inComment = false
    var depth = 0
    var sawTokenBeforeFirstAmpersand = false
    var count = 0
    var firstAmpersandLeading = false
    var firstAmpersandEnd = 0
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
      if quote != 0 {
        if b == 0x5C {
          i += (i + 1 < bytes.count) ? 2 : 1
          continue
        }
        if b == quote { quote = 0 }
        i += 1
        continue
      }
      if b == 0x2F && i + 1 < bytes.count && bytes[i + 1] == 0x2A {
        inComment = true
        i += 2
        continue
      }
      if b == 0x5C {
        if count == 0 { sawTokenBeforeFirstAmpersand = true }
        i = advanceCSSEscape(bytes, from: i)
        continue
      }
      if b == 0x22 || b == 0x27 {
        if count == 0 { sawTokenBeforeFirstAmpersand = true }
        quote = b
        i += 1
        continue
      }
      if b == 0x28 || b == 0x5B {
        if count == 0 { sawTokenBeforeFirstAmpersand = true }
        depth += 1
        i += 1
        continue
      }
      if (b == 0x29 || b == 0x5D) && depth > 0 {
        depth -= 1
        i += 1
        continue
      }
      if b == 0x26 {  // '&'
        if count == 0 {
          firstAmpersandLeading = (depth == 0 && !sawTokenBeforeFirstAmpersand)
          firstAmpersandEnd = i + 1
        }
        count += 1
        i += 1
        continue
      }
      if count == 0 && !isASCIIWhitespace(b) {
        sawTokenBeforeFirstAmpersand = true
      }
      i += 1
    }

    guard count == 1 && firstAmpersandLeading else {
      return AmpersandInspection(count: count, isSingleLeadingSafe: false)
    }

    var after = firstAmpersandEnd
    while after + 1 < bytes.count && bytes[after] == 0x2F && bytes[after + 1] == 0x2A {
      after += 2
      while after + 1 < bytes.count && !(bytes[after] == 0x2A && bytes[after + 1] == 0x2F) {
        after += 1
      }
      if after + 1 < bytes.count {
        after += 2
      } else {
        after = bytes.count
      }
    }
    if after >= bytes.count {
      return AmpersandInspection(count: 1, isSingleLeadingSafe: true)
    }
    let next = bytes[after]
    let safeFollow =
      isASCIIWhitespace(next)
      || next == 0x3E || next == 0x2B || next == 0x7E  // '>', '+', '~'
      || (next == 0x7C && after + 1 < bytes.count && bytes[after + 1] == 0x7C)  // '||'
      || next == 0x2E || next == 0x23 || next == 0x5B || next == 0x3A  // '.', '#', '[', ':'
    return AmpersandInspection(count: 1, isSingleLeadingSafe: safeFollow)
  }

  /// Joins a parent selector with a child selector following CSS Nesting Level 1.
  /// Multi-selector parent lists are wrapped in `:is(...)` so mixed combinations
  /// (e.g. `.a, .b` + `& + &` -> `:is(.a, .b) + :is(.a, .b)`) and maximum-specificity
  /// behavior (e.g. `#id, .a`) are preserved. Single complex parent selectors
  /// containing top-level combinators, and type/universal parents substituted into
  /// compound positions, are also wrapped in `:is(...)` whenever raw substitution
  /// would alter nesting semantics or compound-selector grammar.
  /// `&` is recognized only outside CSS comments, quoted strings, and backslash escapes.
  public static func joinSelectors(_ parent: String, _ child: String) -> String {
    let trimmedParent = trimASCIIWhitespace(parent)
    if !hasSelectorToken(trimmedParent) {
      let (stripped, replaced) = scanAmpersands(child, replacingWith: "")
      if !replaced { return child }
      return hasSelectorToken(stripped) ? trimASCIIWhitespace(stripped) : ""
    }
    if stringIsEmpty(child) { return parent }

    var nonEmptyParents: [String] = []
    for p in splitSelectorList(trimmedParent) {
      let tp = trimASCIIWhitespace(p)
      if hasSelectorToken(tp) { nonEmptyParents.append(tp) }
    }
    if nonEmptyParents.isEmpty {
      let (stripped, replaced) = scanAmpersands(child, replacingWith: "")
      if !replaced { return child }
      return hasSelectorToken(stripped) ? trimASCIIWhitespace(stripped) : ""
    }

    let singleParent: String?
    let singleParentIsComplex: Bool
    let singleParentNeedsCompoundGuard: Bool
    let wrappedParentExpr: String
    if nonEmptyParents.count == 1 {
      let only = nonEmptyParents[0]
      singleParent = only
      singleParentIsComplex = isComplexSelector(only)
      singleParentNeedsCompoundGuard =
        !singleParentIsComplex && startsWithTypeOrUniversalSelector(only)
      wrappedParentExpr =
        (singleParentIsComplex || singleParentNeedsCompoundGuard) ? ":is(\(only))" : only
    } else {
      singleParent = nil
      singleParentIsComplex = false
      singleParentNeedsCompoundGuard = false
      wrappedParentExpr = ":is(\(stringJoin(nonEmptyParents, separator: ", ")))"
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
      let inspection = inspectAmpersands(trimmedChild)
      if inspection.count > 0 {
        if let rawSingle = singleParent, singleParentNeedsCompoundGuard {
          let (expanded, _) = scanAmpersands(
            trimmedChild,
            replacingWith: rawSingle,
            compoundWrappedReplacement: wrappedParentExpr
          )
          result.append(expanded)
        } else {
          let replacement: String
          if let rawSingle = singleParent, !singleParentIsComplex || inspection.isSingleLeadingSafe {
            replacement = rawSingle
          } else {
            replacement = wrappedParentExpr
          }
          let (expanded, _) = scanAmpersands(trimmedChild, replacingWith: replacement)
          result.append(expanded)
        }
      } else {
        let prefix = singleParent ?? wrappedParentExpr
        if stringStartsWith(trimmedChild, ":") || stringStartsWith(trimmedChild, "[") {
          result.append("\(prefix)\(trimmedChild)")
        } else {
          result.append("\(prefix) \(trimmedChild)")
        }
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
        if byte == 0x5C {
          if i + 1 < bytes.count && bytes[i + 1] == 0x0D && i + 2 < bytes.count
            && bytes[i + 2] == 0x0A
          {
            i += 3
          } else if i + 1 < bytes.count
            && (bytes[i + 1] == 0x0A || bytes[i + 1] == 0x0D || bytes[i + 1] == 0x0C)
          {
            i += 2
          } else {
            i = advanceCSSEscape(bytes, from: i)
          }
          continue
        }
        if byte == quote { quote = 0 }
      } else if byte == 0x2F && i + 1 < bytes.count && bytes[i + 1] == 0x2A {  // '/*'
        inComment = true
        i += 2
        continue
      } else if byte == 0x5C {  // backslash escape in selector identifier
        i = advanceCSSEscape(bytes, from: i)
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
