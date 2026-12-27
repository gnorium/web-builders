import CSSBuilder
import CSSOMBuilder
import DOMBuilder
import EmbeddedSwiftUtilities
import WebTypes

/// Base protocol for all HTML elements - provides common attributes and methods
public protocol HTMLElementBuildable {
  var attributes: [(String, String)] { get }
  func addingAttribute(_ key: String, _ value: String) -> Self
  func removingAttribute(_ key: String) -> Self
}

private func isHTMLASCIIWhitespace(_ byte: UInt8) -> Bool {
  byte == 0x09 || byte == 0x0A || byte == 0x0C || byte == 0x0D || byte == 0x20
}

private func htmlASCIILowercased(_ value: String) -> String {
  var hasUpper = false
  for byte in value.utf8 where byte >= 0x41 && byte <= 0x5A {
    hasUpper = true
    break
  }
  if !hasUpper { return value }
  var bytes: [UInt8] = []
  bytes.reserveCapacity(value.utf8.count)
  for byte in value.utf8 {
    bytes.append((byte >= 0x41 && byte <= 0x5A) ? (byte + 0x20) : byte)
  }
  return String(decoding: bytes, as: UTF8.self)
}

private func htmlAttributeValue(_ name: String, in attributes: [(String, String)]) -> String? {
  let target = htmlASCIILowercased(name)
  var index = attributes.count - 1
  while index >= 0 {
    if stringEquals(htmlASCIILowercased(attributes[index].0), target) {
      return attributes[index].1
    }
    index -= 1
  }
  return nil
}

private func firstHTMLClassToken(_ className: String) -> String? {
  let bytes = Array(className.utf8)
  var start = 0
  while start < bytes.count && isHTMLASCIIWhitespace(bytes[start]) {
    start += 1
  }
  guard start < bytes.count else { return nil }
  var end = start
  while end < bytes.count && !isHTMLASCIIWhitespace(bytes[end]) {
    end += 1
  }
  return String(decoding: bytes[start..<end], as: UTF8.self)
}

private func escapeCSSClassIdentifier(_ str: String) -> String {
  let bytes = Array(str.utf8)
  guard !bytes.isEmpty else { return "" }
  @inline(__always)
  func hexDigit(_ nibble: UInt8) -> UInt8 {
    nibble < 10 ? (0x30 + nibble) : (0x61 + nibble - 10)
  }
  @inline(__always)
  func appendCodePointEscape(_ byte: UInt8, to buffer: inout [UInt8]) {
    buffer.append(0x5C)  // '\'
    let hi = byte >> 4
    let lo = byte & 0x0F
    if hi > 0 { buffer.append(hexDigit(hi)) }
    buffer.append(hexDigit(lo))
    buffer.append(0x20)
  }
  @inline(__always)
  func isIdentStart(_ byte: UInt8) -> Bool {
    (byte >= 0x41 && byte <= 0x5A) || (byte >= 0x61 && byte <= 0x7A) || byte == 0x5F || byte >= 0x80
  }
  @inline(__always)
  func isIdentByte(_ byte: UInt8) -> Bool {
    isIdentStart(byte) || (byte >= 0x30 && byte <= 0x39) || byte == 0x2D
  }

  var buffer: [UInt8] = []
  buffer.reserveCapacity(bytes.count)
  for i in 0..<bytes.count {
    let byte = bytes[i]
    if byte == 0x00 {
      buffer.append(contentsOf: [0x5C, 0x66, 0x66, 0x66, 0x64, 0x20])
    } else if (byte >= 0x01 && byte <= 0x1F) || byte == 0x7F {
      appendCodePointEscape(byte, to: &buffer)
    } else if i == 0 && byte >= 0x30 && byte <= 0x39 {
      appendCodePointEscape(byte, to: &buffer)
    } else if i == 1 && bytes[0] == 0x2D && byte >= 0x30 && byte <= 0x39 {
      appendCodePointEscape(byte, to: &buffer)
    } else if i == 0 && byte == 0x2D && bytes.count == 1 {
      buffer.append(0x5C)
      buffer.append(0x2D)
    } else if byte == 0x3C {
      appendCodePointEscape(byte, to: &buffer)
    } else if isIdentByte(byte) {
      buffer.append(byte)
    } else {
      buffer.append(0x5C)
      buffer.append(byte)
    }
  }
  return String(decoding: buffer, as: UTF8.self)
}

private func copyDeclarations(
  from source: CSSOM.CSSStyleDeclaration,
  into target: CSSOM.CSSStyleDeclaration
) {
  source.forEach { prop, val, pri in
    target.appendProperty(prop, val, pri)
  }
}

private func cloneDeclaration(_ source: CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleDeclaration {
  let copy = CSSOM.CSSStyleDeclaration()
  copyDeclarations(from: source, into: copy)
  return copy
}

private func extractClasslessSelfRules(
  _ rule: CSSOM.CSSRule,
  into inline: CSSOM.CSSStyleDeclaration,
  globals: inout [CSSOM.CSSRule]
) {
  guard let sr = rule as? CSSOM.CSSStyleRule else {
    globals.append(rule)
    return
  }
  let trimmed = stringTrim(sr.selectorText)
  if stringContains(trimmed, "&") {
    let replaced = stringTrim(CSSOM.joinSelectors("", trimmed))
    if stringIsEmpty(replaced) {
      copyDeclarations(from: sr.style, into: inline)
      for nested in sr.nestedRules {
        extractClasslessSelfRules(nested, into: inline, globals: &globals)
      }
      return
    }
    globals.append(
      CSSOM.CSSStyleRule(replaced, style: cloneDeclaration(sr.style), nestedRules: sr.nestedRules)
    )
    return
  }
  globals.append(rule)
}

/// Central helper for processing style blocks with prefix support.
/// Accepts [CSSOM.CSSRule] from @CSSBuilder rule-list context. An empty-selectorText
/// CSSStyleRule is the sentinel for inline declarations (set by CSSBuilder.buildFinalResult).
public func processStyleBlock(
  cssItems: [CSSOM.CSSRule],
  prefix: Bool,
  className: String,
  existingStyle: String?,
  styleSheet: String? = nil
) -> (inlineStyle: String, didAppendGlobalStyles: Bool) {
  // Always accumulate into a fresh declaration object so reusing a style block
  // never mutates the caller's CSSStyleDeclaration.
  let effectiveInlineDecl = CSSOM.CSSStyleDeclaration()
  var styleRules: [CSSOM.CSSRule] = []

  for rule in cssItems {
    if let styleRule = rule as? CSSOM.CSSStyleRule, stringIsEmpty(styleRule.selectorText) {
      copyDeclarations(from: styleRule.style, into: effectiveInlineDecl)
      for nested in styleRule.nestedRules {
        styleRules.append(nested)
      }
    } else {
      styleRules.append(rule)
    }
  }

  func buildInlineStyle(_ decl: CSSOM.CSSStyleDeclaration) -> String {
    guard decl.length > 0 else { return "" }
    var parts: [String] = []
    parts.reserveCapacity(decl.length)
    decl.forEach { property, value, priority in
      let important = stringEquals(priority, "important") ? " !important" : ""
      parts.append("\(property): \(value)\(important);")
    }
    let newStylePart = stringJoin(parts, separator: " ")
    let joined: String
    if let existing = existingStyle {
      let trimmedExisting = stringTrim(existing)
      if !stringIsEmpty(trimmedExisting) {
        let separator = stringEndsWith(trimmedExisting, ";") ? " " : "; "
        joined = "\(trimmedExisting)\(separator)\(newStylePart)"
      } else {
        joined = newStylePart
      }
    } else {
      joined = newStylePart
    }
    return stringTrim(joined)
  }

  // 1. Build selector prefix from the first HTML ASCII-whitespace-separated class token.
  var selectorPrefix = ""
  if prefix, let firstClass = firstHTMLClassToken(className) {
    // The first class is the component's stable scope. Additional classes are
    // page/layout hooks, not part of its base-style identity; including them
    // would duplicate identical CSS and defeat cacheable owner stylesheets.
    selectorPrefix = ".\(escapeCSSClassIdentifier(firstClass))"
  }

  // 2. For classless roots, selector("&") has no prefix to expand against.
  // Resolve self-rules into inline declarations recursively BEFORE discarding
  // stylesheet-only rules on CLIENT so classless `&` rules behave identically
  // across server and client without mutating caller rule objects.
  if stringIsEmpty(selectorPrefix) && !styleRules.isEmpty {
    var filteredRules: [CSSOM.CSSRule] = []
    filteredRules.reserveCapacity(styleRules.count)
    for rule in styleRules {
      extractClasslessSelfRules(rule, into: effectiveInlineDecl, globals: &filteredRules)
    }
    styleRules = filteredRules
  }

  // Build inline style string AFTER classless selector("&") promotion.
  let inlineStyle = buildInlineStyle(effectiveInlineDecl)

  // 3. On CLIENT, static component CSS ships in the prebuilt stylesheet bundle
  //    (`all.css`) and global rule blocks are never drained—return only the
  //    resolved inline declarations.
  #if CLIENT
    return (inlineStyle, false)
  #else
    if styleRules.isEmpty {
      return (inlineStyle, false)
    }

  #if SERVER
    // A response that only links its stylesheets needs to know whether this
    // owner has rules here, not their text (`withRequestCollector`).
    let collector = HTMLGlobalStyle.shared
    if collector.collectsOwnersOnly, let styleSheet {
      let hasRules = styleRules.contains(where: cssRuleHasContent)
      if hasRules { collector.registerOwner(styleSheet) }
      return (inlineStyle, hasRules)
    }
  #endif

  // 4. Render rules, substituting empty-selector CSSStyleRule sentinels with selectorPrefix
  // at any nesting depth (e.g. inside @media rules) without mutating caller declarations.
  // Delegating to CSSOM.CSSRule.applyingPrefix preserves interleaved declaration and
  // nested-rule positions without duplicating declarations.
  func applyPrefix(_ rule: CSSOM.CSSRule, currentPrefix: String) -> CSSOM.CSSRule {
    if stringIsEmpty(currentPrefix) { return rule }
    return rule.applyingPrefix(currentPrefix)
  }

  var styleBuffer = StringBuffer()
  var hasStyleContent = false
  for rule in styleRules {
    let text = applyPrefix(rule, currentPrefix: selectorPrefix).cssText
    if !stringIsEmpty(text) {
      styleBuffer.append(text)
      styleBuffer.append("\n\n")
      hasStyleContent = true
    }
  }
  let styleContent = hasStyleContent ? styleBuffer.build() : ""

  // 5. Append to global styles
  if hasStyleContent {
    HTMLGlobalStyle.shared.append(styleContent, styleSheet: styleSheet)
  }

  return (inlineStyle, hasStyleContent)
  #endif
}

/// Whether `rule` renders to any CSS text: what `processStyleBlock` would
/// append, decided without rendering it (a selector prefix never changes it).
func cssRuleHasContent(_ rule: CSSOM.CSSRule) -> Bool {
  if let styleRule = rule as? CSSOM.CSSStyleRule {
    return styleRule.style.length > 0 || styleRule.nestedRules.contains(where: cssRuleHasContent)
  }
  if let media = rule as? CSSOM.CSSMediaRule {
    return media.cssRules.items.contains(where: cssRuleHasContent)
  }
  if let container = rule as? CSSOM.CSSContainerRule {
    return container.cssRules.items.contains(where: cssRuleHasContent)
  }
  return !stringIsEmpty(rule.cssText)
}

/// Derives the cacheable StyleSheet owner from the Swift file that declared the
/// rules. For example, `DropdownView.swift` becomes `dropdown-view`.
///
/// CSS assets belong to the component/page declaration file, not to the
/// individual element that happened to collect a rule at render time.
private func inferredStyleSheetOwner(from sourceFileID: String) -> String {
  let pathParts = stringSplit(sourceFileID, separator: "/")
  let sourceName = pathParts.isEmpty ? sourceFileID : pathParts[pathParts.count - 1]
  let baseName = stringRemoveSuffix(sourceName, ".swift")
  let bytes = Array(baseName.utf8)
  guard !bytes.isEmpty else { return "style" }

  func isUppercase(_ byte: UInt8) -> Bool { byte >= 65 && byte <= 90 }
  func isLowercase(_ byte: UInt8) -> Bool { byte >= 97 && byte <= 122 }
  func isDigit(_ byte: UInt8) -> Bool { byte >= 48 && byte <= 57 }

  var result: [UInt8] = []
  result.reserveCapacity(bytes.count + 8)
  for index in 0..<bytes.count {
    let byte = bytes[index]
    let previous = index > 0 ? bytes[index - 1] : 0
    let next = index + 1 < bytes.count ? bytes[index + 1] : 0
    if isUppercase(byte), index > 0,
      isLowercase(previous) || isDigit(previous) || (isUppercase(previous) && isLowercase(next)) {
      result.append(45) // '-'
    }
    result.append(isUppercase(byte) ? byte + 32 : byte)
  }

  return String(decoding: result, as: UTF8.self)
}

/// Default implementations for universal HTML attributes (ARIA, Data, Events, Role)
/// Colliding modifiers (style, class, id) are intentionally omitted here and
/// provided by concrete extensions to resolve modular ambiguity.
extension HTMLElementBuildable {
  // MARK: - Core Style & Identity
  public func `class`(_ value: String) -> Self {
    addingAttribute("class", value)
  }

  public func id(_ value: String) -> Self {
    addingAttribute("id", value)
  }

  /// Rules for a classed element whose styles are entirely in the emitted
  /// sheet. Requests need the owner for fragments, and the client already
  /// has the bundle. Only the stylesheet emitter needs to build the rules.
  /// Keep inline declarations (including per-instance sizes) in `style`.
  public func styleSheet(
    sourceFileID: String = #fileID,
    @CSSBuilder _ rules: () -> [CSSOM.CSSRule]
  ) -> Self {
    #if SERVER
      let owner = inferredStyleSheetOwner(from: sourceFileID)
      let collector = HTMLGlobalStyle.shared
      if collector.collectsOwnersOnly {
        collector.registerOwner(owner)
      } else {
        let (inline, _) = processStyleBlock(
          cssItems: rules(), prefix: true,
          className: htmlAttributeValue("class", in: attributes) ?? "",
          existingStyle: nil, styleSheet: owner)
        precondition(inline.isEmpty, "Use .style for inline declarations in \(sourceFileID)")
      }
    #endif
    return self
  }

  public func style(
    prefix: Bool = true,
    sourceFileID: String = #fileID,
    @CSSBuilder _ content: () -> [CSSOM.CSSRule]
  ) -> Self {
    let cssItems = content()
    let (inlineStyle, _) = processStyleBlock(
      cssItems: cssItems,
      prefix: prefix,
      className: htmlAttributeValue("class", in: attributes) ?? "",
      existingStyle: htmlAttributeValue("style", in: attributes),
      styleSheet: inferredStyleSheetOwner(from: sourceFileID)
    )
    return stringIsEmpty(inlineStyle) ? self : addingAttribute("style", inlineStyle)
  }

  // MARK: - Core Attributes
  public func title(_ value: String) -> Self {
    addingAttribute("title", value)
  }

  public func lang(_ value: String) -> Self {
    addingAttribute("lang", value)
  }

  public func lang(_ value: HTML.Lang) -> Self {
    addingAttribute("lang", value.rawValue)
  }

  public func dir(_ value: String) -> Self {
    addingAttribute("dir", value)
  }

  // MARK: - ARIA & Role
  public func role(_ value: String) -> Self {
    addingAttribute("role", value)
  }

  public func role(_ value: ARIA.Role) -> Self {
    addingAttribute("role", value.rawValue)
  }

  public func aria(label: String) -> Self {
    addingAttribute("aria-label", label)
  }

  public func aria(hidden: Bool) -> Self {
    addingAttribute("aria-hidden", hidden ? "true" : "false")
  }

  // MARK: - Universal Attributes
  public func data(_ key: String, _ value: String) -> Self {
    addingAttribute("data-\(key)", value)
  }

  public func data(_ key: String, _ value: Bool) -> Self {
    addingAttribute("data-\(key)", value ? "true" : "false")
  }

  public func data(_ key: String, _ value: Int) -> Self {
    addingAttribute("data-\(key)", intToString(value))
  }

  // ARIA attributes
  public func ariaLabel(_ value: String?) -> Self {
    guard let value = value else { return self }
    return addingAttribute("aria-label", value)
  }

  public func ariaHidden(_ value: Bool) -> Self {
    addingAttribute("aria-hidden", value ? "true" : "false")
  }

  public func ariaDisabled(_ value: Bool) -> Self {
    addingAttribute("aria-disabled", value ? "true" : "false")
  }

  public func ariaValueNow(_ value: Int) -> Self {
    addingAttribute("aria-valuenow", intToString(value))
  }

  public func ariaValueMin(_ value: Int) -> Self {
    addingAttribute("aria-valuemin", intToString(value))
  }

  public func ariaValueMax(_ value: Int) -> Self {
    addingAttribute("aria-valuemax", intToString(value))
  }

  public func ariaExpanded(_ value: String) -> Self {
    addingAttribute("aria-expanded", value)
  }

  public func ariaExpanded(_ value: Bool) -> Self {
    addingAttribute("aria-expanded", value ? "true" : "false")
  }

  public func ariaPressed(_ value: Bool) -> Self {
    addingAttribute("aria-pressed", value ? "true" : "false")
  }

  public func ariaPressed(_ value: String) -> Self {
    addingAttribute("aria-pressed", value)
  }

  public func ariaLive(_ value: String) -> Self {
    addingAttribute("aria-live", value)
  }

  public func ariaLive(_ value: ARIA.Live) -> Self {
    addingAttribute("aria-live", value.rawValue)
  }

  public func ariaDescribedby(_ value: String?) -> Self {
    guard let value = value else { return self }
    return addingAttribute("aria-describedby", value)
  }

  public func ariaBusy(_ value: Bool) -> Self {
    addingAttribute("aria-busy", value ? "true" : "false")
  }

  public func ariaModal(_ value: Bool) -> Self {
    addingAttribute("aria-modal", value ? "true" : "false")
  }

  public func ariaSelected(_ value: Bool) -> Self {
    addingAttribute("aria-selected", value ? "true" : "false")
  }

  public func ariaMultiselectable(_ value: Bool) -> Self {
    addingAttribute("aria-multiselectable", value ? "true" : "false")
  }

  public func ariaInvalid(_ value: Bool) -> Self {
    addingAttribute("aria-invalid", value ? "true" : "false")
  }

  public func ariaHaspopup(_ value: ARIA.Haspopup) -> Self {
    addingAttribute("aria-haspopup", value.rawValue)
  }

  public func ariaHaspopup(_ value: String) -> Self {
    addingAttribute("aria-haspopup", value)
  }

  public func ariaAutocomplete(_ value: String) -> Self {
    addingAttribute("aria-autocomplete", value)
  }

  public func ariaControls(_ value: String?) -> Self {
    guard let value = value else { return self }
    return addingAttribute("aria-controls", value)
  }

  public func ariaLabelledby(_ value: String?) -> Self {
    guard let value = value else { return self }
    return addingAttribute("aria-labelledby", value)
  }

  public func ariaCurrent(_ value: ARIA.Current) -> Self {
    addingAttribute("aria-current", value.rawValue)
  }

  public func ariaCurrent(_ value: String) -> Self {
    addingAttribute("aria-current", value)
  }

  public func tabindex(_ value: String) -> Self {
    addingAttribute("tabindex", value)
  }

  public func tabindex(_ value: Int) -> Self {
    addingAttribute("tabindex", intToString(value))
  }

  public func inputmode(_ value: HTML.InputMode) -> Self {
    addingAttribute("inputmode", value.rawValue)
  }

  // Event attributes
  public func onclick(_ value: String) -> Self {
    addingAttribute("onclick", value)
  }

  public func onchange(_ value: String) -> Self {
    addingAttribute("onchange", value)
  }

  public func onsubmit(_ value: String) -> Self {
    addingAttribute("onsubmit", value)
  }

  public func oninput(_ value: String) -> Self {
    addingAttribute("oninput", value)
  }

  public func onfocus(_ value: String) -> Self {
    addingAttribute("onfocus", value)
  }

  public func onblur(_ value: String) -> Self {
    addingAttribute("onblur", value)
  }

  public func onkeydown(_ value: String) -> Self {
    addingAttribute("onkeydown", value)
  }

  public func onkeyup(_ value: String) -> Self {
    addingAttribute("onkeyup", value)
  }

  public func onmouseenter(_ value: String) -> Self {
    addingAttribute("onmouseenter", value)
  }

  public func onmouseleave(_ value: String) -> Self {
    addingAttribute("onmouseleave", value)
  }

  // Boolean attributes
  public func addingBooleanAttribute(_ key: String, _ value: Bool) -> Self {
    if stringEquals(htmlASCIILowercased(key), "translate") {
      return addingAttribute("translate", value ? "yes" : "no")
    }
    return value ? addingAttribute(key, key) : removingAttribute(key)
  }

  public func hidden(_ value: Bool = true) -> Self {
    addingBooleanAttribute("hidden", value)
  }

  public func draggable(_ value: Bool = true) -> Self {
    addingAttribute("draggable", value ? "true" : "false")
  }

  /// Whether the browser may check the element's text for spelling: off for
  /// source, where every tag would be flagged.
  public func spellcheck(_ value: Bool) -> Self {
    addingAttribute("spellcheck", value ? "true" : "false")
  }

  public func translate(_ value: HTML.Translate) -> Self {
    addingAttribute("translate", value.rawValue)
  }

  public func translate(_ value: Bool) -> Self {
    addingAttribute("translate", value ? "yes" : "no")
  }

  public func setAttribute(_ name: String, _ value: String) -> Self {
    addingAttribute(name, value)
  }

  public func setAttribute(_ name: String, _ value: Bool) -> Self {
    if stringEquals(htmlASCIILowercased(name), "translate") {
      return addingAttribute("translate", value ? "yes" : "no")
    }
    if HTMLAttributeName.isHTMLBooleanAttribute(name) {
      return addingBooleanAttribute(name, value)
    }
    return addingAttribute(name, value ? "true" : "false")
  }

  public func setAttribute(_ name: String, _ value: Int) -> Self {
    addingAttribute(name, intToString(value))
  }

  public func setAttribute(_ name: String, _ value: Double) -> Self {
    addingAttribute(name, doubleToString(value))
  }
}
