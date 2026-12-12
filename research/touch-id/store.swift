// Makes and looks into the throwaway stores of keystow.zsh, the guided check of keystow itself, for decision 0006,
// and tells it whether the screen is locked.
//
// It works only in a throwaway directory that keystow.zsh creates, or the check of the README's walkthrough
// (research/walkthrough), which has it make one empty store, and refuses any other path. A Keychain call that
// would ask the user fails instead of showing a dialog. No value is ever printed: what it prints of an item is the
// sealed value of a protected one, which is what any process reads of it, or one word about it.
//
// Usage:
//   store create DIRECTORY NAME        creates the empty store DIRECTORY/NAME.keychain-db, unlocked and with no
//                                      automatic lock, and keeps its password in DIRECTORY/NAME.password
//   store sealed DIRECTORY NAME ITEM   prints what the store keeps as the data of ITEM when that is a sealed value,
//                                      and nothing of it otherwise
//   store copy DIRECTORY NAME ITEM     copies the store's file, unlocks the copy, and says whether what the copy keeps
//                                      as the data of ITEM is a sealed value: `sealed` or `not sealed`
//   store forget DIRECTORY NAME        removes the store's record of its keys, as a Mac that never had them
//   store unlock DIRECTORY NAME        unlocks the store when it is locked, and says `was locked` then
//   store delete DIRECTORY NAME        deletes the store
//   store screen                       says whether the screen is locked: `locked` or `unlocked`
import CoreGraphics
import Foundation
import Security

/// The service every item of a store has, and the service and account of its record of keys (decision 0002).
let itemService = "keystow"
let recordService = "keystow.protection"
let recordAccount = "keys"

/// What a sealed value begins with: the first line of the age format's armor.
let armorStart = "-----BEGIN AGE ENCRYPTED FILE-----"

/// What a login session says of itself while its screen is locked, and at no other time.
let screenIsLocked = "CGSSessionScreenIsLocked"

func fail(_ message: String) -> Never {
  FileHandle.standardError.write(Data("store: \(message)\n".utf8))
  exit(1)
}

/// What the name of a throwaway directory begins with: that of keystow.zsh, and that of the check of the README's
/// walkthrough, which makes its store with this helper too.
let throwawayPrefixes = ["keystow-guided.", "keystow-walkthrough."]

/// `path`, unchanged, when it is absolute and lies in a throwaway directory that one of the two checks made.
func throwaway(_ path: String) -> String {
  let parts = path.split(separator: "/")
  let inThrowaway = parts.contains { part in throwawayPrefixes.contains { part.hasPrefix($0) } }
  guard path.hasPrefix("/"), !parts.contains(".."), inThrowaway, !path.contains("/Library/Keychains"),
    !path.contains("login.keychain")
  else { fail("refusing \(path), which no check of keystow created") }
  return path
}

func storePath(_ directory: String, _ name: String) -> String { throwaway(directory) + "/\(name).keychain-db" }
func passwordPath(_ directory: String, _ name: String) -> String { throwaway(directory) + "/\(name).password" }

func randomHex(_ count: Int) -> String {
  var bytes = [UInt8](repeating: 0, count: count)
  guard SecRandomCopyBytes(kSecRandomDefault, count, &bytes) == errSecSuccess else { fail("no random bytes") }
  return bytes.map { String(format: "%02x", $0) }.joined()
}

func opened(_ path: String) -> SecKeychain {
  var keychain: SecKeychain?
  guard FileManager.default.fileExists(atPath: path), SecKeychainOpen(path, &keychain) == errSecSuccess,
    let keychain
  else { fail("\(path) cannot be opened") }
  return keychain
}

func create(_ directory: String, _ name: String) {
  let path = storePath(directory, name)
  guard !FileManager.default.fileExists(atPath: path) else { fail("the store exists already") }
  // The password guards made-up values, in a store that is removed with its directory. It is kept in a file there,
  // readable by its owner alone, so that the copy of the store can be unlocked later.
  let password = randomHex(32)
  guard
    FileManager.default.createFile(
      atPath: passwordPath(directory, name), contents: Data(password.utf8), attributes: [.posixPermissions: 0o600])
  else { fail("the password cannot be kept") }
  let bytes = Array(password.utf8)
  var keychain: SecKeychain?
  guard SecKeychainCreate(path, UInt32(bytes.count), bytes, false, nil, &keychain) == errSecSuccess, let keychain
  else { fail("the store cannot be created") }
  var settings = SecKeychainSettings(
    version: UInt32(SEC_KEYCHAIN_SETTINGS_VERS1), lockOnSleep: false, useLockInterval: false,
    lockInterval: UInt32(Int32.max))
  guard SecKeychainSetSettings(keychain, &settings) == errSecSuccess else {
    fail("the automatic lock cannot be turned off")
  }
}

/// What `keychain` keeps as the data of the item `item`.
func itemData(_ item: String, in keychain: SecKeychain) -> Data {
  let query: [String: Any] = [
    kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: itemService,
    kSecAttrAccount as String: item, kSecMatchSearchList as String: [keychain], kSecReturnData as String: true,
    kSecMatchLimit as String: kSecMatchLimitOne,
  ]
  var result: CFTypeRef?
  guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else {
    fail("\(item) cannot be read")
  }
  return data
}

func sealed(_ directory: String, _ name: String, _ item: String) {
  let held = itemData(item, in: opened(storePath(directory, name)))
  guard String(decoding: held, as: UTF8.self).hasPrefix(armorStart) else {
    fail("\(item) holds no sealed value, and a value is not printed")
  }
  FileHandle.standardOutput.write(held)
}

func copy(_ directory: String, _ name: String, _ item: String) {
  let path = throwaway(directory) + "/\(name)-copy.keychain-db"
  do {
    try FileManager.default.copyItem(atPath: storePath(directory, name), toPath: path)
  } catch {
    fail("the store cannot be copied")
  }
  let keychain = opened(path)
  defer { SecKeychainDelete(keychain) }
  unlock(keychain, withThePasswordOf: name, in: directory)
  let held = String(decoding: itemData(item, in: keychain), as: UTF8.self)
  print(held.hasPrefix(armorStart) ? "sealed" : "not sealed")
}

/// Unlocks `keychain` with the password that `create` kept for the store `name`.
func unlock(_ keychain: SecKeychain, withThePasswordOf name: String, in directory: String) {
  guard let password = FileManager.default.contents(atPath: passwordPath(directory, name)) else {
    fail("the store's password cannot be read")
  }
  let bytes = [UInt8](password)
  guard SecKeychainUnlock(keychain, UInt32(bytes.count), bytes, true) == errSecSuccess else {
    fail("the store cannot be unlocked")
  }
}

func unlock(_ directory: String, _ name: String) {
  let keychain = opened(storePath(directory, name))
  var status = SecKeychainStatus()
  guard SecKeychainGetStatus(keychain, &status) == errSecSuccess else { fail("the store's state cannot be read") }
  guard status & kSecUnlockStateStatus == 0 else { return }
  unlock(keychain, withThePasswordOf: name, in: directory)
  print("was locked")
}

func forget(_ directory: String, _ name: String) {
  let query: [String: Any] = [
    kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: recordService,
    kSecAttrAccount as String: recordAccount, kSecMatchSearchList as String: [opened(storePath(directory, name))],
  ]
  guard SecItemDelete(query as CFDictionary) == errSecSuccess else { fail("the record of the keys cannot be removed") }
}

func delete(_ directory: String, _ name: String) {
  guard SecKeychainDelete(opened(storePath(directory, name))) == errSecSuccess else {
    fail("the store cannot be deleted")
  }
}

func screen() {
  let session = CGSessionCopyCurrentDictionary() as? [String: Any]
  print(session?[screenIsLocked] as? Bool == true ? "locked" : "unlocked")
}

let arguments = Array(CommandLine.arguments.dropFirst())
// A Keychain call that would ask the user fails instead of showing a dialog, for this process only.
SecKeychainSetUserInteractionAllowed(false)
switch (arguments.first, arguments.count) {
case ("create", 3): create(arguments[1], arguments[2])
case ("sealed", 4): sealed(arguments[1], arguments[2], arguments[3])
case ("copy", 4): copy(arguments[1], arguments[2], arguments[3])
case ("forget", 3): forget(arguments[1], arguments[2])
case ("unlock", 3): unlock(arguments[1], arguments[2])
case ("delete", 3): delete(arguments[1], arguments[2])
case ("screen", 1): screen()
default:
  fail(
    "usage: store create|forget|unlock|delete DIRECTORY NAME, store sealed|copy DIRECTORY NAME ITEM, or store screen")
}
