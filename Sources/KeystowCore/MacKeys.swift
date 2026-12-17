/// What a Touch ID dialog of keystow's is held to (decision 0006).
public enum TouchIDDialog {
  /// How long a dialog may go without an answer before keystow takes it down, in seconds.
  public static let answerLimit = 60
}

/// Why Touch ID cannot be asked for on this Mac now.
public enum TouchIDUnavailable: Equatable, Sendable {
  /// No Touch ID is in reach: the Mac has none, its lid is closed, or the keyboard that has it is not connected.
  case notInReach
  /// No finger is enrolled.
  case noFinger
  /// Touch ID is locked after tries that failed, until the Mac is unlocked with its password.
  case lockedOut
  /// Another reason, with the code that macOS gave for it.
  case other(code: Int)
}

/// Why a Touch ID dialog was not approved.
public enum NotApproved: Equatable, Sendable {
  /// The person at the Mac cancelled it.
  case cancelled
  /// Nobody answered it in the time that keystow waits.
  case unanswered
  /// macOS took it away, as it does at once behind a locked screen.
  case takenAway
  /// It met no finger that Touch ID knows.
  case noMatch
}

/// What keeps the Mac's keys from opening a value.
public enum MacKeysFailure: Error, Equatable, Sendable {
  /// Touch ID cannot be asked for.
  case unavailable(TouchIDUnavailable)
  /// The dialog was not approved.
  case notApproved(NotApproved)
  /// What restores the keys is not this Mac's own to use: the keys of another Mac, or bytes that were changed.
  case notThisMacs
  /// The dialog was approved and the keys still refuse to work, as keys do once fingers were added or removed.
  case refusedAfterApproval
  /// The keys work and one of the values, the one at `index`, did not open.
  case valueNotOpened(index: Int, SealedValue.Failure)
}

/// The Mac's two keys and the approval that using them takes (decision 0006): the Secure Enclave and Touch ID in
/// keystow, and keys of software with an approval that a test gives or withholds in the tests. The keys themselves
/// are nowhere but in what restores them, which the store keeps.
public protocol MacKeys: Sendable {
  /// Why Touch ID cannot be asked for now, or `nil` when it can be. It asks for nothing.
  func touchIDUnavailable() -> TouchIDUnavailable?

  /// Makes a new pair of keys and gives what restores them. It asks for nothing.
  func make() throws -> MacKeyRepresentations

  /// The public halves of the keys that `representations` restore, which a value is sealed to. It asks for nothing,
  /// and takes the public halves from the bytes as they are. Throws `MacKeysFailure.notThisMacs` for bytes that
  /// restore no keys.
  func publicKeys(of representations: MacKeyRepresentations) throws -> MacPublicKeys

  /// Whether the keys that `representations` restore are this Mac's own to use. It asks for nothing: it is `false`
  /// when the Mac refuses the bytes, as it refuses what another Mac made, and `true` when the keys would only need
  /// an approval.
  func areOwn(_ representations: MacKeyRepresentations) -> Bool

  /// Asks once for the right to use the keys, with `reason` in the dialog, opens `values` in order and gives the
  /// approval up, so that nothing can be opened afterwards. Throws a ``MacKeysFailure``.
  func open(_ values: [SealedValue], with representations: MacKeyRepresentations, reason: String) throws
    -> [SecretValue]

  /// Asks once for the approval of the person at the Mac, with `reason` in the dialog, where nothing is opened under
  /// it: Touch ID alone, with no password in its place, for as long as ``TouchIDDialog/answerLimit`` seconds. The
  /// approval is given up at once. Throws a ``MacKeysFailure``: `.unavailable` before any dialog when Touch ID cannot
  /// be asked for, and `.notApproved` when the dialog is not approved.
  func approve(reason: String) throws
}
