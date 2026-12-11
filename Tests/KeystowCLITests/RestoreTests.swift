import Foundation
import KeystowCore
import KeystowTestSupport
import Testing

@testable import KeystowCLI

/// `keystow restore`, which reads a backup in a throwaway directory into a store of its own. The values and the
/// passphrases are made up, and no message may hold any of them.
@Suite struct RestoreTests {
  private static let passphrase = "not-a-real-passphrase"
  private static let otherPassphrase = "not-a-real-other-passphrase"
  /// What no message may hold: every value in these tests begins with the first, and the others are the passphrases.
  private static let secrets = ["not-a-real-token", passphrase, otherPassphrase]

  /// What a store holds of an item: its name, its value and its document, `nil` for an item of a later format.
  private struct Held: Equatable {
    let name: String
    let value: SecretValue?
    let document: ItemDocument?
  }

  private func held(in store: TestStore) throws -> [Held] {
    let opened = try store.open()
    return try opened.items().map { item in
      Held(name: item.name.rawValue, value: try? opened.reveal(item.name).value, document: item.document)
    }
  }

  private func set(_ name: String, _ value: String, _ arguments: [String] = [], in store: TestStore) {
    let input = FakeInput(standardInput: Array(value.utf8))
    #expect(run(["set", name] + arguments, store: store, input: input).code == 0)
  }

  private func standardInput(_ passphrase: String = RestoreTests.passphrase) -> FakeInput {
    FakeInput(standardInput: Array(passphrase.utf8))
  }

  private func line(_ text: String) -> PromptAnswer { .line(Array(text.utf8)) }

  /// An item of a backup's document, written out.
  private func entry(
    _ name: String, value: String = "not-a-real-token", exposure: String = "inject", fields: String = "{}"
  ) -> String {
    #"{"name":"\#(name)","value":"\#(value)","exposure":"\#(exposure)","fields":\#(fields)}"#
  }

  private func document(_ items: String...) -> String { #"{"format":1,"items":[\#(items.joined(separator: ","))]}"# }

  /// Writes `bytes` to a file called `name` in `directory` and returns its path.
  @discardableResult
  private func write(_ bytes: some Sequence<UInt8>, _ name: String = "backup.json", in directory: URL) throws -> String
  {
    let url = directory.appendingPathComponent(name)
    try Data(bytes).write(to: url)
    return url.path
  }

  /// Runs `body` with a throwaway store, a second one to restore into, and a throwaway directory.
  private func sandbox(_ body: (TestStore, TestStore, URL) throws -> Void) throws {
    try withTestStore { source in
      try withTestStore { target in
        try withTemporaryDirectory { directory throws in try body(source, target, directory) }
      }
    }
  }

  /// Fails when anything `restore` said holds a value or a passphrase.
  private func expectNoSecret(in result: Run) {
    for secret in Self.secrets { #expect(!result.error.contains(secret) && !result.output.contains(secret)) }
  }

  /// A restore that was refused: `code`, `message`, nothing on standard output and nothing written to `store`.
  private func expectRefused(_ result: Run, _ code: Int32, _ message: String, writingNothingTo store: TestStore) throws
  {
    #expect(result.code == code && result.output.isEmpty && result.error == "keystow: \(message)\n")
    #expect(try !store.open().exists)
    expectNoSecret(in: result)
  }

  @Test(arguments: [false, true])
  func restoresWhatBackupWrote(plaintext: Bool) throws {
    try sandbox { source, target, directory in
      set("acme/web", "not-a-real-token-1", ["region=eu"], in: source)
      set(
        "acme/web/TOKEN", "not-a-real-token-2\nnot-a-real-token-2-again\n",
        ["type=token", "description=two words", "--ref", "account=acme/web", "--exposure", "explicit"], in: source)
      set(
        "acme/key", "pässword-not-a-real-token-3-日本語", ["url=https://example.com/key", "--exposure", "explicit"],
        in: source)
      set("plain", "not-a-real-token-4", in: source)
      let path = directory.appendingPathComponent("backup").path
      #expect(
        run(["backup", path] + (plaintext ? ["--plaintext"] : []), store: source, input: standardInput()).code == 0)
      let file = try Array(Data(contentsOf: URL(fileURLWithPath: path)))
      #expect(AgeFile.isAgeFile(file) == !plaintext)

      let input = plaintext ? FakeInput() : standardInput()
      let result = run(["restore", path], store: target, input: input)
      #expect(result.code == 0 && result.output.isEmpty)
      #expect(result.error == "keystow: restored 4 items from \(path)\n")
      #expect(input.prompts == 0 && input.reads == (plaintext ? 0 : 1))
      let restored = try held(in: target)
      #expect(restored == (try held(in: source)) && restored.count == 4)
      expectNoSecret(in: result)
    }
  }

  @Test func asksForThePassphraseOnceAtATerminal() throws {
    try sandbox { _, target, directory in
      let file = try AgeFile.seal(
        Array(document(entry("a")).utf8), passphrase: Array(Self.passphrase.utf8), workFactor: 4)
      let path = try write(file, "backup.age", in: directory)
      let input = FakeInput(prompts: [line(Self.passphrase), line(Self.passphrase)])
      let result = run(["restore", path], store: target, input: input)
      #expect(result.code == 0 && result.error == "keystow: restored 1 item from \(path)\n")
      #expect(input.prompts == 1 && input.reads == 0)

      let closed = FakeInput(prompts: [])
      #expect(run(["restore", path, "--replace"], store: target, input: closed).code == 3 && closed.prompts == 1)
      let empty = run(["restore", path, "--replace"], store: target, input: FakeInput(prompts: [line("")]))
      #expect(empty.code == 6 && empty.error == "keystow: the passphrase is empty\n")
    }
  }

  @Test func exitsWithElevenForAnotherPassphraseAndWritesNothing() throws {
    try sandbox { _, target, directory in
      let file = try AgeFile.seal(
        Array(document(entry("a")).utf8), passphrase: Array(Self.passphrase.utf8), workFactor: 4)
      let path = try write(file, "backup.age", in: directory)
      let message = "\(path): the passphrase does not open this backup"
      let result = run(["restore", path], store: target, input: standardInput(Self.otherPassphrase))
      try expectRefused(result, 11, message, writingNothingTo: target)

      set("b", "not-a-real-token-5", in: target)
      let before = try held(in: target)
      let again = run(["restore", path, "--replace"], store: target, input: standardInput(Self.otherPassphrase))
      let after = try held(in: target)
      #expect(again.code == 11 && again.error == "keystow: \(message)\n" && after == before)
    }
  }

  @Test func exitsWithOneForAnAgeFileNoPassphraseOpensWithoutAskingForOne() throws {
    try sandbox { source, target, directory in
      set("only", "not-a-real-token-1", in: source)
      let backup = directory.appendingPathComponent("backup.age").path
      #expect(run(["backup", backup], store: source, input: standardInput()).code == 0)
      let file = try Array(Data(contentsOf: URL(fileURLWithPath: backup)))
      let armored =
        "-----BEGIN AGE ENCRYPTED FILE-----\n\(Data(file).base64EncodedString(options: .lineLength64Characters))\n"
      let cases: [(file: [UInt8], reason: String)] = [
        (
          Array((armored + "-----END AGE ENCRYPTED FILE-----\n").utf8),
          "it is an armored age file, and keystow reads the binary form"
        ),
        (
          file.replacing(Array("-> scrypt ".utf8), with: Array("-> X25519 ".utf8), maxReplacements: 1),
          "it is not encrypted to one passphrase"
        ),
        (
          file.replacing(Array(" 4\n".utf8), with: Array(" 23\n".utf8), maxReplacements: 1),
          "its work factor is above 22, the most that keystow opens"
        ),
        (Array(file.prefix(30)), "its header is not one that the age format allows"),
      ]
      for (index, refused) in cases.enumerated() {
        let path = try write(refused.file, "case-\(index).age", in: directory)
        let terminal = FakeInput(prompts: [line(Self.passphrase)])
        let result = run(["restore", path], store: target, input: terminal)
        try expectRefused(result, 1, "\(path): \(refused.reason)", writingNothingTo: target)
        let piped = standardInput()
        #expect(run(["restore", path], store: target, input: piped).code == 1)
        #expect(terminal.prompts == 0 && terminal.reads == 0 && piped.prompts == 0 && piped.reads == 0)
      }

      var damaged = file
      damaged[damaged.count - 1] ^= 1
      let path = try write(damaged, "damaged.age", in: directory)
      let input = standardInput()
      let result = run(["restore", path], store: target, input: input)
      try expectRefused(
        result, 1, "\(path): it was changed or cut short after it was written", writingNothingTo: target)
      #expect(input.reads == 1)
    }
  }

  @Test func exitsWithOneAndWritesNothingForADocumentThatIsNoBackup() throws {
    let noBackup = "it is no backup of keystow's"
    let name = "a is in it twice"
    let cases: [(text: String, reason: String)] = [
      ("not-a-real-token-1", noBackup), ("", noBackup),
      (#"{"format":2,"items":[]}"#, "it is a backup in a format that this version cannot read"),
      (document(entry("a", exposure: "protected")), "a is protected, and has a value that is not sealed"),
      (document(entry("a", exposure: "reveal")), "the exposure of a is not one that this version knows"),
      (document(entry("a b")), "item 1 has no name that an item may have"),
      (document(entry("a"), entry("b", value: "")), "the value of b is not one that an item may hold"),
      (document(entry("a"), entry("a", value: "not-a-real-token-2")), name),
      (document(entry("a", fields: #"{"type":"nonsense"}"#)), "a field of a is not one that an item may have"),
    ]
    try sandbox { _, target, directory in
      let openings = StoreOpenings()
      for refused in cases {
        let path = try write(Array(refused.text.utf8), in: directory)
        let result = run(["restore", path], store: target, input: FakeInput(), openings: openings)
        try expectRefused(result, 1, "\(path): \(refused.reason)", writingNothingTo: target)
      }
      #expect(openings.value == 0)
    }
  }

  @Test func exitsWithFourOrOneForAFileThatCannotBeRead() throws {
    try sandbox { _, target, directory in
      let openings = StoreOpenings()
      let missing = directory.appendingPathComponent("missing").path
      try expectRefused(
        run(["restore", missing], store: target, openings: openings), 4, "\(missing): no such file",
        writingNothingTo: target)

      let large = try write([], "large", in: directory)
      let handle = try FileHandle(forWritingTo: URL(fileURLWithPath: large))
      try handle.truncate(atOffset: UInt64(BackupDocument.maximumFileSize + 1))
      try handle.close()
      try expectRefused(
        run(["restore", large], store: target, openings: openings), 1,
        "\(large): the file is larger than \(BackupDocument.maximumFileSize) bytes", writingNothingTo: target)
      #expect(run(["restore", directory.path], store: target, openings: openings).code == 1)
      #expect(openings.value == 0)
    }
  }

  @Test func writesNothingWhenANameIsTakenAndNamesEveryOne() throws {
    try sandbox { _, target, directory in
      set("a", "not-a-real-token-1", ["--exposure", "explicit"], in: target)
      set("b", "not-a-real-token-2", in: target)
      let before = try held(in: target)
      let path = try write(Array(document(entry("a"), entry("b"), entry("c")).utf8), in: directory)
      let result = run(["restore", path], store: target)
      #expect(result.code == 5 && result.output.isEmpty)
      #expect(result.error == "keystow: a: the item exists already\nkeystow: b: the item exists already\n")
      #expect(try held(in: target) == before)
      expectNoSecret(in: result)
    }
  }

  @Test func replacesTheValueExposureAndFieldsOfAnItemThatExists() throws {
    try sandbox { _, target, directory in
      set("acme/web", "not-a-real-token-1", ["note=old", "type=token", "--exposure", "explicit"], in: target)
      set("other", "not-a-real-token-2", ["note=kept"], in: target)
      let kept = try held(in: target).filter { $0.name == "other" }
      let fields = #"{"region":"eu","account":{"ref":"other"}}"#
      let path = try write(
        Array(
          document(
            entry("acme/web", value: "not-a-real-token-3", fields: fields), entry("new", value: "not-a-real-token-4")
          ).utf8),
        in: directory)
      let result = run(["restore", path, "--replace"], store: target)
      #expect(result.code == 0 && result.output.isEmpty && result.error == "keystow: restored 2 items from \(path)\n")
      let expected = ItemDocument(
        exposure: .inject,
        fields: [try FieldKey("region"): .text("eu"), try FieldKey("account"): .reference(try ItemName("other"))])
      let now = try held(in: target)
      #expect(now.map(\.name) == ["acme/web", "new", "other"])
      #expect(
        now[0] == Held(name: "acme/web", value: try SecretValue(Array("not-a-real-token-3".utf8)), document: expected))
      #expect(now[1].document == ItemDocument(exposure: .inject) && now[2] == kept[0])
      expectNoSecret(in: result)
    }
  }

  @Test func refusesToReplaceAnItemItCannotChangeBeforeWritingAnything() throws {
    try sandbox { _, target, directory in
      set("x", "not-a-real-token-1", in: target)
      try target.addItemOfALaterFormat("b")
      let b = try ItemName("b")
      let path = try write(Array(document(entry("a"), entry("b")).utf8), in: directory)
      let later = run(["restore", path, "--replace"], store: target)
      #expect(later.code == 7 && later.output.isEmpty)
      #expect(later.error == "keystow: \(KeystowError.unreadable(b).message)\n")
      #expect(try held(in: target).map(\.name) == ["b", "x"])

      expectNoSecret(in: later)
    }
  }

  /// Writes the document of a backup of `source` to `directory`, as `backup --plaintext` writes one: every item as
  /// the store keeps it, and the store's record of its keys. Returns its path.
  private func backup(of source: TestStore, in directory: URL) throws -> String {
    let store = try source.open()
    let entries = try store.items().map { (item: $0, value: try store.reveal($0.name).value) }
    return try write(BackupDocument.encode(entries, protection: try store.protectionRecord()), in: directory)
  }

  /// Sets the tier of `source` up with `keys`, stores a protected item and one that is not, and writes a backup of
  /// the store to `directory`. Returns the backup's path and the store's recovery key.
  private func protectedBackup(of source: TestStore, keys: SoftwareMacKeys, in directory: URL) throws
    -> (path: String, recovery: RecoveryKey)
  {
    let recovery = try setUpTier(of: source, keys: keys)
    let phrase = FakeInput(standardInput: Array("not-a-real-token-phrase".utf8))
    let arguments = ["set", "keys/PHRASE", "type=mnemonic-phrase", "--exposure", "protected"]
    #expect(run(arguments, store: source, input: phrase, keys: keys).code == 0)
    set("acme/TOKEN", "not-a-real-token-1", in: source)
    return (try backup(of: source, in: directory), recovery)
  }

  /// A terminal whose owner types `key`.
  private func typing(_ key: RecoveryKey) -> FakeInput {
    FakeInput(terminal: [.answer(line(key.text))])
  }

  @Test func restoresProtectedItemsAndTheRecordOfTheKeysOnTheMacThatMadeTheBackup() throws {
    try sandbox { source, target, directory in
      let keys = SoftwareMacKeys()
      let backup = try protectedBackup(of: source, keys: keys, in: directory)
      let result = run(["restore", backup.path], store: target, keys: keys)
      #expect(result.code == 0 && result.output.isEmpty)
      #expect(result.error == "keystow: restored 2 items from \(backup.path)\n")
      #expect(keys.reasons.isEmpty)
      expectNoSecret(in: result)
      // The store took the backup's record, and holds the protected item as the backup does: sealed.
      #expect(try target.open().protectionRecord() == (try source.open().protectionRecord()))
      let name = try ItemName("keys/PHRASE")
      #expect(try target.open().reveal(name) == (try source.open().reveal(name)))
      // Touch ID alone reads it there.
      #expect(run(["get", "keys/PHRASE"], store: target, keys: keys).output == "not-a-real-token-phrase")
      #expect(run(["check"], store: target, keys: keys).code == 0)
    }
  }

  @Test func restoresProtectedItemsFromABackupThatAPassphraseOpens() throws {
    try sandbox { source, target, directory in
      let keys = SoftwareMacKeys()
      _ = try protectedBackup(of: source, keys: keys, in: directory)
      let path = directory.appendingPathComponent("backup.age").path
      #expect(run(["backup", path], store: source, input: standardInput(), keys: keys).code == 0)
      #expect(run(["restore", path], store: target, input: standardInput(), keys: keys).code == 0)
      #expect(keys.reasons.isEmpty)
      #expect(run(["get", "keys/PHRASE"], store: target, keys: keys).output == "not-a-real-token-phrase")
    }
  }

  @Test func namesRecoveryOnAMacWhoseKeysDoNotOpenWhatItRestored() throws {
    try sandbox { source, target, directory in
      let backup = try protectedBackup(of: source, keys: SoftwareMacKeys(), in: directory)
      let here = SoftwareMacKeys(mac: 2)
      let result = run(["restore", backup.path], store: target, keys: here)
      #expect(result.code == 0 && result.output.isEmpty)
      #expect(
        result.error == """
          keystow: restored 2 items from \(backup.path)
          keystow: this Mac's keys do not open 1 protected item of the backup: \
          keystow recover makes keys for this Mac, with the recovery key

          """)
      #expect(run(["get", "keys/PHRASE"], store: target, keys: here).code == 7)
      #expect(run(["get", "acme/TOKEN"], store: target, keys: here).output == "not-a-real-token-1")
      // The recovery key alone makes the item this Mac's to read.
      #expect(run(["recover"], store: target, input: typing(backup.recovery), keys: here).code == 0)
      #expect(run(["get", "keys/PHRASE"], store: target, keys: here).output == "not-a-real-token-phrase")
      #expect(here.reasons == ["read the protected item keys/PHRASE"])
    }
  }

  @Test func refusesProtectedItemsOfAnotherRecoveryKeyBeforeWritingAnything() throws {
    try sandbox { source, target, directory in
      let keys = SoftwareMacKeys()
      let backup = try protectedBackup(of: source, keys: keys, in: directory)
      // The store has a tier of its own, with a recovery key of its own.
      try setUpTier(of: target, keys: keys)
      set("x", "not-a-real-token-9", in: target)
      let before = try held(in: target)
      let record = try target.open().protectionRecord()

      let result = run(["restore", backup.path], store: target, keys: keys)
      #expect(result.code == 7 && result.output.isEmpty)
      #expect(result.error.contains("keystow rekey --existing"))
      #expect(try held(in: target) == before)
      #expect(try target.open().protectionRecord() == record)
      expectNoSecret(in: result)

      // Given the backup's recovery key, the store takes the items and keeps its own keys, which do not open them.
      #expect(run(["rekey", "--existing"], store: target, input: typing(backup.recovery), keys: keys).code == 0)
      let own = try #require(try target.open().protectionRecord())
      let again = run(["restore", backup.path], store: target, keys: keys)
      #expect(again.code == 0 && again.error.contains("keystow recover"))
      #expect(try target.open().protectionRecord() == own)
      #expect(try held(in: target).map(\.name) == ["acme/TOKEN", "keys/PHRASE", "x"])
    }
  }

  @Test func takesABackupWithNoProtectedItemWhateverItsRecoveryKey() throws {
    try sandbox { source, target, directory in
      let keys = SoftwareMacKeys()
      try setUpTier(of: source, keys: keys)
      set("a", "not-a-real-token-1", in: source)
      let path = try backup(of: source, in: directory)
      // A store with a record of its own keeps it.
      try setUpTier(of: target, keys: keys)
      let record = try target.open().protectionRecord()
      #expect(run(["restore", path], store: target, keys: keys).code == 0)
      #expect(try target.open().protectionRecord() == record)
    }
  }

  @Test func replacesAProtectedItemWithTheBackupsAndOpensNothing() throws {
    try sandbox { _, target, directory in
      let keys = SoftwareMacKeys()
      try setUpTier(of: target, keys: keys)
      let phrase = FakeInput(standardInput: Array("not-a-real-token-1".utf8))
      #expect(run(["set", "b", "--exposure", "protected"], store: target, input: phrase, keys: keys).code == 0)
      let path = try write(Array(document(entry("a"), entry("b", value: "not-a-real-token-2")).utf8), in: directory)
      let result = run(["restore", path, "--replace"], store: target, keys: keys)
      #expect(result.code == 0 && result.error == "keystow: restored 2 items from \(path)\n")
      #expect(keys.reasons.isEmpty)
      let now = try held(in: target)
      #expect(now.map(\.name) == ["a", "b"])
      #expect(
        now[1]
          == Held(
            name: "b", value: try SecretValue(Array("not-a-real-token-2".utf8)),
            document: ItemDocument(exposure: .inject)))
      expectNoSecret(in: result)
    }
  }

  @Test func warnsAboutAReferenceToAnItemThatExistsNowhereAndOnlyThat() throws {
    try sandbox { _, target, directory in
      set("held", "not-a-real-token-1", in: target)
      let fields = #"{"ghost":{"ref":"missing/item"},"account":{"ref":"b"},"owner":{"ref":"held"}}"#
      let path = try write(Array(document(entry("a", fields: fields), entry("b")).utf8), in: directory)
      let result = run(["restore", path], store: target)
      #expect(result.code == 0 && result.output.isEmpty)
      #expect(
        result.error == """
          keystow: warning: a: field ghost refers to missing/item, which does not exist
          keystow: restored 2 items from \(path)

          """)
      #expect(try held(in: target).map(\.name) == ["a", "b", "held"])
      expectNoSecret(in: result)
    }
  }

  @Test func saysSoWhenTheBackupHoldsNoItemAndDoesNotOpenTheStore() throws {
    try sandbox { _, target, directory in
      let openings = StoreOpenings()
      let path = try write(Array(#"{"format":1,"items":[],"other":true}"#.utf8), in: directory)
      let result = run(["restore", path], store: target, openings: openings)
      #expect(result.code == 0 && result.output.isEmpty && result.error == "keystow: \(path): no item to restore\n")
      #expect(openings.value == 0)
    }
  }

  @Test func isNotRefusedUnderNoReveal() throws {
    try sandbox { _, target, directory in
      let path = try write(Array(document(entry("a")).utf8), in: directory)
      #expect(run(["restore", path], store: target, environment: ["KEYSTOW_NO_REVEAL": "1"]).code == 0)
      #expect(try held(in: target).map(\.name) == ["a"])
    }
  }

  @Test func readsARelativeFileFromTheWorkingDirectoryAndNamesItByItsAbsolutePath() throws {
    try sandbox { _, target, directory in
      let path = try write(Array(document(entry("a")).utf8), in: directory)
      let result = run(["restore", "backup.json"], store: target, workingDirectory: directory.path)
      #expect(result.code == 0 && result.error == "keystow: restored 1 item from \(path)\n")
    }
  }

  @Test func exitsWithTwoWithoutAFile() {
    let result = run(["restore"])
    #expect(result.code == 2 && result.output.isEmpty)
  }
}
