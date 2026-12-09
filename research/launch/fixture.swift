// Makes the throwaway store and the records of allowed declarations that the launch prototype in launch.swift reads,
// for decision 0004.
//
// It works only in a throwaway directory that run.zsh creates, and refuses any other path. A Keychain call that would
// ask the user fails instead of showing a dialog, and no value is ever printed.
//
// Usage:
//   fixture create DIRECTORY    creates DIRECTORY/store.keychain-db, with twenty items in bench/twenty/ that may reach
//                               a launch, one whose exposure keeps it from launches, and 300 items in other folders
//   fixture allow REPOSITORY    records REPOSITORY/keystow.toml as allowed, as `keystow allow` would
//   fixture delete DIRECTORY    deletes DIRECTORY/store.keychain-db
import CryptoKit
import Foundation
import Security

/// The service every item of the store has (decision 0002).
let service = "keystow"

/// The folder the store holds: twenty items that may reach a launch, and one whose exposure keeps it from launches.
let folder = "bench/twenty/"
let injectableNames = (1...20).map { String(format: "VAR_%02d", $0) }
let explicitName = "PRIVATE_KEY"

/// Items in other folders, so that the one listing of every item that a folder takes is timed at the size of a store
/// in use.
let unrelatedNames = (1...300).map { String(format: "other/app-%03d/TOKEN", $0) }

func fail(_ message: String) -> Never {
  FileHandle.standardError.write(Data("fixture: \(message)\n".utf8))
  exit(1)
}

/// `path`, unchanged, when it is absolute and lies in a `keystow-launch.*` directory that run.zsh made.
func throwaway(_ path: String) -> String {
  let parts = path.split(separator: "/")
  guard path.hasPrefix("/"), !parts.contains(".."), parts.contains(where: { $0.hasPrefix("keystow-launch.") }),
    !path.contains("/Library/Keychains"), !path.contains("login.keychain")
  else { fail("refusing \(path), which run.zsh did not create") }
  return path
}

/// `path` with every link resolved.
func resolved(_ path: String) -> String? {
  guard let real = realpath(path, nil) else { return nil }
  defer { free(real) }
  return String(cString: real)
}

/// The name of the record that allows the declaration at `path` with `contents`, as launch.swift computes it: SHA-256
/// of the path, a NUL byte and the contents, in hex.
func allowRecordName(path: String, contents: Data) -> String {
  var hash = SHA256()
  hash.update(data: Data(path.utf8))
  hash.update(data: Data([0]))
  hash.update(data: contents)
  return hash.finalize().map { String(format: "%02x", $0) }.joined()
}

func randomHex(_ count: Int) -> String {
  var bytes = [UInt8](repeating: 0, count: count)
  guard SecRandomCopyBytes(kSecRandomDefault, count, &bytes) == errSecSuccess else { fail("no random bytes") }
  return bytes.map { String(format: "%02x", $0) }.joined()
}

/// An access whose decrypt entries let any program read, as the store gives every item (decision 0002).
func anyProgramAccess(_ label: String) -> SecAccess {
  var access: SecAccess?
  var status = SecAccessCreate(label as CFString, nil, &access)
  guard status == errSecSuccess, let access else { fail("the item's access cannot be made") }
  for acl in SecAccessCopyMatchingACLList(access, kSecACLAuthorizationDecrypt) as? [SecACL] ?? [] {
    var applications: CFArray?
    var description: CFString?
    var prompt = SecKeychainPromptSelector()
    status = SecACLCopyContents(acl, &applications, &description, &prompt)
    if status == errSecSuccess { status = SecACLSetContents(acl, nil, description ?? label as CFString, prompt) }
    guard status == errSecSuccess else { fail("the item's access cannot be made") }
  }
  return access
}

/// Adds an item as the store keeps one: its name as account and label, its document in the generic attribute, and a
/// random value that is never printed.
func addItem(_ name: String, exposure: String, to keychain: SecKeychain) {
  let attributes: [String: Any] = [
    kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
    kSecAttrAccount as String: name, kSecAttrLabel as String: name,
    kSecAttrGeneric as String: Data(#"{"exposure":"\#(exposure)","fields":{},"v":1}"#.utf8),
    kSecValueData as String: Data(randomHex(32).utf8), kSecAttrAccess as String: anyProgramAccess(name),
    kSecUseKeychain as String: keychain,
  ]
  guard SecItemAdd(attributes as CFDictionary, nil) == errSecSuccess else { fail("\(name) cannot be added") }
}

func create(_ directory: String) {
  let path = throwaway(directory) + "/store.keychain-db"
  guard !FileManager.default.fileExists(atPath: path) else { fail("the store exists already") }
  // The password lives only in this process. The store stays unlocked with no automatic lock, as keystow leaves it.
  let password = Array(randomHex(32).utf8)
  var keychain: SecKeychain?
  guard SecKeychainCreate(path, UInt32(password.count), password, false, nil, &keychain) == errSecSuccess,
    let keychain
  else { fail("the store cannot be created") }
  var settings = SecKeychainSettings(
    version: UInt32(SEC_KEYCHAIN_SETTINGS_VERS1), lockOnSleep: false, useLockInterval: false,
    lockInterval: UInt32(Int32.max))
  guard SecKeychainSetSettings(keychain, &settings) == errSecSuccess else {
    fail("the automatic lock cannot be turned off")
  }
  for name in injectableNames { addItem(folder + name, exposure: "inject", to: keychain) }
  addItem(folder + explicitName, exposure: "explicit", to: keychain)
  for name in unrelatedNames { addItem(name, exposure: "inject", to: keychain) }
  print("fixture: \(injectableNames.count + 1 + unrelatedNames.count) items in the throwaway store")
}

func allow(_ repository: String) {
  // The path with every link resolved, as a launch finds it from its working directory.
  guard let root = resolved(repository) else { fail("\(repository) does not exist") }
  let file = throwaway(root) + "/keystow.toml"
  guard let contents = FileManager.default.contents(atPath: file) else { fail("\(file) cannot be read") }
  guard let dataHome = ProcessInfo.processInfo.environment["XDG_DATA_HOME"], !dataHome.isEmpty else {
    fail("XDG_DATA_HOME is not set; run.zsh sets it to a throwaway directory")
  }
  let directory = throwaway(dataHome) + "/keystow/allowed"
  try? FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
  let record = directory + "/" + allowRecordName(path: file, contents: contents)
  guard FileManager.default.createFile(atPath: record, contents: Data()) else { fail("no record written") }
}

func delete(_ directory: String) {
  let path = throwaway(directory) + "/store.keychain-db"
  var keychain: SecKeychain?
  guard SecKeychainOpen(path, &keychain) == errSecSuccess, let keychain, SecKeychainDelete(keychain) == errSecSuccess
  else { fail("the store cannot be deleted") }
}

let arguments = CommandLine.arguments
guard arguments.count == 3 else { fail("usage: fixture create DIRECTORY | allow REPOSITORY | delete DIRECTORY") }
// A Keychain call that would ask the user fails instead of showing a dialog, for this process only.
SecKeychainSetUserInteractionAllowed(false)
switch arguments[1] {
case "create": create(arguments[2])
case "allow": allow(arguments[2])
case "delete": delete(arguments[2])
default: fail("unknown step \(arguments[1])")
}
