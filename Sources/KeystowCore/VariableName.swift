/// The names of the environment variables that a declaration may set (decision 0004).
public enum VariableName {
  /// The prefix of keystow's own variables, which no declaration may set.
  public static let reservedPrefix = "KEYSTOW_"

  /// Whether `name` is ASCII letters, digits and `_`, with no digit first, and not empty.
  public static func isValid(_ name: String) -> Bool {
    guard let first = name.utf8.first, !isDigit(first) else { return false }
    return name.utf8.allSatisfy { isDigit($0) || isLetter($0) || $0 == UInt8(ascii: "_") }
  }

  /// Whether a declaration may set `name`: a valid name that does not start with `KEYSTOW_`.
  public static func mayBeDeclared(_ name: String) -> Bool {
    isValid(name) && !name.hasPrefix(reservedPrefix)
  }

  private static func isDigit(_ byte: UInt8) -> Bool {
    (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte)
  }

  private static func isLetter(_ byte: UInt8) -> Bool {
    (UInt8(ascii: "a")...UInt8(ascii: "z")).contains(byte) || (UInt8(ascii: "A")...UInt8(ascii: "Z")).contains(byte)
  }
}
