public struct TextDecoder: JSValue {
  public init() {}

  public var expression: JSExpression {
    .new("TextDecoder", [])
  }

  public func decode(_ bytes: JSExpression) -> JSIdentifier {
    JSIdentifier(expression: .methodCall(expression, "decode", [bytes]))
  }
}
