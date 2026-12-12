import EmbeddedSwiftUtilities
import WebTypes

extension DOM {
  open class Text: Node, @unchecked Sendable {
    public let content: String
    public let isRaw: Bool

    public init(_ content: String, isRaw: Bool = false) {
      self.content = content
      self.isRaw = isRaw
      super.init()
    }

    public override init(id: Int32) {
      self.content = ""
      self.isRaw = false
      super.init(id: id)
    }

    public override func render(indent: Int = 0) -> String {
      return isRaw ? content : escapeHTMLTextContent(content)
    }

    #if SERVER
      public override func write(to out: inout String, indent: Int) {
        if isRaw { out.append(content) } else { appendEscapedHTML(content, quotes: false, to: &out) }
      }
    #endif

    public override var nodeType: HTML.NodeType { .textNode }

    #if CLIENT
      public var textContent: String? {
        get {
          var capacity = 4096
          while true {
            let buffer = UnsafeMutablePointer<Int8>.allocate(capacity: capacity + 1)
            let len = element_getTextContent(id, buffer, Int32(capacity))
            if len >= 0 {
              let result = buffer.withMemoryRebound(to: UInt8.self, capacity: Int(len)) { ptr in
                String(decoding: UnsafeBufferPointer(start: ptr, count: Int(len)), as: UTF8.self)
              }
              buffer.deallocate()
              return result
            }
            buffer.deallocate()
            guard len < -1 else { return nil }
            let needed = Int(-len) - 1 + 16
            guard needed > capacity else { return nil }
            capacity = needed
          }
        }
        set {
          guard let value = newValue else { return }
          var valueBuffer = Array(value.utf8)
          valueBuffer.append(0)
          valueBuffer.withUnsafeBufferPointer { ptr in
            ptr.baseAddress!.withMemoryRebound(to: CChar.self, capacity: valueBuffer.count) {
              cCharPtr in
              element_setTextContent(id, cCharPtr, Int32(valueBuffer.count - 1))
            }
          }
        }
      }
    #endif
  }
}

#if CLIENT
  @_extern(wasm, module: "env", name: "element_getTextContent")
  func element_getTextContent(
    _ elementID: Int32, _ buffer: UnsafeMutablePointer<Int8>, _ bufferLen: Int32
  ) -> Int32

  @_extern(wasm, module: "env", name: "element_setTextContent")
  func element_setTextContent(_ elementID: Int32, _ pointer: UnsafePointer<CChar>, _ len: Int32)
#endif
