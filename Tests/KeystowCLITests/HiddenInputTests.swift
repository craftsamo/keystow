import KeystowCore
import Testing

@testable import KeystowCLI

@Suite struct HiddenInputTests {
  private func typed(_ text: String) -> HiddenInput {
    var input = HiddenInput()
    for character in text { _ = input.handle(.character(character)) }
    return input
  }

  @Test func typedCharactersBuildTheValueAsUTF8() throws {
    let input = typed("not-a-real-value é日")
    #expect(!input.isEmpty)
    #expect(input.refusal == nil)
    #expect(sameBytes(input, "not-a-real-value é日"))
  }

  @Test func aNewInputIsEmpty() {
    #expect(HiddenInput().isEmpty)
  }

  @Test func backspaceRemovesTheLastWholeCharacter() throws {
    var input = typed("ab日é")
    _ = input.handle(.backspace)
    #expect(sameBytes(input, "ab日"))
    _ = input.handle(.backspace)
    #expect(sameBytes(input, "ab"))
    _ = input.handle(.backspace)
    _ = input.handle(.backspace)
    #expect(input.isEmpty)
    #expect(input.handle(.backspace) == .taken)
    #expect(input.isEmpty)
  }

  @Test func controlUEmptiesTheValue() {
    var input = typed("not-a-real-value")
    #expect(input.handle(.control("u")) == .taken)
    #expect(input.isEmpty)
  }

  @Test func keysThatAreTheFormsAreLeftToIt() throws {
    var input = typed("abc")
    for key in [Key.enter, .tab, .up, .left, .delete, .escape, .control("c")] {
      #expect(input.handle(key) == .ignored)
    }
    #expect(sameBytes(input, "abc"))
  }

  @Test func aPasteIsAppendedWhole() throws {
    var input = typed("ab")
    #expect(input.handle(.pasted(Array("cd é".utf8))) == .taken)
    #expect(sameBytes(input, "abcd é"))
  }

  @Test(arguments: ["\n", "\r\n", "\r"])
  func aPasteLosesItsOnlyLineEndingWhenItIsTheLast(_ ending: String) throws {
    var input = HiddenInput()
    #expect(input.handle(.pasted(Array(("not-a-real-value" + ending).utf8))) == .taken)
    #expect(sameBytes(input, "not-a-real-value"))
  }

  @Test func aPasteOfOnlyALineEndingLeavesTheValueEmpty() {
    var input = HiddenInput()
    #expect(input.handle(.pasted(Array("\r\n".utf8))) == .taken)
    #expect(input.isEmpty)
  }

  @Test(arguments: ["a\nb", "a\nb\n", "a\r\nb\r\n", "a\rb", "\n\n", "a\n\r"])
  func aPasteOfSeveralLinesIsRefusedAndNothingIsAppended(_ text: String) throws {
    var input = typed("keep")
    let refusal = "a value of several lines comes on standard input: keystow set NAME"
    #expect(input.handle(.pasted(Array(text.utf8))) == .refused(refusal))
    #expect(sameBytes(input, "keep"))
    #expect(input.refusal == nil)
  }

  @Test func aPasteThatIsTooLargeIsRefusedAndNothingIsAppended() throws {
    var input = typed("keep")
    #expect(input.handle(.pasteTooLarge) == .refused("the paste is too large for a value"))
    #expect(sameBytes(input, "keep"))
  }

  @Test func theBufferOfAPasteIsWipedAfterItIsCopied() {
    let pasted = SecretBytes(copying: Array("not-a-real-value\n".utf8))
    var input = HiddenInput()
    _ = input.handle(.paste(pasted))
    #expect(pasted.isEmpty)
    #expect(sameBytes(input, "not-a-real-value"))
  }

  @Test(arguments: ["a\nb", "a\u{0}b"])
  func theBufferOfARefusedPasteIsWipedToo(_ text: String) {
    let pasted = SecretBytes(copying: Array(text.utf8))
    var input = HiddenInput()
    _ = input.handle(.paste(pasted))
    #expect(pasted.isEmpty)
  }

  @Test func aCopyOfTheInputKeepsItsValueWhenTheOtherChanges() {
    var input = typed("keep")
    var copy = input
    _ = input.handle(.character("1"))
    _ = copy.handle(.backspace)
    #expect(sameBytes(input, "keep1") && sameBytes(copy, "kee"))
  }

  @Test func theCopyOfTheBytesIsABufferOfItsOwn() throws {
    var input = typed("not-a-real-value")
    let copy = try input.copyOfBytes()
    input.wipe()
    #expect(sameBytes(copy, "not-a-real-value"))
    copy.wipe()
    #expect(copy.isEmpty && input.isEmpty)
    _ = input.handle(.invalid)
    #expect(throws: KeystowError.valueRefused(reason: "holds a character that a value cannot hold")) {
      try input.copyOfBytes()
    }
  }

  @Test func invalidBytesMarkTheValueRefusedUntilItIsEmptied() {
    var input = typed("ab")
    #expect(input.handle(.invalid) == .taken)
    #expect(input.refusal == "holds a character that a value cannot hold")
    _ = input.handle(.character("c"))
    _ = input.handle(.backspace)
    #expect(input.refusal != nil)
    _ = input.handle(.control("u"))
    #expect(input.refusal == nil)
    #expect(input.isEmpty)
  }

  @Test func anEmptyValueThatDroppedBytesIsNotEmpty() {
    var input = HiddenInput()
    _ = input.handle(.invalid)
    #expect(!input.isEmpty)
  }

  @Test(arguments: [[0x61, 0x00, 0x62], [0x61, 0xFF], [0xC0, 0x80]] as [[UInt8]])
  func aPasteThatIsNotAValueMarksItRefused(_ pasted: [UInt8]) {
    var input = typed("keep")
    #expect(input.handle(.pasted(pasted)) == .taken)
    #expect(input.refusal != nil)
    input.wipe()
    #expect(input.refusal == nil)
  }

  @Test func wipeEmptiesTheValueAndItsRefusal() {
    var input = typed("not-a-real-value")
    _ = input.handle(.invalid)
    input.wipe()
    #expect(input.isEmpty)
    #expect(input.refusal == nil)
  }

  @Test func theValueIsACopyThatWipeLeavesAlone() throws {
    var input = typed("not-a-real-value")
    let value = try input.value()
    input.wipe()
    #expect(sameBytes(value, "not-a-real-value"))
  }

  @Test func theValueIsRefusedWhenEmptyOrDropped() {
    #expect(throws: KeystowError.valueRefused(reason: "is empty")) { try HiddenInput().value() }
    var input = typed("abc")
    _ = input.handle(.invalid)
    #expect(throws: KeystowError.valueRefused(reason: "holds a character that a value cannot hold")) {
      try input.value()
    }
  }

  @Test func aLongValueSurvivesGrowingItsStorage() throws {
    let text = String(repeating: "x", count: 1000)
    var input = typed(text)
    #expect(input.handle(.pasted(Array(text.utf8))) == .taken)
    #expect(sameBytes(input, (text + text)))
  }

  @Test func itShowsNothingWhenPrintedDumpedOrReflected() {
    let input = typed("not-a-real-value")
    #expect(String(describing: input) == "<value>")
    #expect(String(reflecting: input) == "<value>")
    var dumped = ""
    dump(input, to: &dumped)
    #expect(!dumped.contains("not-a-real"))
  }
}
