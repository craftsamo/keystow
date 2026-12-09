import KeystowCore
import KeystowTestSupport
import Testing

@testable import KeystowCLI

/// The read commands on a store that does not unlock, as when the login keychain no longer keeps its password. The
/// store, and the keychain that stands in for the login keychain, are throwaway ones.
@Suite struct UnavailableStoreTests {
  @Test(arguments: [["ls"], ["ls", "--json"], ["ls", "a/"], ["show", "a"], ["show", "a", "--json"], ["open", "a"]])
  func failsWithSevenAndPrintsNothing(_ arguments: [String]) throws {
    try withTestStore { store throws in
      let input = FakeInput(standardInput: Array("not-a-real-token".utf8))
      #expect(run(["set", "a", "url=https://example.com/tokens"], store: store, input: input).code == 0)
      store.lock()
      try withThrowawayKeychain { empty throws in
        let otherKeeper = try SecurityToolPasswordKeeper(keychainPath: empty.path)
        let opened = OpenedURLs()
        let result = run(arguments, store: store, keeper: otherKeeper, opened: opened)
        #expect(result.code == 7)
        #expect(result.output.isEmpty)
        #expect(result.error.hasPrefix("keystow: the store is unavailable: "))
        #expect(opened.value.isEmpty)
      }
    }
  }
}
