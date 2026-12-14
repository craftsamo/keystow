/// keystow's own environment variables (decisions 0003 and 0004).
public enum KeystowVariable {
  /// Set and not empty, it turns reveals off: `get` and `allow` refuse, and a launch withholds every secret.
  public static let noReveal = "KEYSTOW_NO_REVEAL"

  /// Names the variant to apply. It is read outside a launch; inside one it may only repeat that launch's variant.
  public static let variant = "KEYSTOW_VARIANT"

  /// Set by a launch of a command that takes the repository's declaration, when it passes anything or applies a
  /// variant, to the variant's name, or to nothing when there is none. It marks every process inside that launch. A
  /// command that stands outside repositories sets none.
  public static let launch = "KEYSTOW_LAUNCH"

  /// Set by a launch of a command that stands outside repositories, when it passes anything, and holds the names of
  /// the variables that such commands passed, sorted and separated by `:`. Outside a launch, a launch that takes a
  /// repository's declaration lets the declaration replace those variables, except a variable that a `.env` file
  /// names. No value is kept beside the names.
  public static let passed = "KEYSTOW_PASSED"

  /// Whether `name` is set and not empty in `environment`, whatever its value, as `NO_COLOR` is read.
  public static func isSet(_ name: String, in environment: [String: String]) -> Bool {
    environment[name].map { !$0.isEmpty } ?? false
  }
}
