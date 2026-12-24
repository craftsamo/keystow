import Foundation
import KeystowTestSupport
import Testing

@testable import KeystowCore

/// Decision 0005's reading of a dotenv file; the values are made up.
@Suite struct DotenvFileTests {
  private typealias Left = DotenvFile.LeftOut

  private func read(_ text: String) -> DotenvFile { DotenvFile(Array(text.utf8)) }

  @Test(
    arguments: [
      ("KEY=abc", "abc"), ("  KEY = abc", "abc"), ("KEY=\tabc \t", "abc"), ("KEY=abc #x", "abc"), ("KEY=it's", "it's"),
      (#"KEY={"a":1}"#, #"{"a":1}"#), ("KEY='abc'", "abc"), (#"KEY="abc""#, "abc"), (#"KEY="a#b""#, "a#b"),
      ("KEY='a#b'", "a#b"), (#"KEY="a\nb""#, "a\nb"), (#"KEY='a\nb'"#, #"a\nb"#), ("KEY='a\nb'", "a\nb"),
      ("KEY=\"a\nb\"", "a\nb"), ("KEY=\"a\r\nb\"", "a\nb"), ("KEY='a' # c", "a"), ("KEY='a'#c", "a"),
      ("KEY='a'  ", "a"), ("export KEY=abc", "abc"), ("export \t KEY=abc", "abc"), ("KEY=abc\r\n", "abc"),
      ("KEY=a\tb", "a\tb"), ("KEY=a\u{E9}b", "a\u{E9}b"), ("KEY=a b", "a b"), ("KEY=a=b", "a=b"), ("KEY=a:b", "a:b"),
      ("KEY='a\\b'", #"a\b"#), ("KEY='a' \t", "a"), ("KEY=\"\t\"", "\t"),
    ] as [(String, String)])
  func takesALineThatEveryReaderReadsAlike(_ text: String, _ value: String) {
    let file = read(text)
    #expect(file.variables == [.init(name: "KEY", line: 1, value: Array(value.utf8))])
    #expect(file.leftOut.isEmpty)
  }

  @Test(
    arguments: [
      ("export=1", "export"), ("export =1", "export"), ("export export=1", "export"), ("A.b-c_1=1", "A.b-c_1"),
      ("exportA=1", "exportA"), ("\t X\t=\t1", "X"),
    ] as [(String, String)])
  func readsTheKey(_ text: String, _ name: String) {
    #expect(read(text).variables.map(\.name) == [name])
  }

  @Test func readsEveryLineOnItsOwnAndNumbersThem() {
    let file = read("# c\n\n  \nA=1\r\nB='x\ny'\nC=3\r\n# d\nD=4")
    #expect(file.variables.map(\.name) == ["A", "B", "C", "D"])
    #expect(file.variables.map(\.line) == [4, 5, 7, 9])
    #expect(file.leftOut.isEmpty)
    #expect(read("").variables.isEmpty && read("").leftOut.isEmpty)
  }

  @Test(
    arguments: [
      ("KEY=", .empty), ("KEY= # c", .empty), ("KEY=\"\"", .empty), ("KEY=''", .empty), ("KEY='' # c", .empty),
      ("KEY=a$b", .dollar), ("KEY=$", .dollar), ("KEY=a\\b", .backslash), ("KEY=a#b", .hash), ("KEY=#b", .hash),
      ("KEY=a\u{1}b", .controlCharacter), ("KEY=a\rb", .controlCharacter), ("KEY=a\u{7F}", .controlCharacter),
      ("KEY=a\r", .controlCharacter), ("KEY=\u{A0}a", .otherWhiteSpace), ("KEY=a\u{3000}", .otherWhiteSpace),
      ("KEY=\u{FEFF}a", .otherWhiteSpace), ("KEY=`a`", .backticks), ("KEY=  `", .backticks), ("KEY='a", .unclosedQuote),
      (#"KEY="a"#, .unclosedQuote), ("KEY='a' b", .afterQuote), (#"KEY="a"b"#, .afterQuote),
      ("KEY='a''b'", .afterQuote),
      ("KEY: a", .colon), ("export KEY:\ta", .colon), ("KEY", .notAnAssignment), ("KEY:a", .notAnAssignment),
      ("KEY : a", .notAnAssignment), ("export", .notAnAssignment), ("=a", .notAnAssignment),
      ("a b=1", .notAnAssignment),
      ("$KEY=1", .notAnAssignment), ("\"KEY\"=1", .notAnAssignment), ("KEY=\"a$b\"", .dollar), ("KEY='$'", .dollar),
      ("KEY=\"a\rb\"", .controlCharacter), ("KEY='a\u{0}b'", .controlCharacter), ("KEY='a\\\\b'", .backslash),
      (#"KEY='a\'"#, .backslash), (#"KEY="a\tb""#, .backslash), (#"KEY="a\\n""#, .backslash),
      (#"KEY="a\""#, .backslash),
      // The first reason of `$`, then a backslash, then `#`, then a control character, applies.
      ("KEY=\\$", .dollar), ("KEY=#\\", .backslash), ("KEY=#\u{1}", .hash), ("KEY=\"\\t$\"", .dollar),
    ] as [(String, DotenvFile.Reason)])
  func leavesALineOutWithItsReason(_ text: String, _ reason: DotenvFile.Reason) {
    let file = read("# c\n\n" + text)
    #expect(file.leftOut == [Left(line: 3, name: reason == .notAnAssignment ? nil : "KEY", reason: reason)])
    #expect(file.variables.isEmpty)
  }

  @Test func keepsReadingAfterAQuoteThatNothingClosesOrSomethingFollows() {
    let unclosed = read("A='x\nB=2\n")
    #expect(unclosed.leftOut == [Left(line: 1, name: "A", reason: .unclosedQuote)])
    #expect(unclosed.variables == [.init(name: "B", line: 2, value: Array("2".utf8))])
    let after = read("A='x\nB=2' y\nC=3\nD=\"e\"\n")
    #expect(after.leftOut == [Left(line: 1, name: "A", reason: .afterQuote)])
    #expect(after.variables.map(\.name) == ["B", "C", "D"])
    #expect(read("A='x'y\nB=2").variables.map(\.name) == ["B"])
  }

  @Test func doesNotReadTheLinesInsideAQuotedValueThatWasLeftOut() {
    let file = read("A='x$\nB=2\nC=3'\nD=4")
    #expect(file.leftOut == [Left(line: 1, name: "A", reason: .dollar)])
    #expect(file.variables == [.init(name: "D", line: 4, value: Array("4".utf8))])
  }

  @Test(arguments: ["A=1\nA=2", "A=1\nA=\nB=3", "A=1\nA: 2", "A='1'\nexport A=$", "A=\nA=", "A=1\nB=2\nA=`3`"])
  func leavesOutEveryLineOfAKeyThatIsGivenTwice(_ text: String) {
    let file = read(text)
    let twice = file.leftOut.filter { $0.reason == .givenTwice }
    #expect(twice.map(\.name) == Array(repeating: "A", count: twice.count) && twice.count >= 2)
    #expect(twice.map(\.line) == twice.map(\.line).sorted())
    #expect(file.variables.allSatisfy { $0.name != "A" })
    #expect(file.leftOut.count == twice.count && file.leftOut.allSatisfy(\.isRefusal))
  }

  @Test func reportsBothLinesOfAKeyGivenTwiceInOrderWithTheOthers() {
    let file = read("A=1\nB=\nA=2\nC=3")
    #expect(
      file.leftOut == [
        Left(line: 1, name: "A", reason: .givenTwice), Left(line: 2, name: "B", reason: .empty),
        Left(line: 3, name: "A", reason: .givenTwice),
      ])
    #expect(file.variables.map(\.name) == ["C"])
  }

  @Test func leavesOutALineThatBeginsWithAByteOrderMark() {
    let file = DotenvFile([0xEF, 0xBB, 0xBF] + Array("A=1\nB=2".utf8))
    #expect(file.leftOut == [Left(line: 1, name: nil, reason: .notAnAssignment)])
    #expect(file.variables.map(\.name) == ["B"])
  }

  private let begin = "-----BEGIN NOT A REAL KEY-----"
  private let end = "-----END NOT A REAL KEY-----"

  /// A made-up block whose last line of text ends in `tail`.
  private func block(_ tail: String = "=") -> String {
    "\(begin)\nnotARealKeyLineOne\nFAKEnotArealTail0123456789abcdefQ\(tail)\n\(end)"
  }

  /// Expects `A`, which begins on line 1, to be left out as a whole and `B`, on the line `line`, to be taken.
  private func expectLeftWhole(_ text: String, _ reason: DotenvFile.Reason, then line: Int) {
    let file = read(text)
    #expect(file.leftOut == [Left(line: 1, name: "A", reason: reason)])
    #expect(file.variables == [.init(name: "B", line: line, value: Array("2".utf8))])
  }

  @Test(arguments: ["=", "=="])
  func leavesOutABlockInBackticksAsAWhole(_ tail: String) {
    expectLeftWhole("A=`\(block(tail))`\nB=2", .backticks, then: 5)
  }

  @Test func leavesOutAValueOfSeveralLinesInBackticksAsAWhole() {
    expectLeftWhole("A=`x\nnotARealKeyLineOne=\nFAKEtail==\n` # c\nB=2", .backticks, then: 5)
  }

  @Test func readsTheLinesAfterBackticksThatSomethingFollowsOrThatNothingCloses() {
    let followed = read("A=`x\nB=2\nC=`y`")
    #expect(
      followed.leftOut == [Left(line: 1, name: "A", reason: .backticks), Left(line: 3, name: "C", reason: .backticks)])
    #expect(followed.variables == [.init(name: "B", line: 2, value: Array("2".utf8))])
    expectLeftWhole("A=`x\nB=2\n", .backticks, then: 2)
  }

  @Test func leavesOutABlockInNoQuotesAsAWhole() {
    expectLeftWhole("A=\(block())\nB=2", .unquotedBlock, then: 5)
    expectLeftWhole("A=\(block("=="))\nB=2".replacingOccurrences(of: "\n", with: "\r\n"), .unquotedBlock, then: 5)
    expectLeftWhole("A=\(block())\n\(block("=="))\nB=2", .unquotedBlock, then: 9)
    expectLeftWhole("A=\(begin)\nFAKEtail==\n \t\(end) trailing\nB=2", .unquotedBlock, then: 4)
    // A following block that nothing ends is no part of the chain, so its lines are read on their own.
    let chain = read("A=\(block())\n\(begin)\nB=2")
    #expect(
      chain.leftOut == [
        Left(line: 1, name: "A", reason: .unquotedBlock), Left(line: 5, name: nil, reason: .notAnAssignment),
      ])
    #expect(chain.variables == [.init(name: "B", line: 6, value: Array("2".utf8))])
  }

  @Test func readsTheNextLineAfterABlockInNoQuotesThatNothingEnds() {
    expectLeftWhole("A=\(begin)\nB=2\n", .unquotedBlock, then: 2)
    let file = read("A=\(begin)\nB=2\nC='\(block())'")
    #expect(file.leftOut == [Left(line: 1, name: "A", reason: .unquotedBlock)])
    #expect(file.variables.map(\.name) == ["B", "C"])
    #expect(file.variables.last?.value == Array(block().utf8))
  }

  @Test func takesABlockOnOneLineAndABlockInQuotes() {
    let line = "-----BEGIN X----- abc -----END X-----"
    #expect(read("KEY=\(line)").variables == [.init(name: "KEY", line: 1, value: Array(line.utf8))])
    for quote in ["'", "\""] {
      let file = read("KEY=\(quote)\(block())\(quote)")
      #expect(file.variables == [.init(name: "KEY", line: 1, value: Array(block().utf8))])
      #expect(file.leftOut.isEmpty)
    }
  }

  @Test func leavesOutABlockInAQuoteThatDoesNotCloseAfterIt() {
    expectLeftWhole("A=\"\(block())\nB=2", .unclosedQuote, then: 5)
    let file = read("A=\"\(block())\nB=\"x\"")
    #expect(file.leftOut == [Left(line: 1, name: "A", reason: .afterQuote)])
    #expect(file.variables == [.init(name: "B", line: 5, value: Array("x".utf8))])
    expectLeftWhole("A=`\(block())\nB=2", .backticks, then: 5)
  }

  @Test func leavesOutABareBlockAsAWhole() {
    let file = read("KEY=\n\(block())\nB=2")
    #expect(
      file.leftOut == [
        Left(line: 1, name: "KEY", reason: .empty), Left(line: 2, name: nil, reason: .notAnAssignment),
      ])
    #expect(file.variables == [.init(name: "B", line: 6, value: Array("2".utf8))])
  }

  @Test(arguments: ["KEY==", "KEY====", "KEY= = # c"])
  func neverTakesAValueOfNothingButEquals(_ text: String) {
    let file = read(text)
    #expect(file.leftOut == [Left(line: 1, name: "KEY", reason: .padding)])
    #expect(file.variables.isEmpty)
  }

  @Test func takesAValueThatHoldsMoreThanEqualsOrIsQuoted() {
    #expect(read("KEY==abc").variables.map(\.value) == [Array("=abc".utf8)])
    #expect(read("KEY=\"=\"").variables.map(\.value) == [Array("=".utf8)])
  }

  @Test func countsALineOfNothingButEqualsAsGivingItsKeyButKeepsItsReason() {
    #expect(read("A=1\nA==").leftOut.map(\.reason) == [.givenTwice, .padding])
    #expect(read("A==\nA==").leftOut.map(\.reason) == [.padding, .padding])
    #expect(read("A=1\nA==").variables.isEmpty)
  }

  @Test(arguments: [DotenvFile.Reason.empty, .dollar, .givenTwice])
  func namesAVariableOnlyWhenItsNameCanBeNoTextOfAValue(_ reason: DotenvFile.Reason) {
    let mixed = Left(line: 3, name: "notARealKeyLineOne", reason: reason)
    #expect(mixed.message(file: "/a/.env") == "/a/.env: line 3 is left out: \(reason.phrase)")
    #expect(mixed.name == "notARealKeyLineOne")
    for name in ["API_KEY_2", "api.key-2"] {
      let message = Left(line: 3, name: name, reason: reason).message(file: "/a/.env")
      #expect(message == "/a/.env: line 3: \(name) is left out: \(reason.phrase)")
    }
  }

  @Test(arguments: ["KEY", "key", "Key"])
  func neverNamesAVariableOfNothingButEquals(_ name: String) {
    let left = Left(line: 3, name: name, reason: .padding)
    #expect(left.message(file: "/a/.env") == "/a/.env: line 3 is left out: \(DotenvFile.Reason.padding.phrase)")
  }

  @Test func saysOnlyAnEmptyValueIsNoRefusal() {
    #expect(Left(line: 1, name: "A", reason: .empty).isRefusal == false)
    #expect(DotenvFile.Reason.allCases.filter { Left(line: 1, name: nil, reason: $0).isRefusal }.count == 13)
    #expect(Set(DotenvFile.Reason.allCases.map(\.phrase)).count == DotenvFile.Reason.allCases.count)
  }

  @Test func writesAMessageThatNamesTheFileTheLineAndTheVariable() {
    let named = Left(line: 7, name: "KEY", reason: .dollar)
    #expect(
      named.message(file: "/a/.env")
        == "/a/.env: line 7: KEY is left out: its value holds a $, which readers of dotenv expand in different ways")
    #expect(
      Left(line: 2, name: nil, reason: .notAnAssignment).message(file: "/a\n/.env")
        == "/a\\u{A}/.env: line 2 is left out: it is not KEY=value")
  }

  @Test func readsAFileAndReportsWhatItCannotRead() throws {
    try withTemporaryDirectory { directory throws in
      let path = directory.appendingPathComponent(".env").path
      #expect(try DotenvFile.read(path) == nil)
      try Data("A=1\n".utf8).write(to: URL(fileURLWithPath: path))
      #expect(try DotenvFile.read(path)?.variables.map(\.name) == ["A"])
      try Data([0x41, 0x3D, 0xFF]).write(to: URL(fileURLWithPath: path))
      #expect(
        throws: KeystowError.unreadableFile(path: path, line: nil, reason: "the file is not UTF-8"),
        performing: { try DotenvFile.read(path) })
      #expect(throws: KeystowError.self, performing: { try DotenvFile.read(directory.path) })
    }
  }
}
