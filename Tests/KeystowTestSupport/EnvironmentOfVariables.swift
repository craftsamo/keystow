import KeystowCore

/// `name` with U+212A KELVIN SIGN in place of its first letter `K`: the same text as `name` to Unicode, in other
/// bytes, so a name that only looks like `name`. `name` has a `K`.
public func lookalike(of name: String) -> String {
  guard let index = name.firstIndex(of: "K") else { preconditionFailure("\(name) has no K to write otherwise") }
  return name[..<index] + "\u{212A}" + name[name.index(after: index)...]
}

extension Environment {
  /// The environment in which each name of `variables` holds its value, made of entries as a process has them. No
  /// name here holds an `=`.
  public init(_ variables: [String: String]) {
    self.init(entries: variables.map { Array("\($0.key)=\($0.value)".utf8) })
  }
}
