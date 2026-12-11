/// Bech32 as BIP173 has it, without its limit of 90 characters, which is how the age format writes its keys: a
/// prefix that says what the text is, a `1`, the bytes in an alphabet of 32 characters, and six characters of
/// checksum.
enum Bech32 {
  /// Why a text does not hold bytes under the prefix that was asked for.
  enum Failure: Error, Equatable, Sendable {
    /// The text does not begin with the prefix and a `1`, mixes upper and lower case, or holds a character that is
    /// not of the alphabet.
    case notOfThisKind
    /// The text is written as asked, and its checksum does not hold: a character is wrong, missing or added.
    case checksum
  }

  /// The alphabet: the character of each value from 0 to 31.
  private static let alphabet = Array("qpzry9x8gf2tvdw0s3jn54khce6mua7l".utf8)
  private static let checksumLength = 6
  /// The bits of a value of the alphabet, and of a byte.
  private static let valueBits: UInt32 = 5
  private static let byteBits: UInt32 = 8
  private static let generators: [UInt32] = [0x3b6a_57b2, 0x2650_8e6d, 0x1ea1_19fa, 0x3d42_33dd, 0x2a14_62b3]

  /// The checksum's polynomial over `values`, which is 1 for a text whose checksum holds.
  private static func polymod(_ values: [UInt8]) -> UInt32 {
    var checksum: UInt32 = 1
    for value in values {
      let top = checksum >> 25
      checksum = (checksum & 0x1ff_ffff) << 5 ^ UInt32(value)
      for (index, generator) in generators.enumerated() where (top >> UInt32(index)) & 1 == 1 {
        checksum ^= generator
      }
    }
    return checksum
  }

  /// `prefix` as the checksum takes it in: the high bits of each character, a zero, and the low bits.
  private static func expanded(_ prefix: String) -> [UInt8] {
    prefix.utf8.map { $0 >> 5 } + [0] + prefix.utf8.map { $0 & 31 }
  }

  /// `bytes` after `prefix`, which is given in lower case, with their checksum, in lower case or in upper case.
  static func encode(_ bytes: [UInt8], prefix: String, uppercase: Bool) -> String {
    var values: [UInt8] = []
    var accumulator: UInt32 = 0
    var bits: UInt32 = 0
    for byte in bytes {
      accumulator = (accumulator << byteBits) | UInt32(byte)
      bits += byteBits
      while bits >= valueBits {
        bits -= valueBits
        values.append(UInt8((accumulator >> bits) & 31))
      }
      accumulator &= (1 << bits) - 1
    }
    if bits > 0 { values.append(UInt8((accumulator << (valueBits - bits)) & 31)) }
    return text(of: values, prefix: prefix, uppercase: uppercase)
  }

  /// `values`, each from 0 to 31, after `prefix`, with their checksum.
  static func text(of values: [UInt8], prefix: String, uppercase: Bool) -> String {
    let checksum = polymod(expanded(prefix) + values + [UInt8](repeating: 0, count: checksumLength)) ^ 1
    let tail = (0..<checksumLength).map { UInt8((checksum >> (5 * UInt32(checksumLength - 1 - $0))) & 31) }
    let text = prefix + "1" + String(decoding: (values + tail).map { alphabet[Int($0)] }, as: UTF8.self)
    return uppercase ? text.uppercased() : text
  }

  /// The bytes that `text` holds after `prefix`, which is given in lower case. Throws a ``Failure``.
  static func decode(_ text: String, prefix: String) throws -> [UInt8] {
    let lowered = text.lowercased()
    guard text == lowered || text == text.uppercased() else { throw Failure.notOfThisKind }
    guard let separator = lowered.lastIndex(of: "1"), lowered[..<separator] == prefix else {
      throw Failure.notOfThisKind
    }
    var values: [UInt8] = []
    for character in lowered[lowered.index(after: separator)...].utf8 {
      guard let value = alphabet.firstIndex(of: character) else { throw Failure.notOfThisKind }
      values.append(UInt8(value))
    }
    guard values.count >= checksumLength, polymod(expanded(prefix) + values) == 1 else { throw Failure.checksum }

    var bytes: [UInt8] = []
    var accumulator: UInt32 = 0
    var bits: UInt32 = 0
    for value in values.dropLast(checksumLength) {
      accumulator = (accumulator << valueBits) | UInt32(value)
      bits += valueBits
      if bits >= byteBits {
        bits -= byteBits
        bytes.append(UInt8((accumulator >> bits) & 0xff))
      }
      accumulator &= (1 << bits) - 1
    }
    // What is left after the last byte is padding: fewer bits than a value has, all of them zero.
    guard bits < valueBits, accumulator == 0 else { throw Failure.notOfThisKind }
    return bytes
  }
}
