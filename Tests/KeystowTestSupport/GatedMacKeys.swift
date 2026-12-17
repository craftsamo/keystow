import Dispatch
import KeystowCore
import Synchronization

/// Keys of software, as ``SoftwareMacKeys`` has them, whose approval is held back until a test lets it go: the dialog
/// of Touch ID that waits for a finger (decision 0006). Everything but opening a value is the keys' own, which
/// asks for nothing. Opening a value says that it was asked, then waits for ``release()``, and gives up after `limit` as
/// a dialog that nobody answered, so that a test that forgets to release it does not hang.
public final class GatedMacKeys: MacKeys {
  private let keys: SoftwareMacKeys
  private let limit: Duration
  private let asked = DispatchSemaphore(value: 0)
  private let gate = DispatchSemaphore(value: 0)
  private let isReleased = Mutex(false)

  /// Keys that open what `keys` open, once released. `limit` is how long an approval waits for that.
  public init(_ keys: SoftwareMacKeys, giveUpAfter limit: Duration = .seconds(10)) {
    self.keys = keys
    self.limit = limit
  }

  /// Waits, for at most `time`, until a dialog was asked for, and tells whether one was. It may be asked again: it tells
  /// the same until the dialog was asked for once more.
  public func waitUntilAsked(within time: Duration = .seconds(5)) -> Bool {
    guard asked.wait(timeout: .now() + time.dispatchInterval) == .success else { return false }
    asked.signal()
    return true
  }

  /// Lets the dialog that waits, and every one that is asked for later, go on as the keys' own answer says.
  public func release() {
    isReleased.withLock { $0 = true }
    gate.signal()
  }

  public func touchIDUnavailable() -> TouchIDUnavailable? { keys.touchIDUnavailable() }

  public func make() throws -> MacKeyRepresentations { try keys.make() }

  public func publicKeys(of representations: MacKeyRepresentations) throws -> MacPublicKeys {
    try keys.publicKeys(of: representations)
  }

  public func areOwn(_ representations: MacKeyRepresentations) -> Bool { keys.areOwn(representations) }

  public func open(_ values: [SealedValue], with representations: MacKeyRepresentations, reason: String) throws
    -> [SecretValue]
  {
    try waitForRelease()
    return try keys.open(values, with: representations, reason: reason)
  }

  public func approve(reason: String) throws {
    try waitForRelease()
    try keys.approve(reason: reason)
  }

  /// Says that a dialog was asked for, and waits until ``release()``, or gives up after `limit` as a dialog that nobody
  /// answered.
  private func waitForRelease() throws {
    asked.signal()
    guard !isReleased.withLock({ $0 }) else { return }
    guard gate.wait(timeout: .now() + limit.dispatchInterval) == .success else {
      throw MacKeysFailure.notApproved(.unanswered)
    }
    // The next dialog finds the gate open too.
    gate.signal()
  }
}

extension Duration {
  /// The duration as the interval that a semaphore waits for.
  fileprivate var dispatchInterval: DispatchTimeInterval {
    let (seconds, attoseconds) = components
    return .nanoseconds(Int(seconds) * 1_000_000_000 + Int(attoseconds / 1_000_000_000))
  }
}
