import CSSOMBuilder
import EmbeddedSwiftUtilities
import WebTypes

/// How a nested selector meets its parent.
///
/// One decision with three answers, and getting it wrong is silent: the rule
/// still compiles, still emits, and simply never matches anything.
///
/// - `attached`    `&[data-x]`  —THIS element carrying that attribute.
/// - `descendant`  `& [data-x]` —something inside it.
/// - combinator    `& > [data-x]`—its child, or an adjacent or later sibling.
///
/// `attached` is the odd one: joinSelectors glues a child beginning with `[`,
/// `:`, `>`, `+`, `~` or a space straight onto the parent, so for those an
/// explicit `&` is redundant and a leading space cannot survive—it is trimmed
/// and then glued anyway. That gluing is right for `selector()` and exactly
/// wrong everywhere else, which is why the other two spell the `&` out.
private func join(_ selector: String, attached: Bool, combinator: String) -> String {
  if attached {
    if stringStartsWith(selector, "[") || stringStartsWith(selector, ":") { return selector }
    return " \(selector)"
  }
  if stringIsEmpty(combinator) { return "& \(selector)" }
  return "& \(combinator) \(selector)"
}

#if CLIENT
  @inlinable public func selector(_ sel: String, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule {
    if CSSOM.isBareSelfSelector(sel) {
      return CSSOM.CSSStyleRule(stringTrim(sel), style: content())
    }
    return .clientIgnored
  }
  @_disfavoredOverload @inlinable public func selector(_ s1: String, _ s2: String, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule { .clientIgnored }
  @_disfavoredOverload @inlinable public func selector(_ s1: String, _ s2: String, _ s3: String, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule { .clientIgnored }
  @_disfavoredOverload @inlinable public func selector(_ s1: String, _ s2: String, _ s3: String, _ s4: String, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule { .clientIgnored }
  @_disfavoredOverload @inlinable public func selector(_ s1: String, _ s2: String, _ s3: String, _ s4: String, _ s5: String, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule { .clientIgnored }
  @_disfavoredOverload @inlinable public func selector(_ s1: String, _ s2: String, _ s3: String, _ s4: String, _ s5: String, _ s6: String, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule { .clientIgnored }
  @_disfavoredOverload @inlinable public func selector(_ s1: String, _ s2: String, _ s3: String, _ s4: String, _ s5: String, _ s6: String, _ s7: String, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule { .clientIgnored }
  @_disfavoredOverload @inlinable public func selector(_ s1: String, _ s2: String, _ s3: String, _ s4: String, _ s5: String, _ s6: String, _ s7: String, _ s8: String, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule { .clientIgnored }
  @_disfavoredOverload @inlinable public func selector(_ s1: String, _ s2: String, _ s3: String, _ s4: String, _ s5: String, _ s6: String, _ s7: String, _ s8: String, _ s9: String, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule { .clientIgnored }
  @_disfavoredOverload @inlinable public func selector(_ s1: String, _ s2: String, _ s3: String, _ s4: String, _ s5: String, _ s6: String, _ s7: String, _ s8: String, _ s9: String, _ s10: String, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule { .clientIgnored }
  @_disfavoredOverload @inlinable public func selector(_ t1: HTML.TagName, _ t2: HTML.TagName, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule { .clientIgnored }
  @_disfavoredOverload @inlinable public func selector(_ t1: HTML.TagName, _ t2: HTML.TagName, _ t3: HTML.TagName, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule { .clientIgnored }
  @_disfavoredOverload @inlinable public func selector(_ t1: HTML.TagName, _ t2: HTML.TagName, _ t3: HTML.TagName, _ t4: HTML.TagName, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule { .clientIgnored }
  @_disfavoredOverload @inlinable public func selector(_ t1: HTML.TagName, _ t2: HTML.TagName, _ t3: HTML.TagName, _ t4: HTML.TagName, _ t5: HTML.TagName, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule { .clientIgnored }
  @_disfavoredOverload @inlinable public func selector(_ t1: HTML.TagName, _ t2: HTML.TagName, _ t3: HTML.TagName, _ t4: HTML.TagName, _ t5: HTML.TagName, _ t6: HTML.TagName, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule { .clientIgnored }
  @_disfavoredOverload @inlinable public func selector(_ t1: HTML.TagName, _ t2: HTML.TagName, _ t3: HTML.TagName, _ t4: HTML.TagName, _ t5: HTML.TagName, _ t6: HTML.TagName, _ t7: HTML.TagName, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule { .clientIgnored }
  @_disfavoredOverload @inlinable public func selector(_ t1: HTML.TagName, _ t2: HTML.TagName, _ t3: HTML.TagName, _ t4: HTML.TagName, _ t5: HTML.TagName, _ t6: HTML.TagName, _ t7: HTML.TagName, _ t8: HTML.TagName, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule { .clientIgnored }
  @_disfavoredOverload @inlinable public func selector(_ t1: HTML.TagName, _ t2: HTML.TagName, _ t3: HTML.TagName, _ t4: HTML.TagName, _ t5: HTML.TagName, _ t6: HTML.TagName, _ t7: HTML.TagName, _ t8: HTML.TagName, _ t9: HTML.TagName, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule { .clientIgnored }
  @_disfavoredOverload @inlinable public func selector(_ t1: HTML.TagName, _ t2: HTML.TagName, _ t3: HTML.TagName, _ t4: HTML.TagName, _ t5: HTML.TagName, _ t6: HTML.TagName, _ t7: HTML.TagName, _ t8: HTML.TagName, _ t9: HTML.TagName, _ t10: HTML.TagName, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule { .clientIgnored }
#else
// MARK: - Selector Overloads (String)

public func selector(_ sel: String, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule {
  CSSOM.CSSStyleRule(sel, style: content())
}

@_disfavoredOverload
public func selector(_ s1: String, _ s2: String, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule {
  CSSOM.CSSStyleRule("\(join(s1, attached: true, combinator: "")),\(join(s2, attached: true, combinator: ""))", style: content())
}

@_disfavoredOverload
public func selector(_ s1: String, _ s2: String, _ s3: String, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule {
  CSSOM.CSSStyleRule("\(join(s1, attached: true, combinator: "")),\(join(s2, attached: true, combinator: "")),\(join(s3, attached: true, combinator: ""))", style: content())
}

@_disfavoredOverload
public func selector(_ s1: String, _ s2: String, _ s3: String, _ s4: String, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule {
  CSSOM.CSSStyleRule("\(join(s1, attached: true, combinator: "")),\(join(s2, attached: true, combinator: "")),\(join(s3, attached: true, combinator: "")),\(join(s4, attached: true, combinator: ""))", style: content())
}

@_disfavoredOverload
public func selector(_ s1: String, _ s2: String, _ s3: String, _ s4: String, _ s5: String, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule {
  CSSOM.CSSStyleRule("\(join(s1, attached: true, combinator: "")),\(join(s2, attached: true, combinator: "")),\(join(s3, attached: true, combinator: "")),\(join(s4, attached: true, combinator: "")),\(join(s5, attached: true, combinator: ""))", style: content())
}

@_disfavoredOverload
public func selector(_ s1: String, _ s2: String, _ s3: String, _ s4: String, _ s5: String, _ s6: String, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule {
  CSSOM.CSSStyleRule("\(join(s1, attached: true, combinator: "")),\(join(s2, attached: true, combinator: "")),\(join(s3, attached: true, combinator: "")),\(join(s4, attached: true, combinator: "")),\(join(s5, attached: true, combinator: "")),\(join(s6, attached: true, combinator: ""))", style: content())
}

@_disfavoredOverload
public func selector(_ s1: String, _ s2: String, _ s3: String, _ s4: String, _ s5: String, _ s6: String, _ s7: String, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule {
  CSSOM.CSSStyleRule("\(join(s1, attached: true, combinator: "")),\(join(s2, attached: true, combinator: "")),\(join(s3, attached: true, combinator: "")),\(join(s4, attached: true, combinator: "")),\(join(s5, attached: true, combinator: "")),\(join(s6, attached: true, combinator: "")),\(join(s7, attached: true, combinator: ""))", style: content())
}

@_disfavoredOverload
public func selector(_ s1: String, _ s2: String, _ s3: String, _ s4: String, _ s5: String, _ s6: String, _ s7: String, _ s8: String, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule {
  CSSOM.CSSStyleRule("\(join(s1, attached: true, combinator: "")),\(join(s2, attached: true, combinator: "")),\(join(s3, attached: true, combinator: "")),\(join(s4, attached: true, combinator: "")),\(join(s5, attached: true, combinator: "")),\(join(s6, attached: true, combinator: "")),\(join(s7, attached: true, combinator: "")),\(join(s8, attached: true, combinator: ""))", style: content())
}

@_disfavoredOverload
public func selector(_ s1: String, _ s2: String, _ s3: String, _ s4: String, _ s5: String, _ s6: String, _ s7: String, _ s8: String, _ s9: String, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule {
  CSSOM.CSSStyleRule("\(join(s1, attached: true, combinator: "")),\(join(s2, attached: true, combinator: "")),\(join(s3, attached: true, combinator: "")),\(join(s4, attached: true, combinator: "")),\(join(s5, attached: true, combinator: "")),\(join(s6, attached: true, combinator: "")),\(join(s7, attached: true, combinator: "")),\(join(s8, attached: true, combinator: "")),\(join(s9, attached: true, combinator: ""))", style: content())
}

@_disfavoredOverload
public func selector(_ s1: String, _ s2: String, _ s3: String, _ s4: String, _ s5: String, _ s6: String, _ s7: String, _ s8: String, _ s9: String, _ s10: String, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule {
  CSSOM.CSSStyleRule("\(join(s1, attached: true, combinator: "")),\(join(s2, attached: true, combinator: "")),\(join(s3, attached: true, combinator: "")),\(join(s4, attached: true, combinator: "")),\(join(s5, attached: true, combinator: "")),\(join(s6, attached: true, combinator: "")),\(join(s7, attached: true, combinator: "")),\(join(s8, attached: true, combinator: "")),\(join(s9, attached: true, combinator: "")),\(join(s10, attached: true, combinator: ""))", style: content())
}

// MARK: - Selector Overloads (TagName)

@_disfavoredOverload
public func selector(_ t1: HTML.TagName, _ t2: HTML.TagName, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule {
  CSSOM.CSSStyleRule("\(t1.value), \(t2.value)", style: content())
}

@_disfavoredOverload
public func selector(_ t1: HTML.TagName, _ t2: HTML.TagName, _ t3: HTML.TagName, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule {
  CSSOM.CSSStyleRule("\(t1.value), \(t2.value), \(t3.value)", style: content())
}

@_disfavoredOverload
public func selector(_ t1: HTML.TagName, _ t2: HTML.TagName, _ t3: HTML.TagName, _ t4: HTML.TagName, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule {
  CSSOM.CSSStyleRule("\(t1.value), \(t2.value), \(t3.value), \(t4.value)", style: content())
}

@_disfavoredOverload
public func selector(_ t1: HTML.TagName, _ t2: HTML.TagName, _ t3: HTML.TagName, _ t4: HTML.TagName, _ t5: HTML.TagName, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule {
  CSSOM.CSSStyleRule("\(t1.value), \(t2.value), \(t3.value), \(t4.value), \(t5.value)", style: content())
}

@_disfavoredOverload
public func selector(_ t1: HTML.TagName, _ t2: HTML.TagName, _ t3: HTML.TagName, _ t4: HTML.TagName, _ t5: HTML.TagName, _ t6: HTML.TagName, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule {
  CSSOM.CSSStyleRule("\(t1.value), \(t2.value), \(t3.value), \(t4.value), \(t5.value), \(t6.value)", style: content())
}

@_disfavoredOverload
public func selector(_ t1: HTML.TagName, _ t2: HTML.TagName, _ t3: HTML.TagName, _ t4: HTML.TagName, _ t5: HTML.TagName, _ t6: HTML.TagName, _ t7: HTML.TagName, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule {
  CSSOM.CSSStyleRule("\(t1.value), \(t2.value), \(t3.value), \(t4.value), \(t5.value), \(t6.value), \(t7.value)", style: content())
}

@_disfavoredOverload
public func selector(_ t1: HTML.TagName, _ t2: HTML.TagName, _ t3: HTML.TagName, _ t4: HTML.TagName, _ t5: HTML.TagName, _ t6: HTML.TagName, _ t7: HTML.TagName, _ t8: HTML.TagName, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule {
  CSSOM.CSSStyleRule("\(t1.value), \(t2.value), \(t3.value), \(t4.value), \(t5.value), \(t6.value), \(t7.value), \(t8.value)", style: content())
}

@_disfavoredOverload
public func selector(_ t1: HTML.TagName, _ t2: HTML.TagName, _ t3: HTML.TagName, _ t4: HTML.TagName, _ t5: HTML.TagName, _ t6: HTML.TagName, _ t7: HTML.TagName, _ t8: HTML.TagName, _ t9: HTML.TagName, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule {
  CSSOM.CSSStyleRule("\(t1.value), \(t2.value), \(t3.value), \(t4.value), \(t5.value), \(t6.value), \(t7.value), \(t8.value), \(t9.value)", style: content())
}

@_disfavoredOverload
public func selector(_ t1: HTML.TagName, _ t2: HTML.TagName, _ t3: HTML.TagName, _ t4: HTML.TagName, _ t5: HTML.TagName, _ t6: HTML.TagName, _ t7: HTML.TagName, _ t8: HTML.TagName, _ t9: HTML.TagName, _ t10: HTML.TagName, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule {
  CSSOM.CSSStyleRule("\(t1.value), \(t2.value), \(t3.value), \(t4.value), \(t5.value), \(t6.value), \(t7.value), \(t8.value), \(t9.value), \(t10.value)", style: content())
}
#endif

// MARK: - Attribute Selectors

private func hexDigitLower(_ nibble: UInt8) -> UInt8 {
  nibble < 10 ? (0x30 + nibble) : (0x61 + nibble - 10)
}

private func appendCSSIdentEscapeByte(_ byte: UInt8, to buffer: inout [UInt8]) {
  buffer.append(0x5C)  // '\'
  let hi = byte >> 4
  let lo = byte & 0x0F
  if hi > 0 { buffer.append(hexDigitLower(hi)) }
  buffer.append(hexDigitLower(lo))
  buffer.append(0x20)
}

private func isCSSIdentStart(_ byte: UInt8) -> Bool {
  (byte >= 0x41 && byte <= 0x5A) || (byte >= 0x61 && byte <= 0x7A)
    || byte == 0x5F || byte >= 0x80
}

private func isCSSIdentChar(_ byte: UInt8) -> Bool {
  isCSSIdentStart(byte) || (byte >= 0x30 && byte <= 0x39) || byte == 0x2D
}

/// Serializes a raw CSS identifier as a single `<ident-token>` so punctuation,
/// whitespace, control characters, `<`, or leading digits never split or corrupt tokens.
internal func escapeCSSIdent(_ name: String) -> String {
  let bytes = Array(name.utf8)
  guard !bytes.isEmpty else { return "" }
  var buffer: [UInt8] = []
  buffer.reserveCapacity(bytes.count)
  for i in 0..<bytes.count {
    let byte = bytes[i]
    if byte == 0x00 {
      buffer.append(contentsOf: [0x5C, 0x66, 0x66, 0x66, 0x64, 0x20])
    } else if (byte >= 0x01 && byte <= 0x1F) || byte == 0x7F || byte == 0x3C {
      appendCSSIdentEscapeByte(byte, to: &buffer)
    } else if i == 0 && byte >= 0x30 && byte <= 0x39 {
      appendCSSIdentEscapeByte(byte, to: &buffer)
    } else if i == 1 && bytes[0] == 0x2D && byte >= 0x30 && byte <= 0x39 {
      appendCSSIdentEscapeByte(byte, to: &buffer)
    } else if i == 0 && byte == 0x2D && bytes.count == 1 {
      buffer.append(0x5C)
      buffer.append(0x2D)
    } else if isCSSIdentChar(byte) {
      buffer.append(byte)
    } else {
      buffer.append(0x5C)
      buffer.append(byte)
    }
  }
  return String(decoding: buffer, as: UTF8.self)
}

private func cssHexValue(_ byte: UInt8) -> UInt32? {
  if byte >= 0x30 && byte <= 0x39 { return UInt32(byte - 0x30) }
  if byte >= 0x41 && byte <= 0x46 { return UInt32(byte - 0x41 + 10) }
  if byte >= 0x61 && byte <= 0x66 { return UInt32(byte - 0x61 + 10) }
  return nil
}

private func appendCodePointUTF8(_ rawCodePoint: UInt32, to buffer: inout [UInt8]) {
  let cp: UInt32 =
    (rawCodePoint == 0 || rawCodePoint > 0x10FFFF
      || (rawCodePoint >= 0xD800 && rawCodePoint <= 0xDFFF))
    ? 0xFFFD : rawCodePoint
  if cp < 0x80 {
    buffer.append(UInt8(cp))
  } else if cp < 0x800 {
    buffer.append(UInt8(0xC0 | (cp >> 6)))
    buffer.append(UInt8(0x80 | (cp & 0x3F)))
  } else if cp < 0x10000 {
    buffer.append(UInt8(0xE0 | (cp >> 12)))
    buffer.append(UInt8(0x80 | ((cp >> 6) & 0x3F)))
    buffer.append(UInt8(0x80 | (cp & 0x3F)))
  } else {
    buffer.append(UInt8(0xF0 | (cp >> 18)))
    buffer.append(UInt8(0x80 | ((cp >> 12) & 0x3F)))
    buffer.append(UInt8(0x80 | ((cp >> 6) & 0x3F)))
    buffer.append(UInt8(0x80 | (cp & 0x3F)))
  }
}

/// Decodes CSS Syntax Level 3 backslash escapes inside an identifier token,
/// including 1–6 hexadecimal digit escapes and their optional single trailing
/// whitespace terminator (treating CRLF as one whitespace).
internal func decodeCSSIdent(_ text: String) -> String {
  let bytes = Array(text.utf8)
  guard !bytes.isEmpty else { return "" }
  var out: [UInt8] = []
  out.reserveCapacity(bytes.count)
  var i = 0
  while i < bytes.count {
    let b = bytes[i]
    if b != 0x5C {
      out.append(b)
      i += 1
      continue
    }
    i += 1
    guard i < bytes.count else {
      appendCodePointUTF8(0xFFFD, to: &out)
      break
    }
    if let firstNibble = cssHexValue(bytes[i]) {
      var value = firstNibble
      var hexCount = 1
      i += 1
      while i < bytes.count && hexCount < 6, let nibble = cssHexValue(bytes[i]) {
        value = (value << 4) | nibble
        hexCount += 1
        i += 1
      }
      if i < bytes.count {
        let ws = bytes[i]
        if ws == 0x0D && i + 1 < bytes.count && bytes[i + 1] == 0x0A {
          i += 2
        } else if ws == 0x20 || ws == 0x09 || ws == 0x0A || ws == 0x0C || ws == 0x0D {
          i += 1
        }
      }
      appendCodePointUTF8(value, to: &out)
      continue
    }
    out.append(bytes[i])
    i += 1
    while i < bytes.count && (bytes[i] & 0xC0) == 0x80 {
      out.append(bytes[i])
      i += 1
    }
  }
  return String(decoding: out, as: UTF8.self)
}

/// Extracts the balanced interior of a single functional pseudo-class or
/// pseudo-element token starting with `prefix` (ending in `(`) whose matching
/// `)` is the final byte of `rawValue`.
internal func extractBalancedFunctionalArgument(
  _ rawValue: String,
  prefix: StaticString
) -> String? {
  guard stringStartsWith(rawValue, prefix) else { return nil }
  let bytes = Array(rawValue.utf8)
  let start = prefix.utf8CodeUnitCount
  guard start < bytes.count else { return nil }
  var parenDepth = 1
  var bracketDepth = 0
  var quote: UInt8 = 0
  var inComment = false
  var i = start
  while i < bytes.count {
    let b = bytes[i]
    if inComment {
      if b == 0x2A && i + 1 < bytes.count && bytes[i + 1] == 0x2F {
        inComment = false
        i += 2
        continue
      }
      i += 1
      continue
    }
    if quote != 0 {
      if b == 0x5C {
        if i + 1 < bytes.count && bytes[i + 1] == 0x0D && i + 2 < bytes.count
          && bytes[i + 2] == 0x0A
        {
          i += 3
        } else if i + 1 < bytes.count
          && (bytes[i + 1] == 0x0A || bytes[i + 1] == 0x0D || bytes[i + 1] == 0x0C)
        {
          i += 2
        } else {
          i = CSSOM.advanceCSSEscape(bytes, from: i)
        }
        continue
      }
      if b == quote { quote = 0 }
      i += 1
      continue
    }
    if b == 0x2F && i + 1 < bytes.count && bytes[i + 1] == 0x2A {
      inComment = true
      i += 2
      continue
    }
    if b == 0x5C {
      i = CSSOM.advanceCSSEscape(bytes, from: i)
      continue
    }
    if b == 0x22 || b == 0x27 {
      quote = b
      i += 1
      continue
    }
    if b == 0x5B {
      bracketDepth += 1
      i += 1
      continue
    }
    if b == 0x5D {
      if bracketDepth == 0 { return nil }
      bracketDepth -= 1
      i += 1
      continue
    }
    if b == 0x28 {
      parenDepth += 1
      i += 1
      continue
    }
    if b == 0x29 {
      parenDepth -= 1
      if parenDepth == 0 {
        guard i == bytes.count - 1 && bracketDepth == 0 else { return nil }
        return String(decoding: bytes[start..<i], as: UTF8.self)
      }
      i += 1
      continue
    }
    i += 1
  }
  return nil
}

private func isReservedCounterName(_ name: String) -> Bool {
  isASCIILowerEqual(name, "none")
    || isASCIILowerEqual(name, "initial")
    || isASCIILowerEqual(name, "inherit")
    || isASCIILowerEqual(name, "unset")
    || isASCIILowerEqual(name, "revert")
    || isASCIILowerEqual(name, "revert-layer")
}

/// Validates a CSS `<counter-name>` (non-empty and not a reserved keyword)
/// and serializes it once as an escaped `<ident-token>`.
internal func validateAndEscapeCounterName(_ name: String) -> String {
  precondition(!stringIsEmpty(name), "CSS counter name must not be empty")
  precondition(!isReservedCounterName(name), "CSS counter name must not be a reserved keyword")
  return escapeCSSIdent(name)
}

private func escapeAttributeIdent(_ name: String) -> String {
  escapeCSSIdent(name)
}

private func isASCIILowerEqual(_ name: String, _ lowerTarget: StaticString) -> Bool {
  let bytes = Array(name.utf8)
  var lowered: [UInt8] = []
  lowered.reserveCapacity(bytes.count)
  for byte in bytes {
    lowered.append((byte >= 0x41 && byte <= 0x5A) ? (byte &+ 0x20) : byte)
  }
  return stringEquals(String(decoding: lowered, as: UTF8.self), lowerTarget)
}

public func attribute(_ name: String) -> String { "[\(escapeAttributeIdent(name))]" }
public func attribute(_ name: HTMLAttributeName) -> String { "[\(name.rawValue)]" }
public func attribute(_ name: String, _ value: String) -> String {
  "[\(escapeAttributeIdent(name))=\"\(cssEscapeString(value))\"]"
}
public func attribute(_ name: String, _ value: Bool) -> String {
  let escaped = escapeAttributeIdent(name)
  if HTMLAttributeName.isHTMLBooleanAttribute(name) {
    return value ? "[\(escaped)]" : ":not([\(escaped)])"
  }
  if isASCIILowerEqual(name, "translate") {
    return "[\(escaped)=\"\(value ? "yes" : "no")\"]"
  }
  return "[\(escaped)=\"\(value ? "true" : "false")\"]"
}
public func attribute(_ name: HTMLAttributeName, _ value: Bool) -> String {
  if name.isBooleanAttribute {
    return value ? "[\(name.rawValue)]" : ":not([\(name.rawValue)])"
  }
  if stringEquals(name.rawValue, "translate") {
    return "[\(name.rawValue)=\"\(value ? "yes" : "no")\"]"
  }
  return "[\(name.rawValue)=\"\(value ? "true" : "false")\"]"
}
public func attribute(_ name: HTMLAttributeName, _ value: String) -> String {
  "[\(name.rawValue)=\"\(cssEscapeString(value))\"]"
}
public func attribute(_ name: String, _ value: CSS.ColorScheme) -> String {
  "[\(escapeAttributeIdent(name))=\"\(value.rawValue)\"]"
}

#if CLIENT
  @inlinable public func attribute(_ selector: String, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule { .clientIgnored }
  @inlinable public func attribute(_ name: HTMLAttributeName, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule { .clientIgnored }
  @inlinable public func attribute(_ name: String, _ value: String, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule { .clientIgnored }
  @inlinable public func attribute(_ name: HTMLAttributeName, _ value: String, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule { .clientIgnored }
  @inlinable public func attribute(_ name: HTMLAttributeName, _ value: Bool, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule { .clientIgnored }
  @inlinable public func attribute(_ selector: String, _ pseudoClass: CSS.PseudoClass, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule { .clientIgnored }
  @inlinable public func attribute(_ pseudoClass: CSS.PseudoClass, _ selector: String, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule { .clientIgnored }
  @inlinable public func attribute(_ pseudoClass: CSS.PseudoClass, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule { .clientIgnored }
  @inlinable public func attribute(_ selector: String, _ p1: CSS.PseudoClass, _ p2: CSS.PseudoClass, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule { .clientIgnored }
  @inlinable public func attribute(_ selector: String, _ p1: CSS.PseudoClass, _ p2: CSS.PseudoClass, _ p3: CSS.PseudoClass, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule { .clientIgnored }
  @inlinable public func attribute(_ selector: String, _ pseudoClass: CSS.PseudoClass, _ combinator: String, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule { .clientIgnored }
  @inlinable public func attribute(_ selector: String, _ pseudoClass: CSS.PseudoClass, _ c1: String, _ c2: String, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule { .clientIgnored }
#else
public func attribute(_ selector: String, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule {
  CSSOM.CSSStyleRule(selector, style: content())
}

public func attribute(_ name: HTMLAttributeName, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule {
  CSSOM.CSSStyleRule("[\(name.rawValue)]", style: content())
}

public func attribute(
  _ name: String, _ value: String, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration
) -> CSSOM.CSSStyleRule {
  CSSOM.CSSStyleRule("[\(escapeAttributeIdent(name))=\"\(cssEscapeString(value))\"]", style: content())
}

public func attribute(
  _ name: HTMLAttributeName, _ value: String, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration
) -> CSSOM.CSSStyleRule {
  CSSOM.CSSStyleRule("[\(name.rawValue)=\"\(cssEscapeString(value))\"]", style: content())
}

public func attribute(
  _ name: HTMLAttributeName, _ value: Bool, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration
) -> CSSOM.CSSStyleRule {
  CSSOM.CSSStyleRule(attribute(name, value), style: content())
}

public func attribute(_ selector: String, _ pseudoClass: CSS.PseudoClass, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule {
  CSSOM.CSSStyleRule("[\(escapeAttributeIdent(selector))]\(pseudoClass.rawValue)", style: content())
}

public func attribute(_ pseudoClass: CSS.PseudoClass, _ selector: String, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule {
  CSSOM.CSSStyleRule("[\(escapeAttributeIdent(selector))]\(pseudoClass.rawValue)", style: content())
}

public func attribute(_ pseudoClass: CSS.PseudoClass, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule {
  CSSOM.CSSStyleRule(pseudoClass.rawValue, style: content())
}

public func attribute(_ selector: String, _ p1: CSS.PseudoClass, _ p2: CSS.PseudoClass, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule {
  CSSOM.CSSStyleRule("[\(escapeAttributeIdent(selector))]\(p1.rawValue)\(p2.rawValue)", style: content())
}

public func attribute(_ selector: String, _ p1: CSS.PseudoClass, _ p2: CSS.PseudoClass, _ p3: CSS.PseudoClass, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule {
  CSSOM.CSSStyleRule("[\(escapeAttributeIdent(selector))]\(p1.rawValue)\(p2.rawValue)\(p3.rawValue)", style: content())
}

public func attribute(_ selector: String, _ pseudoClass: CSS.PseudoClass, _ combinator: String, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule {
  CSSOM.CSSStyleRule("[\(escapeAttributeIdent(selector))]\(pseudoClass.rawValue)\(combinator)", style: content())
}

public func attribute(_ selector: String, _ pseudoClass: CSS.PseudoClass, _ c1: String, _ c2: String, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule {
  CSSOM.CSSStyleRule("[\(escapeAttributeIdent(selector))]\(pseudoClass.rawValue)\(c1)\(c2)", style: content())
}
#endif

public func ariaPressed(_ value: Bool) -> String { "aria-pressed=\"\(value ? "true" : "false")\"" }

#if CLIENT
  @inlinable public func descendant(_ selector: String, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule { .clientIgnored }
  @inlinable public func descendant(_ s1: String, _ s2: String, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule { .clientIgnored }
  @inlinable public func descendant(_ s1: String, _ s2: String, _ s3: String, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule { .clientIgnored }
  @inlinable public func descendant(_ s1: String, _ s2: String, _ s3: String, _ s4: String, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule { .clientIgnored }
  @inlinable public func descendant(_ s1: String, _ s2: String, _ s3: String, _ s4: String, _ s5: String, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule { .clientIgnored }
  @inlinable public func descendant(_ s1: String, _ s2: String, _ s3: String, _ s4: String, _ s5: String, _ s6: String, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule { .clientIgnored }
  @inlinable public func descendant(_ s1: String, _ s2: String, _ s3: String, _ s4: String, _ s5: String, _ s6: String, _ s7: String, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule { .clientIgnored }
  @inlinable public func descendant(_ s1: String, _ s2: String, _ s3: String, _ s4: String, _ s5: String, _ s6: String, _ s7: String, _ s8: String, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule { .clientIgnored }
  @inlinable public func descendant(_ s1: String, _ s2: String, _ s3: String, _ s4: String, _ s5: String, _ s6: String, _ s7: String, _ s8: String, _ s9: String, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule { .clientIgnored }
  @inlinable public func descendant(_ s1: String, _ s2: String, _ s3: String, _ s4: String, _ s5: String, _ s6: String, _ s7: String, _ s8: String, _ s9: String, _ s10: String, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule { .clientIgnored }
  @inlinable public func child(_ selector: String, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule { .clientIgnored }
  @inlinable public func child(_ s1: String, _ s2: String, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule { .clientIgnored }
  @inlinable public func child(_ s1: String, _ s2: String, _ s3: String, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule { .clientIgnored }
  @inlinable public func nextSibling(_ selector: String, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule { .clientIgnored }
  @inlinable public func nextSibling(_ s1: String, _ s2: String, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule { .clientIgnored }
  @inlinable public func nextSibling(_ s1: String, _ s2: String, _ s3: String, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule { .clientIgnored }
  @inlinable public func subsequentSibling(_ selector: String, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule { .clientIgnored }
  @inlinable public func subsequentSibling(_ s1: String, _ s2: String, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule { .clientIgnored }
  @inlinable public func subsequentSibling(_ s1: String, _ s2: String, _ s3: String, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule { .clientIgnored }
#else
// MARK: - Combinator Selectors

private func combineSelectorChain(_ segments: [String], combinator: String) -> String {
  let separator = stringIsEmpty(combinator) ? " " : " \(combinator) "
  var chains: [String] = ["&"]
  var sawSegment = false
  for segment in segments {
    var alternatives: [String] = []
    for raw in CSSOM.splitSelectorList(segment) {
      let trimmed = CSSOM.trimASCIIWhitespace(raw)
      if !stringIsEmpty(trimmed) {
        alternatives.append(trimmed)
      }
    }
    guard !alternatives.isEmpty else { continue }
    sawSegment = true
    var next: [String] = []
    next.reserveCapacity(chains.count * alternatives.count)
    for prefix in chains {
      for alt in alternatives {
        next.append("\(prefix)\(separator)\(alt)")
      }
    }
    chains = next
  }
  return sawSegment ? stringJoin(chains, separator: ", ") : ""
}

public func descendant(_ selector: String, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule {
  CSSOM.CSSStyleRule(combineSelectorChain([selector], combinator: ""), style: content())
}

public func descendant(_ s1: String, _ s2: String, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule {
  CSSOM.CSSStyleRule(combineSelectorChain([s1, s2], combinator: ""), style: content())
}

public func descendant(_ s1: String, _ s2: String, _ s3: String, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule {
  CSSOM.CSSStyleRule(combineSelectorChain([s1, s2, s3], combinator: ""), style: content())
}

public func descendant(_ s1: String, _ s2: String, _ s3: String, _ s4: String, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule {
  CSSOM.CSSStyleRule(combineSelectorChain([s1, s2, s3, s4], combinator: ""), style: content())
}

public func descendant(_ s1: String, _ s2: String, _ s3: String, _ s4: String, _ s5: String, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule {
  CSSOM.CSSStyleRule(combineSelectorChain([s1, s2, s3, s4, s5], combinator: ""), style: content())
}

public func descendant(_ s1: String, _ s2: String, _ s3: String, _ s4: String, _ s5: String, _ s6: String, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule {
  CSSOM.CSSStyleRule(combineSelectorChain([s1, s2, s3, s4, s5, s6], combinator: ""), style: content())
}

public func descendant(_ s1: String, _ s2: String, _ s3: String, _ s4: String, _ s5: String, _ s6: String, _ s7: String, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule {
  CSSOM.CSSStyleRule(combineSelectorChain([s1, s2, s3, s4, s5, s6, s7], combinator: ""), style: content())
}

public func descendant(_ s1: String, _ s2: String, _ s3: String, _ s4: String, _ s5: String, _ s6: String, _ s7: String, _ s8: String, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule {
  CSSOM.CSSStyleRule(combineSelectorChain([s1, s2, s3, s4, s5, s6, s7, s8], combinator: ""), style: content())
}

public func descendant(_ s1: String, _ s2: String, _ s3: String, _ s4: String, _ s5: String, _ s6: String, _ s7: String, _ s8: String, _ s9: String, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule {
  CSSOM.CSSStyleRule(combineSelectorChain([s1, s2, s3, s4, s5, s6, s7, s8, s9], combinator: ""), style: content())
}

public func descendant(_ s1: String, _ s2: String, _ s3: String, _ s4: String, _ s5: String, _ s6: String, _ s7: String, _ s8: String, _ s9: String, _ s10: String, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule {
  CSSOM.CSSStyleRule(combineSelectorChain([s1, s2, s3, s4, s5, s6, s7, s8, s9, s10], combinator: ""), style: content())
}

public func child(_ selector: String, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule {
  CSSOM.CSSStyleRule(combineSelectorChain([selector], combinator: ">"), style: content())
}

public func child(_ s1: String, _ s2: String, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule {
  CSSOM.CSSStyleRule(combineSelectorChain([s1, s2], combinator: ">"), style: content())
}

public func child(_ s1: String, _ s2: String, _ s3: String, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule {
  CSSOM.CSSStyleRule(combineSelectorChain([s1, s2, s3], combinator: ">"), style: content())
}

public func nextSibling(_ selector: String, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule {
  CSSOM.CSSStyleRule(combineSelectorChain([selector], combinator: "+"), style: content())
}

public func nextSibling(_ s1: String, _ s2: String, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule {
  CSSOM.CSSStyleRule(combineSelectorChain([s1, s2], combinator: "+"), style: content())
}

public func nextSibling(_ s1: String, _ s2: String, _ s3: String, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule {
  CSSOM.CSSStyleRule(combineSelectorChain([s1, s2, s3], combinator: "+"), style: content())
}

public func subsequentSibling(_ selector: String, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule {
  CSSOM.CSSStyleRule(combineSelectorChain([selector], combinator: "~"), style: content())
}

public func subsequentSibling(_ s1: String, _ s2: String, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule {
  CSSOM.CSSStyleRule(combineSelectorChain([s1, s2], combinator: "~"), style: content())
}

public func subsequentSibling(_ s1: String, _ s2: String, _ s3: String, @CSSBuilder _ content: () -> CSSOM.CSSStyleDeclaration) -> CSSOM.CSSStyleRule {
  CSSOM.CSSStyleRule(combineSelectorChain([s1, s2, s3], combinator: "~"), style: content())
}
#endif
