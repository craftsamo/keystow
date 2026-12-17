import Testing

@testable import KeystowCLI

@Suite struct TextInputTests {
  private func typed(_ text: String, into input: TextInput = TextInput()) -> TextInput {
    var input = input
    for character in text { _ = input.handle(.character(character)) }
    return input
  }

  private func pasted(_ text: String, into input: TextInput = TextInput()) -> (TextInput, InputResult) {
    var input = input
    let result = input.handle(.pasted(Array(text.utf8)))
    return (input, result)
  }

  @Test func typedCharactersInsertAtTheCursor() {
    var input = typed("acd")
    _ = input.handle(.left)
    _ = input.handle(.left)
    _ = input.handle(.character("b"))
    #expect(input.text == "abcd")
    #expect(input.cursor == 2)
  }

  @Test func aPrefilledTextStartsWithTheCursorAtItsEnd() {
    let input = typed("c", into: TextInput("acme/web/"))
    #expect(input.text == "acme/web/c")
    #expect(input.cursor == 10)
  }

  @Test func backspaceAndDeleteRemoveBesideTheCursorAndStopAtTheEnds() {
    var input = typed("abc")
    _ = input.handle(.left)
    #expect(input.handle(.backspace) == .taken)
    #expect(input.text == "ac")
    #expect(input.handle(.delete) == .taken)
    #expect(input.text == "a")
    #expect(input.handle(.delete) == .taken)
    _ = input.handle(.home)
    #expect(input.handle(.backspace) == .taken)
    #expect(input.text == "a")
    #expect(input.cursor == 0)
  }

  @Test func theCursorMovesByCharactersAndStopsAtTheEnds() {
    var input = typed("aé日")
    for key in [Key.left, .left, .left, .left] { _ = input.handle(key) }
    #expect(input.cursor == 0)
    _ = input.handle(.right)
    _ = input.handle(.right)
    #expect(input.cursor == 2)
    _ = input.handle(.backspace)
    #expect(input.text == "a日")
    for key in [Key.right, .right, .right] { _ = input.handle(key) }
    #expect(input.cursor == 2)
  }

  @Test func aScalarThatJoinsTheCharacterBeforeItAddsNoCharacter() {
    var input = typed("e")
    _ = input.handle(.character("\u{0301}"))
    #expect(input.text.count == 1)
    #expect(input.cursor == 1)
  }

  @Test func homeEndAndTheControlLettersMoveTheCursor() {
    var input = typed("abc")
    _ = input.handle(.control("a"))
    #expect(input.cursor == 0)
    _ = input.handle(.control("e"))
    #expect(input.cursor == 3)
    _ = input.handle(.home)
    #expect(input.cursor == 0)
    _ = input.handle(.end)
    #expect(input.cursor == 3)
  }

  @Test func controlUEmptiesTheLine() {
    var input = typed("abc")
    #expect(input.handle(.control("u")) == .taken)
    #expect(input.isEmpty)
    #expect(input.cursor == 0)
  }

  @Test func keysThatAreTheFormsAreLeftToIt() {
    var input = typed("abc")
    for key in [Key.enter, .tab, .backTab, .up, .down, .escape, .pageUp, .control("c"), .control("r")] {
      #expect(input.handle(key) == .ignored)
    }
    #expect(input.text == "abc")
  }

  @Test func aPasteOfOneLineInsertsAtTheCursor() {
    var start = typed("ac")
    _ = start.handle(.left)
    let (input, result) = pasted("b日", into: start)
    #expect(result == .taken)
    #expect(input.text == "ab日c")
    #expect(input.cursor == 3)
  }

  @Test(arguments: ["abc\n", "abc\r\n", "abc\r"])
  func aPasteLosesASingleTrailingNewline(_ text: String) {
    let (input, result) = pasted(text)
    #expect(result == .taken)
    #expect(input.text == "abc")
  }

  @Test(arguments: ["a\nb", "a\nb\n", "a\r\nb", "\n\n"])
  func aPasteOfSeveralLinesIsRefusedAndTheTextStays(_ text: String) {
    let (input, result) = pasted(text, into: TextInput("keep"))
    #expect(result == .refused("a field holds one line"))
    #expect(input.text == "keep")
  }

  @Test(arguments: ["a\tb", "a\u{1B}[0mb", "a\u{0}b"])
  func aPasteWithAControlCharacterIsRefusedAndTheTextStays(_ text: String) {
    let (input, result) = pasted(text, into: TextInput("keep"))
    #expect(result == .refused("a field holds no control character"))
    #expect(input.text == "keep")
  }

  @Test func aPasteThatIsNotUTF8IsRefused() {
    var input = TextInput("keep")
    #expect(input.handle(.pasted([0x61, 0xFF])) == .refused("a field holds no control character"))
    #expect(input.text == "keep")
  }

  @Test func aPasteThatIsTooLargeAndInvalidBytesAreRefused() {
    var input = TextInput("keep")
    #expect(input.handle(.pasteTooLarge) == .refused("a field holds one line"))
    #expect(input.handle(.invalid) == .refused("a field holds no control character"))
    #expect(input.text == "keep")
  }

  @Test func anEmptyPasteChangesNothing() {
    let (input, result) = pasted("", into: TextInput("keep"))
    #expect(result == .taken)
    #expect(input.text == "keep")
  }
}
