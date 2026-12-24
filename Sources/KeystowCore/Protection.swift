/// The Touch ID tier of one store (decision 0006): it seals a value to the store's keys, and opens protected values
/// under one approval, after every check that needs no dialog. What stops it is a ``KeystowError`` that names the
/// way on.
public struct Protection {
  /// How this Mac stands to the store's protected values, as far as it shows without a dialog.
  public enum Standing: Equatable, Sendable {
    /// The store has no record of keys.
    case noRecord
    /// The store's keys are not this Mac's own to use: another Mac's, or changed.
    case keysNotThisMacs
    /// The store's keys are this Mac's own: its record, and the public halves of the Mac's keys.
    case ready(ProtectionRecord, MacPublicKeys)
  }

  /// Why this Mac's keys do not open a protected item, as far as that shows without a dialog.
  public enum Unopenable: Equatable, Sendable {
    /// The store has no record of keys.
    case noRecord
    /// The store's record of its keys is in a format that this version cannot read.
    case recordUnreadable
    /// The store's keys are not this Mac's own to use: another Mac's, or changed.
    case keysNotThisMacs
    /// The item is sealed to other keys than the store's.
    case sealedToOtherKeys
    /// What the item holds is no sealed value.
    case notSealed
  }

  private let store: Store
  private let keys: any MacKeys

  /// The tier of `store`, with `keys` for the Mac's keys and the approval.
  public init(store: Store, keys: any MacKeys) {
    self.store = store
    self.keys = keys
  }

  /// The sealed value that a protected item named `name` holds as its data. Throws
  /// `KeystowError.sealedValueUnreadable` when the data is none.
  public static func sealedValue(of name: ItemName, in data: SecretValue) throws -> SealedValue {
    guard let sealed = try? SealedValue(text: String(decoding: data.data, as: UTF8.self)) else {
      throw KeystowError.sealedValueUnreadable(name)
    }
    return sealed
  }

  /// How this Mac stands to the store's protected values. It asks for nothing.
  public func standing() throws -> Standing {
    guard let record = try store.protectionRecord() else { return .noRecord }
    guard keys.areOwn(record.keys), let publicKeys = try? keys.publicKeys(of: record.keys) else {
      return .keysNotThisMacs
    }
    return .ready(record, publicKeys)
  }

  /// What seals values to a store's keys and to its recovery key, found once: for a command that seals several
  /// values, or that must know that it can seal before it asks for a value.
  public struct Sealer {
    private let keys: MacPublicKeys
    private let recovery: RecoveryRecipient

    fileprivate init(keys: MacPublicKeys, recovery: RecoveryRecipient) {
      self.keys = keys
      self.recovery = recovery
    }

    /// `value` sealed. It asks for nothing, since a value is sealed to public halves.
    public func seal(_ value: SecretValue) throws -> SealedValue {
      try SealedValue.seal(value, to: keys, recovery: recovery)
    }
  }

  /// What seals values to the store's keys and to its recovery key. A store with no recovery key yet seals nothing,
  /// and neither does one whose keys this Mac cannot use: this Mac could not open what it sealed.
  public func sealer() throws -> Sealer {
    switch try standing() {
    case .noRecord: throw KeystowError.noRecoveryKey
    case .keysNotThisMacs: throw KeystowError.keysNotThisMacs
    case .ready(let record, let publicKeys): return Sealer(keys: publicKeys, recovery: record.recovery)
    }
  }

  /// What seals values to the keys and to the recovery key that `record` names, whether the store holds that record
  /// yet or not: for a command that is about to give the store new keys. The keys must be this Mac's own to use.
  public func sealer(for record: ProtectionRecord) throws -> Sealer {
    guard keys.areOwn(record.keys), let publicKeys = try? keys.publicKeys(of: record.keys) else {
      throw KeystowError.keysNotThisMacs
    }
    return Sealer(keys: publicKeys, recovery: record.recovery)
  }

  /// `value` sealed to the store's keys and to its recovery key, as ``sealer()`` seals it.
  public func seal(_ value: SecretValue) throws -> SealedValue {
    try sealer().seal(value)
  }

  /// The reason that the dialog shows for a read of the items named `names`. macOS puts a reason into a sentence
  /// of its own, which names the program that asks: in English, `"keystow" is trying to <reason>.`
  public static func reasonToRead(_ names: [ItemName]) -> String {
    names.count == 1 ? "read the protected item \(names[0])" : "read \(names.count) protected items"
  }

  /// The reason that the dialog shows for a read of the items named `names` on behalf of the command `command`,
  /// which is named by the last part of its path.
  public static func reasonToRead(_ names: [ItemName], for command: String) -> String {
    let name = command.split(separator: "/").last.map(String.init) ?? command
    return "\(reasonToRead(names)) for \(DisplayText.escaped(name))"
  }

  /// The reason that the dialog shows when the item named `name` is to be stored unsealed again.
  public static func reasonToUnprotect(_ name: ItemName) -> String {
    "take the protection off the item \(name)"
  }

  /// The reason that the dialog shows when the value of the item named `name` is to be copied to the clipboard.
  public static func reasonToCopy(_ name: ItemName) -> String {
    "copy the item \(name) to the clipboard"
  }

  /// The reason that the dialog shows when the items named `names` are to be sealed to a new recovery key.
  public static func reasonToRekey(_ names: [ItemName]) -> String {
    names.count == 1
      ? "seal the protected item \(names[0]) to a new recovery key"
      : "seal \(names.count) protected items to a new recovery key"
  }

  /// The reason that the dialog shows when `recover` opens the items named `names` with the Mac's keys.
  public static func reasonToRecover(_ names: [ItemName]) -> String {
    names.count == 1 ? "recover the protected item \(names[0])" : "recover \(names.count) protected items"
  }

  /// The store's protected items, each with the sealed value that it holds, sorted by name. It asks for nothing.
  /// Throws `KeystowError.unreadable` for an item in a format that this version cannot read, of which it cannot tell
  /// whether it is protected, and `KeystowError.sealedValueUnreadable` for a protected item that holds no sealed
  /// value.
  public func protectedItems() throws -> [(name: ItemName, sealed: SealedValue)] {
    try heldByProtectedItems().map { item in
      guard let sealed = item.sealed else { throw KeystowError.sealedValueUnreadable(item.name) }
      return (item.name, sealed)
    }
  }

  /// The store's protected items, sorted by name, each with what it holds: the sealed value, or `nil` for data that is
  /// none. It asks for nothing. Throws `KeystowError.unreadable` as ``protectedItems()`` does.
  public func heldByProtectedItems() throws -> [(name: ItemName, sealed: SealedValue?)] {
    try store.items().compactMap { item -> (name: ItemName, sealed: SealedValue?)? in
      guard let listed = item.document else { throw KeystowError.unreadable(item.name) }
      guard listed.exposure == .protected else { return nil }
      do {
        // The document is read again with the data, in one read, so that it is about that very data.
        let (document, data) = try store.reveal(item.name)
        guard document.exposure == .protected else { return nil }
        return (item.name, try? Self.sealedValue(of: item.name, in: data))
      } catch KeystowError.valueRefused {
        // What no value can be, which only another program stores, is no sealed value either.
        return (item.name, nil)
      }
    }
  }

  /// The names of those `items` that are sealed to the store's keys while those are this Mac's own, so that this Mac
  /// may still open them: whether such keys still work, as after a finger was added, shows only after a touch. A store
  /// with no record of keys, or with one that this version cannot read, has none. It asks for nothing.
  public func sealedToThisMacsKeys(among items: [(name: ItemName, sealed: SealedValue)]) throws -> [ItemName] {
    do {
      guard case .ready(_, let publicKeys) = try standing() else { return [] }
      return items.filter { $0.sealed.isSealed(to: publicKeys) }.map(\.name)
    } catch KeystowError.keysRecordUnreadable {
      return []
    }
  }

  /// The protected items among `items` that this Mac's keys do not open, each with why. It asks for nothing, and
  /// nothing of the Mac's keys either when none of `items` is protected. An item that is gone by now is left out.
  public func unopenable(among items: [StoredItem]) throws -> [ItemName: Unopenable] {
    let protected = items.filter { $0.document?.exposure == .protected }
    guard !protected.isEmpty else { return [:] }
    // How the Mac stands to the store's keys is the same for every item, so it is found once.
    let standing: Standing?
    do {
      standing = try self.standing()
    } catch KeystowError.keysRecordUnreadable {
      standing = nil
    }
    var found: [ItemName: Unopenable] = [:]
    for item in protected {
      do {
        guard let (document, data) = try revealed(item.name), document.exposure == .protected else { continue }
        guard let sealed = try? Self.sealedValue(of: item.name, in: data) else {
          found[item.name] = .notSealed
          continue
        }
        switch standing {
        case nil: found[item.name] = .recordUnreadable
        case .noRecord?: found[item.name] = .noRecord
        case .keysNotThisMacs?: found[item.name] = .keysNotThisMacs
        case .ready(_, let publicKeys)?:
          if !sealed.isSealed(to: publicKeys) { found[item.name] = .sealedToOtherKeys }
        }
      } catch KeystowError.valueRefused {
        // What no value can be, which only another program stores, is no sealed value either.
        found[item.name] = .notSealed
      }
    }
    return found
  }

  /// The document and the data of the item named `name`, read together, or `nil` when there is no such item that
  /// this version can read.
  private func revealed(_ name: ItemName) throws -> (document: ItemDocument, value: SecretValue)? {
    do {
      return try store.reveal(name)
    } catch KeystowError.notFound, KeystowError.unreadable {
      return nil
    }
  }

  /// A new pair of keys for this Mac, as what restores them. It asks for nothing, but a Mac on which Touch ID cannot
  /// be asked for makes none.
  public func makeKeys() throws -> MacKeyRepresentations {
    if let why = keys.touchIDUnavailable() { throw KeystowError.touchIDUnavailable(why) }
    do {
      return try keys.make()
    } catch MacKeysFailure.unavailable(let why) {
      throw KeystowError.touchIDUnavailable(why)
    }
  }

  /// One approval of Touch ID alone, whose dialog shows `reason`, for an act that opens no protected value, such as the
  /// copy of a value that is not protected. It throws `KeystowError.touchIDUnavailable` before any dialog when Touch ID
  /// cannot be asked for, and `KeystowError.notApproved` when the dialog is not approved.
  public func approve(reason: String) throws {
    do {
      try keys.approve(reason: reason)
    } catch MacKeysFailure.unavailable(let why) {
      throw KeystowError.touchIDUnavailable(why)
    } catch MacKeysFailure.notApproved(let why) {
      throw KeystowError.notApproved(why)
    }
  }

  /// The values of `items`, opened under one approval whose dialog shows `reason`. Before the dialog it checks what
  /// it can check without one: that the store has keys, that they are this Mac's own, that each value is sealed to
  /// them, and that Touch ID can be asked for.
  public func open(_ items: [(name: ItemName, sealed: SealedValue)], reason: String) throws -> [SecretValue] {
    let record: ProtectionRecord
    switch try standing() {
    case .noRecord: throw KeystowError.noKeysForThisMac
    case .keysNotThisMacs: throw KeystowError.keysNotThisMacs
    case .ready(let found, let publicKeys):
      if let other = items.first(where: { !$0.sealed.isSealed(to: publicKeys) }) {
        throw KeystowError.sealedToOtherKeys(other.name)
      }
      record = found
    }
    if let why = keys.touchIDUnavailable() { throw KeystowError.touchIDUnavailable(why) }
    do {
      return try keys.open(items.map(\.sealed), with: record.keys, reason: reason)
    } catch let failure as MacKeysFailure {
      switch failure {
      case .unavailable(let why): throw KeystowError.touchIDUnavailable(why)
      case .notApproved(let why): throw KeystowError.notApproved(why)
      case .notThisMacs: throw KeystowError.keysNotThisMacs
      case .refusedAfterApproval: throw KeystowError.keysRefused
      case .valueNotOpened(let index, _): throw KeystowError.sealedValueUnreadable(items[index].name)
      }
    }
  }
}
