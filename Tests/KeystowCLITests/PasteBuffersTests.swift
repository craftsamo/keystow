import Testing

@testable import KeystowCLI

/// The buffer of a paste: the decoder fills it, and whoever is given it wipes it.
@Suite struct PasteBuffersTests {
  @Test func everyoneWhoIsGivenAPasteWipesIt() throws {
    func buffer() -> SecretBytes { SecretBytes(copying: Array("one line".utf8)) }
    var tooLong = TextInput()
    let text = buffer()
    #expect(tooLong.handle(.paste(text)) == .taken && text.isEmpty)
    let refused = SecretBytes(copying: Array("a\nb".utf8))
    #expect(tooLong.handle(.paste(refused)) == .refused("a field holds one line") && refused.isEmpty)
    // A row that takes no paste, and the keys that browse the tree, leave the buffer to be wiped by the form and the state.
    var form = ItemForm(.newItem(folder: ""))
    let ignored = buffer()
    _ = form.handle(.paste(ignored))
    #expect(ignored.isEmpty)
    var state = InterfaceState(snapshot: InterfaceFixtures.snapshot())
    let browsing = buffer()
    _ = state.handle(.paste(browsing), layout: InterfaceLayout(size: .init(columns: 100, lines: 24)))
    #expect(browsing.isEmpty)
    let tooSmall = buffer()
    _ = state.handle(.paste(tooSmall), layout: InterfaceLayout(size: .init(columns: 30, lines: 5)))
    #expect(tooSmall.isEmpty)
  }

  @Test func theDecoderHandsOverABufferForEachPasteAndKeepsNoneOfIt() throws {
    var decoder = KeyDecoder()
    let start: [UInt8] = [0x1B, 0x5B, 0x32, 0x30, 0x30, 0x7E]
    let end: [UInt8] = [0x1B, 0x5B, 0x32, 0x30, 0x31, 0x7E]
    let first = decoder.feed(start + Array("one".utf8) + end)
    let second = decoder.feed(start + Array("two".utf8) + end)
    guard case .paste(let one)? = first.first, case .paste(let two)? = second.first else {
      Issue.record("a paste did not come")
      return
    }
    one.wipe()
    #expect(one.isEmpty && sameBytes(two, "two"))
    _ = decoder.feed(start + Array("three".utf8))
    decoder.discard()
    #expect(decoder.feed(start + Array("four".utf8) + end) == [.pasted("four")])
  }

  @Test func aPasteShowsNothingWhenPrintedDumpedOrReflected() {
    let key = Key.pasted("not-a-real-value")
    #expect(!String(describing: key).contains("not-a-real"))
    #expect(!String(reflecting: [key]).contains("not-a-real"))
    var dumped = ""
    dump(key, to: &dumped)
    #expect(!dumped.contains("not-a-real"))
  }
}
