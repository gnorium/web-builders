import EmbeddedSwiftUtilities
#if SERVER
  import Foundation
#endif

/// Global CSSContent accumulator - collects all non-inlineable styles during rendering.
/// Preserves ordered rule blocks within each stylesheet contribution so intervening
/// declarations and at-rules maintain exact cascade order, deduplicates repeated
/// component contributions per owner by exact UTF-8 bytes, and collapses only
/// adjacent byte-identical blocks where cascade-equivalent.
///
/// On the server every response renders into its own collector, bound to the
/// request's task by `withRequestCollector`. One process-wide instance shared by
/// concurrent requests raced on these arrays—`append` crashed releasing a
/// half-mutated dictionary—and one response's `getAndResetStyleSheets` drained
/// registrations another was about to link, so pages shipped without their CSS.
/// `shared` resolves to the request's collector when one is bound, else to the
/// process-wide one used by the build-time StyleSheetEmitter and the client.
public final class HTMLGlobalStyle: @unchecked Sendable {
  private static let global = HTMLGlobalStyle()

  private struct Contribution {
    let identity: [UInt8]
    let blocks: [String]
  }

  private struct BlockBucket {
    var blocks: [String] = []
    var contributions: [Contribution] = []
    private var seenContributions: Set<[UInt8]> = []
    private var lastBlockBytes: [UInt8]? = nil

    var isEmpty: Bool { blocks.isEmpty }

    private static func contributionKey(identity: [UInt8], blocks: [[UInt8]]) -> [UInt8] {
      var total = 8 + identity.count
      for block in blocks { total += 8 + block.count }
      var key: [UInt8] = []
      key.reserveCapacity(total)
      var idLen = UInt64(identity.count)
      for _ in 0..<8 {
        key.append(UInt8(truncatingIfNeeded: idLen))
        idLen >>= 8
      }
      key.append(contentsOf: identity)
      for block in blocks {
        var len = UInt64(block.count)
        for _ in 0..<8 {
          key.append(UInt8(truncatingIfNeeded: len))
          len >>= 8
        }
        key.append(contentsOf: block)
      }
      return key
    }

    mutating func appendContribution(_ rawBlocks: [String], identity: [UInt8]) {
      var normalizedBlocks: [String] = []
      var normalizedBytes: [[UInt8]] = []
      normalizedBlocks.reserveCapacity(rawBlocks.count)
      normalizedBytes.reserveCapacity(rawBlocks.count)
      for block in rawBlocks {
        let bytes = Array(block.utf8)
        if let prev = normalizedBytes.last, prev == bytes {
          continue
        }
        normalizedBlocks.append(block)
        normalizedBytes.append(bytes)
      }
      guard !normalizedBlocks.isEmpty else { return }

      let key = Self.contributionKey(identity: identity, blocks: normalizedBytes)
      guard seenContributions.insert(key).inserted else { return }

      contributions.append(Contribution(identity: identity, blocks: normalizedBlocks))
      for idx in 0..<normalizedBlocks.count {
        let bytes = normalizedBytes[idx]
        if let last = lastBlockBytes, last == bytes {
          continue
        }
        blocks.append(normalizedBlocks[idx])
        lastBlockBytes = bytes
      }
    }

    mutating func appendContributions(_ incoming: [Contribution]) {
      for contribution in incoming {
        appendContribution(contribution.blocks, identity: contribution.identity)
      }
    }

    mutating func clear() {
      blocks = []
      contributions = []
      seenContributions = []
      lastBlockBytes = nil
    }
  }

  #if SERVER
    private struct OwnerEntry {
      let key: [UInt8]
      let name: String
    }

    @TaskLocal private static var requestCollector: HTMLGlobalStyle?

    public static var shared: HTMLGlobalStyle { requestCollector ?? global }

    /// Runs `body` with a fresh collector bound to the current task—one per
    /// response, from the middleware that wraps every request.
    ///
    /// `ownersOnly`: a response links its stylesheets and never inlines
    /// them, so it needs only which owners its render registered, in order.
    public static func withRequestCollector<T>(
      ownersOnly: Bool = false, _ body: () async throws -> T
    ) async rethrows -> T {
      try await $requestCollector.withValue(HTMLGlobalStyle(ownersOnly: ownersOnly)) { try await body() }
    }

    /// Whether this collector keeps only owners (`withRequestCollector`).
    public var collectsOwnersOnly: Bool { ownersOnly }

    /// Registers `styleSheet` as having rules in this render, as appending
    /// its non-empty CSS would.
    public func registerOwner(_ styleSheet: String) {
      synchronized {
        let key = ensureOwnerRegistered(styleSheet)
        ownersWithRules.insert(key)
      }
    }

    /// Runs `body` with a fresh collector bound to the current thread or task
    /// and returns it—for the StyleSheetEmitter, which renders its catalog
    /// on many threads at once and merges the collectors in catalog order
    /// with `append(_:)`.
    public static func collecting(_ body: () throws -> Void) rethrows -> HTMLGlobalStyle {
      let collector = HTMLGlobalStyle()
      try $requestCollector.withValue(collector) { try body() }
      return collector
    }

    /// Serializes the rare shared use—the process-wide collector outside a
    /// request—and costs nothing measurable on a per-request one.
    private let lock = NSLock()
  #else
    public static var shared: HTMLGlobalStyle { global }
  #endif

  private func synchronized<T>(_ body: () -> T) -> T {
    #if SERVER
      lock.lock()
      defer { lock.unlock() }
    #endif
    return body()
  }

  private var defaultBucket = BlockBucket()

  // StyleSheet ownership is a server-rendering concern. Keeping its UTF-8 keyed
  // dictionaries out of the Embedded Swift client avoids pulling unnecessary
  // server-only metadata into the minimal WASI runtime.
  #if SERVER
    private var styleSheetBlocks: [[UInt8]: BlockBucket] = [:]
    private var styleSheetOwners: [OwnerEntry] = []
    private var styleSheetOwnerSet: Set<[UInt8]> = []
    private var ownersOnly = false
    /// Exact UTF-8 keys of owners registered with rules.
    private var ownersWithRules: Set<[UInt8]> = []

    private init(ownersOnly: Bool) {
      self.ownersOnly = ownersOnly
    }

    private func ensureOwnerRegistered(_ owner: String) -> [UInt8] {
      let key = Array(owner.utf8)
      if styleSheetOwnerSet.insert(key).inserted {
        styleSheetOwners.append(OwnerEntry(key: key, name: owner))
      }
      return key
    }

    private func clearStyleSheets() {
      styleSheetBlocks = [:]
      styleSheetOwners = []
      styleSheetOwnerSet = []
      ownersWithRules = []
    }

    private func collectedStyleSheetsLocked() -> [(owner: String, css: String)] {
      if ownersOnly {
        return styleSheetOwners.compactMap { entry in
          ownersWithRules.contains(entry.key) ? (owner: entry.name, css: "") : nil
        }
      }
      return styleSheetOwners.compactMap { entry -> (owner: String, css: String)? in
        guard let bucket = styleSheetBlocks[entry.key], !bucket.isEmpty else { return nil }
        return (entry.name, bucket.blocks.joinedString(separator: "\n\n") + "\n")
      }
    }
  #endif

  private init() {}

  public func append(
    _ content: String,
    styleSheet: String? = nil,
    registrationID: String? = nil,
    sourceFileID: String = #fileID,
    sourceLine: UInt = #line,
    sourceColumn: UInt = #column
  ) {
    #if CLIENT
      return
    #else
      let resolvedIdentity: [UInt8]
      if let registrationID {
        resolvedIdentity = Array(registrationID.utf8)
      } else {
        resolvedIdentity = Array("\(sourceFileID):\(sourceLine):\(sourceColumn)".utf8)
      }
      synchronized {
        if let styleSheet, ownersOnly {
          if !stringIsEmpty(stringTrim(content)) {
            let key = ensureOwnerRegistered(styleSheet)
            ownersWithRules.insert(key)
          }
          return
        }
        if let styleSheet {
          let key = ensureOwnerRegistered(styleSheet)
          var bucket = styleSheetBlocks[key] ?? BlockBucket()
          append(content, identity: resolvedIdentity, to: &bucket)
          styleSheetBlocks[key] = bucket
          if !bucket.isEmpty {
            ownersWithRules.insert(key)
          }
          return
        }
        append(content, identity: resolvedIdentity, to: &defaultBucket)
      }
    #endif
  }

  #if SERVER
    /// Appends everything `other` collected as though its renders had run here,
    /// after this one's: owners new to this collector in `other`'s registration
    /// order (an owner that collected nothing included, since it holds its
    /// place), and each owner's ordered contributions deduplicated by complete
    /// contribution bytes with adjacent-only block elimination.
    public func append(_ other: HTMLGlobalStyle) {
      guard other !== self else { return }
      let (otherContributions, otherOwners, otherOwnerBlocks, otherOwnersWithRules) = other.synchronized {
        (other.defaultBucket.contributions, other.styleSheetOwners, other.styleSheetBlocks, other.ownersWithRules)
      }
      synchronized {
        defaultBucket.appendContributions(otherContributions)
        for entry in otherOwners {
          if styleSheetOwnerSet.insert(entry.key).inserted {
            styleSheetOwners.append(entry)
          }
          if otherOwnersWithRules.contains(entry.key) {
            ownersWithRules.insert(entry.key)
          }
          if let incoming = otherOwnerBlocks[entry.key], !incoming.isEmpty {
            if !ownersOnly {
              var bucket = styleSheetBlocks[entry.key] ?? BlockBucket()
              bucket.appendContributions(incoming.contributions)
              styleSheetBlocks[entry.key] = bucket
            }
            ownersWithRules.insert(entry.key)
          }
        }
      }
    }
  #endif

  private func append(_ content: String, identity: [UInt8], to bucket: inout BlockBucket) {
    // Split into top-level CSS blocks at brace depth 0 so `@media` / `@container`
    // blocks containing internal blank lines are never severed mid-block.
    var contribution: [String] = []
    for block in Self.splitTopLevelBlocks(content) {
      let trimmed = stringTrim(block)
      guard !stringIsEmpty(trimmed) else { continue }
      contribution.append(trimmed)
    }
    guard !contribution.isEmpty else { return }
    bucket.appendContribution(contribution, identity: identity)
  }

  /// Splits `content` on `\n\n` boundaries only when outside `{ ... }` blocks
  /// and string literals.
  private static func splitTopLevelBlocks(_ content: String) -> [String] {
    let bytes = Array(content.utf8)
    var out: [String] = []
    var start = 0
    var depth = 0
    var quote: UInt8 = 0
    var escaped = false
    var inComment = false
    var i = 0
    while i < bytes.count {
      let b = bytes[i]
      if inComment {
        if b == 0x2A && i + 1 < bytes.count && bytes[i + 1] == 0x2F {  // '*/'
          inComment = false
          i += 2
          continue
        }
        i += 1
        continue
      }
      if quote != 0 {
        if escaped {
          escaped = false
        } else if b == 0x5C {  // '\'
          escaped = true
        } else if b == quote {
          quote = 0
        }
        i += 1
        continue
      }
      if b == 0x2F && i + 1 < bytes.count && bytes[i + 1] == 0x2A {  // '/*'
        inComment = true
        i += 2
        continue
      }
      if b == 0x5C {  // backslash escape outside string
        i += 2
        continue
      }
      if b == 0x22 || b == 0x27 {
        quote = b
      } else if b == 0x7B {  // '{'
        depth += 1
      } else if b == 0x7D {  // '}'
        if depth > 0 { depth -= 1 }
      } else if depth == 0 && b == 0x0A && i + 1 < bytes.count && bytes[i + 1] == 0x0A {
        if i > start {
          out.append(String(decoding: bytes[start..<i], as: UTF8.self))
        }
        i += 2
        while i < bytes.count && bytes[i] == 0x0A { i += 1 }
        start = i
        continue
      } else if depth == 0 && b == 0x0D && i + 3 < bytes.count
        && bytes[i + 1] == 0x0A && bytes[i + 2] == 0x0D && bytes[i + 3] == 0x0A
      {
        if i > start {
          out.append(String(decoding: bytes[start..<i], as: UTF8.self))
        }
        i += 4
        while i + 1 < bytes.count && bytes[i] == 0x0D && bytes[i + 1] == 0x0A { i += 2 }
        start = i
        continue
      }
      i += 1
    }
    if start < bytes.count {
      out.append(String(decoding: bytes[start..<bytes.count], as: UTF8.self))
    }
    return out
  }

  public func getAndReset() -> String {
    synchronized {
      let result = defaultBucket.blocks.joinedString(separator: "\n\n")
      defaultBucket.clear()
      return stringIsEmpty(result) ? result : "\(result)\n"
    }
  }

  /// Returns the current cacheable stylesheet owners without draining. Use this
  /// when you need to LINK the cacheable sheets in a page response (e.g. as
  /// `<link rel="stylesheet">`) but must leave the data intact for the
  /// StyleSheetEmitter to collect after the build.
  public func currentStyleSheetOwners() -> [String] {
    #if SERVER
      return synchronized { styleSheetOwners.map(\.name) }
    #else
      return []
    #endif
  }

  /// Returns the complete cacheable stylesheet contents without draining them.
  /// Server responses use this to link only build-emitted files, while the
  /// dedicated StyleSheetEmitter drains the same registrations after a complete
  /// catalog render.
  public func currentStyleSheets() -> [(owner: String, css: String)] {
    #if SERVER
      return synchronized { collectedStyleSheetsLocked() }
    #else
      return []
    #endif
  }

  /// Returns each source-owned StyleSheet in registration order. Ownership is
  /// inferred from the Swift declaration file, so LayoutView can link separate
  /// cacheable CSS assets without call sites naming them.
  public func getAndResetStyleSheets() -> [(owner: String, css: String)] {
    #if SERVER
      return synchronized {
        let result = collectedStyleSheetsLocked()
        clearStyleSheets()
        return result
      }
    #else
      return []
    #endif
  }

  public func reset() {
    synchronized {
      defaultBucket.clear()
      #if SERVER
        clearStyleSheets()
      #endif
    }
  }
}
