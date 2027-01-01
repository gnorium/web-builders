import EmbeddedSwiftUtilities

public protocol JSContent: Sendable {
  /// Returns the structured JSStatement representation of the content.
  func render() -> JSStatement

  /// Returns the buildd string representation of the content.
  func render(indent: Int) -> String
}

extension JSContent {
  public func build() -> String { render(indent: 0) }
}

internal func appendJSStatements(
  _ statements: [JSStatement],
  indent: Int,
  to out: inout StringBuffer
) {
  for (index, item) in statements.enumerated() {
    if index > 0 {
      out.append("\n")
    }
    out.append(item.render(indent: indent))
  }
}

extension [JSStatement]: JSContent {
  public func render() -> JSStatement {
    .block(self)
  }

  public func render(indent: Int = 0) -> String {
    var out = StringBuffer()
    appendJSStatements(self, indent: indent, to: &out)
    return out.build()
  }
}
