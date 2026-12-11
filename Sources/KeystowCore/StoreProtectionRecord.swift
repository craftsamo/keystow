import Foundation
import Security

/// The store's record of its keys (decision 0006): one generic password beside the items, under a service of its
/// own, so that it is no item and no listing shows it. Like an item, any program may decrypt it: it holds no secret.
extension Store {
  /// The service of the record, which no item has.
  public static let protectionService = "keystow.protection"
  /// The account of the record.
  public static let protectionAccount = "keys"

  /// The store's record of its keys, or `nil` when it has none or does not exist yet. A record that this version
  /// cannot read is refused, since what it says of the keys is then unknown.
  public func protectionRecord() throws -> ProtectionRecord? {
    guard let keychain = try keychain(), let data = try protectionRecordData(in: keychain) else { return nil }
    guard let record = ProtectionRecord(decoding: data) else { throw KeystowError.keysRecordUnreadable }
    return record
  }

  /// Writes `record` in place of the record that the store has, or as its first, and reads it back. The first write
  /// to a store creates it.
  public func setProtectionRecord(_ record: ProtectionRecord) throws {
    let keychain = try keychainCreatingIt()
    let encoded = Data(record.encoded())
    let operation = "writing the record of the keys"
    let status: OSStatus
    if try protectionRecordData(in: keychain) == nil {
      var attributes = protectionRecordQuery(keychain)
      attributes[kSecMatchSearchList as String] = nil
      attributes[kSecAttrLabel as String] = Self.protectionService
      attributes[kSecValueData as String] = encoded
      attributes[kSecUseKeychain as String] = keychain
      attributes[kSecAttrAccess as String] = try anyProgramAccess(label: Self.protectionService)
      status = SecItemAdd(attributes as CFDictionary, nil)
    } else {
      let changes = [kSecValueData as String: encoded]
      status = SecItemUpdate(protectionRecordQuery(keychain) as CFDictionary, changes as CFDictionary)
    }
    guard status == errSecSuccess else { throw Self.error(status, operation) }
    guard try protectionRecordData(in: keychain) == Array(encoded) else { throw KeystowError.keysRecordNotVerified }
  }

  /// The bytes of the record in `keychain`, or `nil` when there is none.
  private func protectionRecordData(in keychain: SecKeychain) throws -> [UInt8]? {
    var query = protectionRecordQuery(keychain)
    query[kSecReturnData as String] = true
    query[kSecMatchLimit as String] = kSecMatchLimitOne
    var result: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &result)
    if status == errSecItemNotFound { return nil }
    guard status == errSecSuccess, let data = result as? Data else {
      throw Self.error(status, "reading the record of the keys")
    }
    return Array(data)
  }

  /// A query for the record in `keychain`.
  private func protectionRecordQuery(_ keychain: SecKeychain) -> [String: Any] {
    [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: Self.protectionService,
      kSecAttrAccount as String: Self.protectionAccount,
      kSecMatchSearchList as String: [keychain],
    ]
  }
}
