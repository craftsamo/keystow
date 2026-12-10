/// A wrapped command's entry in the configuration: `[commands.<name>]`.
public struct CommandEntry: Equatable, Sendable {
  /// Whether the command also takes the declaration, and the `.env` names, of the repository it runs in;
  /// `repository = false` turns it off.
  public var takesRepository: Bool
  /// What the command receives wherever it runs.
  public var declaration: Declaration

  public init(takesRepository: Bool = true, declaration: Declaration = Declaration()) {
    self.takesRepository = takesRepository
    self.declaration = declaration
  }
}

/// keystow's configuration, `config.toml` (decision 0004).
public struct Configuration: Equatable, Sendable {
  // Every reason this file gives. Each is a fixed phrase: none takes anything from the file's text.
  private static let notStorePath = "store is an absolute path, or one that starts with ~/"
  private static let storeNotString = "store holds a string"
  private static let commandsNotTable = "commands holds a table"
  private static let unknownKey = "a key that is not known here"
  private static let notCommandName = "a command's name is a file name other than keystow, . and .."
  private static let commandNotTable = "a command's entry holds a table"
  private static let repositoryNotBoolean = "repository holds true or false"

  /// The store's path when the configuration moves it: absolute, with a leading `~/` expanded.
  public var store: String?
  /// The wrapped commands, by name.
  public var commands: [String: CommandEntry]

  public init(store: String? = nil, commands: [String: CommandEntry] = [:]) {
    self.store = store
    self.commands = commands
  }

  /// Reads the configuration file of `directories`. A missing file is an empty configuration.
  public static func read(_ directories: Directories) throws -> Configuration {
    let path = directories.configurationFile
    guard let bytes = try FileContents.read(path) else { return Configuration() }
    return try parse(bytes, file: path, directories: directories)
  }

  /// Reads a configuration from `bytes`, the content of the file at `path`.
  public static func parse(_ bytes: [UInt8], file path: String, directories: Directories) throws -> Configuration {
    let table: TOMLTable
    do {
      table = try TOML.parse(bytes)
    } catch let error as TOMLError {
      throw Declaration.refusal(path, error.line, error.reason)
    }
    var configuration = Configuration()
    for entry in table.entries {
      switch (entry.key, entry.value) {
      case ("store", .string(let string)):
        guard let store = directories.expanding(string) else {
          throw Declaration.refusal(path, entry.line, notStorePath)
        }
        configuration.store = store
      case ("commands", .table(let commands)):
        configuration.commands = try readCommands(commands, file: path)
      case ("store", _):
        throw Declaration.refusal(path, entry.line, storeNotString)
      case ("commands", _):
        throw Declaration.refusal(path, entry.line, commandsNotTable)
      default:
        throw Declaration.refusal(path, entry.line, unknownKey)
      }
    }
    return configuration
  }

  /// Whether `name` can be a wrapped command: a file name other than `keystow`, `.` and `..`.
  public static func isCommandName(_ name: String) -> Bool {
    !name.isEmpty && !name.contains("/") && !name.unicodeScalars.contains("\u{0}")
      && ![keystowName, ".", ".."].contains(name)
  }

  /// The name of keystow's own executable, which no wrapped command may take: a link of that name would be found in
  /// place of keystow itself.
  private static let keystowName = "keystow"

  private static func readCommands(_ table: TOMLTable, file path: String) throws -> [String: CommandEntry] {
    var commands: [String: CommandEntry] = [:]
    for entry in table.entries {
      guard isCommandName(entry.key) else {
        throw Declaration.refusal(path, entry.line, notCommandName)
      }
      guard case .table(let inner) = entry.value else {
        throw Declaration.refusal(path, entry.line, commandNotTable)
      }
      var takesRepository = true
      if let repository = inner["repository"] {
        guard case .boolean(let value) = repository.value else {
          throw Declaration.refusal(path, repository.line, repositoryNotBoolean)
        }
        takesRepository = value
      }
      let declaration = try Declaration.read(inner, file: path, otherKeys: ["repository"])
      commands[entry.key] = CommandEntry(takesRepository: takesRepository, declaration: declaration)
    }
    return commands
  }
}
