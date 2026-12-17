import KeystowCore
import Synchronization

/// What a copy to the clipboard comes to, which the thread that made it hands to the loop (decision 0008: "Copying a
/// value"). It never holds a value.
struct CopyOutcome: Equatable, Sendable {
  /// The item whose value was copied.
  let name: ItemName
  /// The pasteboard's change count right after the write, which the clear is asked at later.
  let changeCount: Int
  /// When the write succeeded, on the monotonic clock, which is when the value's time starts: the loop may take a while to
  /// hear of the write, while the value is already on the clipboard.
  let writtenAt: ContinuousClock.Instant
}

/// A value that the interface put on the clipboard and will clear when `clearsAt` comes, or earlier when the interface is
/// left. Where the interface cannot keep time, as while it is stopped, it clears at once.
struct HeldCopy: Equatable, Sendable {
  /// The item whose value is on the clipboard.
  let name: ItemName
  /// The change count that the write left, which the clear is asked at: the clear leaves the clipboard alone when
  /// anything else was written to it since.
  let changeCount: Int
  /// When the clipboard is cleared.
  let clearsAt: ContinuousClock.Instant

  /// The seconds that are left at `now`, rounded up, so that a copy that was just made says its whole time, and `0`
  /// once the time is up.
  func secondsLeft(at now: ContinuousClock.Instant) -> Int {
    let left = clearsAt - now
    guard left > .zero else { return 0 }
    let (seconds, attoseconds) = left.components
    return Int(seconds) + (attoseconds > 0 ? 1 : 0)
  }

  /// Whether the time is up at `now`.
  func isDue(at now: ContinuousClock.Instant) -> Bool {
    secondsLeft(at: now) == 0
  }

  /// How long it is until `secondsLeft(at:)` says one second less, and `.zero` when the time is up: what the loop waits
  /// for, when nothing else wakes it.
  func timeToNextSecond(at now: ContinuousClock.Instant) -> Duration {
    let left = clearsAt - now
    guard left > .zero else { return .zero }
    let attoseconds = left.components.attoseconds
    return attoseconds == 0 ? .seconds(1) : Duration(secondsComponent: 0, attosecondsComponent: attoseconds)
  }
}

/// Tells a copy that is under way whether the interface still wants it. The interface that is left, or stopped, while a
/// dialog waits revokes it, so that the thread that waits for the touch writes nothing afterwards, and a value is never
/// put on a clipboard that the interface has cleared for the last time.
///
/// The write and the revoking take one lock, so that a write that is under way ends first, and `revoke()` gives the
/// change count that it left, for the interface to clear.
final class CopyPermit: Sendable {
  private struct State {
    var isRevoked = false
    var changeCount: Int?
  }

  /// The copy was revoked before it wrote.
  struct Revoked: Error {}

  private let state = Mutex(State())

  /// Runs `write`, which puts the value on the clipboard and returns the change count, unless the permit was revoked: it
  /// then throws `Revoked` and writes nothing.
  func write(_ write: () throws -> Int) throws -> Int {
    try state.withLock { state in
      guard !state.isRevoked else { throw Revoked() }
      let count = try write()
      state.changeCount = count
      return count
    }
  }

  /// Throws `Revoked` when the permit was revoked: the worker asks it before it raises a dialog, so that a copy that the
  /// interface no longer wants never asks for a touch.
  func check() throws {
    try state.withLock { state in
      if state.isRevoked { throw Revoked() }
    }
  }

  /// Runs `body`, which hands the outcome of the copy to the loop, unless the permit was revoked, whose copy the loop no
  /// longer waits for.
  func deliver(_ body: () -> Void) {
    state.withLock { state in
      if !state.isRevoked { body() }
    }
  }

  /// Revokes the permit, and returns the change count that a write left, or `nil` when none was made.
  func revoke() -> Int? {
    state.withLock { state in
      state.isRevoked = true
      return state.changeCount
    }
  }
}

/// The work of a copy, which the loop runs on a thread of its own: the value of the item `name` in a buffer of its own,
/// after the touch, written to the clipboard of `context` unless `permit` was revoked meanwhile, in which case no dialog
/// is raised if it was revoked before one. The outcome says when the write succeeded. The buffer is overwritten once it
/// was written, or the write failed. What stays of the value is what `copiedValue(of:in:)` and the clipboard say they
/// leave.
func copyToClipboard(_ name: ItemName, in context: Context, permit: CopyPermit) throws -> CopyOutcome {
  let value = try copiedValue(of: name, in: context, beforeAsking: permit.check)
  defer { value.wipe() }
  // The clipboard is found before the permit is asked, so that the worker is at the same place whether or not it was
  // revoked meanwhile.
  let clipboard = context.clipboard()
  var writtenAt = ContinuousClock.now
  let changeCount = try permit.write {
    let count = try clipboard.write(value)
    writtenAt = .now
    return count
  }
  return CopyOutcome(name: name, changeCount: changeCount, writtenAt: writtenAt)
}
