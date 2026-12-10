/// Where keystow finds its configuration and keeps its own data (decision 0004).
public struct Directories: Equatable, Sendable {
  /// The home directory: `HOME` when it holds an absolute path, as a shell expands `~`, and otherwise the account's.
  public let home: String
  /// keystow's configuration directory: `$XDG_CONFIG_HOME/keystow`, by default `~/.config/keystow`.
  public let configuration: String
  /// keystow's data directory: `$XDG_DATA_HOME/keystow`, by default `~/.local/share/keystow`.
  public let data: String

  /// Finds the directories through `environment`. `accountHome` gives the account's home directory, and is asked
  /// only when `HOME` holds no absolute path.
  public init(environment: [String: String], accountHome: () -> String) {
    home = Self.absolutePath(environment["HOME"]) ?? Self.withoutFinalSlashes(accountHome())
    let configurationBase = Self.absolutePath(environment["XDG_CONFIG_HOME"]) ?? Self.join(home, ".config")
    let dataBase = Self.absolutePath(environment["XDG_DATA_HOME"]) ?? Self.join(home, ".local/share")
    configuration = Self.join(configurationBase, "keystow")
    data = Self.join(dataBase, "keystow")
  }

  /// The configuration file, `config.toml`, in the configuration directory.
  public var configurationFile: String { Self.join(configuration, "config.toml") }

  /// The directory of the shims, the links that stand in for the wrapped commands, in the data directory.
  public var shims: String { Self.join(data, "shims") }

  /// The directory of the records of the declarations that the user has allowed, in the data directory.
  public var allowed: String { Self.join(data, "allowed") }

  /// The store's path when the configuration does not move it: in the user's Library, where keychains are kept.
  public var defaultStorePath: String { Self.join(home, "Library/Application Support/keystow/keystow.keychain-db") }

  /// `path` when it is absolute, or with its leading `~/` replaced by the home directory; nil for any other path.
  public func expanding(_ path: String) -> String? {
    if path.hasPrefix("/") { return path }
    if path.hasPrefix("~/") { return Self.join(home, String(path.dropFirst(2))) }
    return nil
  }

  /// `value` without its final `/`s when it is an absolute path, and nil when it is missing, empty or relative, which
  /// the XDG Base Directory Specification has ignored.
  private static func absolutePath(_ value: String?) -> String? {
    guard let value, value.hasPrefix("/") else { return nil }
    return withoutFinalSlashes(value)
  }

  /// `path` without its final `/`s, except that the root stays `/`.
  private static func withoutFinalSlashes(_ path: String) -> String {
    var trimmed = Substring(path)
    while trimmed.count > 1, trimmed.hasSuffix("/") { trimmed.removeLast() }
    return String(trimmed)
  }

  /// `component` below `directory`, with one `/` between them, also when the directory is the root.
  private static func join(_ directory: String, _ component: String) -> String {
    directory.hasSuffix("/") ? directory + component : directory + "/" + component
  }
}
