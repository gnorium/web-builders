import EmbeddedSwiftUtilities
import WebTypes

public enum CSSOMPropertyMutationError: Error, Sendable, Equatable {
  case unexpandableShorthand(shorthand: String, value: String, removedProperty: String)

  public static func == (lhs: CSSOMPropertyMutationError, rhs: CSSOMPropertyMutationError) -> Bool {
    switch (lhs, rhs) {
    case (
      .unexpandableShorthand(let ls, let lv, let lr),
      .unexpandableShorthand(let rs, let rv, let rr)
    ):
      return stringEquals(ls, rs) && stringEquals(lv, rv) && stringEquals(lr, rr)
    }
  }
}

/// https://drafts.csswg.org/cssom/#the-cssstyledeclaration-interface
extension CSSOM {
  /// One entry in a declaration block's source-ordered stream, keeping
  /// interleaved declarations and nested rules in CSS Cascade order.
  public enum StyleItem {
    case declaration(property: String, value: String, isImportant: Bool)
    case nestedRule(CSSOM.CSSRule)
  }

  public struct OrderedDeclaration {
    public let orderID: Int
    public let property: String
    public let value: String
    public let isImportant: Bool
  }

  open class CSSStyleDeclaration {
    private struct EffectiveValue {
      let value: String
      let important: Bool
      let isPendingSubstitution: Bool
      let originID: Int
    }

    private var entries: [OrderedDeclaration] = []
    private var nextOrderID: Int = 0
    /// Complete source-ordered stream of declarations and nested rules.
    /// `CSSStyleRule.init` copies from this stream without mutating it.
    public private(set) var items: [CSSOM.StyleItem] = []

    private var effectiveDirty: Bool = false
    private var effectiveMap: [[UInt8]: EffectiveValue] = [:]

    /// Nested rules captured when a declaration-context `@CSSBuilder` block
    /// contains nested rules. Setting this preserves existing nested-rule
    /// positions relative to declarations and appends genuinely new trailing
    /// entries at the end.
    public var nestedRules: [CSSOM.CSSRule] {
      get {
        var result: [CSSOM.CSSRule] = []
        for item in items {
          if case .nestedRule(let rule) = item {
            result.append(rule)
          }
        }
        return result
      }
      set {
        var declarations: [CSSOM.StyleItem] = []
        var oldSlotted: [(slot: Int, rule: CSSOM.CSSRule)] = []
        declarations.reserveCapacity(entries.count)
        for item in items {
          switch item {
          case .declaration:
            declarations.append(item)
          case .nestedRule(let rule):
            oldSlotted.append((declarations.count, rule))
          }
        }
        let assigned = CSSOM.assignNestedRuleSlots(
          old: oldSlotted,
          new: newValue,
          endSlot: declarations.count
        )
        var rebuilt: [CSSOM.StyleItem] = []
        rebuilt.reserveCapacity(declarations.count + assigned.count)
        var ruleIndex = 0
        for declIndex in 0..<declarations.count {
          while ruleIndex < assigned.count && assigned[ruleIndex].slot <= declIndex {
            rebuilt.append(.nestedRule(assigned[ruleIndex].rule))
            ruleIndex += 1
          }
          rebuilt.append(declarations[declIndex])
        }
        while ruleIndex < assigned.count {
          rebuilt.append(.nestedRule(assigned[ruleIndex].rule))
          ruleIndex += 1
        }
        items = rebuilt
      }
    }

    public init() {}

    public var length: Int { entries.count }

    /// Declarations in source order with their monotonic `orderID`s.
    public var orderedEntries: [OrderedDeclaration] { entries }

    public var cssText: String {
      if entries.isEmpty { return "" }
      var buffer: [UInt8] = []
      buffer.reserveCapacity(entries.count * 24)
      for i in 0..<entries.count {
        if i > 0 { buffer.append(0x20) }  // ' '
        let entry = entries[i]
        buffer.append(contentsOf: entry.property.utf8)
        buffer.append(0x3A)  // ':'
        buffer.append(0x20)  // ' '
        buffer.append(contentsOf: entry.value.utf8)
        if entry.isImportant {
          buffer.append(contentsOf: " !important".utf8)
        }
        buffer.append(0x3B)  // ';'
      }
      return String(decoding: buffer, as: UTF8.self)
    }

    /// Returns a full independent copy including declarations and deep-copied nested rules.
    public func deepCopy() -> CSSOM.CSSStyleDeclaration {
      let copy = CSSOM.CSSStyleDeclaration()
      copy.items.reserveCapacity(items.count)
      copy.entries.reserveCapacity(entries.count)
      for item in items {
        switch item {
        case .declaration(let property, let value, let isImportant):
          let id = copy.nextOrderID
          copy.nextOrderID += 1
          copy.entries.append(
            OrderedDeclaration(orderID: id, property: property, value: value, isImportant: isImportant)
          )
          copy.items.append(.declaration(property: property, value: value, isImportant: isImportant))
        case .nestedRule(let rule):
          copy.items.append(.nestedRule(rule.deepCopy()))
        }
      }
      copy.effectiveDirty = !copy.entries.isEmpty
      return copy
    }

    /// Returns an independent declaration-only copy (no nested rules).
    public func declarationsOnlyCopy() -> CSSOM.CSSStyleDeclaration {
      let copy = CSSOM.CSSStyleDeclaration()
      copy.entries.reserveCapacity(entries.count)
      copy.items.reserveCapacity(entries.count)
      for entry in entries {
        let id = copy.nextOrderID
        copy.nextOrderID += 1
        copy.entries.append(
          OrderedDeclaration(
            orderID: id,
            property: entry.property,
            value: entry.value,
            isImportant: entry.isImportant
          )
        )
        copy.items.append(
          .declaration(property: entry.property, value: entry.value, isImportant: entry.isImportant)
        )
      }
      copy.effectiveDirty = !copy.entries.isEmpty
      return copy
    }

    /// Appends a nested rule at the current position in the source-ordered stream.
    public func appendNestedRule(_ rule: CSSOM.CSSRule) {
      items.append(.nestedRule(rule))
    }

    /// Inserts a nested rule at `index` in `items` (`0...items.count`) without
    /// disturbing existing declarations or nested rules.
    public func insertNestedRule(_ rule: CSSOM.CSSRule, atItemIndex index: Int)
      throws(CSSOMIndexError)
    {
      guard index >= 0 && index <= items.count else {
        throw CSSOMIndexError.indexOutOfBounds(index: index, count: items.count)
      }
      items.insert(.nestedRule(rule), at: index)
    }

    /// Removes and returns the nested rule at `index` in `nestedRules` without
    /// moving any remaining nested rules.
    @discardableResult
    public func removeNestedRule(at index: Int) throws(CSSOMIndexError) -> CSSOM.CSSRule {
      var nestedCount = 0
      var targetItemIndex: Int? = nil
      for i in 0..<items.count {
        if case .nestedRule = items[i] {
          if nestedCount == index {
            targetItemIndex = i
          }
          nestedCount += 1
        }
      }
      guard index >= 0, let itemIdx = targetItemIndex else {
        throw CSSOMIndexError.indexOutOfBounds(index: index, count: nestedCount)
      }
      if case .nestedRule(let removed) = items.remove(at: itemIdx) {
        return removed
      }
      throw CSSOMIndexError.indexOutOfBounds(index: index, count: nestedCount)
    }

    internal final func renumberOrderIDs() {
      var updated: [OrderedDeclaration] = []
      updated.reserveCapacity(entries.count)
      for i in 0..<entries.count {
        let e = entries[i]
        updated.append(
          OrderedDeclaration(
            orderID: i,
            property: e.property,
            value: e.value,
            isImportant: e.isImportant
          )
        )
      }
      entries = updated
      nextOrderID = entries.count
    }

    private func rebuildEffectiveIndexIfNeeded() {
      guard effectiveDirty else { return }
      effectiveMap.removeAll(keepingCapacity: true)
      for (originID, entry) in entries.enumerated() {
        let key = Array(entry.property.utf8)
        if let longhands = Self.shorthandLonghands(entry.property) {
          let trimmed = CSSOM.trimASCIIWhitespace(entry.value)
          if !stringIsEmpty(trimmed) && !Self.isCSSWideKeyword(trimmed)
            && Self.containsVarReference(trimmed)
          {
            for longhand in longhands {
              recordEffective(
                key: Array(longhand.utf8),
                value: "",
                important: entry.isImportant,
                isPendingSubstitution: true,
                originID: originID
              )
            }
            recordEffective(
              key: key,
              value: entry.value,
              important: entry.isImportant,
              isPendingSubstitution: true,
              originID: originID
            )
            continue
          }
          if let expanded = Self.expandShorthand(entry.property, entry.value) {
            for (longhand, lhValue) in expanded {
              recordEffective(
                key: Array(longhand.utf8),
                value: lhValue,
                important: entry.isImportant,
                isPendingSubstitution: false,
                originID: originID
              )
            }
            // Record the shorthand itself only when not already overridden with higher priority.
            recordEffective(
              key: key,
              value: entry.value,
              important: entry.isImportant,
              isPendingSubstitution: false,
              originID: originID
            )
            continue
          }
        }
        recordEffective(
          key: key,
          value: entry.value,
          important: entry.isImportant,
          isPendingSubstitution: false,
          originID: originID
        )
      }
      effectiveDirty = false
    }

    private func recordEffective(
      key: [UInt8],
      value: String,
      important: Bool,
      isPendingSubstitution: Bool,
      originID: Int
    ) {
      if let existing = effectiveMap[key] {
        if existing.important && !important {
          return
        }
      }
      effectiveMap[key] = EffectiveValue(
        value: value,
        important: important,
        isPendingSubstitution: isPendingSubstitution,
        originID: originID
      )
    }

    private func resolveEffective(for property: String) -> (value: String, important: Bool)? {
      let name = Self.normalizePropertyName(property)
      rebuildEffectiveIndexIfNeeded()

      if let longhands = Self.shorthandLonghands(name) {
        return resolveShorthandEffective(name: name, longhands: longhands)
      }

      let key = Array(name.utf8)
      guard let effective = effectiveMap[key] else { return nil }
      return (effective.value, effective.important)
    }

    private func resolveShorthandEffective(
      name: String,
      longhands: [String]
    ) -> (value: String, important: Bool)? {
      var values: [String] = []
      values.reserveCapacity(longhands.count)
      var expectedImportant: Bool? = nil
      var allPresent = true

      for lh in longhands {
        guard let eff = effectiveMap[Array(lh.utf8)],
          !eff.isPendingSubstitution,
          !stringIsEmpty(eff.value)
        else {
          allPresent = false
          break
        }
        if let exp = expectedImportant {
          if exp != eff.important {
            return nil
          }
        } else {
          expectedImportant = eff.important
        }
        values.append(eff.value)
      }

      if !allPresent {
        // Return a pending-substitution direct shorthand only when every
        // longhand still originates from that exact declaration with matching
        // importance.
        if let direct = effectiveMap[Array(name.utf8)] {
          if direct.isPendingSubstitution {
            for lh in longhands {
              guard let eff = effectiveMap[Array(lh.utf8)],
                eff.isPendingSubstitution,
                eff.originID == direct.originID,
                eff.important == direct.important
              else {
                return nil
              }
            }
            return (direct.value, direct.important)
          }
          for lh in longhands {
            if let _ = effectiveMap[Array(lh.utf8)] {
              return nil
            }
          }
          return (direct.value, direct.important)
        }
        return nil
      }

      let important = expectedImportant ?? false
      if let direct = effectiveMap[Array(name.utf8)],
        direct.important == important,
        !direct.isPendingSubstitution,
        let expanded = Self.expandShorthand(name, direct.value),
        expanded.count == values.count
      {
        var matchesAll = true
        for i in 0..<expanded.count {
          if !stringEquals(expanded[i].1, values[i]) {
            matchesAll = false
            break
          }
        }
        if matchesAll {
          return (direct.value, important)
        }
      }

      if let serialized = Self.serializeShorthand(name, longhandValues: values) {
        return (serialized, important)
      }
      return nil
    }

    open func getPropertyValue(_ property: String) -> String {
      guard let effective = resolveEffective(for: property) else { return "" }
      return effective.value
    }

    public func getPropertyPriority(_ property: String) -> String {
      guard let effective = resolveEffective(for: property) else { return "" }
      return effective.important ? "important" : ""
    }

    /// Appends a declaration in exact source order without overwriting or
    /// reordering earlier declarations. Normalizes non-custom property names
    /// and priorities using ASCII case folding, skips empty values, and
    /// rejects invalid non-empty priorities without mutating state.
    open func appendProperty(_ property: String, _ value: String, _ priority: String = "") {
      let name = Self.normalizePropertyName(property)
      guard !stringIsEmpty(name), !stringIsEmpty(value) else { return }
      guard let important = Self.parsePriority(priority) else { return }
      let id = nextOrderID
      nextOrderID += 1
      entries.append(OrderedDeclaration(orderID: id, property: name, value: value, isImportant: important))
      items.append(.declaration(property: name, value: value, isImportant: important))
      effectiveDirty = true
    }

    /// Sets `property` at the end of the declaration stream. Normalizes
    /// non-custom property names and priorities using ASCII case folding,
    /// removes existing declarations when `value` is empty, and rejects
    /// invalid non-empty priorities without mutating state.
    open func setProperty(_ property: String, _ value: String, _ priority: String = "") {
      let name = Self.normalizePropertyName(property)
      guard !stringIsEmpty(name) else { return }
      if stringIsEmpty(value) {
        _ = removeProperty(name)
        return
      }
      guard let important = Self.parsePriority(priority) else { return }
      removeDeclarationEntries(named: name)
      let id = nextOrderID
      nextOrderID += 1
      entries.append(OrderedDeclaration(orderID: id, property: name, value: value, isImportant: important))
      items.append(.declaration(property: name, value: value, isImportant: important))
      effectiveDirty = true
    }

    private func stageRemoval(of name: String)
      -> (remaining: [OrderedDeclaration], stream: [StyleItem], error: CSSOMPropertyMutationError?)
    {
      let targets = Self.shorthandLonghands(name) ?? [name]
      func covers(_ property: String) -> Bool {
        targets.contains { stringEquals($0, property) }
      }

      // Stage the source-stream rewrite, including overridden declarations. A
      // surviving sibling keeps the shorthand's order ID so nested rules
      // slotted on either side of it stay in place.
      var remaining: [OrderedDeclaration] = []
      var stream: [StyleItem] = []
      remaining.reserveCapacity(entries.count)
      stream.reserveCapacity(items.count)
      var index = 0
      for item in items {
        guard case .declaration(let property, let value, let important) = item else {
          stream.append(item)
          continue
        }
        let entry = entries[index]
        index += 1
        if stringEquals(property, name) || covers(property) { continue }
        guard let longhands = Self.shorthandLonghands(property), longhands.contains(where: covers)
        else {
          remaining.append(entry)
          stream.append(item)
          continue
        }
        if longhands.allSatisfy(covers) { continue }
        guard let expanded = Self.expandShorthand(property, value, preserveVariables: true) else {
          return (
            remaining: [],
            stream: [],
            error: .unexpandableShorthand(shorthand: property, value: value, removedProperty: name)
          )
        }
        for (sibling, component) in expanded where !covers(sibling) {
          remaining.append(
            OrderedDeclaration(
              orderID: entry.orderID, property: sibling, value: component, isImportant: important
            ))
          stream.append(.declaration(property: sibling, value: component, isImportant: important))
        }
      }
      return (remaining: remaining, stream: stream, error: nil)
    }

    /// Removes `property`, staging partial shorthand rewrites atomically.
    /// If an overlapping shorthand cannot be expanded to preserve its surviving
    /// sibling longhands, the declaration block is left unchanged and an error
    /// is thrown.
    @discardableResult
    public func removePropertyChecked(_ property: String) throws(CSSOMPropertyMutationError)
      -> String
    {
      let name = Self.normalizePropertyName(property)
      let priorValue = getPropertyValue(name)
      let staged = stageRemoval(of: name)
      if let error = staged.error {
        throw error
      }
      entries = staged.remaining
      items = staged.stream
      effectiveDirty = true
      return priorValue
    }

    open func removeProperty(_ property: String) -> String {
      let name = Self.normalizePropertyName(property)
      let priorValue = getPropertyValue(name)
      let staged = stageRemoval(of: name)
      if let _ = staged.error {
        return ""
      }
      entries = staged.remaining
      items = staged.stream
      effectiveDirty = true
      return priorValue
    }

    private func removeDeclarationEntries(named name: String) {
      let target = Array(name.utf8)
      entries.removeAll { Array($0.property.utf8) == target }
      items.removeAll { item in
        if case .declaration(let prop, _, _) = item {
          return Array(prop.utf8) == target
        }
        return false
      }
    }

    public func forEach(_ body: (String, String, String) -> Void) {
      for entry in entries {
        body(entry.property, entry.value, entry.isImportant ? "important" : "")
      }
    }

    func renderLines(indent: Int) -> String {
      Self.renderDeclarationEntries(entries, indent: indent)
    }

    static func renderDeclarationEntries(_ entries: [OrderedDeclaration], indent: Int) -> String {
      if entries.isEmpty { return "" }
      let spaceCount = indent > 0 ? indent * 2 : 0
      var buffer: [UInt8] = []
      buffer.reserveCapacity(entries.count * (spaceCount + 24))
      for entry in entries {
        if spaceCount > 0 {
          for _ in 0..<spaceCount { buffer.append(0x20) }
        }
        buffer.append(contentsOf: entry.property.utf8)
        buffer.append(0x3A)  // ':'
        buffer.append(0x20)  // ' '
        buffer.append(contentsOf: entry.value.utf8)
        if entry.isImportant {
          buffer.append(contentsOf: " !important".utf8)
        }
        buffer.append(0x3B)  // ';'
        buffer.append(0x0A)  // '\n'
      }
      return String(decoding: buffer, as: UTF8.self)
    }

    // MARK: - Property & Priority Normalization

    private static func normalizePropertyName(_ property: String) -> String {
      if stringStartsWith(property, "--") {
        return property
      }
      return CSSOM.asciiLowercased(property)
    }

    private static func parsePriority(_ priority: String) -> Bool? {
      if stringIsEmpty(priority) { return false }
      let lower = CSSOM.asciiLowercased(priority)
      if stringEquals(lower, "important") { return true }
      return nil
    }

    // MARK: - Shorthand Expansion

    private static func shorthandLonghands(_ name: String) -> [String]? {
      if stringEquals(name, "margin") {
        return ["margin-top", "margin-right", "margin-bottom", "margin-left"]
      }
      if stringEquals(name, "padding") {
        return ["padding-top", "padding-right", "padding-bottom", "padding-left"]
      }
      if stringEquals(name, "border-width") {
        return ["border-top-width", "border-right-width", "border-bottom-width", "border-left-width"]
      }
      if stringEquals(name, "border-style") {
        return ["border-top-style", "border-right-style", "border-bottom-style", "border-left-style"]
      }
      if stringEquals(name, "border-color") {
        return ["border-top-color", "border-right-color", "border-bottom-color", "border-left-color"]
      }
      if stringEquals(name, "inset") {
        return ["top", "right", "bottom", "left"]
      }
      if stringEquals(name, "margin-block") {
        return ["margin-block-start", "margin-block-end"]
      }
      if stringEquals(name, "margin-inline") {
        return ["margin-inline-start", "margin-inline-end"]
      }
      if stringEquals(name, "padding-block") {
        return ["padding-block-start", "padding-block-end"]
      }
      if stringEquals(name, "padding-inline") {
        return ["padding-inline-start", "padding-inline-end"]
      }
      if stringEquals(name, "gap") {
        return ["row-gap", "column-gap"]
      }
      if stringEquals(name, "overflow") {
        return ["overflow-x", "overflow-y"]
      }
      if stringEquals(name, "border-radius") {
        return [
          "border-top-left-radius", "border-top-right-radius",
          "border-bottom-right-radius", "border-bottom-left-radius",
        ]
      }
      if stringEquals(name, "border") {
        return [
          "border-top-width", "border-top-style", "border-top-color",
          "border-right-width", "border-right-style", "border-right-color",
          "border-bottom-width", "border-bottom-style", "border-bottom-color",
          "border-left-width", "border-left-style", "border-left-color",
          "border-image-source", "border-image-slice", "border-image-width",
          "border-image-outset", "border-image-repeat",
        ]
      }
      if stringEquals(name, "border-top") {
        return ["border-top-width", "border-top-style", "border-top-color"]
      }
      if stringEquals(name, "border-right") {
        return ["border-right-width", "border-right-style", "border-right-color"]
      }
      if stringEquals(name, "border-bottom") {
        return ["border-bottom-width", "border-bottom-style", "border-bottom-color"]
      }
      if stringEquals(name, "border-left") {
        return ["border-left-width", "border-left-style", "border-left-color"]
      }
      if stringEquals(name, "outline") {
        return ["outline-width", "outline-style", "outline-color"]
      }
      if stringEquals(name, "flex") {
        return ["flex-grow", "flex-shrink", "flex-basis"]
      }
      return nil
    }

    private static func isCSSWideKeyword(_ token: String) -> Bool {
      let lower = CSSOM.asciiLowercased(token)
      return stringEquals(lower, "initial")
        || stringEquals(lower, "inherit")
        || stringEquals(lower, "unset")
        || stringEquals(lower, "revert")
        || stringEquals(lower, "revert-layer")
    }

    private static func containsVarReference(_ value: String) -> Bool {
      scanForVarReference(value, topLevelOnly: false)
    }

    private static func containsTopLevelVarReference(_ value: String) -> Bool {
      scanForVarReference(value, topLevelOnly: true)
    }

    private static func scanForVarReference(_ value: String, topLevelOnly: Bool) -> Bool {
      let bytes = Array(value.utf8)
      var depth = 0
      var quote: UInt8 = 0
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
              i = CSSOM.advanceCSSEscape(bytes, from: i)
            }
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
          i = CSSOM.advanceCSSEscape(bytes, from: i)
          continue
        }
        if b == 0x22 || b == 0x27 {
          quote = b
          i += 1
          continue
        }
        if (!topLevelOnly || depth == 0)
          && i + 3 < bytes.count
          && (bytes[i] == 0x76 || bytes[i] == 0x56)  // v/V
          && (bytes[i + 1] == 0x61 || bytes[i + 1] == 0x41)  // a/A
          && (bytes[i + 2] == 0x72 || bytes[i + 2] == 0x52)  // r/R
          && bytes[i + 3] == 0x28  // '('
        {
          if i == 0 || !isIdentLikeByte(bytes[i - 1]) {
            return true
          }
        }
        if b == 0x28 || b == 0x5B {
          depth += 1
        } else if (b == 0x29 || b == 0x5D) && depth > 0 {
          depth -= 1
        }
        i += 1
      }
      return false
    }

    private static func inspectTopLevelVarTokens(_ tokens: [String]) -> (count: Int, firstIndex: Int) {
      var count = 0
      var firstIndex = -1
      for idx in 0..<tokens.count {
        if containsTopLevelVarReference(tokens[idx]) {
          if count == 0 { firstIndex = idx }
          count += 1
        }
      }
      return (count, firstIndex)
    }

    private static func isIdentLikeByte(_ b: UInt8) -> Bool {
      (b >= 0x41 && b <= 0x5A) || (b >= 0x61 && b <= 0x7A)
        || (b >= 0x30 && b <= 0x39) || b == 0x2D || b == 0x5F || b >= 0x80
    }

    private static func expandFourSide(_ tokens: [String]) -> [String]? {
      switch tokens.count {
      case 1: return [tokens[0], tokens[0], tokens[0], tokens[0]]
      case 2: return [tokens[0], tokens[1], tokens[0], tokens[1]]
      case 3: return [tokens[0], tokens[1], tokens[2], tokens[1]]
      case 4: return [tokens[0], tokens[1], tokens[2], tokens[3]]
      default: return nil
      }
    }

    private static func expandTwoSide(_ tokens: [String]) -> [String]? {
      switch tokens.count {
      case 1: return [tokens[0], tokens[0]]
      case 2: return [tokens[0], tokens[1]]
      default: return nil
      }
    }

    private static func isLineStyleKeyword(_ token: String) -> Bool {
      let lower = CSSOM.asciiLowercased(token)
      return stringEquals(lower, "none")
        || stringEquals(lower, "hidden")
        || stringEquals(lower, "dotted")
        || stringEquals(lower, "dashed")
        || stringEquals(lower, "solid")
        || stringEquals(lower, "double")
        || stringEquals(lower, "groove")
        || stringEquals(lower, "ridge")
        || stringEquals(lower, "inset")
        || stringEquals(lower, "outset")
    }

    private static func isLineWidthToken(_ token: String) -> Bool {
      let lower = CSSOM.asciiLowercased(token)
      if stringEquals(lower, "thin") || stringEquals(lower, "medium") || stringEquals(lower, "thick") {
        return true
      }
      if stringStartsWith(lower, "calc(") || stringStartsWith(lower, "min(")
        || stringStartsWith(lower, "max(") || stringStartsWith(lower, "clamp(")
      {
        return true
      }
      if let first = token.utf8.first {
        return (first >= 0x30 && first <= 0x39) || first == 0x2E || first == 0x2B || first == 0x2D
      }
      return false
    }

    private enum CSSNumberKind {
      case zero
      case positive
      case negative
    }

    /// Parses a CSS Syntax Level 3 `<number-token>`:
    /// `[+-]? ([0-9]+ ('.' [0-9]+)? | '.' [0-9]+) ([eE] [+-]? [0-9]+)?`
    private static func parseCSSNumberToken(_ token: String) -> CSSNumberKind? {
      let bytes = Array(token.utf8)
      guard !bytes.isEmpty else { return nil }
      var i = 0
      var isNegative = false
      if bytes[i] == 0x2B {  // '+'
        i += 1
      } else if bytes[i] == 0x2D {  // '-'
        isNegative = true
        i += 1
      }
      guard i < bytes.count else { return nil }

      var sawMantissaDigit = false
      var sawNonZeroMantissaDigit = false

      while i < bytes.count && bytes[i] >= 0x30 && bytes[i] <= 0x39 {
        sawMantissaDigit = true
        if bytes[i] != 0x30 { sawNonZeroMantissaDigit = true }
        i += 1
      }

      if i < bytes.count && bytes[i] == 0x2E {  // '.'
        i += 1
        var sawFractionDigit = false
        while i < bytes.count && bytes[i] >= 0x30 && bytes[i] <= 0x39 {
          sawFractionDigit = true
          sawMantissaDigit = true
          if bytes[i] != 0x30 { sawNonZeroMantissaDigit = true }
          i += 1
        }
        guard sawFractionDigit else { return nil }
      }

      guard sawMantissaDigit else { return nil }

      if i < bytes.count && (bytes[i] == 0x65 || bytes[i] == 0x45) {  // 'e' or 'E'
        i += 1
        if i < bytes.count && (bytes[i] == 0x2B || bytes[i] == 0x2D) {
          i += 1
        }
        var sawExponentDigit = false
        while i < bytes.count && bytes[i] >= 0x30 && bytes[i] <= 0x39 {
          sawExponentDigit = true
          i += 1
        }
        guard sawExponentDigit else { return nil }
      }

      guard i == bytes.count else { return nil }
      if !sawNonZeroMantissaDigit { return .zero }
      return isNegative ? .negative : .positive
    }

    private static func parseLineShorthand(
      _ tokens: [String],
      allowSingleVariable: Bool = false
    ) -> (width: String, style: String, color: String)? {
      guard !tokens.isEmpty && tokens.count <= 3 else { return nil }
      let varInfo = inspectTopLevelVarTokens(tokens)
      if varInfo.count > 0 {
        guard allowSingleVariable && varInfo.count == 1 && tokens.count == 3 else { return nil }
        var width = "medium"
        var style = "none"
        var color = "currentcolor"
        var sawWidth = false
        var sawStyle = false
        var sawColor = false
        for idx in 0..<tokens.count {
          if idx == varInfo.firstIndex { continue }
          let token = tokens[idx]
          if isLineStyleKeyword(token) {
            guard !sawStyle else { return nil }
            style = token
            sawStyle = true
          } else if isLineWidthToken(token) {
            guard !sawWidth else { return nil }
            width = token
            sawWidth = true
          } else {
            guard !sawColor else { return nil }
            color = token
            sawColor = true
          }
        }
        let varToken = tokens[varInfo.firstIndex]
        if !sawWidth {
          width = varToken
        } else if !sawStyle {
          style = varToken
        } else if !sawColor {
          color = varToken
        } else {
          return nil
        }
        return (width, style, color)
      }

      var width = "medium"
      var style = "none"
      var color = "currentcolor"
      var sawWidth = false
      var sawStyle = false
      var sawColor = false
      for token in tokens {
        if !sawStyle && isLineStyleKeyword(token) {
          style = token
          sawStyle = true
        } else if !sawWidth && isLineWidthToken(token) {
          width = token
          sawWidth = true
        } else if !sawColor {
          color = token
          sawColor = true
        } else {
          return nil
        }
      }
      return (width, style, color)
    }

    private static func expandShorthand(
      _ property: String, _ value: String, preserveVariables: Bool = false
    ) -> [(String, String)]? {
      guard let longhands = shorthandLonghands(property) else { return nil }
      let trimmed = CSSOM.trimASCIIWhitespace(value)
      guard !stringIsEmpty(trimmed) else { return nil }

      if isCSSWideKeyword(trimmed) {
        let kw = CSSOM.asciiLowercased(trimmed)
        return longhands.map { ($0, kw) }
      }
      if !preserveVariables && containsVarReference(trimmed) {
        // Pending-substitution value: prevent stale prior longhands from surfacing.
        return longhands.map { ($0, "") }
      }

      let tokens = splitCSSValueTokens(trimmed)
      if stringEquals(property, "margin") || stringEquals(property, "padding")
        || stringEquals(property, "border-width") || stringEquals(property, "border-style")
        || stringEquals(property, "border-color") || stringEquals(property, "inset")
      {
        let varInfo = inspectTopLevelVarTokens(tokens)
        if varInfo.count > 0 && !(preserveVariables && varInfo.count == 1 && tokens.count == 4) {
          return nil
        }
        guard let expanded = expandFourSide(tokens) else { return nil }
        return Array(zip(longhands, expanded))
      }

      if stringEquals(property, "margin-block") || stringEquals(property, "margin-inline")
        || stringEquals(property, "padding-block") || stringEquals(property, "padding-inline")
        || stringEquals(property, "gap") || stringEquals(property, "overflow")
      {
        let varInfo = inspectTopLevelVarTokens(tokens)
        if varInfo.count > 0 && !(preserveVariables && varInfo.count == 1 && tokens.count == 2) {
          return nil
        }
        guard let expanded = expandTwoSide(tokens) else { return nil }
        return Array(zip(longhands, expanded))
      }

      if stringEquals(property, "border-radius") {
        var slashIndex: Int? = nil
        for i in 0..<tokens.count {
          if stringEquals(tokens[i], "/") {
            if slashIndex != nil { return nil }
            slashIndex = i
          }
        }
        if let slash = slashIndex {
          let horizTokens = Array(tokens[0..<slash])
          let vertTokens = Array(tokens[(slash + 1)..<tokens.count])
          let horizVar = inspectTopLevelVarTokens(horizTokens)
          if horizVar.count > 0
            && !(preserveVariables && horizVar.count == 1 && horizTokens.count == 4)
          {
            return nil
          }
          let vertVar = inspectTopLevelVarTokens(vertTokens)
          if vertVar.count > 0
            && !(preserveVariables && vertVar.count == 1 && vertTokens.count == 4)
          {
            return nil
          }
          guard let h = expandFourSide(horizTokens), let v = expandFourSide(vertTokens) else {
            return nil
          }
          var out: [(String, String)] = []
          out.reserveCapacity(4)
          for i in 0..<4 {
            let corner = stringEquals(h[i], v[i]) ? h[i] : "\(h[i]) \(v[i])"
            out.append((longhands[i], corner))
          }
          return out
        } else {
          // Without an explicit `/`, any top-level `var()` can expand to
          // multiple lengths or introduce a `/` separating vertical radii.
          if inspectTopLevelVarTokens(tokens).count > 0 { return nil }
          guard let expanded = expandFourSide(tokens) else { return nil }
          return Array(zip(longhands, expanded))
        }
      }

      if stringEquals(property, "border") {
        guard let parsed = parseLineShorthand(tokens, allowSingleVariable: preserveVariables) else {
          return nil
        }
        return [
          ("border-top-width", parsed.width),
          ("border-top-style", parsed.style),
          ("border-top-color", parsed.color),
          ("border-right-width", parsed.width),
          ("border-right-style", parsed.style),
          ("border-right-color", parsed.color),
          ("border-bottom-width", parsed.width),
          ("border-bottom-style", parsed.style),
          ("border-bottom-color", parsed.color),
          ("border-left-width", parsed.width),
          ("border-left-style", parsed.style),
          ("border-left-color", parsed.color),
          ("border-image-source", "none"),
          ("border-image-slice", "100%"),
          ("border-image-width", "1"),
          ("border-image-outset", "0"),
          ("border-image-repeat", "stretch"),
        ]
      }

      if stringEquals(property, "border-top") || stringEquals(property, "border-right")
        || stringEquals(property, "border-bottom") || stringEquals(property, "border-left")
        || stringEquals(property, "outline")
      {
        guard let parsed = parseLineShorthand(tokens, allowSingleVariable: preserveVariables) else {
          return nil
        }
        return [(longhands[0], parsed.width), (longhands[1], parsed.style), (longhands[2], parsed.color)]
      }

      if stringEquals(property, "flex") {
        let varInfo = inspectTopLevelVarTokens(tokens)
        if varInfo.count > 0 {
          guard preserveVariables && varInfo.count == 1 && tokens.count == 3 else { return nil }
          switch varInfo.firstIndex {
          case 0:
            let n1 = parseCSSNumberToken(tokens[1])
            let n2 = parseCSSNumberToken(tokens[2])
            switch (n1, n2) {
            case (.some(.zero), .some(.positive)), (.some(.positive), .some(.positive)):
              return [("flex-grow", tokens[1]), ("flex-shrink", tokens[2]), ("flex-basis", tokens[0])]
            default:
              return nil
            }
          case 1:
            let n0 = parseCSSNumberToken(tokens[0])
            let n2 = parseCSSNumberToken(tokens[2])
            switch (n0, n2) {
            case (.some(.negative), _), (_, .some(.negative)):
              return nil
            case (.some(_), .none), (.some(.positive), .some(.zero)):
              return [("flex-grow", tokens[0]), ("flex-shrink", tokens[1]), ("flex-basis", tokens[2])]
            case (.none, .some(_)):
              return [("flex-grow", tokens[1]), ("flex-shrink", tokens[2]), ("flex-basis", tokens[0])]
            default:
              return nil
            }
          case 2:
            let n0 = parseCSSNumberToken(tokens[0])
            let n1 = parseCSSNumberToken(tokens[1])
            switch (n0, n1) {
            case (.some(.positive), .some(.zero)), (.some(.positive), .some(.positive)):
              return [("flex-grow", tokens[0]), ("flex-shrink", tokens[1]), ("flex-basis", tokens[2])]
            default:
              return nil
            }
          default:
            return nil
          }
        }
        if tokens.count == 1 {
          let lower = CSSOM.asciiLowercased(tokens[0])
          if stringEquals(lower, "none") {
            return [("flex-grow", "0"), ("flex-shrink", "0"), ("flex-basis", "auto")]
          }
          if stringEquals(lower, "auto") {
            return [("flex-grow", "1"), ("flex-shrink", "1"), ("flex-basis", "auto")]
          }
          if let kind = parseCSSNumberToken(tokens[0]) {
            switch kind {
            case .zero, .positive:
              return [("flex-grow", tokens[0]), ("flex-shrink", "1"), ("flex-basis", "0%")]
            case .negative:
              return nil
            }
          }
          return [("flex-grow", "1"), ("flex-shrink", "1"), ("flex-basis", tokens[0])]
        }
        if tokens.count == 2 {
          switch (parseCSSNumberToken(tokens[0]), parseCSSNumberToken(tokens[1])) {
          case (.some(.negative), _), (_, .some(.negative)):
            return nil
          case (.some(_), .some(_)):
            return [("flex-grow", tokens[0]), ("flex-shrink", tokens[1]), ("flex-basis", "0%")]
          case (.some(_), .none):
            return [("flex-grow", tokens[0]), ("flex-shrink", "1"), ("flex-basis", tokens[1])]
          case (.none, .some(_)):
            return [("flex-grow", tokens[1]), ("flex-shrink", "1"), ("flex-basis", tokens[0])]
          case (.none, .none):
            return nil
          }
        }
        if tokens.count == 3 {
          let n0 = parseCSSNumberToken(tokens[0])
          let n1 = parseCSSNumberToken(tokens[1])
          let n2 = parseCSSNumberToken(tokens[2])
          switch (n0, n1, n2) {
          case (.some(.negative), _, _), (_, .some(.negative), _), (_, _, .some(.negative)):
            return nil
          case (.some(_), .some(_), .some(.positive)):
            // A non-zero unitless number is not a valid `<'flex-basis'>`.
            return nil
          case (.some(_), .some(_), _):
            return [("flex-grow", tokens[0]), ("flex-shrink", tokens[1]), ("flex-basis", tokens[2])]
          case (.none, .some(_), .some(_)):
            return [("flex-grow", tokens[1]), ("flex-shrink", tokens[2]), ("flex-basis", tokens[0])]
          default:
            return nil
          }
        }
        return nil
      }

      return nil
    }

    private static func serializeFourSide(_ v: [String]) -> String {
      let top = v[0]
      let right = v[1]
      let bottom = v[2]
      let left = v[3]
      if stringEquals(top, right) && stringEquals(right, bottom) && stringEquals(bottom, left) {
        return top
      }
      if stringEquals(top, bottom) && stringEquals(right, left) {
        return "\(top) \(right)"
      }
      if stringEquals(right, left) {
        return "\(top) \(right) \(bottom)"
      }
      return "\(top) \(right) \(bottom) \(left)"
    }

    private static func serializeShorthand(_ name: String, longhandValues v: [String]) -> String? {
      if v.isEmpty { return nil }
      var anyCSSWide = false
      var allIdentical = true
      for i in 0..<v.count {
        if isCSSWideKeyword(v[i]) { anyCSSWide = true }
        if i > 0 && !stringEquals(v[i], v[0]) { allIdentical = false }
      }
      if anyCSSWide {
        return allIdentical ? CSSOM.asciiLowercased(v[0]) : nil
      }

      if (stringEquals(name, "margin") || stringEquals(name, "padding")
        || stringEquals(name, "border-width") || stringEquals(name, "border-style")
        || stringEquals(name, "border-color") || stringEquals(name, "inset"))
        && v.count == 4
      {
        return serializeFourSide(v)
      }

      if stringEquals(name, "border-radius") && v.count == 4 {
        var horiz: [String] = []
        var vert: [String] = []
        horiz.reserveCapacity(4)
        vert.reserveCapacity(4)
        var allCircular = true
        for corner in v {
          let parts = splitCSSValueTokens(corner)
          if parts.count == 1 && !stringEquals(parts[0], "/") {
            horiz.append(parts[0])
            vert.append(parts[0])
          } else if parts.count == 2 && !stringEquals(parts[0], "/") && !stringEquals(parts[1], "/")
          {
            horiz.append(parts[0])
            vert.append(parts[1])
            if !stringEquals(parts[0], parts[1]) { allCircular = false }
          } else {
            return nil
          }
        }
        let hStr = serializeFourSide(horiz)
        if allCircular { return hStr }
        return "\(hStr) / \(serializeFourSide(vert))"
      }

      if (stringEquals(name, "margin-block") || stringEquals(name, "margin-inline")
        || stringEquals(name, "padding-block") || stringEquals(name, "padding-inline")
        || stringEquals(name, "gap") || stringEquals(name, "overflow"))
        && v.count == 2
      {
        return stringEquals(v[0], v[1]) ? v[0] : "\(v[0]) \(v[1])"
      }

      if stringEquals(name, "flex") && v.count == 3 {
        return "\(v[0]) \(v[1]) \(v[2])"
      }

      if (stringEquals(name, "border-top") || stringEquals(name, "border-right")
        || stringEquals(name, "border-bottom") || stringEquals(name, "border-left")
        || stringEquals(name, "outline"))
        && v.count == 3
      {
        return "\(v[0]) \(v[1]) \(v[2])"
      }

      if stringEquals(name, "border") && v.count == 17 {
        for side in 1..<4 {
          let base = side * 3
          if !stringEquals(v[0], v[base]) || !stringEquals(v[1], v[base + 1])
            || !stringEquals(v[2], v[base + 2])
          {
            return nil
          }
        }
        guard
          stringEquals(CSSOM.asciiLowercased(v[12]), "none"),
          stringEquals(v[13], "100%"),
          stringEquals(v[14], "1"),
          stringEquals(v[15], "0"),
          stringEquals(CSSOM.asciiLowercased(v[16]), "stretch")
        else {
          return nil
        }
        return "\(v[0]) \(v[1]) \(v[2])"
      }

      return nil
    }

    /// Splits a CSS property value into top-level whitespace-delimited tokens,
    /// preserving comments, quoted strings, backslash escapes (including hex
    /// escapes and their optional terminating whitespace), and balanced
    /// `(...)`/`[...]` groups. Separates top-level `/` into its own token.
    private static func splitCSSValueTokens(_ raw: String) -> [String] {
      let bytes = Array(raw.utf8)
      var tokens: [String] = []
      var current: [UInt8] = []
      var depth = 0
      var quote: UInt8 = 0
      var inComment = false
      var i = 0

      func flush() {
        if !current.isEmpty {
          tokens.append(String(decoding: current, as: UTF8.self))
          current.removeAll(keepingCapacity: true)
        }
      }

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
            if i + 1 < bytes.count && bytes[i + 1] == 0x0D && i + 2 < bytes.count
              && bytes[i + 2] == 0x0A
            {
              current.append(0x5C)
              current.append(0x0D)
              current.append(0x0A)
              i += 3
            } else if i + 1 < bytes.count
              && (bytes[i + 1] == 0x0A || bytes[i + 1] == 0x0D || bytes[i + 1] == 0x0C)
            {
              current.append(0x5C)
              current.append(bytes[i + 1])
              i += 2
            } else {
              let next = CSSOM.advanceCSSEscape(bytes, from: i)
              current.append(contentsOf: bytes[i..<next])
              i = next
            }
            continue
          }
          current.append(b)
          if b == quote { quote = 0 }
          i += 1
          continue
        }
        if b == 0x2F && i + 1 < bytes.count && bytes[i + 1] == 0x2A {
          inComment = true
          if depth == 0 { flush() }
          i += 2
          continue
        }
        if b == 0x5C {
          let next = CSSOM.advanceCSSEscape(bytes, from: i)
          current.append(contentsOf: bytes[i..<next])
          i = next
          continue
        }
        if b == 0x22 || b == 0x27 {
          quote = b
          current.append(b)
          i += 1
          continue
        }
        if b == 0x28 || b == 0x5B {
          depth += 1
          current.append(b)
          i += 1
          continue
        }
        if (b == 0x29 || b == 0x5D) && depth > 0 {
          depth -= 1
          current.append(b)
          i += 1
          continue
        }
        if depth == 0 && CSSOM.isASCIIWhitespace(b) {
          flush()
          i += 1
          continue
        }
        if depth == 0 && b == 0x2F {
          flush()
          tokens.append("/")
          i += 1
          continue
        }
        current.append(b)
        i += 1
      }
      flush()
      return tokens
    }
  }
}
