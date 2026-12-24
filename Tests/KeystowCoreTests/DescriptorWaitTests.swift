import Darwin
import KeystowCore
import Testing

/// `DescriptorWait` on pipes.
@Suite struct DescriptorWaitTests {
  @Test func saysThatAPipeWithAByteInItCanBeRead() throws {
    try withPipe { read, write in
      put(1, into: write)
      #expect(DescriptorWait.wait(reading: [read], milliseconds: 5_000) == .ready([read]))
    }
  }

  @Test func timesOutOnAnEmptyPipeAfterAboutTheTimeGiven() throws {
    try withPipe { read, _ in
      let start = ContinuousClock.now
      #expect(DescriptorWait.wait(reading: [read], milliseconds: 50) == .timedOut)
      #expect(ContinuousClock.now - start >= .milliseconds(50))
    }
  }

  @Test func saysThatAPipeAtItsEndCanBeRead() throws {
    var ends: [Int32] = [-1, -1]
    try #require(pipe(&ends) == 0)
    defer { close(ends[0]) }
    close(ends[1])
    #expect(DescriptorWait.wait(reading: [ends[0]], milliseconds: 5_000) == .ready([ends[0]]))
  }

  @Test func saysThatAFullPipeCanBeWrittenOnlyOnceSomethingWasRead() throws {
    try withPipe { read, write in
      try #require(fcntl(write, F_SETFL, fcntl(write, F_GETFL) | O_NONBLOCK) == 0)
      let chunk = [UInt8](repeating: 0, count: 4096)
      while Darwin.write(write, chunk, chunk.count) > 0 {}
      while Darwin.write(write, chunk, 1) > 0 {}
      #expect(DescriptorWait.wait(writing: [write], milliseconds: 20) == .timedOut)
      var taken = [UInt8](repeating: 0, count: 16_384)
      try #require(Darwin.read(read, &taken, taken.count) > 0)
      #expect(DescriptorWait.wait(writing: [write], milliseconds: 5_000) == .ready([write]))
    }
  }

  @Test func namesOnlyTheDescriptorThatIsReady() throws {
    try withPipe { empty, _ in
      try withPipe { read, write in
        put(1, into: write)
        #expect(DescriptorWait.wait(reading: [empty, read], milliseconds: 5_000) == .ready([read]))
      }
    }
  }

  @Test func failsForADescriptorThatIsNotOpen() throws {
    // A number that no other test opens meanwhile, as the lowest free one would be.
    let closed: Int32 = 900
    #expect(fcntl(closed, F_GETFD) == -1)
    #expect(DescriptorWait.wait(reading: [closed], milliseconds: 0) == .failed)
  }

  @Test(arguments: [-1, 5_000] as [Int32])
  func failsForADescriptorThatNoSetHolds(descriptor: Int32) {
    #expect(DescriptorWait.wait(reading: [descriptor], milliseconds: 0) == .failed)
    #expect(DescriptorWait.wait(writing: [descriptor], milliseconds: 0) == .failed)
  }

  @Test func timesOutWithNoDescriptorsAtAll() {
    #expect(DescriptorWait.wait(milliseconds: 20) == .timedOut)
  }

  /// Runs `body` with the ends of a new pipe, for reading and for writing, and closes them when it returns or throws.
  private func withPipe(_ body: (Int32, Int32) throws -> Void) throws {
    var ends: [Int32] = [-1, -1]
    try #require(pipe(&ends) == 0)
    defer {
      for end in ends { close(end) }
    }
    try body(ends[0], ends[1])
  }

  /// Writes `count` bytes into the pipe's writing end `descriptor`.
  private func put(_ count: Int, into descriptor: Int32) {
    let bytes = [UInt8](repeating: 0, count: count)
    #expect(Darwin.write(descriptor, bytes, bytes.count) == count)
  }
}
