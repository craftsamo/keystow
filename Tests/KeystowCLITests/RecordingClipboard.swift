import KeystowCore
import Synchronization

@testable import KeystowCLI

/// A clipboard of a test: it writes nothing anywhere, and records what the interface did to it. Of each write it keeps
/// only whether the bytes are exactly the made-up value that the test expects, so that a value is never kept in a form
/// that could be printed, and the buffer that was written, which its writer overwrites, so that a test can check that it
/// did. Its change count rises with every write, with every clear that clears and with
/// `copyElsewhere()`, as a pasteboard's does.
final class RecordingClipboard: Clipboard {
  /// One call of `clear(ifChangeCount:)`: the count it was given, and whether it cleared.
  struct Clear: Equatable {
    let count: Int
    let cleared: Bool
  }

  /// A made-up value, which belongs to no account, for the suites that copy one to a clipboard that expects it.
  static let madeUpValue = "Zq7#vK9!xW2~pL4ʒǂꝏ"

  private struct State {
    var changeCount = 0
    var writes: [Bool] = []
    var counts: [Int] = []
    var clears: [Clear] = []
    var failure: KeystowError?
    var buffer: SecretBytes?
  }

  private let expected: [UInt8]
  private let state = Mutex(State())

  /// A clipboard that tells whether each write's bytes are the UTF-8 of `expected`.
  init(expecting expected: String) {
    self.expected = Array(expected.utf8)
  }

  /// Whether each write that happened held exactly the expected value, in order.
  var writes: [Bool] { state.withLock { $0.writes } }

  /// The change count that each write returned, in order.
  var counts: [Int] { state.withLock { $0.counts } }

  /// Each call of `clear(ifChangeCount:)`, in order.
  var clears: [Clear] { state.withLock { $0.clears } }

  /// What the next writes throw, or `nil` for none.
  var failure: KeystowError? {
    get { state.withLock { $0.failure } }
    set { state.withLock { $0.failure = newValue } }
  }

  /// Whether the buffer of the last write, which the writer overwrites once it has written, holds nothing now. `true`
  /// when no write was made.
  var writtenBufferIsWiped: Bool { state.withLock { $0.buffer?.isEmpty ?? true } }

  /// Something else is copied, as by a person: the change count rises, and the value that was written is gone.
  func copyElsewhere() {
    state.withLock { $0.changeCount += 1 }
  }

  func write(_ value: SecretBytes) throws -> Int {
    let same = value.withBytes { $0.elementsEqual(expected) }
    return try state.withLock { state in
      state.buffer = value
      if let failure = state.failure { throw failure }
      state.changeCount += 1
      state.writes.append(same)
      state.counts.append(state.changeCount)
      return state.changeCount
    }
  }

  func clear(ifChangeCount count: Int) -> Bool {
    state.withLock { state in
      let cleared = count == state.changeCount
      if cleared { state.changeCount += 1 }
      state.clears.append(Clear(count: count, cleared: cleared))
      return cleared
    }
  }
}
