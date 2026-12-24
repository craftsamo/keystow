import ArgumentParser
import KeystowCore

/// `keystow rekey`, a reveal command: gives the store a recovery key, which it shows once at the terminal, and with
/// the first one the Mac's keys of the Touch ID tier (decision 0006). On a store that has a recovery key it replaces
/// it: every protected value is opened, after one Touch ID dialog, and sealed again to the new key.
struct RekeyCommand: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "rekey",
    abstract: "Give the store a recovery key, shown once, and set Touch ID protection up.")

  @Flag(help: "Type in a recovery key that exists, where a new one would be made and shown.")
  var existing = false

  /// A store's protected items as they were read, each with the sealed value that it holds.
  private typealias Items = [(name: ItemName, sealed: SealedValue)]

  // What the command says of a key that it asked for and could not make the store's.
  private static let notRecorded = "the recovery key was not recorded, so it opens nothing of this store"
  private static let howToFinish =
    "the store still names the recovery key that it had: keystow rekey --existing finishes with the new one"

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
    case .ready(let record, let publicKeys):
      try replace(record, sealingTo: publicKeys, items, in: store, protection, context)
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
    do {
      try requireUnchanged(record: nil, items: [], in: store, protection)
      try store.setProtectionRecord(ProtectionRecord(keys: keys, recovery: recovery.recipient))
    } catch {
      try fail(error, sealed: [], context)
    }
    context.streams.error("keystow: the store has a recovery key and keys of this Mac, and takes protected items\n")
  }

  /// Replaces the recovery key of a store whose keys are this Mac's own: opens every protected value under one
  /// dialog, seals each again to the Mac's keys and to the new recovery key, and then records the new key.
  private func replace(
    _ record: ProtectionRecord, sealingTo publicKeys: MacPublicKeys, _ items: Items, in store: Store,
    _ protection: Protection, _ context: Context
  ) throws {
    // The dialog comes before the key: whatever keeps the Mac's keys from working, a finger added since they were
    // made among it, shows before anyone has a new key to keep, and the old one to discard.
    let values =
      items.isEmpty ? [] : try protection.open(items, reason: Protection.reasonToRekey(items.map(\.name)))
    let recovery = try recoveryKey(context)
    var sealed: [ItemName] = []
    do {
      // Its owner took their time over the key, so the store is read again: what was opened is what is replaced.
      try requireUnchanged(record: record, items: items, in: store, protection)
      for (item, value) in zip(items, values) {
        let again = try SealedValue.seal(value, to: publicKeys, recovery: recovery.recipient)
        try store.update(item.name, value: again.itemData)
        sealed.append(item.name)
      }
      // The record names the new key once every value is sealed to it, and not before.
      try store.setProtectionRecord(ProtectionRecord(keys: record.keys, recovery: recovery.recipient))
    } catch {
      try fail(error, sealed: sealed, context)
    }
    let count = items.count
    let resealed = count == 0 ? "" : ", and sealed \(count) protected \(count == 1 ? "item" : "items") to the new one"
    context.streams.error("keystow: replaced the recovery key\(resealed)\n")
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

  /// Ends the command after a failure that came once its owner had the new key: says the cause, each item that was
  /// sealed to the new key before it, and what the store's recovery key is now. With nothing sealed the command
  /// exits with the code of the cause, and otherwise with 1, as decision 0003 gives a failure after a partial change.
  private func fail(_ error: any Error, sealed: [ItemName], _ context: Context) throws -> Never {
    reportPartialFailure(
      error, changes: sealed.map { "\($0) was sealed to the new recovery key" }, to: context.streams)
    context.streams.error("keystow: \(sealed.isEmpty ? Self.notRecorded : Self.howToFinish)\n")
    throw ExitCode(sealed.isEmpty ? (error as? KeystowError)?.exitCode ?? 1 : 1)
  }
}
