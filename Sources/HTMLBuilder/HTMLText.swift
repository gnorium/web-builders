import DOMBuilder
import EmbeddedSwiftUtilities
import WebTypes

public class HTMLText: DOM.Text, ExpressibleByStringInterpolation {
  public enum InterpolationPart {
    case text(String)
    case node(DOM.Node)
  }

  /// Original structured interpolation components when initialized via string
  /// interpolation; `nil` for plain text or explicitly raw HTML strings.
  public let interpolationParts: [InterpolationPart]?
  private let hasInterpolatedNode: Bool

  public init(content: String, isRaw: Bool = false) {
    self.interpolationParts = nil
    self.hasInterpolatedNode = false
    super.init(content, isRaw: isRaw)
  }

  public init(parts: [InterpolationPart]) {
    self.interpolationParts = parts
    var hasNode = false
    for part in parts {
      if case .node = part {
        hasNode = true
        break
      }
    }
    self.hasInterpolatedNode = hasNode
    if hasNode {
      // Keep interpolated nodes live and structured until final serialization
      // so late mutations, enclosing whitespace rules, and active sprite
      // contexts apply consistently across HTML, live DOM, and XML.
      super.init("", isRaw: false)
    } else {
      var plain = StringBuffer()
      for part in parts {
        if case .text(let s) = part {
          plain.append(s)
        }
      }
      super.init(plain.build(), isRaw: false)
    }
  }

  public override init(id: Int32) {
    self.interpolationParts = nil
    self.hasInterpolatedNode = false
    super.init(id: id)
  }

  public required convenience init(stringLiteral value: String) {
    self.init(content: value)
  }

  public required convenience init(stringInterpolation: StringInterpolation) {
    self.init(parts: stringInterpolation.parts)
  }

  public override var structuredNodes: [DOM.Node]? {
    guard hasInterpolatedNode, let interpolationParts else { return nil }
    var nodes: [DOM.Node] = []
    nodes.reserveCapacity(interpolationParts.count)
    for part in interpolationParts {
      switch part {
      case .text(let s):
        if !stringIsEmpty(s) { nodes.append(DOM.Text(s, isRaw: false)) }
      case .node(let n):
        nodes.append(n)
      }
    }
    return nodes
  }

  /// A literal's text is escaped; a node or view interpolated into it is
  /// rendered as markup, so `"\(em("Gnorium")) is …"` reads as written.
  public struct StringInterpolation: StringInterpolationProtocol {
    var parts: [InterpolationPart] = []

    public init(literalCapacity: Int, interpolationCount: Int) {
      let clampedCount = interpolationCount <= 0 ? 0 : min(interpolationCount, 4096)
      parts.reserveCapacity(clampedCount * 2 + 1)
    }

    public mutating func appendLiteral(_ literal: String) {
      if !stringIsEmpty(literal) {
        parts.append(.text(literal))
      }
    }

    public mutating func appendInterpolation(_ node: DOM.Node) {
      parts.append(.node(node))
    }

    public mutating func appendInterpolation(_ content: some HTMLContent) {
      parts.append(.node(content.build()))
    }

    public mutating func appendInterpolation(_ text: String) {
      if !stringIsEmpty(text) {
        parts.append(.text(text))
      }
    }

    public mutating func appendInterpolation(_ number: Int) {
      parts.append(.text(intToString(number)))
    }
  }
}

/// Creates raw HTML content that is rendered without escaping
public func raw(_ content: String) -> HTMLText {
  HTMLText(content: content, isRaw: true)
}
