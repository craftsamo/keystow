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

  /// Set by every launch that runs a command, and holds `TIMES`, or `TIMES:PLACE:LAUNCH[:LAUNCH…]`.
  ///
  /// - TIMES is how many launches have come in a row, each inside the one before, whatever their names and however far
  ///   apart.
  /// - PLACE is where the processes of the launches listed stand in the tree of processes: the number of their
  ///   ancestors that can be read. Where not even the parent can be read, it is the process itself,
  ///   `<number>.<seconds>.<microseconds>`.
  /// - Each LAUNCH is one launch at PLACE that became a file which may be a shim: a short checksum of its arguments,
  ///   followed directly by that file, with `%` written as `%25` and `:` as `%3A`. They are the last 50 distinct ones,
  ///   the last one last.
  ///
  /// A launch passes over a file that is listed for its own place and arguments, since that file has led back to it,
  /// and is refused when TIMES would grow too large, since then something leads back without end.
  ///
  /// A child has to be told from the same process, since a command that starts its own name in a child mostly means
  /// it. A process's number would do that, and would give every start another environment, by which whatever caches by
  /// the whole environment finds nothing. The place is the same each time.
  public static let started = "KEYSTOW_STARTED"

  /// Whether `name` is set and not empty in `environment`, whatever its value, as `NO_COLOR` is read.
  public static func isSet(_ name: String, in environment: Environment) -> Bool {
    environment[name].map { !$0.isEmpty } ?? false
  }
}
