import Foundation
import KeystowCore
import KeystowTestSupport
import Testing

@testable import KeystowCLI

/// Every command here runs against a store in a throwaway directory and reads a dotenv file in another; the values
/// are made up.
@Suite struct ImportTests {
  private let leftDollar = "its value holds a $, which readers of dotenv expand in different ways"

  /// Runs `body` with a throwaway store and a throwaway directory.
  private func sandbox(_ body: (TestStore, URL) throws -> Void) throws {
    try withTestStore { store throws in try withTemporaryDirectory { directory throws in try body(store, directory) } }
  }

  /// Writes `text` to `.env` in `directory` and returns its path.
  private func dotenv(_ text: String, in directory: URL) throws -> String {
    let url = directory.appendingPathComponent(".env")
    try Data(text.utf8).write(to: url)
    return url.path
  }

  private func set(_ name: String, _ arguments: [String] = [], in store: TestStore) {
    let input = FakeInput(standardInput: Array("not-a-real-token".utf8))
    #expect(run(["set", name] + arguments, store: store, input: input).code == 0)
  }

  private func value(_ name: String, in store: TestStore) -> Run { run(["get", name], store: store) }

  @Test(arguments: ["acme/web", "acme/web/"])
  func storesTheVariablesAsTheItemsOfAFolder(folder: String) throws {
    try sandbox { store, directory in
      let path = try dotenv("A=abc123\nB='two words'\nexport C.d-e=\"x\\ny\"\n", in: directory)
      let result = run(["import", path, folder], store: store)
      #expect(result.code == 0 && result.output.isEmpty)
      #expect(result.error == "keystow: stored 3 items in acme/web/\n")
      #expect(value("acme/web/A", in: store).output == "abc123")
      #expect(value("acme/web/B", in: store).output == "two words")
      #expect(value("acme/web/C.d-e", in: store).output == "x\ny")
      let items = try store.open().items()
      #expect(items.map(\.name.rawValue) == ["acme/web/A", "acme/web/B", "acme/web/C.d-e"])
      #expect(items.allSatisfy { $0.document == ItemDocument(exposure: .inject) })
    }
  }

  @Test func readsARelativeFileFromTheWorkingDirectoryAndNamesItByItsAbsolutePath() throws {
    try sandbox { store, directory in
      let path = try dotenv("A=abc123\nB=$x\n", in: directory)
      let result = run(["import", ".env", "f"], store: store, workingDirectory: directory.path)
      #expect(result.code == 6)
      #expect(result.error.hasPrefix("keystow: \(path): line 2: B is left out: "))
      #expect(value("f/A", in: store).output == "abc123")
    }
  }

  // An empty working directory is none, as for a process whose directory was removed.
  @Test func readsNoRelativeFileFromTheRootDirectoryWithoutAWorkingDirectory() throws {
    try sandbox { store, directory in
      let path = try dotenv("A=abc123\n", in: directory)
      let relative = String(path.dropFirst())
      let result = run(["import", relative, "f"], store: store, workingDirectory: "")
      #expect(result.code == 4)
      #expect(result.error.hasPrefix("keystow: \(relative): "))
      #expect(value("f/A", in: store).code == 4)
    }
  }

  @Test func namesTheLinesLeftOutStoresTheRestAndExitsWithSix() throws {
    try sandbox { store, directory in
      let path = try dotenv("A=abc123\nB=$x\nC=\nnot a line\nD='d'\n", in: directory)
      let result = run(["import", path, "f/"], store: store)
      #expect(result.code == 6 && result.output.isEmpty)
      #expect(
        result.error == """
          keystow: \(path): line 2: B is left out: \(leftDollar)
          keystow: \(path): line 3: C is left out: it has no value
          keystow: \(path): line 4 is left out: it is not KEY=value
          keystow: stored 2 items in f/
          keystow: \(path): 2 lines were left out

          """)
      #expect(try store.open().items().map(\.name.rawValue) == ["f/A", "f/D"])
    }
  }

  @Test func noteAnEmptyValueWithoutChangingTheExitCode() throws {
    try sandbox { store, directory in
      let path = try dotenv("A=\nB=1\n", in: directory)
      let result = run(["import", path, "f"], store: store)
      #expect(result.code == 0 && result.output.isEmpty)
      #expect(
        result.error == "keystow: \(path): line 1: A is left out: it has no value\nkeystow: stored 1 item in f/\n")
    }
  }

  @Test func writesNothingWhenANameIsTakenAndNamesEveryOne() throws {
    try sandbox { store, directory in
      set("f/A", in: store)
      set("f/B", in: store)
      let path = try dotenv("A=abc123\nB=abc123\nC=abc123\nD=$x\n", in: directory)
      let result = run(["import", path, "f"], store: store)
      #expect(result.code == 5 && result.output.isEmpty)
      #expect(
        result.error == """
          keystow: \(path): line 4: D is left out: \(leftDollar)
          keystow: f/A: the item exists already
          keystow: f/B: the item exists already

          """)
      #expect(try store.open().items().map(\.name.rawValue) == ["f/A", "f/B"])
      #expect(value("f/A", in: store).output == "not-a-real-token")
    }
  }

  @Test func replacesTheValueKeepsTheFieldsAndAddsTheNewNames() throws {
    try sandbox { store, directory in
      set("f/A", ["type=token", "--exposure", "explicit"], in: store)
      let path = try dotenv("A=abc123\nB=abc123\n", in: directory)
      let result = run(["import", path, "f", "--replace"], store: store)
      #expect(result.code == 0 && result.output.isEmpty)
      #expect(result.error == "keystow: stored 2 items in f/\n")
      #expect(value("f/A", in: store).output == "abc123")
      let a = try store.open().item(try ItemName("f/A")).document
      #expect(a?.exposure == .explicit && a?.type == .token)
      #expect(try store.open().item(try ItemName("f/B")).document == ItemDocument(exposure: .inject))
    }
  }

  @Test func refusesToReplaceAnItemOfALaterFormatBeforeWritingAnything() throws {
    try sandbox { store, directory in
      set("f/X", in: store)
      try store.addItemOfALaterFormat("f/B")
      let path = try dotenv("A=abc123\nB=abc123\n", in: directory)
      let result = run(["import", path, "f", "--replace"], store: store)
      #expect(result.code == 7 && result.output.isEmpty)
      #expect(try store.open().items().map(\.name.rawValue) == ["f/B", "f/X"])
    }
  }

  @Test func sealsTheNewValueOfAProtectedItemAndAsksForNothing() throws {
    try sandbox { store, directory in
      let keys = SoftwareMacKeys()
      try setUpTier(of: store, keys: keys)
      set("f/B", ["type=token", "--exposure", "protected"], in: store)
      set("f/C", in: store)
      let path = try dotenv("A=abc123\nB=not-a-real-secret\nC=abc123\n", in: directory)
      let result = run(["import", path, "f", "--replace"], store: store, keys: keys)
      #expect(result.code == 0 && result.output.isEmpty)
      #expect(result.error == "keystow: stored 3 items in f/\n")
      #expect(keys.reasons.isEmpty)
      // The protected item keeps its document, and what it holds is the new value, sealed.
      let (document, data) = try store.open().reveal(try ItemName("f/B"))
      #expect(document.exposure == .protected && document.type == .token)
      let held = String(decoding: data.data, as: UTF8.self)
      #expect(held.hasPrefix("-----BEGIN AGE ENCRYPTED FILE-----") && !held.contains("not-a-real-secret"))
      #expect(run(["get", "f/B"], store: store, keys: keys).output == "not-a-real-secret")
      #expect(keys.reasons == ["read the protected item f/B"])
      // The others are stored as they are.
      #expect(value("f/A", in: store).output == "abc123")
      #expect(value("f/C", in: store).output == "abc123")
    }
  }

  @Test func refusesToReplaceAProtectedValueThatTheStoreCannotSealBeforeWritingAnything() throws {
    try sandbox { store, directory in
      try setUpTier(of: store, keys: SoftwareMacKeys())
      set("f/B", ["--exposure", "protected"], in: store)
      let before = try store.open().value(of: try ItemName("f/B"))
      let path = try dotenv("A=abc123\nB=abc123\n", in: directory)
      // The store's keys are another Mac's here.
      let elsewhere = run(["import", path, "f", "--replace"], store: store, keys: SoftwareMacKeys(mac: 2))
      #expect(elsewhere.code == 7 && elsewhere.output.isEmpty)
      #expect(elsewhere.error.contains("keystow recover"))
      #expect(try store.open().items().map(\.name.rawValue) == ["f/B"])
      #expect(try store.open().value(of: try ItemName("f/B")) == before)
    }
  }

  @Test func refusesToReplaceAProtectedValueInAStoreWithNoKeysBeforeWritingAnything() throws {
    try sandbox { store, directory in
      try store.open().add(
        try ItemName("f/B"), value: try SecretValue(Array("not-a-real-token".utf8)),
        document: ItemDocument(exposure: .protected))
      let path = try dotenv("A=abc123\nB=abc123\n", in: directory)
      let result = run(["import", path, "f", "--replace"], store: store)
      #expect(result.code == 7 && result.output.isEmpty)
      #expect(result.error.contains("keystow rekey"))
      #expect(try store.open().items().map(\.name.rawValue) == ["f/B"])
    }
  }

  @Test func addsItemsBesideAProtectedOneThatItDoesNotName() throws {
    try sandbox { store, directory in
      try setUpTier(of: store, keys: SoftwareMacKeys())
      set("f/B", ["--exposure", "protected"], in: store)
      let path = try dotenv("A=abc123\n", in: directory)
      // Nothing is sealed, so keys that are another Mac's stop nothing.
      let result = run(["import", path, "f", "--replace"], store: store, keys: SoftwareMacKeys(mac: 2))
      #expect(result.code == 0)
      #expect(value("f/A", in: store).output == "abc123")
    }
  }

  @Test func exitsWithFourForAFileThatDoesNotExist() throws {
    try sandbox { store, directory in
      let path = directory.appendingPathComponent("missing").path
      let result = run(["import", path, "f"], store: store)
      #expect(result.code == 4 && result.output.isEmpty)
      #expect(result.error == "keystow: \(path): no such file\n")
    }
  }

  @Test func exitsWithOneForAFileThatCannotBeRead() throws {
    try sandbox { store, directory in
      let path = try dotenv("", in: directory)
      let openings = StoreOpenings()
      try Data([0x41, 0x3D, 0xFF, 0x0A]).write(to: URL(fileURLWithPath: path))
      let notUTF8 = run(["import", path, "f"], store: store, openings: openings)
      #expect(notUTF8.code == 1 && notUTF8.error == "keystow: \(path): the file is not UTF-8\n")
      try Data(count: (1 << 20) + 1).write(to: URL(fileURLWithPath: path))
      #expect(run(["import", path, "f"], store: store, openings: openings).code == 1)
      #expect(run(["import", directory.path, "f"], store: store, openings: openings).code == 1)
      #expect(openings.value == 0)
    }
  }

  @Test func saysSoWhenNothingIsToBeImportedAndDoesNotOpenTheStore() throws {
    try sandbox { store, directory in
      let openings = StoreOpenings()
      let comments = try dotenv("# a=1\n\n", in: directory)
      let result = run(["import", comments, "f"], store: store, openings: openings)
      #expect(result.code == 0 && result.output.isEmpty)
      #expect(result.error == "keystow: \(comments): no variable to import\n")
      let refused = run(["import", try dotenv("A=$x\nB=\n", in: directory), "f"], store: store, openings: openings)
      #expect(refused.code == 6 && refused.error.hasSuffix(".env: 1 line was left out\n"))
      #expect(openings.value == 0)
    }
  }

  @Test func neverPutsAValueInAMessage() throws {
    let lines = [
      "TAKEN=not-a-real-token-1", "DOLLAR=not-a-real-$token-2", "SLASH=not-a-real\\token-3", "HASH=not-a-real#token-4",
      "COLON: not-a-real-token-5", "TICKS=`not-a-real-token-6`", "AFTER='not-a-real-token-7' not-a-real-token-8",
      "TWICE=not-a-real-token-9", "TWICE=not-a-real-token-10", "UNCLOSED='not-a-real-token-11",
    ]
    try sandbox { store, directory in
      let path = try dotenv(lines.joined(separator: "\n"), in: directory)
      let first = run(["import", path, "f"], store: store)
      let second = run(["import", path, "f"], store: store)
      #expect(first.code == 6 && second.code == 5)
      #expect(first.error.contains("TWICE") && second.error.contains("f/TAKEN"))
      for result in [first, second] {
        #expect(result.output.isEmpty && !result.error.contains("not-a-real"))
      }
    }
  }

  @Test func neitherRepeatsNorStoresAnyPartOfAValueOfSeveralLines() throws {
    let block: [String] = [
      "-----BEGIN NOT A REAL KEY-----", "notARealKeyLineOne", "FAKEnotArealTail0123456789abcdefQ=",
      "-----END NOT A REAL KEY-----",
    ]
    let padded: [String] = [
      "-----BEGIN NOT A REAL CERTIFICATE-----", "notARealCertificateLine", "FAKEnotArealEnd0123456789abcdefQ==",
      "-----END NOT A REAL CERTIFICATE-----",
    ]
    let text = "TICKS=`\(block.joined(separator: "\n"))`\nBARE=\(padded.joined(separator: "\n"))\nGOOD=abc123\n"
    try sandbox { store, directory in
      let result = run(["import", try dotenv(text, in: directory), "f"], store: store)
      let listed = run(["ls"], store: store)
      #expect(result.code == 6 && listed.code == 0)
      #expect(try store.open().items().map(\.name.rawValue) == ["f/GOOD"])
      for part in ["notAReal", "FAKEnot", "NOT A REAL"] {
        #expect(!result.error.contains(part) && !listed.output.contains(part))
      }
    }
  }

  @Test func isNotRefusedUnderNoReveal() throws {
    try sandbox { store, directory in
      let path = try dotenv("A=abc123\n", in: directory)
      #expect(run(["import", path, "f"], store: store, environment: ["KEYSTOW_NO_REVEAL": "1"]).code == 0)
    }
  }

  @Test(arguments: [["import", "a.env", "a//b"], ["import", "a.env", "a b"], ["import", "a.env"], ["import"]])
  func checksTheCommandLineBeforeReadingTheFile(arguments: [String]) {
    let result = run(arguments)
    #expect(result.code == 2 && result.output.isEmpty)
  }
}
