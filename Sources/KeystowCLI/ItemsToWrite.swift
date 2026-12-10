import ArgumentParser
import KeystowCore

/// What `import` and `restore` do alike (decision 0005): every name is checked before anything is written, then one
/// item is written at a time, and a failure after the first write lists what was written.
struct ItemsToWrite {
  /// One item to write. With no document, a new item gets the default one and an existing item keeps its own, as
  /// `import` writes; with a document, a new or an existing item gets it, as `restore` writes.
  struct Entry {
    let name: ItemName
    let value: SecretValue
    let document: ItemDocument?
  }

  let entries: [Entry]

  /// Checks every name and writes the items to `store`, in order. Returns the names that the store held before.
  ///
  /// Without `replacing`, every name that is taken is named on standard error and the command exits with the code of
  /// that error, 5. With it, an item this version cannot read, or a protected one, stops it with 7. Nothing is written
  /// then.
  @discardableResult
  func write(to store: Store, replacing: Bool, _ context: Context) throws -> Set<ItemName> {
    let existing = Dictionary(uniqueKeysWithValues: try store.items().map { ($0.name, $0) })
    try checkTakenNames(existing: existing, replacing: replacing, context)
    try writeInOrder(existing: existing, to: store, context)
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
      guard let document = existing[name]?.document else { throw KeystowError.unreadable(name) }
      guard document.exposure != .protected else { throw KeystowError.protected(name) }
    }
  }

  /// Writes the entries in order: a name that is taken is updated and any other is added, with the default document
  /// when the entry has none. A failure after the first write lists what was stored.
  private func writeInOrder(existing: [ItemName: StoredItem], to store: Store, _ context: Context) throws {
    var stored: [ItemName] = []
    do {
      for entry in entries {
        if existing[entry.name] != nil {
          try store.update(entry.name, value: entry.value, document: entry.document)
        } else {
          let document = entry.document ?? ItemDocument(exposure: .default(for: nil))
          try store.add(entry.name, value: entry.value, document: document)
        }
        stored.append(entry.name)
      }
    } catch {
      // Once something is stored, the code of the cause would mislead: it says that nothing was.
      guard !stored.isEmpty else { throw error }
      reportPartialFailure(error, changes: stored.map { "\($0) was stored" }, to: context.streams)
      throw ExitCode(1)
    }
  }
}
