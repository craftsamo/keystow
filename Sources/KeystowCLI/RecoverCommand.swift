import ArgumentParser
import KeystowCore

/// `keystow recover`, a write command: on a Mac whose keys do not open the store's protected values, it opens them
/// with the recovery key, which is typed at the terminal, makes a pair of keys for this Mac and seals each value
/// again to them and to one recovery key (decision 0006). Where a key does not open every item it asks for another, as
/// after a replacement of the recovery key that was cut short. What no typed key opens it opens with this Mac's keys,
/// where the item is sealed to them, which alone asks for Touch ID, and an item that it cannot open stays as it is. It
/// takes secrets in and prints none, so `KEYSTOW_NO_REVEAL` does not refuse it.
struct RecoverCommand: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "recover",
    abstract: "Make keys for this Mac with the recovery key, and seal the protected items to them.")

  // What the command says of a failure that came after its first write.
  private static let keysRecorded = "keys for this Mac were recorded"
  private static let runAgain = "keystow recover finishes the work when it is run again"

  // What the command says of the store's recovery key where one key was typed: that it is not the one that a
  // replacement was to record, and that it is not the one that the store had.
  private static let keptTheTypedKey =
    "the store keeps the recovery key that was typed, and not the new one of the replacement that was cut short"
  private static let tookTheTypedKey =
    "the store's recovery key is now the one that was typed, in place of the one that it had"

  func run() throws {
    let context = Context.running
    try RecoveryKeyEntry.requireTerminal(showing: false, context)
    let store = try context.makeStore()
    let protection = context.protection(of: store)
    // What would stop the command whatever key is typed comes first, so that nobody types one to no end: a store
    // that lost its file or its password, an item that cannot be read as protected or not, and a Mac on which Touch ID
    // cannot be asked for, which makes no keys.
    try store.checkItsFileIsNotLost()
    try store.checkItsPasswordIsNotLost()
    _ = try protection.heldByProtectedItems()
    let keys = try protection.makeKeys()
    var found = try RecoveryFindings.gathered(protection, context)
    // Items that are closed and none that is open: no key of this store was typed, and no touch is asked for.
    if found.opened.isEmpty, let first = found.closed.first {
      throw ExitCode(KeystowError.notOpenedByRecoveryKey(first.name).exitCode)
    }
    try found.openWithThisMacsKeys(protection, context)

    // The note and the record are read before anything is written, since both change.
    let noted = try unlessUnreadable { try store.recoveryReplacement()?.recovery }
    let recorded = try unlessUnreadable { try store.protectionRecord()?.recovery }
    let storeKey = positionOfTheStoreKey(found, noted: noted, recorded: recorded)
    let record = ProtectionRecord(keys: keys, recovery: found.typed[storeKey].recipient)
    let sealer = try protection.sealer(for: record)
    // Why each item that stays as it is was not recovered.
    var left: [KeystowError] = found.closed.map { KeystowError.notOpenedByRecoveryKey($0.name) }
    left += found.damaged.map { KeystowError.sealedValueDamaged($0) }

    var changes: [String] = []
    do {
      // The record comes first, so that what restores the new keys is kept whatever stops the command after it.
      try store.setProtectionRecord(record)
      changes.append(Self.keysRecorded)
      for item in found.opened {
        try store.update(item.name, value: try sealer.seal(item.value).itemData)
        changes.append("\(item.name) was sealed to this Mac's keys")
      }
      // With an item left, a note of a replacement that was cut short stays true.
      if left.isEmpty { try store.endRecoveryReplacement() }
    } catch {
      guard !changes.isEmpty else { throw error }
      reportPartialFailure(error, changes: changes, to: context.streams)
      context.streams.error("keystow: \(Self.runAgain)\n")
      throw ExitCode(1)
    }
    let count = found.opened.count
    let sealed = count == 0 ? "" : ", and sealed \(count) protected \(count == 1 ? "item" : "items") to them"
    context.streams.error("keystow: made keys for this Mac\(sealed)\n")
    let typed = found.typed.count
    if typed > 1 {
      context.streams.error(
        "keystow: the store's recovery key is now number \(storeKey + 1) of the \(typed) that were typed\n")
    } else if let noted, noted != record.recovery, noted != recorded {
      context.streams.error("keystow: \(Self.keptTheTypedKey)\n")
    } else if let recorded, recorded != record.recovery {
      context.streams.error("keystow: \(Self.tookTheTypedKey)\n")
    }
    if let first = left.first {
      let items = left.count == 1 ? "item as it was" : "items as they were"
      context.streams.error("keystow: left \(left.count) protected \(items)\n")
      throw ExitCode(first.exitCode)
    }
  }

  /// The position, among the typed keys, of the one that becomes the store's. Of the keys that opened something it is
  /// the only one, or else the one that the note of a replacement names, which is `noted`, the one that the store's
  /// record names, which is `recorded`, or the one that was typed last. Where no typed key opened anything it is the
  /// first.
  private func positionOfTheStoreKey(
    _ found: RecoveryFindings, noted: RecoveryRecipient?, recorded: RecoveryRecipient?
  ) -> Int {
    let opening = Set(found.opened.compactMap(\.key)).sorted()
    guard opening.count > 1, let last = opening.last else { return opening.first ?? 0 }
    for named in [noted, recorded].compactMap({ $0 }) {
      if let position = opening.first(where: { found.typed[$0].recipient == named }) { return position }
    }
    return last
  }

  /// What `read` gives of the store's record or note, with one that this version cannot read counted as none.
  private func unlessUnreadable(_ read: () throws -> RecoveryRecipient?) throws -> RecoveryRecipient? {
    do {
      return try read()
    } catch KeystowError.keysRecordUnreadable {
      return nil
    }
  }
}
