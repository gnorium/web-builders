#if SERVER
  import Foundation

  /// Reusable build-time emitter for cacheable `Public/style-sheets/*.css`.
  /// Centralized in `web-builders` so `web-components`, `admin-core`,
  /// `artifact-core`, `gnorium-web` and external projects (e.g. madhavik blog)
  /// can share the same logic without repeating file I/O. `publicDirectory` is
  /// configurable per project.
  public enum StaticStyleSheetEmitter {
    public enum EmissionError: Error, Equatable {
      case invalidOwner(String)
    }

    /// An isolated stylesheet emission session bound to one output directory.
    /// Paths written during this session are recorded solely on this handle,
    /// and `finish` waits for all in-flight operations started on it.
    public final class Session: @unchecked Sendable, Hashable {
      public let publicDirectory: String
      fileprivate let id: UInt64

      private let condition = NSCondition()
      private var activeOperations = 0
      private var isFinished = false
      private var emittedPaths: [String] = []

      fileprivate init(id: UInt64, publicDirectory: String) {
        self.id = id
        self.publicDirectory = publicDirectory
      }

      public static func == (lhs: Session, rhs: Session) -> Bool {
        lhs.id == rhs.id
      }

      public func hash(into hasher: inout Hasher) {
        hasher.combine(id)
      }

      fileprivate func enterOperation() -> Bool {
        condition.lock()
        defer { condition.unlock() }
        guard !isFinished else { return false }
        activeOperations += 1
        return true
      }

      fileprivate func recordEmittedPath(_ path: String) {
        condition.lock()
        emittedPaths.append(path)
        condition.unlock()
      }

      fileprivate func leaveOperation() {
        condition.lock()
        activeOperations -= 1
        if activeOperations == 0 {
          condition.broadcast()
        }
        condition.unlock()
      }

      fileprivate func finish() -> [String] {
        condition.lock()
        isFinished = true
        while activeOperations > 0 {
          condition.wait()
        }
        let paths = emittedPaths
        emittedPaths = []
        condition.unlock()
        return paths
      }
    }

    private final class State: @unchecked Sendable {
      let lock = NSLock()
      var nextSessionID: UInt64 = 0
      var activeSession: Session?
    }

    private static let state = State()

    /// Enables emission for the dedicated build executable only. Normal server
    /// rendering never configures this context and therefore never writes CSS.
    @discardableResult
    public static func begin(publicDirectory: String) -> Session {
      state.lock.lock()
      state.nextSessionID &+= 1
      let session = Session(id: state.nextSessionID, publicDirectory: publicDirectory)
      state.activeSession = session
      state.lock.unlock()
      return session
    }

    /// True only while the dedicated build executable is collecting styles.
    /// Normal server rendering drains its request-local registrations after it
    /// has selected the external stylesheet URLs.
    public static var isEmitting: Bool {
      state.lock.lock()
      defer { state.lock.unlock() }
      return state.activeSession != nil
    }

    public static func emitCollected(_ styleSheets: [(owner: String, css: String)]) throws {
      state.lock.lock()
      let session: Session?
      if let active = state.activeSession, active.enterOperation() {
        session = active
      } else {
        session = nil
      }
      state.lock.unlock()

      guard let session else { return }
      try emitCollectedEntered(styleSheets, in: session)
    }

    /// Emits `styleSheets` into a specific `session`, isolated from any other
    /// concurrent or subsequent session.
    public static func emitCollected(_ styleSheets: [(owner: String, css: String)], in session: Session) throws {
      guard session.enterOperation() else { return }
      try emitCollectedEntered(styleSheets, in: session)
    }

    private static func emitCollectedEntered(
      _ styleSheets: [(owner: String, css: String)],
      in session: Session
    ) throws {
      defer { session.leaveOperation() }

      for styleSheet in styleSheets.sorted(by: { $0.owner < $1.owner }) {
        let path = try emit(
          owner: styleSheet.owner,
          css: styleSheet.css,
          publicDirectory: session.publicDirectory
        )
        session.recordEmittedPath(path)
      }
    }

    public static func finish() -> [String] {
      state.lock.lock()
      let session = state.activeSession
      state.activeSession = nil
      state.lock.unlock()
      return session?.finish() ?? []
    }

    /// Finishes a specific `session`, waiting for all outstanding operations
    /// associated with it and returning only the paths it emitted.
    public static func finish(_ session: Session) -> [String] {
      state.lock.lock()
      if state.activeSession === session {
        state.activeSession = nil
      }
      state.lock.unlock()
      return session.finish()
    }

    /// Atomically writes one build-generated stylesheet below `Public/`.
    /// The stable path is cache-busted by the project's `VersionedAssetURLRegistry`.
    @discardableResult
    public static func emit(owner: String, css: String, publicDirectory: String) throws -> String {
      guard !owner.isEmpty, owner != ".", !owner.contains(".."),
        owner.utf8.allSatisfy({ byte in
          switch byte {
          case 48...57, 65...90, 97...122, 45, 46, 95: return true
          default: return false
          }
        })
      else { throw EmissionError.invalidOwner(owner) }

      let directory = URL(fileURLWithPath: publicDirectory)
        .appendingPathComponent("style-sheets", isDirectory: true).standardizedFileURL
      let destination = directory.appendingPathComponent("\(owner).css", isDirectory: false).standardizedFileURL
      guard destination.path.hasPrefix("\(directory.path)/") else {
        throw EmissionError.invalidOwner(owner)
      }
      try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
      try Data(css.utf8).write(to: destination, options: .atomic)
      return "style-sheets/\(owner).css"
    }
  }
#endif
