import EmbeddedSwiftUtilities

@dynamicMemberLookup
public indirect enum JSExpression: Sendable, JSValue, JSContent {
  case identifier(String)
  case number(Double)
  case string(String)
  case templateLiteral(String, [(String, JSExpression)])  // Template literal with interpolations
  case bool(Bool)
  case null
  case undefined
  case array([JSExpression])
  case object([(String, JSExpression)])
  case objectMultiline([(String, JSExpression)])  // Object with newlines and indentation
  case new(String, [JSExpression])  // new ClassName(args)
  case call(String, [JSExpression])  // functionName(args)
  case callExpression(JSExpression, [JSExpression])  // callee(args)
  case member(JSExpression, String)  // obj.property / obj["foo-bar"]
  case methodCall(JSExpression, String, [JSExpression])  // obj.method(args) / obj["foo-bar"](args)
  case methodCallMultiline(JSExpression, [(String, [JSExpression])])  // obj\n.method1()\n.method2()
  case ternary(JSExpression, JSExpression, JSExpression)  // condition ? true : false
  case binary(String, JSExpression, JSExpression)  // a + b, a && b, etc
  case unary(String, JSExpression)  // !a, -a, etc
  case arrowFunction([JSIdentifier], [JSStatement])  // (params) => { body }
  case anonymousFunction([JSIdentifier], [JSStatement])  // function(params) { body }
  case methodShorthand([JSIdentifier], [JSStatement])  // ES6 method shorthand: method(params) { body }
  case arrayAccess(JSExpression, JSExpression)  // arr[index]
  case postIncrement(String)  // counter++
  case postDecrement(String)  // counter--
  case optionalChain(JSExpression, String, [JSExpression])  // obj?.method(args) / obj?.["foo-bar"](args)
  case nullishCoalesce(JSExpression, JSExpression)  // a ?? b
  case assign(JSExpression, JSExpression)  // a = b
  case compoundAssign(String, JSExpression, JSExpression)  // a += b, a -= b, etc
  case awaitExpression(JSExpression)  // await expr

  /// Valid expression-position throw helper lowered to an immediately-invoked arrow function.
  /// Evaluates the operand in the enclosing scope before passing it to the throwing arrow so
  /// `await` operands remain valid inside enclosing `async` functions.
  public static func throwValue(_ expr: JSExpression) -> JSExpression {
    .callExpression(
      .arrowFunction([JSIdentifier("error")], [.`throw`(.identifier("error"))]),
      [expr]
    )
  }

  public func render() -> JSStatement { .expression(self) }

  func renderAssignmentExpression(indent: Int) -> String {
    let clampedIndent = safeJSIndent(indent)
    let rendered = render(indent: clampedIndent)
    return precedence < 3 ? "(\(rendered))" : rendered
  }

  /// Renders an `AssignmentExpression[~In]` suitable for variable/lexical
  /// declaration initializers inside classic `for (...)` headers.
  func renderForInitializerAssignmentExpression(indent: Int) -> String {
    let clampedIndent = safeJSIndent(indent)
    let rendered = render(indent: clampedIndent)
    return (precedence < 3 || containsExposedInOperator) ? "(\(rendered))" : rendered
  }

  /// True iff rendering this expression directly without enclosing parentheses
  /// exposes a top-level `in` binary operator forbidden in ECMAScript's `[~In]`
  /// grammar (classic `for` loop initializers).
  var containsExposedInOperator: Bool {
    switch self {
    case .identifier, .number, .string, .templateLiteral, .bool, .null, .undefined,
      .array, .object, .objectMultiline, .new, .call, .callExpression,
      .member, .methodCall, .methodCallMultiline, .arrayAccess,
      .postIncrement, .postDecrement, .optionalChain,
      .arrowFunction, .anonymousFunction, .methodShorthand,
      .unary, .awaitExpression:
      return false
    case .binary(let op, let left, let right):
      if stringEquals(op, "in") { return true }
      let opPrec = Self.binaryPrecedence(op)
      let isRightAssoc = stringEquals(op, "**")
      let isNullishOp = stringEquals(op, "??")
      let isAndOrOp = stringEquals(op, "&&") || stringEquals(op, "||")

      var leftWrapped = left.precedence < opPrec || (isRightAssoc && left.precedence == opPrec)
      if (isNullishOp && left.isLogicalAndOr) || (isAndOrOp && left.isNullish) {
        leftWrapped = true
      }
      if !leftWrapped && left.containsExposedInOperator { return true }

      var rightWrapped = right.precedence < opPrec || (!isRightAssoc && right.precedence == opPrec)
      if (isNullishOp && right.isLogicalAndOr) || (isAndOrOp && right.isNullish) {
        rightWrapped = true
      }
      if !rightWrapped && right.containsExposedInOperator { return true }
      return false
    case .nullishCoalesce(let left, let right):
      let leftWrapped = left.precedence < 5 || left.isLogicalAndOr
      if !leftWrapped && left.containsExposedInOperator { return true }
      let rightWrapped = right.precedence <= 5 || right.isLogicalAndOr
      if !rightWrapped && right.containsExposedInOperator { return true }
      return false
    case .ternary(let condition, _, let falseExpr):
      let condWrapped: Bool
      if case .binary = condition {
        condWrapped = true
      } else {
        condWrapped = condition.precedence <= 4
      }
      if !condWrapped && condition.containsExposedInOperator { return true }
      // In ECMAScript ConditionalExpression[~In], the consequent is [+In],
      // while the condition and alternate are [~In].
      let falseWrapped = falseExpr.precedence < 3
      if !falseWrapped && falseExpr.containsExposedInOperator { return true }
      return false
    case .assign(let left, let right), .compoundAssign(_, let left, let right):
      if left.containsExposedInOperator { return true }
      let rightWrapped = right.precedence < 3
      if !rightWrapped && right.containsExposedInOperator { return true }
      return false
    }
  }

  public func render(indent: Int = 0) -> String {
    let clampedIndent = safeJSIndent(indent)
    let ind = stringRepeating("  ", count: clampedIndent)
    switch self {
    case .identifier(let name):
      return name
    case .number(let n):
      if n.isNaN { return "(0/0)" }
      if n.isInfinite { return n > 0 ? "(1/0)" : "(-1/0)" }
      return jsonDoubleToString(n)
    case .string(let s):
      return "\"\(scriptSafeJSON(jsonEscapeString(s)))\""
    case .templateLiteral(let template, let interpolations):
      // First resolve placeholder boundaries against the raw template bytes so
      // static escaping (e.g. `${`) never consumes the prefix of an adjacent placeholder.
      var replacements: [([UInt8], String)] = []
      replacements.reserveCapacity(interpolations.count)
      for (placeholder, expr) in interpolations {
        let pBytes = Array(placeholder.utf8)
        guard !pBytes.isEmpty else { continue }
        replacements.append((pBytes, "${\(expr.render(indent: clampedIndent))}"))
      }
      let bytes = Array(template.utf8)
      let matches = findTemplateLiteralMatches(in: bytes, replacements: replacements)

      var out: [UInt8] = [0x60]  // '`'
      out.reserveCapacity(bytes.count + 16)

      func appendEscapedStaticRange(_ start: Int, _ end: Int) {
        var i = start
        while i < end {
          let b = bytes[i]
          switch b {
          case 0x0D:  // '\r' -> '\\r' (prevent HTML/JS EOL normalization to LF)
            out.append(0x5C)
            out.append(0x72)
            i += 1
          case 0x00:  // '\0' -> '\\u0000' (prevent HTML parser replacement with U+FFFD)
            out.append(contentsOf: [0x5C, 0x75, 0x30, 0x30, 0x30, 0x30])
            i += 1
          case 0x60:  // '`' -> '\`'
            out.append(0x5C)
            out.append(0x60)
            i += 1
          case 0x5C:  // '\' -> '\\'
            out.append(0x5C)
            out.append(0x5C)
            i += 1
          case 0x24 where i + 1 < end && bytes[i + 1] == 0x7B:  // '${' -> '\${'
            out.append(0x5C)
            out.append(0x24)
            out.append(0x7B)
            i += 2
          case 0x3C:  // '<' -> '\u003c'
            out.append(contentsOf: [0x5C, 0x75, 0x30, 0x30, 0x33, 0x63])
            i += 1
          case 0x3E:  // '>' -> '\u003e'
            out.append(contentsOf: [0x5C, 0x75, 0x30, 0x30, 0x33, 0x65])
            i += 1
          case 0xE2 where i + 2 < end && bytes[i + 1] == 0x80
            && (bytes[i + 2] == 0xA8 || bytes[i + 2] == 0xA9):
            out.append(contentsOf: [0x5C, 0x75, 0x32, 0x30, 0x32, bytes[i + 2] == 0xA8 ? 0x38 : 0x39])
            i += 3
          default:
            out.append(b)
            i += 1
          }
        }
      }

      var cursor = 0
      for match in matches {
        if cursor < match.start {
          appendEscapedStaticRange(cursor, match.start)
        }
        out.append(contentsOf: replacements[match.replacementIndex].1.utf8)
        cursor = match.end
      }
      if cursor < bytes.count {
        appendEscapedStaticRange(cursor, bytes.count)
      }
      out.append(0x60)  // '`'
      return String(decoding: out, as: UTF8.self)
    case .bool(let b):
      return b ? "true" : "false"
    case .null:
      return "null"
    case .array(let elements):
      var out = StringBuffer()
      out.append("[")
      for (index, element) in elements.enumerated() {
        if index > 0 { out.append(", ") }
        out.append(element.renderAssignmentExpression(indent: clampedIndent))
      }
      out.append("]")
      return out.build()
    case .object(let props):
      if props.isEmpty {
        return "{}"
      }
      var out = StringBuffer()
      out.append("{ ")
      for (index, prop) in props.enumerated() {
        if index > 0 { out.append(", ") }
        out.append(
          renderObjectProperty(
            key: prop.0,
            value: prop.1,
            indent: clampedIndent,
            bodyIndent: clampedIndent + 1,
            closingIndent: clampedIndent,
            allowPropertyShorthand: false
          )
        )
      }
      out.append(" }")
      return out.build()
    case .objectMultiline(let props):
      if props.isEmpty {
        return "{}"
      }
      let innerInd = stringRepeating("  ", count: clampedIndent + 1)
      var out = StringBuffer()
      out.append("{\n")
      for (index, prop) in props.enumerated() {
        out.append(innerInd)
        out.append(
          renderObjectProperty(
            key: prop.0,
            value: prop.1,
            indent: clampedIndent + 1,
            bodyIndent: clampedIndent + 2,
            closingIndent: clampedIndent + 1,
            allowPropertyShorthand: true
          )
        )
        if index < props.count - 1 {
          out.append(",\n")
        } else {
          out.append("\n")
        }
      }
      out.append(ind)
      out.append("}")
      return out.build()
    case .new(let className, let args):
      var out = StringBuffer()
      out.append("new ")
      out.append(className)
      out.append("(")
      appendJSArgList(args, indent: clampedIndent, to: &out)
      out.append(")")
      return out.build()
    case .call(let funcName, let args):
      var out = StringBuffer()
      out.append(funcName)
      out.append("(")
      appendJSArgList(args, indent: clampedIndent, to: &out)
      out.append(")")
      return out.build()
    case .callExpression(let callee, let args):
      var out = StringBuffer()
      out.append(renderCallCallee(callee, indent: clampedIndent))
      out.append("(")
      appendJSArgList(args, indent: clampedIndent, to: &out)
      out.append(")")
      return out.build()
    case .member(let obj, let prop):
      let dot = isJSIdentifier(prop)
      let recv = renderMemberReceiver(obj, indent: clampedIndent, forDotAccess: dot)
      return dot ? "\(recv).\(prop)" : "\(recv)[\(jsStringLiteral(prop))]"
    case .undefined:
      return "(void 0)"
    case .methodCall(let obj, let method, let args):
      let dot = isJSIdentifier(method)
      let recv = renderMemberReceiver(obj, indent: clampedIndent, forDotAccess: dot)
      var out = StringBuffer()
      out.append(recv)
      if dot {
        out.append(".")
        out.append(method)
      } else {
        out.append("[")
        out.append(jsStringLiteral(method))
        out.append("]")
      }
      out.append("(")
      appendJSArgList(args, indent: clampedIndent, to: &out)
      out.append(")")
      return out.build()
    case .methodCallMultiline(let obj, let methods):
      // Multi-line method chain: each method on its own line
      let firstDot = methods.first.map { isJSIdentifier($0.0) } ?? true
      var out = StringBuffer()
      out.append(renderMemberReceiver(obj, indent: clampedIndent, forDotAccess: firstDot))
      for (method, args) in methods {
        out.append("\n")
        out.append(ind)
        if isJSIdentifier(method) {
          out.append(".")
          out.append(method)
        } else {
          out.append("[")
          out.append(jsStringLiteral(method))
          out.append("]")
        }
        out.append("(")
        appendJSArgList(args, indent: clampedIndent, to: &out)
        out.append(")")
      }
      return out.build()
    case .ternary(let condition, let trueExpr, let falseExpr):
      // Parenthesize conditions looser than or equal to ternary (plus binary
      // conditions for clarity), nested ternaries in the consequent, and any
      // branch looser than AssignmentExpression (e.g. comma).
      let condNeedsParens: Bool
      if case .binary = condition {
        condNeedsParens = true
      } else {
        condNeedsParens = condition.precedence <= 4
      }
      let trueNeedsParens: Bool
      if case .ternary = trueExpr {
        trueNeedsParens = true
      } else {
        trueNeedsParens = trueExpr.precedence < 3
      }
      let falseNeedsParens = falseExpr.precedence < 3
      let condStr = renderWrapped(condition, needsParens: condNeedsParens, indent: clampedIndent)
      let trueStr = renderWrapped(trueExpr, needsParens: trueNeedsParens, indent: clampedIndent)
      let falseStr = renderWrapped(falseExpr, needsParens: falseNeedsParens, indent: clampedIndent)
      return "\(condStr) ? \(trueStr) : \(falseStr)"
    case .binary(let op, let left, let right):
      let opPrec = Self.binaryPrecedence(op)
      let isRightAssoc = stringEquals(op, "**")
      let isNullishOp = stringEquals(op, "??")
      let isAndOrOp = stringEquals(op, "&&") || stringEquals(op, "||")

      var leftNeedsParens = left.precedence < opPrec || (isRightAssoc && left.precedence == opPrec)
      if isRightAssoc {
        switch left {
        case .unary, .awaitExpression:
          leftNeedsParens = true
        case .number(let n) where !n.isNaN && !n.isInfinite && (n < 0 || n.sign == .minus):
          leftNeedsParens = true
        default:
          break
        }
      }
      if (isNullishOp && left.isLogicalAndOr) || (isAndOrOp && left.isNullish) {
        leftNeedsParens = true
      }

      var rightNeedsParens = right.precedence < opPrec || (!isRightAssoc && right.precedence == opPrec)
      if (isNullishOp && right.isLogicalAndOr) || (isAndOrOp && right.isNullish) {
        rightNeedsParens = true
      }

      let leftStr = renderWrapped(left, needsParens: leftNeedsParens, indent: clampedIndent)
      let rightStr = renderWrapped(right, needsParens: rightNeedsParens, indent: clampedIndent)
      if stringEquals(op, ",") {
        return "\(leftStr), \(rightStr)"
      }
      return "\(leftStr) \(op) \(rightStr)"
    case .unary(let op, let expr):
      // Add space after keyword-like unary operators (typeof, void, delete) - Embedded-safe
      let isKeyword = stringEquals(op, "typeof") || stringEquals(op, "void") || stringEquals(op, "delete")
      var needsParens = expr.precedence < 16
      if !needsParens && !isKeyword {
        if stringEquals(op, "-") {
          switch expr {
          case .unary(let innerOp, _):
            if stringEquals(innerOp, "-") { needsParens = true }
          case .number(let n):
            if !n.isNaN && !n.isInfinite && (n < 0 || n.sign == .minus) { needsParens = true }
          default:
            break
          }
        } else if stringEquals(op, "+") {
          if case .unary(let innerOp, _) = expr, stringEquals(innerOp, "+") {
            needsParens = true
          }
        }
      }
      let operand = renderWrapped(expr, needsParens: needsParens, indent: clampedIndent)
      if isKeyword {
        return "\(op) \(operand)"
      }
      return "\(op)\(operand)"
    case .arrowFunction(let params, let body):
      let names = jsParamList(params)
      let paramList = params.count == 1 && isJSIdentifier(names) && !isJSReservedWord(names)
        ? names : "(\(names))"

      // Multi-line arrow functions: body at current indent + 1
      var out = StringBuffer()
      out.append(paramList)
      out.append(" => {\n")
      appendJSStatements(body, indent: clampedIndent + 1, to: &out)
      out.append("\n")
      out.append(ind)
      out.append("}")
      return out.build()
    case .anonymousFunction(let params, let body):
      let paramList = jsParamList(params)
      var out = StringBuffer()
      out.append("function(")
      out.append(paramList)
      out.append(") {\n")
      appendJSStatements(body, indent: clampedIndent + 1, to: &out)
      out.append("\n")
      out.append(ind)
      out.append("}")
      return out.build()

    case .methodShorthand(let params, let body):
      let paramList = jsParamList(params)
      if body.isEmpty {
        return "(\(paramList)) {}"
      }
      var out = StringBuffer()
      out.append("(")
      out.append(paramList)
      out.append(") {\n")
      appendJSStatements(body, indent: clampedIndent + 1, to: &out)
      out.append("\n")
      out.append(ind)
      out.append("}")
      return out.build()
    case .arrayAccess(let array, let index):
      return "\(renderMemberReceiver(array, indent: clampedIndent, forDotAccess: false))[\(index.render(indent: clampedIndent))]"
    case .postIncrement(let name):
      return "\(name)++"
    case .postDecrement(let name):
      return "\(name)--"
    case .optionalChain(let obj, let method, let args):
      let recv = renderMemberReceiver(obj, indent: clampedIndent, forDotAccess: false)
      var out = StringBuffer()
      out.append(recv)
      if isJSIdentifier(method) {
        out.append("?.")
        out.append(method)
      } else {
        out.append("?.[")
        out.append(jsStringLiteral(method))
        out.append("]")
      }
      out.append("(")
      appendJSArgList(args, indent: clampedIndent, to: &out)
      out.append(")")
      return out.build()
    case .nullishCoalesce(let left, let right):
      let leftNeedsParens = left.precedence < 5 || left.isLogicalAndOr
      let rightNeedsParens = right.precedence <= 5 || right.isLogicalAndOr
      let leftStr = renderWrapped(left, needsParens: leftNeedsParens, indent: clampedIndent)
      let rightStr = renderWrapped(right, needsParens: rightNeedsParens, indent: clampedIndent)
      return "\(leftStr) ?? \(rightStr)"
    case .assign(let left, let right):
      let rightStr = renderWrapped(right, needsParens: right.precedence < 3, indent: clampedIndent)
      return "\(left.render(indent: clampedIndent)) = \(rightStr)"
    case .compoundAssign(let op, let left, let right):
      let rightStr = renderWrapped(right, needsParens: right.precedence < 3, indent: clampedIndent)
      return "\(left.render(indent: clampedIndent)) \(op)= \(rightStr)"
    case .awaitExpression(let expr):
      let operand = renderWrapped(expr, needsParens: expr.precedence < 16, indent: clampedIndent)
      return "await \(operand)"
    }
  }

  private var precedence: Int {
    switch self {
    case .identifier, .number, .string, .templateLiteral, .bool, .null, .undefined,
      .array, .object, .objectMultiline, .anonymousFunction, .methodShorthand:
      return 20
    case .member, .methodCall, .methodCallMultiline, .arrayAccess, .optionalChain, .call, .callExpression, .new:
      return 19
    case .postIncrement, .postDecrement:
      return 17
    case .unary, .awaitExpression:
      return 16
    case .binary(let op, _, _):
      return Self.binaryPrecedence(op)
    case .nullishCoalesce:
      return 5
    case .ternary:
      return 4
    case .assign, .compoundAssign, .arrowFunction:
      return 3
    }
  }

  private static func binaryPrecedence(_ op: String) -> Int {
    if stringEquals(op, "**") { return 15 }
    if stringEquals(op, "*") || stringEquals(op, "/") || stringEquals(op, "%") { return 14 }
    if stringEquals(op, "+") || stringEquals(op, "-") { return 13 }
    if stringEquals(op, "<<") || stringEquals(op, ">>") || stringEquals(op, ">>>") { return 12 }
    if stringEquals(op, "<") || stringEquals(op, "<=") || stringEquals(op, ">") || stringEquals(op, ">=")
      || stringEquals(op, "in") || stringEquals(op, "instanceof")
    {
      return 11
    }
    if stringEquals(op, "==") || stringEquals(op, "!=") || stringEquals(op, "===") || stringEquals(op, "!==") {
      return 10
    }
    if stringEquals(op, "&") { return 9 }
    if stringEquals(op, "^") { return 8 }
    if stringEquals(op, "|") { return 7 }
    if stringEquals(op, "&&") { return 6 }
    if stringEquals(op, "||") || stringEquals(op, "??") { return 5 }
    if stringEquals(op, ",") { return 1 }
    return 1
  }

  private var isLogicalAndOr: Bool {
    if case .binary(let op, _, _) = self {
      return stringEquals(op, "&&") || stringEquals(op, "||")
    }
    return false
  }

  private var isNullish: Bool {
    switch self {
    case .nullishCoalesce:
      return true
    case .binary(let op, _, _):
      return stringEquals(op, "??")
    default:
      return false
    }
  }

  private func renderWrapped(_ expr: JSExpression, needsParens: Bool, indent: Int) -> String {
    let rendered = expr.render(indent: indent)
    return needsParens ? "(\(rendered))" : rendered
  }

  private func renderCallCallee(_ callee: JSExpression, indent: Int) -> String {
    let needsParens: Bool
    switch callee {
    case .object, .objectMultiline, .anonymousFunction, .methodShorthand, .arrowFunction, .new:
      needsParens = true
    case .number(let n):
      needsParens = !n.isNaN && !n.isInfinite
    default:
      needsParens = callee.precedence < 19
    }
    return renderWrapped(callee, needsParens: needsParens, indent: indent)
  }

  private func renderMemberReceiver(_ obj: JSExpression, indent: Int, forDotAccess: Bool) -> String {
    let needsParens: Bool
    switch obj {
    case .number(let n):
      needsParens = !n.isNaN && !n.isInfinite && (forDotAccess || n < 0 || n.sign == .minus)
    case .object, .objectMultiline:
      needsParens = true
    default:
      needsParens = obj.precedence < 19
    }
    return renderWrapped(obj, needsParens: needsParens, indent: indent)
  }
}

private struct TemplateLiteralPattern {
  let bytes: [UInt8]
  let replacementIndex: Int
}

private struct ReversedTrieNode {
  var edges: [(byte: UInt8, next: Int)] = []
  var fail: Int = 0
  var longestEndPattern: Int = -1
}

private func findTrieEdge(in edges: [(byte: UInt8, next: Int)], byte: UInt8) -> Int? {
  var lo = 0
  var hi = edges.count - 1
  while lo <= hi {
    let mid = lo + (hi - lo) / 2
    let candidate = edges[mid].byte
    if candidate == byte {
      return edges[mid].next
    } else if candidate < byte {
      lo = mid + 1
    } else {
      hi = mid - 1
    }
  }
  return nil
}

private func insertTrieEdge(into edges: inout [(byte: UInt8, next: Int)], byte: UInt8, next: Int) {
  var lo = 0
  var hi = edges.count
  while lo < hi {
    let mid = lo + (hi - lo) / 2
    if edges[mid].byte < byte {
      lo = mid + 1
    } else {
      hi = mid
    }
  }
  edges.insert((byte: byte, next: next), at: lo)
}

/// Finds non-overlapping leftmost-longest placeholder matches in O(N + M) time,
/// breaking equal-length ties by smallest `replacementIndex` (first-listed).
private func findTemplateLiteralMatches(
  in bytes: [UInt8],
  replacements: [([UInt8], String)]
) -> [(start: Int, end: Int, replacementIndex: Int)] {
  guard !bytes.isEmpty && !replacements.isEmpty else { return [] }

  var active: [TemplateLiteralPattern] = []
  active.reserveCapacity(replacements.count)
  for (idx, item) in replacements.enumerated() {
    let pBytes = item.0
    if !pBytes.isEmpty && pBytes.count <= bytes.count {
      active.append(TemplateLiteralPattern(bytes: pBytes, replacementIndex: idx))
    }
  }
  guard !active.isEmpty else { return [] }

  // Single-pattern fast path: Knuth-Morris-Pratt in O(N + M) time and O(M) space.
  if active.count == 1 {
    let pattern = active[0].bytes
    let replacementIndex = active[0].replacementIndex
    let m = pattern.count
    var lps = Array(repeating: 0, count: m)
    var prefixLen = 0
    var pIdx = 1
    while pIdx < m {
      if pattern[pIdx] == pattern[prefixLen] {
        prefixLen += 1
        lps[pIdx] = prefixLen
        pIdx += 1
      } else if prefixLen > 0 {
        prefixLen = lps[prefixLen - 1]
      } else {
        lps[pIdx] = 0
        pIdx += 1
      }
    }

    var matches: [(start: Int, end: Int, replacementIndex: Int)] = []
    var j = 0
    var i = 0
    while i < bytes.count {
      if bytes[i] == pattern[j] {
        i += 1
        j += 1
        if j == m {
          matches.append((i - m, i, replacementIndex))
          j = 0
        }
      } else if j > 0 {
        j = lps[j - 1]
      } else {
        i += 1
      }
    }
    return matches
  }

  // Multi-pattern path: Aho-Corasick over reversed patterns on the reversed input
  // yields the exact longest matching pattern starting at each index in O(N + M),
  // followed by a single linear leftmost-greedy forward selection pass.
  var nodes: [ReversedTrieNode] = [ReversedTrieNode()]
  var rootTransitions = Array(repeating: 0, count: 256)

  for pattern in active {
    let pBytes = pattern.bytes
    var curr = 0
    var k = pBytes.count - 1
    while k >= 0 {
      let b = pBytes[k]
      if let next = findTrieEdge(in: nodes[curr].edges, byte: b) {
        curr = next
      } else {
        let newState = nodes.count
        nodes.append(ReversedTrieNode())
        insertTrieEdge(into: &nodes[curr].edges, byte: b, next: newState)
        if curr == 0 {
          rootTransitions[Int(b)] = newState
        }
        curr = newState
      }
      k -= 1
    }
    // Preserve first-listed tie ordering for identical placeholders.
    if nodes[curr].longestEndPattern < 0 {
      nodes[curr].longestEndPattern = pattern.replacementIndex
    }
  }

  var queue: [Int] = []
  queue.reserveCapacity(nodes.count)
  for edge in nodes[0].edges {
    nodes[edge.next].fail = 0
    queue.append(edge.next)
  }

  var qHead = 0
  while qHead < queue.count {
    let u = queue[qHead]
    qHead += 1
    let uFail = nodes[u].fail
    if nodes[u].longestEndPattern < 0 {
      nodes[u].longestEndPattern = nodes[uFail].longestEndPattern
    }
    let uEdges = nodes[u].edges
    for edge in uEdges {
      let b = edge.byte
      let v = edge.next
      var f = uFail
      var foundFail = false
      while f != 0 {
        if let fNext = findTrieEdge(in: nodes[f].edges, byte: b) {
          nodes[v].fail = fNext
          foundFail = true
          break
        }
        f = nodes[f].fail
      }
      if !foundFail {
        nodes[v].fail = rootTransitions[Int(b)]
      }
      queue.append(v)
    }
  }

  var bestAtStart = Array(repeating: -1, count: bytes.count)
  var state = 0
  var i = bytes.count - 1
  while i >= 0 {
    let b = bytes[i]
    var advanced = false
    while state != 0 {
      if let next = findTrieEdge(in: nodes[state].edges, byte: b) {
        state = next
        advanced = true
        break
      }
      state = nodes[state].fail
    }
    if !advanced {
      state = rootTransitions[Int(b)]
    }
    bestAtStart[i] = nodes[state].longestEndPattern
    i -= 1
  }

  var matches: [(start: Int, end: Int, replacementIndex: Int)] = []
  var scan = 0
  while scan < bytes.count {
    let patIdx = bestAtStart[scan]
    if patIdx >= 0 {
      let len = replacements[patIdx].0.count
      matches.append((scan, scan + len, patIdx))
      scan += len
    } else {
      scan += 1
    }
  }
  return matches
}

private let maxJSIndentDepth = 512

func safeJSIndent(_ indent: Int) -> Int {
  if indent <= 0 { return 0 }
  return indent > maxJSIndentDepth ? maxJSIndentDepth : indent
}

private func appendJSArgList(_ args: [JSExpression], indent: Int, to out: inout StringBuffer) {
  for (index, arg) in args.enumerated() {
    if index > 0 { out.append(", ") }
    out.append(arg.renderAssignmentExpression(indent: indent))
  }
}

private func jsParamList(_ params: [JSIdentifier]) -> String {
  var paramNames: [String] = []
  paramNames.reserveCapacity(params.count)
  for param in params {
    if case .identifier(let name) = param.expression {
      paramNames.append(name)
    } else {
      paramNames.append(param.expression.build())
    }
  }
  return stringJoin(paramNames, separator: ", ")
}

private func jsStringLiteral(_ s: String) -> String {
  "\"\(scriptSafeJSON(jsonEscapeString(s)))\""
}

private func renderObjectProperty(
  key: String,
  value: JSExpression,
  indent: Int,
  bodyIndent: Int,
  closingIndent: Int,
  allowPropertyShorthand: Bool
) -> String {
  let renderedKey = jsObjectKey(key)
  // Only explicit `.methodShorthand` emits ES6 method syntax; `.anonymousFunction`
  // remains a constructible `key: function(...) { ... }` value in both renderers.
  if case .methodShorthand(let params, let body) = value {
    let paramList = jsParamList(params)
    if body.isEmpty {
      return "\(renderedKey)(\(paramList)) {}"
    }
    let closingInd = stringRepeating("  ", count: safeJSIndent(closingIndent))
    var out = StringBuffer()
    out.append(renderedKey)
    out.append("(")
    out.append(paramList)
    out.append(") {\n")
    appendJSStatements(body, indent: bodyIndent, to: &out)
    out.append("\n")
    out.append(closingInd)
    out.append("}")
    return out.build()
  }
  if allowPropertyShorthand,
    case .identifier(let name) = value,
    isJSIdentifier(key),
    !isJSReservedWord(key),
    !stringEquals(key, "__proto__"),
    stringEquals(name, key)
  {
    return key
  }
  return "\(renderedKey): \(value.renderAssignmentExpression(indent: indent))"
}

// Includes literals and words reserved in modules or strict mode.
private let jsReservedWords = [
  "await", "break", "case", "catch", "class", "const", "continue", "debugger", "default",
  "delete", "do", "else", "enum", "export", "extends", "false", "finally", "for", "function",
  "if", "implements", "import", "in", "instanceof", "interface", "let", "new", "null",
  "package", "private", "protected", "public", "return", "static", "super", "switch",
  "this", "throw", "true", "try", "typeof", "var", "void", "while", "with", "yield",
]

private func isJSReservedWord(_ name: String) -> Bool {
  jsReservedWords.contains { stringEquals(name, $0) }
}

private func isJSIdentifier(_ s: String) -> Bool {
  let bytes = Array(s.utf8)
  guard !bytes.isEmpty else { return false }
  let first = bytes[0]
  let firstOK = (first >= 0x41 && first <= 0x5A)  // A-Z
    || (first >= 0x61 && first <= 0x7A)  // a-z
    || first == 0x5F  // _
    || first == 0x24  // $
  guard firstOK else { return false }
  var i = 1
  while i < bytes.count {
    let b = bytes[i]
    let ok = (b >= 0x41 && b <= 0x5A)
      || (b >= 0x61 && b <= 0x7A)
      || (b >= 0x30 && b <= 0x39)
      || b == 0x5F || b == 0x24
    if !ok { return false }
    i += 1
  }
  return true
}

private func jsObjectKey(_ key: String) -> String {
  if stringEquals(key, "__proto__") {
    return "[\"__proto__\"]"
  }
  return isJSIdentifier(key) ? key : jsStringLiteral(key)
}

// MARK: - JSExpression Helpers

/// New instance
public func `new`(_ className: String, _ args: JSExpression...) -> JSExpression {
  .new(className, args)
}

/// Function call - expression version
public func call(_ funcName: String, _ args: JSExpression...) -> JSExpression {
  .call(funcName, args)
}

/// Function call - array expression version
public func call(_ funcName: String, _ args: [JSExpression]) -> JSExpression {
  .call(funcName, args)
}

#if SERVER
  /// Object literal (dictionary keys sorted deterministically by UTF-8 byte order).
  public func object(_ props: [String: JSExpression]) -> JSExpression {
    let sorted = props.sorted { lhs, rhs in
      lhs.key.utf8.lexicographicallyPrecedes(rhs.key.utf8)
    }
    var pairs: [(String, JSExpression)] = []
    pairs.reserveCapacity(sorted.count)
    for (key, value) in sorted {
      pairs.append((key, value))
    }
    return .object(pairs)
  }
#endif

// MARK: - Protocol Conformances

// Conform to JSValue protocol
extension JSExpression {
  public var expression: JSExpression { self }
}

extension JSExpression: ExpressibleByStringLiteral {
  public init(stringLiteral value: String) {
    self = .string(value)
  }
}

extension JSExpression: ExpressibleByIntegerLiteral {
  public init(integerLiteral value: Int) {
    self = .number(Double(value))
  }
}

extension JSExpression: ExpressibleByFloatLiteral {
  public init(floatLiteral value: Double) {
    self = .number(value)
  }
}

extension JSExpression: ExpressibleByBooleanLiteral {
  public init(booleanLiteral value: Bool) {
    self = .bool(value)
  }
}

extension JSExpression: ExpressibleByArrayLiteral {
  public init(arrayLiteral elements: JSExpression...) {
    self = .array(elements)
  }
}

// MARK: - Dynamic Member Lookup

extension JSExpression {
  public subscript(dynamicMember member: String) -> JSExpression {
    .member(self, member)
  }

  /// Support for method calls: expr.method(args), identifier calls, or arbitrary expression callees.
  public func callAsFunction(_ args: JSExpression...) -> JSExpression {
    if case .member(let obj, let method) = self {
      return .methodCall(obj, method, args)
    }
    if case .identifier(let name) = self {
      return .call(name, args)
    }
    return .callExpression(self, args)
  }
}

// MARK: - Operator Overloads
// Operators are defined in JSValue.swift and work for all JSValue types including JSExpression

// MARK: - Convenience Methods

extension JSExpression {
  /// Call this expression as a function.
  public func callFunc(_ args: JSExpression...) -> JSExpression {
    if case .identifier(let name) = self {
      return .call(name, args)
    }
    return .callExpression(self, args)
  }

  /// Call a method on this expression
  public func method(_ name: String, _ args: JSExpression...) -> JSExpression {
    .methodCall(self, name, args)
  }

  /// Array subscript access - returns a setter for assignment syntax
  public subscript(_ index: JSExpression) -> JSArrayElementSetter {
    JSArrayElementSetter(element: .arrayAccess(self, index))
  }
}

// MARK: - JSValue-accepting Factory Methods

/// These helper functions allow calling JSExpression enum constructors with JSValue types
/// They automatically extract .expression from JSValue conforming types

/// Create member access: obj.property
public func member(_ obj: JSExpression, _ property: String) -> JSExpression {
  JSExpression.member(obj, property)
}

/// Create method call: obj.method(args)
public func methodCall(_ obj: JSExpression, _ method: String, _ args: [JSExpression])
  -> JSExpression
{
  JSExpression.methodCall(obj, method, args)
}

/// Create binary operation: lhs op rhs
public func binary(_ op: String, _ lhs: JSExpression, _ rhs: JSExpression) -> JSExpression {
  JSExpression.binary(op, lhs, rhs)
}

/// Create unary operation: op operand
public func unary(_ op: String, _ operand: JSExpression) -> JSExpression {
  JSExpression.unary(op, operand)
}

/// Create array access: array[index]
public func arrayAccess(_ array: JSExpression, _ index: JSExpression) -> JSExpression {
  JSExpression.arrayAccess(array, index)
}

/// Create ternary: condition ? trueExpr : falseExpr
public func ternary(_ condition: JSExpression, _ trueExpr: JSExpression, _ falseExpr: JSExpression)
  -> JSExpression
{
  JSExpression.ternary(condition, trueExpr, falseExpr)
}

/// Create optional chain: obj?.method(args)
public func optionalChain(_ obj: JSExpression, _ method: String, _ args: JSExpression...)
  -> JSExpression
{
  JSExpression.optionalChain(obj, method, args)
}

/// Create nullish coalesce: lhs ?? rhs
public func nullishCoalesce(_ lhs: JSExpression, _ rhs: JSExpression) -> JSExpression {
  JSExpression.nullishCoalesce(lhs, rhs)
}

/// Create assignment: target = value
public func assign(_ target: JSExpression, _ value: JSExpression) -> JSExpression {
  JSExpression.assign(target, value)
}

/// Create compound assignment: target op= value
public func compoundAssign(_ op: String, _ target: JSExpression, _ value: JSExpression)
  -> JSExpression
{
  JSExpression.compoundAssign(op, target, value)
}

/// Create expression-callee call: (callee)(args)
public func callExpression(_ callee: JSExpression, _ args: [JSExpression]) -> JSExpression {
  JSExpression.callExpression(callee, args)
}

/// Create await expression
public func awaitExpression(_ expr: JSExpression) -> JSExpression {
  JSExpression.awaitExpression(expr)
}

/// Create array literal: [elements]
public func array(_ elements: [JSExpression]) -> JSExpression {
  JSExpression.array(elements)
}

/// Create method call chain
public func methodCallMultiline(_ obj: JSExpression, _ methods: [(String, [JSExpression])])
  -> JSExpression
{
  JSExpression.methodCallMultiline(obj, methods)
}

/// Create template literal with interpolations
public func templateLiteral(_ template: String, _ interpolations: [(String, JSExpression)])
  -> JSExpression
{
  JSExpression.templateLiteral(template, interpolations)
}

// MARK: - Global Helpers

// Special values
public let undefined: JSExpression = .undefined
public let null: JSExpression = .null

// String literal helper for beautiful syntax
public func string(_ value: String) -> JSExpression {
  .string(value)
}

// Browser APIs
public let CustomEvent = identifier("CustomEvent")

// Common local variables that need JSExpression type (for old-style JSStatement enum code)
extension JSExpression {
  // Already pre-registered in JSValue.swift as JSIdentifier, but need JSExpression version for old-style code
  public static let elem: JSExpression = .identifier("elem")
  public static let elementID: JSExpression = .identifier("elementID")
  public static let i: JSExpression = .identifier("i")
  public static let memory: JSExpression = .identifier("memory")
  public static let value: JSExpression = .identifier("value")
  public static let selectorPointer: JSExpression = .identifier("selectorPointer")
  public static let selectorLen: JSExpression = .identifier("selectorLen")
  public static let selector: JSExpression = .identifier("selector")
  public static let pointer: JSExpression = .identifier("pointer")
  public static let len: JSExpression = .identifier("len")
  public static let elements: JSExpression = .identifier("elements")
  public static let count: JSExpression = .identifier("count")
  public static let parent: JSExpression = .identifier("parent")
  public static let classPointer: JSExpression = .identifier("classPointer")
  public static let classLen: JSExpression = .identifier("classLen")
  public static let child: JSExpression = .identifier("child")
  public static let bufferSize: JSExpression = .identifier("bufferSize")
  public static let bufferLen: JSExpression = .identifier("bufferLen")
  public static let widthView: JSExpression = .identifier("widthView")
  public static let widthPointer: JSExpression = .identifier("widthPointer")
  public static let view: JSExpression = .identifier("view")
  public static let valuePointer: JSExpression = .identifier("valuePointer")
  public static let valueLen: JSExpression = .identifier("valueLen")
  public static let resultBuffer: JSExpression = .identifier("resultBuffer")
  public static let rect: JSExpression = .identifier("rect")
  public static let parentID: JSExpression = .identifier("parentID")
  public static let namePointer: JSExpression = .identifier("namePointer")
  public static let nameLen: JSExpression = .identifier("nameLen")
  public static let name: JSExpression = .identifier("name")
  public static let heightView: JSExpression = .identifier("heightView")
  public static let heightPointer: JSExpression = .identifier("heightPointer")
  public static let eventPointer: JSExpression = .identifier("eventPointer")
  public static let eventLen: JSExpression = .identifier("eventLen")
  public static let elID: JSExpression = .identifier("elID")
  public static let console: JSExpression = .identifier("console")
  public static let childID: JSExpression = .identifier("childID")
  public static let bufferPointer: JSExpression = .identifier("bufferPointer")
  public static let bbox: JSExpression = .identifier("bbox")
  public static let tagPointer: JSExpression = .identifier("tagPointer")
  public static let tagLen: JSExpression = .identifier("tagLen")
  public static let tag: JSExpression = .identifier("tag")
  public static let propertyPointer: JSExpression = .identifier("propertyPointer")
  public static let propertyLen: JSExpression = .identifier("propertyLen")
  public static let property: JSExpression = .identifier("property")
  public static let found: JSExpression = .identifier("found")
  public static let e: JSExpression = .identifier("e")
  public static let document: JSExpression = .identifier("document")
  public static let deep: JSExpression = .identifier("deep")
  public static let clone: JSExpression = .identifier("clone")
  public static let checked: JSExpression = .identifier("checked")
  public static let callbackID: JSExpression = .identifier("callbackID")
  public static let buffer: JSExpression = .identifier("buffer")
  public static let attrPointer: JSExpression = .identifier("attrPointer")
  public static let attrLen: JSExpression = .identifier("attrLen")
  public static let attr: JSExpression = .identifier("attr")
  public static let event: JSExpression = .identifier("event")
  public static let response: JSExpression = .identifier("response")
  public static let data: JSExpression = .identifier("data")
  public static let err: JSExpression = .identifier("err")
  public static let eventKey: JSExpression = .identifier("eventKey")
  public static let fetchData: JSExpression = .identifier("fetchData")
  public static let fetchError: JSExpression = .identifier("fetchError")
  public static let fetchStatus: JSExpression = .identifier("fetchStatus")
  public static let href: JSExpression = .identifier("href")
  public static let id: JSExpression = .identifier("id")
  public static let jsID: JSExpression = .identifier("jsID")
  public static let key: JSExpression = .identifier("key")
  public static let keyLen: JSExpression = .identifier("keyLen")
  public static let keyPointer: JSExpression = .identifier("keyPointer")
  public static let localStorage: JSExpression = .identifier("localStorage")
  public static let matches: JSExpression = .identifier("matches")
  public static let mql: JSExpression = .identifier("mql")
  public static let ms: JSExpression = .identifier("ms")
  public static let promiseID: JSExpression = .identifier("promiseID")
  public static let query: JSExpression = .identifier("query")
  public static let queryLen: JSExpression = .identifier("queryLen")
  public static let queryPointer: JSExpression = .identifier("queryPointer")
  public static let status: JSExpression = .identifier("status")
  public static let timerID: JSExpression = .identifier("timerID")
  public static let timerMap: JSExpression = .identifier("timerMap")
  public static let u8data: JSExpression = .identifier("u8data")
  public static let url: JSExpression = .identifier("url")
  public static let urlLen: JSExpression = .identifier("urlLen")
  public static let urlPointer: JSExpression = .identifier("urlPointer")
  public static let wasmID: JSExpression = .identifier("wasmID")
  public static let window: JSExpression = .identifier("window")
  public static let eventID: JSExpression = .identifier("eventID")
}

// Helper for await
public func await(_ expr: JSExpression) -> JSExpression {
  awaitExpression(expr)
}

// Helper for typeof
public func typeof(_ expr: JSExpression) -> JSExpression {
  unary("typeof", expr)
}

// Object literal helpers
public func objectMultiline(_ props: [(JSIdentifier, JSExpression)]) -> JSExpression {
  var pairs: [(String, JSExpression)] = []
  for prop in props {
    // Extract the identifier name from the expression
    if case .identifier(let name) = prop.0.expression {
      pairs.append((name, prop.1))
    } else {
      pairs.append((prop.0.expression.build(), prop.1))
    }
  }
  return .objectMultiline(pairs)
}

// Overload for string keys
public func objectMultiline(_ props: [(String, JSExpression)]) -> JSExpression {
  .objectMultiline(props)
}

public func arrowFunction(_ params: [JSIdentifier], _ body: [JSStatement]) -> JSExpression {
  .arrowFunction(params, body)
}

// MARK: - |= Assignment Operator

/// Property assignment operator: elem.innerHTML |= value → elem.innerHTML = value
public func |= (lhs: JSPropertySetter, rhs: JSExpression) -> JSExpression {
  .assign(lhs.property, rhs)
}

/// Array element assignment operator: view[index] |= value → view[index] = value
public func |= (lhs: JSArrayElementSetter, rhs: JSExpression) -> JSExpression {
  .assign(lhs.element, rhs)
}

/// Variable reassignment operator: variable |= value → variable = value
public func |= (lhs: JSIdentifier, rhs: JSExpression) -> JSExpression {
  .assign(lhs.expression, rhs)
}

/// Post-increment operator: i++
public postfix func ++ (operand: JSIdentifier) -> JSExpression {
  if case .identifier(let name) = operand.expression {
    return .postIncrement(name)
  }
  return .postIncrement(operand.expression.build())
}

/// Nullish coalescing operator: a ?? b
public func ?? (lhs: JSExpression, rhs: JSExpression) -> JSExpression {
  .nullishCoalesce(lhs, rhs)
}

/// Arrow function operator: [params] => body
public func => (lhs: [JSIdentifier], @JSBuilder rhs: () -> [JSStatement]) -> JSExpression {
  return .arrowFunction(lhs, rhs())
}
