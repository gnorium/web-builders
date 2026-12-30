import CSSBuilder
import Foundation
import XCTest

final class StaticStyleSheetEmitterTests: XCTestCase {
  override func tearDown() {
    _ = StaticStyleSheetEmitter.finish()
    super.tearDown()
  }

  private func makeTempDirectory() throws -> URL {
    let url = FileManager.default.temporaryDirectory
      .appendingPathComponent("StaticStyleSheetEmitterTests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
  }

  func testOwnerMustBeASingleSafeFilenameBeforeAnyWrite() throws {
    let root = try makeTempDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    let directory = root.appendingPathComponent("Public", isDirectory: true)
    for owner in ["", ".", "..", "../escape", "a..b", "a/b", "a\\b", "a:b", "a b", "é", "%2F", "a\0b"] {
      XCTAssertThrowsError(try StaticStyleSheetEmitter.emit(owner: owner, css: "", publicDirectory: directory.path)) {
        XCTAssertEqual($0 as? StaticStyleSheetEmitter.EmissionError, .invalidOwner(owner))
      }
    }
    XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), [])
    let relative = try StaticStyleSheetEmitter.emit(
      owner: "Grid_2.v1-alpha", css: ".grid{}", publicDirectory: directory.path
    )
    XCTAssertEqual(relative, "style-sheets/Grid_2.v1-alpha.css")
    XCTAssertEqual(try String(contentsOf: directory.appendingPathComponent(relative), encoding: .utf8), ".grid{}")
  }

  func testOverlappingSessionsKeepDirectoriesAndPathsIsolated() throws {
    let root = try makeTempDirectory()
    defer { try? FileManager.default.removeItem(at: root) }

    let dirA = root.appendingPathComponent("session-a", isDirectory: true).path
    let dirB = root.appendingPathComponent("session-b", isDirectory: true).path

    let sessionA = StaticStyleSheetEmitter.begin(publicDirectory: dirA)
    XCTAssertTrue(StaticStyleSheetEmitter.isEmitting)
    let sessionB = StaticStyleSheetEmitter.begin(publicDirectory: dirB)
    XCTAssertTrue(StaticStyleSheetEmitter.isEmitting)

    try StaticStyleSheetEmitter.emitCollected([(owner: "alpha", css: ".a{color:red}")], in: sessionA)
    try StaticStyleSheetEmitter.emitCollected([(owner: "beta", css: ".b{color:blue}")], in: sessionB)

    let pathsA = StaticStyleSheetEmitter.finish(sessionA)
    XCTAssertEqual(pathsA, ["style-sheets/alpha.css"])
    XCTAssertTrue(StaticStyleSheetEmitter.isEmitting)

    let pathsB = StaticStyleSheetEmitter.finish(sessionB)
    XCTAssertEqual(pathsB, ["style-sheets/beta.css"])
    XCTAssertFalse(StaticStyleSheetEmitter.isEmitting)

    XCTAssertTrue(FileManager.default.fileExists(atPath: "\(dirA)/style-sheets/alpha.css"))
    XCTAssertFalse(FileManager.default.fileExists(atPath: "\(dirA)/style-sheets/beta.css"))
    XCTAssertTrue(FileManager.default.fileExists(atPath: "\(dirB)/style-sheets/beta.css"))
    XCTAssertFalse(FileManager.default.fileExists(atPath: "\(dirB)/style-sheets/alpha.css"))

    // Subsequent writes to a finished session are ignored and finish is idempotent.
    try StaticStyleSheetEmitter.emitCollected([(owner: "late", css: ".late{}")], in: sessionA)
    XCTAssertFalse(FileManager.default.fileExists(atPath: "\(dirA)/style-sheets/late.css"))
    XCTAssertEqual(StaticStyleSheetEmitter.finish(sessionA), [])
  }

  func testConcurrentEmitAndSessionRolloverNeverMixPaths() throws {
    let root = try makeTempDirectory()
    defer { try? FileManager.default.removeItem(at: root) }

    let dirA = root.appendingPathComponent("concurrent-a", isDirectory: true).path
    let dirB = root.appendingPathComponent("concurrent-b", isDirectory: true).path

    let sheetsA = (0..<24).map { index in
      (owner: "a-\(String(format: "%02d", index))", css: ".a-\(index){display:block}")
    }
    let sheetsB = (0..<12).map { index in
      (owner: "b-\(String(format: "%02d", index))", css: ".b-\(index){display:inline}")
    }

    let sessionA = StaticStyleSheetEmitter.begin(publicDirectory: dirA)
    let started = DispatchSemaphore(value: 0)
    let group = DispatchGroup()
    final class ErrorBox: @unchecked Sendable {
      let lock = NSLock()
      var error: (any Error)?
    }
    let errorBox = ErrorBox()

    group.enter()
    DispatchQueue.global(qos: .userInitiated).async {
      defer { group.leave() }
      started.signal()
      do {
        try StaticStyleSheetEmitter.emitCollected(sheetsA, in: sessionA)
      } catch {
        errorBox.lock.lock()
        errorBox.error = error
        errorBox.lock.unlock()
      }
    }

    started.wait()
    // Start session B immediately while session A may still be writing files,
    // then finish both sessions and verify zero cross-session path leakage.
    let sessionB = StaticStyleSheetEmitter.begin(publicDirectory: dirB)
    try StaticStyleSheetEmitter.emitCollected(sheetsB, in: sessionB)
    let pathsB = StaticStyleSheetEmitter.finish(sessionB)
    let pathsA = StaticStyleSheetEmitter.finish(sessionA)
    group.wait()

    XCTAssertNil(errorBox.error)
    XCTAssertEqual(pathsB, sheetsB.map { "style-sheets/\($0.owner).css" })
    XCTAssertTrue(pathsB.allSatisfy { $0.hasPrefix("style-sheets/b-") })
    XCTAssertTrue(pathsA.allSatisfy { $0.hasPrefix("style-sheets/a-") })
    // Either emitCollected entered before finish(sessionA) and wrote all 24 sheets,
    // or finish(sessionA) ran before emitCollected entered and rejected all 24.
    XCTAssertTrue(pathsA.isEmpty || pathsA == sheetsA.map { "style-sheets/\($0.owner).css" })
  }

  func testLegacyStaticAPIRolloverNeverLeaksPathsIntoNextSession() throws {
    let root = try makeTempDirectory()
    defer { try? FileManager.default.removeItem(at: root) }

    let dirA = root.appendingPathComponent("legacy-a", isDirectory: true).path
    let dirB = root.appendingPathComponent("legacy-b", isDirectory: true).path

    let sheetsA = (0..<24).map { index in
      (owner: "first-\(String(format: "%02d", index))", css: ".first-\(index){color:black}")
    }
    let sheetsB = (0..<8).map { index in
      (owner: "second-\(String(format: "%02d", index))", css: ".second-\(index){color:white}")
    }

    StaticStyleSheetEmitter.begin(publicDirectory: dirA)
    let started = DispatchSemaphore(value: 0)
    let group = DispatchGroup()
    final class ErrorBox: @unchecked Sendable {
      let lock = NSLock()
      var error: (any Error)?
    }
    let errorBox = ErrorBox()

    group.enter()
    DispatchQueue.global(qos: .userInitiated).async {
      defer { group.leave() }
      started.signal()
      do {
        try StaticStyleSheetEmitter.emitCollected(sheetsA)
      } catch {
        errorBox.lock.lock()
        errorBox.error = error
        errorBox.lock.unlock()
      }
    }

    started.wait()
    let pathsA = StaticStyleSheetEmitter.finish()
    StaticStyleSheetEmitter.begin(publicDirectory: dirB)
    try StaticStyleSheetEmitter.emitCollected(sheetsB)
    let pathsB = StaticStyleSheetEmitter.finish()
    group.wait()

    XCTAssertNil(errorBox.error)
    XCTAssertFalse(StaticStyleSheetEmitter.isEmitting)
    XCTAssertEqual(pathsB, sheetsB.map { "style-sheets/\($0.owner).css" })
    XCTAssertTrue(pathsB.allSatisfy { $0.hasPrefix("style-sheets/second-") })
    XCTAssertTrue(pathsA.allSatisfy { $0.hasPrefix("style-sheets/first-") })
    XCTAssertTrue(pathsA.isEmpty || pathsA == sheetsA.map { "style-sheets/\($0.owner).css" })
  }
}
