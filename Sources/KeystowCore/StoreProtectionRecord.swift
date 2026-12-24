import Foundation
import Security

/// The store's record of its keys (decision 0006), and its note of a replacement of the recovery key that is under way
/// (``RecoveryReplacement``): generic passwords beside the items, under a service of their own, so that neither is an
/// item and no listing shows them. Like an item, any program may decrypt them: they hold no secret.
extension Store {
  /// The service of the record and of the note, which no item has.
  public static let protectionService = "keystow.protection"
  /// The account of the record.
  public static let protectionAccount = "keys"
  /// The account of the note.
  public static let replacementAccount = "replacement"

  /// The store's record of its keys, or `nil` when it has none or does not exist yet. A record that this version
  /// cannot read is refused, since what it says of the keys is then unknown.
  public func protectionRecord() throws -> ProtectionRecord? {
    guard let keychain = try keychain(), let data = try protectionData(of: Self.protectionAccount, in: keychain) else {
      return nil
    }
    guard let record = ProtectionRecord(decoding: data) else { throw KeystowError.keysRecordUnreadable }
    return record
  }

  /// Writes `record` in place of the record that the store has, or as its first, and reads it back. The first write
  /// to a store creates it.
  public func setProtectionRecord(_ record: ProtectionRecord) throws {
    try setProtectionData(record.encoded(), of: Self.protectionAccount, operation: "writing the record of the keys")
  }

  /// The store's note of a replacement of the recovery key, or `nil` when it has none or does not exist yet. A note
  /// that this version cannot read is refused as a record is.
  public func recoveryReplacement() throws -> RecoveryReplacement? {
    guard let keychain = try keychain(), let data = try protectionData(of: Self.replacementAccount, in: keychain) else {
      return nil
    }
    guard let replacement = RecoveryReplacement(decoding: data) else { throw KeystowError.keysRecordUnreadable }
    return replacement
  }

  /// Writes `replacement` in place of a note that the store has, or as one, and reads it back.
  public func beginRecoveryReplacement(_ replacement: RecoveryReplacement) throws {
    try setProtectionData(
      replacement.encoded(), of: Self.replacementAccount, operation: "writing the note of the replacement")
  }

  /// Removes the note and checks that it is gone. Nothing happens when there is none.
  public func endRecoveryReplacement() throws {
    guard let keychain = try keychain() else { return }
    let status = SecItemDelete(protectionQuery(Self.replacementAccount, keychain) as CFDictionary)
    guard status == errSecSuccess || status == errSecItemNotFound else {
      throw Self.error(status, "removing the note of the replacement")
    }
    guard try protectionData(of: Self.replacementAccount, in: keychain) == nil else {
      throw KeystowError.keysRecordNotVerified
    }
  }

  /// The note of a replacement that was not done: ``recoveryReplacement()``, but `nil` when the store's record names
  /// the recovery key of the note already, so that only the note was left. The record is read only when there is a
  /// note.
  public func unfinishedReplacement() throws -> RecoveryReplacement? {
    guard let replacement = try recoveryReplacement(),
      try protectionRecord()?.recovery != replacement.recovery
    else { return nil }
    return replacement
  }

  /// Writes `bytes` as the data of `account`, in place of what it holds or as its first, and reads them back.
  private func setProtectionData(_ bytes: [UInt8], of account: String, operation: String) throws {
    let keychain = try keychainCreatingIt()
    let encoded = Data(bytes)
    let status: OSStatus
    if try protectionData(of: account, in: keychain) == nil {
      var attributes = protectionQuery(account, keychain)
      attributes[kSecMatchSearchList as String] = nil
      attributes[kSecAttrLabel as String] = Self.protectionService
      attributes[kSecValueData as String] = encoded
      attributes[kSecUseKeychain as String] = keychain
      attributes[kSecAttrAccess as String] = try anyProgramAccess(label: Self.protectionService)
      status = SecItemAdd(attributes as CFDictionary, nil)
    } else {
      let changes = [kSecValueData as String: encoded]
      status = SecItemUpdate(protectionQuery(account, keychain) as CFDictionary, changes as CFDictionary)
    }
    guard status == errSecSuccess else { throw Self.error(status, operation) }
    guard try protectionData(of: account, in: keychain) == bytes else { throw KeystowError.keysRecordNotVerified }
  }

  /// The data of `account` in `keychain`, or `nil` when there is none.
  private func protectionData(of account: String, in keychain: SecKeychain) throws -> [UInt8]? {
    var query = protectionQuery(account, keychain)
    query[kSecReturnData as String] = true
    query[kSecMatchLimit as String] = kSecMatchLimitOne
    var result: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &result)
    if status == errSecItemNotFound { return nil }
    guard status == errSecSuccess, let data = result as? Data else {
      let what = account == Self.protectionAccount ? "record of the keys" : "note of the replacement"
      throw Self.error(status, "reading the \(what)")
    }
    return Array(data)
  }

  /// A query for what `account` holds in `keychain`.
  private func protectionQuery(_ account: String, _ keychain: SecKeychain) -> [String: Any] {
    [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: Self.protectionService,
      kSecAttrAccount as String: account,
      kSecMatchSearchList as String: [keychain],
    ]
  }
}
