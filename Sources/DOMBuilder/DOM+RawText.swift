import EmbeddedSwiftUtilities
import WebTypes

extension DOM.Element {
  /// Raw text is a property of enclosing HTML `<script>` and `<style>` elements.
  /// Foreign SVG/MathML elements use ordinary escaped character data instead.
  internal func sanitizedRawText() -> String? {
    guard Self.isRawTextTag(tag, ns: ns) else { return nil }

    var pending = StringBuffer()
    var stack: [DOM.Node] = []
    stack.reserveCapacity(children.count)
    var i = children.count - 1
    while i >= 0 {
      stack.append(children[i])
      i -= 1
    }
    while let node = stack.popLast() {
      if let fragment = node as? DOM.DocumentFragment {
        let resolved = Self.effectiveFragmentChildren(fragment)
        var j = resolved.count - 1
        while j >= 0 {
          stack.append(resolved[j])
          j -= 1
        }
      } else if let text = node as? DOM.Text {
        if let structured = text.structuredNodes {
          var j = structured.count - 1
          while j >= 0 {
            stack.append(structured[j])
            j -= 1
          }
        } else {
          pending.append(text.effectiveText)
        }
      } else if !Self.isInertInHTML(node) {
        pending.append(node.render())
      }
    }
    return Self.sanitizedRawText(tag: tag, ns: ns, attributes: attributes, body: pending.build())
  }

  internal static func isRawTextTag(_ tag: String, ns: DOM.Namespace = .html) -> Bool {
    guard case .html = ns else { return false }
    guard let first = tag.utf8.first, first == 83 || first == 115 else { return false }
    let name = asciiLowercased(tag)
    return stringEquals(name, "style") || stringEquals(name, "script")
  }

  internal static func sanitizedRawText(
    tag: String,
    ns: DOM.Namespace = .html,
    attributes: [(String, String)],
    body: String
  ) -> String? {
    guard case .html = ns else { return nil }
    guard let first = tag.utf8.first, first == 83 || first == 115 else { return nil }
    let name = asciiLowercased(tag)
    let isStyle = stringEquals(name, "style")
    guard isStyle || stringEquals(name, "script") else { return nil }
    if isStyle { return styleSafeCSS(body) }
    for (key, value) in attributes.reversed() where stringEquals(asciiLowercased(key), "type") {
      if isJSONScriptType(value) { return scriptSafeJSON(body) }
      break
    }
    return scriptSafeRawJS(body)
  }

  internal static func asciiLower(_ byte: UInt8) -> UInt8 {
    (byte >= 0x41 && byte <= 0x5A) ? (byte + 32) : byte
  }

  internal static func isASCIIWhitespace(_ byte: UInt8) -> Bool {
    byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D || byte == 0x0C
  }

  internal static func isJSONScriptType(_ value: String) -> Bool {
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
}
