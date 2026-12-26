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
  var inlineDecl: CSSOM.CSSStyleDeclaration? = nil
  var styleRules: [CSSOM.CSSRule] = []

  for rule in cssItems {
    if let styleRule = rule as? CSSOM.CSSStyleRule, stringIsEmpty(styleRule.selectorText) {
      inlineDecl = styleRule.style
    } else {
      styleRules.append(rule)
    }
  }

  func buildInlineStyle(_ decl: CSSOM.CSSStyleDeclaration?) -> String {
    guard let decl, decl.length > 0 else { return "" }
    var newStylePart = ""
    decl.forEach { property, value, priority in
      let important = stringEquals(priority, "important") ? " !important" : ""
      let line = "\(property): \(value)\(important);"
      newStylePart = stringIsEmpty(newStylePart) ? line : "\(newStylePart) \(line)"
    }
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

  // 1. On CLIENT, all static component CSS ships in the prebuilt stylesheet
  //    bundle (`all.css`) and global rule blocks are never drained—return only
  //    inline declarations immediately.
  #if CLIENT
    return (buildInlineStyle(inlineDecl), false)
  #else
    if styleRules.count == 0 {
      return (buildInlineStyle(inlineDecl), false)
    }

    // 2. Build selector prefix from class name
  let classParts = stringSplit(className, separator: " ")
  var selectorPrefix = ""
  if prefix && !stringIsEmpty(className) {
    // The first class is the component's stable scope. Additional classes are
    // page/layout hooks, not part of its base-style identity; including them
    // would duplicate identical CSS and defeat cacheable owner stylesheets.
    selectorPrefix = classParts.isEmpty ? "" : ".\(classParts[0])"
  }

  // 3b. For classless roots, selector("&") has no prefix to expand against.
  // Treat it as inline style, not an invalid "&" rule. This fixes every
  // root element that uses selector("&") without a .class (e.g. LayoutView
  // footer wrapper) by promoting its declarations to inline and keeping
  // nested descendants as global rules.
  var effectiveInlineDecl: CSSOM.CSSStyleDeclaration? = inlineDecl
  var filteredRules: [CSSOM.CSSRule] = []
  for rule in styleRules {
    if let sr = rule as? CSSOM.CSSStyleRule {
      let trimmed = stringTrim(sr.selectorText)
      if stringIsEmpty(selectorPrefix) && stringContains(trimmed, "&") {
        let replaced = stringTrim(CSSOM.joinSelectors("", trimmed))
        if stringIsEmpty(replaced) {
          if effectiveInlineDecl == nil { effectiveInlineDecl = CSSOM.CSSStyleDeclaration() }
          sr.style.forEach { prop, val, pri in
            effectiveInlineDecl?.appendProperty(prop, val, pri)
          }
          for nested in sr.nestedRules {
            if let nestedSR = nested as? CSSOM.CSSStyleRule {
              let nTrimmed = stringTrim(nestedSR.selectorText)
              let nReplaced = stringContains(nTrimmed, "&")
                ? stringTrim(CSSOM.joinSelectors("", nTrimmed))
                : nTrimmed
              if stringIsEmpty(nReplaced) {
                nestedSR.style.forEach { prop, val, pri in
                  effectiveInlineDecl?.appendProperty(prop, val, pri)
                }
                for deep in nestedSR.nestedRules { filteredRules.append(deep) }
              } else {
                filteredRules.append(CSSOM.CSSStyleRule(nReplaced, style: nestedSR.style, nestedRules: nestedSR.nestedRules))
              }
            } else {
              filteredRules.append(nested)
            }
          }
          continue
        } else {
          filteredRules.append(CSSOM.CSSStyleRule(replaced, style: sr.style, nestedRules: sr.nestedRules))
          continue
        }
      }
    }
    filteredRules.append(rule)
  }
  inlineDecl = effectiveInlineDecl
  styleRules = filteredRules

  // Build inline style string AFTER Step 3b so classless selector("&")
  // promotions are included (guarantees specificity 1000 & 100% layout accuracy).
  let inlineStyle = buildInlineStyle(inlineDecl)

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
  // at any nesting depth (e.g. inside @media rules).
  func applyPrefix(_ rule: CSSOM.CSSRule, currentPrefix: String) -> CSSOM.CSSRule {
    if stringIsEmpty(currentPrefix) { return rule }
    if let styleRule = rule as? CSSOM.CSSStyleRule {
      let sel: String
      if stringIsEmpty(styleRule.selectorText) {
        sel = currentPrefix
      } else {
        sel = CSSOM.joinSelectors(currentPrefix, styleRule.selectorText)
      }
      let inner = styleRule.nestedRules.map { applyPrefix($0, currentPrefix: sel) }
      return CSSOM.CSSStyleRule(sel, style: styleRule.style, nestedRules: inner, isPrefixed: true)
    }
    if let mediaRule = rule as? CSSOM.CSSMediaRule {
      let inner = mediaRule.cssRules.items.map { applyPrefix($0, currentPrefix: currentPrefix) }
      return CSSOM.CSSMediaRule(mediaRule.conditionText, rules: inner)
    }
    // Before the grouping rule it is: kept as one, it would lose its
    // condition.
    if let containerRule = rule as? CSSOM.CSSContainerRule {
      let inner = containerRule.cssRules.items.map { applyPrefix($0, currentPrefix: currentPrefix) }
      return CSSOM.CSSContainerRule(containerRule.conditionText, rules: inner)
    }
    if let groupRule = rule as? CSSOM.CSSGroupingRule {
      let inner = groupRule.cssRules.items.map { applyPrefix($0, currentPrefix: currentPrefix) }
      let newGroup = CSSOM.CSSGroupingRule()
      for r in inner { newGroup.cssRules.append(r) }
      return newGroup
    }
    return rule
  }

  var styleContent = ""
  for rule in styleRules {
    let text = applyPrefix(rule, currentPrefix: selectorPrefix).cssText
    if !stringIsEmpty(text) {
      styleContent = "\(styleContent)\(text)\n\n"
    }
  }

  // 5. Append to global styles
  if !stringIsEmpty(styleContent) {
    HTMLGlobalStyle.shared.append(styleContent, styleSheet: styleSheet)
  }

  return (inlineStyle, !stringIsEmpty(styleContent))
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
          className: attributes.first(where: { $0.0 == "class" })?.1 ?? "",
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
      className: attributes.first(where: { stringEquals($0.0, "class") })?.1 ?? "",
      existingStyle: attributes.first(where: { stringEquals($0.0, "style") })?.1,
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
    value ? addingAttribute(key, key) : removingAttribute(key)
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

  public func setAttribute(_ name: String, _ value: String) -> Self {
    addingAttribute(name, value)
  }

  public func setAttribute(_ name: String, _ value: Bool) -> Self {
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
