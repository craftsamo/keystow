import Foundation
import KeystowCore
import KeystowTestSupport
import Testing

/// `keystow export` in a repository of its own, with a home, a store and a declaration that a test makes. Every
/// directory, store and keychain here is a throwaway one, and every value is plainly fake.
@Suite struct ExportTests {
  private let fake = "not-a-real-value-1"

  /// A directory that holds a home and a repository, and a store that the configuration names.
  private final class Setup {
    let directory: String
    let store: TestStore
    var home: String { directory + "/home" }
    var repo: String { directory + "/repo" }
    var declaration: String { repo + "/keystow.toml" }

    init(directory: String, store: TestStore) throws {
      self.directory = directory
      self.store = store
      try FileManager.default.createDirectory(atPath: repo + "/.git", withIntermediateDirectories: true)
      try FileManager.default.createDirectory(atPath: home, withIntermediateDirectories: true)
      try configure("store = \"\(store.path)\"\n")
    }

    func write(_ text: String, to path: String) throws {
      try FileManager.default.createDirectory(
        atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
      try Data(text.utf8).write(to: URL(fileURLWithPath: path))
    }

    func configure(_ text: String) throws { try write(text, to: home + "/.config/keystow/config.toml") }

    /// Writes the repository's declaration, and allows it unless `allowed` is false.
    func declare(_ text: String, allowed: Bool = true) throws {
      try write(text, to: declaration)
      guard allowed, let resolved = Paths.resolved(declaration) else { return }
      try AllowedDeclarations(directory: home + "/.local/share/keystow/allowed")
        .allow(path: resolved, content: Array(text.utf8))
    }

    func add(_ name: String, _ text: String, exposure: Exposure = .inject) throws {
      try store.open().add(
        ItemName(name), value: SecretValue(Array(text.utf8)), document: ItemDocument(exposure: exposure))
    }

    /// Runs `keystow export` with `arguments` after it, in `directory`, which is the repository by default.
    func export(
      _ arguments: [String] = [], _ environment: [String: String] = [:], in directory: String? = nil,
      readingTheStore: Bool = true
    ) -> Run {
      runFinding(
        ["export"] + arguments, environment: ["HOME": home].merging(environment) { $1 }, home: home,
        workingDirectory: directory ?? repo, store: readingTheStore ? store : nil)
    }
  }

  private func exporting(_ body: (Setup) throws -> Void) throws {
    try withTestStore { store throws in
      try withTemporaryDirectory { directory throws in try body(Setup(directory: directory.path, store: store)) }
    }
  }

  /// Checks that standard error holds no fake value.
  private func expectNoValue(_ result: Run) {
    #expect(!result.error.contains("not-a-real-value"))
  }

  private let variantDeclaration = """
    [secrets]
    TOKEN = "acme/base"
    [settings]
    WHERE = "base"
    [variants.production.secrets]
    TOKEN = "acme/production"
    [variants.production.settings]
    WHERE = "production"

    """

  @Test func printsExportLinesInOrderOfName() throws {
    try exporting { setup in
      try setup.add("acme/token", fake)
      try setup.declare("[secrets]\nB_TOKEN = \"acme/token\"\n[settings]\nA_SET = \"plain\"\n")
      let result = setup.export()
      #expect(result.code == 0)
      #expect(result.output == "export A_SET='plain'\nexport B_TOKEN='\(fake)'\n")
      #expect(result.error.isEmpty)
    }
  }

  @Test func quotesAValueAsAShellDoes() throws {
    try exporting { setup in
      try setup.add("acme/odd", "it's\nnot-a-real-value-3")
      try setup.declare("[secrets]\nODD = \"acme/odd\"\n[settings]\nTEXT = \"it's\"\n")
      let result = setup.export()
      #expect(result.output == "export ODD='it'\\''s\nnot-a-real-value-3'\nexport TEXT='it'\\''s'\n")
    }
  }

  /// What `shell` holds in the variable ODD once it evaluated `script`, as `eval "$(keystow export)"` does.
  private func read(_ script: String, by shell: String) throws -> [UInt8] {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: shell)
    process.arguments = ["-c", "eval \"$1\"; printf %s \"$ODD\"", "shell", script]
    process.environment = [:]
    let output = Pipe()
    process.standardOutput = output
    process.standardError = FileHandle.nullDevice
    try process.run()
    let read = output.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return Array(read)
  }

  @Test(
    arguments: [
      "it's", "'", "''", "'\\''", "\u{301}'", "'\u{301}", "a'\u{200D}b'\u{FE0F}", "'\u{301}; echo more; '\u{301}",
    ], ["/bin/sh", "/bin/zsh"])
  func aShellReadsBackEachValueAsItIs(value: String, shell: String) throws {
    try exporting { setup in
      try setup.add("acme/odd", value)
      try setup.declare("[secrets]\nODD = \"acme/odd\"\n")
      #expect(try read(setup.export().output, by: shell) == Array(value.utf8))
    }
  }

  @Test func printsAJSONDocument() throws {
    try exporting { setup in
      try setup.add("acme/token", fake)
      try setup.declare("[secrets]\nTOKEN = \"acme/token\"\n[settings]\nA_SET = \"it's\"\n")
      let result = setup.export(["--json"])
      let object = try #require(JSONSerialization.jsonObject(with: Data(result.output.utf8)) as? [String: Any])
      #expect(result.code == 0 && result.error.isEmpty)
      #expect(object["format"] as? Int == 1)
      #expect(object["variables"] as? [String: String] == ["TOKEN": fake, "A_SET": "it's"])
    }
  }

  @Test func printsNothingOrAnEmptyDocumentWhenThereIsNothingToPrint() throws {
    try exporting { setup in
      try setup.declare("[settings]\nHELD = \"x\"\n")
      let plain = setup.export([], ["HELD": ""])
      #expect(plain.code == 0 && plain.output.isEmpty && plain.error.isEmpty)
      let json = setup.export(["--json"], ["HELD": ""])
      #expect(json.output == "{\"format\":1,\"variables\":{}}\n")
    }
  }

  @Test func printsAVariableThoughAnEntryOnlyLooksLikeItsName() throws {
    try exporting { setup in
      try setup.declare("[settings]\nTOKEN = \"x\"\n")
      let result = setup.export([], [lookalike(of: "TOKEN"): ""])
      #expect(result.code == 0)
      #expect(result.output == "export TOKEN='x'\n")
      #expect(result.error.isEmpty)
    }
  }

  @Test func printsAFoldersItemsAndNamesWhatCannotBeSupplied() throws {
    try exporting { setup in
      try setup.add("acme/web/B", fake)
      try setup.add("acme/web/A", fake)
      try setup.add("acme/web/deep/C", fake)
      try setup.add("acme/web/PRIVATE", fake, exposure: .explicit)
      try setup.add("acme/explicit", fake, exposure: .explicit)
      try setup.declare("folders = [\"acme/web/\"]\n[secrets]\nEXP = \"acme/explicit\"\n")
      let result = setup.export()
      #expect(result.code == 0)
      #expect(result.output == "export A='\(fake)'\nexport B='\(fake)'\n")
      #expect(result.error == "keystow: not supplied: EXP\n")
    }
  }

  @Test func leavesOutAVariableTheEnvironmentOrADotenvFileHolds() throws {
    try exporting { setup in
      try setup.declare(
        "[secrets]\nFROM_ENV = \"acme/missing\"\nFROM_DOTENV = \"acme/missing\"\n[settings]\nKEPT = \"x\"\n")
      try setup.write("FROM_DOTENV=1\n", to: setup.repo + "/.env")
      let result = setup.export([], ["FROM_ENV": ""])
      #expect(result.output == "export KEPT='x'\n")
      #expect(result.error.isEmpty)
    }
  }

  @Test func printsNothingOutsideARepositoryOrWithoutAUsableDeclaration() throws {
    try exporting { setup in
      try setup.declare("[settings]\nA = \"a\"\n")
      let outside = setup.export(in: setup.home)
      #expect(outside.code == 0 && outside.output.isEmpty && outside.error.isEmpty)

      try FileManager.default.removeItem(atPath: setup.declaration)
      let none = setup.export()
      #expect(none.code == 0 && none.output.isEmpty && none.error.isEmpty)

      try setup.declare("[settings]\nA = \"b\"\n", allowed: false)
      let notAllowed = setup.export()
      #expect(notAllowed.code == 0 && notAllowed.output.isEmpty)
      #expect(
        notAllowed.error
          == "keystow: \(setup.declaration) is not allowed, so it is left out; run keystow allow to allow it\n")

      try FileManager.default.removeItem(atPath: setup.declaration)
      try FileManager.default.createDirectory(atPath: setup.declaration, withIntermediateDirectories: false)
      let unreadable = setup.export()
      #expect(unreadable.code == 0 && unreadable.output.isEmpty)
      #expect(unreadable.error == "keystow: \(setup.declaration) cannot be read, so it is left out\n")
    }
  }

  @Test func failsForADeclarationThatBreaksARuleAndForAConfigurationThatCannotBeRead() throws {
    try exporting { setup in
      try setup.declare("[settings]\nA = true\n")
      let broken = setup.export()
      #expect(broken.code == 1 && broken.output.isEmpty)
      #expect(broken.error == "keystow: \(setup.declaration): line 2: a setting is a value written as a string\n")

      try setup.configure("bogus = \"x\"\n")
      let file = setup.home + "/.config/keystow/config.toml"
      for directory in [setup.repo, setup.home] {
        let result = setup.export(in: directory)
        #expect(result.code == 1 && result.output.isEmpty)
        #expect(result.error == "keystow: \(file): line 1: a key that is not known here\n")
      }
    }
  }

  @Test func refusesWhileNoRevealIsSetBeforeReadingAnything() throws {
    try exporting { setup in
      try setup.add("acme/token", fake)
      try setup.declare("[secrets]\nTOKEN = \"acme/token\"\n")
      let reason = "keystow: values are not revealed while KEYSTOW_NO_REVEAL is set\n"
      let refused = setup.export([], [KeystowVariable.noReveal: "1"])
      #expect(refused.code == 8 && refused.output.isEmpty && refused.error == reason)

      try setup.configure("bogus = \"x\"\n")
      let unreadable = setup.export(["--json"], [KeystowVariable.noReveal: "1"])
      #expect(unreadable.code == 8 && unreadable.output.isEmpty && unreadable.error == reason)
    }
  }

  @Test func appliesTheVariantThatIsAskedFor() throws {
    try exporting { setup in
      try setup.add("acme/base", fake)
      try setup.add("acme/production", "not-a-real-value-2")
      try setup.declare(variantDeclaration)
      let production = setup.export([], [KeystowVariable.variant: "production"])
      #expect(production.code == 0)
      #expect(production.output == "export TOKEN='not-a-real-value-2'\nexport WHERE='production'\n")
      #expect(production.error == "keystow: variant production\n")
      let base = setup.export()
      #expect(base.output == "export TOKEN='\(fake)'\nexport WHERE='base'\n")
      #expect(base.error.isEmpty)
    }
  }

  @Test func refusesAVariantItCannotApply() throws {
    try exporting { setup in
      try setup.add("acme/base", fake)
      try setup.declare(variantDeclaration)
      let lacking = setup.export([], [KeystowVariable.variant: "staging"])
      #expect(lacking.code == 4 && lacking.output.isEmpty)
      #expect(lacking.error == "keystow: the repository's declaration has no variant staging\n")

      let noName = setup.export([], [KeystowVariable.variant: "not a real token"])
      #expect(noName.code == 4 && noName.output.isEmpty)
      #expect(noName.error == "keystow: KEYSTOW_VARIANT does not hold a variant's name\n")
      #expect(!noName.error.contains("not a real token"))
    }
  }

  @Test func printsNothingForAnEmptyDeclarationWhateverVariantIsAsked() throws {
    try exporting { setup in
      try setup.declare("")
      let result = setup.export([], [KeystowVariable.variant: "production"])
      #expect(result.code == 0 && result.output.isEmpty && result.error.isEmpty)
    }
  }

  @Test func keepsToTheVariantOfTheLaunchItRunsInside() throws {
    try exporting { setup in
      try setup.add("acme/base", fake)
      try setup.add("acme/production", "not-a-real-value-2")
      try setup.declare(variantDeclaration)
      let inside = setup.export([], [KeystowVariable.launch: "production"])
      #expect(inside.output == "export TOKEN='not-a-real-value-2'\nexport WHERE='production'\n")
      #expect(inside.error.isEmpty)
      let again = setup.export([], [KeystowVariable.launch: "production", KeystowVariable.variant: "production"])
      #expect(again.output == inside.output && again.error.isEmpty)

      let another = setup.export([], [KeystowVariable.launch: "production", KeystowVariable.variant: "test"])
      #expect(another.code == 8 && another.output.isEmpty)
      #expect(
        another.error
          == "keystow: inside a launch, KEYSTOW_VARIANT asks for another variant than the launch's\n")

      let none = setup.export([], [KeystowVariable.launch: ""])
      #expect(none.output == "export TOKEN='\(fake)'\nexport WHERE='base'\n")
      #expect(none.error.isEmpty)
    }
  }

  @Test func printsWhatTheRepositoryMapsForAVariableThatACommandOutsideRepositoriesPassed() throws {
    try exporting { setup in
      try setup.add("acme/token", fake)
      try setup.declare("[secrets]\nTOKEN = \"acme/token\"\n[settings]\nWHERE = \"repository\"\n")
      let passed = [KeystowVariable.passed: "OWN:TOKEN:WHERE", "TOKEN": "outer", "WHERE": "outer", "OWN": "outer"]
      let result = setup.export([], passed)
      #expect(result.code == 0)
      #expect(result.output == "export TOKEN='\(fake)'\nexport WHERE='repository'\n")
      #expect(result.error.isEmpty)
      let held = setup.export([], ["TOKEN": "mine", "WHERE": "mine", KeystowVariable.passed: "OWN"])
      #expect(held.code == 0 && held.output.isEmpty)
    }
  }

  @Test func leavesOutAPassedVariableThatADotenvFileNames() throws {
    try exporting { setup in
      try setup.add("acme/token", fake)
      try setup.declare("[secrets]\nTOKEN = \"acme/token\"\n[settings]\nWHERE = \"repository\"\n")
      try setup.write("TOKEN=1\n", to: setup.repo + "/.env")
      let passed = [KeystowVariable.passed: "TOKEN:WHERE", "TOKEN": "outer", "WHERE": "outer"]
      let result = setup.export([], passed)
      #expect(result.output == "export WHERE='repository'\n")
    }
  }

  @Test func takesAndAnnouncesTheVariantInsideACommandOutsideRepositories() throws {
    try exporting { setup in
      try setup.add("acme/base", fake)
      try setup.add("acme/production", "not-a-real-value-2")
      try setup.declare(variantDeclaration)
      let passed = [
        KeystowVariable.passed: "TOKEN:WHERE", "TOKEN": "outer", "WHERE": "outer",
        KeystowVariable.variant: "production",
      ]
      let result = setup.export([], passed)
      #expect(result.output == "export TOKEN='not-a-real-value-2'\nexport WHERE='production'\n")
      #expect(result.error == "keystow: variant production\n")
    }
  }

  @Test func replacesNothingInsideALaunchWhateverKeystowPassedNames() throws {
    try exporting { setup in
      try setup.add("acme/token", fake)
      try setup.declare("[secrets]\nTOKEN = \"acme/token\"\n[settings]\nWHERE = \"repository\"\n")
      let inside = [
        KeystowVariable.passed: "TOKEN:WHERE", KeystowVariable.launch: "", "TOKEN": "outer", "WHERE": "outer",
      ]
      let result = setup.export([], inside)
      #expect(result.code == 0 && result.output.isEmpty && result.error.isEmpty)
    }
  }

  @Test func printsNothingWhenARequiredVariableCannotBeSupplied() throws {
    try exporting { setup in
      try setup.add("acme/explicit", fake, exposure: .explicit)
      try setup.declare(
        "required = [\"NEEDED\", \"HELD\"]\n[secrets]\nNEEDED = \"acme/explicit\"\n[settings]\nA = \"a\"\n")
      let result = setup.export([], ["HELD": "x"])
      #expect(result.code == 10 && result.output.isEmpty)
      #expect(
        result.error
          == "keystow: not supplied: NEEDED\nkeystow: nothing is printed: required and not supplied: NEEDED\n")
      expectNoValue(result)
      let held = setup.export([], ["HELD": "x", "NEEDED": "y"])
      #expect(held.code == 0 && held.output == "export A='a'\n")
    }
  }

  @Test func printsTheSettingsAndNamesTheRestWhenTheStoreCannotBeRead() throws {
    try exporting { setup in
      try setup.add("acme/web/IN_FOLDER", fake)
      try setup.add("acme/token", fake)
      try setup.declare(
        "folders = [\"acme/web/\"]\n[secrets]\nTOKEN = \"acme/token\"\n[settings]\nMODE = \"dev\"\n")
      setup.store.lock()
      let result = setup.export(readingTheStore: false)
      #expect(result.code == 0)
      #expect(result.output == "export MODE='dev'\n")
      #expect(result.error == "keystow: folders that could not be listed: acme/web/\nkeystow: not supplied: TOKEN\n")
      expectNoValue(result)
    }
  }

  @Test func isAUsageErrorWithAnExtraArgument() throws {
    try exporting { setup in
      try setup.declare("[settings]\nA = \"a\"\n")
      let result = setup.export(["extra"])
      #expect(result.code == 2 && result.output.isEmpty)
      expectNoValue(result)
    }
  }
}
