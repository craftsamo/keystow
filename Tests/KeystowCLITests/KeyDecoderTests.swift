import Testing

@testable import KeystowCLI

@Suite struct KeyDecoderTests {
  private static let esc: UInt8 = 0x1B

  private func keys(_ text: String) -> [Key] {
    var decoder = KeyDecoder()
    return decoder.feed(Array(text.utf8))
  }

  private func csi(_ text: String) -> [UInt8] { [Self.esc, 0x5B] + Array(text.utf8) }

  @Test func printableTextComesAsCharacters() {
    #expect(keys("aZ 9~") == [.character("a"), .character("Z"), .character(" "), .character("9"), .character("~")])
  }

  @Test func singleBytesComeAsTheirKeys() {
    var decoder = KeyDecoder()
    let bytes: [UInt8] = [0x0D, 0x0A, 0x09, 0x7F, 0x08, 0x01, 0x1A, 0x00, 0x1C, 0x1F]
    #expect(
      decoder.feed(bytes) == [.enter, .enter, .tab, .backspace, .backspace, .control("a"), .control("z"), .invalid])
    #expect(!decoder.isWaiting)
  }

  @Test func eachRunOfDroppedBytesIsOneInvalid() {
    var decoder = KeyDecoder()
    #expect(decoder.feed([0x61, 0x00, 0x00, 0x62]) == [.character("a"), .invalid, .character("b")])
    #expect(decoder.feed([0x1C, 0x1D, 0x1E, 0x1F]) == [.invalid])
    #expect(decoder.feed([0x00, 0x61, 0x1F]) == [.invalid, .character("a"), .invalid])
  }

  @Test func arrowsComeInCSIAndSS3Forms() {
    var decoder = KeyDecoder()
    let expected: [Key] = [.up, .down, .right, .left, .home, .end]
    #expect(decoder.feed(csi("A") + csi("B") + csi("C") + csi("D") + csi("H") + csi("F")) == expected)
    let ss3: [UInt8] = "ABCDHF".utf8.flatMap { [Self.esc, 0x4F, $0] }
    #expect(decoder.feed(ss3) == expected)
  }

  @Test func modifiersCountAsThePlainKey() {
    var decoder = KeyDecoder()
    #expect(decoder.feed(csi("1;5A") + csi("1;2D") + csi("3;3~")) == [.up, .left, .delete])
  }

  @Test func tildeKeysComeByTheirFirstParameter() {
    var decoder = KeyDecoder()
    let sent = ["1~", "7~", "4~", "8~", "3~", "5~", "6~"].flatMap(csi)
    #expect(decoder.feed(sent) == [.home, .home, .end, .end, .delete, .pageUp, .pageDown])
  }

  @Test func shiftTabIsBackTab() {
    var decoder = KeyDecoder()
    #expect(decoder.feed(csi("Z")) == [.backTab])
  }

  @Test func unknownSequencesAreIgnoredAndTheNextKeyIsRead() {
    var decoder = KeyDecoder()
    #expect(decoder.feed(csi("?25h") + csi("99~") + [Self.esc, 0x4F, 0x51] + Array("x".utf8)) == [.character("x")])
    #expect(!decoder.isWaiting)
  }

  @Test func escapeAloneWaitsThenIsEscape() {
    var decoder = KeyDecoder()
    #expect(decoder.feed([Self.esc]) == [])
    #expect(decoder.isWaiting)
    #expect(decoder.flush() == [.escape])
    #expect(!decoder.isWaiting)
  }

  @Test func anUnfinishedSequenceIsDroppedByFlush() {
    var decoder = KeyDecoder()
    #expect(decoder.feed([Self.esc, 0x5B]) == [])
    #expect(decoder.isWaiting)
    #expect(decoder.flush() == [])
    #expect(!decoder.isWaiting)
    #expect(decoder.feed(Array("a".utf8)) == [.character("a")])
  }

  @Test func aSequenceSplitOverFeedsIsOne() {
    var decoder = KeyDecoder()
    #expect(decoder.feed([Self.esc]) == [])
    #expect(decoder.feed(Array("[1;".utf8)) == [])
    #expect(decoder.feed(Array("5A".utf8)) == [.up])
  }

  @Test func altKeysAreIgnoredWithoutAnInvalid() {
    var decoder = KeyDecoder()
    #expect(decoder.feed([Self.esc, 0x78] + Array("y".utf8)) == [.character("y")])
    #expect(!decoder.isWaiting)
  }

  @Test func escapeThenAControlByteIsEscapeAndThatByte() {
    var decoder = KeyDecoder()
    #expect(decoder.feed([Self.esc, 0x03]) == [.escape, .control("c")])
    #expect(decoder.feed([Self.esc, 0x1A]) == [.escape, .control("z")])
    #expect(decoder.feed([Self.esc, 0x7F]) == [.escape, .backspace])
    #expect(decoder.feed([Self.esc, 0x0D]) == [.escape, .enter])
    #expect(decoder.feed([Self.esc, 0x00]) == [.escape, .invalid])
    #expect(!decoder.isWaiting)
  }

  @Test func escapeThenEscapeIsEscapeAndAnEscapeThatWaits() {
    var decoder = KeyDecoder()
    #expect(decoder.feed([Self.esc, Self.esc]) == [.escape])
    #expect(decoder.isWaiting)
    #expect(decoder.flush() == [.escape])
    #expect(decoder.feed([Self.esc, Self.esc, 0x5B, 0x41]) == [.escape, .up])
  }

  @Test func escapeThenACharacterOfMoreThanOneByteReadsThatCharacter() {
    var decoder = KeyDecoder()
    #expect(decoder.feed([Self.esc] + Array("é".utf8)) == [.character("é")])
    #expect(!decoder.isWaiting)
  }

  @Test func aSequenceThatGoesOnForTooLongIsDroppedAndDecodingContinuesAfterIt() {
    var decoder = KeyDecoder()
    let long = [Self.esc, 0x5B] + [UInt8](repeating: 0x31, count: 100)
    #expect(decoder.feed(long + [0x41] + Array("x".utf8)) == [.character("x")])
    #expect(!decoder.isWaiting)
    // The same over several feeds, with its end in the last.
    #expect(decoder.feed(Array(long[0..<40])) == [])
    #expect(decoder.feed(Array(long[40...])) == [])
    #expect(decoder.isWaiting)
    #expect(decoder.feed([0x7E] + Array("y".utf8)) == [.character("y")])
    #expect(!decoder.isWaiting)
    // A byte that cannot end a sequence ends the skipping and is read.
    #expect(decoder.feed(long + [0x0D]) == [.enter])
    // A sequence just under the limit still is one.
    let short = [Self.esc, 0x5B] + [UInt8](repeating: 0x31, count: 55) + [0x7E]
    #expect(decoder.feed(short) == [])
    #expect(decoder.feed(csi("1;5A")) == [.up])
  }

  @Test func aSequenceThatWasBeingDroppedEndsWithFlush() {
    var decoder = KeyDecoder()
    #expect(decoder.feed([Self.esc, 0x5B] + [UInt8](repeating: 0x31, count: 100)) == [])
    #expect(decoder.isWaiting)
    #expect(decoder.flush() == [])
    #expect(!decoder.isWaiting)
    #expect(decoder.feed(Array("5".utf8)) == [.character("5")])
  }

  @Test func aPasteInOneFeedIsOnePaste() {
    var decoder = KeyDecoder()
    let sent = csi("200~") + Array("made-up text".utf8) + csi("201~")
    #expect(decoder.feed(sent) == [.pasted(Array("made-up text".utf8))])
    #expect(!decoder.isWaiting)
  }

  @Test func aPasteSplitOverFeedsWithTheEndMarkerSplitIsOnePaste() {
    var decoder = KeyDecoder()
    #expect(decoder.feed(csi("200~") + Array("one ".utf8)) == [])
    #expect(decoder.isWaiting)
    #expect(decoder.feed(Array("two".utf8) + [Self.esc, 0x5B, 0x32]) == [])
    #expect(decoder.flush() == [])
    #expect(decoder.isWaiting)
    #expect(decoder.feed(Array("01~".utf8)) == [.pasted(Array("one two".utf8))])
    #expect(!decoder.isWaiting)
  }

  @Test func aPasteKeepsWhatLooksLikeKeys() {
    var decoder = KeyDecoder()
    let body = Array("a".utf8) + csi("A") + [0x0A] + Array("b".utf8)
    #expect(decoder.feed(csi("200~") + body + csi("201~")) == [.pasted(body)])
  }

  @Test func anAlmostEndMarkerStaysInThePaste() {
    var decoder = KeyDecoder()
    let body = csi("20") + Array("x".utf8)
    #expect(decoder.feed(csi("200~") + body + csi("201~")) == [.pasted(body)])
  }

  @Test func keysBeforeAndAfterAPasteComeAround() {
    var decoder = KeyDecoder()
    let sent = Array("a".utf8) + csi("200~") + Array("b".utf8) + csi("201~") + [0x0D]
    #expect(decoder.feed(sent) == [.character("a"), .pasted(Array("b".utf8)), .enter])
  }

  @Test func discardLeavesTheDecoderAsNew() {
    var decoder = KeyDecoder()
    #expect(decoder.feed(csi("200~") + Array("made-up text".utf8)) == [])
    decoder.discard()
    #expect(!decoder.isWaiting)
    #expect(decoder.feed(Array("a".utf8)) == [.character("a")])
  }

  @Test func aThreeByteCharacterSplitOverFeedsIsOne() {
    var decoder = KeyDecoder()
    let bytes = Array("€".utf8)
    #expect(decoder.feed(Array(bytes[0..<1])) == [])
    #expect(decoder.isWaiting)
    #expect(decoder.feed(Array(bytes[1..<2])) == [])
    #expect(decoder.feed(Array(bytes[2...])) == [.character("€")])
    #expect(!decoder.isWaiting)
  }

  @Test func aFourByteCharacterSplitOverFeedsIsOne() {
    var decoder = KeyDecoder()
    let bytes = Array("🔑".utf8)
    #expect(decoder.feed(Array(bytes[0..<3])) == [])
    #expect(decoder.isWaiting)
    #expect(decoder.feed(Array(bytes[3...])) == [.character("🔑")])
  }

  @Test func anUnfinishedCharacterIsDroppedByFlush() {
    var decoder = KeyDecoder()
    #expect(decoder.feed(Array(Array("é".utf8)[0..<1])) == [])
    #expect(decoder.flush() == [.invalid])
    #expect(!decoder.isWaiting)
  }

  @Test func invalidUTF8IsDroppedAsInvalid() {
    var decoder = KeyDecoder()
    // A lone continuation byte, a lead followed by a plain byte, an overlong form, a surrogate and a byte over 0xF4.
    let bytes: [UInt8] = [0x80, 0xE2, 0x61, 0xC0, 0xAF, 0xED, 0xA0, 0x80, 0xFF, 0x62]
    #expect(decoder.feed(bytes) == [.invalid, .character("a"), .invalid, .character("b")])
    #expect(!decoder.isWaiting)
  }

  @Test func controlCharactersAreDroppedAsInvalid() {
    var decoder = KeyDecoder()
    #expect(decoder.feed([0xC2, 0x85, 0xC2, 0x9F, 0x63]) == [.invalid, .character("c")])
  }

  @Test func aPasteOfTheLimitIsAPasteAndOneByteMoreIsTooLarge() {
    var decoder = KeyDecoder()
    let limit = KeyDecoder.pasteLimit
    let body = [UInt8](repeating: 0x78, count: limit)
    #expect(decoder.feed(csi("200~") + body + csi("201~")) == [.pasted(body)])
    #expect(
      decoder.feed(csi("200~") + body + [0x78] + csi("201~") + Array("a".utf8)) == [.pasteTooLarge, .character("a")])
    #expect(!decoder.isWaiting)
  }

  @Test func aPasteThatGrowsOverTheLimitOverFeedsIsTooLargeAndTheRestIsThrownAway() {
    var decoder = KeyDecoder()
    let chunk = [UInt8](repeating: 0x79, count: 10_000)
    #expect(decoder.feed(csi("200~")) == [])
    for _ in 0..<8 { #expect(decoder.feed(chunk) == []) }
    #expect(decoder.isWaiting)
    // What looks like keys, or an end marker that is cut, stays in the paste that is thrown away.
    #expect(decoder.feed(csi("A") + Array("z".utf8) + [Self.esc, 0x5B, 0x32]) == [])
    #expect(decoder.flush() == [])
    #expect(decoder.feed(Array("01~".utf8) + Array("b".utf8)) == [.pasteTooLarge, .character("b")])
    #expect(!decoder.isWaiting)
    // The next paste is a paste again.
    #expect(decoder.feed(csi("200~") + Array("ok".utf8) + csi("201~")) == [.pasted(Array("ok".utf8))])
  }

  @Test func discardLeavesAPasteThatWasTooLargeAsNew() {
    var decoder = KeyDecoder()
    #expect(decoder.feed(csi("200~") + [UInt8](repeating: 0x78, count: KeyDecoder.pasteLimit + 1)) == [])
    decoder.discard()
    #expect(!decoder.isWaiting)
    #expect(decoder.feed(csi("200~") + Array("ok".utf8) + csi("201~")) == [.pasted(Array("ok".utf8))])
  }
}
