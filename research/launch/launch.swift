// A prototype of keystow's launch path, measured for decision 0004. Started through a link named after a wrapped
// command, it reads the configuration and the repository's declaration, checks that the declaration is allowed, reads
// the declared items from the store, and replaces itself with the real command found further down PATH.
//
// It works only in a throwaway directory that run.zsh creates: the configuration, the data directory and the store
// must lie in a `keystow-launch.*` directory, or it refuses to run. fixture.swift makes the store and the records of
// allowed declarations. A Keychain call that would ask the user fails instead of showing a dialog, and no value is
// ever printed. It leaves out what adds no Keychain call: variants, `required`, `KEYSTOW_NO_REVEAL`, and the refusals
// of a declaration that breaks the rules, whose offending keys it skips instead.
//
// Usage: NAME [ARGUMENT...], started through a link named NAME that points at the built prototype.
import CryptoKit
import Foundation
import LocalAuthentication
import Security

/// The service every item of the store has (decision 0002).
let service = "keystow"

/// The variable that marks a process a launch passed something to, naming the variant it used; the prototype uses none.
let launchMarker = "KEYSTOW_LAUNCH"

/// A launch's own exit codes: keystow refuses or fails, the real command cannot be run, or it is not found.
let refusedOrFailed: Int32 = 125
let cannotRun: Int32 = 126
let notFound: Int32 = 127

let environment = ProcessInfo.processInfo.environment

func warn(_ message: String) {
  FileHandle.standardError.write(Data("keystow: \(message)\n".utf8))
}

func fail(_ message: String, _ code: Int32 = refusedOrFailed) -> Never {
  warn(message)
  exit(code)
}

/// `path`, unchanged, when it is absolute and lies in a `keystow-launch.*` directory that run.zsh made. Nothing else
/// is read or written.
func throwaway(_ path: String) -> String {
  let parts = path.split(separator: "/")
  guard path.hasPrefix("/"), !parts.contains(".."), parts.contains(where: { $0.hasPrefix("keystow-launch.") }),
    !path.contains("/Library/Keychains"), !path.contains("login.keychain")
  else { fail("refusing \(path), which run.zsh did not create") }
  return path
}

/// The directory an XDG variable names, which must be a throwaway one.
func xdgDirectory(_ variable: String) -> String {
  guard let value = environment[variable], !value.isEmpty else {
    fail("\(variable) is not set; run.zsh sets it to a throwaway directory")
  }
  return throwaway(value)
}

/// `path` with every link resolved.
func resolved(_ path: String) -> String? {
  guard let real = realpath(path, nil) else { return nil }
  defer { free(real) }
  return String(cString: real)
}

// MARK: The TOML subset

/// A value of the TOML subset the prototype reads.
enum Value {
  case string(String)
  case bool(Bool)
  case strings([String])
}

/// Reads `[table]` headers and `key = value` lines whose value is a string, a boolean or an array of strings on one
/// line, skipping comments and blank lines. Each key comes back under its table, as `table.key`.
func parseTOML(_ text: String, file: String) -> [String: Value] {
  var table = ""
  var values: [String: Value] = [:]
  for (number, rawLine) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
    let line = withoutComment(rawLine).trimmingCharacters(in: .whitespaces)
    let place = "\(file):\(number + 1)"
    if line.isEmpty { continue }
    if line.hasPrefix("[") {
      guard line.hasSuffix("]") else { fail("\(place): a table header is not closed") }
      table = line.dropFirst().dropLast().trimmingCharacters(in: .whitespaces)
      continue
    }
    guard let equals = line.firstIndex(of: "=") else { fail("\(place): expected key = value") }
    let key = line[..<equals].trimmingCharacters(in: .whitespaces)
    guard let value = parseValue(line[line.index(after: equals)...].trimmingCharacters(in: .whitespaces)) else {
      fail("\(place): a value is a string, a boolean or an array of strings")
    }
    values[table.isEmpty ? key : "\(table).\(key)"] = value
  }
  return values
}

/// `line` up to a `#` that is not inside a string.
func withoutComment(_ line: Substring) -> String {
  var inString = false
  var escaped = false
  for index in line.indices {
    let character = line[index]
    if inString {
      if escaped {
        escaped = false
      } else if character == "\\" {
        escaped = true
      } else if character == "\"" {
        inString = false
      }
    } else if character == "\"" {
      inString = true
    } else if character == "#" {
      return String(line[..<index])
    }
  }
  return String(line)
}

func parseValue(_ text: String) -> Value? {
  if text == "true" { return .bool(true) }
  if text == "false" { return .bool(false) }
  if text.hasPrefix("[") {
    guard text.hasSuffix("]") else { return nil }
    var rest = text.dropFirst().dropLast()
    var strings: [String] = []
    while true {
      rest = rest.drop { $0 == " " || $0 == "\t" }
      if rest.isEmpty { return .strings(strings) }
      guard let (string, after) = parseString(rest) else { return nil }
      strings.append(string)
      rest = after.drop { $0 == " " || $0 == "\t" }
      if rest.first == "," {
        rest = rest.dropFirst()
      } else if !rest.isEmpty {
        return nil
      }
    }
  }
  guard let (string, after) = parseString(text[...]), after.allSatisfy({ $0 == " " || $0 == "\t" }) else {
    return nil
  }
  return .string(string)
}

/// A basic string at the start of `text`, with the escapes \" \\ \n and \t, and the text after its closing quote.
func parseString(_ text: Substring) -> (String, Substring)? {
  guard text.first == "\"" else { return nil }
  var result = ""
  var index = text.index(after: text.startIndex)
  while index < text.endIndex {
    let character = text[index]
    if character == "\"" { return (result, text[text.index(after: index)...]) }
    if character == "\\" {
      index = text.index(after: index)
      guard index < text.endIndex else { return nil }
      switch text[index] {
      case "\"": result.append("\"")
      case "\\": result.append("\\")
      case "n": result.append("\n")
      case "t": result.append("\t")
      default: return nil
      }
    } else {
      result.append(character)
    }
    index = text.index(after: index)
  }
  return nil
}

// MARK: Declarations

/// Where a variable's value comes from.
enum Source {
  /// An item named one by one, whose document is read with its value.
  case item(String)
  /// An item of a folder, whose document the listing has read already.
  case folderItem(String)
  /// A literal value that is not secret.
  case setting(String)
}

/// One declaration: the folders whose items become variables, the variables mapped to items, and the settings.
struct Declaration {
  var folders: [String] = []
  var secrets: [String: String] = [:]
  var settings: [String: String] = [:]

  /// The declaration under `prefix` in `values`: `""` for a repository's `keystow.toml`, `commands.NAME` in the
  /// configuration.
  init(_ values: [String: Value], under prefix: String) {
    let base = prefix.isEmpty ? "" : prefix + "."
    // A folder ends in `/`, so that `acme/web/` never takes in `acme/webapp/`.
    if case .strings(let list)? = values[base + "folders"] { folders = list.filter { $0.hasSuffix("/") } }
    for (key, value) in values {
      guard key.hasPrefix(base), case .string(let text) = value else { continue }
      let rest = key.dropFirst(base.count)
      if rest.hasPrefix("secrets."), let variable = variableName(rest.dropFirst(8)) { secrets[variable] = text }
      if rest.hasPrefix("settings."), let variable = variableName(rest.dropFirst(9)) { settings[variable] = text }
    }
  }

  var isEmpty: Bool { folders.isEmpty && secrets.isEmpty && settings.isEmpty }
}

/// Whether `name` can be an environment variable's name: a letter or `_`, then letters, digits and `_`.
func isVariableName<Name: StringProtocol>(_ name: Name) -> Bool {
  let bytes = Array(name.utf8)
  func isLetter(_ byte: UInt8) -> Bool { (65...90).contains(byte) || (97...122).contains(byte) || byte == 95 }
  guard let first = bytes.first, isLetter(first) else { return false }
  return bytes.allSatisfy { isLetter($0) || (48...57).contains($0) }
}

/// `name` when a declaration may set it: a variable name that is not one of keystow's own `KEYSTOW_` variables.
/// The real launch refuses a declaration with any other key; the prototype leaves the key out.
func variableName<Name: StringProtocol>(_ name: Name) -> String? {
  isVariableName(name) && !name.hasPrefix("KEYSTOW_") ? String(name) : nil
}

/// The repository the launch runs in: the nearest directory, from the current one up, that holds `.git`.
func repositoryRoot() -> String? {
  var path = FileManager.default.currentDirectoryPath
  while true {
    if FileManager.default.fileExists(atPath: path + "/.git") { return path }
    let parent = (path as NSString).deletingLastPathComponent
    if parent == path || parent.isEmpty { return nil }
    path = parent
  }
}

/// The name of the record that allows the declaration at `path` with `contents`: SHA-256 of the path, a NUL byte and
/// the contents, in hex. Any change to the file gives another name, so it must be allowed again.
func allowRecordName(path: String, contents: Data) -> String {
  var hash = SHA256()
  hash.update(data: Data(path.utf8))
  hash.update(data: Data([0]))
  hash.update(data: contents)
  return hash.finalize().map { String(format: "%02x", $0) }.joined()
}

/// The names that `.env` and `.env.local` set in `directories`: the repository's root and the working directory.
/// Their values are never kept.
func dotenvNames(in directories: Set<String>) -> Set<String> {
  var names = Set<String>()
  for directory in directories {
    for file in [".env", ".env.local"] {
      guard let data = FileManager.default.contents(atPath: directory + "/" + file) else { continue }
      for rawLine in String(decoding: data, as: UTF8.self).split(separator: "\n") {
        var line = rawLine.trimmingCharacters(in: .whitespaces)
        if line.hasPrefix("export ") { line = line.dropFirst(7).trimmingCharacters(in: .whitespaces) }
        guard !line.hasPrefix("#"), let equals = line.firstIndex(of: "=") else { continue }
        names.insert(line[..<equals].trimmingCharacters(in: .whitespaces))
      }
    }
  }
  return names
}

// MARK: The store

/// The store at `path`, open and unlocked; nil when it cannot be read.
func unlockedStore(_ path: String) -> SecKeychain? {
  // A Keychain call that would ask the user fails instead of showing a dialog, for this process only.
  SecKeychainSetUserInteractionAllowed(false)
  var keychain: SecKeychain?
  var state: SecKeychainStatus = 0
  guard FileManager.default.fileExists(atPath: path), SecKeychainOpen(path, &keychain) == errSecSuccess,
    let keychain, SecKeychainGetStatus(keychain, &state) == errSecSuccess,
    state & SecKeychainStatus(kSecUnlockStateStatus) != 0
  else { return nil }
  return keychain
}

/// Whether an item's document is format 1 with the exposure `inject` (decision 0002).
func mayReachALaunch(_ document: Any?) -> Bool {
  guard let data = document as? Data,
    let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
  else { return false }
  return object["v"] as? Int == 1 && object["exposure"] as? String == "inject"
}

/// One `SecItemCopyMatching` over the store's items, with `extra` added to the query.
func copyMatching(_ keychain: SecKeychain, _ extra: [String: Any]) -> CFTypeRef? {
  var query: [String: Any] = [
    kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
    kSecMatchSearchList as String: [keychain],
  ]
  query.merge(extra) { $1 }
  var result: CFTypeRef?
  return SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess ? result : nil
}

/// The value of the item `name`, read with its document in one call, when the document lets it reach a launch.
func injectableValue(_ name: String, in keychain: SecKeychain) -> Data? {
  let found = copyMatching(
    keychain,
    [
      kSecAttrAccount as String: name, kSecMatchLimit as String: kSecMatchLimitOne,
      kSecReturnAttributes as String: true, kSecReturnData as String: true,
    ])
  guard let item = found as? [String: Any], mayReachALaunch(item[kSecAttrGeneric as String]) else { return nil }
  return item[kSecValueData as String] as? Data
}

/// The items directly inside `folder` that may reach a launch, found among every item's attributes read in one call.
func injectableItems(in folder: String, of keychain: SecKeychain) -> [String] {
  let found = copyMatching(keychain, [kSecMatchLimit as String: kSecMatchLimitAll, kSecReturnAttributes as String: true])
  return (found as? [[String: Any]] ?? []).compactMap { row -> String? in
    guard let name = row[kSecAttrAccount as String] as? String, name.hasPrefix(folder),
      !name.dropFirst(folder.count).contains("/"), mayReachALaunch(row[kSecAttrGeneric as String])
    else { return nil }
    return name
  }.sorted()
}

/// The value of the item `name`, whose document has been read already.
func value(of name: String, in keychain: SecKeychain) -> Data? {
  copyMatching(
    keychain,
    [kSecAttrAccount as String: name, kSecMatchLimit as String: kSecMatchLimitOne, kSecReturnData as String: true])
    as? Data
}

// MARK: The launch

/// The path this process was started from, with links resolved.
func ownExecutable() -> String? {
  var size: UInt32 = 0
  _NSGetExecutablePath(nil, &size)
  var buffer = [CChar](repeating: 0, count: Int(size))
  guard _NSGetExecutablePath(&buffer, &size) == 0 else { return nil }
  return resolved(String(cString: buffer))
}

/// The real command: the first executable file named `name` in PATH that does not resolve to this executable.
func realCommand(_ name: String) -> String? {
  let own = ownExecutable()
  var info = stat()
  for directory in (environment["PATH"] ?? "").split(separator: ":") where !directory.isEmpty {
    let candidate = "\(directory)/\(name)"
    guard stat(candidate, &info) == 0, info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
      access(candidate, X_OK) == 0, resolved(candidate) != own
    else { continue }
    return candidate
  }
  return nil
}

/// Replaces this process with `path`, run with `arguments` and `variables`; returns only when that fails.
func execute(_ path: String, _ arguments: [String], _ variables: [String: String]) -> Never {
  let argv = arguments.map { strdup($0) } + [nil]
  let envp = variables.map { strdup("\($0.key)=\($0.value)") } + [nil]
  execve(path, argv, envp)
  fail("\(path) cannot be run", cannotRun)
}

func launch(as name: String) -> Never {
  guard let real = realCommand(name) else { fail("\(name): command not found", notFound) }
  // Inside another launch, what that launch passed is in the environment, so it is not read again below.

  let configurationPath = xdgDirectory("XDG_CONFIG_HOME") + "/keystow/config.toml"
  guard let configurationData = FileManager.default.contents(atPath: configurationPath) else {
    fail("\(configurationPath) cannot be read")
  }
  let configuration = parseTOML(String(decoding: configurationData, as: UTF8.self), file: configurationPath)
  guard case .string(let storeSetting)? = configuration["store"] else { fail("the configuration names no store") }
  let storePath = throwaway(storeSetting)

  // The command's declaration, then the repository's, which wins where both map a variable.
  let entry = "commands.\(name)"
  var declarations = [Declaration(configuration, under: entry)]
  var shadowed = Set(environment.keys)
  var takesRepository = true
  if case .bool(let flag)? = configuration[entry + ".repository"] { takesRepository = flag }
  if takesRepository, let root = repositoryRoot() {
    shadowed.formUnion(dotenvNames(in: [root, FileManager.default.currentDirectoryPath]))
    let file = root + "/keystow.toml"
    if let contents = FileManager.default.contents(atPath: file) {
      let record = xdgDirectory("XDG_DATA_HOME") + "/keystow/allowed/" + allowRecordName(path: file, contents: contents)
      if FileManager.default.fileExists(atPath: record) {
        declarations.append(Declaration(parseTOML(String(decoding: contents, as: UTF8.self), file: file), under: ""))
      } else {
        warn("\(file) is not allowed, so it is left out")
      }
    }
  }
  if declarations.allSatisfy(\.isEmpty) { execute(real, CommandLine.arguments, environment) }

  // The store opens when the first variable needs it.
  var store: SecKeychain?
  var storeTried = false
  func openStore() -> SecKeychain? {
    if !storeTried {
      storeTried = true
      store = unlockedStore(storePath)
    }
    return store
  }

  var sources: [String: Source] = [:]
  var missing: [String] = []
  for declaration in declarations {
    var own: [String: Source] = [:]
    for folder in declaration.folders {
      // A folder that cannot be listed is named, since its variables are not known.
      guard let keychain = openStore() else {
        missing.append("the items of \(folder)")
        continue
      }
      for item in injectableItems(in: folder, of: keychain) {
        if let variable = variableName(item.dropFirst(folder.count)) { own[variable] = .folderItem(item) }
      }
    }
    for (variable, item) in declaration.secrets { own[variable] = .item(item) }
    for (variable, text) in declaration.settings { own[variable] = .setting(text) }
    sources.merge(own) { $1 }
  }

  var variables = environment
  for (variable, source) in sources where !shadowed.contains(variable) {
    switch source {
    case .setting(let text):
      variables[variable] = text
    case .item(let item):
      guard let keychain = openStore(), let data = injectableValue(item, in: keychain) else {
        missing.append(variable)
        continue
      }
      variables[variable] = String(decoding: data, as: UTF8.self)
    case .folderItem(let item):
      guard let keychain = openStore(), let data = value(of: item, in: keychain) else {
        missing.append(variable)
        continue
      }
      variables[variable] = String(decoding: data, as: UTF8.self)
    }
  }
  if !missing.isEmpty { warn("not supplied: \(missing.sorted().joined(separator: ", "))") }
  if variables.count > environment.count { variables[launchMarker] = "" }
  execute(real, CommandLine.arguments, variables)
}

// Links the frameworks keystow links, so that the prototype starts as the shim will; the call never runs.
if CommandLine.arguments.isEmpty { print(SecureEnclave.isAvailable, LAContext().biometryType.rawValue) }

let name = URL(fileURLWithPath: CommandLine.arguments.first ?? "launch").lastPathComponent
guard name != "launch" else { fail("start the prototype through a link named after a wrapped command", 2) }
launch(as: name)
