import ArgumentParser
import KeystowCore

/// What `import` and `restore` do alike (decision 0005): every name is checked before anything is written, then one
/// item is written at a time, and a failure after the first write lists what was written.
struct ItemsToWrite {
  /// One item to write. With no document, a new item gets the default one and an existing item keeps its own, as
  /// `import` writes, and the value is sealed when that item is protected. With a document, a new or an existing
  /// item gets it and the value as it is, as `restore` writes: a protected item's value is its sealed value.
  struct Entry {
    let name: ItemName
    let value: SecretValue
    let document: ItemDocument?
  }

  let entries: [Entry]

  /// A record of keys that the store takes before the first item, when it has none of its own: the one that a
  /// backup holds (decision 0006).
  var protection: ProtectionRecord?

  /// What the partial failure says of a record that was written before it.
  private static let recordStored = "the record of the store's keys was stored"

  /// Checks every name and writes the items to `store`, in order. Returns the names that the store held before. A
  /// store that has lost its password takes none, and stops the command with 7.
  ///
  /// Without `replacing`, every name that is taken is named on standard error and the command exits with the code of
  /// that error, 5. With it, an item this version cannot read stops it with 7, and so does a protected item whose
  /// new value the store cannot seal. Nothing is written then.
  @discardableResult
  func write(to store: Store, replacing: Bool, _ context: Context) throws -> Set<ItemName> {
    try store.checkItsPasswordIsNotLost()
    let existing = Dictionary(uniqueKeysWithValues: try store.items().map { ($0.name, $0) })
    try checkTakenNames(existing: existing, replacing: replacing, context)
    let entries = try sealingForProtectedItems(existing: existing, in: store, context)
    let record = try protection.flatMap { try store.protectionRecord() == nil ? $0 : nil }
    try Self.writeInOrder(entries, after: record, existing: existing, to: store, context)
    return Set(existing.keys)
  }

  /// Refuses the names that are taken before anything is written.
  private func checkTakenNames(existing: [ItemName: StoredItem], replacing: Bool, _ context: Context) throws {
    let taken = entries.map(\.name).filter { existing[$0] != nil }
    guard replacing else {
      for name in taken { context.streams.error("keystow: \(KeystowError.alreadyExists(name).message)\n") }
      if let first = taken.first { throw ExitCode(KeystowError.alreadyExists(first).exitCode) }
      return
    }
    for name in taken {
      guard existing[name]?.document != nil else { throw KeystowError.unreadable(name) }
    }
  }

  /// The entries, each as it is written. An entry with no document that takes the place of a protected item's value
  /// leaves the item its document, and so its protection: its value is sealed, which asks for no Touch ID
  /// (decision 0006). The store's keys are found once, and before anything is written, so a store that cannot seal
  /// stops the command with 7.
  private func sealingForProtectedItems(existing: [ItemName: StoredItem], in store: Store, _ context: Context) throws
    -> [Entry]
  {
    func staysProtected(_ entry: Entry) -> Bool {
      entry.document == nil && existing[entry.name]?.document?.exposure == .protected
    }
    guard entries.contains(where: staysProtected) else { return entries }
    let sealer = try context.protection(of: store).sealer()
    return try entries.map { entry in
      guard staysProtected(entry) else { return entry }
      return Entry(name: entry.name, value: try sealer.seal(entry.value).itemData, document: nil)
    }
  }

  /// Writes `record` when there is one, and then `entries` in order: a name that is taken is updated, only while its
  /// item has the document that `existing` holds for it, and any other is added, with the default document when the
  /// entry has none. A failure after the first write lists what was stored.
  private static func writeInOrder(
    _ entries: [Entry], after record: ProtectionRecord?, existing: [ItemName: StoredItem], to store: Store,
    _ context: Context
  ) throws {
    var stored: [String] = []
    do {
      if let record {
        try store.setProtectionRecord(record)
        stored.append(recordStored)
      }
      for entry in entries {
        if let item = existing[entry.name] {
          try store.update(entry.name, value: entry.value, document: entry.document, expecting: item.document)
        } else {
          let document = entry.document ?? ItemDocument(exposure: .default(for: nil))
          try store.add(entry.name, value: entry.value, document: document)
        }
        stored.append("\(entry.name) was stored")
      }
    } catch {
      // Once something is stored, the code of the cause would mislead: it says that nothing was.
      guard !stored.isEmpty else { throw error }
      reportPartialFailure(error, changes: stored, to: context.streams)
      throw ExitCode(1)
    }
  }
}
