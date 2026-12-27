import EmbeddedSwiftUtilities
import WebTypes

/// https://drafts.csswg.org/cssom/#the-medialist-interface
extension CSSOM {
  public final class MediaList {
    private var queries: [String] = []

    public init() {}
    public init(_ mediaText: String) {
      replaceAll(from: mediaText)
    }

    public var mediaText: String {
      get { stringJoin(queries, separator: ", ") }
      set { replaceAll(from: newValue) }
    }

    public var length: Int { queries.count }

    public subscript(_ index: Int) -> String? {
      guard index >= 0 && index < queries.count else { return nil }
      return queries[index]
    }

    public func appendMedium(_ medium: String) {
      let trimmed = CSSOM.trimASCIIWhitespace(medium)
      guard !stringIsEmpty(trimmed) else { return }
      let key = CSSOM.asciiLowercased(trimmed)
      for existing in queries {
        if stringEquals(CSSOM.asciiLowercased(existing), key) {
          return
        }
      }
      queries.append(trimmed)
    }

    public func deleteMedium(_ medium: String) {
      let trimmed = CSSOM.trimASCIIWhitespace(medium)
      guard !stringIsEmpty(trimmed) else { return }
      let key = CSSOM.asciiLowercased(trimmed)
      queries.removeAll { stringEquals(CSSOM.asciiLowercased($0), key) }
    }

    private func replaceAll(from mediaText: String) {
      queries.removeAll(keepingCapacity: true)
      guard !stringIsEmpty(mediaText) else { return }
      for item in CSSOM.splitTopLevelCommas(mediaText) {
        let trimmed = CSSOM.trimASCIIWhitespace(item)
        if !stringIsEmpty(trimmed) {
          queries.append(trimmed)
        }
      }
    }
  }
}
