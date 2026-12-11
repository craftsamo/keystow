import CryptoKit
import Foundation

/// A protected value as the store keeps it (decision 0006): an age file in its armored form, which is text, whose
/// payload is the value. Its header has two stanzas, one for the Mac's two keys and then one for the recovery key,
/// and either opens it. One MAC covers both, so the two ways in open the same value or neither.
public struct SealedValue: Equatable, Sendable {
  /// Why a text is no sealed value, or why one was not opened.
  public enum Failure: Error, Equatable, Sendable {
    /// The text is not a sealed value as keystow writes one, or what it holds is no value that an item may have.
    case malformed
    /// The key, or the pair of keys, does not open the value.
    case notOpened
    /// The value was changed after it was sealed, in its header or in its payload.
    case damaged
  }

  /// The armored text: what an item of the store has as its data.
  public let text: String

  /// The armored text as the data that a protected item of the store has.
  public var itemData: SecretValue {
    // The armor is ASCII text and never empty, so it is always data that an item may have.
    try! SecretValue(Array(text.utf8))
  }

  /// The file inside the armor, and its header.
  private let file: [UInt8]
  private let header: AgeHeader

  /// The stanza for the Mac's keys, and the stanza for the recovery key.
  private var macStanza: AgeStanza { header.stanzas[0] }
  private var recoveryStanza: AgeStanza { header.stanzas[1] }

  /// Reads `text`, which must be a sealed value as keystow writes one: an armored age file whose header has the
  /// stanza for a Mac's keys and then the stanza for a recovery key, each as its type has it, and no other. Nothing
  /// is opened. Throws `Failure.malformed`.
  public init(text: String) throws {
    guard let file = try? AgeArmor.decode(Array(text.utf8)), let header = try? AgeHeader(parsing: file),
      header.stanzas.count == 2, (try? MacStanza.check(header.stanzas[0])) != nil,
      (try? RecoveryStanza.check(header.stanzas[1])) != nil
    else { throw Failure.malformed }
    self.text = text
    self.file = file
    self.header = header
  }

  /// Seals `value` under a new file key, to `keys` and to `recovery`. It takes the public halves alone, so nothing
  /// is asked of anyone.
  public static func seal(_ value: SecretValue, to keys: MacPublicKeys, recovery: RecoveryRecipient) throws
    -> SealedValue
  {
    let fileKey = AgeFormat.newFileKey()
    let stanzas = [try MacStanza.wrap(fileKey, to: keys), try RecoveryStanza.wrap(fileKey, to: recovery)]
    let file = AgeHeader.bytes(holding: stanzas, fileKey: fileKey) + (try AgePayload.seal(value.data, fileKey: fileKey))
    return try SealedValue(text: AgeArmor.encode(file))
  }

  /// Whether the value is sealed to `keys`, by the tag of its stanza for a Mac's keys. It needs no private key, so it
  /// says before anyone is asked for a touch that these keys do not open the value.
  public func isSealed(to keys: MacPublicKeys) -> Bool {
    (try? MacStanza.isAddressed(macStanza, to: keys)) ?? false
  }

  /// The value, opened with the recovery key alone. Throws a ``Failure``.
  public func open(with key: RecoveryKey) throws -> SecretValue {
    guard let fileKey = try? RecoveryStanza.unwrap(recoveryStanza, with: key) else { throw Failure.notOpened }
    return try value(under: fileKey)
  }

  /// The value, opened with one operation of each of the Mac's private keys. Throws a ``Failure``, and whatever a
  /// key throws when it is not allowed to work, as a key of the Secure Enclave does without an approval.
  public func open<Curve: HPKEDiffieHellmanPrivateKey, Lattice: KEMPrivateKey>(curve: Curve, lattice: Lattice) throws
    -> SecretValue
  {
    guard let fileKey = try MacStanza.unwrap(macStanza, curve: curve, lattice: lattice) else {
      throw Failure.notOpened
    }
    return try value(under: fileKey)
  }

  /// The payload under `fileKey`, once the header's MAC has shown that neither stanza was changed.
  private func value(under fileKey: [UInt8]) throws -> SecretValue {
    guard header.isAuthentic(in: file, fileKey: fileKey),
      let payload = try? AgePayload.open(file[header.payloadStart...], fileKey: fileKey)
    else { throw Failure.damaged }
    guard let value = try? SecretValue(payload) else { throw Failure.malformed }
    return value
  }

  public static func == (one: SealedValue, other: SealedValue) -> Bool { one.text == other.text }
}
