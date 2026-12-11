import Foundation
import Testing

@testable import KeystowCore

/// `AgeArmor`: what it writes, that it reads it back, what it refuses, and the format's test vectors for the armor.
@Suite struct AgeArmorTests {
  static let first = "-----BEGIN AGE ENCRYPTED FILE-----"
  static let last = "-----END AGE ENCRYPTED FILE-----"

  private func bytes(_ size: Int) -> [UInt8] { (0..<size).map { UInt8(truncatingIfNeeded: $0 &* 29 &+ 3) } }

  private func decode(_ text: String) throws -> [UInt8] { try AgeArmor.decode(Array(text.utf8)) }

  private func expectRefused(_ text: String, _ comment: Comment? = nil) {
    #expect(throws: AgeArmor.Malformed(), comment) { try decode(text) }
  }

  @Test(arguments: [0, 1, 2, 3, 47, 48, 49, 95, 96, 97, 4545])
  func readsBackWhatItWrote(size: Int) throws {
    #expect(try decode(AgeArmor.encode(bytes(size))) == bytes(size))
  }

  @Test func writesTheTwoLinesAndBase64In64Columns() {
    let lines = AgeArmor.encode(bytes(100)).split(separator: "\n", omittingEmptySubsequences: false)
    #expect(lines.first.map(String.init) == Self.first)
    #expect(lines.map(\.count) == [34, 64, 64, 8, 32, 0])
    #expect(lines[4] == Self.last)
    #expect(lines[3].hasSuffix("=="))
    // 48 bytes fill a line of base64, and no empty line follows it.
    #expect(AgeArmor.encode(bytes(48)).split(separator: "\n", omittingEmptySubsequences: false).count == 4)
    #expect(AgeArmor.encode([]) == Self.first + "\n" + Self.last + "\n")
  }

  @Test func readsWhatDiffersOnlyInWhatTheFormatAllows() throws {
    let armored = AgeArmor.encode(bytes(100))
    #expect(try decode(armored.replacingOccurrences(of: "\n", with: "\r\n")) == bytes(100))
    #expect(try decode(String(armored.dropLast())) == bytes(100))
    #expect(try decode(" \n\t\n\r\n" + armored + "\n  \t\n") == bytes(100))
  }

  @Test func refusesAnythingAroundTheArmorButWhiteSpace() {
    let armored = AgeArmor.encode(bytes(100))
    expectRefused("note\n" + armored)
    expectRefused(armored + "note\n")
    expectRefused(" " + armored, "white space on the first line")
    expectRefused(String(repeating: "\n", count: AgeArmor.mostWhitespace + 1) + armored)
    expectRefused(armored + String(repeating: " ", count: AgeArmor.mostWhitespace))
  }

  @Test func refusesLinesThatStrictPEMDoesNotHave() {
    let lines = AgeArmor.encode(bytes(100)).split(separator: "\n").map(String.init)
    func joined(_ changed: [String]) -> String { changed.joined(separator: "\n") + "\n" }

    expectRefused(joined(Array(lines.dropLast())), "no last line")
    expectRefused(joined(Array(lines.dropFirst())), "no first line")
    expectRefused(joined([lines[0], "", lines[1], lines[2], lines[3], lines[4]]), "an empty line")
    expectRefused(joined([lines[0], lines[1], lines[3], lines[2], lines[4]]), "a short line that is not the last")
    expectRefused(joined([lines[0], lines[1] + lines[2], lines[3], lines[4]]), "a line of 128 columns")
    expectRefused(joined([lines[0], "Comment: none", lines[1], lines[2], lines[3], lines[4]]), "a header of PEM")
    expectRefused(joined([lines[0], lines[1], lines[2], lines[3] + " ", lines[4]]), "white space after a line")
    expectRefused(joined([lines[0], lines[1], lines[2], String(lines[3].dropLast(2)), lines[4]]), "no padding")
    expectRefused(joined([lines[0].lowercased()] + lines.dropFirst()), "another first line")
    expectRefused(joined(lines.dropLast() + ["-----END AGE ENCRYPTED FILES-----"]), "another last line")
  }

  @Test func refusesBase64ThatIsNotCanonical() {
    // One byte is two characters and two of padding, and the second character's last four bits must be zero.
    #expect(AgeArmor.encode([0]) == Self.first + "\nAA==\n" + Self.last + "\n")
    expectRefused(Self.first + "\nAB==\n" + Self.last + "\n")
    expectRefused(Self.first + "\nAA=\n" + Self.last + "\n")
    expectRefused(Self.first + "\nA=A=\n" + Self.last + "\n")
  }

  @Test func readsTheArmorVectorsAsTheFormatSays() throws {
    let vectors = try AgeVector.all(withPrefix: "armor")
    #expect(vectors.count == 37)
    for vector in vectors {
      guard vector.expectation != "armor failure" else {
        #expect(throws: AgeArmor.Malformed(), "\(vector.name)") { try AgeArmor.decode(vector.file) }
        continue
      }
      let file = try AgeArmor.decode(vector.file)
      guard vector.expectation != "header failure" else {
        #expect(throws: AgeHeader.Malformed(), "\(vector.name)") { try AgeHeader(parsing: file) }
        continue
      }
      // Whether a recipient matches is not the armor's to say: with the file key, every other vector has a header
      // that reads and a MAC that holds.
      let header = try AgeHeader(parsing: file)
      #expect(header.isAuthentic(in: file, fileKey: vector.fileKey), "\(vector.name)")
      switch vector.expectation {
      case "payload failure":
        #expect(throws: AgePayload.Damaged(), "\(vector.name)") {
          try AgePayload.open(file[header.payloadStart...], fileKey: vector.fileKey)
        }
      case "success":
        let opened = try AgePayload.open(file[header.payloadStart...], fileKey: vector.fileKey)
        #expect(AgeVector.hash(opened) == vector.payloadHash, "\(vector.name)")
      case "no match":
        break
      default:
        Issue.record("\(vector.name) expects \(vector.expectation), which this test does not know")
      }
    }
  }
}
