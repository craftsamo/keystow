import Foundation
import Security

/// keystow's store: a keychain file of its own, outside `~/Library/Keychains` (decision 0002).
///
/// The store opens on first use and unlocks with the password its keeper holds; the first write creates it. Each item
/// is a generic password with the service `keystow`, its name as account and label, its document in the generic
/// attribute and its value as data, and any program may decrypt it.
public final class Store {
  /// The service every item has.
  public static let service = "keystow"

  /// The store's path.
  public let path: String

  private let keeper: any StorePasswordKeeper
  private var opened: SecKeychain?

  /// Whether this store saw the kept password itself: it unlocked the file with it, or kept it and read it back.
  private var sawItsPassword = false

  /// A store at `path`, an absolute path outside `/Library/Keychains`, whose password `keeper` keeps. Nothing is
  /// opened yet.
  public init(path: String, keeper: any StorePasswordKeeper) throws {
    guard path.hasPrefix("/"), isQuotable(path) else {
      throw KeystowError.storeUnavailable(reason: "its path is not absolute, or holds a quote or a control character")
    }
    // A keychain made there records partitions, so an upgraded keystow could no longer read it (decision 0002).
    guard !path.contains("/Library/Keychains") else {
      throw KeystowError.storeUnavailable(reason: "keystow keeps its store outside /Library/Keychains")
    }
    // Apple adds a new keychain named like the login keychain to the user's search list.
    guard !path.contains("/login.keychain") else {
      throw KeystowError.storeUnavailable(reason: "keystow does not name its store like the login keychain")
    }
    self.path = path
    self.keeper = keeper
    // keystow never waits on a Keychain dialog: a call that would need one fails instead.
    SecKeychainSetUserInteractionAllowed(false)
  }

  /// Whether the store's file exists.
  public var exists: Bool { FileManager.default.fileExists(atPath: path) }

  /// Throws when the store's file is missing while its password is still kept, as when the file was moved away. Such
  /// a store is unavailable rather than absent, and it is not made again: the file may come back from a backup, and
  /// only the kept password unlocks it.
  public func checkItsFileIsNotLost() throws {
    guard try exists || keeper.password(for: path) == nil else {
      throw KeystowError.storeUnavailable(
        reason: "its file is missing while its password is kept; restore the file, or forget the password to start anew"
      )
    }
  }

  /// Whether the store is open while its keeper keeps no password for it any more, as after the login keychain was
  /// replaced: nothing opens such a store once it is locked. It opens the store as a read does. A store that does not
  /// exist yet has lost none, and a keeper that cannot be asked proves nothing. The keeper is not asked when this store
  /// saw the password itself.
  public func hasLostItsPassword() throws -> Bool {
    guard try keychain() != nil, !sawItsPassword else { return false }
    do {
      return try keeper.password(for: path) == nil
    } catch {
      return false
    }
  }

  /// Throws `KeystowError.passwordLost` when the store has lost its password (``hasLostItsPassword()``), so that nothing
  /// more is stored where it could not be read again.
  public func checkItsPasswordIsNotLost() throws {
    guard try !hasLostItsPassword() else { throw KeystowError.passwordLost(path: path) }
  }

  // MARK: Reading

  /// Every item, sorted by name and read in one call; none when the store does not exist yet.
  public func items() throws -> [StoredItem] {
    try rows().compactMap(Self.storedItem).sorted { $0.name < $1.name }
  }

  /// The items directly inside `folder`, sorted by name; none when the store does not exist yet. Every item's
  /// attributes are read in one call, as in ``items()``, but only the documents of the folder's own items are decoded,
  /// so that listing one folder of a large store stays quick.
  public func items(directlyIn folder: Folder) throws -> [StoredItem] {
    let prefix = folder.path.isEmpty ? "" : folder.path + "/"
    return try rows().filter { row in
      guard let account = row[kSecAttrAccount as String] as? String, account.hasPrefix(prefix) else { return false }
      let rest = account.dropFirst(prefix.count)
      return !rest.isEmpty && !rest.contains("/")
    }.compactMap(Self.storedItem).sorted { $0.name < $1.name }
  }

  /// The attributes of every item, in one call; none when the store does not exist yet.
  private func rows() throws -> [[String: Any]] {
    guard let keychain = try keychain() else { return [] }
    var query = searchQuery(keychain)
    query[kSecReturnAttributes as String] = true
    query[kSecMatchLimit as String] = kSecMatchLimitAll
    var result: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &result)
    if status == errSecItemNotFound { return [] }
    guard status == errSecSuccess, let rows = result as? [[String: Any]] else {
      throw Self.error(status, "listing the items")
    }
    return rows
  }

  /// One item, without its value.
  public func item(_ name: ItemName) throws -> StoredItem {
    guard let keychain = try keychain(), let attributes = try attributes(of: name, in: keychain),
      let item = Self.storedItem(attributes)
    else { throw KeystowError.notFound(name) }
    return item
  }

  /// One item's value. An item whose document this version cannot read is refused, since a later format may guard
  /// its value in a way this version does not know.
  public func value(of name: ItemName) throws -> SecretValue {
    try reveal(name).value
  }

  /// One item's document and value, read together in one call, so that what the document says about the value, such
  /// as its exposure, is about that very value. An item whose document this version cannot read is refused.
  public func reveal(_ name: ItemName) throws -> (document: ItemDocument, value: SecretValue) {
    guard let keychain = try keychain() else { throw KeystowError.notFound(name) }
    var query = itemQuery(name, keychain)
    query[kSecReturnAttributes as String] = true
    query[kSecReturnData as String] = true
    query[kSecMatchLimit as String] = kSecMatchLimitOne
    var result: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &result)
    guard status == errSecSuccess, let found = result as? [String: Any] else {
      throw Self.error(status, "reading \(name)", name)
    }
    guard let document = Self.storedItem(found)?.document else { throw KeystowError.unreadable(name) }
    guard let data = found[kSecValueData as String] as? Data else {
      throw KeystowError.keychain(operation: "reading \(name)", status: status)
    }
    return (document, try SecretValue(Array(data)))
  }

  // MARK: Writing

  /// Stores a new item, and reads it back. An existing name is refused; the first write creates the store.
  public func add(_ name: ItemName, value: SecretValue, document: ItemDocument) throws {
    let keychain = try keychainCreatingIt()
    guard try attributes(of: name, in: keychain) == nil else { throw KeystowError.alreadyExists(name) }
    let encoded = document.encoded()
    let attributes: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: Self.service,
      kSecAttrAccount as String: name.rawValue,
      kSecAttrLabel as String: name.rawValue,
      kSecAttrGeneric as String: Data(encoded),
      kSecValueData as String: Data(value.data),
      kSecUseKeychain as String: keychain,
      kSecAttrAccess as String: try anyProgramAccess(label: name.rawValue),
    ]
    let status = SecItemAdd(attributes as CFDictionary, nil)
    guard status == errSecSuccess else { throw Self.error(status, "storing \(name)", name) }
    try verify(name, value: value, document: encoded, in: keychain)
  }

  /// Changes an item's value, its document or both, and reads it back. What is not given stays as it is. An item
  /// whose document this version cannot read is refused.
  ///
  /// `expected` is for a caller that writes what it settled by an earlier read: the item is read again right before it
  /// is changed, and `KeystowError.itemChanged` is thrown, with nothing changed, when it is gone, when this version
  /// cannot read its document any more, when its document is another than `expected`, or, with `data`, when it holds
  /// another value than `data`. That read and the write are two calls of the Keychain with nothing between them, and
  /// no lock is taken. When neither a value nor a document is given, nothing is compared.
  public func update(
    _ name: ItemName, value: SecretValue? = nil, document: ItemDocument? = nil,
    expecting expected: ItemDocument? = nil, holding data: SecretValue? = nil
  ) throws {
    let encoded = document?.encoded()
    var changes: [String: Any] = [:]
    if let value { changes[kSecValueData as String] = Data(value.data) }
    if let encoded { changes[kSecAttrGeneric as String] = Data(encoded) }
    let keychain: SecKeychain
    if let expected, !changes.isEmpty {
      keychain = try keychainStillHolding(name, as: expected, data: data)
    } else {
      guard let found = try self.keychain() else { throw KeystowError.notFound(name) }
      try requireReadable(name, in: found)
      keychain = found
    }
    guard !changes.isEmpty else { return }
    let status = SecItemUpdate(itemQuery(name, keychain) as CFDictionary, changes as CFDictionary)
    guard status == errSecSuccess else { throw Self.error(status, "changing \(name)", name) }
    try verify(name, value: value, document: encoded, in: keychain)
  }

  /// Renames an item, and reads it back under its new name. A name that is taken is refused, and so is an item whose
  /// document this version cannot read.
  public func rename(_ name: ItemName, to newName: ItemName) throws {
    guard let keychain = try keychain() else { throw KeystowError.notFound(name) }
    let before = try requireReadable(name, in: keychain)
    guard try attributes(of: newName, in: keychain) == nil else { throw KeystowError.alreadyExists(newName) }
    let changes: [String: Any] = [
      kSecAttrAccount as String: newName.rawValue, kSecAttrLabel as String: newName.rawValue,
    ]
    let status = SecItemUpdate(itemQuery(name, keychain) as CFDictionary, changes as CFDictionary)
    if status == errSecDuplicateItem { throw KeystowError.alreadyExists(newName) }
    guard status == errSecSuccess else { throw Self.error(status, "renaming \(name)", name) }
    let document = (before[kSecAttrGeneric as String] as? Data).map(Array.init)
    try verify(newName, value: nil, document: document, in: keychain)
    guard try attributes(of: name, in: keychain) == nil else { throw KeystowError.notVerified(name) }
  }

  /// Removes an item, whatever its document, and checks that it is gone.
  public func remove(_ name: ItemName) throws {
    guard let keychain = try keychain() else { throw KeystowError.notFound(name) }
    let status = SecItemDelete(itemQuery(name, keychain) as CFDictionary)
    guard status == errSecSuccess else { throw Self.error(status, "removing \(name)", name) }
    guard try attributes(of: name, in: keychain) == nil else { throw KeystowError.notVerified(name) }
  }

  /// The attributes of `name`, which must exist and hold a document this version can read.
  @discardableResult
  private func requireReadable(_ name: ItemName, in keychain: SecKeychain) throws -> [String: Any] {
    guard let attributes = try attributes(of: name, in: keychain) else { throw KeystowError.notFound(name) }
    guard Self.storedItem(attributes)?.document != nil else { throw KeystowError.unreadable(name) }
    return attributes
  }

  /// The keychain, when the item `name` in it has the document `expected` and, with `data`, holds that value, both
  /// read in one call. Throws `KeystowError.itemChanged` otherwise.
  private func keychainStillHolding(_ name: ItemName, as expected: ItemDocument, data: SecretValue?) throws
    -> SecKeychain
  {
    // An open keychain stays open once its file is gone, so the file is looked for as well.
    guard exists, let keychain = try keychain() else { throw KeystowError.itemChanged(name) }
    do {
      if let data {
        let now = try reveal(name)
        guard now.document == expected, now.value == data else { throw KeystowError.itemChanged(name) }
      } else {
        guard try item(name).document == expected else { throw KeystowError.itemChanged(name) }
      }
    } catch KeystowError.notFound, KeystowError.unreadable, KeystowError.valueRefused {
      // What no value can be, which only another program stores, is another value than the one that was read.
      throw KeystowError.itemChanged(name)
    }
    return keychain
  }

  /// Checks that `name` reads back with `value` and `document`, each when given.
  func verify(_ name: ItemName, value: SecretValue?, document: [UInt8]?, in keychain: SecKeychain) throws {
    guard let attributes = try attributes(of: name, in: keychain) else { throw KeystowError.notVerified(name) }
    if let document, (attributes[kSecAttrGeneric as String] as? Data).map(Array.init) != document {
      throw KeystowError.notVerified(name)
    }
    if let value, try self.value(of: name) != value { throw KeystowError.notVerified(name) }
  }

  // MARK: Items in the keychain

  /// The attributes of `name`, or `nil` when there is no such item.
  func attributes(of name: ItemName, in keychain: SecKeychain) throws -> [String: Any]? {
    var query = itemQuery(name, keychain)
    query[kSecReturnAttributes as String] = true
    query[kSecMatchLimit as String] = kSecMatchLimitOne
    var result: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &result)
    if status == errSecItemNotFound { return nil }
    guard status == errSecSuccess, let attributes = result as? [String: Any] else {
      throw Self.error(status, "reading \(name)")
    }
    return attributes
  }

  /// The error for a Keychain status, with the exit codes of decision 0003: an item that is missing or taken when
  /// `name` is given, a keychain that refuses, or a failure keystow does not expect.
  static func error(_ status: OSStatus, _ operation: String, _ name: ItemName? = nil) -> KeystowError {
    switch (status, name) {
    case (errSecItemNotFound, let name?): .notFound(name)
    case (errSecDuplicateItem, let name?): .alreadyExists(name)
    case (errSecInteractionNotAllowed, _), (errSecAuthFailed, _):
      .storeUnavailable(reason: "the keychain refused \(operation)")
    default: .keychain(operation: operation, status: status)
    }
  }

  /// A query for every keystow item in `keychain`.
  func searchQuery(_ keychain: SecKeychain) -> [String: Any] {
    [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: Self.service,
      kSecMatchSearchList as String: [keychain],
    ]
  }

  /// A query for the item `name` in `keychain`.
  func itemQuery(_ name: ItemName, _ keychain: SecKeychain) -> [String: Any] {
    var query = searchQuery(keychain)
    query[kSecAttrAccount as String] = name.rawValue
    return query
  }

  /// The item a row of attributes describes; `nil` for a row whose account is not a valid name.
  static func storedItem(_ attributes: [String: Any]) -> StoredItem? {
    guard let account = attributes[kSecAttrAccount as String] as? String, let name = try? ItemName(account) else {
      return nil
    }
    let document = (attributes[kSecAttrGeneric as String] as? Data).flatMap { ItemDocument(decoding: Array($0)) }
    return StoredItem(
      name: name, document: document,
      created: attributes[kSecAttrCreationDate as String] as? Date,
      modified: attributes[kSecAttrModificationDate as String] as? Date)
  }

  /// An access whose decrypt entries let any program read the item, as `security add-generic-password -A` makes.
  func anyProgramAccess(label: String) throws -> SecAccess {
    var access: SecAccess?
    var status = SecAccessCreate(label as CFString, nil, &access)
    guard status == errSecSuccess, let access else {
      throw KeystowError.keychain(operation: "making the item's access", status: status)
    }
    for acl in SecAccessCopyMatchingACLList(access, kSecACLAuthorizationDecrypt) as? [SecACL] ?? [] {
      var applications: CFArray?
      var description: CFString?
      var prompt = SecKeychainPromptSelector()
      status = SecACLCopyContents(acl, &applications, &description, &prompt)
      if status == errSecSuccess { status = SecACLSetContents(acl, nil, description ?? label as CFString, prompt) }
      guard status == errSecSuccess else {
        throw KeystowError.keychain(operation: "making the item's access", status: status)
      }
    }
    return access
  }

  // MARK: Opening

  /// The open, unlocked keychain; `nil` when the store does not exist yet.
  func keychain() throws -> SecKeychain? {
    if let opened { return opened }
    guard exists else { return nil }
    var keychain: SecKeychain?
    guard SecKeychainOpen(path, &keychain) == errSecSuccess, let keychain else {
      throw KeystowError.storeUnavailable(reason: "its file cannot be opened")
    }
    var state: SecKeychainStatus = 0
    guard SecKeychainGetStatus(keychain, &state) == errSecSuccess else {
      throw KeystowError.storeUnavailable(reason: "its file cannot be read")
    }
    if state & SecKeychainStatus(kSecUnlockStateStatus) == 0 {
      guard let password = try keeper.password(for: path) else {
        throw KeystowError.storeUnavailable(reason: "its password is missing from the keychain that keeps it")
      }
      let bytes = Array(password.utf8)
      guard SecKeychainUnlock(keychain, UInt32(bytes.count), bytes, true) == errSecSuccess else {
        throw KeystowError.storeUnavailable(reason: "it does not unlock with its password")
      }
      sawItsPassword = true
    }
    opened = keychain
    return keychain
  }

  /// The open keychain, created first when the store does not exist yet: a random password that the keeper keeps and
  /// that is read back, and no automatic lock. A store that lost its file is not created again
  /// (``checkItsFileIsNotLost()``).
  func keychainCreatingIt() throws -> SecKeychain {
    if let keychain = try keychain() { return keychain }
    try checkItsFileIsNotLost()
    let directory = URL(fileURLWithPath: path).deletingLastPathComponent()
    try? FileManager.default.createDirectory(
      at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    var random = [UInt8](repeating: 0, count: 32)
    guard SecRandomCopyBytes(kSecRandomDefault, random.count, &random) == errSecSuccess else {
      throw KeystowError.storeUnavailable(reason: "no random bytes for its password")
    }
    let password = random.map { String(format: "%02x", $0) }.joined()
    let bytes = Array(password.utf8)
    var created: SecKeychain?
    guard SecKeychainCreate(path, UInt32(bytes.count), bytes, false, nil, &created) == errSecSuccess,
      let keychain = created
    else { throw KeystowError.storeUnavailable(reason: "its file cannot be created") }
    var settings = SecKeychainSettings(
      version: UInt32(SEC_KEYCHAIN_SETTINGS_VERS1), lockOnSleep: false, useLockInterval: false,
      lockInterval: UInt32(Int32.max))
    var kept = false
    do {
      guard SecKeychainSetSettings(keychain, &settings) == errSecSuccess else {
        throw KeystowError.storeUnavailable(reason: "its automatic lock cannot be turned off")
      }
      try keeper.keep(password, for: path)
      kept = true
      guard try keeper.password(for: path) == password else {
        throw KeystowError.storeUnavailable(reason: "its password did not read back as kept")
      }
    } catch {
      // Without its kept password the new file could never be unlocked again, so neither is left behind.
      if kept { try? keeper.forget(for: path) }
      guard SecKeychainDelete(keychain) == errSecSuccess else {
        throw KeystowError.storeUnavailable(reason: "it was left half made, and its file \(path) must be removed")
      }
      throw error
    }
    opened = keychain
    sawItsPassword = true
    return keychain
  }
}
