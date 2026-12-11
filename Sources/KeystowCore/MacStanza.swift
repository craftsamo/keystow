import CryptoKit
import Foundation

/// The public halves of a Mac's two keys (decision 0006): a P-256 key for key agreement and an ML-KEM-768 key,
/// whose private halves are in the Secure Enclave. A value is sealed to the public halves, which asks nothing of
/// anyone.
public struct MacPublicKeys: Equatable, Sendable {
  let curve: P256.KeyAgreement.PublicKey
  let lattice: MLKEM768.PublicKey

  public init(curve: P256.KeyAgreement.PublicKey, lattice: MLKEM768.PublicKey) {
    self.curve = curve
    self.lattice = lattice
  }

  /// The two keys as bytes, the P-256 key as an uncompressed point and then the ML-KEM-768 key: what a stanza's tag
  /// names them by.
  var bytes: [UInt8] { [UInt8](curve.x963Representation) + [UInt8](lattice.rawRepresentation) }

  public static func == (one: MacPublicKeys, other: MacPublicKeys) -> Bool { one.bytes == other.bytes }
}

/// The stanza for a Mac's two keys, which is keystow's own (decision 0006): the file key under HPKE (RFC 9180) in
/// its mode with a pre-shared key. The KEM is DHKEM(P-256, HKDF-SHA256) to the P-256 key, and the pre-shared key is
/// the shared secret of an ML-KEM-768 encapsulation to the ML-KEM key, so the file key stays wrapped for as long as
/// either algorithm holds.
///
/// The stanza has four arguments: its type, a tag, the encapsulation and HPKE's encapsulated key. The tag says which
/// keys the stanza is for to whoever has their public halves, so that nobody is asked for a touch to find out. It is
/// computed as the age format's tagged recipient types compute theirs.
enum MacStanza {
  /// The stanza is of this type and breaks the rules of the type.
  struct Malformed: Error, Equatable, Sendable {}

  /// The stanza's type: a fully-qualified name, as the format advises for a stanza that is not its own. It is the
  /// `info` of the HPKE and the salt of the tag too.
  static let type = "github.com/craftsamo/keystow/mlkem768p256"
  private static let suite = HPKE.Ciphersuite(kem: .P256_HKDF_SHA256, kdf: .HKDF_SHA256, aead: .chaChaPoly)
  private static let info = Data(type.utf8)

  /// The sizes, in bytes, of the tag, of an ML-KEM-768 encapsulation and of an uncompressed P-256 point, which is
  /// HPKE's encapsulated key.
  static let tagSize = 4
  private static let encapsulationSize = 1088
  private static let pointSize = 65
  /// How many bytes of the hash of the public halves go into the tag.
  private static let keyHashSize = 4

  /// The stanza that wraps `fileKey` for `keys`, with the public halves alone.
  static func wrap(_ fileKey: [UInt8], to keys: MacPublicKeys) throws -> AgeStanza {
    let encapsulation = try keys.lattice.encapsulate()
    var sender = try HPKE.Sender(
      recipientKey: keys.curve, ciphersuite: suite, info: info, presharedKey: encapsulation.sharedSecret,
      presharedKeyIdentifier: encapsulation.encapsulated)
    let body = try sender.seal(Data(fileKey))
    let point = [UInt8](sender.encapsulatedKey)
    return AgeStanza(
      arguments: [
        type, AgeFormat.encodeBase64(tag(of: keys, with: point)),
        AgeFormat.encodeBase64(encapsulation.encapsulated), AgeFormat.encodeBase64(point),
      ],
      body: [UInt8](body))
  }

  /// Throws ``Malformed`` unless `stanza` is of this type and keeps its rules, which needs no key to tell.
  static func check(_ stanza: AgeStanza) throws {
    guard try Parts(stanza) != nil else { throw Malformed() }
  }

  /// Whether `stanza` is for `keys`, by its tag: `false` for a stanza of another type and for other keys. Throws
  /// ``Malformed`` for a stanza of this type that breaks its rules.
  static func isAddressed(_ stanza: AgeStanza, to keys: MacPublicKeys) throws -> Bool {
    guard let parts = try Parts(stanza) else { return false }
    return parts.tag == tag(of: keys, with: parts.point)
  }

  /// The file key that `stanza` wraps, by one operation of each private key, or `nil` when the stanza is of another
  /// type or the keys do not open it. Throws ``Malformed`` for a stanza of this type that breaks its rules, and
  /// whatever a key throws when it is not allowed to work, as a key of the Secure Enclave does without an approval.
  static func unwrap<Curve: HPKEDiffieHellmanPrivateKey, Lattice: KEMPrivateKey>(
    _ stanza: AgeStanza, curve: Curve, lattice: Lattice
  ) throws -> [UInt8]? {
    guard let parts = try Parts(stanza) else { return nil }
    let shared = try lattice.decapsulate(Data(parts.encapsulation))
    var recipient = try HPKE.Recipient(
      privateKey: curve, ciphersuite: suite, info: info, encapsulatedKey: Data(parts.point), presharedKey: shared,
      presharedKeyIdentifier: Data(parts.encapsulation))
    guard let fileKey = try? recipient.open(Data(stanza.body)) else { return nil }
    return [UInt8](fileKey)
  }

  /// The tag of a stanza for `keys` whose encapsulated key is `point`: the first bytes of HKDF-Extract-SHA-256,
  /// salted with the stanza's type, over the encapsulated key and the first bytes of the SHA-256 of the two public
  /// halves.
  static func tag(of keys: MacPublicKeys, with point: [UInt8]) -> [UInt8] {
    let keyHash = SHA256.hash(data: keys.bytes).prefix(keyHashSize)
    let extracted = HKDF<SHA256>.extract(inputKeyMaterial: SymmetricKey(data: point + keyHash), salt: info)
    return Array(extracted.prefix(tagSize))
  }

  /// The arguments of a stanza of this type, read with every check that needs no key.
  private struct Parts {
    let tag: [UInt8]
    let encapsulation: [UInt8]
    let point: [UInt8]

    /// The parts of `stanza`, or `nil` when it is of another type. Throws ``Malformed`` when it is of this type and
    /// has other arguments than the four, base64 that is not canonical, a size that is not its part's, a point that
    /// is not on the curve, or a body that is not a wrapped file key.
    init?(_ stanza: AgeStanza) throws {
      guard stanza.type == MacStanza.type else { return nil }
      guard stanza.arguments.count == 4,
        let tag = AgeFormat.decodeBase64(Array(stanza.arguments[1].utf8), count: tagSize),
        let encapsulation = AgeFormat.decodeBase64(Array(stanza.arguments[2].utf8), count: encapsulationSize),
        let point = AgeFormat.decodeBase64(Array(stanza.arguments[3].utf8), count: pointSize),
        (try? P256.KeyAgreement.PublicKey(x963Representation: point)) != nil,
        stanza.body.count == AgeFormat.wrappedFileKeySize
      else { throw Malformed() }
      self.tag = tag
      self.encapsulation = encapsulation
      self.point = point
    }
  }
}
