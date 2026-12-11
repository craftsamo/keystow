import CryptoKit
import Foundation

/// What the parts of the age format (c2sp.org/age) share: the file key, the keys that are derived from it, and the
/// base64 that the header is written in.
enum AgeFormat {
  /// The size of a file key, in bytes.
  static let fileKeySize = 16
  /// The size of a key that is derived from the file key, and of the header's MAC, in bytes.
  static let keySize = 32
  /// The size of the tag of ChaCha20-Poly1305, in bytes.
  static let tagSize = 16
  /// The size of a ChaCha20-Poly1305 nonce, in bytes.
  static let chaChaNonceSize = 12
  /// What a file key wrapped with ChaCha20-Poly1305 takes, which is the body of a stanza: the key and its tag.
  static let wrappedFileKeySize = fileKeySize + tagSize

  static let lineFeed = UInt8(ascii: "\n")
  static let carriageReturn = UInt8(ascii: "\r")
  static let space = UInt8(ascii: " ")

  /// The info of the key that the header's MAC is under.
  private static let headerInfo = Array("header".utf8)

  /// A new file key, from the system's generator of random numbers.
  static func newFileKey() -> [UInt8] { random(fileKeySize) }

  /// `count` bytes from the system's generator of random numbers.
  static func random(_ count: Int) -> [UInt8] {
    var generator = SystemRandomNumberGenerator()
    return (0..<count).map { _ in UInt8.random(in: .min ... .max, using: &generator) }
  }

  /// HKDF-SHA-256 of `fileKey`, 32 bytes, as the format derives the key of the MAC and the key of the payload.
  static func derivedKey(_ fileKey: [UInt8], salt: [UInt8], info: [UInt8]) -> SymmetricKey {
    HKDF<SHA256>.deriveKey(
      inputKeyMaterial: SymmetricKey(data: fileKey), salt: salt, info: info, outputByteCount: keySize)
  }

  /// The key that the header's MAC is under.
  static func macKey(_ fileKey: [UInt8]) -> SymmetricKey { derivedKey(fileKey, salt: [], info: headerInfo) }

  /// Whether `byte` is a character of base64, apart from its padding.
  static func isBase64Character(_ byte: UInt8) -> Bool {
    switch byte {
    case UInt8(ascii: "A")...UInt8(ascii: "Z"), UInt8(ascii: "a")...UInt8(ascii: "z"),
      UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "+"), UInt8(ascii: "/"):
      true
    default: false
    }
  }

  /// `bytes` in base64 without padding, as the header writes it.
  static func encodeBase64(_ bytes: some Sequence<UInt8>) -> String {
    Data(bytes).base64EncodedString().replacingOccurrences(of: "=", with: "")
  }

  /// The bytes that `text` holds, when it is canonical base64 without padding: what encodes back to the same text.
  /// With a `count`, the bytes must be that many.
  static func decodeBase64(_ text: some Collection<UInt8>, count: Int? = nil) -> [UInt8]? {
    guard text.allSatisfy(isBase64Character) else { return nil }
    let string = String(decoding: text, as: UTF8.self)
    let padded = string + String(repeating: "=", count: (4 - string.count % 4) % 4)
    guard let data = Data(base64Encoded: padded), encodeBase64(data) == string else { return nil }
    if let count, data.count != count { return nil }
    return [UInt8](data)
  }
}
