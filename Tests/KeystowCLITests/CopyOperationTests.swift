import KeystowCore
import KeystowTestSupport
import Synchronization
import Testing

@testable import KeystowCLI

/// The value that a copy takes, with a stand-in for Touch ID and a throwaway store. The value is a made-up one that is
/// only compared, and never printed.
@Suite struct CopyOperationTests {
  private let name = try! ItemName("acme/TOKEN")
  private let value = RecordingClipboard.madeUpValue

  private func store(_ arguments: [String] = [], in store: TestStore, keys: SoftwareMacKeys) {
    let input = FakeInput(standardInput: Array(value.utf8))
    #expect(run(["set", name.rawValue] + arguments, store: store, input: input, keys: keys).code == 0)
  }

  @Test func givesTheValueAfterOneApprovalOfTouchIDAlone() throws {
    try withTestStore { testStore in
      let keys = SoftwareMacKeys()
      store(in: testStore, keys: keys)
      let bytes = try copiedValue(of: name, in: testContext(store: testStore, keys: keys))
      #expect(sameBytes(bytes, value))
      #expect(keys.reasons == ["copy the item acme/TOKEN to the clipboard"])
    }
  }

  @Test(arguments: [NotApproved.cancelled, .unanswered, .takenAway, .noMatch])
  func givesNothingWhereTheDialogIsNotApproved(_ why: NotApproved) throws {
    try withTestStore { testStore in
      let keys = SoftwareMacKeys()
      store(in: testStore, keys: keys)
      keys.answer = .notApproved(why)
      #expect(throws: KeystowError.notApproved(why)) {
        try copiedValue(of: name, in: testContext(store: testStore, keys: keys))
      }
      #expect(keys.reasons == [Protection.reasonToCopy(name)])
    }
  }

  @Test(arguments: [TouchIDUnavailable.notInReach, .noFinger, .lockedOut, .other(code: -1)])
  func asksForNothingWhereTouchIDCannotBeAskedFor(_ why: TouchIDUnavailable) throws {
    try withTestStore { testStore in
      let keys = SoftwareMacKeys()
      store(in: testStore, keys: keys)
      keys.unavailable = why
      #expect(throws: KeystowError.touchIDUnavailable(why)) {
        try copiedValue(of: name, in: testContext(store: testStore, keys: keys))
      }
      #expect(keys.reasons.isEmpty)
    }
  }

  @Test func opensAProtectedItemUnderTheOneDialogOfTheCopy() throws {
    try withTestStore { testStore in
      let keys = SoftwareMacKeys()
      try setUpTier(of: testStore, keys: keys)
      store(["--exposure", "protected"], in: testStore, keys: keys)
      let before = keys.reasons.count
      let bytes = try copiedValue(of: name, in: testContext(store: testStore, keys: keys))
      #expect(sameBytes(bytes, value))
      #expect(Array(keys.reasons.dropFirst(before)) == [Protection.reasonToCopy(name)])
    }
  }

  @Test func refusesAProtectedItemThatItsDialogDoesNotApprove() throws {
    try withTestStore { testStore in
      let keys = SoftwareMacKeys()
      try setUpTier(of: testStore, keys: keys)
      store(["--exposure", "protected"], in: testStore, keys: keys)
      keys.answer = .notApproved(.cancelled)
      #expect(throws: KeystowError.notApproved(.cancelled)) {
        try copiedValue(of: name, in: testContext(store: testStore, keys: keys))
      }
    }
  }

  @Test func refusesUnderNoRevealBeforeOpeningTheStoreOrAskingForAnything() throws {
    try withTestStore { testStore in
      let keys = SoftwareMacKeys()
      store(in: testStore, keys: keys)
      let openings = StoreOpenings()
      let context = testContext(
        store: testStore, environment: ["KEYSTOW_NO_REVEAL": "1"], openings: openings, keys: keys)
      let before = openings.value
      #expect(throws: KeystowError.self) { try copiedValue(of: name, in: context) }
      #expect(keys.reasons.isEmpty && openings.value == before)
    }
  }

  /// A context over `testStore` whose Mac's keys are asked for once, after the item's metadata was read and before its
  /// value is: `copiedValue` makes its `Protection` there, so `change` runs between the two reads, as another process
  /// that changed the item would.
  private func context(
    over testStore: TestStore, keys: SoftwareMacKeys, changingMeanwhile change: @escaping @Sendable () -> Void
  ) -> Context {
    let changed = Mutex(false)
    var context = testContext(store: testStore, keys: keys)
    context.macKeys = {
      let isFirst = changed.withLock { changed in
        defer { changed = true }
        return !changed
      }
      if isFirst { change() }
      return keys
    }
    return context
  }

  @Test func refusesAProtectedItemThatLostItsProtectionBetweenTheReadsAndAsksForNothing() throws {
    try withTestStore { testStore in
      let keys = SoftwareMacKeys()
      try setUpTier(of: testStore, keys: keys)
      store(["--exposure", "protected"], in: testStore, keys: keys)
      nonisolated(unsafe) let shared = testStore
      let name = name.rawValue
      let context = context(over: testStore, keys: keys) {
        #expect(run(["edit", name, "--exposure", "inject"], store: shared, keys: keys).code == 0)
      }
      #expect(throws: KeystowError.tierChanged) { try copiedValue(of: self.name, in: context) }
      // The item is unsealed now, as the other process left it, and the only dialog was the one of that change.
      #expect(try testStore.open().item(self.name).document?.exposure == .inject)
      #expect(keys.reasons == [Protection.reasonToUnprotect(self.name)])
    }
  }

  @Test func refusesAnItemThatWasProtectedBetweenTheReadsAfterItsApproval() throws {
    try withTestStore { testStore in
      let keys = SoftwareMacKeys()
      try setUpTier(of: testStore, keys: keys)
      store(in: testStore, keys: keys)
      nonisolated(unsafe) let shared = testStore
      let (name, value) = (name.rawValue, value)
      let context = context(over: testStore, keys: keys) {
        let input = FakeInput(standardInput: Array(value.utf8))
        let arguments = ["set", name, "--replace", "--exposure", "protected"]
        #expect(run(arguments, store: shared, input: input, keys: keys).code == 0)
      }
      // The dialog was the copy's, and what was read after it was sealed text, which is no value.
      #expect(throws: KeystowError.tierChanged) { try copiedValue(of: self.name, in: context) }
      #expect(keys.reasons == [Protection.reasonToCopy(self.name)])
    }
  }

  @Test func raisesNoDialogWhenTheCopyIsStoppedBeforeAsking() throws {
    for protects in [false, true] {
      try withTestStore { testStore in
        let keys = SoftwareMacKeys()
        try setUpTier(of: testStore, keys: keys)
        store(protects ? ["--exposure", "protected"] : [], in: testStore, keys: keys)
        let before = keys.reasons.count
        #expect(throws: CopyPermit.Revoked.self) {
          try copiedValue(
            of: name, in: testContext(store: testStore, keys: keys), beforeAsking: { throw CopyPermit.Revoked() })
        }
        #expect(keys.reasons.count == before)
      }
    }
  }

  @Test func saysThatAMissingItemIsMissingAndAsksForNothing() throws {
    try withTestStore { testStore in
      let keys = SoftwareMacKeys()
      store(in: testStore, keys: keys)
      let other = try ItemName("acme/OTHER")
      #expect(throws: KeystowError.notFound(other)) {
        try copiedValue(of: other, in: testContext(store: testStore, keys: keys))
      }
      #expect(keys.reasons.isEmpty)
    }
  }
}
