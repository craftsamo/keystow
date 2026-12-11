import Foundation
import Testing

@testable import KeystowCore

/// `AgeFile.seal` and `AgeFile.open`: the round trip, the shape of what is written and each way a file is refused.
/// Every passphrase and payload is made up, and every seal is at a work factor that costs next to nothing.
@Suite struct AgeFileTests {
  static let passphrase = Array("not-a-real-passphrase".utf8)
  /// The work factor of the files that the tests seal: scrypt's N is 16.
  static let factor = 4
  static let chunkSize = 64 * 1024
  static let tagSize = 16
  static let nonceSize = 16
  /// The length of a 16-byte salt and of a 32-byte key or MAC in base64 without padding.
  static let saltTextLength = 22
  static let keyTextLength = 43

  /// A file that `seal` wrote, taken apart into the four lines of its header and the rest.
  struct Sealed {
    var lines: [String]
    var payload: [UInt8]

    init(_ file: [UInt8]) {
      let feeds = file.indices.filter { file[$0] == UInt8(ascii: "\n") }
      lines = String(decoding: file[..<feeds[3]], as: UTF8.self).split(separator: "\n").map(String.init)
      payload = Array(file[(feeds[3] + 1)...])
    }

    var bytes: [UInt8] { Array((lines.joined(separator: "\n") + "\n").utf8) + payload }
    /// The words of the stanza's line: `->`, `scrypt`, the salt and the work factor.
    var stanza: [String] {
      get { lines[1].split(separator: " ").map(String.init) }
      set { lines[1] = newValue.joined(separator: " ") }
    }
  }

  private func payload(_ size: Int) -> [UInt8] { (0..<size).map { UInt8(truncatingIfNeeded: $0 &* 31) } }

  private func seal(_ size: Int = 10) throws -> Sealed {
    Sealed(try AgeFile.seal(payload(size), passphrase: Self.passphrase, workFactor: Self.factor))
  }

  private func expectRefused(_ failure: AgeFile.Failure, _ file: [UInt8]) {
    #expect(throws: failure) { try AgeFile.open(file, passphrase: Self.passphrase) }
  }

  @Test(arguments: [0, 1, 65_535, 65_536, 65_537, 131_072, 200_000])
  func opensWhatItSealed(size: Int) throws {
    let file = try AgeFile.seal(payload(size), passphrase: Self.passphrase, workFactor: Self.factor)
    #expect(try AgeFile.open(file, passphrase: Self.passphrase) == payload(size))
  }

  @Test(arguments: [0, 1, 65_536, 65_537, 131_072, 200_000])
  func writesTheHeaderAndTheChunksThatTheFormatHas(size: Int) throws {
    let sealed = try seal(size)
    let stanza = sealed.stanza
    #expect(sealed.lines[0] == "age-encryption.org/v1")
    #expect(stanza.count == 4 && stanza[0] == "->" && stanza[1] == "scrypt")
    #expect(stanza[2].count == Self.saltTextLength && stanza[3] == String(Self.factor))
    #expect(sealed.lines[2].count == Self.keyTextLength)
    #expect(sealed.lines[3].hasPrefix("--- ") && sealed.lines[3].count == 4 + Self.keyTextLength)
    let chunks = max(1, (size + Self.chunkSize - 1) / Self.chunkSize)
    #expect(sealed.payload.count == Self.nonceSize + size + chunks * Self.tagSize)
  }

  @Test func writesADifferentFileEveryTime() throws {
    #expect(try seal().bytes != seal().bytes)
  }

  @Test func refusesAnotherPassphrase() throws {
    let file = try seal().bytes
    #expect(throws: AgeFile.Failure.wrongPassphrase) { try AgeFile.open(file, passphrase: Array("another".utf8)) }
  }

  @Test func refusesAHeaderThatWasChanged() throws {
    // The salt and the MAC are random, so the character that takes the first one's place depends on what it is.
    var salt = try seal()
    var stanza = salt.stanza
    stanza[2] = (stanza[2].first == "A" ? "B" : "A") + stanza[2].dropFirst()
    salt.stanza = stanza
    expectRefused(.wrongPassphrase, salt.bytes)

    var factor = try seal()
    stanza = factor.stanza
    stanza[3] = String(Self.factor + 1)
    factor.stanza = stanza
    expectRefused(.wrongPassphrase, factor.bytes)

    var mac = try seal()
    mac.lines[3] = "--- " + (mac.lines[3].dropFirst(4).first == "A" ? "B" : "A") + mac.lines[3].dropFirst(5)
    expectRefused(.damaged, mac.bytes)
  }

  @Test func refusesAPayloadThatWasChangedCutOrAddedTo() throws {
    let size = Self.chunkSize + 100
    let sealed = try seal(size)
    var changed = sealed
    changed.payload[Self.nonceSize + 5] ^= 1
    expectRefused(.damaged, changed.bytes)
    var nonce = sealed
    nonce.payload[0] ^= 1
    expectRefused(.damaged, nonce.bytes)

    let firstChunkEnd = Self.nonceSize + Self.chunkSize + Self.tagSize
    for length in [firstChunkEnd, firstChunkEnd + 10, Self.nonceSize + 10, Self.nonceSize, 5, 0] {
      var cut = sealed
      cut.payload = Array(cut.payload.prefix(length))
      expectRefused(.damaged, cut.bytes)
    }
    var added = sealed
    added.payload += [0]
    expectRefused(.damaged, added.bytes)
  }

  @Test func refusesTheArmoredForm() throws {
    expectRefused(.armored, Array("-----BEGIN AGE ENCRYPTED FILE-----\nYWdl\n-----END AGE ENCRYPTED FILE-----\n".utf8))
  }

  @Test func refusesAFileThatIsNotOnePassphrase() throws {
    var other = try seal()
    other.lines[1] = "-> X25519 " + other.stanza[2]
    expectRefused(.notOnePassphrase, other.bytes)

    var uppercase = try seal()
    uppercase.lines[1] = uppercase.lines[1].replacingOccurrences(of: "scrypt", with: "Scrypt")
    expectRefused(.notOnePassphrase, uppercase.bytes)

    var double = try seal()
    double.lines.insert(contentsOf: double.lines[1...2], at: 3)
    expectRefused(.notOnePassphrase, double.bytes)
  }

  /// No clock is needed to show that scrypt is not computed: at this work factor it would take 8 GiB and, in a debug
  /// build, minutes.
  @Test func refusesAWorkFactorThatIsTooLargeWithoutComputingIt() throws {
    var sealed = try seal()
    var stanza = sealed.stanza
    stanza[3] = String(AgeFile.largestWorkFactor + 1)
    sealed.stanza = stanza
    expectRefused(.workFactorTooLarge, sealed.bytes)
  }

  @Test func refusesAHeaderThatTheFormatDoesNotAllow() throws {
    let stray = try seal().stanza[2].dropLast() + "B"
    let edits: [(inout Sealed) -> Void] = [
      { $0.stanza[3] = "0" + String(Self.factor) },
      { $0.stanza[3] = "0" },
      { $0.stanza[3] = "-1" },
      { $0.stanza[3] = "99999999999999999999" },
      { $0.stanza.removeLast() },
      { $0.stanza[2] += "==" },
      { $0.stanza[2] = String(stray) },
      { $0.stanza[2] = String(repeating: "A", count: 20) },
      { $0.stanza.append("extra") },
      { $0.lines[0] = "age-encryption.org/v2" },
      { $0.lines[2] += "=" },
      { $0.lines[2] = String($0.lines[2].dropLast()) },
      { $0.lines[3] = "---  " + $0.lines[3].dropFirst(4) },
      { $0.lines[3] = "-- " + $0.lines[3].dropFirst(4) },
      { $0.lines[3] = String($0.lines[3].dropLast()) },
      // A second stanza with no body: a header is read whole before its stanzas are counted.
      { $0.lines.insert($0.lines[1], at: 3) },
    ]
    for edit in edits {
      var sealed = try seal()
      edit(&sealed)
      expectRefused(.malformedHeader, sealed.bytes)
    }
    let crlf = try seal().bytes.flatMap { $0 == UInt8(ascii: "\n") ? [UInt8(ascii: "\r"), $0] : [$0] }
    expectRefused(.malformedHeader, crlf)
  }

  @Test func refusesAHeaderThatIsCutOff() throws {
    let sealed = try seal()
    let file = sealed.bytes
    let headerEnd = file.count - sealed.payload.count
    for length in [0, 10, 22, 30, headerEnd - 1] {
      expectRefused(.malformedHeader, Array(file.prefix(length)))
    }
  }

  /// `checkHeader` and `open` refuse `file` alike, and `open` has no passphrase to ask for in either case.
  private func expectHeaderRefused(_ failure: AgeFile.Failure, _ file: [UInt8]) {
    #expect(throws: failure) { try AgeFile.checkHeader(file) }
    expectRefused(failure, file)
  }

  @Test func checksTheHeaderOfWhatItSealedWithoutAPassphrase() throws {
    for size in [0, 10, Self.chunkSize + 1] { try AgeFile.checkHeader(try seal(size).bytes) }
  }

  @Test func passesAHeaderThatOnlyAPassphraseOrThePayloadCanRefuse() throws {
    var salt = try seal()
    var stanza = salt.stanza
    stanza[2] = (stanza[2].first == "A" ? "B" : "A") + stanza[2].dropFirst()
    salt.stanza = stanza
    try AgeFile.checkHeader(salt.bytes)
    expectRefused(.wrongPassphrase, salt.bytes)

    var changed = try seal()
    changed.payload[Self.nonceSize + 5] ^= 1
    try AgeFile.checkHeader(changed.bytes)
    expectRefused(.damaged, changed.bytes)

    var mac = try seal()
    mac.lines[3] = "--- " + (mac.lines[3].dropFirst(4).first == "A" ? "B" : "A") + mac.lines[3].dropFirst(5)
    try AgeFile.checkHeader(mac.bytes)
    expectRefused(.damaged, mac.bytes)
  }

  @Test func refusesTheArmoredFormInTheHeaderCheck() {
    expectHeaderRefused(
      .armored, Array("-----BEGIN AGE ENCRYPTED FILE-----\nYWdl\n-----END AGE ENCRYPTED FILE-----\n".utf8))
  }

  @Test func refusesAHeaderThatIsNotForOnePassphraseInTheHeaderCheck() throws {
    var other = try seal()
    other.lines[1] = "-> X25519 " + other.stanza[2]
    expectHeaderRefused(.notOnePassphrase, other.bytes)

    var double = try seal()
    double.lines.insert(contentsOf: double.lines[1...2], at: 3)
    expectHeaderRefused(.notOnePassphrase, double.bytes)
  }

  @Test func refusesAWorkFactorThatIsTooLargeInTheHeaderCheck() throws {
    for factor in [AgeFile.largestWorkFactor + 1, 99] {
      var sealed = try seal()
      sealed.stanza[3] = String(factor)
      expectHeaderRefused(.workFactorTooLarge, sealed.bytes)
    }
  }

  @Test func refusesAHeaderThatTheFormatDoesNotAllowInTheHeaderCheck() throws {
    let edits: [(inout Sealed) -> Void] = [
      { $0.stanza[3] = "0" },
      { $0.stanza.removeLast() },
      { $0.lines[0] = "age-encryption.org/v2" },
      { $0.lines[2] += "=" },
      { $0.lines[3] = String($0.lines[3].dropLast()) },
    ]
    for edit in edits {
      var sealed = try seal()
      edit(&sealed)
      expectHeaderRefused(.malformedHeader, sealed.bytes)
    }
    let sealed = try seal()
    let file = sealed.bytes
    for length in [0, 10, file.count - sealed.payload.count - 1] {
      expectHeaderRefused(.malformedHeader, Array(file.prefix(length)))
    }
  }

  @Test func tellsAnAgeFileFromAnother() throws {
    #expect(AgeFile.isAgeFile(try seal().bytes))
    #expect(AgeFile.isAgeFile(Array("-----BEGIN AGE ENCRYPTED FILE-----\n".utf8)))
    #expect(!AgeFile.isAgeFile(Array("{\"version\": 1}".utf8)))
    #expect(!AgeFile.isAgeFile([]))
  }
}
