import Foundation
import KeystowCore
import KeystowTestSupport
import Testing

@testable import KeystowCLI

/// `keystow backup`, which runs against a store in a throwaway directory and writes to another. The values and the
/// passphrase are made up, and no message may hold any of them.
@Suite struct BackupTests {
  private static let passphrase = "not-a-real-passphrase"
  private static let secrets = [passphrase, "not-a-real-token-1", "not-a-real-token-2"]

  /// Runs `body` with a throwaway store that holds two items, and a throwaway directory.
  private func sandbox(_ body: (TestStore, URL) throws -> Void) throws {
    try withTestStore { store throws in
      try withTemporaryDirectory { directory throws in
        set("acme/web/TOKEN", "not-a-real-token-1", ["region=eu", "--ref", "account=me/email"], in: store)
        set("acme/key", "not-a-real-token-2", ["--exposure", "explicit"], in: store)
        try body(store, directory)
      }
    }
  }

  private func set(_ name: String, _ value: String, _ arguments: [String] = [], in store: TestStore) {
    let input = FakeInput(standardInput: Array(value.utf8))
    #expect(run(["set", name] + arguments, store: store, input: input).code == 0)
  }

  private func standardInput(_ passphrase: String = BackupTests.passphrase) -> FakeInput {
    FakeInput(standardInput: Array(passphrase.utf8))
  }

  private func line(_ text: String) -> PromptAnswer { .line(Array(text.utf8)) }

  private func names(in directory: URL) throws -> [String] {
    try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted()
  }

  private func bytes(at path: String) throws -> [UInt8] {
    [UInt8](try Data(contentsOf: URL(fileURLWithPath: path)))
  }

  /// Fails when anything `backup` said holds a value or the passphrase.
  private func expectNoSecret(in result: Run) {
    for secret in Self.secrets { #expect(!result.error.contains(secret) && !result.output.contains(secret)) }
  }

  /// A backup that was refused: nothing on standard output, `code`, no file in `directory` and no secret in a message.
  private func expectRefused(_ result: Run, code: Int32, in directory: URL) throws {
    #expect(result.code == code && result.output.isEmpty)
    #expect(try names(in: directory).isEmpty)
    expectNoSecret(in: result)
  }

  @Test func writesTheDocumentAsItIsWithPlaintext() throws {
    try sandbox { store, directory in
      let path = directory.appendingPathComponent("backup.json").path
      let input = FakeInput()
      let result = run(["backup", "--plaintext", path], store: store, input: input)
      #expect(result.code == 0 && result.output.isEmpty)
      #expect(result.error == "keystow: wrote 2 items to \(path)\n")
      #expect(input.prompts == 0 && input.reads == 0)
      #expect(try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? Int == 0o600)
      #expect(try names(in: directory) == ["backup.json"])

      let document = try #require(try JSONSerialization.jsonObject(with: Data(bytes(at: path))) as? [String: Any])
      #expect(document["format"] as? Int == 1)
      let items = try #require(document["items"] as? [[String: Any]])
      #expect(items.map { $0["name"] as? String } == ["acme/key", "acme/web/TOKEN"])
      #expect(items.map { $0["value"] as? String } == ["not-a-real-token-2", "not-a-real-token-1"])
      #expect(items.map { $0["exposure"] as? String } == ["explicit", "inject"])
      #expect((items[0]["fields"] as? [String: Any])?.isEmpty == true)
      let fields = try #require(items[1]["fields"] as? [String: Any])
      #expect(fields["region"] as? String == "eu")
      #expect(fields["account"] as? [String: String] == ["ref": "me/email"])
      for item in items { #expect(item["created"] is String && item["modified"] is String) }
    }
  }

  @Test func writesOneItemAsOneItem() throws {
    try withTestStore { store throws in
      try withTemporaryDirectory { directory throws in
        set("only", "not-a-real-token-1", in: store)
        let path = directory.appendingPathComponent("backup.json").path
        #expect(run(["backup", "--plaintext", path], store: store).error == "keystow: wrote 1 item to \(path)\n")
      }
    }
  }

  @Test func encryptsToTheSameDocumentWithAPassphraseOnStandardInput() throws {
    try sandbox { store, directory in
      let plain = directory.appendingPathComponent("plain.json").path
      #expect(run(["backup", "--plaintext", plain], store: store).code == 0)
      let passphrase = Array(Self.passphrase.utf8)

      for (name, input) in [("a.age", Self.passphrase), ("b.age", Self.passphrase + "\n")] {
        let path = directory.appendingPathComponent(name).path
        let result = run(["backup", path], store: store, input: standardInput(input))
        #expect(result.code == 0 && result.output.isEmpty)
        #expect(result.error == "keystow: wrote 2 items to \(path)\n")
        expectNoSecret(in: result)
        let file = try bytes(at: path)
        #expect(AgeFile.isAgeFile(file))
        #expect(try AgeFile.open(file, passphrase: passphrase) == bytes(at: plain))
        #expect(try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? Int == 0o600)
      }
      #expect(try names(in: directory) == ["a.age", "b.age", "plain.json"])
    }
  }

  @Test func asksForTheSamePassphraseTwiceAtATerminal() throws {
    try sandbox { store, directory in
      let path = directory.appendingPathComponent("backup.age").path
      let input = FakeInput(prompts: [line(Self.passphrase), line(Self.passphrase)])
      let result = run(["backup", path], store: store, input: input)
      #expect(result.code == 0 && result.output.isEmpty)
      #expect(input.prompts == 2 && input.reads == 0)
      expectNoSecret(in: result)
      let document = try AgeFile.open(bytes(at: path), passphrase: Array(Self.passphrase.utf8))
      #expect(!document.isEmpty)
    }
  }

  @Test func refusesAPassphraseThatIsNotRepeatedTheSameOrBreaksTheRules() throws {
    let withControlCharacter: String = """
      the passphrase came with a control character at the prompt, such as an arrow key adds; \
      a passphrase that holds one comes on standard input
      """
    let cases: [(answers: [PromptAnswer], code: Int32, message: String)] = [
      ([line(Self.passphrase), line("not-a-real-passphrase2")], 6, "the passphrase was not repeated the same"),
      ([line(Self.passphrase), .severalLines], 6, "the passphrase was not repeated the same"),
      ([line("")], 6, "the passphrase is empty"),
      ([.severalLines], 6, "the passphrase came as several lines at the prompt"),
      ([.controlCharacter], 6, withControlCharacter),
      ([line(Self.passphrase), .controlCharacter], 6, "the passphrase was not repeated the same"),
      ([], 3, "cancelled"),
      ([line(Self.passphrase)], 3, "cancelled"),
    ]
    try sandbox { store, directory in
      let path = directory.appendingPathComponent("backup.age").path
      for refusal in cases {
        let result = run(["backup", path], store: store, input: FakeInput(prompts: refusal.answers))
        try expectRefused(result, code: refusal.code, in: directory)
        #expect(result.error == "keystow: \(refusal.message)\n")
      }
    }
  }

  @Test func refusesAStandardInputThatBreaksTheRulesOfAValue() throws {
    try sandbox { store, directory in
      let path = directory.appendingPathComponent("backup.age").path
      for text in ["", "\n", "not-a-real\0passphrase"] {
        let result = run(["backup", path], store: store, input: standardInput(text))
        try expectRefused(result, code: 6, in: directory)
        #expect(result.error.hasPrefix("keystow: the passphrase "))
      }
    }
  }

  @Test func refusesAFileThatIsTakenBeforeOpeningTheStoreOrAskingForAPassphrase() throws {
    try sandbox { store, directory in
      let taken = directory.appendingPathComponent("taken").path
      let link = directory.appendingPathComponent("link").path
      let nowhere = directory.appendingPathComponent("nowhere").path
      try Data("not-a-real-backup".utf8).write(to: URL(fileURLWithPath: taken))
      try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: nowhere)

      for path in [taken, link] {
        let openings = StoreOpenings()
        let input = FakeInput(prompts: [line(Self.passphrase), line(Self.passphrase)])
        let result = run(["backup", path], store: store, input: input, openings: openings)
        #expect(result.code == 5 && result.output.isEmpty)
        #expect(result.error == "keystow: \(path): the file exists already\n")
        #expect(openings.value == 0 && input.prompts == 0 && input.reads == 0)
      }
      #expect(try bytes(at: taken) == Array("not-a-real-backup".utf8))
      #expect(try FileManager.default.destinationOfSymbolicLink(atPath: link) == nowhere)
      #expect(!FileManager.default.fileExists(atPath: nowhere))
      #expect(try names(in: directory) == ["link", "taken"])
    }
  }

  @Test func writesARelativeFileUnderTheWorkingDirectory() throws {
    try sandbox { store, directory in
      let result = run(["backup", "--plaintext", "sub.json"], store: store, workingDirectory: directory.path)
      #expect(result.code == 0)
      #expect(result.error == "keystow: wrote 2 items to \(directory.path)/sub.json\n")
      let written = try names(in: directory)
      #expect(written == ["sub.json"])
    }
  }

  @Test func isRefusedUnderNoRevealBeforeTheStoreIsOpened() throws {
    try sandbox { store, directory in
      let openings = StoreOpenings()
      let path = directory.appendingPathComponent("backup.json").path
      let result = run(
        ["backup", "--plaintext", path], store: store, environment: ["KEYSTOW_NO_REVEAL": "1"], openings: openings)
      try expectRefused(result, code: 8, in: directory)
      #expect(result.error == "keystow: values are not revealed while KEYSTOW_NO_REVEAL is set\n")
      #expect(openings.value == 0)
    }
  }

  @Test func exitsWithFourWhenTheStoreHoldsNoItem() throws {
    try withTestStore { store throws in
      try withTemporaryDirectory { directory throws in
        let path = directory.appendingPathComponent("backup.json").path
        let absent = run(["backup", "--plaintext", path], store: store)
        try expectRefused(absent, code: 4, in: directory)
        #expect(absent.error == "keystow: the store holds no item to back up\n")

        set("a", "not-a-real-token-1", in: store)
        #expect(run(["rm", "a"], store: store).code == 0)
        try expectRefused(run(["backup", "--plaintext", path], store: store), code: 4, in: directory)
      }
    }
  }

  @Test func exitsWithSevenAndNamesAnItemOfALaterFormat() throws {
    try sandbox { store, directory in
      try store.addItemOfALaterFormat("acme/later")
      let input = FakeInput(prompts: [line(Self.passphrase), line(Self.passphrase)])
      let result = run(["backup", directory.appendingPathComponent("backup.age").path], store: store, input: input)
      try expectRefused(result, code: 7, in: directory)
      #expect(result.error.hasPrefix("keystow: acme/later: "))
      #expect(input.prompts == 0 && input.reads == 0)
    }
  }

  @Test func writesAProtectedItemSealedWithTheRecordOfTheKeysAndAsksForNoTouchID() throws {
    try sandbox { store, directory in
      let keys = SoftwareMacKeys()
      try setUpTier(of: store, keys: keys)
      let phrase = FakeInput(standardInput: Array("not-a-real-token-3".utf8))
      #expect(run(["set", "acme/vault", "--exposure", "protected"], store: store, input: phrase, keys: keys).code == 0)
      let held = try store.open().value(of: try ItemName("acme/vault"))

      let path = directory.appendingPathComponent("backup.json").path
      let result = run(["backup", "--plaintext", path], store: store, keys: keys)
      #expect(result.code == 0 && result.error == "keystow: wrote 3 items to \(path)\n")
      #expect(keys.reasons.isEmpty)

      // The item is in the file as the store keeps it, and its value is in neither.
      let written = try bytes(at: path)
      #expect(!String(decoding: written, as: UTF8.self).contains("not-a-real-token-3"))
      let document = try #require(try JSONSerialization.jsonObject(with: Data(written)) as? [String: Any])
      let items = try #require(document["items"] as? [[String: Any]])
      #expect(items.map { $0["name"] as? String } == ["acme/key", "acme/vault", "acme/web/TOKEN"])
      #expect(items[1]["sealed"] as? String == String(decoding: held.data, as: UTF8.self))
      #expect(items[1]["value"] == nil && items[1]["exposure"] as? String == "protected")
      #expect(items[0]["sealed"] == nil && items[0]["value"] as? String == "not-a-real-token-2")
      // The record of the keys goes with it.
      let record = try #require(try store.open().protectionRecord())
      let protection = try #require(document["protection"] as? [String: Any])
      #expect(protection["recovery"] as? String == record.recovery.text && protection["v"] as? Int == 1)

      // A passphrase seals such a backup like any other.
      let sealed = directory.appendingPathComponent("backup.age").path
      #expect(run(["backup", sealed], store: store, input: standardInput(), keys: keys).code == 0)
      #expect(keys.reasons.isEmpty)
    }
  }

  @Test func writesTheRecordOfTheKeysOfAStoreThatHoldsNoProtectedItem() throws {
    try sandbox { store, directory in
      try setUpTier(of: store, keys: SoftwareMacKeys())
      let path = directory.appendingPathComponent("backup.json").path
      #expect(run(["backup", "--plaintext", path], store: store).code == 0)
      let document = try #require(try JSONSerialization.jsonObject(with: Data(bytes(at: path))) as? [String: Any])
      #expect(document["protection"] is [String: Any])
    }
  }

  @Test func exitsWithSevenForAProtectedItemThatCouldNotBeRestored() throws {
    // Protected items in a store with no record of keys: a backup of them would restore nowhere.
    try sandbox { store, directory in
      try store.open().add(
        try ItemName("acme/vault"), value: try SecretValue(Array("not-a-real-token-3".utf8)),
        document: ItemDocument(exposure: .protected))
      let input = FakeInput(prompts: [line(Self.passphrase), line(Self.passphrase)])
      let result = run(["backup", directory.appendingPathComponent("backup.age").path], store: store, input: input)
      try expectRefused(result, code: 7, in: directory)
      #expect(result.error.contains("keystow recover") && !result.error.contains("not-a-real-token-3"))
      #expect(input.prompts == 0 && input.reads == 0)
    }
    // A protected item that holds no sealed value: a backup is whole.
    try sandbox { store, directory in
      try setUpTier(of: store, keys: SoftwareMacKeys())
      try store.open().add(
        try ItemName("acme/vault"), value: try SecretValue(Array("not-a-real-token-3".utf8)),
        document: ItemDocument(exposure: .protected))
      let result = run(["backup", "--plaintext", directory.appendingPathComponent("backup.json").path], store: store)
      try expectRefused(result, code: 7, in: directory)
      #expect(result.error.hasPrefix("keystow: acme/vault: ") && !result.error.contains("not-a-real-token-3"))
    }
  }

  @Test func exitsWithOneWhenTheFileCannotBeWritten() throws {
    try sandbox { store, directory in
      let path = directory.appendingPathComponent("missing/backup.json").path
      let result = run(["backup", "--plaintext", path], store: store)
      try expectRefused(result, code: 1, in: directory)
      #expect(result.error == "keystow: \(path): the file cannot be written\n")
    }
  }

  @Test func exitsWithTwoWithoutAFile() {
    let result = run(["backup"])
    #expect(result.code == 2 && result.output.isEmpty)
  }
}
