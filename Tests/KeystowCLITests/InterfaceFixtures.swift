import KeystowCore

@testable import KeystowCLI

/// Items, folders and snapshots built in memory, for the tests of the interface's state: no keychain is touched.
enum InterfaceFixtures {
  static func name(_ text: String) -> ItemName { try! ItemName(text) }

  static func folder(_ text: String) -> Folder { try! Folder(text) }

  /// An item that holds the `type` field when one is given, and that this version cannot read when `isReadable` is false.
  static func item(_ text: String, type: ItemType? = nil, isReadable: Bool = true) -> StoredItem {
    let fields = type.map { [FieldKey(.type): FieldValue.text($0.rawValue)] } ?? [:]
    return StoredItem(
      name: name(text), document: isReadable ? ItemDocument(exposure: .inject, fields: fields) : nil, created: nil,
      modified: nil)
  }

  /// Five items in the order of `ls`: two in `acme/web/`, an item and a folder that are both called `aws/prod`, and
  /// one in `me/`.
  static let items: [StoredItem] = [
    item("acme/web/DATABASE_URL", type: .connection),
    item("acme/web/TOKEN", type: .token),
    item("aws/prod"),
    item("aws/prod/ACCESS_KEY", type: .apiKey),
    item("me/SIGNING_KEY", type: .privateKey),
  ]

  static func snapshot(items: [StoredItem] = items, problems: [StoreProblem] = []) -> StoreSnapshot {
    StoreSnapshot(path: "/tmp/keystow.keychain-db", state: .unlocked, items: items, problems: problems)
  }
}
