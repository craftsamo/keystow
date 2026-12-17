import Darwin
import Foundation
import Synchronization

@testable import KeystowCLI

/// What the suites that run on a pseudo-terminal share: a test types on its primary side, and the code under test
/// takes the secondary side. No pseudo-terminal could be opened.
struct NoPseudoTerminal: Error {}

/// Runs `body` with a new pseudo-terminal: its primary side, and its secondary side that a session takes. Both close
/// afterwards.
func withPseudoTerminal(_ body: (_ primary: Int32, _ secondary: Int32) throws -> Void) throws {
  var primary: Int32 = -1
  var secondary: Int32 = -1
  guard openpty(&primary, &secondary, nil, nil, nil) == 0 else { throw NoPseudoTerminal() }
  defer {
    close(primary)
    close(secondary)
  }
  try body(primary, secondary)
}

/// Runs `body` on a thread of its own, so that a test can type to what it runs and still give up on it: every wait for it
/// is bounded.
final class BackgroundRun<Value: Sendable>: Sendable {
  private let done = DispatchSemaphore(value: 0)
  private let outcome = Mutex<Result<Value, any Error>?>(nil)

  init(_ body: @escaping @Sendable () throws -> Value) {
    Thread.detachNewThread { [self] in
      let result = Result { try body() }
      outcome.withLock { $0 = result }
      done.signal()
    }
  }

  /// Tells whether `body` returned or threw within `seconds`; it may be asked again.
  func finished(within seconds: Double = 5) -> Bool {
    guard done.wait(timeout: .now() + seconds) == .success else { return false }
    done.signal()
    return true
  }

  /// What `body` returned or threw, or `nil` while it runs.
  var result: Result<Value, any Error>? { outcome.withLock { $0 } }
}

/// Types `text`'s first `count` bytes on the primary side, and returns what was written.
func write(_ primary: Int32, _ text: String, _ count: Int) -> Int {
  Array(text.utf8).withUnsafeBytes { Darwin.write(primary, $0.baseAddress, count) }
}

/// The terminal's settings as they are now.
func settings(_ terminal: Int32) -> termios {
  var settings = termios()
  tcgetattr(terminal, &settings)
  return settings
}

/// How long `shownText` reads in all, however the terminal behaves.
private let shownTextLimit: Duration = .seconds(5)

/// How long a terminal that shows no marker must stay quiet for `shownText` to be done with it.
private let quietWait: Int32 = 100

/// Every byte that was read from a terminal's primary side, in order: what a test scans for what must never be written.
final class Transcript: Sendable {
  private let bytes = Mutex<[UInt8]>([])

  var value: [UInt8] { bytes.withLock { $0 } }

  func record(_ read: ArraySlice<UInt8>) { bytes.withLock { $0 += read } }
}

/// What the primary side shows, read until `marker` appears or the terminal stays quiet for a while, and for at most
/// `shownTextLimit` in all, or until `outerDeadline` when that is sooner: a wait inside another wait ends with the
/// outer one. What is read is added to `transcript`.
func shownText(
  _ primary: Int32, until marker: String?, recording transcript: Transcript? = nil,
  by outerDeadline: ContinuousClock.Instant? = nil
) -> String {
  var shown: [UInt8] = []
  var buffer = [UInt8](repeating: 0, count: 1024)
  var waiting = pollfd(fd: primary, events: Int16(POLLIN), revents: 0)
  let deadline = min(ContinuousClock.now + shownTextLimit, outerDeadline ?? .now + shownTextLimit)
  while true {
    let remaining = PollTimeout.milliseconds(until: deadline)
    guard remaining > 0, poll(&waiting, 1, marker == nil ? min(quietWait, remaining) : remaining) > 0 else { break }
    let count = read(primary, &buffer, buffer.count)
    guard count > 0 else { break }
    shown += buffer[0..<count]
    transcript?.record(buffer[0..<count])
    if let marker, String(decoding: shown, as: UTF8.self).contains(marker) { break }
  }
  return String(decoding: shown, as: UTF8.self)
}

/// `FIONREAD` of `<sys/filio.h>`, which Swift does not import as it is a macro of `_IOR('f', 127, int)`: the request
/// for how many bytes wait to be read.
private let bytesWaiting: UInt = 0x4004_667F

/// Waits, for a bounded time, until bytes are queued to be read on the terminal's secondary side, and tells whether
/// they are.
func waitForQueuedInput(_ secondary: Int32) -> Bool {
  var waiting = pollfd(fd: secondary, events: Int16(POLLIN), revents: 0)
  guard poll(&waiting, 1, 5_000) > 0 else { return false }
  var queued: Int32 = 0
  return ioctl(secondary, bytesWaiting, &queued) == 0 && queued > 0
}

/// How many bytes wait unread on the secondary side, partial lines included.
func unreadBytes(_ secondary: Int32) -> Int {
  var settings = termios()
  tcgetattr(secondary, &settings)
  var raw = settings
  raw.c_lflag &= ~tcflag_t(ICANON)
  withUnsafeMutableBytes(of: &raw.c_cc) { characters in
    characters[Int(VMIN)] = 0
    characters[Int(VTIME)] = 0
  }
  tcsetattr(secondary, TCSANOW, &raw)
  defer { tcsetattr(secondary, TCSANOW, &settings) }
  var buffer = [UInt8](repeating: 0, count: 8192)
  return max(0, read(secondary, &buffer, buffer.count))
}
