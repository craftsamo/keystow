import Testing

@testable import KeystowCLI

@Suite struct SecretBytesTests {
  private let text = "not-a-real-value é"

  @Test func holdsACopyOfWhatItIsGivenAndAppendsAndReadsIt() {
    var given = Array(text.utf8)
    let buffer = SecretBytes(copying: given)
    for index in given.indices { given[index] = 0 }
    #expect(sameBytes(buffer, text) && buffer.count == text.utf8.count && !buffer.isEmpty)
    buffer.append(contentsOf: Array("!".utf8))
    #expect(sameBytes(buffer, text + "!"))
    #expect(SecretBytes().isEmpty)
  }

  @Test func removeLastOverwritesWhatItRemovesInPlace() {
    let buffer = SecretBytes(copying: Array("abcdef".utf8))
    // The pointer is kept past its use to look at storage that the buffer still owns: removing keeps the capacity.
    let tail = buffer.withBytes { UnsafeRawPointer($0.baseAddress!.advanced(by: 3)) }
    buffer.removeLast(3)
    #expect(sameBytes(buffer, "abc"))
    #expect((0..<3).allSatisfy { tail.load(fromByteOffset: $0, as: UInt8.self) == 0 })
    buffer.removeLast(10)
    #expect(buffer.isEmpty)
  }

  @Test func wipeEmptiesTheBufferAndItCanBeFilledAgain() {
    let buffer = SecretBytes(copying: Array(text.utf8))
    buffer.wipe()
    #expect(buffer.isEmpty)
    buffer.append(contentsOf: Array("next".utf8))
    #expect(sameBytes(buffer, "next"))
  }

  @Test func aLongValueSurvivesGrowingIntoNewStorage() {
    let buffer = SecretBytes()
    for _ in 0..<2000 { buffer.append(contentsOf: Array("xyz".utf8)) }
    #expect(sameBytes(buffer, String(repeating: "xyz", count: 2000)))
  }

  @Test func twoBuffersAreEqualWhenTheyHoldTheSameBytes() {
    let one = SecretBytes(copying: Array(text.utf8))
    #expect(one == SecretBytes(copying: Array(text.utf8)) && one == one)
    #expect(one != SecretBytes(copying: Array("other".utf8)) && one != SecretBytes())
  }

  @Test func itShowsNothingWhenPrintedDumpedOrReflected() {
    let buffer = SecretBytes(copying: Array("not-a-real-value".utf8))
    #expect(String(describing: buffer) == "<value>" && String(reflecting: buffer) == "<value>")
    var dumped = ""
    dump(buffer, to: &dumped)
    #expect(!dumped.contains("not-a-real"))
  }

  @Test func theValueIsACopyThatWipeLeavesAlone() throws {
    let buffer = SecretBytes(copying: Array(text.utf8))
    let value = try buffer.secretValue()
    buffer.wipe()
    #expect(sameBytes(value, text))
    #expect(throws: (any Error).self) { try buffer.secretValue() }
  }
}
