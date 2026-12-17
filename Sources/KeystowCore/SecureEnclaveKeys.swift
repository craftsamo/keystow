import CryptoKit
import Foundation
import LocalAuthentication
import Security

/// The Mac's two keys in its Secure Enclave, and Touch ID for the approval that using them takes (decision 0006).
///
/// The keys are made under an access control that lets them work only after Touch ID, with a finger that was
/// enrolled when they were made, and after nothing else. Only ``open(_:with:reason:)`` and ``approve(reason:)`` raise a
/// dialog: everything else works under a context that is forbidden to show one.
///
/// What restores a key is handed to CryptoKit as it is. CryptoKit ends the process on some bytes that are no
/// representation of such a key, which nothing that keystow writes is: a record that was changed by hand can be.
public struct SecureEnclaveKeys: MacKeys {
  /// Makes the context that ``open(_:with:reason:)`` and ``approve(reason:)`` ask under.
  private let makeContext: @Sendable () -> LAContext

  public init() {
    self.init(makeContext: { LAContext() })
  }

  private init(makeContext: @escaping @Sendable () -> LAContext) {
    self.makeContext = makeContext
  }

  /// Keys whose every context is forbidden to show a dialog, so that asking fails where it would raise one: for a
  /// check that runs with nobody there.
  static var askingNobody: SecureEnclaveKeys { SecureEnclaveKeys(makeContext: { silentContext() }) }

  /// The domain of the errors with which the Secure Enclave refuses bytes that are not its own to use.
  private static let tokenErrorDomain = "CryptoTokenKit"

  public func touchIDUnavailable() -> TouchIDUnavailable? {
    guard SecureEnclave.isAvailable else { return .notInReach }
    var error: NSError?
    guard !Self.silentContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error) else {
      return nil
    }
    return Self.unavailable(code: error?.code)
  }

  public func make() throws -> MacKeyRepresentations {
    let control = try Self.accessControl()
    do {
      let curve = try SecureEnclave.P256.KeyAgreement.PrivateKey(
        accessControl: control, authenticationContext: Self.silentContext())
      let lattice = try SecureEnclave.MLKEM768.PrivateKey(
        accessControl: control, authenticationContext: Self.silentContext())
      return MacKeyRepresentations(
        curve: [UInt8](curve.dataRepresentation), lattice: [UInt8](lattice.dataRepresentation))
    } catch {
      throw MacKeysFailure.unavailable(Self.unavailable(code: (error as NSError).code))
    }
  }

  public func publicKeys(of representations: MacKeyRepresentations) throws -> MacPublicKeys {
    let keys = try Self.restore(representations, under: Self.silentContext())
    return MacPublicKeys(curve: keys.curve.publicKey, lattice: keys.lattice.publicKey)
  }

  /// Restoring a key asks nothing of the Secure Enclave, so a private operation of each key is tried under a context
  /// that may show no dialog. A key of this Secure Enclave fails for want of an approval, and bytes that are not its
  /// own to use fail as the Secure Enclave's refusal, before anyone is asked.
  public func areOwn(_ representations: MacKeyRepresentations) -> Bool {
    guard let keys = try? Self.restore(representations, under: Self.silentContext()) else { return false }
    do {
      _ = try keys.curve.sharedSecretFromKeyAgreement(with: P256.KeyAgreement.PrivateKey().publicKey)
    } catch {
      if Self.isRefusalOfTheKey(error) { return false }
    }
    do {
      _ = try keys.lattice.decapsulate(try keys.lattice.publicKey.encapsulate().encapsulated)
    } catch {
      if Self.isRefusalOfTheKey(error) { return false }
    }
    return true
  }

  public func open(_ values: [SealedValue], with representations: MacKeyRepresentations, reason: String) throws
    -> [SecretValue]
  {
    let context = makeContext()
    // Invalidating the context gives the approval up, so that it serves this one command and no longer.
    defer { context.invalidate() }
    let keys = try Self.restore(representations, under: context)
    try Self.ask(context, reason: reason)
    // No dialog after that one: an operation that would ask again fails instead.
    context.interactionNotAllowed = true
    return try values.enumerated().map { index, value in
      do {
        return try value.open(curve: keys.curve, lattice: keys.lattice)
      } catch let failure as SealedValue.Failure {
        throw MacKeysFailure.valueNotOpened(index: index, failure)
      } catch {
        throw Self.isRefusalOfTheKey(error) ? MacKeysFailure.notThisMacs : MacKeysFailure.refusedAfterApproval
      }
    }
  }

  public func approve(reason: String) throws {
    if let why = touchIDUnavailable() { throw MacKeysFailure.unavailable(why) }
    let context = makeContext()
    // Invalidating the context gives the approval up, so that it serves this one copy and no longer.
    defer { context.invalidate() }
    try Self.awaitAnswer(of: context) { reply in
      context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: reason, reply: reply)
    }
  }

  /// The two keys, restored to work under one context.
  private struct Keys {
    let curve: SecureEnclave.P256.KeyAgreement.PrivateKey
    let lattice: SecureEnclave.MLKEM768.PrivateKey
  }

  /// The keys that `representations` restore, to work under `context`. Restoring asks for nothing. Throws
  /// `MacKeysFailure.notThisMacs` for bytes that restore no key.
  private static func restore(_ representations: MacKeyRepresentations, under context: LAContext) throws -> Keys {
    do {
      return Keys(
        curve: try SecureEnclave.P256.KeyAgreement.PrivateKey(
          dataRepresentation: Data(representations.curve), authenticationContext: context),
        lattice: try SecureEnclave.MLKEM768.PrivateKey(
          dataRepresentation: Data(representations.lattice), authenticationContext: context))
    } catch {
      throw MacKeysFailure.notThisMacs
    }
  }

  /// Asks for the right to use the keys under `context`, in a dialog that shows `reason`, and waits for an answer
  /// for as long as a dialog may stand. A dialog with no answer by then is taken down, by invalidating its context.
  /// Throws a ``MacKeysFailure`` unless the dialog was approved in time.
  private static func ask(_ context: LAContext, reason: String) throws {
    let control = try accessControl()
    try awaitAnswer(of: context) { reply in
      context.evaluateAccessControl(control, operation: .useKeyKeyExchange, localizedReason: reason, reply: reply)
    }
  }

  /// Starts a dialog under `context` with `begin`, which is given the reply that the dialog ends by, and waits for an
  /// answer for as long as a dialog may stand. A dialog with no answer by then is taken down, by invalidating its
  /// context. Throws a ``MacKeysFailure`` unless the dialog was approved in time.
  private static func awaitAnswer(
    of context: LAContext, begin: (@escaping @Sendable (Bool, (any Error)?) -> Void) -> Void
  ) throws {
    let answered = DispatchSemaphore(value: 0)
    // Written once, before the semaphore is signalled, and read only after it.
    nonisolated(unsafe) var refusal: (any Error)?
    nonisolated(unsafe) var approved = false
    begin { success, error in
      approved = success
      refusal = error
      answered.signal()
    }
    guard answered.wait(timeout: .now() + .seconds(TouchIDDialog.answerLimit)) == .success else {
      context.invalidate()
      // The evaluation ends once its context is invalidated. Should it not, keystow does not wait for it.
      _ = answered.wait(timeout: .now() + .seconds(invalidationLimit))
      throw MacKeysFailure.notApproved(.unanswered)
    }
    guard !approved else { return }
    throw failure(code: (refusal as NSError?)?.code)
  }

  /// How long keystow waits for a dialog to go once its context was invalidated, in seconds.
  private static let invalidationLimit = 5

  /// What the keys ask for before they work: Touch ID with a finger that is enrolled now, and no password in its
  /// place.
  private static func accessControl() throws -> SecAccessControl {
    var error: Unmanaged<CFError>?
    guard
      let control = SecAccessControlCreateWithFlags(
        kCFAllocatorDefault, kSecAttrAccessibleWhenUnlockedThisDeviceOnly, [.privateKeyUsage, .biometryCurrentSet],
        &error)
    else {
      let code = error.map { CFErrorGetCode($0.takeRetainedValue()) }
      throw MacKeysFailure.unavailable(.other(code: code ?? 0))
    }
    return control
  }

  /// A context that may show no dialog, whatever is asked of it.
  private static func silentContext() -> LAContext {
    let context = LAContext()
    context.interactionNotAllowed = true
    return context
  }

  /// Whether `error` is the Secure Enclave's refusal of bytes that are not its own to use, and not the want of an
  /// approval.
  private static func isRefusalOfTheKey(_ error: any Error) -> Bool {
    (error as NSError).domain == tokenErrorDomain
  }

  /// Why Touch ID cannot be asked for, from the code that LocalAuthentication gave.
  static func unavailable(code: Int?) -> TouchIDUnavailable {
    switch code.flatMap(LAError.Code.init(rawValue:)) {
    case .biometryNotAvailable?, .biometryNotPaired?, .biometryDisconnected?: .notInReach
    case .biometryNotEnrolled?: .noFinger
    case .biometryLockout?: .lockedOut
    default: .other(code: code ?? 0)
    }
  }

  /// What a dialog that was not approved came to, from the code that LocalAuthentication gave.
  static func failure(code: Int?) -> MacKeysFailure {
    switch code.flatMap(LAError.Code.init(rawValue:)) {
    case .userCancel?, .userFallback?: .notApproved(.cancelled)
    case .systemCancel?: .notApproved(.takenAway)
    case .appCancel?: .notApproved(.unanswered)
    case .authenticationFailed?: .notApproved(.noMatch)
    default: .unavailable(unavailable(code: code))
    }
  }
}
