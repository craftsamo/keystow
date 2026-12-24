import KeystowCore
import KeystowTestSupport
import Synchronization
import Testing

@testable import KeystowCLI

/// `keystow recover` on a Mac whose keys may still open what no typed key does: it opens that after a touch, before it
/// replaces those keys.
@Suite struct RecoverThisMacsKeysTests: RecoverySuite {
  /// Runs `recover` on a Mac whose keys are `keys`, but for the attempts to open, which fail as `failures` has it.
  private func recover(
    _ store: TestStore, keys: SoftwareMacKeys, failing failures: [MacKeysFailure], _ input: FakeInput
  ) -> Run {
    let streams = CapturedStreams()
    var context = testContext(streams: streams, store: store, input: input, keys: keys)
    let failing = FailingToOpen(keys: keys, failures: failures)
    context.macKeys = { failing }
    let code = CLI.run(["recover"], context: context)
    return Run(code: code, output: streams.output, error: streams.error)
  }

  @Test func opensWithThisMacsKeysWhatNoTypedKeyOpens() throws {
    try withTestStore { store in
      let keys = SoftwareMacKeys()
      let (old, new) = try cutShort(store, keys: keys)
      try note(new, in: store)
      let input = typing(old, thenReturn: true)
      let result = run(["recover"], store: store, input: input, keys: keys)
      #expect(result.code == 0 && result.output.isEmpty)
      #expect(result.error == closed("keys/PHRASE") + made(2) + keptTheTyped)
      #expect(input.messages == ["Recovery key: ", goOnPrompt])
      #expect(keys.reasons == ["recover the protected item keys/PHRASE"])
      #expect(try store.open().protectionRecord()?.recovery == old.recipient)
      #expect(try store.open().recoveryReplacement() == nil)
      for name in ["keys/PHRASE", "keys/SEED"] {
        #expect(try sealed(name, in: store).open(with: old).data == Array(phrase.utf8))
        #expect(run(["get", name], store: store, keys: keys).output == phrase)
      }
      #expect(run(["check"], store: store, keys: keys).code == 0)
    }
  }

  @Test func asksForNoTouchWhereTheTypedKeysOpenEveryItem() throws {
    try withTestStore { store in
      let keys = SoftwareMacKeys()
      let (old, new) = try cutShort(store, keys: keys)
      let result = run(["recover"], store: store, input: typing(old, new), keys: keys)
      #expect(result.code == 0 && keys.reasons.isEmpty)
      #expect(result.error == closed("keys/PHRASE") + made(2) + storeKeyTyped(1, of: 2))
    }
  }

  @Test func changesNothingWhenTheDialogIsNotApproved() throws {
    try withTestStore { store in
      let keys = SoftwareMacKeys()
      let (old, new) = try cutShort(store, keys: keys)
      try note(new, in: store)
      let names = ["keys/PHRASE", "keys/SEED"]
      let before = try held(names, in: store)
      keys.answer = .notApproved(.cancelled)
      let result = run(["recover"], store: store, input: typing(old, thenReturn: true), keys: keys)
      #expect(result.code == 3)
      #expect(result.error == closed("keys/PHRASE") + "keystow: not approved: the Touch ID dialog was cancelled\n")
      #expect(keys.reasons == ["recover the protected item keys/PHRASE"])
      #expect(try held(names, in: store) == before)
    }
  }

  @Test func replacesKeysThatOpenNothingOnceItsOwnerSaysSo() throws {
    try withTestStore { store in
      let keys = SoftwareMacKeys()
      let (old, new) = try cutShort(store, keys: keys)
      try note(new, in: store)
      let left = try sealed("keys/PHRASE", in: store)
      let before = try #require(try store.open().protectionRecord())
      keys.refusesAfterApproval = true
      let input = entering(old, nil, nil)
      let result = run(["recover"], store: store, input: input, keys: keys)
      #expect(result.code == 11)
      let asked = closed("keys/PHRASE") + opensNothing
      #expect(result.error == asked + made(1) + keptTheTyped + leftOne)
      #expect(input.messages == ["Recovery key: ", goOnPrompt, replacePrompt])
      #expect(keys.reasons == ["recover the protected item keys/PHRASE"])
      #expect(try sealed("keys/PHRASE", in: store) == left)
      let after = try #require(try store.open().protectionRecord())
      #expect(after.keys != before.keys && after.recovery == old.recipient)
      #expect(try store.open().recoveryReplacement()?.recovery == new.recipient)
      keys.refusesAfterApproval = false
      #expect(run(["get", "keys/SEED"], store: store, keys: keys).output == phrase)
    }
  }

  @Test func changesNothingWhenTheQuestionToReplaceTheKeysIsClosed() throws {
    try withTestStore { store in
      let keys = SoftwareMacKeys()
      let (old, new) = try cutShort(store, keys: keys)
      try note(new, in: store)
      let names = ["keys/PHRASE", "keys/SEED"]
      let before = try held(names, in: store)
      keys.refusesAfterApproval = true
      let result = run(["recover"], store: store, input: entering(old, nil), keys: keys)
      #expect(result.code == 3)
      #expect(result.error == closed("keys/PHRASE") + opensNothing + "keystow: cancelled\n")
      #expect(try held(names, in: store) == before)
    }
  }

  @Test func takesTheMissingKeyWhereThisMacsKeysOpenNothing() throws {
    try withTestStore { store in
      let keys = SoftwareMacKeys()
      let (old, new) = try cutShort(store, keys: keys)
      try note(new, in: store)
      keys.refusesAfterApproval = true
      let result = run(["recover"], store: store, input: entering(old, nil, new), keys: keys)
      #expect(result.code == 0)
      #expect(result.error == closed("keys/PHRASE") + opensNothing + made(2) + storeKeyTyped(2, of: 2))
      #expect(keys.reasons == ["recover the protected item keys/PHRASE"])
      #expect(try store.open().recoveryReplacement() == nil)
      keys.refusesAfterApproval = false
      #expect(run(["get", "keys/PHRASE"], store: store, keys: keys).output == phrase)
      #expect(run(["check"], store: store, keys: keys).code == 0)
    }
  }

  @Test func asksAgainWhetherToReplaceTheKeysAfterAKeyThatOpensNothing() throws {
    try withTestStore { store in
      let keys = SoftwareMacKeys()
      let (old, _) = try cutShort(store, keys: keys)
      keys.refusesAfterApproval = true
      let input = entering(old, nil, try RecoveryKey(), nil)
      let result = run(["recover"], store: store, input: input, keys: keys)
      #expect(result.code == 11)
      let asked = closed("keys/PHRASE") + opensNothing + closed("keys/PHRASE")
      #expect(result.error == asked + made(1) + storeKeyTyped(1, of: 2) + leftOne)
      #expect(input.messages == ["Recovery key: ", goOnPrompt, replacePrompt, replacePrompt])
      #expect(keys.reasons == ["recover the protected item keys/PHRASE"])
    }
  }

  @Test func asksToGoOnOnceOnlyWhatIsSealedToOtherKeysStaysClosed() throws {
    try withTestStore { store in
      let keys = SoftwareMacKeys()
      let (old, new) = try cutShort(store, keys: keys)
      // An item that is sealed to another Mac's keys, and to a recovery key that is not typed.
      let record = try #require(try store.open().protectionRecord())
      let elsewhere = SoftwareMacKeys(mac: 2)
      try store.open().setProtectionRecord(ProtectionRecord(keys: try elsewhere.make(), recovery: record.recovery))
      try protect("keys/OTHER", sealedTo: try RecoveryKey(), in: store, keys: elsewhere)
      try store.open().setProtectionRecord(record)

      keys.refusesAfterApproval = true
      let input = entering(old, nil, new, nil)
      let result = run(["recover"], store: store, input: input, keys: keys)
      #expect(result.code == 11)
      let asked = closed("keys/OTHER") + closed("keys/PHRASE") + opensNothing + closed("keys/OTHER")
      #expect(result.error == asked + made(2) + storeKeyTyped(1, of: 2) + leftOne)
      #expect(input.messages == ["Recovery key: ", goOnPrompt, replacePrompt, goOnPrompt])
    }
  }

  @Test func countsKeysThatAreRefusedAsAnotherMacsAsKeysThatOpenNothing() throws {
    try withTestStore { store in
      let keys = SoftwareMacKeys()
      let (old, _) = try cutShort(store, keys: keys)
      let input = entering(old, nil, nil)
      let result = recover(store, keys: keys, failing: [.notThisMacs], input)
      #expect(result.code == 11)
      #expect(result.error == closed("keys/PHRASE") + opensNothing + made(1) + leftOne)
      #expect(input.messages.last == replacePrompt)
    }
  }

  @Test func keepsAnItemThatItsOwnKeysFoundDamagedWhenTheyThenOpenNothing() throws {
    try withTestStore { store in
      let keys = SoftwareMacKeys()
      let (old, new) = try cutShort(store, keys: keys)
      try protect("keys/THIRD", sealedTo: new, in: store, keys: keys)
      let input = entering(old, nil, try RecoveryKey(), nil)
      let failures: [MacKeysFailure] = [.valueNotOpened(index: 0, .damaged), .refusedAfterApproval]
      let result = recover(store, keys: keys, failing: failures, input)
      #expect(result.code == 11)
      let asked = closed("keys/PHRASE") + closed("keys/THIRD") + damaged("keys/PHRASE") + opensNothing
      let left = "keystow: left 2 protected items as they were\n"
      #expect(result.error == asked + closed("keys/THIRD") + made(1) + storeKeyTyped(1, of: 2) + left)
    }
  }

  @Test func opensAfterAPartialRecoveryWhatThatRunSealedToThisMac() throws {
    try withTestStore { store in
      let other = SoftwareMacKeys()
      let (old, new) = try cutShort(store, keys: other)
      try protect("keys/THIRD", sealedTo: try RecoveryKey(), in: store, keys: other)
      try note(new, in: store)
      let keys = SoftwareMacKeys(mac: 2)
      let first = run(["recover"], store: store, input: typing(old, thenReturn: true), keys: keys)
      #expect(first.code == 11 && keys.reasons.isEmpty)

      let second = run(["recover"], store: store, input: typing(new, thenReturn: true), keys: keys)
      #expect(second.code == 11)
      #expect(second.error == closed("keys/SEED") + closed("keys/THIRD") + made(2) + tookTheTyped + leftOne)
      #expect(keys.reasons == ["recover the protected item keys/SEED"])
      #expect(try store.open().protectionRecord()?.recovery == new.recipient)
      #expect(run(["get", "keys/PHRASE"], store: store, keys: keys).output == phrase)
      #expect(run(["get", "keys/SEED"], store: store, keys: keys).output == phrase)
    }
  }
}

/// The keys of `keys`, whose attempts to open fail as `failures` has it, the first attempt first.
private final class FailingToOpen: MacKeys {
  private let keys: SoftwareMacKeys
  private let failures: Mutex<[MacKeysFailure]>

  init(keys: SoftwareMacKeys, failures: [MacKeysFailure]) {
    self.keys = keys
    self.failures = Mutex(failures)
  }

  func touchIDUnavailable() -> TouchIDUnavailable? { keys.touchIDUnavailable() }
  func make() throws -> MacKeyRepresentations { try keys.make() }
  func areOwn(_ representations: MacKeyRepresentations) -> Bool { keys.areOwn(representations) }
  func approve(reason: String) throws { try keys.approve(reason: reason) }

  func publicKeys(of representations: MacKeyRepresentations) throws -> MacPublicKeys {
    try keys.publicKeys(of: representations)
  }

  func open(_ values: [SealedValue], with representations: MacKeyRepresentations, reason: String) throws
    -> [SecretValue]
  {
    throw failures.withLock { $0.removeFirst() }
  }
}
