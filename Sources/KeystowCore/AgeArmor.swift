import Foundation

/// The armored form of an age file (c2sp.org/age): the strict PEM encoding of RFC 7468 with the label
/// `AGE ENCRYPTED FILE`, which is text. A sealed value is kept in it (decision 0006).
///
/// The armor is read as the format's reference implementation reads it. Nothing but white space may stand before the
/// first line and after the last, a line ends with a line feed that a carriage return may precede, every line of
/// base64 but the last has 64 columns, and the base64 is canonical, with its padding. Read any more loosely, an
/// armored file could be changed without its content changing.
enum AgeArmor {
  /// The text is no armored age file.
  struct Malformed: Error, Equatable, Sendable {}

  /// The first line and the last, without their line feeds.
  static let firstLine = Array("-----BEGIN AGE ENCRYPTED FILE-----".utf8)
  static let lastLine = Array("-----END AGE ENCRYPTED FILE-----".utf8)
  /// The columns of a full line of base64.
  static let lineLength = 64
  /// How much white space may stand before the first line, and how much after the last, in bytes.
  static let mostWhitespace = 1024

  private static let padding = UInt8(ascii: "=")

  /// `file` in the armored form: the first line, the base64 in lines of 64 columns, and the last line.
  static func encode(_ file: [UInt8]) -> String {
    let base64 = Data(file).base64EncodedString(options: [.lineLength64Characters, .endLineWithLineFeed])
    let first = String(decoding: firstLine, as: UTF8.self)
    let last = String(decoding: lastLine, as: UTF8.self)
    return first + "\n" + (base64.isEmpty ? "" : base64 + "\n") + last + "\n"
  }

  /// The file that the armored `text` holds. Throws ``Malformed``.
  static func decode(_ text: [UInt8]) throws -> [UInt8] {
    var position = 0
    /// The next line without its end, or `nil` when the text has no more. The last line may lack its line feed.
    func nextLine() -> ArraySlice<UInt8>? {
      guard position < text.count else { return nil }
      let end = text[position...].firstIndex(of: AgeFormat.lineFeed) ?? text.count
      var line = text[position..<end]
      position = min(end + 1, text.count)
      if line.last == AgeFormat.carriageReturn { line = line.dropLast() }
      return line
    }

    var leading = 0
    while true {
      guard let line = nextLine() else { throw Malformed() }
      if line.elementsEqual(firstLine) { break }
      leading += line.count + 1
      guard line.allSatisfy(isWhitespace), leading <= mostWhitespace else { throw Malformed() }
    }

    var base64: [UInt8] = []
    var sawTheShortLine = false
    while true {
      guard let line = nextLine() else { throw Malformed() }
      if line.elementsEqual(lastLine) { break }
      // A line shorter than the others is the last line of base64, and no line is empty.
      guard !sawTheShortLine, !line.isEmpty, line.count <= lineLength else { throw Malformed() }
      guard line.allSatisfy({ AgeFormat.isBase64Character($0) || $0 == padding }) else { throw Malformed() }
      sawTheShortLine = line.count < lineLength
      base64 += line
    }

    let trailing = text[position...]
    guard trailing.count < mostWhitespace, trailing.allSatisfy(isWhitespace) else { throw Malformed() }

    // Padding anywhere but at the end fails to decode, and bits that the padding should have cleared fail to encode
    // back to the same text.
    let string = String(decoding: base64, as: UTF8.self)
    guard let data = Data(base64Encoded: string), data.base64EncodedString() == string else { throw Malformed() }
    return [UInt8](data)
  }

  /// Whether `byte` is white space, as it may stand around an armored file.
  private static func isWhitespace(_ byte: UInt8) -> Bool {
    switch byte {
    case AgeFormat.space, AgeFormat.lineFeed, AgeFormat.carriageReturn, UInt8(ascii: "\t"), 0x0b, 0x0c: true
    default: false
    }
  }
}
