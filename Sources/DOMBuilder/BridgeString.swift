/// The DOM bridge returns a byte count, -1 for a missing value, or the
/// negative required capacity (including the terminating NUL).
package func readBridgeString(
  initialCapacity: Int, _ read: (UnsafeMutablePointer<UInt8>, Int32) -> Int32
) -> String? {
  let limit = Int64(Int32.max) - 1
  guard initialCapacity > 0, Int64(initialCapacity) <= limit else { return nil }
  var capacity = initialCapacity
  while true {
    var buffer = [UInt8](repeating: 0, count: capacity)
    let length = read(&buffer, Int32(capacity))
    if length >= 0 {
      guard length <= Int32(capacity) else { return nil }
      return String(decoding: buffer[0..<Int(length)], as: UTF8.self)
    }
    guard length < -1, length > Int32.min else { return nil }
    let required = -Int64(length)
    guard required > Int64(capacity), required <= limit else { return nil }
    capacity = Int(required)
  }
}
