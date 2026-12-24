import KeystowCore

/// What `set` checks before it reads a value, kept for the write once the value is there (decisions 0003, 0006). It
/// writes to no stream and never holds a value. Its properties are private, so the memberwise initializer is too: only
/// `prepare` makes one, and no write comes without its checks.
struct PreparedSet {
  private let store: Store
  /// The item that is replaced, or `nil` when the name is new.
  private let existing: ItemDocument?
  private let document: ItemDocument
  /// What seals the value, for a protected item.
  private let sealer: Protection.Sealer?
  private let name: ItemName
  private let references: [(field: FieldKey, target: ItemName)]

  /// Opens the store of `context`, refused when it has lost its password, and checks `name`: refused when it exists and
  /// `replace` is false, or when this version cannot read it; and, for a protected item, whether the store can seal.
  /// Nothing is written.
  static func prepare(_ name: ItemName, changes: FieldChanges, replace: Bool, in context: Context) throws
    -> PreparedSet
  {
    let store = try context.makeStore()
    try store.checkItsPasswordIsNotLost()
    // The name is checked before the value is asked for, so a refusal never wastes a typed or piped value.
    var existing: ItemDocument?
    do {
      let item = try store.item(name)
      guard replace else { throw KeystowError.alreadyExists(name) }
      guard let document = item.document else { throw KeystowError.unreadable(name) }
      existing = document
    } catch KeystowError.notFound {
      existing = nil
    }
    let document = changes.applied(to: existing ?? ItemDocument(exposure: .default(for: changes.type)))
    // Whether the store can seal is found before the value is asked for, too. A value that replaces a protected one
    // is sealed like any other, and nothing of the old one is opened.
    let sealer = document.exposure == .protected ? try context.protection(of: store).sealer() : nil
    return PreparedSet(
      store: store, existing: existing, document: document, sealer: sealer, name: name,
      references: changes.writtenReferences)
  }

  /// Writes `value`, sealed for a protected item, and returns the warnings `set` gives.
  func write(_ value: SecretValue) throws -> [Notice] {
    let data = try sealer?.seal(value).itemData ?? value
    if let existing {
      try store.update(name, value: data, document: document == existing ? nil : document)
    } else {
      try store.add(name, value: data, document: document)
    }
    return try store.missingReferenceNotices(references, of: name)
  }
}
