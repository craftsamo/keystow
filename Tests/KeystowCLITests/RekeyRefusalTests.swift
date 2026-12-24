import Foundation
import KeystowCore
import KeystowTestSupport
import Security
import Testing

@testable import KeystowCLI

/// What stops `keystow rekey` (decision 0006): whatever shows without a touch stops it before anyone is asked for
/// one or is shown a key, a dialog that is not approved stops it before a key is shown, and a store that changed
/// while its owner had the key on the screen is left as it is.
@Suite struct RekeyRefusalTests: TierSuite {
  @Test(arguments: [TouchIDUnavailable.notInReach, .noFinger, .lockedOut])
  func setsNothingUpOnAMacWhereTouchIDCannotBeAskedFor(_ why: TouchIDUnavailable) throws {
    try withTestStore { store in
      let keys = SoftwareMacKeys()
      keys.unavailable = why
      let input = FakeInput(terminal: [.keyShown])
      let result = rekey(store, keys: keys, input)
      #expect(result.code == 7 && result.error.hasPrefix("keystow: Touch ID cannot be asked for: "))
      // Nobody was shown a key for a store that cannot use it.
      #expect(input.shown.isEmpty && !FileManager.default.fileExists(atPath: store.path))
    }
  }

  @Test func showsNoKeyForAStoreThatLostItsFile() throws {
    try withTestStore { store in
      #expect(run(["set", "acme/TOKEN"], store: store, input: piped("not-a-real-token")).code == 0)
      store.removeFile()
      let input = FakeInput(terminal: [.keyShown])
      let result = rekey(store, keys: SoftwareMacKeys(), input)
      #expect(result.code == 7 && result.error.hasPrefix("keystow: the store is unavailable: "))
      #expect(input.shown.isEmpty && !FileManager.default.fileExists(atPath: store.path))
    }
  }

  @Test(arguments: [NotApproved.cancelled, .unanswered, .takenAway, .noMatch])
  func showsNoKeyAndChangesNothingWhenTheDialogIsNotApproved(_ why: NotApproved) throws {
    try withTestStore { store in
      let keys = SoftwareMacKeys()
      rekey(store, keys: keys)
      protect("keys/PHRASE", in: store, keys: keys)
      let record = try store.open().protectionRecord()
      let before = try sealed("keys/PHRASE", in: store)
      keys.answer = .notApproved(why)
      let input = FakeInput(terminal: [.keyShown])
      let result = rekey(store, keys: keys, input)
      #expect(result.code == 3 && result.error.hasPrefix("keystow: not approved: "))
      #expect(input.shown.isEmpty && input.prompts == 0)
      #expect(try store.open().protectionRecord() == record)
      #expect(try sealed("keys/PHRASE", in: store) == before)
    }
  }

  @Test func showsNoKeyWhenTheKeysRefuseAfterAnApproval() throws {
    try withTestStore { store in
      let keys = SoftwareMacKeys()
      rekey(store, keys: keys)
      protect("keys/PHRASE", in: store, keys: keys)
      keys.refusesAfterApproval = true
      let input = FakeInput(terminal: [.keyShown])
      let result = rekey(store, keys: keys, input)
      // The old recovery key is what recovers now, and nobody was given a new one in its place.
      #expect(result.code == 7 && result.error.contains("keystow recover"))
      #expect(input.shown.isEmpty)
    }
  }

  @Test func refusesBeforeItAsksForAnythingWhatRecoveryIsFor() throws {
    try withTestStore { store in
      let keys = SoftwareMacKeys()
      rekey(store, keys: keys)
      protect("keys/PHRASE", in: store, keys: keys)

      // Another Mac's keys.
      let other = SoftwareMacKeys(mac: 2)
      let elsewhere = FakeInput(terminal: [.keyShown])
      let refused = rekey(store, keys: other, elsewhere)
      #expect(refused.code == 7 && refused.error.contains("keystow recover"))
      #expect(elsewhere.prompts == 0 && other.reasons.isEmpty)

      // A value that is sealed to other keys than the ones that the store names now.
      let record = try #require(try store.open().protectionRecord())
      try store.open().setProtectionRecord(ProtectionRecord(keys: try keys.make(), recovery: record.recovery))
      let input = FakeInput(terminal: [.keyShown])
      let sealedElsewhere = rekey(store, keys: keys, input)
      #expect(sealedElsewhere.code == 7)
      #expect(sealedElsewhere.error.hasPrefix("keystow: keys/PHRASE: ") && sealedElsewhere.error.contains("recover"))
      #expect(input.prompts == 0 && keys.reasons.isEmpty)
    }
  }

  @Test func refusesAStoreWhoseProtectedItemsHaveNoKeysOnRecord() throws {
    try withTestStore { store in
      let keys = SoftwareMacKeys()
      let value = try SecretValue(Array(phrase.utf8))
      let sealed = try SealedValue.seal(
        value, to: try keys.publicKeys(of: try keys.make()), recovery: try RecoveryKey().recipient)
      try store.open().add(
        try ItemName("keys/PHRASE"), value: sealed.itemData, document: ItemDocument(exposure: .protected))
      let input = FakeInput(terminal: [.keyShown])
      let result = rekey(store, keys: keys, input)
      #expect(result.code == 7 && result.error.contains("keystow recover"))
      #expect(input.prompts == 0)
      #expect(try store.open().protectionRecord() == nil)
    }
  }

  @Test func refusesAStoreThatHoldsWhatItCannotReadAsProtected() throws {
    try withTestStore { store in
      let keys = SoftwareMacKeys()
      rekey(store, keys: keys)
      // A protected item whose data is no sealed value.
      try store.open().add(
        try ItemName("guarded"), value: try SecretValue(Array(phrase.utf8)),
        document: ItemDocument(exposure: .protected))
      let unsealed = rekey(store, keys: keys)
      #expect(unsealed.code == 7 && unsealed.error.hasPrefix("keystow: guarded: "))
      #expect(!unsealed.error.contains(phrase))
      #expect(run(["rm", "guarded"], store: store, keys: keys).code == 0)
      // An item of a later format, which may be protected for all that this version can tell.
      try store.addItemOfALaterFormat("later")
      let later = rekey(store, keys: keys)
      #expect(later.code == 7 && later.error.hasPrefix("keystow: later: "))
    }
  }

  @Test func changesNothingWhenTheStoreChangedWhileTheKeyWasShown() throws {
    try withTestStore { store in
      let keys = SoftwareMacKeys()
      rekey(store, keys: keys)
      protect("keys/PHRASE", in: store, keys: keys)
      let record = try store.open().protectionRecord()
      // While the key is on the screen, the item gets another value from elsewhere.
      let input = ChangingTheStore(typing: FakeInput(terminal: [.keyShown])) {
        let set = run(["set", "keys/PHRASE", "--replace"], store: store, input: piped("another phrase"), keys: keys)
        #expect(set.code == 0)
      }
      let result = run(["rekey"], store: store, input: input, environment: terminal, keys: keys)
      #expect(result.code == 1 && result.output.isEmpty)
      #expect(
        result.error == """
          keystow: the store's keys or its protected items changed meanwhile, so nothing is changed
          keystow: the recovery key was not recorded, so it opens nothing of this store

          """)
      #expect(try store.open().protectionRecord() == record)
      #expect(run(["get", "keys/PHRASE"], store: store, keys: keys).output == "another phrase")
    }
  }

  /// Runs `rekey`, or the command line `arguments`, at a terminal that `input` stands for, and `change` after the new
  /// key was typed and the store was compared with what the run had read, before anything is sealed.
  private func rekey(
    _ store: TestStore, keys: SoftwareMacKeys, _ input: FakeInput, arguments: [String] = ["rekey"],
    changingBeforeSealing change: @escaping @Sendable () -> Void
  ) -> Run {
    let streams = CapturedStreams()
    var context = testContext(streams: streams, store: store, input: input, environment: terminal, keys: keys)
    context.macKeys = { ChangingBeforeSealing(keys: keys, input: input, change: change) }
    let code = CLI.run(arguments, context: context)
    return Run(code: code, output: streams.output, error: streams.error)
  }

  /// Runs `rekey`, or the command line `arguments`, and removes the item `name` before anything is sealed, so that the
  /// keychain fails the run at that item. It returns the run and the data that the item had.
  private func rekeyLosing(
    _ name: String, in store: TestStore, keys: SoftwareMacKeys, _ input: FakeInput, arguments: [String] = ["rekey"]
  ) throws -> (run: Run, data: SecretValue) {
    let item = try ItemName(name)
    let data = try store.open().value(of: item)
    nonisolated(unsafe) let shared = store
    let result = rekey(store, keys: keys, input, arguments: arguments) {
      #expect(throws: Never.self) { try shared.open().remove(item) }
    }
    return (result, data)
  }

  /// Stores what the store holds for `account` of `service` again, with an access under which the keychain takes a
  /// write of it and refuses a read.
  private func refuseReads(of account: String, of service: String, in store: TestStore) throws {
    var keychain: SecKeychain?
    #expect(SecKeychainOpen(store.path, &keychain) == errSecSuccess)
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
      kSecAttrAccount as String: account, kSecMatchSearchList as String: [try #require(keychain)],
    ]
    var read = query
    read[kSecReturnAttributes as String] = true
    read[kSecReturnData as String] = true
    var result: CFTypeRef?
    #expect(SecItemCopyMatching(read as CFDictionary, &result) == errSecSuccess)
    let found = try #require(result as? [String: Any])
    #expect(SecItemDelete(query as CFDictionary) == errSecSuccess)

    var access: SecAccess?
    #expect(SecAccessCreate(account as CFString, nil, &access) == errSecSuccess)
    let made = try #require(access)
    for entry in SecAccessCopyMatchingACLList(made, kSecACLAuthorizationDecrypt) as? [SecACL] ?? [] {
      var trusted: CFArray?
      var description: CFString?
      var prompt = SecKeychainPromptSelector()
      #expect(SecACLCopyContents(entry, &trusted, &description, &prompt) == errSecSuccess)
      let nobody: CFArray = NSArray()
      #expect(SecACLSetContents(entry, nobody, description ?? account as CFString, prompt) == errSecSuccess)
    }
    var attributes: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
      kSecAttrAccount as String: account, kSecAttrLabel as String: account,
      kSecUseKeychain as String: try #require(keychain), kSecAttrAccess as String: made,
    ]
    attributes[kSecValueData as String] = found[kSecValueData as String]
    attributes[kSecAttrGeneric as String] = found[kSecAttrGeneric as String]
    #expect(SecItemAdd(attributes as CFDictionary, nil) == errSecSuccess)
  }

  /// What `rekey` says last of a replacement that may have changed something.
  private let keepBoth =
    "keystow: the store may still name the recovery key that it had, so keep both keys: keystow rekey --existing "
    + "finishes with the new one\n"

  private func unreadable(_ name: String) -> String {
    "keystow: the store is unavailable: the keychain refused reading \(name)\n"
  }

  private func putBack(_ name: String, holding data: SecretValue, in store: TestStore) throws {
    try store.open().add(try ItemName(name), value: data, document: ItemDocument(exposure: .protected))
  }

  @Test func leavesANoteOfAReplacementThatStoppedPartWayUntilItIsFinished() throws {
    try withTestStore { store in
      let keys = SoftwareMacKeys()
      rekey(store, keys: keys)
      protect("keys/PHRASE", in: store, keys: keys)
      protect("keys/SEED", in: store, keys: keys)
      let record = try store.open().protectionRecord()

      let input = FakeInput(terminal: [.keyShown])
      let (stopped, data) = try rekeyLosing("keys/SEED", in: store, keys: keys, input)
      #expect(stopped.code == 1)
      #expect(stopped.error.contains("keystow: before the failure, keys/PHRASE was sealed to the new recovery key\n"))
      #expect(stopped.error.hasSuffix(keepBoth))
      #expect(!stopped.error.contains("may be sealed"))
      #expect(!stopped.error.contains("backup made before"))
      let new = try RecoveryKey(text: try #require(input.keyShown))
      #expect(try store.open().protectionRecord() == record)
      #expect(try store.open().recoveryReplacement()?.recovery == new.recipient)
      try putBack("keys/SEED", holding: data, in: store)

      let check = run(["check"], store: store, keys: keys)
      #expect(check.code == 9)
      #expect(check.output.contains("problem: a replacement of the recovery key was cut short"))
      let json = run(["check", "--json"], store: store, keys: keys)
      #expect(json.code == 9 && json.output.contains(#""rekey-unfinished""#))

      let typed = FakeInput(terminal: [.answer(.line(Array(new.text.utf8)))])
      #expect(run(["rekey", "--existing"], store: store, input: typed, keys: keys).code == 0)
      #expect(try store.open().recoveryReplacement() == nil)
      #expect(run(["check"], store: store, keys: keys).code == 0)
      #expect(try sealed("keys/PHRASE", in: store).open(with: new).data == Array(phrase.utf8))
      #expect(throws: Never.self) { try sealed("keys/SEED", in: store).open(with: new) }
    }
  }

  @Test func putsTheNoteBackAsItWasWhenNothingWasSealed() throws {
    try withTestStore { store in
      let keys = SoftwareMacKeys()
      rekey(store, keys: keys)
      protect("keys/SEED", in: store, keys: keys)

      let input = FakeInput(terminal: [.keyShown])
      let (none, data) = try rekeyLosing("keys/SEED", in: store, keys: keys, input)
      #expect(none.code == 4 && none.error.contains("was not recorded"))
      #expect(try store.open().recoveryReplacement() == nil)

      try putBack("keys/SEED", holding: data, in: store)
      let earlier = RecoveryReplacement(recovery: try RecoveryKey().recipient)
      try store.open().beginRecoveryReplacement(earlier)
      let (again, _) = try rekeyLosing("keys/SEED", in: store, keys: keys, FakeInput(terminal: [.keyShown]))
      #expect(again.code == 4 && again.error.contains("was not recorded"))
      #expect(try store.open().recoveryReplacement() == earlier)
    }
  }

  // A key that was typed in may open items already, as the new one does after a replacement that was cut short.
  @Test func saysOfAKeyThatWasTypedInNoMoreThanThatNothingWasChanged() throws {
    try withTestStore { store in
      let keys = SoftwareMacKeys()
      rekey(store, keys: keys)
      protect("keys/SEED", in: store, keys: keys)
      let new = try RecoveryKey()
      let earlier = RecoveryReplacement(recovery: new.recipient)
      try store.open().beginRecoveryReplacement(earlier)

      let typed = FakeInput(terminal: [.answer(.line(Array(new.text.utf8)))])
      let (stopped, _) = try rekeyLosing(
        "keys/SEED", in: store, keys: keys, typed, arguments: ["rekey", "--existing"])
      #expect(stopped.code == 4)
      #expect(stopped.error.hasSuffix("\nkeystow: nothing was changed\n"))
      #expect(try store.open().recoveryReplacement() == earlier)
    }
  }

  @Test func keepsTheNewKeyWhereAnItemCannotBeReadAfterItsWriteFailed() throws {
    try withTestStore { store in
      let keys = SoftwareMacKeys()
      rekey(store, keys: keys)
      protect("keys/PHRASE", in: store, keys: keys)
      protect("keys/SEED", in: store, keys: keys)
      nonisolated(unsafe) let shared = store

      let input = FakeInput(terminal: [.keyShown])
      let result = rekey(store, keys: keys, input) {
        #expect(throws: Never.self) { try refuseReads(of: "keys/SEED", of: Store.service, in: shared) }
      }
      #expect(result.code == 1)
      #expect(
        result.error
          == unreadable("keys/SEED")
          + "keystow: before the failure, keys/PHRASE was sealed to the new recovery key\n"
          + "keystow: keys/SEED may be sealed to the new recovery key\n" + keepBoth)
      let new = try RecoveryKey(text: try #require(input.keyShown))
      #expect(try store.open().recoveryReplacement()?.recovery == new.recipient)
    }
  }

  @Test func leavesTheNoteWhereTheOnlyItemMayBeSealedToTheNewKey() throws {
    try withTestStore { store in
      let keys = SoftwareMacKeys()
      rekey(store, keys: keys)
      protect("keys/SEED", in: store, keys: keys)
      try store.open().beginRecoveryReplacement(RecoveryReplacement(recovery: try RecoveryKey().recipient))
      nonisolated(unsafe) let shared = store

      let input = FakeInput(terminal: [.keyShown])
      let result = rekey(store, keys: keys, input) {
        #expect(throws: Never.self) { try refuseReads(of: "keys/SEED", of: Store.service, in: shared) }
      }
      #expect(result.code == 1)
      let may = "keystow: keys/SEED may be sealed to the new recovery key\n"
      #expect(result.error == unreadable("keys/SEED") + may + keepBoth)
      let new = try RecoveryKey(text: try #require(input.keyShown))
      #expect(try store.open().recoveryReplacement()?.recovery == new.recipient)
    }
  }

  @Test func keepsTheNewKeyWhereTheRecordCannotBeRead() throws {
    try withTestStore { store in
      let keys = SoftwareMacKeys()
      rekey(store, keys: keys)
      nonisolated(unsafe) let shared = store

      // A store with no protected item has one write to fail at, that of its record.
      let result = rekey(store, keys: keys, FakeInput(terminal: [.keyShown])) {
        #expect(throws: Never.self) {
          try refuseReads(of: Store.protectionAccount, of: Store.protectionService, in: shared)
        }
      }
      #expect(result.code == 1)
      #expect(
        result.error.hasPrefix("keystow: the store is unavailable: ") && result.error.hasSuffix(keepBoth))
      #expect(!result.error.contains("was not recorded"))
    }
  }

  @Test func saysThatTheKeyWasNotRecordedWhereTheRunNeverCameToWriteTheRecord() throws {
    try withTestStore { store in
      #expect(run(["set", "acme/TOKEN"], store: store, input: piped("not-a-real-token")).code == 0)
      // While the key is on the screen, the store gets a record that cannot be read.
      let input = ChangingTheStore(typing: FakeInput(terminal: [.keyShown])) {
        #expect(throws: Never.self) { try store.writeKeysRecord(Array(#"{"v":2}"#.utf8)) }
      }
      let result = run(["rekey"], store: store, input: input, environment: terminal, keys: SoftwareMacKeys())
      #expect(result.code == 7)
      #expect(
        result.error == """
          keystow: the store's record of its keys is in a format this version of keystow cannot read
          keystow: the recovery key was not recorded, so it opens nothing of this store

          """)
    }
  }

  @Test func setsNothingUpWhenAnotherRunDidMeanwhile() throws {
    try withTestStore { store throws in
      let keys = SoftwareMacKeys()
      // While the key is on the screen, another run of the command sets the tier up.
      var others: ProtectionRecord?
      let input = ChangingTheStore(typing: FakeInput(terminal: [.keyShown])) {
        #expect(rekey(store, keys: keys).code == 0)
        others = try? store.open().protectionRecord()
      }
      let result = run(["rekey"], store: store, input: input, environment: terminal, keys: keys)
      #expect(result.code == 1)
      #expect(result.error.contains("changed meanwhile") && result.error.contains("was not recorded"))
      // The store's keys and its recovery key are the other run's.
      #expect(others != nil)
      #expect(try store.open().protectionRecord() == others)
    }
  }
}

/// The keys of `keys`, on a Mac where something else changes the store once the prompt for a new key was answered at
/// `input`: `change` runs when public halves are next asked for, which is before anything is sealed to them.
private struct ChangingBeforeSealing: MacKeys {
  let keys: SoftwareMacKeys
  let input: FakeInput
  let change: @Sendable () -> Void

  func touchIDUnavailable() -> TouchIDUnavailable? { keys.touchIDUnavailable() }
  func make() throws -> MacKeyRepresentations { try keys.make() }
  func areOwn(_ representations: MacKeyRepresentations) -> Bool { keys.areOwn(representations) }
  func approve(reason: String) throws { try keys.approve(reason: reason) }

  func publicKeys(of representations: MacKeyRepresentations) throws -> MacPublicKeys {
    if input.prompts > 0 { change() }
    return try keys.publicKeys(of: representations)
  }

  func open(_ values: [SealedValue], with representations: MacKeyRepresentations, reason: String) throws
    -> [SecretValue]
  {
    try keys.open(values, with: representations, reason: reason)
  }
}

/// A terminal whose screens are answered by `typing`, while something else changes the store: `change` runs each
/// time a screen is up, before the answer is typed.
private final class ChangingTheStore: InputSource, @unchecked Sendable {
  private let typing: FakeInput
  private let change: () -> Void

  init(typing: FakeInput, _ change: @escaping () -> Void) {
    self.typing = typing
    self.change = change
  }

  var isTerminal: Bool { typing.isTerminal }
  func readAll() throws -> [UInt8] { try typing.readAll() }
  func prompt(_ message: String) throws -> PromptAnswer { try typing.prompt(message) }

  func show(_ text: String, prompt message: String) throws -> PromptAnswer {
    change()
    return try typing.show(text, prompt: message)
  }
}
