import Foundation
import KeystowCore
import KeystowTestSupport
import Testing

@testable import KeystowCLI

/// The commands on a store that is open while the login keychain no longer keeps its password: nothing new is stored in
/// it, what it holds can still be read and backed up, and a restore makes a new store. A throwaway keychain that keeps
/// nothing stands for the login keychain that was replaced.
@Suite struct LostPasswordTests: TierSuite {
  private let token = "not-a-real-token"
  private let passphrase = "not-a-real-passphrase"

  /// The line that refuses a write to the store at `path`.
  private func refusal(_ path: String) -> String {
    "keystow: run keystow backup now: the login keychain no longer keeps the store's password, so nothing opens the "
      + "store once it is locked, as logging out does; then move \(path) away and run keystow restore, which makes a "
      + "new store\n"
  }

  /// Runs `body` with a store that holds the item `a` and is open, and the keeper of a keychain that keeps nothing.
  private func withLostPassword(_ body: (TestStore, SecurityToolPasswordKeeper) throws -> Void) throws {
    try withTestStore { store in
      #expect(run(["set", "a"], store: store, input: piped(token)).code == 0)
      try withThrowawayKeychain { empty in
        try body(store, try SecurityToolPasswordKeeper(keychainPath: empty.path))
      }
    }
  }

  @Test(arguments: [["set", "b"], ["set", "a", "--replace"]])
  func setRefusesBeforeItReadsTheValue(_ arguments: [String]) throws {
    try withLostPassword { store, other throws in
      let input = piped("another-made-up-value")
      let result = run(arguments, store: store, keeper: other, input: input)
      #expect(result.code == 7 && result.output.isEmpty)
      #expect(result.error == refusal(store.path))
      #expect(input.reads == 0)
      #expect(try store.open().items().map(\.name.rawValue) == ["a"])
      #expect(run(["get", "a"], store: store).output == token)
    }
  }

  @Test func importWritesNothing() throws {
    try withLostPassword { store, other throws in
      try withTemporaryDirectory { directory throws in
        let file = directory.appendingPathComponent(".env")
        try Data("B=not-a-real-token\n".utf8).write(to: file)
        let result = run(["import", file.path, "f"], store: store, keeper: other)
        #expect(result.code == 7 && result.output.isEmpty)
        #expect(result.error == refusal(store.path))
        #expect(try store.open().items().map(\.name.rawValue) == ["a"])
      }
    }
  }

  @Test func restoreWritesNothing() throws {
    try withLostPassword { store, other throws in
      try withTestStore { source throws in
        try withTemporaryDirectory { directory throws in
          #expect(run(["set", "b"], store: source, input: piped(token)).code == 0)
          let path = directory.appendingPathComponent("backup").path
          #expect(run(["backup", path], store: source, input: piped(passphrase)).code == 0)
          let result = run(["restore", path], store: store, keeper: other, input: piped(passphrase))
          #expect(result.code == 7 && result.output.isEmpty)
          #expect(result.error == refusal(store.path))
          #expect(try store.open().items().map(\.name.rawValue) == ["a"])
        }
      }
    }
  }

  @Test(arguments: [["rekey"], ["rekey", "--existing"], ["recover"]])
  func theRecoveryKeyIsNeitherShownNorAskedFor(_ arguments: [String]) throws {
    try withLostPassword { store, other throws in
      let input = FakeInput(terminal: [.keyShown])
      let result = run(arguments, store: store, keeper: other, input: input, environment: terminal)
      #expect(result.code == 7 && result.output.isEmpty)
      #expect(result.error == refusal(store.path))
      #expect(input.prompts == 0 && input.shown.isEmpty)
      #expect(try store.open().protectionRecord() == nil)
    }
  }

  @Test func whatTheStoreHoldsIsStillReadListedAndBackedUp() throws {
    try withLostPassword { store, other in
      #expect(run(["get", "a"], store: store, keeper: other).output == token)
      #expect(run(["ls"], store: store, keeper: other).code == 0)
      try withTemporaryDirectory { directory in
        let path = directory.appendingPathComponent("backup").path
        #expect(run(["backup", path], store: store, keeper: other, input: piped(passphrase)).code == 0)
        #expect(FileManager.default.fileExists(atPath: path))
      }
    }
  }

  @Test func aBackupRestoredAfterTheFileIsRemovedMakesAStoreThatKeepsItsPassword() throws {
    try withLostPassword { store, other throws in
      try withTemporaryDirectory { directory throws in
        let path = directory.appendingPathComponent("backup").path
        #expect(run(["backup", path], store: store, keeper: other, input: piped(passphrase)).code == 0)
        // Removed through the Security framework, which keeps a keychain that this process opened.
        store.removeFile()
        #expect(run(["restore", path], store: store, keeper: other, input: piped(passphrase)).code == 0)
        store.lock()
        #expect(run(["get", "a"], store: store, keeper: other).output == token)
        let check = run(["check"], store: store, keeper: other)
        #expect(check.code == 0)
        #expect(check.output == "store: \(store.path) (unlocked)\nno problems found\n")
      }
    }
  }
}
