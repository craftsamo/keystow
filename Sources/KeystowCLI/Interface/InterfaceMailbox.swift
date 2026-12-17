import KeystowCore
import Synchronization

/// What work on another thread hands to the loop of the interface. The loop applies it when it wakes up: a later layer
/// that waits for Touch ID adds a case, and posts it the same way.
enum BackgroundResult: Sendable {
  /// A read of the store, as `StoreSnapshot.read` ended, and why the store cannot seal a protected value, or `nil` when
  /// it can.
  case snapshot(Result<StoreSnapshot, any Error>, sealRefusal: KeystowError?)
  /// A change that stores an item: the item's name and the warnings that the command would write, or what refused it.
  case stored(Result<(name: ItemName, notices: [Notice]), any Error>)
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
