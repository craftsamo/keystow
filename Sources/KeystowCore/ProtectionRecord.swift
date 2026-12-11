import Foundation

/// What restores a Mac's two keys of the Secure Enclave (decision 0006): the representation that CryptoKit gives of
/// each key, which only the Secure Enclave that made the key can use. Neither is a secret, and neither is the key:
/// without them the keys are gone.
public struct MacKeyRepresentations: Equatable, Sendable {
  /// What restores the P-256 key.
  public let curve: [UInt8]
  /// What restores the ML-KEM-768 key.
  public let lattice: [UInt8]

  public init(curve: [UInt8], lattice: [UInt8]) {
    self.curve = curve
    self.lattice = lattice
  }
}

/// The store's record of its keys (decision 0006): what restores the Mac's two keys, and the public half of the
/// recovery key. A protected value is sealed to what the record names. None of the three is a secret.
public struct ProtectionRecord: Equatable, Sendable {
  /// The format this version writes, and the only one it reads.
  public static let format = 1

  /// What restores the Mac's two keys.
  public var keys: MacKeyRepresentations
  /// The public half of the recovery key.
  public var recovery: RecoveryRecipient

  public init(keys: MacKeyRepresentations, recovery: RecoveryRecipient) {
    self.keys = keys
    self.recovery = recovery
  }

  // The keys of the record as the store writes it.
  private static let formatKey = "v"
  private static let curveKey = "curve"
  private static let latticeKey = "lattice"
  private static let recoveryKey = "recovery"

  /// The record as the store writes it: JSON with sorted keys, such as
  /// `{"curve":"…","lattice":"…","recovery":"age1pq1…","v":1}`, with what restores each key in base64.
  public func encoded() -> [UInt8] {
    let object: [String: Any] = [
      Self.formatKey: Self.format, Self.curveKey: Data(keys.curve).base64EncodedString(),
      Self.latticeKey: Data(keys.lattice).base64EncodedString(), Self.recoveryKey: recovery.text,
    ]
    // A dictionary of strings and a number always serializes.
    let data = try! JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
    return Array(data)
  }

  /// Reads a record that the store holds. It is `nil` when this version cannot read it: a later format, another key
  /// than the four, base64 that is not canonical or holds nothing, or a text that is no public half of a recovery
  /// key.
  public init?(decoding bytes: [UInt8]) {
    guard let object = try? JSONSerialization.jsonObject(with: Data(bytes)) as? [String: Any],
      Set(object.keys) == [Self.formatKey, Self.curveKey, Self.latticeKey, Self.recoveryKey],
      let version = object[Self.formatKey] as? NSNumber, CFGetTypeID(version) == CFNumberGetTypeID(),
      !CFNumberIsFloatType(version as CFNumber), version.intValue == Self.format,
      let curve = (object[Self.curveKey] as? String).flatMap(Self.bytes),
      let lattice = (object[Self.latticeKey] as? String).flatMap(Self.bytes),
      let recovery = (object[Self.recoveryKey] as? String).flatMap({ try? RecoveryRecipient(text: $0) })
    else { return nil }
    self.init(keys: MacKeyRepresentations(curve: curve, lattice: lattice), recovery: recovery)
  }

  /// The bytes that `text` holds, when it is canonical base64 of at least one byte.
  private static func bytes(_ text: String) -> [UInt8]? {
    guard let data = Data(base64Encoded: text), !data.isEmpty, data.base64EncodedString() == text else { return nil }
    return [UInt8](data)
  }
}
