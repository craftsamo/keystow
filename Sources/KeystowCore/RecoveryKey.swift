import CryptoKit
import Foundation

/// A recovery key of the Touch ID tier (decision 0006): an identity of age's post-quantum kind, which opens every
/// protected value without the Mac that sealed it.
///
/// Its private half is 32 bytes, written `AGE-SECRET-KEY-PQ-1…` in 77 characters, as `age-keygen -pq` writes one.
/// keystow shows that text once and keeps it nowhere. It never shows itself when printed, dumped or reflected.
public struct RecoveryKey: Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
  /// Why a text is not a recovery key.
  public enum Failure: Error, Equatable, Sendable {
    /// The text is not written as a recovery key is.
    case notARecoveryKey
    /// The text is written as a recovery key is, and its checksum does not hold: a character is wrong, missing or
    /// added.
    case mistyped
  }

  /// What the private half begins with, before the `1` of Bech32, in lower case.
  private static let prefix = "age-secret-key-pq-"
  /// The size of the seed that the key is made from, in bytes.
  private static let seedSize = 32

  /// The key: ML-KEM-768 with X25519.
  let key: XWingMLKEM768X25519.PrivateKey

  /// A new key, from the system's generator of random numbers.
  public init() throws {
    key = try XWingMLKEM768X25519.PrivateKey.generate()
  }

  /// The key that `text` names, with the white space around it left out. Upper case and lower case both read, as
  /// Bech32 has it, and a text that mixes them does not. Throws a ``Failure``.
  public init(text: String) throws {
    let seed: [UInt8]
    do {
      seed = try Bech32.decode(text.trimmingCharacters(in: .whitespacesAndNewlines), prefix: Self.prefix)
    } catch Bech32.Failure.checksum {
      throw Failure.mistyped
    } catch {
      throw Failure.notARecoveryKey
    }
    guard seed.count == Self.seedSize,
      let key = try? XWingMLKEM768X25519.PrivateKey(seedRepresentation: Data(seed), publicKey: nil)
    else { throw Failure.notARecoveryKey }
    self.key = key
  }

  /// The private half as text, `AGE-SECRET-KEY-PQ-1…`: the secret that opens every protected value. Nothing but the
  /// one screen that shows it to its owner may hold it.
  public var text: String {
    Bech32.encode([UInt8](key.seedRepresentation), prefix: Self.prefix, uppercase: true)
  }

  /// The public half, which values are sealed to.
  public var recipient: RecoveryRecipient { RecoveryRecipient(key: key.publicKey) }

  public var description: String { "<recovery key>" }
  public var debugDescription: String { "<recovery key>" }
  public var customMirror: Mirror { Mirror(self, children: [:]) }
}

/// The public half of a recovery key, written `age1pq1…` in 1,959 characters. A value is sealed to it, and it is no
/// secret: the store keeps it (decision 0006).
public struct RecoveryRecipient: Equatable, Sendable {
  /// The text is not the public half of a recovery key.
  public struct NotARecipient: Error, Equatable, Sendable {}

  /// What the public half begins with, before the `1` of Bech32.
  private static let prefix = "age1pq"

  /// The key: ML-KEM-768 with X25519.
  let key: XWingMLKEM768X25519.PublicKey

  init(key: XWingMLKEM768X25519.PublicKey) {
    self.key = key
  }

  /// The public half that `text` names. Throws ``NotARecipient``.
  public init(text: String) throws {
    guard let bytes = try? Bech32.decode(text, prefix: Self.prefix),
      let key = try? XWingMLKEM768X25519.PublicKey(rawRepresentation: Data(bytes))
    else { throw NotARecipient() }
    self.key = key
  }

  /// The public half as text, `age1pq1…`.
  public var text: String {
    Bech32.encode([UInt8](key.rawRepresentation), prefix: Self.prefix, uppercase: false)
  }

  public static func == (one: RecoveryRecipient, other: RecoveryRecipient) -> Bool {
    one.key.rawRepresentation == other.key.rawRepresentation
  }
}
