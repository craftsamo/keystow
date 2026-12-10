import Testing

@testable import KeystowCore

/// The cases of `research/dotenv-readers`, each with what the probe's five readers read alike (decision 0005,
/// Measurements). keystow may take less than the readers agree on, and never anything else.
@Suite struct DotenvReadersTests {
  /// One case of the probe: its file, the variables that every reader read to the same value, and what keystow
  /// takes of them, which is all of them when `taken` is nil.
  struct Case: Sendable, CustomTestStringConvertible {
    let name: String
    let file: [UInt8]
    let agreed: [String: String]
    let taken: [String: String]?

    var testDescription: String { name }

    init(_ name: String, _ text: String, agreed: [String: String] = [:], taken: [String: String]? = nil) {
      self.init(name, bytes: Array(text.utf8), agreed: agreed, taken: taken)
    }

    init(_ name: String, bytes: [UInt8], agreed: [String: String], taken: [String: String]?) {
      self.name = name
      self.file = bytes
      self.agreed = agreed
      self.taken = taken
    }
  }

  private static let other = ["OTHER": "other"]
  private static let next = ["NEXT": "next"]

  static let cases: [Case] = [
    Case("plain", "KEY=abc123\n", agreed: ["KEY": "abc123"]),
    Case("spaces-around-equals", "KEY = abc 123\n", agreed: ["KEY": "abc 123"]),
    Case("trailing-spaces", "KEY=abc   \n", agreed: ["KEY": "abc"]),
    Case("hash-inside", "KEY=abc#123\n"),
    Case("hash-after-space", "KEY=abc #123\n", agreed: ["KEY": "abc"]),
    Case("dollar-name", "OTHER=other\nKEY=$OTHER/x\n", agreed: other),
    Case("dollar-brace", "OTHER=other\nKEY=pre${OTHER}post\n", agreed: other),
    Case("dollar-twice", "KEY=pa$$word\n"),
    Case("dollar-digits", "KEY=$2b$10$abcdefghijklmnopqrstuv\n"),
    Case("backslash-dollar", #"KEY=cost\$5"# + "\n"),
    // Every reader that was run keeps the backslash, and Ruby dotenv's source drops it, so keystow leaves it out.
    Case("backslash-n-unquoted", #"KEY=a\nb"# + "\n", agreed: ["KEY": #"a\nb"#], taken: [:]),
    Case("inner-quote", "KEY=it's\n", agreed: ["KEY": "it's"]),
    Case("json-unquoted", #"KEY={"a":1}"# + "\n", agreed: ["KEY": #"{"a":1}"#]),
    Case("single", "KEY='single quoted'\n", agreed: ["KEY": "single quoted"]),
    Case("single-dollar", "OTHER=other\nKEY='${OTHER} and $OTHER'\n", agreed: other),
    Case("single-backslash-n", #"KEY='a\nb'"# + "\n", agreed: ["KEY": #"a\nb"#]),
    Case("single-escaped-quote", #"KEY='it\'s'"# + "\n"),
    Case("single-two-backslashes", #"KEY='a\\b'"# + "\n"),
    Case("single-hash", "KEY='abc#123'\n", agreed: ["KEY": "abc#123"]),
    Case("double", #"KEY="double quoted""# + "\n", agreed: ["KEY": "double quoted"]),
    Case("double-n", #"KEY="line1\nline2""# + "\n", agreed: ["KEY": "line1\nline2"]),
    Case("double-r", #"KEY="a\rb""# + "\n"),
    Case("double-t", #"KEY="a\tb""# + "\n"),
    Case("double-two-backslashes", #"KEY="a\\b""# + "\n"),
    Case("double-escaped-quote", #"KEY="say \"hi\"""# + "\n"),
    Case("double-dollar", "OTHER=other\nKEY=\"pre${OTHER}post\"\n", agreed: other),
    Case("double-hash", #"KEY="abc#123""# + "\n", agreed: ["KEY": "abc#123"]),
    Case("backtick", "KEY=`backtick quoted`\n"),
    Case("colon", "KEY: colon value\n"),
    // Every reader reads an empty value, which decision 0002 does not store.
    Case("empty", "KEY=\n", agreed: ["KEY": ""], taken: [:]),
    Case("bare", "KEY\n"),
    Case("double-then-comment", #"KEY="value" # a comment"# + "\n", agreed: ["KEY": "value"]),
    Case("single-then-comment", "KEY='value' # a comment\n", agreed: ["KEY": "value"]),
    Case("double-then-text", #"KEY="value" more"# + "\n"),
    Case("export", "export KEY=yes\n", agreed: ["KEY": "yes"]),
    Case("several-lines-double", "KEY=\"first\nsecond\"\n", agreed: ["KEY": "first\nsecond"]),
    Case("several-lines-single", "KEY='first\nsecond'\n", agreed: ["KEY": "first\nsecond"]),
    // The readers that were run take the last value, and Deno takes the first, so keystow takes neither.
    Case("given-twice", "KEY=first\nKEY=second\n", agreed: ["KEY": "second"], taken: [:]),
    Case("unclosed-double", "KEY=\"abc\nNEXT=next\n", agreed: next),
    Case("crlf", "KEY=abc\r\nNEXT=next\r\n", agreed: ["KEY": "abc", "NEXT": "next"]),
    Case("byte-order-mark", bytes: [0xEF, 0xBB, 0xBF] + Array("KEY=abc\nNEXT=next\n".utf8), agreed: next, taken: nil),
    Case("key-with-dot", "my.key=abc\n", agreed: ["my.key": "abc"]),
    Case("key-with-dash", "my-key=abc\n", agreed: ["my-key": "abc"]),
  ]

  @Test(arguments: cases)
  func takesOnlyWhatEveryReaderReadsAlike(_ probe: Case) {
    let variables = DotenvFile(probe.file).variables
    let taken = Dictionary(
      uniqueKeysWithValues: variables.map { ($0.name, String(decoding: $0.value, as: UTF8.self)) })
    #expect(taken == probe.taken ?? probe.agreed)
    for (name, value) in taken { #expect(probe.agreed[name] == value) }
  }

  @Test func holdsEveryCaseOfTheProbe() {
    #expect(Self.cases.count == 43)
    #expect(Set(Self.cases.map(\.name)).count == 43)
  }
}
