import ALTOBuilder
import Foundation
#if canImport(FoundationXML)
  import FoundationXML
#endif
import XCTest

private final class ALTOAttributeCaptureDelegate: NSObject, XMLParserDelegate {
  var pageAttributes: [[String: String]] = []
  var stringAttributes: [[String: String]] = []

  func parser(
    _ parser: XMLParser,
    didStartElement elementName: String,
    namespaceURI: String?,
    qualifiedName qName: String?,
    attributes attributeDict: [String: String]
  ) {
    if elementName == "Page" {
      pageAttributes.append(attributeDict)
    } else if elementName == "String" {
      stringAttributes.append(attributeDict)
    }
  }
}

final class ALTOBuilderTests: XCTestCase {
  func testRenderPreservesPageIdentifierAndWordGeometry() throws {
    let word = ALTO.String(content: "Gnorium", confidence: 0.98, hpos: 12, vpos: 24, width: 96, height: 18)
    let line = ALTO.TextLine(strings: [word], hpos: 12, vpos: 24, width: 96, height: 18)
    let page = ALTO.Page(identifier: "folio-1", imageWidth: 1200, imageHeight: 1800, textLines: [line])

    let xml = try ALTOBuilder.render([page])

    XCTAssertTrue(xml.contains("ID=\"folio-1\""))
    XCTAssertTrue(xml.contains("CONTENT=\"Gnorium\""))
    XCTAssertTrue(xml.contains("HPOS=\"12\""))
    XCTAssertTrue(xml.contains("WC=\"0.98\""))
  }

  func testValidationRejectsIllegalXML10CharactersInContentAndPageLabels() {
    let illegalScalars: [UInt32] = [0x0000, 0x0008, 0x000B, 0x000C, 0x001F, 0xFFFE, 0xFFFF]
    for codePoint in illegalScalars {
      let ch = String(Unicode.Scalar(codePoint)!)
      let okWord = ALTO.String(content: "ok", confidence: 0.9, hpos: 0, vpos: 0, width: 10, height: 10)
      let badWord = ALTO.String(content: "a\(ch)b", confidence: 0.9, hpos: 12, vpos: 0, width: 10, height: 10)
      let okLine = ALTO.TextLine(strings: [okWord], hpos: 0, vpos: 0, width: 10, height: 10)
      let badLine = ALTO.TextLine(strings: [okWord, badWord], hpos: 0, vpos: 20, width: 30, height: 10)
      let badContentPage = ALTO.Page(
        identifier: "folio-2",
        imageWidth: 100,
        imageHeight: 100,
        textLines: [okLine, badLine]
      )

      let expectedContentError = ALTOValidationError.invalidXMLCharacter(
        field: "CONTENT",
        pageID: "folio-2",
        lineIndex: 1,
        stringIndex: 1,
        scalarValue: codePoint
      )
      XCTAssertThrowsError(try ALTOBuilder.render([badContentPage])) { error in
        XCTAssertEqual(error as? ALTOValidationError, expectedContentError)
      }
      XCTAssertThrowsError(try ALTOBuilder.build(pages: [badContentPage])) { error in
        XCTAssertEqual(error as? ALTOValidationError, expectedContentError)
      }

      let badLabelPage = ALTO.Page(
        identifier: "folio-3",
        label: "iv\(ch)",
        imageWidth: 100,
        imageHeight: 100,
        textLines: [okLine]
      )
      let expectedLabelError = ALTOValidationError.invalidXMLCharacter(
        field: "PRINTED_IMG_NR",
        pageID: "folio-3",
        lineIndex: nil,
        stringIndex: nil,
        scalarValue: codePoint
      )
      XCTAssertThrowsError(try ALTOBuilder.render([badLabelPage])) { error in
        XCTAssertEqual(error as? ALTOValidationError, expectedLabelError)
      }

      let badPrintedPage = ALTO.Page(
        identifier: "folio-4",
        label: "safe",
        printedImgNr: "v\(ch)",
        imageWidth: 100,
        imageHeight: 100,
        textLines: [okLine]
      )
      XCTAssertThrowsError(try ALTOBuilder.render([badPrintedPage])) { error in
        XCTAssertEqual(
          error as? ALTOValidationError,
          ALTOValidationError.invalidXMLCharacter(
            field: "PRINTED_IMG_NR",
            pageID: "folio-4",
            lineIndex: nil,
            stringIndex: nil,
            scalarValue: codePoint
          )
        )
      }
    }
  }

  func testLegalWhitespaceAndSupplementaryUnicodeRoundTripThroughXMLParser() throws {
    let content = "tab\there\ncr\rhere\r\nsupplementary:\u{1D11E}\u{1F4DC}"
    let label = "p\t1\n\r\u{10330}"
    let word = ALTO.String(content: content, confidence: 1.0, hpos: 1, vpos: 2, width: 30, height: 12)
    let line = ALTO.TextLine(strings: [word], hpos: 1, vpos: 2, width: 30, height: 12)
    let page = ALTO.Page(
      identifier: "folio-unicode",
      printedImgNr: label,
      imageWidth: 500,
      imageHeight: 700,
      textLines: [line]
    )

    let xml = try ALTOBuilder.render([page])
    let parser = XMLParser(data: Data(xml.utf8))
    parser.shouldProcessNamespaces = true
    let delegate = ALTOAttributeCaptureDelegate()
    parser.delegate = delegate

    XCTAssertTrue(parser.parse(), "XMLParser failed: \(String(describing: parser.parserError))")
    XCTAssertEqual(delegate.pageAttributes.first?["PRINTED_IMG_NR"], label)
    XCTAssertEqual(delegate.stringAttributes.first?["CONTENT"], content)
  }
}
