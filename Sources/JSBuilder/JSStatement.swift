import EmbeddedSwiftUtilities

public enum JSBuilderError: Error, Sendable, Equatable {
  case tryWithoutCatchOrFinally
}

public indirect enum JSStatement: JSContent {
  case const(JSIdentifier, JSExpression)
  case constDestructure([JSIdentifier], JSExpression)  // const { a, b } = expr
  case `let`(JSIdentifier, JSExpression?)
  case `var`(JSIdentifier, JSExpression?)
  case `return`(JSExpression?)
  case `throw`(JSExpression)
  case expression(JSExpression)
  case function(String, [String], [JSStatement])
  case asyncFunction(String, [String], [JSStatement])
  case comment(String)
  case block([JSStatement])
  case `if`(JSExpression, [JSStatement], [JSStatement]?)
  case `for`(String, JSExpression, String, [JSStatement])  // for (`init`; condition; increment) { body }
  case `while`(JSExpression, [JSStatement])  // while (condition) { body }
  case tryBlock([JSStatement], String?, [JSStatement])  // try { } catch [(e)] { }
  case tryFinally([JSStatement], catchVar: String?, catchBody: [JSStatement]?, finallyBody: [JSStatement]?)
  case iife([JSStatement])  // (function() { })()
  case await(JSExpression)  // await expr;
  case raw(String)

  public static func validatedTry(
    _ tryBody: [JSStatement],
    catchVar: String? = nil,
    catchBody: [JSStatement]? = nil,
    finallyBody: [JSStatement]? = nil
  ) throws -> JSStatement {
    guard catchBody != nil || finallyBody != nil else {
      throw JSBuilderError.tryWithoutCatchOrFinally
    }
    return .tryFinally(tryBody, catchVar: catchVar, catchBody: catchBody, finallyBody: finallyBody)
  }

  public func render() -> JSStatement { self }

  public func render(indent: Int = 0) -> String {
    let clampedIndent = safeJSIndent(indent)
    let ind = stringRepeating("  ", count: clampedIndent)

    switch self {
    case .const(let name, let value):
      let nameStr =
        if case .identifier(let n) = name.expression { n } else { name.expression.build() }
      return "\(ind)const \(nameStr) = \(value.renderAssignmentExpression(indent: clampedIndent));"

    case .constDestructure(let names, let expr):
      var nameStrs: [String] = []
      for name in names {
        if case .identifier(let n) = name.expression {
          nameStrs.append(n)
        } else {
          nameStrs.append(name.expression.build())
        }
      }
      let destructure = "{ \(nameStrs.joinedString(separator: ", ")) }"
      return "\(ind)const \(destructure) = \(expr.renderAssignmentExpression(indent: clampedIndent));"

    case .`let`(let name, let value):
      let nameStr =
        if case .identifier(let n) = name.expression { n } else { name.expression.build() }
      if let value = value {
        return "\(ind)let \(nameStr) = \(value.renderAssignmentExpression(indent: clampedIndent));"
      }
      return "\(ind)let \(nameStr);"

    case .`var`(let name, let value):
      let nameStr =
        if case .identifier(let n) = name.expression { n } else { name.expression.build() }
      if let value = value {
        return "\(ind)var \(nameStr) = \(value.renderAssignmentExpression(indent: clampedIndent));"
      }
      return "\(ind)var \(nameStr);"

    case .return(let expr):
      if let expr = expr {
        return "\(ind)return \(expr.render(indent: clampedIndent));"
      }
      return "\(ind)return;"

    case .`throw`(let expr):
      return "\(ind)throw \(expr.render(indent: clampedIndent));"

    case .expression(let expr):
      let rendered = expr.render(indent: clampedIndent)
      if needsExpressionStatementParens(rendered) {
        return "\(ind)(\(rendered));"
      }
      return "\(ind)\(rendered);"

    case .function(let name, let params, let body):
      let paramList = params.joinedString(separator: ", ")
      var out = StringBuffer()
      out.append(ind)
      out.append("function ")
      out.append(name)
      out.append("(")
      out.append(paramList)
      out.append(") {\n")
      appendJSStatements(body, indent: clampedIndent + 1, to: &out)
      out.append("\n")
      out.append(ind)
      out.append("}")
      return out.build()

    case .comment(let text):
      if stringIsEmpty(text) {
        return ""
      }
      // Split on all JS LineTerminators (LF, CRLF, CR, U+2028, U+2029) and neutralize
      // `</script` / `<!--` so comment text cannot inject code or close `<script>`.
      let safe = scriptSafeRawJS(text)
      let bytes = Array(safe.utf8)
      var lines: [String] = []
      var start = 0
      var i = 0
      while i < bytes.count {
        let b = bytes[i]
        if b == 0x0D {  // CR or CRLF
          lines.append(String(decoding: bytes[start..<i], as: UTF8.self))
          i += (i + 1 < bytes.count && bytes[i + 1] == 0x0A) ? 2 : 1
          start = i
        } else if b == 0x0A {  // LF
          lines.append(String(decoding: bytes[start..<i], as: UTF8.self))
          i += 1
          start = i
        } else if b == 0xE2 && i + 2 < bytes.count && bytes[i + 1] == 0x80
          && (bytes[i + 2] == 0xA8 || bytes[i + 2] == 0xA9)
        {  // U+2028 / U+2029
          lines.append(String(decoding: bytes[start..<i], as: UTF8.self))
          i += 3
          start = i
        } else {
          i += 1
        }
      }
      lines.append(String(decoding: bytes[start..<bytes.count], as: UTF8.self))
      var rendered: [String] = []
      for line in lines {
        rendered.append(stringIsEmpty(line) ? "\(ind)//" : "\(ind)// \(line)")
      }
      return stringJoin(rendered, separator: "\n")

    case .block(let statements):
      var out = StringBuffer()
      appendJSStatements(statements, indent: clampedIndent, to: &out)
      return out.build()

    case .`if`(let condition, let thenBlock, let elseBlock):
      var out = StringBuffer()
      out.append(ind)
      out.append("if (")
      out.append(condition.build())
      out.append(") {\n")
      appendJSStatements(thenBlock, indent: clampedIndent + 1, to: &out)
      out.append("\n")
      out.append(ind)
      out.append("}")
      if let elseBlock = elseBlock {
        out.append(" else {\n")
        appendJSStatements(elseBlock, indent: clampedIndent + 1, to: &out)
        out.append("\n")
        out.append(ind)
        out.append("}")
      }
      return out.build()

    case .asyncFunction(let name, let params, let body):
      let paramList = params.joinedString(separator: ", ")
      var out = StringBuffer()
      out.append(ind)
      out.append("async function ")
      out.append(name)
      out.append("(")
      out.append(paramList)
      out.append(") {\n")
      appendJSStatements(body, indent: clampedIndent + 1, to: &out)
      out.append("\n")
      out.append(ind)
      out.append("}")
      return out.build()

    case .`for`(let `init`, let condition, let increment, let body):
      var out = StringBuffer()
      out.append(ind)
      out.append("for (")
      out.append(`init`)
      out.append("; ")
      out.append(condition.build())
      out.append("; ")
      out.append(increment)
      out.append(") {\n")
      appendJSStatements(body, indent: clampedIndent + 1, to: &out)
      out.append("\n")
      out.append(ind)
      out.append("}")
      return out.build()

    case .`while`(let condition, let body):
      var out = StringBuffer()
      out.append(ind)
      out.append("while (")
      out.append(condition.build())
      out.append(") {\n")
      appendJSStatements(body, indent: clampedIndent + 1, to: &out)
      out.append("\n")
      out.append(ind)
      out.append("}")
      return out.build()

    case .tryBlock(let tryBody, let catchVar, let catchBody):
      return renderTry(
        tryBody: tryBody,
        catchVar: catchVar,
        catchBody: catchBody,
        finallyBody: nil,
        indent: clampedIndent
      )

    case .tryFinally(let tryBody, let catchVar, let catchBody, let finallyBody):
      precondition(
        catchBody != nil || finallyBody != nil,
        "JS try statement requires a catch or finally clause"
      )
      return renderTry(
        tryBody: tryBody,
        catchVar: catchVar,
        catchBody: catchBody,
        finallyBody: finallyBody,
        indent: clampedIndent
      )

    case .iife(let body):
      var out = StringBuffer()
      out.append(ind)
      out.append("(function() {\n")
      appendJSStatements(body, indent: clampedIndent + 1, to: &out)
      out.append("\n")
      out.append(ind)
      out.append("})();")
      return out.build()

    case .await(let expr):
      return "\(ind)\(JSExpression.awaitExpression(expr).render(indent: clampedIndent));"

    case .raw(let content):
      return "\(ind)\(content)"
    }
  }

  /// Renders this statement as the initializer clause of a classic `for (...; ...; ...)`
  /// header, enforcing ECMAScript's `[~In]` grammar and `[lookahead != let []`
  /// restriction while preserving declaration syntax outside parentheses.
  func renderForInitializer() -> String {
    switch self {
    case .const(let name, let value):
      let nameStr =
        if case .identifier(let n) = name.expression { n } else { name.expression.build() }
      return "const \(nameStr) = \(value.renderForInitializerAssignmentExpression(indent: 0))"
    case .constDestructure(let names, let expr):
      var nameStrs: [String] = []
      nameStrs.reserveCapacity(names.count)
      for name in names {
        if case .identifier(let n) = name.expression {
          nameStrs.append(n)
        } else {
          nameStrs.append(name.expression.build())
        }
      }
      let destructure = "{ \(nameStrs.joinedString(separator: ", ")) }"
      return "const \(destructure) = \(expr.renderForInitializerAssignmentExpression(indent: 0))"
    case .`let`(let name, let value):
      let nameStr =
        if case .identifier(let n) = name.expression { n } else { name.expression.build() }
      if let value = value {
        return "let \(nameStr) = \(value.renderForInitializerAssignmentExpression(indent: 0))"
      }
      return "let \(nameStr)"
    case .`var`(let name, let value):
      let nameStr =
        if case .identifier(let n) = name.expression { n } else { name.expression.build() }
      if let value = value {
        return "var \(nameStr) = \(value.renderForInitializerAssignmentExpression(indent: 0))"
      }
      return "var \(nameStr)"
    case .expression(let expr):
      let rendered = expr.render(indent: 0)
      if expr.containsExposedInOperator || needsForInitializerExpressionParens(rendered) {
        return "(\(rendered))"
      }
      return rendered
    default:
      let trimmedInit = stringTrim(render(indent: 0))
      return stringEndsWith(trimmedInit, ";")
        ? stringRemoveSuffix(trimmedInit, ";")
        : trimmedInit
    }
  }
}

private func renderTry(
  tryBody: [JSStatement],
  catchVar: String?,
  catchBody: [JSStatement]?,
  finallyBody: [JSStatement]?,
  indent: Int
) -> String {
  let ind = stringRepeating("  ", count: indent)
  var out = StringBuffer()
  out.append(ind)
  out.append("try {\n")
  appendJSStatements(tryBody, indent: indent + 1, to: &out)
  out.append("\n")
  out.append(ind)
  out.append("}")
  if let catchBody = catchBody {
    if let catchVar = catchVar {
      out.append(" catch (")
      out.append(catchVar)
      out.append(") {\n")
    } else {
      out.append(" catch {\n")
    }
    appendJSStatements(catchBody, indent: indent + 1, to: &out)
    out.append("\n")
    out.append(ind)
    out.append("}")
  }
  if let finallyBody = finallyBody {
    out.append(" finally {\n")
    appendJSStatements(finallyBody, indent: indent + 1, to: &out)
    out.append("\n")
    out.append(ind)
    out.append("}")
  }
  return out.build()
}

private func isASCIIJSWhitespace(_ b: UInt8) -> Bool {
  b == 0x20 || b == 0x09 || b == 0x0A || b == 0x0D || b == 0x0C || b == 0x0B
}

private func isJSIdentContinueByte(_ b: UInt8) -> Bool {
  (b >= 0x41 && b <= 0x5A)
    || (b >= 0x61 && b <= 0x7A)
    || (b >= 0x30 && b <= 0x39)
    || b == 0x5F
    || b == 0x24
}

private func startsWithKeywordToken(_ bytes: [UInt8], from start: Int, keyword: [UInt8]) -> Bool {
  guard start + keyword.count <= bytes.count else { return false }
  var i = 0
  while i < keyword.count {
    if bytes[start + i] != keyword[i] { return false }
    i += 1
  }
  let end = start + keyword.count
  if end < bytes.count && isJSIdentContinueByte(bytes[end]) {
    return false
  }
  return true
}

private func needsForInitializerExpressionParens(_ rendered: String) -> Bool {
  let bytes = Array(rendered.utf8)
  var i = 0
  while i < bytes.count && isASCIIJSWhitespace(bytes[i]) { i += 1 }
  guard i < bytes.count else { return false }
  let letKW: [UInt8] = [0x6C, 0x65, 0x74]  // "let"
  if startsWithKeywordToken(bytes, from: i, keyword: letKW) {
    var j = i + letKW.count
    while j < bytes.count && isASCIIJSWhitespace(bytes[j]) { j += 1 }
    if j < bytes.count && bytes[j] == 0x5B { return true }  // '['
  }
  return false
}

private func needsExpressionStatementParens(_ rendered: String) -> Bool {
  let bytes = Array(rendered.utf8)
  var i = 0
  while i < bytes.count && isASCIIJSWhitespace(bytes[i]) { i += 1 }
  guard i < bytes.count else { return false }
  if bytes[i] == 0x7B { return true }  // '{'
  let functionKW: [UInt8] = [0x66, 0x75, 0x6E, 0x63, 0x74, 0x69, 0x6F, 0x6E]  // "function"
  let classKW: [UInt8] = [0x63, 0x6C, 0x61, 0x73, 0x73]  // "class"
  let asyncKW: [UInt8] = [0x61, 0x73, 0x79, 0x6E, 0x63]  // "async"
  let letKW: [UInt8] = [0x6C, 0x65, 0x74]  // "let"
  if startsWithKeywordToken(bytes, from: i, keyword: functionKW) { return true }
  if startsWithKeywordToken(bytes, from: i, keyword: classKW) { return true }
  if startsWithKeywordToken(bytes, from: i, keyword: asyncKW) {
    var j = i + asyncKW.count
    while j < bytes.count && (bytes[j] == 0x20 || bytes[j] == 0x09 || bytes[j] == 0x0C || bytes[j] == 0x0B) {
      j += 1
    }
    if startsWithKeywordToken(bytes, from: j, keyword: functionKW) { return true }
  }
  if startsWithKeywordToken(bytes, from: i, keyword: letKW) {
    var j = i + letKW.count
    while j < bytes.count && isASCIIJSWhitespace(bytes[j]) { j += 1 }
    if j < bytes.count && bytes[j] == 0x5B { return true }  // '['
  }
  return false
}

// MARK: - JSStatement Helpers

/// Create const declaration (deprecated - use const.name |= value)
public func const(_ name: JSIdentifier, _ value: JSExpression) -> JSStatement {
  .const(name, value)
}

/// Create let declaration (deprecated - use let.name |= value)
public func `let`(_ name: JSIdentifier, _ value: JSExpression? = nil) -> JSStatement {
  .let(name, value)
}

/// Create var declaration (deprecated - use var.name |= value)
public func `var`(_ name: JSIdentifier, _ value: JSExpression? = nil) -> JSStatement {
  .var(name, value)
}

/// Create return statement
public func `return`(_ expr: JSExpression? = nil) -> JSStatement {
  .return(expr)
}

/// Create function
public func function(
  _ name: String, _ params: [JSIdentifier], @JSBuilder _ content: () -> [JSStatement]
) -> JSStatement {
  var paramNames: [String] = []
  for param in params {
    if case .identifier(let name) = param.expression {
      paramNames.append(name)
    } else {
      paramNames.append(param.expression.build())
    }
  }
  return .function(name, paramNames, content())
}

/// Comment
public func comment(_ text: String) -> JSStatement {
  .comment(text)
}

/// Blank line (empty comment)
public func blankLine() -> JSStatement {
  .comment("")
}

/// Convert any JSValue to an expression statement
public func expr(_ value: JSExpression) -> JSStatement {
  .expression(value)
}

// MARK: - Additional JSStatement Helpers

/// Create if statement with else block
public func `if`(
  _ condition: JSExpression, @JSBuilder thenBlock: () -> [JSStatement],
  @JSBuilder elseBlock: () -> [JSStatement]
) -> JSStatement {
  return .if(condition, thenBlock(), elseBlock())
}

/// Create if statement without else block
public func `if`(_ condition: JSExpression, @JSBuilder thenBlock: () -> [JSStatement])
  -> JSStatement
{
  return .if(condition, thenBlock(), nil)
}

/// Create async function
public func asyncFunction(
  _ name: String, _ params: [JSIdentifier], @JSBuilder _ content: () -> [JSStatement]
) -> JSStatement {
  var paramNames: [String] = []
  for param in params {
    if case .identifier(let name) = param.expression {
      paramNames.append(name)
    } else {
      paramNames.append(param.expression.build())
    }
  }
  return .asyncFunction(name, paramNames, content())
}

/// Try-catch intermediate for beautiful chaining syntax
public struct JSTryCatch {
  let tryStatements: [JSStatement]

  public func `catch`(_ catchVar: String, @JSBuilder catchBody: () -> [JSStatement]) -> JSStatement
  {
    return .tryBlock(tryStatements, catchVar, catchBody())
  }

  public func `catch`(_ catchVar: JSIdentifier, @JSBuilder catchBody: () -> [JSStatement])
    -> JSStatement
  {
    if case .identifier(let varName) = catchVar.expression {
      return .tryBlock(tryStatements, varName, catchBody())
    }
    return .tryBlock(tryStatements, catchVar.expression.build(), catchBody())
  }

  public func `catch`(@JSBuilder catchBody: () -> [JSStatement]) -> JSStatement {
    .tryBlock(tryStatements, nil, catchBody())
  }

  public func finally(@JSBuilder finallyBody: () -> [JSStatement]) -> JSStatement {
    .tryFinally(tryStatements, catchVar: nil, catchBody: nil, finallyBody: finallyBody())
  }
}

/// Create try-catch block with beautiful syntax: `try` { ... }.catch("e") { ... }
public func `try`(@JSBuilder body: () -> [JSStatement]) -> JSTryCatch {
  return JSTryCatch(tryStatements: body())
}

/// Create try-catch block (function call syntax with labeled argument)
public func `try`(
  @JSBuilder body: () -> [JSStatement], catch catchVar: String,
  @JSBuilder catchBody: () -> [JSStatement]
) -> JSStatement {
  return .tryBlock(body(), catchVar, catchBody())
}

/// Create IIFE (Immediately Invoked Function Expression)
public func iife(@JSBuilder body: () -> [JSStatement]) -> JSStatement {
  return .iife(body())
}

/// Create for loop with string syntax (deprecated - use DSL version)
public func `for`(
  _ initializer: String, _ condition: JSExpression, _ increment: String,
  @JSBuilder body: () -> [JSStatement]
) -> JSStatement {
  return .for(initializer, condition, increment, body())
}

/// Create for loop with beautiful DSL: `for`(let.i |= 0, i < count, i++) { ... }
public func `for`(
  _ initializer: JSStatement, _ condition: JSExpression, _ increment: JSExpression,
  @JSBuilder body: () -> [JSStatement]
) -> JSStatement {
  let initString = initializer.renderForInitializer()
  let incrementString = increment.render(indent: 0)
  return .for(initString, condition, incrementString, body())
}

/// Create while loop: `while`(condition) { ... }
public func `while`(_ condition: JSExpression, @JSBuilder body: () -> [JSStatement]) -> JSStatement
{
  return .while(condition, body())
}

public func constDestructure(_ names: [JSIdentifier], _ value: JSExpression) -> JSStatement {
  .constDestructure(names, value)
}

public func call(_ funcName: String, _ args: [JSExpression]) -> JSStatement {
  .expression(.call(funcName, args))
}

public func `throw`(_ expr: JSExpression) -> JSStatement {
  .`throw`(expr)
}

public func |= (lhs: JSConstDeclarator, rhs: JSExpression) -> JSStatement {
  .const(JSIdentifier(lhs.constName), rhs)
}

public func |= (lhs: JSLetDeclarator, rhs: JSExpression) -> JSStatement {
  .`let`(JSIdentifier(lhs.letName), rhs)
}

public func |= (lhs: JSVarDeclarator, rhs: JSExpression) -> JSStatement {
  .`var`(JSIdentifier(lhs.name), rhs)
}

/// Function call - statement version (for use in @JSBuilder blocks)
public func call(_ funcName: String, _ args: JSExpression...) -> JSStatement {
  .expression(.call(funcName, args))
}
