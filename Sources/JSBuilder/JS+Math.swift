import WebTypes

extension JS {
  /// JavaScript Math built-in namespace
  public enum Math {
    public static func min(_ args: JSExpression...) -> JSExpression {
      .call("Math.min", args)
    }

    public static func max(_ args: JSExpression...) -> JSExpression {
      .call("Math.max", args)
    }

    public static func ceil(_ value: JSExpression) -> JSExpression {
      .call("Math.ceil", [value])
    }

    public static func floor(_ value: JSExpression) -> JSExpression {
      .call("Math.floor", [value])
    }
  }
}
