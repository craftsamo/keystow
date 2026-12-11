import Testing

@testable import KeystowCore

/// `Bech32` against the test vectors of BIP173 and a key that the age format's specification prints.
@Suite struct Bech32Tests {
  /// Valid texts of BIP173 whose data is whole bytes, each with its prefix and the bytes it holds.
  static let valid: [(text: String, prefix: String, bytes: [UInt8])] = [
    ("A12UEL5L", "a", []),
    ("a12uel5l", "a", []),
    (
      "an83characterlonghumanreadablepartthatcontainsthenumber1andtheexcludedcharactersbio1tt5tgs",
      "an83characterlonghumanreadablepartthatcontainsthenumber1andtheexcludedcharactersbio", []
    ),
    (
      "abcdef1qpzry9x8gf2tvdw0s3jn54khce6mua7lmqqqxw", "abcdef",
      [
        0x00, 0x44, 0x32, 0x14, 0xc7, 0x42, 0x54, 0xb6, 0x35, 0xcf, 0x84, 0x65, 0x3a, 0x56, 0xd7, 0xc6, 0x75, 0xbe,
        0x77, 0xdf,
      ]
    ),
    (
      "11qqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqc8247j", "1",
      [UInt8](repeating: 0, count: 51)
    ),
    ("?1ezyfcl", "?", []),
  ]

  @Test func readsTheValidTextsOfBIP173() throws {
    for (text, prefix, bytes) in Self.valid {
      #expect(try Bech32.decode(text, prefix: prefix) == bytes, "\(text)")
    }
  }

  @Test func writesWhatItReads() throws {
    // The first and the fourth of the texts above, written from their bytes.
    #expect(Bech32.encode([], prefix: "a", uppercase: true) == "A12UEL5L")
    #expect(Bech32.encode([], prefix: "a", uppercase: false) == "a12uel5l")
    let (text, prefix, bytes) = Self.valid[3]
    #expect(Bech32.encode(bytes, prefix: prefix, uppercase: false) == text)
    for size in [1, 2, 3, 4, 5, 31, 32, 33, 1216] {
      let bytes = (0..<size).map { UInt8(truncatingIfNeeded: $0 &* 37 &+ 11) }
      let text = Bech32.encode(bytes, prefix: "example", uppercase: false)
      #expect(try Bech32.decode(text, prefix: "example") == bytes)
      #expect(try Bech32.decode(text.uppercased(), prefix: "example") == bytes)
    }
  }

  /// The X25519 recipient that the age format's specification prints: a text that another program wrote.
  @Test func readsAKeyOfTheAgeFormatAndWritesItBack() throws {
    let recipient = "age1zvkyg2lqzraa2lnjvqej32nkuu0ues2s82hzrye869xeexvn73equnujwj"
    let bytes = try Bech32.decode(recipient, prefix: "age")
    #expect(bytes.count == 32)
    #expect(Bech32.encode(bytes, prefix: "age", uppercase: false) == recipient)
  }

  @Test func refusesTheInvalidTextsOfBIP173() {
    // No separator, no prefix before it, a character that is not of the alphabet, a checksum that is too short, and
    // a checksum worked out from the prefix in upper case.
    let invalid: [(text: String, prefix: String)] = [
      ("pzry9x0s0muk", "pzry9x0s0muk"), ("1pzry9x0s0muk", "x"), ("x1b4n0q5v", "x"), ("li1dgmt3", "li"),
      ("A1G7SGD8", "a"),
    ]
    for (text, prefix) in invalid {
      #expect(throws: Bech32.Failure.self, "\(text)") { try Bech32.decode(text, prefix: prefix) }
    }
  }

  @Test func tellsAWrongCharacterFromAnotherKindOfText() {
    let text = Bech32.encode([1, 2, 3, 4, 5], prefix: "example", uppercase: false)
    var changed = Array(text)
    changed[changed.count - 8] = changed[changed.count - 8] == "q" ? "p" : "q"
    #expect(throws: Bech32.Failure.checksum) { try Bech32.decode(String(changed), prefix: "example") }
    #expect(throws: Bech32.Failure.checksum) { try Bech32.decode(String(text.dropLast()), prefix: "example") }
    #expect(throws: Bech32.Failure.checksum) { try Bech32.decode(text + "q", prefix: "example") }

    #expect(throws: Bech32.Failure.notOfThisKind) { try Bech32.decode(text, prefix: "another") }
    #expect(throws: Bech32.Failure.notOfThisKind) {
      try Bech32.decode("Example" + text.dropFirst(7), prefix: "example")
    }
    #expect(throws: Bech32.Failure.notOfThisKind) { try Bech32.decode(text.dropLast() + "b", prefix: "example") }
    #expect(throws: Bech32.Failure.notOfThisKind) { try Bech32.decode("", prefix: "example") }
  }

  @Test func refusesBitsLeftOverThatAreNotPadding() throws {
    // Two values of five bits hold one byte and two bits of padding, which must be zero.
    let padded = Bech32.text(of: [31, 28], prefix: "example", uppercase: false)
    #expect(padded == Bech32.encode([0xff], prefix: "example", uppercase: false))
    #expect(try Bech32.decode(padded, prefix: "example") == [0xff])
    let notZero = Bech32.text(of: [31, 29], prefix: "example", uppercase: false)
    #expect(throws: Bech32.Failure.notOfThisKind) { try Bech32.decode(notZero, prefix: "example") }
    // One value alone holds no byte, and is more than padding.
    let tooMuch = Bech32.text(of: [0], prefix: "example", uppercase: false)
    #expect(throws: Bech32.Failure.notOfThisKind) { try Bech32.decode(tooMuch, prefix: "example") }
  }
}
