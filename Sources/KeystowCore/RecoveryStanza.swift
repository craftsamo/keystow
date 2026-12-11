import CryptoKit
import Foundation

/// The stanza for a recovery key (decision 0006), which is the age format's `mlkem768x25519`: the file key under
/// HPKE in its base mode, with ML-KEM-768 and X25519, HKDF-SHA256 and ChaCha20-Poly1305. The `age` program reads it
/// and writes it.
enum RecoveryStanza {
  /// The stanza is of this type and breaks the rules that the format gives the type.
  struct Malformed: Error, Equatable, Sendable {}

  /// The stanza's type, its first argument.
  static let type = "mlkem768x25519"
  private static let suite = HPKE.Ciphersuite(kem: .XWingMLKEM768X25519, kdf: .HKDF_SHA256, aead: .chaChaPoly)
  private static let info = Data("age-encryption.org/mlkem768x25519".utf8)
  /// The size of HPKE's encapsulated key, the stanza's second argument: an encapsulation of ML-KEM-768 and a public
  /// key of X25519.
  private static let encapsulationSize = 1120
  /// The size of the public key of X25519 that the encapsulated key ends with, the sender's share.
  private static let shareSize = 32

  /// The stanza that wraps `fileKey` for `recipient`.
  static func wrap(_ fileKey: [UInt8], to recipient: RecoveryRecipient) throws -> AgeStanza {
    var sender = try HPKE.Sender(recipientKey: recipient.key, ciphersuite: suite, info: info)
    let body = try sender.seal(Data(fileKey))
    return AgeStanza(arguments: [type, AgeFormat.encodeBase64(sender.encapsulatedKey)], body: [UInt8](body))
  }

  /// The file key that `stanza` wraps for `key`, or `nil` when the stanza is of another type or for another key.
  /// Throws ``Malformed`` for a stanza of this type that breaks its rules: the format has such a stanza refused, not
  /// passed over, and its body's size checked before anything is opened.
  static func unwrap(_ stanza: AgeStanza, with key: RecoveryKey) throws -> [UInt8]? {
    guard let encapsulation = try encapsulation(of: stanza) else { return nil }
    guard
      var recipient = try? HPKE.Recipient(
        privateKey: key.key, ciphersuite: suite, info: info, encapsulatedKey: Data(encapsulation)),
      let fileKey = try? recipient.open(Data(stanza.body))
    else { return nil }
    return [UInt8](fileKey)
  }

  /// Throws ``Malformed`` unless `stanza` is of this type and keeps its rules, which needs no key to tell.
  static func check(_ stanza: AgeStanza) throws {
    guard try encapsulation(of: stanza) != nil else { throw Malformed() }
  }

  /// HPKE's encapsulated key in `stanza`, or `nil` when the stanza is of another type. Throws ``Malformed`` for a
  /// stanza of this type with other arguments than the two, an encapsulated key that is not canonical base64 of its
  /// size, a share of low order, or a body that is not a wrapped file key.
  private static func encapsulation(of stanza: AgeStanza) throws -> [UInt8]? {
    guard stanza.type == type else { return nil }
    guard stanza.arguments.count == 2,
      let encapsulation = AgeFormat.decodeBase64(Array(stanza.arguments[1].utf8), count: encapsulationSize),
      stanza.body.count == AgeFormat.wrappedFileKeySize
    else { throw Malformed() }
    // The format has a share of X25519 refused when the key agreement with it comes to zero, as it does whatever
    // the key for a point of low order. CryptoKit's KEM takes such a share, so it is looked at here.
    guard !isOfLowOrder(encapsulation.suffix(shareSize)) else { throw Malformed() }
    return encapsulation
  }

  /// Whether `share`, a public key of X25519, is a point of low order: a key agreement with it gives zero for every
  /// private key, so one with a key made for the purpose shows it.
  private static func isOfLowOrder(_ share: some ContiguousBytes) -> Bool {
    guard let point = try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: share),
      let secret = try? Curve25519.KeyAgreement.PrivateKey().sharedSecretFromKeyAgreement(with: point)
    else { return true }
    return secret.withUnsafeBytes { $0.allSatisfy { $0 == 0 } }
  }
}
