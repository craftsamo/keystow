import Testing

@testable import KeystowLaunch

/// The value of `KEYSTOW_STARTED`: how a launch is listed in it, and how it is read, written and added to. Every
/// place, argument and file here is made up.
@Suite struct StartedCommandsTests {
  private let place = "3"
  private let other = "4"

  private func checksum(_ arguments: [String]) -> String {
    StartedCommands.checksum(of: arguments.map { Array($0.utf8) })
  }

  private func adding(
    _ name: String = "gh", shim: String? = nil, isPastShim: Bool = false, at place: String? = "3", to value: String?
  ) -> String {
    let note = value.flatMap(StartedCommands.init)
    return StartedCommands.adding(name, shim: shim, isPastShim: isPastShim, at: place, to: note).value
  }

  // The checksums are those of 32-bit FNV-1a over each argument and a NUL, folded to 16 bits, worked out apart.
  @Test(
    arguments: [
      ([], "1cd9"), (["a b"], "53d4"), (["a", "b"], "fa01"), (["", "ab"], "ad26"), ([""], "5813"),
      (["b", "a"], "5038"),
      (["run", "x"], "d79"),
    ] as [([String], String)])
  func makesAChecksumOfTheArguments(_ arguments: [String], _ expected: String) {
    #expect(checksum(arguments) == expected)
  }

  @Test func takesArgumentsThatAreNoUTF8() {
    #expect(StartedCommands.checksum(of: [[0xFF, 0xFE]]) == "ca50")
  }

  @Test func writesAChecksumAsAtMostFourHexadecimalDigits() {
    for arguments in [[], [":"], ["a/b", "::"], [String(repeating: "x", count: 4096)]] {
      let written = checksum(arguments)
      #expect((1...4).contains(written.count) && written.allSatisfy(\.isHexDigit))
    }
  }

  @Test func listsALaunchAsItsChecksumAndThenItsFile() {
    #expect(StartedCommands.launch(of: "/a/gh", checksum: "1f3c") == "1f3c/a/gh")
  }

  @Test func writesAPercentAndAColonSoThatNeitherSeparates() {
    #expect(StartedCommands.launch(of: "/a/g:h%3A", checksum: "1f3c") == "1f3c/a/g%3Ah%253A")
    #expect(StartedCommands.launch(of: "/a/:\u{301}", checksum: "1f3c") == "1f3c/a/%3A\u{301}")
  }

  @Test func readsTheTimesAlone() throws {
    let note = try #require(StartedCommands("7"))
    #expect(note.times == 7)
    #expect(note.place == nil)
    #expect(note.launches.isEmpty)
  }

  @Test(arguments: ["3", "100.200.300"])
  func readsTheTimesThePlaceAndTheLaunches(_ place: String) throws {
    let note = try #require(StartedCommands("2:\(place):1f3c/a/gh:d79/b/gh"))
    #expect(note.times == 2)
    #expect(note.place == place)
    #expect(note.launches == ["1f3c/a/gh", "d79/b/gh"])
  }

  @Test(arguments: ["1", "7:3:1/a/gh:2/b%3Ac/g%25h"])
  func writesWhatItRead(_ value: String) throws {
    #expect(try #require(StartedCommands(value)).value == value)
  }

  @Test(arguments: [
    "", "x", "0", "-1", "1.5", "99999999999999999999", ":", "1:", "1:3", "1:3:", "1::1/a", "0:3:1/a", "x:3:1/a",
    ":3:1/a", "1:3::1/a", "1:3:1/a:", "1:3:/a", "1:3:1a", "1:3:1/a:2", "gh:gh", "100.200.300",
  ])
  func takesNothingMalformed(_ value: String) {
    #expect(StartedCommands(value) == nil)
  }

  @Test func separatesAtAColonThatACombiningMarkFollows() throws {
    let note = try #require(StartedCommands("1:3:1/a/gh:\u{301}2/b/gh"))
    #expect(note.launches.count == 2)
  }

  @Test func countsOneWithoutANote() {
    #expect(adding(at: nil, to: nil) == "1")
    #expect(adding(isPastShim: true, to: nil) == "1")
    #expect(adding(shim: "1/a/gh", to: nil) == "1:3:1/a/gh")
  }

  @Test func goesOnCountingWhateverTheNoteIsAbout() {
    #expect(adding(at: nil, to: "7") == "8")
    #expect(adding(at: other, to: "7:3:1/a/gh") == "8")
    #expect(adding("tool", shim: "2/b/tool", at: other, to: "7:3:1/a/gh") == "8:4:2/b/tool")
  }

  @Test func listsEachShimOfThePlaceOnceAndTheLastOneLast() {
    let value = "4:3:1/a/gh:2/b/tool"
    #expect(adding(shim: "3/c/gh", to: value) == "5:3:1/a/gh:2/b/tool:3/c/gh")
    #expect(adding(shim: "1/a/gh", to: value) == "5:3:2/b/tool:1/a/gh")
    #expect(adding(shim: "2/a/gh", to: value) == "5:3:1/a/gh:2/b/tool:2/a/gh")
    #expect(adding(shim: "3/c/gh", isPastShim: true, to: value) == "5:3:1/a/gh:2/b/tool:3/c/gh")
  }

  @Test func keepsTheListForAProgramThatPassesNothingOver() {
    #expect(adding("interp", to: "4:3:1/a/gh:2/b/tool") == "5:3:1/a/gh:2/b/tool")
  }

  @Test func leavesOutOnlyTheEntriesOfItsNamePastAShim() {
    let value = "4:3:1/a/gh:2/b/tool:3/c/gh:4/d/agh"
    #expect(adding(isPastShim: true, to: value) == "5:3:2/b/tool:4/d/agh")
    #expect(adding(isPastShim: true, to: "4:3:1/a/gh:3/c/gh") == "5")
    #expect(adding("a:b", isPastShim: true, to: "4:3:1/a/a%3Ab") == "5")
  }

  @Test func listsTheLastFiftyShimsAndNoMore() throws {
    var note: StartedCommands?
    for number in 1...60 {
      note = StartedCommands.adding("gh", shim: "1/a/\(number)", isPastShim: false, at: place, to: note)
    }
    let full = try #require(note)
    #expect(full.launches == (11...60).map { "1/a/\($0)" })
    let again = StartedCommands.adding("gh", shim: "1/a/11", isPastShim: false, at: place, to: full)
    #expect(again.launches.count == 50)
    #expect(again.launches.first == "1/a/12")
  }

  @Test func staysAtTheLargestNumberInsteadOfOverflowing() {
    #expect(adding(at: nil, to: "\(Int.max)") == "\(Int.max)")
  }

  @Test func listsALaunchForThePlaceThatItWasAt() throws {
    let note = try #require(StartedCommands("1:3:1/a/gh:2/b/gh"))
    #expect(note.lists("1/a/gh", at: place))
    #expect(note.lists("2/b/gh", at: place))
    #expect(!note.lists("2/a/gh", at: place))
    #expect(!note.lists("1/c/gh", at: place))
    #expect(!note.lists("1/a/gh", at: other))
    #expect(!note.lists("1/a/gh", at: nil))
  }
}
