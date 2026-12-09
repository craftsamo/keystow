// Probes which programs a file-based keychain lets read an item without asking: the program that created
// it, a copy of it at another path, the same program rebuilt, and Apple's `security` tool.
//
// It works only on a throwaway keychain in a directory that run.zsh creates, and refuses any other path.
// User interaction is turned off for this process, so a read that would show a dialog fails instead, and
// no value is ever printed.
//
// Usage: probe <keychain> setup | add | read <label> | access | batch | write <label> | delete <label> | teardown
import Foundation
import Security

#if PROBE_REBUILT
  /// Differs between the two builds, so the rebuilt executable has other bytes and another code hash.
  let build = "rebuilt"
#else
  let build = "original"
#endif

/// The service every probe item is stored under.
let service = "keystow-probe"

/// The items the original build creates: one with the default access, one that any program may decrypt.
let ownItems = ["default", "any-program"]

/// The item run.zsh creates with `security add-generic-password -A`.
let toolItem = "tool"

/// How many items the batch read looks for, besides the others.
let batchSize = 20

/// The command line this probe accepts, shown when it is called wrongly.
let usage = "probe <keychain> setup | add | read <label> | access | batch | write <label> | delete <label> | teardown"

func fail(_ message: String) -> Never {
  FileHandle.standardError.write(Data("probe: \(message)\n".utf8))
  exit(1)
}

func describe(_ status: OSStatus) -> String {
  if status == errSecSuccess { return "ok" }
  let message = SecCopyErrorMessageString(status, nil) as String? ?? "unknown error"
  return "\(status) \(message)"
}

/// Refuses every keychain but a throwaway one: `probe.keychain-db` in a `keystow-probe.*` directory that
/// run.zsh made, either outside every Keychains directory or directly in the user's ~/Library/Keychains.
func throwawayPath(_ path: String) -> String {
  let url = URL(fileURLWithPath: path).standardizedFileURL
  let directory = url.deletingLastPathComponent()
  let libraryKeychains = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/Keychains").standardizedFileURL.path
  guard url.lastPathComponent == "probe.keychain-db",
    directory.lastPathComponent.hasPrefix("keystow-probe."),
    !url.path.contains("login.keychain"),
    directory.deletingLastPathComponent().path == libraryKeychains || !url.path.contains("/Library/Keychains")
  else { fail("refusing a keychain that run.zsh did not create") }
  return url.path
}

func open(_ path: String) -> SecKeychain {
  guard FileManager.default.fileExists(atPath: path) else { fail("no keychain: run setup first") }
  var keychain: SecKeychain?
  let status = SecKeychainOpen(path, &keychain)
  guard status == errSecSuccess, let keychain else { fail("open: \(describe(status))") }
  return keychain
}

/// Whether the keychain search list holds `path`. Only the answer is printed, never the list.
func inSearchList(_ path: String) -> Bool {
  var list: CFArray?
  guard SecKeychainCopySearchList(&list) == errSecSuccess, let keychains = list as? [SecKeychain] else {
    return false
  }
  let target = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
  return keychains.contains { keychain in
    var length = UInt32(PATH_MAX)
    var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
    guard SecKeychainGetPath(keychain, &length, &buffer) == errSecSuccess else { return false }
    return URL(fileURLWithPath: String(cString: buffer)).resolvingSymlinksInPath().path == target
  }
}

/// The code directory hash of this executable, which an ad-hoc signed program's partition is named after.
func ownCodeHash() -> String {
  var code: SecCode?
  var staticCode: SecStaticCode?
  var information: CFDictionary?
  guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
    SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode,
    SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &information)
      == errSecSuccess,
    let unique = (information as? [String: Any])?[kSecCodeInfoUnique as String] as? Data
  else { return "unknown" }
  return unique.map { String(format: "%02x", $0) }.joined()
}

func setup(_ path: String) {
  guard !FileManager.default.fileExists(atPath: path) else { fail("setup: the keychain exists already") }
  var bytes = [UInt8](repeating: 0, count: 32)
  guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
    fail("setup: no random bytes")
  }
  // The password lives only in this process. The keychain stays unlocked with no automatic lock, so the
  // later steps never need it.
  let password = Array(Data(bytes).base64EncodedString().utf8)
  var keychain: SecKeychain?
  let status = SecKeychainCreate(path, UInt32(password.count), password, false, nil, &keychain)
  guard status == errSecSuccess, let keychain else { fail("setup: \(describe(status))") }
  var settings = SecKeychainSettings(
    version: UInt32(SEC_KEYCHAIN_SETTINGS_VERS1), lockOnSleep: false, useLockInterval: false,
    lockInterval: UInt32(Int32.max))
  let settingsStatus = SecKeychainSetSettings(keychain, &settings)
  print("setup: \(describe(status)); no automatic lock: \(describe(settingsStatus))")
  print("setup: in the search list: \(inSearchList(path))")
}

/// An access whose decrypt entries let any program read, as `security add-generic-password -A` makes.
func anyProgramAccess(_ label: String) -> SecAccess {
  var access: SecAccess?
  var status = SecAccessCreate(label as CFString, nil, &access)
  guard status == errSecSuccess, let access else { fail("access: \(describe(status))") }
  for acl in SecAccessCopyMatchingACLList(access, kSecACLAuthorizationDecrypt) as? [SecACL] ?? [] {
    var applications: CFArray?
    var description: CFString?
    var prompt = SecKeychainPromptSelector()
    status = SecACLCopyContents(acl, &applications, &description, &prompt)
    guard status == errSecSuccess else { fail("access: \(describe(status))") }
    status = SecACLSetContents(acl, nil, description ?? label as CFString, prompt)
    guard status == errSecSuccess else { fail("access: \(describe(status))") }
  }
  return access
}

func add(_ keychain: SecKeychain, account: String, access: SecAccess?) -> OSStatus {
  var attributes: [String: Any] = [
    kSecClass as String: kSecClassGenericPassword,
    kSecAttrService as String: service,
    kSecAttrAccount as String: account,
    kSecValueData as String: Data("probe value \(account)".utf8),
    kSecUseKeychain as String: keychain,
  ]
  if let access { attributes[kSecAttrAccess as String] = access }
  return SecItemAdd(attributes as CFDictionary, nil)
}

func addItems(_ keychain: SecKeychain) {
  print("add default (\(build) build, code hash \(ownCodeHash())): \(describe(add(keychain, account: "default", access: nil)))")
  print("add any-program: \(describe(add(keychain, account: "any-program", access: anyProgramAccess("any-program"))))")
  let batch = (1...batchSize).map { add(keychain, account: "batch-\($0)", access: nil) }
  print("add \(batchSize) batch items: \(batch.allSatisfy { $0 == errSecSuccess } ? "ok" : "failed")")
}

/// Reads one item's value and drops it unread; only whether the read succeeded matters.
func readValue(_ keychain: SecKeychain, account: String) -> OSStatus {
  let query: [String: Any] = [
    kSecClass as String: kSecClassGenericPassword,
    kSecAttrService as String: service,
    kSecAttrAccount as String: account,
    kSecMatchSearchList as String: [keychain],
    kSecMatchLimit as String: kSecMatchLimitOne,
    kSecReturnData as String: true,
  ]
  var result: CFTypeRef?
  return SecItemCopyMatching(query as CFDictionary, &result)
}

func readItems(_ keychain: SecKeychain, as label: String) {
  print("read as \(label) (\(build) build, code hash \(ownCodeHash())):")
  for account in ownItems + [toolItem] {
    print("  \(account): \(describe(readValue(keychain, account: account)))")
  }
}

/// The partition IDs an entry holds: a property list, hex-encoded into the entry's description.
func partitions(from description: CFString?) -> [String] {
  guard let hex = description as String?, hex.count.isMultiple(of: 2) else { return [] }
  var bytes = [UInt8]()
  var index = hex.startIndex
  while index < hex.endIndex {
    let next = hex.index(index, offsetBy: 2)
    guard let byte = UInt8(hex[index..<next], radix: 16) else { return [] }
    bytes.append(byte)
    index = next
  }
  let list = try? PropertyListSerialization.propertyList(from: Data(bytes), format: nil)
  return (list as? [String: Any])?["Partitions"] as? [String] ?? []
}

/// The contents of the entries of `access` that hold `authorization`.
func entries(_ access: SecAccess, _ authorization: CFString) -> [(applications: CFArray?, description: CFString?)] {
  (SecAccessCopyMatchingACLList(access, authorization) as? [SecACL] ?? []).compactMap { acl in
    var applications: CFArray?
    var description: CFString?
    var prompt = SecKeychainPromptSelector()
    guard SecACLCopyContents(acl, &applications, &description, &prompt) == errSecSuccess else { return nil }
    return (applications, description)
  }
}

/// The item `account` of the throwaway keychain, found by reference so that no other keychain is searched.
func findItem(_ keychain: SecKeychain, account: String) -> (item: SecKeychainItem?, status: OSStatus) {
  var item: SecKeychainItem?
  let status = SecKeychainFindGenericPassword(
    keychain, UInt32(service.utf8.count), service, UInt32(account.utf8.count), account, nil, nil, &item)
  return (status == errSecSuccess ? item : nil, status)
}

func describeAccess(_ keychain: SecKeychain) {
  for account in ownItems + [toolItem] {
    let found = findItem(keychain, account: account)
    guard let item = found.item else {
      print("access \(account): \(describe(found.status))")
      continue
    }
    var access: SecAccess?
    let status = SecKeychainItemCopyAccess(item, &access)
    guard status == errSecSuccess, let access else {
      print("access \(account): \(describe(status))")
      continue
    }
    let readers = entries(access, kSecACLAuthorizationDecrypt).map {
      $0.applications == nil ? "any program" : "\(($0.applications as? [Any])?.count ?? 0) program(s)"
    }
    let partitionIDs = entries(access, kSecACLAuthorizationPartitionID).flatMap { partitions(from: $0.description) }
    print("access \(account): decrypt by \(readers.joined(separator: ", "))")
    print("access \(account): partitions \(partitionIDs.isEmpty ? "none" : partitionIDs.joined(separator: ", "))")
  }
}

func batchRead(_ keychain: SecKeychain) {
  let base: [String: Any] = [
    kSecClass as String: kSecClassGenericPassword,
    kSecAttrService as String: service,
    kSecMatchSearchList as String: [keychain],
    kSecMatchLimit as String: kSecMatchLimitAll,
  ]
  var attributes = base
  attributes[kSecReturnAttributes as String] = true
  var found: CFTypeRef?
  let attributesStatus = SecItemCopyMatching(attributes as CFDictionary, &found)
  print("batch read of attributes: \(describe(attributesStatus)); items: \((found as? [Any])?.count ?? 0)")
  var values = base
  values[kSecReturnData as String] = true
  var data: CFTypeRef?
  print("batch read of values: \(describe(SecItemCopyMatching(values as CFDictionary, &data)))")
}

/// Writes a new value, then a new comment, into each item, and reports whether each write was allowed.
func writeItems(_ keychain: SecKeychain, as label: String) {
  print("write as \(label) (\(build) build):")
  for account in ownItems + [toolItem] {
    let found = findItem(keychain, account: account)
    guard let item = found.item else {
      print("  \(account): \(describe(found.status))")
      continue
    }
    let value = Array("probe value \(account), written by the \(build) build".utf8)
    let valueStatus = SecKeychainItemModifyAttributesAndData(item, nil, UInt32(value.count), value)
    var comment = Array("written by the \(build) build".utf8)
    let commentStatus = comment.withUnsafeMutableBytes { buffer -> OSStatus in
      var attribute = SecKeychainAttribute(
        tag: SecItemAttr.commentItemAttr.rawValue, length: UInt32(buffer.count), data: buffer.baseAddress)
      return withUnsafeMutablePointer(to: &attribute) { pointer in
        var list = SecKeychainAttributeList(count: 1, attr: pointer)
        return SecKeychainItemModifyAttributesAndData(item, &list, 0, nil)
      }
    }
    print("  \(account): new value \(describe(valueStatus)); new comment \(describe(commentStatus))")
  }
}

func deleteItems(_ keychain: SecKeychain, as label: String) {
  print("delete as \(label) (\(build) build):")
  for account in ownItems + [toolItem] {
    let found = findItem(keychain, account: account)
    guard let item = found.item else {
      print("  \(account): \(describe(found.status))")
      continue
    }
    print("  \(account): \(describe(SecKeychainItemDelete(item)))")
  }
}

func teardown(_ path: String) {
  let status = SecKeychainDelete(open(path))
  print("teardown: \(describe(status)); file gone: \(!FileManager.default.fileExists(atPath: path))")
  print("teardown: in the search list: \(inSearchList(path))")
}

let arguments = CommandLine.arguments
guard arguments.count >= 3 else {
  fail("usage: \(usage)")
}
let path = throwawayPath(arguments[1])
// A read that would ask the user fails instead of showing a dialog. The setting holds for this process only.
SecKeychainSetUserInteractionAllowed(false)
switch arguments[2] {
case "setup": setup(path)
case "add": addItems(open(path))
case "read": readItems(open(path), as: arguments.count > 3 ? arguments[3] : build)
case "access": describeAccess(open(path))
case "batch": batchRead(open(path))
case "write": writeItems(open(path), as: arguments.count > 3 ? arguments[3] : build)
case "delete": deleteItems(open(path), as: arguments.count > 3 ? arguments[3] : build)
case "teardown": teardown(path)
default: fail("unknown step \(arguments[2])")
}
