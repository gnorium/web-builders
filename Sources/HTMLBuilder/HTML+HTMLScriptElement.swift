import CSSBuilder
import DOMBuilder
import EmbeddedSwiftUtilities
import WebTypes

extension HTML {
  public class HTMLScriptElement: HTMLElement, @unchecked Sendable {
    private var rawContentNodes: [DOM.Node]

    public init(_ text: String? = nil) {
      let nodes: [DOM.Node]
      if let text = text {
        nodes = [DOM.Text(text, isRaw: true)]
      } else {
        nodes = []
      }
      self.rawContentNodes = nodes
      super.init("script") { Self.sanitizeScriptNodes(nodes, isJSON: false) }
    }

    public init(@HTMLBuilder content: () -> [DOM.Node]) {
      let nodes = content()
      self.rawContentNodes = nodes
      super.init("script") { Self.sanitizeScriptNodes(nodes, isJSON: false) }
    }

    public override func callAsFunction(@HTMLBuilder content: () -> [DOM.Node]) -> Self {
      self.rawContentNodes = content()
      refreshSanitizedChildren()
      return self
    }

    @discardableResult
    public override func addingAttribute(_ key: String, _ value: String) -> Self {
      _ = super.addingAttribute(key, value)
      if Self.isTypeAttributeName(key), !rawContentNodes.isEmpty {
        refreshSanitizedChildren()
      }
      return self
    }

    @discardableResult
    public override func removingAttribute(_ key: String) -> Self {
      _ = super.removingAttribute(key)
      if Self.isTypeAttributeName(key), !rawContentNodes.isEmpty {
        refreshSanitizedChildren()
      }
      return self
    }

    private var hasJSONType: Bool {
      var latestType: String? = nil
      for (key, value) in attributes {
        if Self.isTypeAttributeName(key) {
          latestType = value
        }
      }
      guard let latestType else { return false }
      return Self.isJSONScriptType(latestType)
    }

    private func refreshSanitizedChildren() {
      self.children = Self.sanitizeScriptNodes(rawContentNodes, isJSON: hasJSONType)
    }

    private static func asciiLower(_ byte: UInt8) -> UInt8 {
      (byte >= 0x41 && byte <= 0x5A) ? (byte + 32) : byte
    }

    private static func isASCIIWhitespace(_ byte: UInt8) -> Bool {
      byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D || byte == 0x0C
    }

    private static func isTypeAttributeName(_ key: String) -> Bool {
      let bytes = Array(key.utf8)
      guard bytes.count == 4 else { return false }
      return asciiLower(bytes[0]) == 0x74  // 't'
        && asciiLower(bytes[1]) == 0x79    // 'y'
        && asciiLower(bytes[2]) == 0x70    // 'p'
        && asciiLower(bytes[3]) == 0x65    // 'e'
    }

    private static func isJSONScriptType(_ value: String) -> Bool {
      let bytes = Array(value.utf8)
      var start = 0
      var end = bytes.count
      while start < end && isASCIIWhitespace(bytes[start]) {
        start += 1
      }
      var scan = start
      while scan < end {
        if bytes[scan] == 0x3B {  // ';'
          end = scan
          break
        }
        scan += 1
      }
      while end > start && isASCIIWhitespace(bytes[end - 1]) {
        end -= 1
      }
      guard start < end else { return false }
      var normalized: [UInt8] = []
      normalized.reserveCapacity(end - start)
      var idx = start
      while idx < end {
        normalized.append(asciiLower(bytes[idx]))
        idx += 1
      }
      let essence = String(decoding: normalized, as: UTF8.self)
      if stringEquals(essence, "application/json")
        || stringEquals(essence, "text/json")
        || stringEquals(essence, "importmap")
        || stringEquals(essence, "speculationrules")
      {
        return true
      }
      if normalized.count > 6 && stringEndsWith(essence, "+json") {
        var slashIndex = -1
        var slashCount = 0
        var k = 0
        let suffixStart = normalized.count - 5
        while k < suffixStart {
          if normalized[k] == 0x2F {  // '/'
            slashIndex = k
            slashCount += 1
          }
          k += 1
        }
        if slashCount == 1 && slashIndex > 0 && slashIndex + 1 < suffixStart {
          return true
        }
      }
      return false
    }

    private static func sanitizeScriptNodes(_ nodes: [DOM.Node], isJSON: Bool) -> [DOM.Node] {
      var out: [DOM.Node] = []
      var pending = StringBuffer()
      var hasPending = false
      func flush() {
        guard hasPending else { return }
        let raw = pending.build()
        let safe = isJSON ? scriptSafeJSON(raw) : scriptSafeRawJS(raw)
        out.append(DOM.Text(safe, isRaw: true))
        pending = StringBuffer()
        hasPending = false
      }
      func visit(_ list: [DOM.Node]) {
        for node in list {
          if let text = node as? DOM.Text {
            pending.append(text.content)
            hasPending = true
          } else if let fragment = node as? DOM.DocumentFragment {
            visit(fragment.children)
          } else {
            flush()
            out.append(node)
          }
        }
      }
      visit(nodes)
      flush()
      return out
    }

    public override init(id: Int32) {
      self.rawContentNodes = []
      super.init(id: id)
    }
  }
}

extension HTML.HTMLScriptElement {
  public func src(_ value: String) -> Self { addingAttribute("src", value) }
  public func type(_ value: String) -> Self { addingAttribute("type", value) }
  public func async(_ value: Bool = true) -> Self {
    addingBooleanAttribute("async", value)
  }
  public func `defer`(_ value: Bool = true) -> Self {
    addingBooleanAttribute("defer", value)
  }
  public func integrity(_ value: String) -> Self { addingAttribute("integrity", value) }
  public func crossorigin(_ value: String) -> Self { addingAttribute("crossorigin", value) }
  public func nomodule(_ value: Bool = true) -> Self {
    addingBooleanAttribute("nomodule", value)
  }
}

public func script(_ text: String? = nil) -> HTML.HTMLScriptElement { HTML.HTMLScriptElement(text) }
public func script(@HTMLBuilder content: () -> [DOM.Node]) -> HTML.HTMLScriptElement {
  HTML.HTMLScriptElement(content: content)
}
