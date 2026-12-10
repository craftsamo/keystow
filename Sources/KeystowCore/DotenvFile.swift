/// The variables of a dotenv file as decision 0005 reads one: a line is taken only when the common readers of dotenv
/// read it to the same value, and every other line is left out, with the reason. No reader's grammar is followed
/// where they differ, so nothing is guessed.
public struct DotenvFile: Equatable, Sendable {
  /// A variable that was taken.
  public struct Variable: Equatable, Sendable {
    public let name: String
    /// The line its assignment begins on, counted from 1.
    public let line: Int
    /// Its value, in UTF-8.
    public let value: [UInt8]
  }

  /// Why a line was left out.
  public enum Reason: Equatable, Sendable, CaseIterable {
    case empty, dollar, backslash, hash, controlCharacter, otherWhiteSpace, backticks, unclosedQuote, afterQuote,
      colon, givenTwice, notAnAssignment

    /// The reason as a message gives it: a fixed phrase that takes nothing from the file.
    public var phrase: String {
      switch self {
      case .empty: "it has no value"
      case .dollar: "its value holds a $, which readers of dotenv expand in different ways"
      case .backslash: "its value holds a backslash that readers of dotenv read in different ways"
      case .hash:
        "its value holds a # with no blank before it, which some readers of dotenv take for a comment"
      case .controlCharacter: "its value holds a control character"
      case .otherWhiteSpace:
        "its value begins or ends with white space that only some readers of dotenv remove"
      case .backticks: "its value is in backticks, which only some readers of dotenv take for quotes"
      case .unclosedQuote: "nothing closes the quote that its value begins with"
      case .afterQuote: "something other than a comment follows the quote that closes its value"
      case .colon: "it is written KEY: value, which only some readers of dotenv take"
      case .givenTwice: "the file gives it more than once"
      case .notAnAssignment: "it is not KEY=value"
      }
    }
  }

  /// A line that was left out.
  public struct LeftOut: Equatable, Sendable {
    public let line: Int
    /// Its variable, when the line names one.
    public let name: String?
    public let reason: Reason

    /// Whether it was left out for anything but an empty value, so that the file was not taken whole.
    public var isRefusal: Bool { reason != .empty }

    /// The line for standard error, without the `keystow: ` in front. It names the file, the line and the variable,
    /// and never the line's text.
    public func message(file path: String) -> String {
      let subject = name.map { "line \(line): \($0) is" } ?? "line \(line) is"
      return "\(DisplayText.escaped(path)): \(subject) left out: \(reason.phrase)"
    }
  }

  /// The variables that were taken, in the order of their lines.
  public let variables: [Variable]
  /// The lines that were left out, in order.
  public let leftOut: [LeftOut]

  /// Reads `bytes`, a file's content, which must be UTF-8.
  public init(_ bytes: [UInt8]) {
    var reader = Reader(bytes)
    reader.readAll()
    var counts: [String: Int] = [:]
    for entry in reader.entries { if let name = entry.name { counts[name, default: 0] += 1 } }
    var variables: [Variable] = []
    var leftOut: [LeftOut] = []
    for entry in reader.entries {
      switch entry {
      case .variable(let variable) where counts[variable.name] == 1:
        variables.append(variable)
      case .variable(let variable):
        leftOut.append(LeftOut(line: variable.line, name: variable.name, reason: .givenTwice))
      case .leftOut(let line) where line.name.map({ counts[$0] == 1 }) ?? true:
        leftOut.append(line)
      case .leftOut(let line):
        leftOut.append(LeftOut(line: line.line, name: line.name, reason: .givenTwice))
      }
    }
    self.variables = variables
    self.leftOut = leftOut
  }

  private static let notUTF8 = "the file is not UTF-8"

  /// The file at `path`, or nil when there is none. Throws `KeystowError.unreadableFile` when it cannot be read
  /// (everything `FileContents.read` refuses, the 1 MiB limit included) or is not UTF-8.
  public static func read(_ path: String) throws -> DotenvFile? {
    guard let bytes = try FileContents.read(path) else { return nil }
    guard String(validating: bytes, as: UTF8.self) != nil else {
      throw KeystowError.unreadableFile(path: path, line: nil, reason: notUTF8)
    }
    return DotenvFile(bytes)
  }
}

/// A line of a file, taken or left out, in the order the lines come.
private enum Entry {
  case variable(DotenvFile.Variable)
  case leftOut(DotenvFile.LeftOut)

  /// The name the line gives, when it gives one.
  var name: String? {
    switch self {
    case .variable(let variable): variable.name
    case .leftOut(let line): line.name
    }
  }
}

/// What came of a value: its bytes, or the reason it is left out.
private enum Outcome {
  case taken([UInt8])
  case left(DotenvFile.Reason)
}

/// The grammar of decision 0005, read over a file's bytes.
private struct Reader {
  private static let lineFeed = UInt8(ascii: "\n")
  private static let carriageReturn = UInt8(ascii: "\r")
  private static let space = UInt8(ascii: " ")
  private static let tab = UInt8(ascii: "\t")
  private static let hash = UInt8(ascii: "#")
  private static let dollar = UInt8(ascii: "$")
  private static let backslash = UInt8(ascii: "\\")
  private static let equals = UInt8(ascii: "=")
  private static let colon = UInt8(ascii: ":")
  private static let backtick = UInt8(ascii: "`")
  private static let singleQuote = UInt8(ascii: "'")
  private static let doubleQuote = UInt8(ascii: "\"")
  private static let letterN = UInt8(ascii: "n")
  private static let nul: UInt8 = 0
  private static let delete: UInt8 = 0x7F
  private static let exportKeyword = Array("export".utf8)

  /// The byte order mark, which no reader agrees on, as a scalar.
  private static let byteOrderMark: Unicode.Scalar = "\u{FEFF}"

  let bytes: [UInt8]
  private(set) var entries: [Entry] = []

  init(_ bytes: [UInt8]) {
    self.bytes = bytes
  }

  /// Reads every line, counting the lines that a quoted value spans.
  mutating func readAll() {
    var start = 0
    var line = 1
    while start < bytes.count {
      let resume = readLine(at: start, number: line)
      line += bytes[start..<resume].count(where: { $0 == Self.lineFeed })
      start = resume
    }
  }

  // MARK: Lines

  /// Reads the line that begins at `start`, and returns where reading goes on.
  private mutating func readLine(at start: Int, number: Int) -> Int {
    let end = lineEnd(from: start)
    let next = min(end + 1, bytes.count)
    let content = contentEnd(lineEnd: end, after: start)
    let first = skipBlanks(from: start, to: content)
    guard first < content, bytes[first] != Self.hash else { return next }
    let exported = exportedKey(at: first, to: content)
    guard let (key, separator) = exported ?? keyAndSeparator(at: first, to: content) else {
      entries.append(.leftOut(.init(line: number, name: nil, reason: .notAnAssignment)))
      return next
    }
    guard case .assignment(let valueStart) = separator else {
      record(.left(.colon), name: key, line: number)
      return next
    }
    let value = skipBlanks(from: valueStart, to: content)
    guard value < content else {
      record(.left(.empty), name: key, line: number)
      return next
    }
    switch bytes[value] {
    case Self.backtick:
      record(.left(.backticks), name: key, line: number)
    case Self.singleQuote, Self.doubleQuote:
      return readQuoted(from: value, key: key, line: number, next: next)
    default:
      record(Self.unquoted(bytes[valueStart..<content]), name: key, line: number)
    }
    return next
  }

  /// Reads a quoted value whose opening quote is at `open`, and returns where reading goes on: after the line that
  /// holds the closing quote when the quoted text was read, and after the assignment's own line when it was not.
  private mutating func readQuoted(from open: Int, key: String, line: Int, next: Int) -> Int {
    let quote = bytes[open]
    guard let close = bytes[(open + 1)...].firstIndex(of: quote) else {
      record(.left(.unclosedQuote), name: key, line: line)
      return next
    }
    let closeLineEnd = lineEnd(from: close)
    let closeContent = contentEnd(lineEnd: closeLineEnd, after: close)
    let rest = skipBlanks(from: close + 1, to: closeContent)
    guard rest == closeContent || bytes[rest] == Self.hash else {
      record(.left(.afterQuote), name: key, line: line)
      return next
    }
    record(Self.quoted(bytes[(open + 1)..<close], doubleQuoted: quote == Self.doubleQuote), name: key, line: line)
    return min(closeLineEnd + 1, bytes.count)
  }

  private mutating func record(_ outcome: Outcome, name: String, line: Int) {
    switch outcome {
    case .taken(let value): entries.append(.variable(.init(name: name, line: line, value: value)))
    case .left(let reason): entries.append(.leftOut(.init(line: line, name: name, reason: reason)))
    }
  }

  // MARK: Keys

  /// What stands between a key and its value.
  private enum Separator {
    /// `=`, with the value's raw bytes beginning at the index.
    case assignment(valueStart: Int)
    /// `:` and a blank, which only some readers take.
    case colon
  }

  /// The key and separator after `export` and the blanks that follow it, when `export` and a blank stand at `start`
  /// and a key and separator follow them.
  private func exportedKey(at start: Int, to end: Int) -> (String, Separator)? {
    let keyword = Self.exportKeyword
    let after = start + keyword.count
    guard after < end, bytes[start..<after].elementsEqual(keyword), isBlank(bytes[after]) else { return nil }
    return keyAndSeparator(at: skipBlanks(from: after, to: end), to: end)
  }

  /// A key at `start`, and the `=` after it and any blanks, or the `:` and a blank that follow it directly.
  private func keyAndSeparator(at start: Int, to end: Int) -> (String, Separator)? {
    var cursor = start
    while cursor < end, isKeyByte(bytes[cursor]) { cursor += 1 }
    guard cursor > start else { return nil }
    let key = String(decoding: bytes[start..<cursor], as: UTF8.self)
    let afterBlanks = skipBlanks(from: cursor, to: end)
    if afterBlanks < end, bytes[afterBlanks] == Self.equals { return (key, .assignment(valueStart: afterBlanks + 1)) }
    if cursor + 1 < end, bytes[cursor] == Self.colon, isBlank(bytes[cursor + 1]) { return (key, .colon) }
    return nil
  }

  // MARK: Values

  /// A value without quotes, from the raw bytes after the `=`.
  private static func unquoted(_ raw: ArraySlice<UInt8>) -> Outcome {
    var value = raw
    if let comment = value.indices.dropFirst().first(where: { value[$0] == hash && isBlank(value[$0 - 1]) }) {
      value = value[..<comment]
    }
    while let last = value.last, isBlank(last) { value.removeLast() }
    while let first = value.first, isBlank(first) { value.removeFirst() }
    guard !value.isEmpty else { return .left(.empty) }
    if value.contains(dollar) { return .left(.dollar) }
    if value.contains(backslash) { return .left(.backslash) }
    if value.contains(hash) { return .left(.hash) }
    if value.contains(where: { ($0 < space && $0 != tab) || $0 == delete }) { return .left(.controlCharacter) }
    let scalars = String(decoding: value, as: UTF8.self).unicodeScalars
    if [scalars.first, scalars.last].contains(where: { $0.map(isEdgeWhiteSpace) ?? false }) {
      return .left(.otherWhiteSpace)
    }
    return .taken(Array(value))
  }

  /// A value between quotes, from the bytes between them.
  private static func quoted(_ inner: ArraySlice<UInt8>, doubleQuoted: Bool) -> Outcome {
    var value: [UInt8] = []
    for (index, byte) in zip(inner.indices, inner) {
      if byte == carriageReturn, index + 1 < inner.endIndex, inner[index + 1] == lineFeed { continue }
      value.append(byte)
    }
    if value.contains(dollar) { return .left(.dollar) }
    if value.contains(carriageReturn) || value.contains(nul) { return .left(.controlCharacter) }
    for index in value.indices where value[index] == backslash {
      let following = index + 1 < value.endIndex ? value[index + 1] : nil
      if doubleQuoted ? following != letterN : (following == nil || following == backslash) {
        return .left(.backslash)
      }
    }
    if doubleQuoted {
      var decoded: [UInt8] = []
      var index = 0
      while index < value.count {
        let escaped = value[index] == backslash
        decoded.append(escaped ? lineFeed : value[index])
        index += escaped ? 2 : 1
      }
      value = decoded
    }
    return value.isEmpty ? .left(.empty) : .taken(value)
  }

  // MARK: Bytes

  /// The index of the line feed at or after `index`, or the end of the file.
  private func lineEnd(from index: Int) -> Int {
    bytes[index...].firstIndex(of: Self.lineFeed) ?? bytes.count
  }

  /// The end of a line's content: the carriage return before its line feed is no part of it.
  private func contentEnd(lineEnd: Int, after start: Int) -> Int {
    lineEnd < bytes.count && lineEnd > start && bytes[lineEnd - 1] == Self.carriageReturn ? lineEnd - 1 : lineEnd
  }

  private func skipBlanks(from start: Int, to end: Int) -> Int {
    var cursor = start
    while cursor < end, isBlank(bytes[cursor]) { cursor += 1 }
    return cursor
  }

  private func isBlank(_ byte: UInt8) -> Bool { Self.isBlank(byte) }

  private static func isBlank(_ byte: UInt8) -> Bool { byte == space || byte == tab }

  /// A letter, a digit, `_`, `.` or `-`: a character of a key.
  private func isKeyByte(_ byte: UInt8) -> Bool {
    switch byte {
    case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"),
      UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "_"), UInt8(ascii: "."), UInt8(ascii: "-"):
      true
    default:
      false
    }
  }

  /// White space other than a blank, or a byte order mark: what only some readers remove from a value's edges.
  private static func isEdgeWhiteSpace(_ scalar: Unicode.Scalar) -> Bool {
    scalar.properties.isWhitespace || scalar == byteOrderMark
  }
}
