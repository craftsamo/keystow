/// The names that `KEYSTOW_PASSED` holds (decision 0004): the variables that commands outside repositories passed.
public enum PassedNames {
  /// What separates one name from the next.
  private static let separator = UInt8(ascii: ":")

  /// The names in `value`, the variable's value; none when it is nil. An entry that no declaration could name is
  /// passed over. The value is split on the byte `:`, so that a `:` followed by a combining mark still separates.
  public static func parse(_ value: String?) -> Set<String> {
    guard let value else { return [] }
    let entries = value.utf8.split(separator: separator, omittingEmptySubsequences: false)
    return Set(entries.map { String(decoding: $0, as: UTF8.self) }.filter(VariableName.mayBeDeclared))
  }

  /// The variable's value for `names`: sorted and separated by `:`.
  public static func value(for names: Set<String>) -> String {
    names.sorted().joined(separator: String(UnicodeScalar(separator)))
  }
}
