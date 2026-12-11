import Foundation
import Testing

@testable import KeystowCore

/// `AgeHeader`: what it writes, that it reads it back, and the format's test vectors for a header, which it is given
/// with the file key that each vector names.
@Suite struct AgeHeaderTests {
  static let fileKey = [UInt8](repeating: 7, count: AgeFormat.fileKeySize)

  private func body(_ size: Int) -> [UInt8] { (0..<size).map { UInt8(truncatingIfNeeded: $0 &* 13 &+ 5) } }

  private func lines(_ header: [UInt8]) -> [String] {
    String(decoding: header, as: UTF8.self).split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
  }

  @Test(arguments: [0, 1, 47, 48, 49, 96, 100, 1120])
  func readsBackTheStanzaThatItWrote(size: Int) throws {
    let stanza = AgeStanza(arguments: ["example.com/kind", "first", "second"], body: body(size))
    let bytes = AgeHeader.bytes(holding: [stanza], fileKey: Self.fileKey)
    let header = try AgeHeader(parsing: bytes + [1, 2, 3])
    #expect(header.stanzas == [stanza])
    #expect(header.payloadStart == bytes.count)
    #expect(header.isAuthentic(in: bytes, fileKey: Self.fileKey))
  }

  @Test func writesABodyInLinesOf64ColumnsThatEndWithAShorterOne() {
    func bodyLines(_ size: Int) -> [Int] {
      let header = AgeHeader.bytes(holding: [AgeStanza(arguments: ["kind"], body: body(size))], fileKey: Self.fileKey)
      return lines(header).dropFirst(2).dropLast(2).map(\.count)
    }
    #expect(bodyLines(0) == [0])
    #expect(bodyLines(32) == [43])
    #expect(bodyLines(47) == [63])
    // 48 bytes fill a line, so an empty line ends the body.
    #expect(bodyLines(48) == [64, 0])
    #expect(bodyLines(100) == [64, 64, 6])
  }

  @Test func writesTheVersionTheStanzasInOrderAndTheMAC() throws {
    let stanzas = [
      AgeStanza(arguments: ["one", "a"], body: body(3)), AgeStanza(arguments: ["two"], body: body(60)),
    ]
    let bytes = AgeHeader.bytes(holding: stanzas, fileKey: Self.fileKey)
    let written = lines(bytes)
    #expect(written[0] == "age-encryption.org/v1")
    #expect(written[1] == "-> one a")
    #expect(written[3] == "-> two")
    #expect(written[written.count - 2].hasPrefix("--- ") && written[written.count - 2].count == 4 + 43)
    #expect(written.last == "")
    #expect(try AgeHeader(parsing: bytes).stanzas == stanzas)
  }

  @Test func tellsAHeaderThatWasChangedByItsMAC() throws {
    let bytes = AgeHeader.bytes(
      holding: [AgeStanza(arguments: ["kind", "argument"], body: body(32))], fileKey: Self.fileKey)
    var changed = bytes
    // The last character of the argument, which is still a visible one afterwards.
    let index = try #require(bytes.firstIndex(of: UInt8(ascii: "\n")).map { $0 + 1 + "-> kind argumen".utf8.count })
    changed[index] = UInt8(ascii: "T")
    let header = try AgeHeader(parsing: changed)
    #expect(!header.isAuthentic(in: changed, fileKey: Self.fileKey))
    #expect(!(try AgeHeader(parsing: bytes)).isAuthentic(in: bytes, fileKey: [UInt8](repeating: 8, count: 16)))
  }

  @Test func refusesAHeaderWithNoStanza() {
    let bytes = AgeHeader.bytes(holding: [], fileKey: Self.fileKey)
    #expect(throws: AgeHeader.Malformed()) { try AgeHeader(parsing: bytes) }
  }

  /// The vectors for the header itself: its first line, its stanzas and its MAC. None of their failures depends on
  /// who a stanza is for, so the file key that a vector names stands in for a recipient.
  static func headerVectors() throws -> [AgeVector] {
    let names = ["empty", "header_crlf", "version_unsupported"]
    return try AgeVector.all().filter {
      $0.name.hasPrefix("stanza") || $0.name.hasPrefix("hmac") || names.contains($0.name)
    }
  }

  @Test func readsTheHeaderVectorsAsTheFormatSays() throws {
    let vectors = try Self.headerVectors()
    #expect(vectors.count == 25)
    for vector in vectors {
      switch vector.expectation {
      case "header failure":
        #expect(throws: AgeHeader.Malformed(), "\(vector.name)") { try AgeHeader(parsing: vector.file) }
      case "HMAC failure":
        let header = try AgeHeader(parsing: vector.file)
        #expect(!header.isAuthentic(in: vector.file, fileKey: vector.fileKey), "\(vector.name)")
      case "success":
        let header = try AgeHeader(parsing: vector.file)
        #expect(header.isAuthentic(in: vector.file, fileKey: vector.fileKey), "\(vector.name)")
        let opened = try AgePayload.open(vector.file[header.payloadStart...], fileKey: vector.fileKey)
        #expect(AgeVector.hash(opened) == vector.payloadHash, "\(vector.name)")
      default:
        Issue.record("\(vector.name) expects \(vector.expectation), which this test does not know")
      }
    }
  }
}
