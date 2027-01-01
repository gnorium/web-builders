public struct TextEncoder: JSValue {
  public init() {}

  public var expression: JSExpression {
    .new("TextEncoder", [])
  }

  public func encode(_ str: JSExpression) -> JSIdentifier {
    JSIdentifier(expression: .methodCall(expression, "encode", [str]))
  }
}
