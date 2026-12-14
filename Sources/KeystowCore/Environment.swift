/// A process's environment as keystow reads it: the value of each variable, found by its name (decision 0004).
///
/// A name is its bytes, as `getenv` matches one, and never text. Swift compares strings by canonical equivalence, so
/// a dictionary keyed by `String` would read an entry whose name has U+212A KELVIN SIGN where a variable's name has
/// the letter `K` as that variable, where `getenv` in the command that is started finds none.
public struct Environment: Equatable, Sendable {
  /// The value of each variable, by the bytes of its name.
  private var values: [[UInt8]: String] = [:]

  /// The environment that `entries` give, each one the bytes of `NAME=value`: the bytes before the first `=` are the
  /// name and those after it the value, decoded so that a value that is not UTF-8 still counts as set. An entry with
  /// no `=` is passed over, and when a name comes twice the first stands, as `getenv` reads it.
  public init(entries: [[UInt8]]) {
    for entry in entries {
      guard let separator = entry.firstIndex(of: UInt8(ascii: "=")) else { continue }
      let name = Array(entry[..<separator])
      if values[name] == nil { values[name] = String(decoding: entry[(separator + 1)...], as: UTF8.self) }
    }
  }

  /// The value of the variable `name`: that of the first entry whose name has exactly the bytes of `name`, or nil
  /// when there is none.
  public subscript(name: String) -> String? { values[Array(name.utf8)] }
}
