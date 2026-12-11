import Foundation
import KeystowCore
import Security

/// A store in a directory of its own under the temporary directory. Its password is kept in a throwaway keychain that
/// stands in for the login keychain, so neither the store nor its password reaches a keychain of the user.
public final class TestStore {
  /// The directory that holds the store and is deleted with it.
  public let directory: URL

  /// The store's path; the file exists once something is written.
  public let path: String

  /// The keychain that stands in for the login keychain.
  public let keeperKeychain: ThrowawayKeychain

  /// The keeper that keeps the store's password in ``keeperKeychain``.
  public let keeper: SecurityToolPasswordKeeper

  public init() throws {
    keeperKeychain = try ThrowawayKeychain()
    directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("keystow-test-\(UUID().uuidString)", isDirectory: true)
    path = directory.appendingPathComponent("keystow.keychain-db").path
    do {
      keeper = try SecurityToolPasswordKeeper(keychainPath: keeperKeychain.path)
    } catch {
      keeperKeychain.delete()
      throw error
    }
  }

  /// A new ``Store`` on this path, as a new keystow process would open it.
  public func open(keeper: (any StorePasswordKeeper)? = nil) throws -> Store {
    try Store(path: path, keeper: keeper ?? self.keeper)
  }

  /// Locks the store's file, as logging out would.
  public func lock() {
    var keychain: SecKeychain?
    if SecKeychainOpen(path, &keychain) == errSecSuccess, let keychain { SecKeychainLock(keychain) }
  }

  /// Deletes the store's file and keeps its password, as moving the file away would.
  public func removeFile() {
    var keychain: SecKeychain?
    if SecKeychainOpen(path, &keychain) == errSecSuccess, let keychain { SecKeychainDelete(keychain) }
  }

  /// Adds an item whose document is in a later format, as a later keystow would write it. The store must have been
  /// written to, so that its file exists and is unlocked.
  public func addItemOfALaterFormat(_ name: String) throws {
    var keychain: SecKeychain?
    var status = SecKeychainOpen(path, &keychain)
    if status == errSecSuccess, let keychain {
      let attributes: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: Store.service,
        kSecAttrAccount as String: name, kSecAttrLabel as String: name,
        kSecAttrGeneric as String: Data(#"{"v":2,"exposure":"inject","fields":{}}"#.utf8),
        kSecValueData as String: Data("later".utf8), kSecUseKeychain as String: keychain,
      ]
      status = SecItemAdd(attributes as CFDictionary, nil)
    }
    guard status == errSecSuccess else { throw KeychainStatusError(status: status) }
  }

  /// Puts `bytes` where the store keeps the record of its keys, as another version of keystow or another program
  /// would write it. The store must have been written to, so that its file exists and is unlocked.
  public func writeKeysRecord(_ bytes: [UInt8]) throws {
    var keychain: SecKeychain?
    var status = SecKeychainOpen(path, &keychain)
    if status == errSecSuccess, let keychain {
      let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: Store.protectionService,
        kSecAttrAccount as String: Store.protectionAccount, kSecMatchSearchList as String: [keychain],
      ]
      SecItemDelete(query as CFDictionary)
      let attributes: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: Store.protectionService,
        kSecAttrAccount as String: Store.protectionAccount, kSecValueData as String: Data(bytes),
        kSecUseKeychain as String: keychain,
      ]
      status = SecItemAdd(attributes as CFDictionary, nil)
    }
    guard status == errSecSuccess else { throw KeychainStatusError(status: status) }
  }

  /// Deletes the store, its directory and the keychain that kept its password.
  public func delete() {
    var keychain: SecKeychain?
    if FileManager.default.fileExists(atPath: path), SecKeychainOpen(path, &keychain) == errSecSuccess,
      let keychain
    {
      SecKeychainDelete(keychain)
    }
    try? FileManager.default.removeItem(at: directory)
    keeperKeychain.delete()
  }
}

/// Runs `body` with a new test store, and deletes the store when `body` returns or throws.
public func withTestStore<Result>(_ body: (TestStore) throws -> Result) throws -> Result {
  let store = try TestStore()
  defer { store.delete() }
  return try body(store)
}
