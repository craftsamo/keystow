import Foundation
import KeystowCore
import KeystowTestSupport
import Testing

@testable import KeystowCLI

/// What the suites of the commands that give a store its keys share. Every store lives in a throwaway directory, the
/// Mac's keys are keys of software, the terminal is a test's, and each recovery key is made for the test and guards
/// nothing. No dialog is raised.
protocol TierSuite {}

extension TierSuite {
  /// A made-up value for a protected item.
  var phrase: String { "not a real phrase of words" }
  /// An environment whose terminal has an alternate screen.
  var terminal: [String: String] { ["TERM": "xterm-256color"] }

  func piped(_ text: String) -> FakeInput { FakeInput(standardInput: Array(text.utf8)) }

  /// Runs `rekey` at a terminal whose owner types back whatever key the screen shows.
  @discardableResult
  func rekey(_ store: TestStore, keys: SoftwareMacKeys, _ input: FakeInput = FakeInput(terminal: [.keyShown])) -> Run {
    run(["rekey"], store: store, input: input, environment: terminal, keys: keys)
  }

  /// Stores `phrase` as a protected item named `name`.
  func protect(_ name: String, in store: TestStore, keys: SoftwareMacKeys) {
    let set = run(["set", name, "--exposure", "protected"], store: store, input: piped(phrase), keys: keys)
    #expect(set.code == 0)
  }

  /// The sealed value that the item named `name` holds.
  func sealed(_ name: String, in store: TestStore) throws -> SealedValue {
    let data = try store.open().value(of: try ItemName(name))
    return try SealedValue(text: String(decoding: data.data, as: UTF8.self))
  }
}

/// What `keystow rekey` does (decision 0006): it sets the tier up, and replaces a recovery key.
@Suite struct RekeyTests: TierSuite {
  private let olderBackups =
    "keystow: the protected items of a backup made before still open with the recovery key that was replaced: "
    + "keep it for as long as that backup\n"

  @Test func setsTheTierUpAndCreatesTheStore() throws {
    try withTestStore { store in
      let keys = SoftwareMacKeys()
      let input = FakeInput(terminal: [.keyShown])
      let result = rekey(store, keys: keys, input)
      #expect(result.code == 0 && result.output.isEmpty)
      #expect(result.error == "keystow: the store has a recovery key and keys of this Mac, and takes protected items\n")
      // The key was on one screen, and nowhere else.
      let shown = try #require(input.keyShown)
      #expect(input.shown.count == 1 && input.prompts == 1)
      #expect(!result.error.contains(shown))
      // The store keeps its public half, and keys that are this Mac's own.
      let record = try #require(try store.open().protectionRecord())
      #expect(record.recovery == (try RecoveryKey(text: shown)).recipient)
      #expect(keys.areOwn(record.keys))
      #expect(keys.reasons.isEmpty)
      // A protected item is taken now, and the key that was shown opens it without the Mac.
      protect("keys/PHRASE", in: store, keys: keys)
      let opened = try sealed("keys/PHRASE", in: store).open(with: try RecoveryKey(text: shown))
      #expect(opened.data == Array(phrase.utf8))
    }
  }

  @Test func recordsTheKeyThatWasTypedBackOnALaterTry() throws {
    try withTestStore { store in
      let input = FakeInput(terminal: [.keyShownMistyped, .keyShown])
      #expect(rekey(store, keys: SoftwareMacKeys(), input).code == 0)
      #expect(input.shown.count == 2)
      let key = try RecoveryKey(text: try #require(input.keyShown))
      #expect(try store.open().protectionRecord()?.recovery == key.recipient)
    }
  }

  @Test func givesUpAfterThreeTriesWithNothingChanged() throws {
    try withTestStore { store in
      let input = FakeInput(terminal: [.keyShownMistyped, .keyShownMistyped, .keyShownMistyped])
      let result = rekey(store, keys: SoftwareMacKeys(), input)
      #expect(result.code == 6 && result.output.isEmpty)
      #expect(result.error == "keystow: the recovery key was not typed back as it was shown, so nothing is changed\n")
      #expect(!FileManager.default.fileExists(atPath: store.path))
    }
  }

  @Test func changesNothingWhenThePromptIsClosed() throws {
    try withTestStore { store in
      let result = rekey(store, keys: SoftwareMacKeys(), FakeInput(terminal: []))
      #expect(result.code == 3)
      #expect(!FileManager.default.fileExists(atPath: store.path))
    }
  }

  @Test func needsATerminalAndReadsNoKeyFromStandardInput() throws {
    try withTestStore { store in
      for arguments in [["rekey"], ["rekey", "--existing"]] {
        let input = piped("AGE-SECRET-KEY-PQ-1NOTAREALKEY\n")
        let openings = StoreOpenings()
        let result = run(arguments, store: store, input: input, environment: terminal, openings: openings)
        #expect(result.code == 1 && result.output.isEmpty)
        #expect(result.error.contains("at a terminal"))
        #expect(input.reads == 0 && input.prompts == 0 && openings.value == 0)
      }
    }
  }

  @Test func showsNoKeyOnATerminalWithNoAlternateScreen() throws {
    try withTestStore { store in
      let input = FakeInput(terminal: [.keyShown])
      let result = run(["rekey"], store: store, input: input, environment: ["TERM": "dumb"])
      #expect(result.code == 1 && result.error.contains("alternate screen"))
      #expect(input.shown.isEmpty && !FileManager.default.fileExists(atPath: store.path))
    }
  }

  @Test func isRefusedWhileValuesAreNotRevealed() throws {
    try withTestStore { store in
      for arguments in [["rekey"], ["rekey", "--existing"]] {
        let input = FakeInput(terminal: [.keyShown])
        let openings = StoreOpenings()
        var environment = terminal
        environment["KEYSTOW_NO_REVEAL"] = "1"
        let result = run(arguments, store: store, input: input, environment: environment, openings: openings)
        #expect(result.code == 8)
        #expect(input.prompts == 0 && openings.value == 0)
      }
      #expect(run(["rekey", "--help"], environment: ["KEYSTOW_NO_REVEAL": "1"]).code == 0)
      #expect(run(["rekey", "extra"], environment: ["KEYSTOW_NO_REVEAL": "1"]).code == 2)
    }
  }

  @Test func replacesTheRecoveryKeyAfterOneDialog() throws {
    try withTestStore { store in
      let keys = SoftwareMacKeys()
      let first = FakeInput(terminal: [.keyShown])
      rekey(store, keys: keys, first)
      let old = try RecoveryKey(text: try #require(first.keyShown))
      protect("keys/PHRASE", in: store, keys: keys)
      protect("keys/SEED", in: store, keys: keys)
      #expect(run(["set", "acme/TOKEN"], store: store, input: piped("not-a-real-token"), keys: keys).code == 0)
      let before = try store.open().protectionRecord()
      let sealedBefore = try sealed("keys/PHRASE", in: store)

      let second = FakeInput(terminal: [.keyShown])
      let result = rekey(store, keys: keys, second)
      #expect(result.code == 0 && result.output.isEmpty)
      #expect(
        result.error
          == "keystow: replaced the recovery key, and sealed 2 protected items to the new one\n" + olderBackups)
      #expect(keys.reasons == ["seal 2 protected items to a new recovery key"])
      let new = try RecoveryKey(text: try #require(second.keyShown))
      #expect(new.text != old.text)

      // The record names the new key, and the Mac's keys are the ones that it had.
      let after = try #require(try store.open().protectionRecord())
      #expect(after.recovery == new.recipient && after.keys == before?.keys)
      // Each protected value is sealed anew: the new key opens it, and the old one no longer does.
      for name in ["keys/PHRASE", "keys/SEED"] {
        let now = try sealed(name, in: store)
        #expect(try now.open(with: new).data == Array(phrase.utf8))
        #expect(throws: SealedValue.Failure.notOpened) { try now.open(with: old) }
      }
      #expect(try sealed("keys/PHRASE", in: store) != sealedBefore)
      // The Mac's keys open them as before, and the other items are as they were.
      #expect(run(["get", "keys/SEED"], store: store, keys: keys).output == phrase)
      #expect(run(["get", "acme/TOKEN"], store: store, keys: keys).output == "not-a-real-token")
    }
  }

  @Test func namesTheOneItemInTheDialog() throws {
    try withTestStore { store in
      let keys = SoftwareMacKeys()
      rekey(store, keys: keys)
      protect("keys/PHRASE", in: store, keys: keys)
      let result = rekey(store, keys: keys)
      #expect(
        result.error
          == "keystow: replaced the recovery key, and sealed 1 protected item to the new one\n" + olderBackups)
      #expect(keys.reasons == ["seal the protected item keys/PHRASE to a new recovery key"])
    }
  }

  @Test func replacesTheKeyOfAStoreWithNoProtectedItemAndAsksForNothing() throws {
    try withTestStore { store in
      let keys = SoftwareMacKeys()
      rekey(store, keys: keys)
      #expect(run(["set", "acme/TOKEN"], store: store, input: piped("not-a-real-token"), keys: keys).code == 0)
      let before = try #require(try store.open().protectionRecord())
      // Touch ID is not needed where nothing is opened.
      keys.unavailable = .notInReach
      let input = FakeInput(terminal: [.keyShown])
      let result = rekey(store, keys: keys, input)
      #expect(result.code == 0 && result.error == "keystow: replaced the recovery key\n" + olderBackups)
      #expect(keys.reasons.isEmpty)
      let after = try #require(try store.open().protectionRecord())
      #expect(after.keys == before.keys && after.recovery != before.recovery)
      #expect(after.recovery == (try RecoveryKey(text: try #require(input.keyShown))).recipient)
    }
  }

  @Test func takesAKeyThatIsTypedInAndShowsNothing() throws {
    try withTestStore { store in
      let keys = SoftwareMacKeys()
      let key = try RecoveryKey()
      // Such a key is shown nowhere, so a terminal with no alternate screen takes one.
      let input = FakeInput(terminal: [.answer(.line(Array(" \(key.text.lowercased())".utf8)))])
      let result = run(["rekey", "--existing"], store: store, input: input, environment: ["TERM": "dumb"], keys: keys)
      #expect(result.code == 0 && result.output.isEmpty)
      #expect(!result.error.contains(key.text))
      #expect(input.shown.isEmpty && input.prompts == 1)
      #expect(try store.open().protectionRecord()?.recovery == key.recipient)

      // It replaces a key the same way, after one dialog, and a store may be given the key that it has.
      protect("keys/PHRASE", in: store, keys: keys)
      let other = try RecoveryKey()
      for next in [other, other] {
        let typed = FakeInput(terminal: [.answer(.line(Array(next.text.utf8)))])
        #expect(run(["rekey", "--existing"], store: store, input: typed, keys: keys).code == 0)
        #expect(try sealed("keys/PHRASE", in: store).open(with: next).data == Array(phrase.utf8))
      }
      #expect(keys.reasons.count == 2)
      #expect(try store.open().protectionRecord()?.recovery == other.recipient)
    }
  }

  @Test func leavesNoNoteOfAReplacementThatIsDone() throws {
    try withTestStore { store in
      let keys = SoftwareMacKeys()
      rekey(store, keys: keys)
      #expect(try store.open().recoveryReplacement() == nil)
      // A store with no protected item gets its key in one write.
      #expect(rekey(store, keys: keys).code == 0)
      #expect(try store.open().recoveryReplacement() == nil)
      protect("keys/PHRASE", in: store, keys: keys)
      #expect(rekey(store, keys: keys).code == 0)
      #expect(try store.open().recoveryReplacement() == nil)
      // A note that an earlier replacement left goes with the next one, also where nothing is sealed.
      #expect(run(["rm", "keys/PHRASE"], store: store, keys: keys).code == 0)
      try store.open().beginRecoveryReplacement(RecoveryReplacement(recovery: try RecoveryKey().recipient))
      #expect(rekey(store, keys: keys).code == 0)
      #expect(try store.open().recoveryReplacement() == nil)
    }
  }

  @Test func saysThatOlderBackupsNeedTheReplacedKeyWhenTheKeyIsAnother() throws {
    try withTestStore { store in
      let keys = SoftwareMacKeys()
      let first = rekey(store, keys: keys)
      #expect(!first.error.contains("backup"))
      let another = rekey(store, keys: keys)
      #expect(another.error == "keystow: replaced the recovery key\n" + olderBackups)

      let key = try RecoveryKey()
      for expected in [olderBackups, ""] {
        let typed = FakeInput(terminal: [.answer(.line(Array(key.text.utf8)))])
        let result = run(["rekey", "--existing"], store: store, input: typed, keys: keys)
        #expect(result.error == "keystow: replaced the recovery key\n" + expected)
      }
    }
  }

  @Test func givesUpOnWhatIsTypedInAndIsNoKeyWithNothingChanged() throws {
    try withTestStore { store in
      let wrong = FakeInput.Answer.answer(.line(Array("nonsense".utf8)))
      let input = FakeInput(terminal: [wrong, wrong, wrong])
      let result = run(["rekey", "--existing"], store: store, input: input)
      #expect(result.code == 6 && result.output.isEmpty)
      #expect(result.error == "keystow: the recovery key was not typed in as one is written, so nothing is changed\n")
      #expect(!FileManager.default.fileExists(atPath: store.path))
    }
  }
}
