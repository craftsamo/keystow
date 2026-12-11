import CryptoKit
import Foundation

/// One recipient stanza of an age header: a way of finding the file key, for whoever holds what its type asks for.
struct AgeStanza: Equatable, Sendable {
  /// The arguments of the stanza's first line: at least one, each of visible ASCII characters.
  let arguments: [String]
  /// The bytes that the lines after the first hold.
  let body: [UInt8]

  /// The stanza's type, which is its first argument.
  var type: String { arguments[0] }
}

/// The header of an age file of version 1 (c2sp.org/age): the version line, one stanza or more, and the line of the
/// MAC, read with every check that the format's grammar asks for.
struct AgeHeader: Equatable, Sendable {
  /// The bytes are no header that the format allows.
  struct Malformed: Error, Equatable, Sendable {}

  /// The first line of a file, without its line feed.
  static let versionLine = Array("age-encryption.org/v1".utf8)
  /// What a stanza's first line begins with, and what the line of the MAC begins with.
  private static let stanzaPrefix = Array("-> ".utf8)
  private static let macMark = Array("---".utf8)
  /// The columns of a full line of a stanza's body. A shorter line, which may be empty, ends the body.
  static let lineLength = 64

  /// The stanzas, in the order of the file.
  let stanzas: [AgeStanza]
  /// The MAC of the header, 32 bytes.
  let mac: [UInt8]
  /// How many bytes from the start of the file the MAC covers: through the `---` of the last line.
  let authenticatedLength: Int
  /// Where the payload begins: after the last line.
  let payloadStart: Int

  /// Reads the header that `file` begins with. Throws ``Malformed``.
  init(parsing file: [UInt8]) throws {
    var position = 0
    /// The next line without its line feed, which must be there.
    func nextLine() throws -> ArraySlice<UInt8> {
      guard let end = file[position...].firstIndex(of: AgeFormat.lineFeed) else { throw Malformed() }
      defer { position = end + 1 }
      return file[position..<end]
    }

    guard try nextLine().elementsEqual(Self.versionLine) else { throw Malformed() }
    var stanzas: [AgeStanza] = []
    var lineStart = position
    var line = try nextLine()
    while line.starts(with: Self.stanzaPrefix) {
      let arguments = line.dropFirst(Self.stanzaPrefix.count)
        .split(separator: AgeFormat.space, omittingEmptySubsequences: false)
      guard arguments.allSatisfy({ !$0.isEmpty && $0.allSatisfy(Self.isVisible) }) else { throw Malformed() }
      var text: [UInt8] = []
      while true {
        let bodyLine = try nextLine()
        guard bodyLine.count <= Self.lineLength, bodyLine.allSatisfy(AgeFormat.isBase64Character) else {
          throw Malformed()
        }
        text += bodyLine
        if bodyLine.count < Self.lineLength { break }
      }
      guard let body = AgeFormat.decodeBase64(text) else { throw Malformed() }
      stanzas.append(AgeStanza(arguments: arguments.map { String(decoding: $0, as: UTF8.self) }, body: body))
      lineStart = position
      line = try nextLine()
    }

    let macPrefix = Self.macMark + [AgeFormat.space]
    guard !stanzas.isEmpty, line.starts(with: macPrefix),
      let mac = AgeFormat.decodeBase64(line.dropFirst(macPrefix.count), count: AgeFormat.keySize)
    else { throw Malformed() }
    self.stanzas = stanzas
    self.mac = mac
    authenticatedLength = lineStart + Self.macMark.count
    payloadStart = position
  }

  /// Whether the header's MAC is the one that `fileKey` gives for `file`, the file that the header was read from.
  func isAuthentic(in file: [UInt8], fileKey: [UInt8]) -> Bool {
    HMAC<SHA256>.isValidAuthenticationCode(
      mac, authenticating: file[..<authenticatedLength], using: AgeFormat.macKey(fileKey))
  }

  /// The bytes of a header that holds `stanzas`, ended by its MAC under `fileKey`.
  static func bytes(holding stanzas: [AgeStanza], fileKey: [UInt8]) -> [UInt8] {
    var header = versionLine + [AgeFormat.lineFeed]
    for stanza in stanzas {
      header += stanzaPrefix + Array(stanza.arguments.joined(separator: " ").utf8) + [AgeFormat.lineFeed]
      let text = Array(AgeFormat.encodeBase64(stanza.body).utf8)
      // A body ends with a line of fewer than 64 characters, which is empty when the body fills its lines.
      for start in stride(from: 0, through: text.count, by: lineLength) {
        header += text[start..<min(start + lineLength, text.count)] + [AgeFormat.lineFeed]
      }
    }
    header += macMark
    let mac = HMAC<SHA256>.authenticationCode(for: header, using: AgeFormat.macKey(fileKey))
    return header + [AgeFormat.space] + Array(AgeFormat.encodeBase64(mac).utf8) + [AgeFormat.lineFeed]
  }

  /// Whether `byte` is a visible ASCII character, which is what an argument is made of.
  private static func isVisible(_ byte: UInt8) -> Bool { (0x21...0x7e).contains(byte) }
}
