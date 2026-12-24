import Foundation

/// That a replacement of the recovery key is under way (decision 0006), and the public half of the key that takes the
/// old one's place. No part of it is a secret.
public struct RecoveryReplacement: Equatable, Sendable {
  /// The format this version writes, and the only one it reads.
  public static let format = 1

  /// The public half of the new recovery key.
  public var recovery: RecoveryRecipient

  public init(recovery: RecoveryRecipient) {
    self.recovery = recovery
  }

  // The keys of the note as the store writes it.
  private static let formatKey = "v"
  private static let recoveryKey = "recovery"

  /// The note as the store writes it: JSON with sorted keys, such as `{"recovery":"age1pq1…","v":1}`.
  public func encoded() -> [UInt8] {
    let object: [String: Any] = [Self.formatKey: Self.format, Self.recoveryKey: recovery.text]
    // A dictionary of strings and a number always serializes.
    let data = try! JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
    return Array(data)
  }

  /// Reads a note that the store holds. It is `nil` when this version cannot read it: a later format, another key
  /// than the two, or a text that is no public half of a recovery key.
  public init?(decoding bytes: [UInt8]) {
    guard let object = try? JSONSerialization.jsonObject(with: Data(bytes)) as? [String: Any],
      Set(object.keys) == [Self.formatKey, Self.recoveryKey],
      let version = object[Self.formatKey] as? NSNumber, CFGetTypeID(version) == CFNumberGetTypeID(),
      !CFNumberIsFloatType(version as CFNumber), version.intValue == Self.format,
      let recovery = (object[Self.recoveryKey] as? String).flatMap({ try? RecoveryRecipient(text: $0) })
    else { return nil }
    self.init(recovery: recovery)
  }
}
