import KeystowCore

/// One item with what `show` adds to it: the items that refer to it, and every name in the store, by which a
/// reference is told to be missing (decision 0003). It never holds the item's value.
struct ItemDetails {
  let item: StoredItem
  /// The items whose fields refer to this one, in the order of `items`.
  let referredBy: [ItemName]
  let existing: Set<ItemName>

  /// The details of `name` among `items`, or `KeystowError.notFound` when no item has that name.
  static func of(_ name: ItemName, among items: [StoredItem]) throws -> ItemDetails {
    guard let item = items.first(where: { $0.name == name }) else { throw KeystowError.notFound(name) }
    let referredBy = items.filter { other in
      other.document?.references.contains { $0.target == name } ?? false
    }.map(\.name)
    return ItemDetails(item: item, referredBy: referredBy, existing: Set(items.map(\.name)))
  }
}
