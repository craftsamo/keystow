import KeystowCore
import Synchronization

/// What work on another thread hands to the loop of the interface. The loop applies it when it wakes up.
enum BackgroundResult: Sendable {
  /// A read of the store, as `StoreSnapshot.read` ended, and why the store cannot seal a protected value, or `nil` when
  /// it can.
  case snapshot(Result<StoreSnapshot, any Error>, sealRefusal: KeystowError?)
  /// A change of the store, as its command ended: what it came to, or what refused it. A `PartialFailure` is a failure
  /// that changed something before it stopped.
  case changed(Result<ChangeOutcome, any Error>)
  /// A copy of a value to the clipboard, as the thread that made it ended: where it was written, or what refused it. The
  /// permit is the copy's identity: the loop applies a result only while it is the permit of the copy that it waits for,
  /// and a result of a copy that was revoked meanwhile, which was posted before it was revoked, is not one.
  case copied(CopyPermit, Result<CopyOutcome, any Error>)
}

/// Where threads other than the loop's leave their results. A post wakes the loop, which takes everything that waits
/// with `takeAll()`, in the order it was posted.
final class InterfaceMailbox: Sendable {
  private let events: TerminalEvents
  private let results = Mutex<[BackgroundResult]>([])

  /// A mailbox whose posts wake the loop that waits on `events`.
  init(waking events: TerminalEvents) {
    self.events = events
  }

  /// Leaves `result` for the loop, and wakes it. It may be called from any thread.
  func post(_ result: BackgroundResult) {
    results.withLock { $0.append(result) }
    events.wake()
  }

  /// What was posted since the last call, oldest first.
  func takeAll() -> [BackgroundResult] {
    results.withLock { results in
      defer { results = [] }
      return results
    }
  }
}
