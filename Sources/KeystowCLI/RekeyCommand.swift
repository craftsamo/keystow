import ArgumentParser
import KeystowCore

/// `keystow rekey`, a reveal command: gives the store a recovery key, which it shows once at the terminal, and with
/// the first one the Mac's keys of the Touch ID tier (decision 0006). On a store that has a recovery key it replaces
/// it: every protected value is opened, after one Touch ID dialog, and sealed again to the new key. While the values
/// are sealed again the store holds a note of the replacement, which stays when the command is ended part way.
struct RekeyCommand: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "rekey",
    abstract: "Give the store a recovery key, shown once, and set Touch ID protection up.")

  @Flag(help: "Type in a recovery key that exists, where a new one would be made and shown.")
  var existing = false

  /// A store's protected items as they were read, each with the sealed value that it holds.
  private typealias Items = [(name: ItemName, sealed: SealedValue)]

  // What the command says of a key that it asked for and could not make the store's: the first two where nothing is
  // changed, for a key that it made and for one that was typed in, which may be the store's or open some of its items.
  // The others where something is changed or may be, for a store that had a recovery key and for one that had none.
  private static let notRecorded = "the recovery key was not recorded, so it opens nothing of this store"
  private static let nothingChanged = "nothing was changed"
  private static let keepBothKeys =
    "the store may still name the recovery key that it had, so keep both keys: "
    + "keystow rekey --existing finishes with the new one"
  private static let keepTheNewKey =
    "the store may name the new recovery key already, so keep it: keystow rekey --existing finishes with it"

  // What the command says of the backups once it has given the store another recovery key.
  private static let olderBackups =
    "the protected items of a backup made before still open with the recovery key that was replaced: "
    + "keep it for as long as that backup"

  func run() throws {
    let context = Context.running
    try context.refuseWhileNotRevealing()
    try RecoveryKeyEntry.requireTerminal(showing: !existing, context)
    let store = try context.makeStore()
    try store.checkItsPasswordIsNotLost()
    let protection = context.protection(of: store)
    // What needs neither a touch nor a key is found first, so that nobody is asked for either to no end.
    let items = try protection.protectedItems()
    switch try protection.standing() {
    case .keysNotThisMacs:
      throw KeystowError.keysNotThisMacs
    case .noRecord:
      // Protected items in a store with no record are sealed to keys that nothing names.
      guard items.isEmpty else { throw KeystowError.noKeysForThisMac }
      try setUp(store, protection, context)
    case .ready(let record, _):
      try replace(record, items, in: store, protection, context)
    }
  }

  /// Sets the tier up in a store that has no keys: a pair of keys for this Mac, and a recovery key. The first write
  /// creates the store.
  private func setUp(_ store: Store, _ protection: Protection, _ context: Context) throws {
    // What would stop the write comes first, so that nobody is shown a key for a store that cannot take it: a store
    // that lost its file is not made again (decision 0002), and a Mac on which Touch ID cannot be asked for makes no
    // keys.
    try store.checkItsFileIsNotLost()
    let keys = try protection.makeKeys()
    let recovery = try recoveryKey(context)
    var cameToTheRecord = false
    do {
      try requireUnchanged(record: nil, items: [], in: store, protection)
      cameToTheRecord = true
      try store.setProtectionRecord(ProtectionRecord(keys: keys, recovery: recovery.recipient))
    } catch {
      let unchanged = !cameToTheRecord || certainlyDoesNotName(recovery.recipient, store)
      try fail(error, unchanged: unchanged, otherwise: Self.keepTheNewKey, context)
    }
    context.streams.error("keystow: the store has a recovery key and keys of this Mac, and takes protected items\n")
  }

  /// Replaces the recovery key of a store whose keys are this Mac's own: opens every protected value under one
  /// dialog, seals each again to the Mac's keys and to the new recovery key, and then records the new key.
  private func replace(
    _ record: ProtectionRecord, _ items: Items, in store: Store, _ protection: Protection, _ context: Context
  ) throws {
    // The dialog comes before the key: whatever keeps the Mac's keys from working, a finger added since they were
    // made among it, shows before anyone has a new key to keep, and the old one to discard.
    let values =
      items.isEmpty ? [] : try protection.open(items, reason: Protection.reasonToRekey(items.map(\.name)))
    let recovery = try recoveryKey(context)
    var sealed: [ItemName] = []
    // The item whose write failed, where it cannot be told what it holds now.
    var unsure: ItemName?
    var putNoteBack: () throws -> Void = {}
    var cameToTheRecord = false
    do {
      // Its owner took their time over the key, so the store is read again: what was opened is what is replaced.
      try requireUnchanged(record: record, items: items, in: store, protection)
      let replaced = ProtectionRecord(keys: record.keys, recovery: recovery.recipient)
      let sealer = try protection.sealer(for: replaced)
      // A store with no protected item gets its new key in one write, which cannot be cut short.
      if !items.isEmpty {
        putNoteBack = try noteAsItIs(in: store)
        try store.beginRecoveryReplacement(RecoveryReplacement(recovery: recovery.recipient))
      }
      for (item, value) in zip(items, values) {
        let again = try sealer.seal(value).itemData
        do {
          try store.update(item.name, value: again)
        } catch {
          // The update reads back what it wrote, so it can fail once the item holds the new value.
          switch holds(again, item.name, before: item.sealed.itemData, in: store) {
          case true?: sealed.append(item.name)
          case nil: unsure = item.name
          case false?: break
          }
          throw error
        }
        sealed.append(item.name)
      }
      // The record names the new key once every value is sealed to it, and not before.
      cameToTheRecord = true
      try store.setProtectionRecord(replaced)
    } catch {
      let unchanged =
        sealed.isEmpty && unsure == nil
        && (!cameToTheRecord || certainlyDoesNotName(recovery.recipient, store))
      // With nothing changed the values differ no more than they did before the command. A note that cannot be put
      // back stays, and the cause of the failure is what the command says.
      if unchanged { try? putNoteBack() }
      try fail(error, unchanged: unchanged, sealed: sealed, unsure: unsure, otherwise: Self.keepBothKeys, context)
    }
    // The replacement is done. A note that stays names the key that the record names, which counts as none.
    try? store.endRecoveryReplacement()
    let count = items.count
    let resealed = count == 0 ? "" : ", and sealed \(count) protected \(count == 1 ? "item" : "items") to the new one"
    context.streams.error("keystow: replaced the recovery key\(resealed)\n")
    if recovery.recipient != record.recovery { context.streams.error("keystow: \(Self.olderBackups)\n") }
  }

  /// What puts the store's note of a replacement back as it is now: it removes a note that was written since, or
  /// writes the one of an earlier replacement again. A note that this version cannot read cannot be written again, so
  /// the one that took its place stays.
  private func noteAsItIs(in store: Store) throws -> () throws -> Void {
    do {
      guard let earlier = try store.recoveryReplacement() else { return { try store.endRecoveryReplacement() } }
      return { try store.beginRecoveryReplacement(earlier) }
    } catch KeystowError.keysRecordUnreadable {
      return {}
    }
  }

  /// The recovery key that the command is to make the store's: one that is typed in, or a new one, shown once and
  /// typed back.
  private func recoveryKey(_ context: Context) throws -> RecoveryKey {
    try existing ? RecoveryKeyEntry.typedIn(context) : RecoveryKeyEntry.made(context)
  }

  /// Throws `KeystowError.tierChanged` unless the store's record of its keys and its protected items are what the
  /// command read at first.
  private func requireUnchanged(record: ProtectionRecord?, items: Items, in store: Store, _ protection: Protection)
    throws
  {
    let now = try protection.protectedItems()
    guard try store.protectionRecord() == record, now.map(\.name) == items.map(\.name),
      now.map(\.sealed) == items.map(\.sealed)
    else { throw KeystowError.tierChanged }
  }

  /// Whether the item `name`, whose write failed, holds `new`: `false` where it certainly does not, holding `old`, as
  /// before the write, or being gone, and `nil` where it cannot be told.
  private func holds(_ new: SecretValue, _ name: ItemName, before old: SecretValue, in store: Store) -> Bool? {
    do {
      let now = try store.value(of: name)
      if now == new { return true }
      return now == old ? false : nil
    } catch KeystowError.notFound {
      return false
    } catch {
      return nil
    }
  }

  /// Whether the store's record of its keys certainly does not name `recovery`: it reads back as none, or as one that
  /// names another key. A record that cannot be read may name it.
  private func certainlyDoesNotName(_ recovery: RecoveryRecipient, _ store: Store) -> Bool {
    do {
      return try store.protectionRecord()?.recovery != recovery
    } catch {
      return false
    }
  }

  /// Ends the command after a failure that came once its owner had the new key: says the cause, each item that was
  /// sealed to the new key before it, the one that may be, and what became of the key. Where nothing certainly changed
  /// the command says so, and that a key that it made opens nothing, and exits with the code of the cause. Otherwise it
  /// says `advice`, by which its owner keeps the key, and exits with 1, as decision 0003 gives a failure after a partial
  /// change.
  private func fail(
    _ error: any Error, unchanged: Bool, sealed: [ItemName] = [], unsure: ItemName? = nil, otherwise advice: String,
    _ context: Context
  ) throws -> Never {
    reportPartialFailure(
      error, changes: sealed.map { "\($0) was sealed to the new recovery key" }, to: context.streams)
    if let unsure { context.streams.error("keystow: \(unsure) may be sealed to the new recovery key\n") }
    let outcome = existing ? Self.nothingChanged : Self.notRecorded
    context.streams.error("keystow: \(unchanged ? outcome : advice)\n")
    throw ExitCode(unchanged ? (error as? KeystowError)?.exitCode ?? 1 : 1)
  }
}
