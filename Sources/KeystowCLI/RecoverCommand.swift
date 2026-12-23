import ArgumentParser
import KeystowCore

/// `keystow recover`, a write command: on a Mac whose keys do not open the store's protected values, it opens them
/// with the recovery key, which is typed at the terminal, makes a pair of keys for this Mac and seals each value
/// again to them and to the same recovery key (decision 0006). It asks for no Touch ID. It takes a secret in and
/// prints none, so `KEYSTOW_NO_REVEAL` does not refuse it.
struct RecoverCommand: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "recover",
    abstract: "Make keys for this Mac with the recovery key, and seal the protected items to them.")

  // What the command says of a failure that came after its first write.
  private static let keysRecorded = "keys for this Mac were recorded"
  private static let runAgain = "keystow recover finishes the work when it is run again"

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
    _ = try protection.protectedItems()
    let keys = try protection.makeKeys()
    let recovery = try RecoveryKeyEntry.typedIn(context)
    // The store is read once the key is typed, so that what is opened is what the store holds then.
    let items = try protection.protectedItems()
    let values = try open(items, with: recovery, context)
    let record = ProtectionRecord(keys: keys, recovery: recovery.recipient)
    let sealer = try protection.sealer(for: record)

    var changes: [String] = []
    do {
      // The record comes first, so that what restores the new keys is kept whatever stops the command after it.
      try store.setProtectionRecord(record)
      changes.append(Self.keysRecorded)
      for (item, value) in zip(items, values) {
        try store.update(item.name, value: try sealer.seal(value).itemData)
        changes.append("\(item.name) was sealed to this Mac's keys")
      }
    } catch {
      guard !changes.isEmpty else { throw error }
      reportPartialFailure(error, changes: changes, to: context.streams)
      context.streams.error("keystow: \(Self.runAgain)\n")
      throw ExitCode(1)
    }
    let count = items.count
    let sealed = count == 0 ? "" : ", and sealed \(count) protected \(count == 1 ? "item" : "items") to them"
    context.streams.error("keystow: made keys for this Mac\(sealed)\n")
  }

  /// The values of `items`, each opened with `recovery`. An item that the key does not open is named on standard
  /// error, each of them, and the command then exits with 11 before it changes anything.
  private func open(
    _ items: [(name: ItemName, sealed: SealedValue)], with recovery: RecoveryKey, _ context: Context
  ) throws -> [SecretValue] {
    var values: [SecretValue] = []
    var closed: [ItemName] = []
    for item in items {
      if let value = try? item.sealed.open(with: recovery) {
        values.append(value)
      } else {
        closed.append(item.name)
      }
    }
    for name in closed { context.streams.error("keystow: \(KeystowError.notOpenedByRecoveryKey(name).message)\n") }
    if let first = closed.first { throw ExitCode(KeystowError.notOpenedByRecoveryKey(first).exitCode) }
    return values
  }
}
