import Testing

@testable import KeystowCore

@Suite struct VariableNameTests {
  @Test(arguments: ["A", "_a", "a1_B", "_", "PATH"])
  func acceptsValidNames(_ name: String) {
    #expect(VariableName.isValid(name))
    #expect(VariableName.mayBeDeclared(name))
  }

  @Test(arguments: ["", "1A", "A-B", "A B", "É", "A=B", "A\u{0}"])
  func refusesInvalidNames(_ name: String) {
    #expect(!VariableName.isValid(name))
    #expect(!VariableName.mayBeDeclared(name))
  }

  @Test(arguments: ["KEYSTOW_X", "KEYSTOW_"])
  func reservesKeystowsOwnPrefix(_ name: String) {
    #expect(VariableName.isValid(name))
    #expect(!VariableName.mayBeDeclared(name))
  }
}

@Suite struct DeclarationTests {
  private let path = "/repo/keystow.toml"
  private let marker = "not-a-real-token"

  private func parse(_ text: String) throws -> Declaration {
    try Declaration.parse(Array(text.utf8), file: path)
  }

  /// The line and reason that reading `text` is refused with, if it is.
  private func refusal(_ text: String) -> (line: Int?, reason: String)? {
    do {
      _ = try parse(text)
      return nil
    } catch KeystowError.unreadableFile(let file, let line, let reason) {
      #expect(file == path)
      return (line, reason)
    } catch {
      Issue.record("not an unreadable file: \(error)")
      return nil
    }
  }

  @Test func readsAnExample() throws {
    let text = """
      folders = ["acme/web/"]
      required = ["DATABASE_URL"]

      [secrets]
      DATABASE_URL = "acme/dev/DATABASE_URL"
      GITHUB_TOKEN = "acme/GITHUB_TOKEN"

      [settings]
      LOG_LEVEL = "debug"

      [variants.production.secrets]
      DATABASE_URL = "acme/prod/DATABASE_URL"
      """
    let expected = Declaration(
      base: Mappings(
        folders: [try Folder("acme/web/")],
        secrets: [
          "DATABASE_URL": try ItemName("acme/dev/DATABASE_URL"), "GITHUB_TOKEN": try ItemName("acme/GITHUB_TOKEN"),
        ],
        settings: ["LOG_LEVEL": "debug"],
        required: ["DATABASE_URL"]),
      variants: ["production": Mappings(secrets: ["DATABASE_URL": try ItemName("acme/prod/DATABASE_URL")])])
    #expect(try parse(text) == expected)
  }

  @Test(arguments: ["", "\n# only a comment\n"])
  func readsAnEmptyFileAsAnEmptyDeclaration(_ text: String) throws {
    #expect(try parse(text) == Declaration())
  }

  @Test func readsKeysThatHoldNothing() throws {
    let declaration = try parse("folders = []\nrequired = []\nsecrets = {}\nsettings = {}\nvariants = {}")
    #expect(declaration == Declaration())
    #expect(try parse("[variants.a]").variants == ["a": Mappings()])
  }

  @Test(arguments: [
    ("\nrequird = [\"A\"]", 2), ("[variants.a]\nx = \"y\"", 2), ("folders = true", 1), ("\nfolders = \"acme/\"", 2),
    ("required = {}", 1), ("secrets = [\"A\"]", 1), ("settings = \"x\"", 1), ("variants = [\"a\"]", 1),
    ("variants.a = \"x\"", 1), ("\n\nfolders = [\"acme\"]", 3), ("folders = [\"acme/\", \"a b/\"]", 1),
    ("required = [\"A\", \"1A\"]", 1), ("required = [\"KEYSTOW_A\"]", 1), ("[secrets]\nA = true", 2),
    ("[secrets]\nA = [\"x\"]", 2), ("[secrets]\nA = \"a b\"", 2), ("[secrets]\nA = \"a/\"", 2),
    ("[secrets]\nA = \"\"", 2), ("[secrets]\nA-B = \"a\"", 2), ("[secrets]\n\n\"1A\" = \"a\"", 3),
    ("[secrets]\nKEYSTOW_A = \"a\"", 2), ("[settings]\nA = true", 2), ("[settings]\nA-B = \"a\"", 2),
    ("[settings]\nKEYSTOW_A = \"a\"", 2), ("[settings]\nA = \"x\\u0000y\"", 2), ("[settings]\nA = \"\\u0000\"", 2),
    ("[secrets]\nA = \"a\"\n[settings]\nB = \"b\"\nA = \"c\"", 5), ("[settings]\nA = \"c\"\n\n[secrets]\nA = \"a\"", 5),
    ("secrets = {A = \"a\"}\nsettings = {A = \"c\"}", 2), ("[variants.\"a b\"]", 1),
    ("[variants.a]\n[variants.\"\"]", 2),
    ("[variants.a.variants.b]", 1), ("[variants.a]\nvariants = {}", 2), ("variants.a = []", 1),
    ("[variants.a.secrets]\nA = \"a\"\n[variants.a.settings]\nA = \"b\"", 4), ("[variants.a.secrets]\nA = \"a b\"", 2),
    ("a = ", 1), ("\n\nfolders = [", 3), ("[a]\n[a]", 2),
  ])
  func refusesAtItsLine(_ text: String, _ line: Int) {
    #expect(refusal(text)?.line == line)
  }

  @Test func refusesWithAFixedReasonForEachKindOfVariableName() throws {
    let invalid = try #require(refusal("[secrets]\nA-B = \"a\""))
    let reserved = try #require(refusal("[secrets]\nKEYSTOW_A = \"a\""))
    #expect(invalid.reason != reserved.reason)
    #expect(reserved.reason.contains("KEYSTOW_"))
  }

  @Test func acceptsAVariantThatOverridesASecretWithASettingAndBack() throws {
    let text = """
      [secrets]
      A = "acme/A"
      [settings]
      B = "b"
      [variants.local.settings]
      A = "a"
      [variants.local.secrets]
      B = "acme/B"
      """
    let declaration = try parse(text)
    #expect(declaration.base.secrets["A"]?.rawValue == "acme/A")
    #expect(declaration.variants["local"]?.settings == ["A": "a"])
    #expect(declaration.variants["local"]?.secrets["B"]?.rawValue == "acme/B")
  }

  @Test func passesOverTheKeysOfItsCallerAtTheTopOnly() throws {
    let top = try TOML.parse(Array("repository = false\nfolders = [\"a/\"]".utf8))
    let declaration = try Declaration.read(top, file: path, otherKeys: ["repository"])
    #expect(declaration.base.folders == [try Folder("a/")])
    let nested = try TOML.parse(Array("[variants.a]\nrepository = false".utf8))
    #expect(throws: KeystowError.unreadableFile(path: path, line: 2, reason: "a key that is not known here")) {
      try Declaration.read(nested, file: path, otherKeys: ["repository"])
    }
    #expect(throws: KeystowError.self) { try Declaration.read(top, file: path) }
  }

  @Test func namesTheTOMLErrorsLine() {
    #expect(refusal("a = 1")?.line == 1)
    #expect(refusal("\n\nb = [\"x\", \"y\"")?.line == 3)
  }

  @Test(arguments: [
    "{marker} = \"x\"", "[secrets]\nA = \"{marker} x\"", "[secrets]\n{marker}-x = \"a\"",
    "[settings]\n{marker}-x = \"a\"", "required = [\"{marker}-x\"]", "folders = [\"{marker} x/\"]",
    "[variants.\"{marker} x\"]", "[settings]\nA = true\n{marker} = 1", "[secrets]\nKEYSTOW_{marker} = \"a\"",
  ])
  func neverRepeatsTheFilesText(_ template: String) {
    let text = template.replacingOccurrences(of: "{marker}", with: marker)
    guard let found = refusal(text) else {
      Issue.record("not refused")
      return
    }
    #expect(!found.reason.contains(marker))
    #expect(!KeystowError.unreadableFile(path: path, line: found.line, reason: found.reason).message.contains(marker))
  }

  @Test(arguments: ["a", "A.b_c-1", "-", "1.0"])
  func acceptsVariantNames(_ name: String) {
    #expect(Declaration.isVariantName(name))
  }

  @Test(arguments: ["", "a b", "a/b", "é", "a=b"])
  func refusesVariantNames(_ name: String) {
    #expect(!Declaration.isVariantName(name))
  }

  @Test func describesAnUnreadableFile() {
    #expect(KeystowError.unreadableFile(path: "/f", line: 3, reason: "why").message == "/f: line 3: why")
    #expect(KeystowError.unreadableFile(path: "/f", line: nil, reason: "why").message == "/f: why")
    #expect(KeystowError.unreadableFile(path: "/f", line: nil, reason: "why").exitCode == 1)
  }
}
