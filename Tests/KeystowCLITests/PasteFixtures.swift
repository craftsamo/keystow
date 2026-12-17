@testable import KeystowCLI

/// What the tests give a paste with, in a buffer of its own.
extension Key {
  /// A paste that brings `bytes`, in a buffer of its own.
  static func pasted(_ bytes: [UInt8]) -> Key { .paste(SecretBytes(copying: bytes)) }

  /// A paste that brings `text`.
  static func pasted(_ text: String) -> Key { .pasted(Array(text.utf8)) }
}
