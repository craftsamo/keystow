/// Reads the part of TOML that keystow uses (decision 0004).
///
/// The input is a file that other people wrote, so the reader takes only what the tool uses and refuses everything
/// else. Dotted keys, arrays of tables, numbers, dates and arrays of anything but strings are among what it refuses.
enum TOML {
  // Every reason this file gives. Each is a fixed phrase: none takes anything from the file's text.
  private static let arrayOfTables = "an array of tables is not read"
  private static let headerNotClosed = "a table header is not closed"
  private static let headerTooDeep = "a table header is nested too deep"
  private static let namesValue = "a table header names a key that holds a value or an inline table"
  private static let definedTwice = "a table is defined twice"

  /// Reads `bytes`, a whole file, and returns its root table. Throws a ``TOMLError`` that names a line.
  static func parse(_ bytes: [UInt8]) throws -> TOMLTable {
    var scanner = try TOMLScanner(bytes)
    var root = TOMLTable()
    var headers = Headers()
    var current: [String] = []
    while !scanner.isAtEnd {
      scanner.skipBlank()
      try scanner.skipComment()
      if try !scanner.atLineEnd {
        if scanner.accept("[") {
          let line = scanner.line
          current = try readHeader(&scanner)
          try headers.define(current[...], in: &root, prefix: [], line: line)
        } else {
          let pair = try scanner.readPair()
          try root.edit(current[...]) { try $0.add(pair.key, pair.value, line: pair.line) }
        }
        scanner.skipBlank()
        try scanner.skipComment()
      }
      try scanner.endLine()
    }
    return root
  }

  /// Reads the keys of a header after its `[`, up to and including the `]`.
  private static func readHeader(_ scanner: inout TOMLScanner) throws -> [String] {
    if scanner.accept("[") { throw scanner.refusal(arrayOfTables) }
    var path: [String] = []
    repeat {
      scanner.skipBlank()
      path.append(try scanner.readKey())
      scanner.skipBlank()
    } while scanner.accept(".")
    guard scanner.accept("]") else { throw scanner.refusal(headerNotClosed) }
    guard path.count <= TOMLScanner.maxNesting else { throw scanner.refusal(headerTooDeep) }
    return path
  }

  /// Which tables a header made, and which a header named, since TOML's rules for defining tables depend on both.
  /// A table in the document that is in neither set is an inline table, which is closed.
  private struct Headers {
    /// The paths of the tables that headers made, those they named and those they only passed through.
    private var made: Set<[String]> = []
    /// The paths of the tables that a header named, which no header may name again.
    private var named: Set<[String]> = []

    /// Makes the table that `path` names, and every table above it that does not exist yet, below `table`, whose own
    /// path is `prefix`.
    mutating func define(_ path: ArraySlice<String>, in table: inout TOMLTable, prefix: [String], line: Int) throws {
      let key = path[path.startIndex]
      let here = prefix + [key]
      if let entry = table[key] {
        guard case .table = entry.value, made.contains(here) else {
          throw TOMLError(line: line, reason: TOML.namesValue)
        }
      } else {
        try table.add(key, .table(TOMLTable()), line: line)
        made.insert(here)
      }
      if path.count == 1 {
        guard named.insert(here).inserted else { throw TOMLError(line: line, reason: TOML.definedTwice) }
      } else {
        try table.edit(path.prefix(1)) { try define(path.dropFirst(), in: &$0, prefix: here, line: line) }
      }
    }
  }
}
