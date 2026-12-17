import KeystowCore

/// Removes the items `names` from the store of `context` (decision 0003), each once, in the order of its first
/// mention. It writes to no stream. Every name is checked first, so a missing one removes nothing. It returns a notice
/// for each field of an item that remains and refers to an item that was removed. A failure during the removals,
/// after one was made, throws `PartialFailure`; a failure before any removal throws its own error, and so does one in
/// the listing that follows the removals.
func remove(_ requested: [ItemName], in context: Context) throws -> [Notice] {
  var names: [ItemName] = []
  for name in requested where !names.contains(name) { names.append(name) }
  let store = try context.makeStore()
  let existing = Set(try store.items().map(\.name))
  if let missing = names.first(where: { !existing.contains($0) }) { throw KeystowError.notFound(missing) }
  var removed: [ItemName] = []
  do {
    for name in names {
      try store.remove(name)
      removed.append(name)
    }
  } catch {
    // Once something is removed, the code of the cause would mislead: exit code 4 says that nothing was.
    guard !removed.isEmpty else { throw error }
    throw PartialFailure(cause: error, changes: removed.map(CompletedChange.removed))
  }
  let gone = Set(removed)
  return try store.items().flatMap { item in
    (item.document?.references ?? []).filter { gone.contains($0.target) }.map {
      Notice.removedReference(item: item.name, field: $0.field, target: $0.target)
    }
  }
}
