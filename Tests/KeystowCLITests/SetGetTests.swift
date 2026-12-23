import KeystowCore
import KeystowTestSupport
import Testing

@testable import KeystowCLI

/// Every command here runs against a store in a throwaway directory, its password in a throwaway keychain.
@Suite struct SetGetTests {
  private let token = "not-a-real-token"

  private func piped(_ text: String) -> FakeInput { FakeInput(standardInput: Array(text.utf8)) }

  @Test func setStoresAValueAndGetWritesItBackExactly() throws {
    try withTestStore { store in
      let set = run(["set", "acme/TOKEN", "type=token"], store: store, input: piped(token + "\n"))
      #expect(set.code == 0)
      #expect(set.output.isEmpty && set.error.isEmpty)
      let get = run(["get", "acme/TOKEN"], store: store)
      #expect(get.code == 0)
      #expect(get.output == token)
      #expect(get.error.isEmpty)
    }
  }

  @Test func keepsEveryLineOfAValueWithSeveralLines() throws {
    try withTestStore { store in
      let pem = "-----BEGIN KEY-----\nAAAA\n-----END KEY-----\n"
      #expect(run(["set", "keys/ssh", "type=private-key"], store: store, input: piped(pem)).code == 0)
      #expect(run(["get", "keys/ssh"], store: store).output == pem)
    }
  }

  @Test func addsANewlineOnlyOnATerminal() throws {
    try withTestStore { store in
      #expect(run(["set", "a"], store: store, input: piped(token)).code == 0)
      #expect(run(["get", "a"], store: store, outputIsTerminal: true).output == token + "\n")
      #expect(run(["get", "a"], store: store, outputIsTerminal: false).output == token)
    }
  }

  @Test(
    arguments: [
      ("private-key", nil, Exposure.explicit), ("mnemonic-phrase", nil, .explicit), ("token", nil, .inject),
      (nil, nil, .inject), ("private-key", "inject", .inject), ("token", "explicit", .explicit),
    ] as [(String?, String?, Exposure)])
  func givesANewItemTheDefaultExposureOfItsType(_ type: String?, _ exposure: String?, _ expected: Exposure) throws {
    try withTestStore { store in
      var arguments = ["set", "item"]
      if let type { arguments.append("type=\(type)") }
      if let exposure { arguments += ["--exposure", exposure] }
      #expect(run(arguments, store: store, input: piped(token)).code == 0)
      let stored = try store.open().item(try ItemName("item")).document?.exposure
      #expect(stored == expected)
    }
  }

  @Test func refusesAnExistingNameBeforeReadingTheValue() throws {
    try withTestStore { store in
      #expect(run(["set", "a"], store: store, input: piped(token)).code == 0)
      let input = piped("another")
      let again = run(["set", "a"], store: store, input: input)
      #expect(again.code == 5)
      #expect(input.reads == 0)
      #expect(run(["get", "a"], store: store).output == token)
    }
  }

  @Test func replacesTheValueAndKeepsTheFields() throws {
    try withTestStore { store in
      #expect(run(["set", "a", "type=token", "region=eu"], store: store, input: piped(token)).code == 0)
      #expect(run(["set", "a", "--replace", "region=us"], store: store, input: piped("rotated")).code == 0)
      #expect(run(["get", "a"], store: store).output == "rotated")
      let fields = try store.open().item(try ItemName("a")).document?.fields
      #expect(fields == [FieldKey(.type): .text("token"), try FieldKey("region"): .text("us")])
      #expect(run(["set", "b", "--replace"], store: store, input: piped(token)).code == 0)
    }
  }

  @Test(arguments: ["a\nb", "a\n\n", "a\r\n"])
  func keepsAValueWhoseNewlineIsNotItsOnlyOneAtTheEnd(_ text: String) throws {
    try withTestStore { store throws in
      #expect(run(["set", "a"], store: store, input: piped(text)).code == 0)
      #expect(run(["get", "a"], store: store).output == (text == "a\r\n" ? "a\r" : text))
    }
  }

  @Test func neverReadsTheValueWhenItCannotStoreIt() throws {
    try withTestStore { store throws in
      #expect(run(["set", "a"], store: store, input: piped(token)).code == 0)
      try store.addItemOfALaterFormat("later")
      let prompting = FakeInput(prompts: [.line(Array("another".utf8))])
      #expect(run(["set", "a"], store: store, input: prompting).code == 5)
      #expect(prompting.prompts == 0)
      let replacing = piped("another")
      #expect(run(["set", "later", "--replace"], store: store, input: replacing).code == 7)
      #expect(replacing.reads == 0)
      let unavailable = piped("another")
      #expect(run(["set", "b"], input: unavailable).code == 7)
      #expect(unavailable.reads == 0)
    }
  }

  @Test(arguments: ["", "\n", "a\u{0}b"])
  func refusesAValueItCannotStore(_ text: String) throws {
    try withTestStore { store in
      #expect(run(["set", "a"], store: store, input: piped(text)).code == 6)
      #expect(run(["get", "a"], store: store).code == 4)
    }
  }

  @Test func asksOnTheTerminal() throws {
    try withTestStore { store in
      let input = FakeInput(prompts: [.line(Array(token.utf8))])
      #expect(run(["set", "a"], store: store, input: input).code == 0)
      #expect(input.prompts == 1)
      #expect(run(["get", "a"], store: store).output == token)
    }
  }

  @Test func cancelsOrRefusesWhatThePromptCannotTake() throws {
    try withTestStore { store in
      #expect(run(["set", "a"], store: store, input: FakeInput(prompts: [.cancelled])).code == 3)
      #expect(run(["set", "a"], store: store, input: FakeInput(prompts: [.severalLines])).code == 6)
      #expect(run(["get", "a"], store: store).code == 4)
    }
  }

  @Test func refusesALineThatHoldsAControlCharacterAtThePrompt() throws {
    try withTestStore { store in
      let result = run(["set", "a"], store: store, input: FakeInput(prompts: [.controlCharacter]))
      #expect(result.code == 6 && result.output.isEmpty)
      let message: String = """
        keystow: the value came with a control character at the prompt, such as an arrow key adds; \
        a value that holds one comes on standard input

        """
      #expect(result.error == message)
      #expect(run(["get", "a"], store: store).code == 4)
    }
  }

  @Test func warnsAboutAReferenceToAMissingItemOnlyWhenItWritesIt() throws {
    try withTestStore { store in
      let set = run(["set", "a", "--ref", "account=me/email"], store: store, input: piped(token))
      #expect(set.code == 0)
      #expect(set.error.contains("refers to me/email, which does not exist"))
      let replace = run(["set", "a", "--replace", "region=eu"], store: store, input: piped(token))
      #expect(replace.code == 0)
      #expect(replace.error.isEmpty)
    }
  }

  @Test func getRefusesUnderNoRevealBeforeOpeningTheStore() throws {
    try withTestStore { store in
      #expect(run(["set", "a"], store: store, input: piped(token)).code == 0)
      let openings = StoreOpenings()
      let refused = run(["get", "a"], store: store, environment: ["KEYSTOW_NO_REVEAL": "0"], openings: openings)
      #expect(refused.code == 8)
      #expect(refused.output.isEmpty)
      #expect(openings.value == 0)
      #expect(run(["get", "a"], store: store, environment: ["KEYSTOW_NO_REVEAL": ""]).code == 0)
      #expect(run(["get"], environment: ["KEYSTOW_NO_REVEAL": "1"]).code == 2)
      #expect(run(["get", "a b"], environment: ["KEYSTOW_NO_REVEAL": "1"]).code == 2)
      #expect(run(["get", "--help"], environment: ["KEYSTOW_NO_REVEAL": "1"]).code == 0)
    }
  }

  @Test func revealsUnderANameThatOnlyLooksLikeKeystowNoReveal() throws {
    try withTestStore { store in
      #expect(run(["set", "a"], store: store, input: piped(token)).code == 0)
      #expect(run(["get", "a"], store: store, environment: [lookalike(of: KeystowVariable.noReveal): "1"]).code == 0)
    }
  }

  @Test func findsNoItemToGetUnderANameThatNoItemHas() throws {
    try withTestStore { store in
      #expect(run(["set", "a"], store: store, input: piped(token)).code == 0)
      let get = run(["get", "missing"], store: store)
      #expect(get.code == 4)
      #expect(get.output.isEmpty)
    }
  }

  @Test func neverPrintsAValueInAMessage() throws {
    try withTestStore { store in
      let mistaken = run(["set", "db/URL", "postgres://user:\(token)@host/db?sslmode=require"], store: store)
      #expect(mistaken.code == 2)
      #expect(!mistaken.error.contains(token))
      for arguments in [
        ["get", "a", token], ["set", "a", "--exposure"], ["get", "---\(token)"], ["set", "-\(token)"],
      ] {
        let wrong = run(arguments, store: store)
        #expect(wrong.code == 2)
        #expect(!wrong.error.contains(token))
      }
      let set = run(["set", "a", "--ref", "account=me/email"], store: store, input: piped(token))
      #expect(!set.error.contains(token))
    }
  }
}
