import Testing

@testable import KeystowCore

@Suite struct TOMLTests {
  private func parse(_ text: String) throws -> TOMLTable {
    try TOML.parse(Array(text.utf8))
  }

  /// What reading `bytes` as a document refuses, if it does.
  private func refusal(_ bytes: [UInt8]) -> TOMLError? {
    do {
      _ = try TOML.parse(bytes)
      return nil
    } catch {
      return error as? TOMLError
    }
  }

  /// The table written out on one line, without its line numbers, so that a structure reads at a glance.
  private func shape(_ table: TOMLTable) -> String {
    "{" + table.entries.map { "\($0.key): \(shape($0.value))" }.joined(separator: ", ") + "}"
  }

  private func shape(_ value: TOMLValue) -> String {
    switch value {
    case .string(let string): "\"\(string)\""
    case .boolean(let boolean): "\(boolean)"
    case .strings(let strings): "\(strings)"
    case .table(let table): shape(table)
    }
  }

  private func entry(_ table: TOMLTable, _ path: String...) -> TOMLTable.Entry? {
    var current = table
    var found: TOMLTable.Entry?
    for key in path {
      found = current[key]
      guard case .table(let inner)? = found?.value else { return path.last == key ? found : nil }
      current = inner
    }
    return found
  }

  @Test(arguments: [
    ("", "{}"), ("\n  \n# only a comment", "{}"), ("a = \"x\"", "{a: \"x\"}"),
    ("a = \"x\" # c\r\nb = true\r\n\r\n[t]\r\nc = ['d']", "{a: \"x\", b: true, t: {c: [\"d\"]}}"),
    ("[a.b.c]\nd = {e = [\"f\"]}", "{a: {b: {c: {d: {e: [\"f\"]}}}}}"),
    ("[ a . \"b c\" ]\n'd.e' = \"x\"\n\"\" = \"y\"", "{a: {b c: {d.e: \"x\", : \"y\"}}}"),
    ("[commands.\"my tool\"]\nx = \"1\"\n['a.b']\ny = \"2\"", "{commands: {my tool: {x: \"1\"}}, a.b: {y: \"2\"}}"),
    ("[a]\n[a.b]\nx = \"1\"", "{a: {b: {x: \"1\"}}}"),
    ("[a.b]\nx = \"1\"\n[a]\ny = \"2\"", "{a: {b: {x: \"1\"}, y: \"2\"}}"),
    ("[a.b]\n[c]\n[a.d]\n[a]", "{a: {b: {}, d: {}}, c: {}}"), ("a = {b = {}}\nc = \"x\"", "{a: {b: {}}, c: \"x\"}"),
  ])
  func readsDocuments(_ text: String, _ expected: String) throws {
    #expect(shape(try parse(text)) == expected)
  }

  @Test func readsAConfigurationFile() throws {
    let text = """
      store = "~/Library/Application Support/keystow/keystow.keychain-db"

      [commands.terraform]
      folders = ["acme/aws/"]

      [commands.gh]
      repository = false

      [commands.gh.secrets]
      GH_TOKEN = "github/TOKEN"
      """
    let expected =
      #"{store: "~/Library/Application Support/keystow/keystow.keychain-db", commands: "#
      + #"{terraform: {folders: ["acme/aws/"]}, gh: {repository: false, secrets: {GH_TOKEN: "github/TOKEN"}}}}"#
    #expect(shape(try parse(text)) == expected)
  }

  @Test func readsARepositoryFile() throws {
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
    let expected =
      #"{folders: ["acme/web/"], required: ["DATABASE_URL"], "#
      + #"secrets: {DATABASE_URL: "acme/dev/DATABASE_URL", GITHUB_TOKEN: "acme/GITHUB_TOKEN"}, "#
      + #"settings: {LOG_LEVEL: "debug"}, variants: {production: {secrets: {DATABASE_URL: "acme/prod/DATABASE_URL"}}}}"#
    #expect(shape(try parse(text)) == expected)
  }

  @Test(arguments: [
    ("[a]\n[a]", 2, "defined twice"), ("[a.b]\n\n[a.b]", 3, "defined twice"), ("[a]\n[a.b]\n[a]", 3, "defined twice"),
    ("a = \"x\"\n[a]", 2, "holds a value"), ("a = \"x\"\n[a.b]", 2, "holds a value"),
    ("a = true\n[a]", 2, "holds a value"), ("a = [\"x\"]\n[a.b]", 2, "holds a value"),
    ("a = {}\n[a]", 2, "holds a value"), ("a = {}\n[a.b]", 2, "holds a value"),
    ("a = {b = {}}\n[a.b.c]", 2, "holds a value"),
    ("a = \"x\"\na = \"y\"", 2, "given twice"), ("[t]\na = \"x\"\na = \"y\"", 3, "given twice"),
    ("[a.b]\n[a]\nb = \"x\"", 3, "given twice"), ("a = {}\na = {}", 2, "given twice"),
    ("[[a]]", 1, "array of tables"), ("[ [a]]", 1, "key"), ("a.b = \"x\"", 1, "dotted"),
    ("[a]\nb.c = \"x\"", 2, "dotted"),
    ("a = \"x\" b", 1, "something other than a comment"), ("a = \"x\" \"y\"", 1, "something other than a comment"),
    ("[a] b", 1, "something other than a comment"), ("[a] [b]", 1, "something other than a comment"),
    ("\n\na = \"x\"\rb = \"y\"", 3, "control"), ("\r", 1, "control"), ("a = 1", 1, "a value is"),
    ("# c\n# d\u{1}", 2, "control"), ("a = \"x\" # c\u{7F}", 1, "control"), ("[a", 1, "not closed"), ("[]", 1, "key"),
    ("[a..b]", 1, "key"), ("[a.]", 1, "key"), ("a", 1, "`=`"), ("= \"x\"", 1, "key"), ("é = \"x\"", 1, "key"),
    ("a = [\n  \"x\",\n  true,\n]", 3, "only strings"), ("\n[a]\nb = [\n\"x\"\n\"y\"]", 5, "only strings"),
    ("a = \"\"\"x\"\"\"", 1, "several lines"), ("a = 'x\nb = 'y'", 1, "not closed"),
    ("a = \"x\\q\"\nb = 1", 1, "escape"),
  ])
  func refusesWhatItDoesNotRead(_ text: String, _ line: Int, _ reason: String) {
    let error = refusal(Array(text.utf8))
    #expect(error?.line == line)
    #expect(error?.reason.contains(reason) == true)
  }

  @Test func refusesBytesThatAreNotUTF8() {
    #expect(
      refusal([0x61, 0x20, 0x3D, 0x20, 0x22, 0xFF, 0x22]) == TOMLError(line: 1, reason: "the file is not valid UTF-8"))
    #expect(refusal(Array("a = \"x\"\n".utf8) + [0xC3, 0x28])?.line == 2)
  }

  @Test func refusesHeadersNestedTooDeep() {
    let header = "[" + Array(repeating: "a", count: TOMLScanner.maxNesting + 1).joined(separator: ".") + "]"
    #expect(refusal(Array(header.utf8))?.reason.contains("too deep") == true)
  }

  @Test func recordsTheLineOfEachEntry() throws {
    let root = try parse("a = \"x\"\n\n[b.c]\nd = true\n\n[b]\ne = {f = \"y\"}\n[g]")
    #expect(entry(root, "a")?.line == 1)
    #expect(entry(root, "b")?.line == 3)
    #expect(entry(root, "b", "c")?.line == 3)
    #expect(entry(root, "b", "c", "d")?.line == 4)
    #expect(entry(root, "b", "e")?.line == 7)
    #expect(entry(root, "b", "e", "f")?.line == 7)
    #expect(entry(root, "g")?.line == 8)
    #expect(root.entries.map(\.key) == ["a", "b", "g"])
  }

  @Test func recordsTheLineOfAMultiLineArrayFromItsKey() throws {
    let root = try parse("a = [\n\"x\",\n\"y\"\n]\nb = \"z\"")
    #expect(entry(root, "a")?.line == 1)
    #expect(entry(root, "b")?.line == 5)
  }

  @Test(arguments: [
    "not-a-real-token = 1", "a = \"not-a-real-token", "a = not-a-real-token", "a = \"x\" not-a-real-token",
    "[not-a-real-token", "[a]\n[a]\nnot-a-real-token", "not-a-real-token.b = \"x\"", "a = [not-a-real-token]",
    "a = [\"x\" not-a-real-token]", "a = {not-a-real-token}", "a = {b = not-a-real-token}",
    "a = \"\\qnot-a-real-token\"",
    "[[not-a-real-token]]", "\"not-a-real-token", "# not-a-real-token\u{1}", "a = 'not-a-real-token\n'",
    "not-a-real-token",
    "not-a-real-token = \"x\"\nnot-a-real-token = \"y\"", "a = {not-a-real-token = 1}", "é = not-a-real-token",
  ])
  func neverRepeatsTheFilesText(_ text: String) {
    let error = refusal(Array(text.utf8))
    #expect(error != nil)
    #expect(error?.reason.contains("not-a-real-token") == false)
  }
}
