import EmbeddedSwiftUtilities
import XMLBuilder
import WebTypes

public enum ALTOValidationError: Error, Sendable, Equatable {
  case emptyPages
  case emptyTextLine(pageID: Swift.String, blockIndex: Int, lineIndex: Int)
  case invalidConfidence(Double)
  case invalidXMLID(Swift.String)
  case duplicateXMLID(Swift.String)
  case invalidXMLCharacter(
    field: Swift.String,
    pageID: Swift.String,
    lineIndex: Int?,
    stringIndex: Int?,
    scalarValue: UInt32
  )

  public static func == (lhs: ALTOValidationError, rhs: ALTOValidationError) -> Bool {
    switch (lhs, rhs) {
    case (.emptyPages, .emptyPages):
      return true
    case (
      .emptyTextLine(let aPage, let aBlock, let aLine),
      .emptyTextLine(let bPage, let bBlock, let bLine)
    ):
      return stringEquals(aPage, bPage) && aBlock == bBlock && aLine == bLine
    case (.invalidConfidence(let a), .invalidConfidence(let b)):
      return a.bitPattern == b.bitPattern
    case (.invalidXMLID(let a), .invalidXMLID(let b)):
      return stringEquals(a, b)
    case (.duplicateXMLID(let a), .duplicateXMLID(let b)):
      return stringEquals(a, b)
    case (
      .invalidXMLCharacter(let aField, let aPage, let aLine, let aString, let aScalar),
      .invalidXMLCharacter(let bField, let bPage, let bLine, let bString, let bScalar)
    ):
      return stringEquals(aField, bField)
        && stringEquals(aPage, bPage)
        && aLine == bLine
        && aString == bString
        && aScalar == bScalar
    default:
      return false
    }
  }
}

/// Builds ALTO XML v4 from typed ALTO model objects.
public enum ALTOBuilder {
  /// Validate and return typed ALTO pages.
  public static func build(pages: [ALTO.Page]) throws -> [ALTO.Page] {
    _ = try validateAndReserveIDs(pages)
    return pages
  }

  /// Validate and render typed ALTO pages to an ALTO XML v4 document string.
  public static func build(_ pages: [ALTO.Page]) throws -> Swift.String {
    try render(pages)
  }

  /// Render typed ALTO pages to an ALTO XML v4 document string.
  public static func render(_ pages: [ALTO.Page]) throws -> Swift.String {
    var usedIDs = try validateAndReserveIDs(pages)

    let alto = XML.Element(name: "alto", attributes: [
      ("xmlns", "http://www.loc.gov/standards/alto/ns-v4#")
    ])

    let description = XML.Element(name: "Description")
    description.children.append(XML.Element(name: "MeasurementUnit", text: "pixel"))
    alto.children.append(description)

    let layout = XML.Element(name: "Layout")
    for (i, page) in pages.enumerated() {
      var pageAttrs: [(Swift.String, Swift.String)] = [
        ("ID", page.identifier),
        ("WIDTH", intToString(page.imageWidth)),
        ("HEIGHT", intToString(page.imageHeight)),
        ("PHYSICAL_IMG_NR", intToString(i + 1)),
      ]
      if let printed = page.printedImgNr ?? page.label, !stringIsEmpty(printed) {
        pageAttrs.append(("PRINTED_IMG_NR", printed))
      }
      let pageEl = XML.Element(name: "Page", attributes: pageAttrs)
      let printSpace = XML.Element(name: "PrintSpace", attributes: [
        ("HPOS", "0"), ("VPOS", "0"),
        ("WIDTH", intToString(page.imageWidth)),
        ("HEIGHT", intToString(page.imageHeight)),
      ])
      for (li, line) in page.textLines.enumerated() {
        let blockID = allocateID(
          preferred: "p\(intToString(i + 1))_tb_\(intToString(li + 1))",
          usedIDs: &usedIDs
        )
        let textBlock = XML.Element(name: "TextBlock", attributes: [
          ("ID", blockID),
          ("HPOS", intToString(line.hpos)), ("VPOS", intToString(line.vpos)),
          ("WIDTH", intToString(line.width)), ("HEIGHT", intToString(line.height)),
        ])
        let lineID = allocateID(
          preferred: "p\(intToString(i + 1))_tl_\(intToString(li + 1))",
          usedIDs: &usedIDs
        )
        let textLine = XML.Element(name: "TextLine", attributes: [
          ("ID", lineID),
          ("HPOS", intToString(line.hpos)), ("VPOS", intToString(line.vpos)),
          ("WIDTH", intToString(line.width)), ("HEIGHT", intToString(line.height)),
        ])
        for (wi, s) in line.strings.enumerated() {
          let stringID = allocateID(
            preferred: "p\(intToString(i + 1))_s_\(intToString(li + 1))_\(intToString(wi + 1))",
            usedIDs: &usedIDs
          )
          let str = XML.Element(name: "String", attributes: [
            ("ID", stringID),
            ("CONTENT", s.content),
            ("HPOS", intToString(s.hpos)), ("VPOS", intToString(s.vpos)),
            ("WIDTH", intToString(s.width)), ("HEIGHT", intToString(s.height)),
            ("WC", doubleToString(s.confidence)),
          ])
          textLine.children.append(str)
        }
        textBlock.children.append(textLine)
        printSpace.children.append(textBlock)
      }
      pageEl.children.append(printSpace)
      layout.children.append(pageEl)
    }
    alto.children.append(layout)

    return XML.Document(root: alto).render()
  }

  private static func validateAndReserveIDs(_ pages: [ALTO.Page]) throws -> Set<[UInt8]> {
    guard !pages.isEmpty else {
      throw ALTOValidationError.emptyPages
    }
    var usedIDs: Set<[UInt8]> = []
    usedIDs.reserveCapacity(pages.count)
    for page in pages {
      guard XML.Element.isValidNCName(page.identifier) else {
        throw ALTOValidationError.invalidXMLID(page.identifier)
      }
      let key = Array(page.identifier.utf8)
      guard usedIDs.insert(key).inserted else {
        throw ALTOValidationError.duplicateXMLID(page.identifier)
      }
    }
    for page in pages {
      if let printed = page.printedImgNr ?? page.label, !stringIsEmpty(printed) {
        try validateXML10Characters(
          in: printed,
          field: "PRINTED_IMG_NR",
          pageID: page.identifier,
          lineIndex: nil,
          stringIndex: nil
        )
      }
      for (li, line) in page.textLines.enumerated() {
        guard !line.strings.isEmpty else {
          throw ALTOValidationError.emptyTextLine(
            pageID: page.identifier, blockIndex: li, lineIndex: li)
        }
        for (wi, s) in line.strings.enumerated() {
          guard s.confidence.isFinite, s.confidence >= 0.0, s.confidence <= 1.0 else {
            throw ALTOValidationError.invalidConfidence(s.confidence)
          }
          try validateXML10Characters(
            in: s.content,
            field: "CONTENT",
            pageID: page.identifier,
            lineIndex: li,
            stringIndex: wi
          )
        }
      }
    }
    return usedIDs
  }

  private static func validateXML10Characters(
    in value: Swift.String,
    field: Swift.String,
    pageID: Swift.String,
    lineIndex: Int?,
    stringIndex: Int?
  ) throws {
    for scalar in value.unicodeScalars {
      guard XML.Element.isValidXML10Scalar(scalar) else {
        throw ALTOValidationError.invalidXMLCharacter(
          field: field,
          pageID: pageID,
          lineIndex: lineIndex,
          stringIndex: stringIndex,
          scalarValue: scalar.value
        )
      }
    }
  }

  private static func allocateID(preferred: Swift.String, usedIDs: inout Set<[UInt8]>) -> Swift.String {
    var candidate = preferred
    var suffix = 1
    while !usedIDs.insert(Array(candidate.utf8)).inserted {
      suffix += 1
      candidate = "\(preferred)_\(intToString(suffix))"
    }
    return candidate
  }
}
