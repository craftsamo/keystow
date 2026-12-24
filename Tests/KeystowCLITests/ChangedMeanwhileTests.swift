import KeystowCore
import KeystowTestSupport
import Testing

@testable import KeystowCLI

/// What a command does when another keystow changes its item while it waits for a person, for a value or for Touch ID:
/// it changes nothing and says so, or it writes by what the store has then. The other command runs while this one
/// waits. Every store is a throwaway one, the Mac's keys are keys of software, and every value is made up.
@Suite struct ChangedMeanwhileTests: TierSuite {
  private let name = "keys/PROD"
  private let original = "not-a-real-token"
  private let typed = "typed-meanwhile-not-a-token"
  private let other = "from-elsewhere-not-a-token"

  /// An item as the store holds it.
  private struct HeldItem: Equatable {
    let document: ItemDocument
    let value: SecretValue
  }

  private func item(in store: TestStore) throws -> HeldItem {
    let (document, value) = try store.open().reveal(try ItemName(name))
    return HeldItem(document: document, value: value)
  }

  private func names(in store: TestStore) throws -> [String] {
    try store.open().items().map(\.name.rawValue)
  }

  private func stored(_ value: String, _ arguments: [String] = [], in store: TestStore, keys: SoftwareMacKeys) {
    let command: [String] = ["set", name] + arguments
    #expect(run(command, store: store, input: piped(value), keys: keys).code == 0)
  }

  /// Runs `arguments` while another command waits, and expects it to succeed.
  private func meanwhile(_ arguments: [String], input: String = "", in store: TestStore, keys: SoftwareMacKeys) {
    #expect(run(arguments, store: store, input: piped(input), keys: keys).code == 0)
  }

  private func expectRefusal(_ result: Run) {
    #expect(result.code == 1)
    #expect(result.output.isEmpty)
    #expect(result.error == "keystow: \(name): the item changed meanwhile, so it is left as it is\n")
  }

  private func expectNoProblem(in store: TestStore, keys: SoftwareMacKeys) {
    let check = run(["check"], store: store, keys: keys)
    #expect(check.code == 0 && check.output.hasSuffix("\nno problems found\n"), "\(check.output)")
  }

  private func opens(_ store: TestStore, keys: SoftwareMacKeys, to value: String) {
    let get = run(["get", name], store: store, keys: keys)
    #expect(get.code == 0 && get.output == value)
  }

  @Test(arguments: [false, true], [false, true])
  func keepsAnItemThatBecameProtectedWhileItsNewValueWasAskedFor(atPrompt: Bool, withField: Bool) throws {
    try withTestStore { store throws in
      let keys = SoftwareMacKeys()
      try setUpTier(of: store, keys: keys)
      stored(original, in: store, keys: keys)
      var left: HeldItem?
      let answer: FakeInput = atPrompt ? FakeInput(prompts: [.line(Array(typed.utf8))]) : piped(typed)
      let input = ChangingBeforeAnswering(answer) {
        meanwhile(["edit", name, "--exposure", "protected"], in: store, keys: keys)
        left = try? item(in: store)
      }
      let fields: [String] = withField ? ["description=a note"] : []
      let command: [String] = ["set", name, "--replace"] + fields
      expectRefusal(run(command, store: store, input: input, keys: keys))
      let now = try item(in: store)
      #expect(now == left && now.document.exposure == .protected)
      expectNoProblem(in: store, keys: keys)
      opens(store, keys: keys, to: original)
    }
  }

  @Test func keepsAnItemThatLostItsProtectionWhileItsNewValueWasAskedFor() throws {
    try withTestStore { store throws in
      let keys = SoftwareMacKeys()
      try setUpTier(of: store, keys: keys)
      stored(original, ["--exposure", "protected"], in: store, keys: keys)
      var left: HeldItem?
      let input = ChangingBeforeAnswering(piped(typed)) {
        meanwhile(["edit", name, "--exposure", "inject"], in: store, keys: keys)
        left = try? item(in: store)
      }
      expectRefusal(run(["set", name, "--replace"], store: store, input: input, keys: keys))
      let now = try item(in: store)
      #expect(now == left && now.document.exposure == .inject)
      expectNoProblem(in: store, keys: keys)
      opens(store, keys: keys, to: original)
    }
  }

  @Test func keepsAValueThatWasReplacedWhileTouchIDWasAskedFor() throws {
    try withTestStore { testStore in
      let keys = SoftwareMacKeys()
      try setUpTier(of: testStore, keys: keys)
      stored(original, ["--exposure", "protected"], in: testStore, keys: keys)
      nonisolated(unsafe) let store = testStore
      let name = name
      let other = other
      let streams = CapturedStreams()
      var context = testContext(streams: streams, store: testStore, keys: keys)
      context.macKeys = {
        ChangingBeforeOpening(keys: keys) {
          let set = run(
            ["set", name, "--replace"], store: store, input: FakeInput(standardInput: Array(other.utf8)), keys: keys)
          #expect(set.code == 0)
        }
      }
      let code = CLI.run(["edit", name, "--exposure", "explicit"], context: context)
      expectRefusal(Run(code: code, output: streams.output, error: streams.error))
      #expect(try item(in: testStore).document.exposure == .protected)
      expectNoProblem(in: testStore, keys: keys)
      opens(testStore, keys: keys, to: other)
    }
  }

  @Test func sealsToTheRecoveryKeyThatTheStoreHasWhenTheValueIsWritten() throws {
    try withTestStore { store throws in
      let keys = SoftwareMacKeys()
      let replaced = try setUpTier(of: store, keys: keys)
      let shown = FakeInput(terminal: [.keyShown])
      let input = ChangingBeforeAnswering(piped(typed)) {
        #expect(rekey(store, keys: keys, shown).code == 0)
      }
      let result = run(["set", name, "--exposure", "protected"], store: store, input: input, keys: keys)
      #expect(result.code == 0)
      let recovery = try RecoveryKey(text: try #require(shown.keyShown))
      let written = try sealed(name, in: store)
      #expect(try written.open(with: recovery).data == Array(typed.utf8))
      #expect(throws: (any Error).self) { try written.open(with: replaced) }
      expectNoProblem(in: store, keys: keys)
    }
  }

  @Test func makesNoItemFromTheInterfaceWhereItsItemWasMovedAway() throws {
    try withTestStore { store throws in
      let keys = SoftwareMacKeys()
      stored(original, in: store, keys: keys)
      let buffer = SecretBytes(copying: Array(typed.utf8))
      let changes = try FieldChanges(assignments: [], references: [], exposure: nil)
      let effect = InterfaceEffect.store(name: try ItemName(name), changes: changes, replace: true, value: buffer)
      meanwhile(["mv", "keys/", "prod/"], in: store, keys: keys)
      let change = try #require(effect.change)
      #expect(throws: KeystowError.notFound(try ItemName(name))) {
        try change.work(testContext(store: store, keys: keys))
      }
      #expect(try names(in: store) == ["prod/PROD"])
      let get = run(["get", "prod/PROD"], store: store, keys: keys)
      #expect(get.output == original)
      expectNoProblem(in: store, keys: keys)
    }
  }

  @Test func makesNoItemAgainThatWasRemovedWhileItsNewValueWasAskedFor() throws {
    try withTestStore { store throws in
      let keys = SoftwareMacKeys()
      stored(original, in: store, keys: keys)
      let input = ChangingBeforeAnswering(piped(typed)) {
        meanwhile(["rm", name], in: store, keys: keys)
      }
      expectRefusal(run(["set", name, "--replace"], store: store, input: input, keys: keys))
      #expect(try names(in: store).isEmpty)
      expectNoProblem(in: store, keys: keys)
    }
  }

  @Test func makesAnItemThatIsMissingWithReplace() throws {
    try withTestStore { store throws in
      let keys = SoftwareMacKeys()
      #expect(run(["set", name, "--replace"], store: store, input: piped(typed), keys: keys).code == 0)
      opens(store, keys: keys, to: typed)
    }
  }

  @Test func keepsAnItemThatAnotherRunMadeWhileReplaceWaitedForTheValueOfAMissingOne() throws {
    try withTestStore { store throws in
      let keys = SoftwareMacKeys()
      var left: HeldItem?
      let input = ChangingBeforeAnswering(piped(typed)) {
        meanwhile(["set", name], input: other, in: store, keys: keys)
        left = try? item(in: store)
      }
      expectRefusal(run(["set", name, "--replace"], store: store, input: input, keys: keys))
      #expect(try item(in: store) == left)
      expectNoProblem(in: store, keys: keys)
      opens(store, keys: keys, to: other)
    }
  }

  @Test func refusesANameThatAnotherRunTookWhileTheValueWasAskedFor() throws {
    try withTestStore { store throws in
      let keys = SoftwareMacKeys()
      let input = ChangingBeforeAnswering(piped(typed)) {
        meanwhile(["set", name], input: other, in: store, keys: keys)
      }
      let result = run(["set", name], store: store, input: input, keys: keys)
      #expect(result.code == 5 && result.output.isEmpty)
      #expect(result.error == "keystow: \(name): the item exists already\n")
      opens(store, keys: keys, to: other)
    }
  }

  @Test func letsTheLaterOfTwoNewValuesStand() throws {
    try withTestStore { store throws in
      let keys = SoftwareMacKeys()
      stored(original, in: store, keys: keys)
      let input = ChangingBeforeAnswering(piped(typed)) {
        meanwhile(["set", name, "--replace"], input: other, in: store, keys: keys)
      }
      #expect(run(["set", name, "--replace"], store: store, input: input, keys: keys).code == 0)
      opens(store, keys: keys, to: typed)
    }
  }
}

/// An input that answers as `answer` does, once something else changed the store: `change` runs once, when the value
/// is first asked for, before it is given.
private final class ChangingBeforeAnswering: InputSource, @unchecked Sendable {
  private let answer: FakeInput
  private var change: (() -> Void)?

  init(_ answer: FakeInput, _ change: @escaping () -> Void) {
    self.answer = answer
    self.change = change
  }

  var isTerminal: Bool { answer.isTerminal }

  func readAll() throws -> [UInt8] {
    changeOnce()
    return try answer.readAll()
  }

  func prompt(_ message: String) throws -> PromptAnswer {
    changeOnce()
    return try answer.prompt(message)
  }

  func show(_ text: String, prompt message: String) throws -> PromptAnswer {
    try answer.show(text, prompt: message)
  }

  private func changeOnce() {
    let pending = change
    change = nil
    pending?()
  }
}

/// The keys of `keys`, whose dialog is answered once something else changed the store: `change` runs before a value is
/// opened.
private struct ChangingBeforeOpening: MacKeys {
  let keys: SoftwareMacKeys
  let change: @Sendable () -> Void

  func touchIDUnavailable() -> TouchIDUnavailable? { keys.touchIDUnavailable() }
  func make() throws -> MacKeyRepresentations { try keys.make() }
  func publicKeys(of representations: MacKeyRepresentations) throws -> MacPublicKeys {
    try keys.publicKeys(of: representations)
  }
  func areOwn(_ representations: MacKeyRepresentations) -> Bool { keys.areOwn(representations) }
  func approve(reason: String) throws { try keys.approve(reason: reason) }

  func open(_ values: [SealedValue], with representations: MacKeyRepresentations, reason: String) throws
    -> [SecretValue]
  {
    change()
    return try keys.open(values, with: representations, reason: reason)
  }
}
