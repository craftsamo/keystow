/// What a declaration maps, at its top or in one variant (decision 0004).
public struct Mappings: Equatable, Sendable {
  /// The folders whose items become variables, in the order written; a later folder wins over an earlier one.
  public var folders: [Folder]
  /// The variables mapped to items.
  public var secrets: [String: ItemName]
  /// The variables mapped to literal values that are not secret.
  public var settings: [String: String]
  /// The variables without which a launch is refused.
  public var required: [String]

  public init(
    folders: [Folder] = [], secrets: [String: ItemName] = [:], settings: [String: String] = [:],
    required: [String] = []
  ) {
    self.folders = folders
    self.secrets = secrets
    self.settings = settings
    self.required = required
  }

  /// Whether it maps nothing: no folders, secrets, settings or required variables.
  public var isEmpty: Bool {
    folders.isEmpty && secrets.isEmpty && settings.isEmpty && required.isEmpty
  }
}

/// One declaration: its mappings, and those of each variant, laid over the rest when that variant is asked for.
public struct Declaration: Equatable, Sendable {
  // Every reason this file gives. Each is a fixed phrase: none takes anything from the file's text, and the three
  // that take a name take keystow's own key or prefix.
  private static let notFolder = "a folder is a name that ends in /"
  private static let variantInVariant = "a variant holds no variants of its own"
  private static let unknownKey = "a key that is not known here"
  private static let notSecretItem = "a secret is the name of an item, written as a string"
  private static let notItemName =
    "an item's name is parts separated by /, each of letters, digits, '.', '_' and '-'"
  private static let notSetting = "a setting is a value written as a string"
  private static let settingHoldsNUL = "a setting holds no NUL character"
  private static let notVariantName = "a variant's name is letters, digits, '.', '_' and '-'"
  private static let notVariantTable = "a variant holds a table"
  private static let inBothKinds = "a variable is mapped as both a secret and a setting"
  private static let notVariableName =
    "a variable's name is ASCII letters, digits and '_', and does not start with a digit"
  private static func holdsStrings(_ key: String) -> String { "\(key) holds an array of strings" }
  private static func holdsTable(_ key: String) -> String { "\(key) holds a table" }
  private static var reservedName: String { "a variable's name may not start with \(VariableName.reservedPrefix)" }

  /// What the declaration maps whichever variant is asked for.
  public var base: Mappings
  /// The mappings of each variant, by name.
  public var variants: [String: Mappings]

  public init(base: Mappings = Mappings(), variants: [String: Mappings] = [:]) {
    self.base = base
    self.variants = variants
  }

  /// Whether it declares nothing: its base is empty and it has no variant at all.
  public var isEmpty: Bool {
    base.isEmpty && variants.isEmpty
  }

  /// Reads a repository's declaration from `bytes`, the content of the file at `path`.
  public static func parse(_ bytes: [UInt8], file path: String) throws -> Declaration {
    let table: TOMLTable
    do {
      table = try TOML.parse(bytes)
    } catch let error as TOMLError {
      throw refusal(path, error.line, error.reason)
    }
    return try read(table, file: path)
  }

  /// Reads a declaration from `table`, which came from the file at `path`. The keys in `otherKeys` belong to the
  /// caller and are passed over.
  static func read(_ table: TOMLTable, file path: String, otherKeys: Set<String> = []) throws -> Declaration {
    try read(table, file: path, otherKeys: otherKeys, isVariant: false)
  }

  /// Whether `name` can be a variant's name: one part of an item's name, so letters, digits, `.`, `_` and `-`.
  public static func isVariantName(_ name: String) -> Bool {
    !name.contains("/") && ItemName.isValidPath(name)
  }

  /// The error for a file that cannot be read, at `line` when there is one. `reason` never repeats the file's text.
  static func refusal(_ path: String, _ line: Int?, _ reason: String) -> KeystowError {
    .unreadableFile(path: path, line: line, reason: reason)
  }

  private static func read(
    _ table: TOMLTable, file path: String, otherKeys: Set<String>, isVariant: Bool
  ) throws -> Declaration {
    var declaration = Declaration()
    for entry in table.entries where !otherKeys.contains(entry.key) {
      switch (entry.key, entry.value) {
      case ("folders", .strings(let strings)):
        declaration.base.folders = try strings.map { string in
          do { return try Folder(string) } catch {
            throw refusal(path, entry.line, notFolder)
          }
        }
      case ("required", .strings(let strings)):
        for name in strings { try checkVariable(name, line: entry.line, file: path) }
        declaration.base.required = strings
      case ("secrets", .table(let secrets)):
        declaration.base.secrets = try readSecrets(secrets, file: path)
      case ("settings", .table(let settings)):
        declaration.base.settings = try readSettings(settings, file: path)
      case ("variants", .table(let variants)) where !isVariant:
        declaration.variants = try readVariants(variants, file: path)
      case ("variants", _) where isVariant:
        throw refusal(path, entry.line, variantInVariant)
      case ("folders", _), ("required", _):
        throw refusal(path, entry.line, holdsStrings(entry.key))
      case ("secrets", _), ("settings", _), ("variants", _):
        throw refusal(path, entry.line, holdsTable(entry.key))
      default:
        throw refusal(path, entry.line, unknownKey)
      }
    }
    try checkNoVariableInBoth(table, file: path)
    return declaration
  }

  private static func readSecrets(_ table: TOMLTable, file path: String) throws -> [String: ItemName] {
    var secrets: [String: ItemName] = [:]
    for entry in table.entries {
      try checkVariable(entry.key, line: entry.line, file: path)
      guard case .string(let string) = entry.value else {
        throw refusal(path, entry.line, notSecretItem)
      }
      guard let name = try? ItemName(string) else {
        throw refusal(path, entry.line, notItemName)
      }
      secrets[entry.key] = name
    }
    return secrets
  }

  private static func readSettings(_ table: TOMLTable, file path: String) throws -> [String: String] {
    var settings: [String: String] = [:]
    for entry in table.entries {
      try checkVariable(entry.key, line: entry.line, file: path)
      guard case .string(let string) = entry.value else {
        throw refusal(path, entry.line, notSetting)
      }
      guard !string.unicodeScalars.contains("\u{0}") else {
        throw refusal(path, entry.line, settingHoldsNUL)
      }
      settings[entry.key] = string
    }
    return settings
  }

  private static func readVariants(_ table: TOMLTable, file path: String) throws -> [String: Mappings] {
    var variants: [String: Mappings] = [:]
    for entry in table.entries {
      guard isVariantName(entry.key) else {
        throw refusal(path, entry.line, notVariantName)
      }
      guard case .table(let inner) = entry.value else {
        throw refusal(path, entry.line, notVariantTable)
      }
      variants[entry.key] = try read(inner, file: path, otherKeys: [], isVariant: true).base
    }
    return variants
  }

  /// Refuses a variable that is in both `secrets` and `settings` of `table`, at the later of the two lines.
  private static func checkNoVariableInBoth(_ table: TOMLTable, file path: String) throws {
    guard case .table(let secrets)? = table["secrets"]?.value, case .table(let settings)? = table["settings"]?.value
    else { return }
    for setting in settings.entries {
      if let secret = secrets[setting.key] {
        throw refusal(path, max(secret.line, setting.line), inBothKinds)
      }
    }
  }

  /// Refuses `name` unless a declaration may set it, with a reason of its own for each way it can fail.
  private static func checkVariable(_ name: String, line: Int, file path: String) throws {
    guard VariableName.isValid(name) else {
      throw refusal(path, line, notVariableName)
    }
    guard VariableName.mayBeDeclared(name) else {
      throw refusal(path, line, reservedName)
    }
  }
}
