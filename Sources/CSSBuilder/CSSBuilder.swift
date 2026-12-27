import CSSOMBuilder
import EmbeddedSwiftUtilities
import WebTypes

/// User-facing CSS result builder. Mirrors @HTMLBuilder.
/// Collects [Node] and resolves to either CSSOM.CSSStyleDeclaration (declaration
/// context) or [CSSOM.CSSRule] (rule-list context) via buildFinalResult overloads.
@resultBuilder
public struct CSSBuilder {
  /// Accumulator type. Enum is required because Embedded Swift (WASI) forbids
  /// existential types (any Protocol) and dynamic casting (as?).
  public enum Node {
    case property(CSS.Property)
    case rule(CSSOM.CSSRule)
  }

  public static func buildBlock(_ components: [Node]...) -> [Node] {
    var total = 0
    for component in components { total += component.count }
    var result: [Node] = []
    result.reserveCapacity(total)
    for component in components { result.append(contentsOf: component) }
    return result
  }

  public static func buildExpression(_ prop: CSS.Property) -> [Node] { [.property(prop)] }

  public static func buildExpression(_ rule: CSSOM.CSSRule) -> [Node] {
    if let styleRule = rule as? CSSOM.CSSStyleRule, stringIsEmpty(styleRule.selectorText) {
      return nodes(from: styleRule.orderedItems)
    }
    return [.rule(rule.deepCopy())]
  }

  public static func buildExpression(_ rules: [CSSOM.CSSRule]) -> [Node] {
    var nodes: [Node] = []
    for rule in rules {
      if let styleRule = rule as? CSSOM.CSSStyleRule, stringIsEmpty(styleRule.selectorText) {
        nodes.append(contentsOf: Self.nodes(from: styleRule.orderedItems))
      } else {
        nodes.append(.rule(rule.deepCopy()))
      }
    }
    return nodes
  }

  public static func buildExpression(_ decl: CSSOM.CSSStyleDeclaration) -> [Node] {
    nodes(from: decl.items)
  }

  private static func nodes(from items: [CSSOM.StyleItem]) -> [Node] {
    var nodes: [Node] = []
    nodes.reserveCapacity(items.count)
    for item in items {
      switch item {
      case .declaration(let prop, let val, let isImportant):
        nodes.append(.property(CSS.Property(prop, val, isImportant: isImportant)))
      case .nestedRule(let rule):
        nodes.append(.rule(rule.deepCopy()))
      }
    }
    return nodes
  }

  public static func buildOptional(_ c: [Node]?) -> [Node] { c ?? [] }
  public static func buildEither(first c: [Node]) -> [Node] { c }
  public static func buildEither(second c: [Node]) -> [Node] { c }
  public static func buildArray(_ c: [[Node]]) -> [Node] {
    var total = 0
    for group in c { total += group.count }
    var result: [Node] = []
    result.reserveCapacity(total)
    for group in c { result.append(contentsOf: group) }
    return result
  }
  public static func buildLimitedAvailability(_ c: [Node]) -> [Node] { c }

  /// Declaration context—e.g. inside selector(), inline style() attribute.
  /// Preserves exact source order across interleaved declarations and nested rules.
  public static func buildFinalResult(_ nodes: [Node]) -> CSSOM.CSSStyleDeclaration {
    let decl = CSSOM.CSSStyleDeclaration()
    for node in nodes {
      switch node {
      case .property(let p): decl.append(p)
      case .rule(let r): decl.appendNestedRule(r.deepCopy())
      }
    }
    return decl
  }

  /// Rule-list context—e.g. component CSS helpers, top-level stylesheet.
  /// Each contiguous run of CSS.Property nodes is flushed into an empty-selector
  /// CSSStyleRule sentinel at its exact source position so nested cascade order
  /// is preserved (including inside grouping rules such as `@media`).
  public static func buildFinalResult(_ nodes: [Node]) -> [CSSOM.CSSRule] {
    var result: [CSSOM.CSSRule] = []
    var pendingDecl = CSSOM.CSSStyleDeclaration()

    func flushPendingDecl() {
      if pendingDecl.length > 0 {
        result.append(CSSOM.CSSStyleRule("", style: pendingDecl))
        pendingDecl = CSSOM.CSSStyleDeclaration()
      }
    }

    for node in nodes {
      switch node {
      case .property(let p):
        pendingDecl.append(p)
      case .rule(let r):
        flushPendingDecl()
        result.append(r.deepCopy())
      }
    }
    flushPendingDecl()
    return result
  }

  public static func render(@CSSBuilder _ content: () -> [CSSOM.CSSRule]) -> String {
    let rules = content()
    if rules.isEmpty { return "" }
    var buffer: [UInt8] = []
    buffer.reserveCapacity(rules.count * 64)
    for rule in rules {
      let text = rule.cssText
      if !stringIsEmpty(text) {
        buffer.append(contentsOf: text.utf8)
        buffer.append(0x0A)  // '\n'
      }
    }
    return String(decoding: buffer, as: UTF8.self)
  }
}

public func renderCSS(@CSSBuilder _ content: () -> [CSSOM.CSSRule]) -> String {
  CSSBuilder.render(content)
}
