import KeystowCore

/// What `set` checks before it reads a value, kept for the write once the value is there (decisions 0003, 0006). It
/// writes to no stream and never holds a value. Its properties are private, so the memberwise initializer is too: only
/// `prepare` makes one, and no write comes without its checks.
struct PreparedSet {
  /// Which items a value may be written to.
  enum Target {
    /// A name that no item has, as for `set`.
    case new
    /// An item that exists, so that none is made, as for the interface's `v`.
    case existing
    /// An item that exists, which is replaced, or a name that no item has, as for `set --replace`.
    case either
  }

  private let store: Store
  private let target: Target
  /// The item that is replaced, or `nil` when the name is new.
  private let existing: ItemDocument?
  private let document: ItemDocument
  /// What seals the value, for a protected item.
  private let protection: Protection?
  private let name: ItemName
  private let references: [(field: FieldKey, target: ItemName)]

  /// Opens the store of `context`, refused when it has lost its password, and checks `name` against `target`: refused
  /// when it exists and is to be new, when it is missing and has to exist, or when this version cannot read it; and,
  /// for a protected item, whether the store can seal. Nothing is written.
  static func prepare(_ name: ItemName, changes: FieldChanges, for target: Target, in context: Context) throws
    -> PreparedSet
  {
    let store = try context.makeStore()
    try store.checkItsPasswordIsNotLost()
    // The name is checked before the value is asked for, so a refusal never wastes a typed or piped value.
    var existing: ItemDocument?
    do {
      let item = try store.item(name)
      guard target != .new else { throw KeystowError.alreadyExists(name) }
      guard let document = item.document else { throw KeystowError.unreadable(name) }
      existing = document
    } catch KeystowError.notFound {
      guard target != .existing else { throw KeystowError.notFound(name) }
      existing = nil
    }
    let document = changes.applied(to: existing ?? ItemDocument(exposure: .default(for: changes.type)))
    // Whether the store can seal is found before the value is asked for, too. A value that replaces a protected one
    // is sealed like any other, and nothing of the old one is opened.
    let protection = document.exposure == .protected ? context.protection(of: store) : nil
    _ = try protection?.sealer()
    return PreparedSet(
      store: store, target: target, existing: existing, document: document, protection: protection, name: name,
      references: changes.writtenReferences)
  }

  /// Writes `value`, sealed for a protected item to the keys that the store has now, and returns the warnings `set`
  /// gives. Nothing is written when the item changed since `prepare` read it, or was made since it found none for a
  /// value that may replace one.
  func write(_ value: SecretValue) throws -> [Notice] {
    let data = try protection?.sealer().seal(value).itemData ?? value
    if let existing {
      try store.update(name, value: data, document: document == existing ? nil : document, expecting: existing)
    } else {
      do {
        try store.add(name, value: data, document: document)
      } catch KeystowError.alreadyExists where target == .either {
        throw KeystowError.itemChanged(name)
      }
    }
    return try store.missingReferenceNotices(references, of: name)
  }
}
