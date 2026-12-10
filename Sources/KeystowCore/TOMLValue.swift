/// A value in the part of TOML that keystow reads (decision 0004).
enum TOMLValue: Equatable, Sendable {
  /// A basic or a literal string, with its escapes resolved.
  case string(String)
  /// `true` or `false`.
  case boolean(Bool)
  /// An array of strings, possibly empty. An array holds nothing else.
  case strings([String])
  /// An inline table, or a table that a header made.
  case table(TOMLTable)
}

/// A table: its keys in the order they were written.
struct TOMLTable: Equatable, Sendable {
  /// A key, its value and where it was written.
  struct Entry: Equatable, Sendable {
    let key: String
    var value: TOMLValue
    /// The line the key was written on, counted from 1. For a table that a header made, the header's line.
    let line: Int
  }

  /// The entries, in the order they were written.
  private(set) var entries: [Entry] = []

  /// An empty table.
  init() {}

  /// The entry for `key`, if any.
  subscript(key: String) -> Entry? {
    entries.first { $0.key == key }
  }

  /// Adds an entry, and refuses to replace one: a key given twice is an error, never a silent overwrite.
  mutating func add(_ key: String, _ value: TOMLValue, line: Int) throws {
    guard self[key] == nil else { throw TOMLError(line: line, reason: "a key is given twice") }
    entries.append(Entry(key: key, value: value, line: line))
  }

  /// Calls `body` on the table that `path` names below this one, changing it in place. Every part of `path` must name a
  /// key that holds a table; the caller checks that first.
  mutating func edit(_ path: ArraySlice<String>, _ body: (inout TOMLTable) throws -> Void) rethrows {
    guard let key = path.first else { return try body(&self) }
    guard let index = entries.firstIndex(where: { $0.key == key }), case .table(var inner) = entries[index].value else {
      preconditionFailure("a path leads through a key that holds no table")
    }
    // Leaves `inner` the only reference to the nested table, so that it is changed in place and not copied.
    entries[index].value = .table(TOMLTable())
    defer { entries[index].value = .table(inner) }
    try inner.edit(path.dropFirst(), body)
  }
}

/// Why a file is not the part of TOML that keystow reads.
struct TOMLError: Error, Equatable, Sendable {
  /// The line, counted from 1.
  let line: Int
  /// What is wrong there, as a phrase that completes "line N: …". It never repeats the file's text, since a file's
  /// writer may have put a secret where a name belongs.
  let reason: String
}
