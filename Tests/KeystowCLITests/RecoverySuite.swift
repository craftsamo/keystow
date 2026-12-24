import Foundation
import KeystowCore
import KeystowTestSupport
import Testing

@testable import KeystowCLI

/// What the suites of `keystow recover` share: a store in which a replacement of the recovery key was cut short, what
/// is typed at the terminal, and what the command says.
protocol RecoverySuite: TierSuite {}

extension RecoverySuite {
  /// A terminal whose owner types `keys` in turn, and then, with `thenReturn`, an empty line.
  func typing(_ keys: RecoveryKey..., thenReturn: Bool = false) -> FakeInput {
    var answers: [FakeInput.Answer] = keys.map { key in .answer(.line(Array(key.text.utf8))) }
    if thenReturn { answers.append(.answer(.line([]))) }
    return FakeInput(terminal: answers)
  }

  /// A terminal whose owner types each of `keys` in turn, with `nil` for an empty line.
  func entering(_ keys: RecoveryKey?...) -> FakeInput {
    FakeInput(terminal: keys.map { key in .answer(.line(Array((key?.text ?? "").utf8))) })
  }

  /// Stores a protected item that is sealed to `key`, whatever recovery key the store names.
  func protect(_ name: String, sealedTo key: RecoveryKey, in store: TestStore, keys: SoftwareMacKeys) throws {
    let record = try #require(try store.open().protectionRecord())
    try store.open().setProtectionRecord(ProtectionRecord(keys: record.keys, recovery: key.recipient))
    protect(name, in: store, keys: keys)
    try store.open().setProtectionRecord(record)
  }

  /// Makes `store` one in which a replacement of the recovery key was cut short, but for its note: keys/PHRASE is
  /// sealed to the new key, and keys/SEED to the old one, which the record names.
  func cutShort(_ store: TestStore, keys: SoftwareMacKeys) throws -> (old: RecoveryKey, new: RecoveryKey) {
    let old = try setUpTier(of: store, keys: keys)
    let new = try RecoveryKey()
    try protect("keys/PHRASE", sealedTo: new, in: store, keys: keys)
    protect("keys/SEED", in: store, keys: keys)
    return (old, new)
  }

  func note(_ key: RecoveryKey, in store: TestStore) throws {
    try store.open().beginRecoveryReplacement(RecoveryReplacement(recovery: key.recipient))
  }

  /// What the store holds that `recover` could change: the record, the note and what each item of `names` holds.
  func held(_ names: [String], in store: TestStore) throws -> [String] {
    let record = try #require(try store.open().protectionRecord())
    let note = try store.open().recoveryReplacement()
    let recorded = [String(decoding: record.encoded(), as: UTF8.self), note?.recovery.text ?? ""]
    return try recorded + names.map { name in try sealed(name, in: store).text }
  }

  /// Runs `recover` on a Mac whose keys are `keys`, with `key` typed at its terminal.
  func recover(_ store: TestStore, keys: SoftwareMacKeys, typing key: RecoveryKey) -> Run {
    run(["recover"], store: store, input: typing(key), keys: keys)
  }

  func closed(_ name: String) -> String {
    "keystow: \(name): the recovery key does not open the item\n"
  }

  func damaged(_ name: String) -> String {
    "keystow: \(name): what the item holds was changed after it was sealed, and no key opens it\n"
  }

  func made(_ count: Int) -> String {
    "keystow: made keys for this Mac, and sealed \(count) protected \(count == 1 ? "item" : "items") to them\n"
  }

  func storeKeyTyped(_ number: Int, of count: Int) -> String {
    "keystow: the store's recovery key is now number \(number) of the \(count) that were typed\n"
  }

  var leftOne: String {
    "keystow: left 1 protected item as it was\n"
  }

  var goOnPrompt: String {
    "Another recovery key, or Return to go on without one: "
  }
  var replacePrompt: String {
    "Another recovery key, or Return to replace them all the same: "
  }

  var opensNothing: String {
    "keystow: this Mac's keys did not open what is left. Where a finger was added, they may again once it is removed, "
      + "but not once they are replaced. Control-C stops here, with nothing changed\n"
  }

  var keptTheTyped: String {
    "keystow: the store keeps the recovery key that was typed, and not the new one of the replacement that was cut "
      + "short\n"
  }

  var tookTheTyped: String {
    "keystow: the store's recovery key is now the one that was typed, in place of the one that it had\n"
  }
}
