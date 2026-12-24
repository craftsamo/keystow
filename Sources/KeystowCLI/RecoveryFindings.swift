import KeystowCore

/// The recovery keys that were typed for `keystow recover`, and what they, and then this Mac's keys, make of the
/// store's protected items (decision 0006).
struct RecoveryFindings {
  // What the command says where this Mac's keys were tried and open nothing, before it asks whether to replace them.
  private static let keysOpenNothing =
    "this Mac's keys did not open what is left. Where a finger was added, they may again once it is removed, "
    + "but not once they are replaced. Control-C stops here, with nothing changed"

  /// The keys, in the order in which they were typed.
  private(set) var typed: [RecoveryKey]
  /// The items that are opened, each with its value and the position, among the typed ones, of the key that opened it,
  /// or `nil` where this Mac's keys did.
  private(set) var opened: [(name: ItemName, value: SecretValue, key: Int?)] = []
  /// The items that are not opened and may be by another key.
  private(set) var closed: [(name: ItemName, sealed: SealedValue)] = []
  /// The items that no key opens: what they hold is no sealed value, or was changed after it was sealed.
  private(set) var damaged: [ItemName] = []

  /// The damaged items that have been named.
  private var named: Set<ItemName> = []
  /// The items that even this Mac's own keys did not open, which stay damaged when the store is read again.
  private var damagedForThisMac: Set<ItemName> = []

  /// Asks for a recovery key, and for further keys for as long as an item is closed to every key that was typed, until
  /// an empty line says that there is none. It names each damaged item once, as soon as it shows as one, and the closed
  /// items before each question for another key.
  static func gathered(_ protection: Protection, _ context: Context) throws -> RecoveryFindings {
    var found = RecoveryFindings(typed: [try RecoveryKeyEntry.typedIn(context)])
    try found.read(protection, context)
    found.nameClosed(context)
    try found.askWhileClosed(protection, context, thisMacsKeysOpenNothing: false)
    return found
  }

  /// Opens with this Mac's own keys, under one dialog, the closed items that are sealed to them. An item that even its
  /// own keys do not open is damaged: it is named, and the rest is tried again, under another dialog. Keys that open
  /// nothing any more, as after a finger was added, may do so again while the store still has them, so their owner is
  /// asked for another recovery key, or to say that they are to be replaced all the same. Whatever else keeps the keys
  /// from opening, such as a dialog that is not approved, is thrown.
  mutating func openWithThisMacsKeys(_ protection: Protection, _ context: Context) throws {
    while true {
      let names = try protection.sealedToThisMacsKeys(among: closed)
      guard !names.isEmpty else { return }
      let items = closed.filter { names.contains($0.name) }
      do {
        let values = try protection.open(items, reason: Protection.reasonToRecover(names))
        for (item, value) in zip(items, values) { opened.append((item.name, value, nil)) }
        closed.removeAll { names.contains($0.name) }
        return
      } catch KeystowError.keysRefused, KeystowError.keysNotThisMacs {
        context.streams.error("keystow: \(Self.keysOpenNothing)\n")
        try askWhileClosed(protection, context, thisMacsKeysOpenNothing: true)
        return
      } catch KeystowError.sealedValueUnreadable(let name) {
        damagedForThisMac.insert(name)
        closed.removeAll { $0.name == name }
        damaged.append(name)
        nameDamaged(context)
      }
    }
  }

  /// Asks for further keys for as long as an item is closed, and reads the store once more after an empty line, since
  /// time has passed. With `thisMacsKeysOpenNothing`, the question says that an empty line replaces those keys, for as
  /// long as an item that is sealed to them is closed.
  private mutating func askWhileClosed(
    _ protection: Protection, _ context: Context, thisMacsKeysOpenNothing: Bool
  ) throws {
    while !closed.isEmpty {
      let replacing = try thisMacsKeysOpenNothing && !protection.sealedToThisMacsKeys(among: closed).isEmpty
      guard let another = try RecoveryKeyEntry.another(context, replacingThisMacsKeys: replacing) else {
        try read(protection, context)
        return
      }
      typed.append(another)
      try read(protection, context)
      nameClosed(context)
    }
  }

  /// Sorts the store's protected items as they are now, each tried with the typed keys in turn, and names the damaged
  /// ones.
  private mutating func read(_ protection: Protection, _ context: Context) throws {
    (opened, closed, damaged) = ([], [], [])
    items: for item in try protection.heldByProtectedItems() {
      guard let sealed = item.sealed, !damagedForThisMac.contains(item.name) else {
        damaged.append(item.name)
        continue
      }
      for (position, key) in typed.enumerated() {
        do {
          opened.append((item.name, try sealed.open(with: key), position))
          continue items
        } catch SealedValue.Failure.notOpened {
          continue
        } catch {
          // The key fits, and the content does not.
          damaged.append(item.name)
          continue items
        }
      }
      closed.append((item.name, sealed))
    }
    nameDamaged(context)
  }

  /// Names on standard error each damaged item that has not been named.
  private mutating func nameDamaged(_ context: Context) {
    for name in damaged where named.insert(name).inserted {
      context.streams.error("keystow: \(KeystowError.sealedValueDamaged(name).message)\n")
    }
  }

  /// Names on standard error each item that no typed key opens.
  private func nameClosed(_ context: Context) {
    for item in closed {
      context.streams.error("keystow: \(KeystowError.notOpenedByRecoveryKey(item.name).message)\n")
    }
  }
}
