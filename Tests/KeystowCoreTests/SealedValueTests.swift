import Foundation
import Testing

@testable import KeystowCore

/// `SealedValue`: that either of its two ways opens it and nothing else does, what reads as one, and that a change
/// to it shows on both ways. Every value and key is made up, and the Mac's keys are keys of software.
@Suite struct SealedValueTests {
  /// What a test seals with: a Mac's keys, a recovery key and a value.
  struct Fixture {
    let keys = try! TestMacKeys()
    let recovery = try! RecoveryKey()
    let value = try! SecretValue(Array("not-a-real-value".utf8))

    func seal(_ value: SecretValue? = nil) throws -> SealedValue {
      try SealedValue.seal(value ?? self.value, to: keys.publicKeys, recovery: recovery.recipient)
    }

    func openWithTheMacsKeys(_ sealed: SealedValue) throws -> SecretValue {
      try sealed.open(curve: keys.curve, lattice: keys.lattice)
    }
  }

  /// The file inside the armor of `sealed`, and a sealed value read from `file` in the armor again.
  private func file(of sealed: SealedValue) throws -> [UInt8] { try AgeArmor.decode(Array(sealed.text.utf8)) }
  private func text(of file: [UInt8]) -> String { AgeArmor.encode(file) }

  private func expectMalformed(_ text: String, _ comment: Comment? = nil) {
    #expect(throws: SealedValue.Failure.malformed, comment) { try SealedValue(text: text) }
  }

  @Test func opensWithTheMacsKeysAndWithTheRecoveryKey() throws {
    let fixture = Fixture()
    let sealed = try fixture.seal()
    #expect(try fixture.openWithTheMacsKeys(sealed) == fixture.value)
    #expect(try sealed.open(with: fixture.recovery) == fixture.value)
  }

  @Test func opensWithNoOtherKeyOfAnyOfTheThreeKinds() throws {
    let fixture = Fixture()
    let other = Fixture()
    let sealed = try fixture.seal()
    #expect(throws: SealedValue.Failure.notOpened) { try sealed.open(with: other.recovery) }
    #expect(throws: SealedValue.Failure.notOpened) {
      try sealed.open(curve: other.keys.curve, lattice: fixture.keys.lattice)
    }
    #expect(throws: SealedValue.Failure.notOpened) {
      try sealed.open(curve: fixture.keys.curve, lattice: other.keys.lattice)
    }
  }

  @Test func isArmoredTextWithTheTwoStanzasInOrder() throws {
    let fixture = Fixture()
    let sealed = try fixture.seal()
    let lines = sealed.text.split(separator: "\n", omittingEmptySubsequences: false)
    #expect(
      lines.first == "-----BEGIN AGE ENCRYPTED FILE-----"
        && lines[lines.count - 2] == "-----END AGE ENCRYPTED FILE-----")
    #expect(sealed.text.utf8.allSatisfy { $0 < 0x80 })
    let header = try AgeHeader(parsing: file(of: sealed))
    #expect(header.stanzas.map(\.type) == ["github.com/craftsamo/keystow/mlkem768p256", "mlkem768x25519"])
    // Most of the text is the two encapsulations of ML-KEM-768, of 1,088 bytes each, in base64 twice over.
    #expect((4400...4700).contains(sealed.text.utf8.count))
  }

  @Test func sealsTheSameValueAnotherWayEveryTime() throws {
    let fixture = Fixture()
    #expect(try fixture.seal() != fixture.seal())
  }

  @Test(arguments: [1, 2, 100, 65_536, 65_537, 200_000])
  func sealsAValueOfAnySize(size: Int) throws {
    let fixture = Fixture()
    let value = try SecretValue((0..<size).map { UInt8(ascii: "a") + UInt8($0 % 26) })
    let sealed = try fixture.seal(value)
    #expect(try sealed.open(with: fixture.recovery) == value)
    #expect(try fixture.openWithTheMacsKeys(sealed) == value)
  }

  @Test func keepsAValueOfSeveralLinesAsItIs() throws {
    let fixture = Fixture()
    let value = try SecretValue(Array("first line\nsecond: é ü 鍵\n\n".utf8))
    #expect(try fixture.openWithTheMacsKeys(fixture.seal(value)) == value)
  }

  @Test func readsBackItsText() throws {
    let fixture = Fixture()
    let sealed = try fixture.seal()
    let read = try SealedValue(text: sealed.text)
    #expect(read == sealed)
    #expect(try read.open(with: fixture.recovery) == fixture.value)
    // The armor may come with the line ends of another system, and still holds the same file.
    let other = try SealedValue(text: sealed.text.replacingOccurrences(of: "\n", with: "\r\n"))
    #expect(try fixture.openWithTheMacsKeys(other) == fixture.value)
  }

  @Test func tellsByItsTagWhichMacsKeysItIsSealedTo() throws {
    let fixture = Fixture()
    let sealed = try fixture.seal()
    #expect(sealed.isSealed(to: fixture.keys.publicKeys))
    #expect(!sealed.isSealed(to: Fixture().keys.publicKeys))
  }

  @Test func refusesATextThatIsNoSealedValue() throws {
    let fixture = Fixture()
    let sealed = try fixture.seal()
    let file = try file(of: sealed)
    let header = try AgeHeader(parsing: file)
    let fileKey = AgeFormat.newFileKey()
    let payload = try AgePayload.seal(fixture.value.data, fileKey: fileKey)
    func textWith(_ stanzas: [AgeStanza]) -> String {
      text(of: AgeHeader.bytes(holding: stanzas, fileKey: fileKey) + payload)
    }
    let mac = header.stanzas[0]
    let recovery = header.stanzas[1]

    expectMalformed("")
    expectMalformed("not-a-real-value")
    expectMalformed(String(decoding: file, as: UTF8.self), "the file without its armor")
    expectMalformed(String(sealed.text.dropFirst()), "an armor that begins otherwise")
    expectMalformed(textWith([recovery, mac]), "the stanzas in the other order")
    expectMalformed(textWith([mac]), "no stanza for a recovery key")
    expectMalformed(textWith([recovery]), "no stanza for a Mac's keys")
    expectMalformed(textWith([mac, recovery, recovery]), "a third stanza")
    expectMalformed(textWith([mac, recovery, AgeStanza(arguments: ["example.com/other"], body: [])]), "a third stanza")
    let withoutATag = AgeStanza(arguments: [mac.type, mac.arguments[2], mac.arguments[3]], body: mac.body)
    expectMalformed(textWith([withoutATag, recovery]), "a stanza for a Mac's keys with no tag")
    expectMalformed(textWith([mac, AgeStanza(arguments: recovery.arguments, body: [])]), "a stanza with no body")
    // A file for a passphrase, as a backup is, in the armor.
    let passphrase = try AgeFile.seal(fixture.value.data, passphrase: Array("made-up".utf8), workFactor: 4)
    expectMalformed(text(of: passphrase), "a file for a passphrase")
  }

  /// The two ways in open the same value or neither: a change to one stanza closes that way, and the MAC closes the
  /// other.
  @Test func isClosedOnBothWaysOnceAStanzaWasChanged() throws {
    let fixture = Fixture()
    let sealed = try fixture.seal()
    let file = try file(of: sealed)
    let header = try AgeHeader(parsing: file)
    let lines = String(decoding: file[..<header.payloadStart], as: UTF8.self)
      .split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    // The body of a stanza is the line before the next stanza, and before the line of the MAC.
    let recoveryBody = try #require(lines.lastIndex { $0.hasPrefix("--- ") }) - 1
    let macBody = try #require(lines.firstIndex { $0.hasPrefix("-> mlkem768x25519") }) - 1
    func changing(line index: Int) throws -> SealedValue {
      var changed = lines
      changed[index] = (changed[index].first == "A" ? "B" : "A") + changed[index].dropFirst()
      let head = Array(changed.joined(separator: "\n").utf8)
      return try SealedValue(text: text(of: head + file[header.payloadStart...]))
    }

    let recoveryChanged = try changing(line: recoveryBody)
    #expect(throws: SealedValue.Failure.notOpened) { try recoveryChanged.open(with: fixture.recovery) }
    #expect(throws: SealedValue.Failure.damaged) { try fixture.openWithTheMacsKeys(recoveryChanged) }

    let macChanged = try changing(line: macBody)
    #expect(throws: SealedValue.Failure.notOpened) { try fixture.openWithTheMacsKeys(macChanged) }
    #expect(throws: SealedValue.Failure.damaged) { try macChanged.open(with: fixture.recovery) }
  }

  @Test func isNotOpenedOnceItsTagOrItsPayloadWasChanged() throws {
    let fixture = Fixture()
    let sealed = try fixture.seal()
    var file = try file(of: sealed)
    let header = try AgeHeader(parsing: file)

    var payloadChanged = file
    payloadChanged[file.count - 1] ^= 1
    let changed = try SealedValue(text: text(of: payloadChanged))
    #expect(throws: SealedValue.Failure.damaged) { try changed.open(with: fixture.recovery) }
    #expect(throws: SealedValue.Failure.damaged) { try fixture.openWithTheMacsKeys(changed) }

    // The tag is the second argument of the first stanza: its first character follows the type and a space.
    let tagStart = AgeHeader.versionLine.count + 1 + "-> ".utf8.count + header.stanzas[0].type.utf8.count + 1
    file[tagStart] = file[tagStart] == UInt8(ascii: "A") ? UInt8(ascii: "B") : UInt8(ascii: "A")
    let retagged = try SealedValue(text: text(of: file))
    #expect(!retagged.isSealed(to: fixture.keys.publicKeys))
    #expect(throws: SealedValue.Failure.damaged) { try retagged.open(with: fixture.recovery) }
    #expect(throws: SealedValue.Failure.damaged) { try fixture.openWithTheMacsKeys(retagged) }
  }

  @Test func refusesAPayloadThatIsNoValue() throws {
    let fixture = Fixture()
    let fileKey = AgeFormat.newFileKey()
    let stanzas = [
      try MacStanza.wrap(fileKey, to: fixture.keys.publicKeys),
      try RecoveryStanza.wrap(fileKey, to: fixture.recovery.recipient),
    ]
    for payload in [[], [0x61, 0x00, 0x62], [0xff, 0xfe]] as [[UInt8]] {
      let file = AgeHeader.bytes(holding: stanzas, fileKey: fileKey) + (try AgePayload.seal(payload, fileKey: fileKey))
      let sealed = try SealedValue(text: text(of: file))
      #expect(throws: SealedValue.Failure.malformed) { try sealed.open(with: fixture.recovery) }
    }
  }
}
