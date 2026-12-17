import CryptoKit
import Foundation
import KeystowCore
import Synchronization

/// Keys of software that stand for a Mac's keys of the Secure Enclave in tests, with an approval that a test gives
/// or withholds (decision 0006). Nothing here is a Secure Enclave, and nothing asks for Touch ID.
///
/// What restores a key is the key itself after one byte that names the Mac that made it, so another instance stands
/// for another Mac: it reads the public halves from the bytes, as the Secure Enclave does, and does not count the
/// keys as its own.
public final class SoftwareMacKeys: MacKeys {
  /// What a dialog comes to.
  public enum Answer: Equatable, Sendable {
    case approved
    case notApproved(NotApproved)
  }

  /// What a test sets, and what it reads afterwards.
  private struct State {
    var unavailable: TouchIDUnavailable?
    var answer = Answer.approved
    var refusesAfterApproval = false
    var reasons: [String] = []
  }

  /// The byte that names this Mac, which what restores its keys begins with.
  private let mac: UInt8
  private let state = Mutex(State())

  /// The sizes of the keys as bytes: a P-256 private key, and the seed of an ML-KEM-768 key.
  private static let curveSize = 32
  private static let latticeSize = 64

  /// Keys for a Mac that `mac` names; another byte is another Mac.
  public init(mac: UInt8 = 1) {
    self.mac = mac
  }

  /// Why Touch ID cannot be asked for, or `nil` when it can be, as at first.
  public var unavailable: TouchIDUnavailable? {
    get { state.withLock { $0.unavailable } }
    set { state.withLock { $0.unavailable = newValue } }
  }

  /// What the next dialogs come to: approved, at first.
  public var answer: Answer {
    get { state.withLock { $0.answer } }
    set { state.withLock { $0.answer = newValue } }
  }

  /// Whether the keys refuse to work after an approval, as keys of the Secure Enclave do once fingers were added or
  /// removed.
  public var refusesAfterApproval: Bool {
    get { state.withLock { $0.refusesAfterApproval } }
    set { state.withLock { $0.refusesAfterApproval = newValue } }
  }

  /// The reason of each dialog that was raised, in order, whether it opened a value or only asked for an approval. A
  /// read that was refused before a dialog adds none.
  public var reasons: [String] { state.withLock { $0.reasons } }

  public func touchIDUnavailable() -> TouchIDUnavailable? { unavailable }

  public func make() throws -> MacKeyRepresentations {
    MacKeyRepresentations(
      curve: [mac] + [UInt8](P256.KeyAgreement.PrivateKey().rawRepresentation),
      lattice: [mac] + [UInt8](try MLKEM768.PrivateKey.generate().seedRepresentation))
  }

  public func publicKeys(of representations: MacKeyRepresentations) throws -> MacPublicKeys {
    let keys = try privateKeys(representations)
    return MacPublicKeys(curve: keys.curve.publicKey, lattice: keys.lattice.publicKey)
  }

  public func areOwn(_ representations: MacKeyRepresentations) -> Bool {
    representations.curve.first == mac && representations.lattice.first == mac
      && (try? privateKeys(representations)) != nil
  }

  public func open(_ values: [SealedValue], with representations: MacKeyRepresentations, reason: String) throws
    -> [SecretValue]
  {
    guard areOwn(representations) else { throw MacKeysFailure.notThisMacs }
    if let unavailable { throw MacKeysFailure.unavailable(unavailable) }
    let (answer, refuses) = state.withLock { state in
      state.reasons.append(reason)
      return (state.answer, state.refusesAfterApproval)
    }
    if case .notApproved(let why) = answer { throw MacKeysFailure.notApproved(why) }
    guard !refuses else { throw MacKeysFailure.refusedAfterApproval }
    let keys = try privateKeys(representations)
    return try values.enumerated().map { index, value in
      do {
        return try value.open(curve: keys.curve, lattice: keys.lattice)
      } catch let failure as SealedValue.Failure {
        throw MacKeysFailure.valueNotOpened(index: index, failure)
      }
    }
  }

  public func approve(reason: String) throws {
    if let unavailable { throw MacKeysFailure.unavailable(unavailable) }
    let answer = state.withLock { state in
      state.reasons.append(reason)
      return state.answer
    }
    if case .notApproved(let why) = answer { throw MacKeysFailure.notApproved(why) }
  }

  /// The two keys that `representations` hold after their first byte, whichever Mac it names.
  private func privateKeys(_ representations: MacKeyRepresentations) throws
    -> (curve: P256.KeyAgreement.PrivateKey, lattice: MLKEM768.PrivateKey)
  {
    guard representations.curve.count == 1 + Self.curveSize, representations.lattice.count == 1 + Self.latticeSize,
      let curve = try? P256.KeyAgreement.PrivateKey(rawRepresentation: representations.curve.dropFirst()),
      let lattice = try? MLKEM768.PrivateKey(
        seedRepresentation: Data(representations.lattice.dropFirst()), publicKey: nil)
    else { throw MacKeysFailure.notThisMacs }
    return (curve, lattice)
  }
}
