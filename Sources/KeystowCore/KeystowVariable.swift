/// keystow's own environment variables (decisions 0003 and 0004).
public enum KeystowVariable {
  /// Set and not empty, it turns reveals off: `get` and `allow` refuse, and a launch withholds every secret.
  public static let noReveal = "KEYSTOW_NO_REVEAL"

  /// Names the variant to apply. It is read outside a launch; inside one it may only repeat that launch's variant.
  public static let variant = "KEYSTOW_VARIANT"

  /// Set by a launch that passes anything or applies a variant, to the variant's name, or to nothing when there is
  /// none. It marks every process inside that launch.
  public static let launch = "KEYSTOW_LAUNCH"

  /// Whether `name` is set and not empty in `environment`, whatever its value, as `NO_COLOR` is read.
  public static func isSet(_ name: String, in environment: [String: String]) -> Bool {
    environment[name].map { !$0.isEmpty } ?? false
  }
}
