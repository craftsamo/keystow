import KeystowCore

/// Changes the fields and exposure of the item `name` as `changes` say, never its value, and returns the warnings
/// `edit` gives (decisions 0003, 0006). It writes to no stream, and refuses `changes` that change nothing before the
/// store opens. An exposure that stops being `protected` opens the
/// value, so this may block while a Touch ID dialog waits. Nothing is written when the item's document, or a value
/// that is to be written back, changed since it was read.
func edit(_ name: ItemName, changes: FieldChanges, in context: Context) throws -> [Notice] {
  // The usage is checked before the store opens, so a usage error is one whatever the store's state.
  guard !changes.isEmpty else {
    throw KeystowError.invalidUsage(reason: "edit needs a field, a --ref or an --exposure to change")
  }
  let store = try context.makeStore()
  // An exposure that is given may take the item into protection or out of it, and what the item holds changes with
  // that. Its data is then read with its document, in one read, so that the document is about that very data.
  let document: ItemDocument
  var held: SecretValue?
  if changes.exposure == nil {
    guard let found = try store.item(name).document else { throw KeystowError.unreadable(name) }
    document = found
  } else {
    (document, held) = try store.reveal(name)
  }
  let changed = changes.applied(to: document)
  let data = try held.flatMap {
    try dataAcrossProtection(of: name, holding: $0, from: document.exposure, to: changed.exposure, in: store, context)
  }
  // A change that changes nothing, such as removing a field the item lacks, still succeeds.
  if changed != document || data != nil {
    try store.update(name, value: data, document: changed, expecting: document, holding: data == nil ? nil : held)
  }
  return try store.missingReferenceNotices(changes.writtenReferences, of: name)
}

/// What the item named `name`, which holds `data`, is to hold once its exposure went from `old` to `new`: its value
/// sealed when it becomes protected, which asks for nothing, its value opened when it stops being protected, which
/// asks for Touch ID, and `nil` when what it holds stays as it is.
private func dataAcrossProtection(
  of name: ItemName, holding data: SecretValue, from old: Exposure, to new: Exposure, in store: Store,
  _ context: Context
) throws -> SecretValue? {
  guard (old == .protected) != (new == .protected) else { return nil }
  let protection = context.protection(of: store)
  if new == .protected { return try protection.seal(data).itemData }
  let sealed = try Protection.sealedValue(of: name, in: data)
  return try protection.open([(name, sealed)], reason: Protection.reasonToUnprotect(name))[0]
}
