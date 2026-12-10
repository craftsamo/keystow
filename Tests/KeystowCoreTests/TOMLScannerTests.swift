import Testing

@testable import KeystowCore

@Suite struct TOMLScannerTests {
  private func scanner(_ text: String) throws -> TOMLScanner {
    try TOMLScanner(Array(text.utf8))
  }

  private func value(_ text: String) throws -> TOMLValue {
    var scanner = try scanner(text)
    return try scanner.readValue()
  }

  /// What reading `text` as a value refuses, if it does.
  private func refusal(_ text: String) -> TOMLError? {
    do {
      _ = try value(text)
      return nil
    } catch {
      return error as? TOMLError
    }
  }

  private func table(_ pairs: (String, TOMLValue)...) throws -> TOMLValue {
    var table = TOMLTable()
    for (key, value) in pairs { try table.add(key, value, line: 1) }
    return .table(table)
  }

  @Test(arguments: [
    (#""\b\t\n\f\r\"\\""#, "\u{8}\t\n\u{C}\r\"\\"), (#""\u00e9\u00E9""#, "éé"), (#""\U0001F600\u0041""#, "😀A"),
    (#""\U0010FFFF""#, "\u{10FFFF}"), ("\"tab\té😀\"", "tab\té😀"), (#""""#, ""), (#"''"#, ""),
    (#"'C:\path\n\u00e9'"#, #"C:\path\n\u00e9"#), (#"'say "hi"'"#, #"say "hi""#), (#""it's""#, "it's"),
  ])
  func readsStrings(_ text: String, _ expected: String) throws {
    #expect(try value(text) == .string(expected))
  }

  @Test(arguments: [
    (#""\ud800""#, "escape"), (#""\U00110000""#, "escape"), (#""\q""#, "escape"), (#""\u12""#, "escape"),
    (#""\U0000004""#, "escape"), (#""abc"#, "closed"), ("\"abc\n\"", "closed"), ("'abc", "closed"),
    (#""abc\"#, "closed"),
    ("\"a\u{1}b\"", "control"), ("\"a\u{7F}b\"", "control"), ("'a\u{0}b'", "control"), ("\"a\rb\"", "control"),
    (#""""abc""""#, "several lines"), ("'''abc'''", "several lines"),
  ])
  func refusesMalformedStrings(_ text: String, _ reason: String) {
    #expect(refusal(text)?.reason.contains(reason) == true)
  }

  @Test(arguments: [("true", true), ("false", false), ("true # c", true), ("false\t", false), ("true\r\n", true)])
  func readsBooleans(_ text: String, _ expected: Bool) throws {
    #expect(try value(text) == .boolean(expected))
  }

  @Test(arguments: [
    "True", "FALSE", "truex", "tru", "1", "1.5", "2026-01-01", "07:32:00", "inf", "nan", "bare", "", "-",
  ])
  func refusesEverythingElseAsAValue(_ text: String) {
    #expect(refusal(text)?.reason.contains("a value is") == true)
  }

  @Test func readsArrays() throws {
    #expect(try value("[]") == .strings([]))
    #expect(try value(#"["a"]"#) == .strings(["a"]))
    #expect(try value(#"["a", 'b' ,"c"]"#) == .strings(["a", "b", "c"]))
    #expect(try value(#"["a",]"#) == .strings(["a"]))
    #expect(try value("[\n  # first\n  \"a\", # one\n\n  'b'\n  # last\n]") == .strings(["a", "b"]))
  }

  @Test(arguments: [
    ("[true]", "only strings"), ("[1]", "only strings"), ("[[\"a\"]]", "only strings"), ("[{}]", "only strings"),
    (#"["a" "b"]"#, "only strings"), ("[,]", "only strings"), (#"["a",,"b"]"#, "only strings"),
    (#"["a""#, "not closed"), (#"["a","#, "not closed"), ("[", "not closed"), ("[\"a\"\n\"b\"]", "only strings"),
  ])
  func refusesMalformedArrays(_ text: String, _ reason: String) {
    #expect(refusal(text)?.reason.contains(reason) == true)
  }

  @Test func namesTheLineOfAnErrorInAnArray() {
    #expect(refusal("[\n\"a\",\ntrue,\n\"b\"]")?.line == 3)
    #expect(refusal("[\n\"a\",\n\"b\" \"c\"]")?.line == 3)
    #expect(refusal("[\n  \"a\",\n  \"b\\q\"\n]")?.line == 3)
  }

  @Test func readsInlineTables() throws {
    #expect(try value("{}") == table())
    #expect(
      try value(#"{ a = "x", 'b c' = true, "d" = ["y"] }"#)
        == table(("a", .string("x")), ("b c", .boolean(true)), ("d", .strings(["y"]))))
    #expect(try value("{a={b={}}}") == table(("a", table(("b", table())))))
    #expect(try value("{ a = [\n\"x\", # c\n\"y\"\n] }") == table(("a", .strings(["x", "y"]))))
  }

  @Test(arguments: [
    ("{ a = \"x\"\n}", "closes on its line"), (#"{ a = "x", }"#, "key"), (#"{ a = "x", a = "y" }"#, "given twice"),
    (#"{ a.b = "x" }"#, "dotted"), (#"{ a = "x""#, "closes on its line"), ("{ a = 1 }", "a value is"),
    ("{ a }", "`=`"), ("{ = \"x\" }", "key"), (#"{ a = "x" b = "y" }"#, "closes on its line"),
  ])
  func refusesMalformedInlineTables(_ text: String, _ reason: String) {
    #expect(refusal(text)?.reason.contains(reason) == true)
  }

  @Test func refusesInlineTablesNestedTooDeep() {
    let deep = String(repeating: "{a=", count: TOMLScanner.maxNesting + 1)
    #expect(refusal(deep)?.reason.contains("too deep") == true)
  }

  @Test func readsBareAndQuotedKeys() throws {
    var scanner = try scanner(#"Ab_9-z "q k"  'l.k' """#)
    var keys: [String] = []
    for _ in 0..<4 {
      scanner.skipBlank()
      keys.append(try scanner.readKey())
    }
    #expect(keys == ["Ab_9-z", "q k", "l.k", ""])
  }

  @Test func readsAPairWithItsLine() throws {
    var scanner = try scanner("\n\n  key\t=\t\"v\" # c")
    try scanner.endLine()
    try scanner.endLine()
    let pair = try scanner.readPair()
    #expect(pair.key == "key" && pair.value == .string("v") && pair.line == 3)
  }

  @Test(arguments: ["a.b = 1", "a . b = \"x\"", "\"a\".b = \"x\"", "a \"x\"", "a", "= \"x\"", "a = ", "é = \"x\""])
  func refusesMalformedPairs(_ text: String) throws {
    var scanner = try scanner(text)
    #expect(throws: TOMLError.self) { try scanner.readPair() }
  }

  @Test func skipsCommentsAndLineEnds() throws {
    var scanner = try scanner("  # a\u{E9}\t\r\n  \n# b")
    scanner.skipBlank()
    try scanner.skipComment()
    try scanner.endLine()
    #expect(scanner.line == 2)
    scanner.skipBlank()
    try scanner.endLine()
    try scanner.skipComment()
    try scanner.endLine()
    #expect(scanner.isAtEnd && scanner.line == 3)
  }

  @Test(arguments: ["# a\u{1}b", "# a\u{7F}", "# a\rb", "# a\r", "# a\u{0}"])
  func refusesControlCharactersInComments(_ text: String) throws {
    var scanner = try scanner(text)
    #expect(throws: TOMLError(line: 1, reason: "a control character is not allowed")) { try scanner.skipComment() }
  }

  @Test(arguments: [
    ([0x61, 0x0A, 0xFF], 2), ([0xC3], 1), ([0x0A, 0x0A, 0xE2, 0x82, 0x0A], 3), ([0xED, 0xA0, 0x80], 1),
  ])
  func refusesBytesThatAreNotUTF8(_ bytes: [UInt8], _ line: Int) {
    #expect(throws: TOMLError(line: line, reason: "the file is not valid UTF-8")) { try TOMLScanner(bytes) }
  }
}
