/// A cursor over the bytes of a file, which reads the keys and values of the part of TOML that keystow uses
/// (decision 0004).
///
/// It works on UTF-8 bytes: every character of TOML's syntax is ASCII, and no byte of a multi-byte sequence is. Each
/// refusal names the line the cursor is on and never repeats the file's text.
struct TOMLScanner {
  /// How deep inline tables, and the parts of a header, may nest, so that a hostile file cannot exhaust the stack.
  static let maxNesting = 64

  // Every reason this file gives. Each is a fixed phrase: none takes anything from the file's text.
  private static let notUTF8 = "the file is not valid UTF-8"
  private static let notClosed = "a string is not closed"
  private static let badEscape = "a string holds an escape that is not valid"
  private static let notValue = "a value is a string, a boolean, an array of strings or an inline table"
  private static let controlCharacter = "a control character is not allowed"
  private static let trailingText = "something other than a comment follows on the line"
  private static let notKey = "a key is a bare key, a basic string or a literal string"
  private static let dottedKey = "a dotted key is not read; write a table instead"
  private static let noEquals = "a key is not followed by `=`"
  private static let multiLineString = "a string over several lines is not read"
  private static let arrayNotClosed = "an array is not closed"
  private static let arrayNotStrings = "an array holds only strings, separated by commas"
  private static let tableTooDeep = "inline tables are nested too deep"
  private static let tableNotClosed = "an inline table holds pairs separated by commas and closes on its line"
  private static let escapes: [UInt8: UInt8] = [
    UInt8(ascii: "b"): 0x08, UInt8(ascii: "t"): 0x09, UInt8(ascii: "n"): 0x0A, UInt8(ascii: "f"): 0x0C,
    UInt8(ascii: "r"): 0x0D, UInt8(ascii: "\""): 0x22, UInt8(ascii: "\\"): 0x5C,
  ]

  private let bytes: [UInt8]
  private var position = 0
  private var depth = 0

  /// The line the cursor is on, counted from 1.
  private(set) var line = 1

  /// Starts at the first byte of `bytes`, a whole file, which must be valid UTF-8.
  init(_ bytes: [UInt8]) throws {
    self.bytes = bytes
    guard String(validating: bytes, as: UTF8.self) != nil else {
      let lines = bytes.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: false)
      let invalid = lines.firstIndex { String(validating: $0, as: UTF8.self) == nil } ?? 0
      throw TOMLError(line: invalid + 1, reason: Self.notUTF8)
    }
  }

  /// Whether every byte has been read.
  var isAtEnd: Bool { position >= bytes.count }

  /// Whether the cursor is at a line end (LF or CRLF) or at the end of the file. A CR that no LF follows is refused.
  var atLineEnd: Bool {
    get throws {
      switch (peek(), peek(1)) {
      case (nil, _), (UInt8(ascii: "\n"), _), (UInt8(ascii: "\r"), UInt8(ascii: "\n")): true
      case (UInt8(ascii: "\r"), _): throw refusal(Self.controlCharacter)
      default: false
      }
    }
  }

  /// A refusal on the current line.
  func refusal(_ reason: String) -> TOMLError {
    TOMLError(line: line, reason: reason)
  }

  /// Skips spaces and tabs.
  mutating func skipBlank() {
    while let byte = peek(), byte == UInt8(ascii: " ") || byte == UInt8(ascii: "\t") { position += 1 }
  }

  /// Skips a comment, if the cursor is at one, up to the line end. A comment holds no control character.
  mutating func skipComment() throws {
    guard accept("#") else { return }
    while try !atLineEnd {
      guard !Self.isControl(bytes[position]) else { throw refusal(Self.controlCharacter) }
      position += 1
    }
  }

  /// Consumes the line end, or the end of the file; anything else on the line is refused.
  mutating func endLine() throws {
    guard try atLineEnd else { throw refusal(Self.trailingText) }
    skipLineEnd()
  }

  /// Consumes `character` if the cursor is at it.
  mutating func accept(_ character: Unicode.Scalar) -> Bool {
    guard peek() == UInt8(ascii: character) else { return false }
    position += 1
    return true
  }

  /// Reads a bare key, a basic string or a literal string.
  mutating func readKey() throws -> String {
    switch peek() {
    case UInt8(ascii: "\""), UInt8(ascii: "'"):
      return try readString()
    default:
      let start = position
      while let byte = peek(), Self.isBareKeyByte(byte) { position += 1 }
      guard position > start else { throw refusal(Self.notKey) }
      return String(decoding: bytes[start..<position], as: UTF8.self)
    }
  }

  /// Reads `key = value`, with spaces and tabs around each part, and the line the key is on. A dotted key is refused.
  mutating func readPair() throws -> (key: String, value: TOMLValue, line: Int) {
    skipBlank()
    let keyLine = line
    let key = try readKey()
    skipBlank()
    guard peek() != UInt8(ascii: ".") else { throw refusal(Self.dottedKey) }
    guard accept("=") else { throw refusal(Self.noEquals) }
    skipBlank()
    return (key, try readValue(), keyLine)
  }

  /// Reads a string, a boolean, an array of strings or an inline table.
  mutating func readValue() throws -> TOMLValue {
    guard let byte = peek() else { throw refusal(Self.notValue) }
    switch byte {
    case UInt8(ascii: "\""), UInt8(ascii: "'"): return .string(try readString())
    case UInt8(ascii: "["): return try readArray()
    case UInt8(ascii: "{"): return try readInlineTable()
    case UInt8(ascii: "t"), UInt8(ascii: "f"): return try readBoolean()
    default: throw refusal(Self.notValue)
    }
  }

  private func peek(_ offset: Int = 0) -> UInt8? {
    position + offset < bytes.count ? bytes[position + offset] : nil
  }

  private mutating func skipLineEnd() {
    switch peek() {
    case UInt8(ascii: "\r"): position += 2
    case UInt8(ascii: "\n"): position += 1
    default: return
    }
    line += 1
  }

  private static func isControl(_ byte: UInt8) -> Bool {
    (byte < 0x20 && byte != UInt8(ascii: "\t")) || byte == 0x7F
  }

  private static func isBareKeyByte(_ byte: UInt8) -> Bool {
    switch byte {
    case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"),
      UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "_"), UInt8(ascii: "-"):
      true
    default:
      false
    }
  }

  /// Reads a string on one line, with the quote at the cursor: basic with escapes, or literal without.
  private mutating func readString() throws -> String {
    let quote = bytes[position]
    guard !bytes[position...].starts(with: [quote, quote, quote]) else { throw refusal(Self.multiLineString) }
    position += 1
    var content: [UInt8] = []
    while true {
      guard let byte = peek() else { throw refusal(Self.notClosed) }
      if byte == quote {
        position += 1
        return String(decoding: content, as: UTF8.self)
      } else if Self.isControl(byte) {
        let atLineEnd = byte == UInt8(ascii: "\n") || (byte == UInt8(ascii: "\r") && peek(1) == UInt8(ascii: "\n"))
        throw refusal(atLineEnd ? Self.notClosed : Self.controlCharacter)
      } else if byte == UInt8(ascii: "\\") && quote == UInt8(ascii: "\"") {
        position += 1
        content += try readEscape()
      } else {
        content.append(byte)
        position += 1
      }
    }
  }

  /// Reads what follows a `\` in a basic string, and returns the UTF-8 bytes it stands for.
  private mutating func readEscape() throws -> [UInt8] {
    guard let byte = peek() else { throw refusal(Self.notClosed) }
    position += 1
    switch byte {
    case UInt8(ascii: "u"): return try readUnicodeEscape(digits: 4)
    case UInt8(ascii: "U"): return try readUnicodeEscape(digits: 8)
    default:
      guard let replacement = Self.escapes[byte] else { throw refusal(Self.badEscape) }
      return [replacement]
    }
  }

  /// Reads `digits` hex digits, which must name a Unicode scalar value: no surrogate, and nothing above U+10FFFF.
  private mutating func readUnicodeEscape(digits: Int) throws -> [UInt8] {
    var code: UInt32 = 0
    for _ in 0..<digits {
      guard let byte = peek(), let digit = Character(Unicode.Scalar(byte)).hexDigitValue else {
        throw refusal(Self.badEscape)
      }
      code = code << 4 | UInt32(digit)
      position += 1
    }
    guard let scalar = Unicode.Scalar(code) else { throw refusal(Self.badEscape) }
    return Array(String(scalar).utf8)
  }

  /// Reads `true` or `false`, which a space, a line end, `,`, `]`, `}` or `#` must follow.
  private mutating func readBoolean() throws -> TOMLValue {
    for (word, value) in [("true", true), ("false", false)] where bytes[position...].starts(with: word.utf8) {
      let end = position + word.utf8.count
      if end < bytes.count, !" \t\r\n,]}#".utf8.contains(bytes[end]) { break }
      position = end
      return .boolean(value)
    }
    throw refusal(Self.notValue)
  }

  /// Skips spaces, tabs, line ends and comments, as between the parts of an array.
  private mutating func skipArrayGap() throws {
    while true {
      skipBlank()
      try skipComment()
      guard try atLineEnd, !isAtEnd else { return }
      skipLineEnd()
    }
  }

  /// Reads an array, which holds strings only.
  private mutating func readArray() throws -> TOMLValue {
    position += 1
    var items: [String] = []
    while true {
      try skipArrayGap()
      if accept("]") { return .strings(items) }
      switch peek() {
      case UInt8(ascii: "\""), UInt8(ascii: "'"): items.append(try readString())
      case nil: throw refusal(Self.arrayNotClosed)
      default: throw refusal(Self.arrayNotStrings)
      }
      try skipArrayGap()
      if accept("]") { return .strings(items) }
      guard accept(",") else { throw refusal(isAtEnd ? Self.arrayNotClosed : Self.arrayNotStrings) }
    }
  }

  /// Reads an inline table, which stays on one line, unless an array that it holds spans several.
  private mutating func readInlineTable() throws -> TOMLValue {
    guard depth < Self.maxNesting else { throw refusal(Self.tableTooDeep) }
    depth += 1
    defer { depth -= 1 }
    position += 1
    var table = TOMLTable()
    skipBlank()
    if accept("}") { return .table(table) }
    while true {
      let pair = try readPair()
      try table.add(pair.key, pair.value, line: pair.line)
      skipBlank()
      if accept("}") { return .table(table) }
      guard accept(",") else { throw refusal(Self.tableNotClosed) }
    }
  }
}
