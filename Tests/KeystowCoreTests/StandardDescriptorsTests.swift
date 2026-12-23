import Darwin
import Foundation
import KeystowCore
import Synchronization
import Testing

/// Writing to descriptors. Every descriptor here is a pipe's or a number that is free, never a standard stream of the
/// test process.
@Suite struct StandardDescriptorsTests {
  /// Far more than a pipe holds.
  private static let size = 1 << 20

  /// How long a reader leaves a pipe to fill before it reads.
  private static let readerDelay: useconds_t = 20_000

  /// A number that is above any that the tests' files take, so that it stays free once it is closed.
  private static let freeNumber: Int32 = 200

  /// What a reading thread got from a pipe.
  private final class Received: Sendable {
    let bytes = Mutex<[UInt8]>([])
  }

  /// The two ends of a new pipe.
  private static func makePipe() throws -> (read: Int32, write: Int32) {
    var ends: [Int32] = [-1, -1]
    try #require(pipe(&ends) == 0)
    return (ends[0], ends[1])
  }

  @Test(arguments: [false, true])
  func writesMoreThanAPipeHoldsInFull(nonBlocking: Bool) throws {
    let ends = try Self.makePipe()
    defer { close(ends.read) }
    if nonBlocking { try #require(fcntl(ends.write, F_SETFL, fcntl(ends.write, F_GETFL) | O_NONBLOCK) == 0) }
    let bytes: [UInt8] = (0..<Self.size).map { (index: Int) -> UInt8 in UInt8(truncatingIfNeeded: index % 251) }
    let received = Received()
    let finished = DispatchSemaphore(value: 0)
    let reading = ends.read
    Thread.detachNewThread {
      usleep(Self.readerDelay)
      var chunk = [UInt8](repeating: 0, count: 4096)
      while true {
        let count = read(reading, &chunk, chunk.count)
        guard count > 0 else { break }
        received.bytes.withLock { $0.append(contentsOf: chunk[..<count]) }
      }
      finished.signal()
    }
    let written = StandardDescriptors.write(bytes, to: ends.write)
    close(ends.write)
    finished.wait()
    #expect(written)
    #expect(received.bytes.withLock { $0 } == bytes)
  }

  @Test func doesNotWriteToAClosedDescriptor() throws {
    let ends = try Self.makePipe()
    defer { close(ends.read) }
    let closed = fcntl(ends.write, F_DUPFD, Self.freeNumber)
    try #require(closed >= Self.freeNumber)
    close(closed)
    close(ends.write)
    #expect(!StandardDescriptors.write([1], to: closed))
  }

  @Test func doesNotWriteToADescriptorThatIsOpenForReadingOnly() throws {
    let ends = try Self.makePipe()
    defer {
      close(ends.read)
      close(ends.write)
    }
    #expect(!StandardDescriptors.write([1], to: ends.read))
  }

  @Test func writingNoBytesSucceedsWhereverItWouldGo() {
    #expect(StandardDescriptors.write([], to: -1))
  }

  /// The tests that change the process's action for SIGPIPE, one at a time.
  @Suite(.serialized) struct MessageTests {
    /// The parts of an action for a signal.
    private struct Action: Equatable {
      let handler: Int
      let mask: sigset_t
      let flags: Int32

      init(_ action: sigaction) {
        handler = unsafeBitCast(action.__sigaction_u.__sa_handler, to: Int.self)
        mask = action.sa_mask
        flags = action.sa_flags
      }
    }

    /// The process's action for SIGPIPE.
    private func current() -> Action {
      var action = sigaction()
      sigaction(SIGPIPE, nil, &action)
      return Action(action)
    }

    /// Runs `body` with the action `handler` for SIGPIPE, and puts back what the process had.
    private func handlingPipe(_ handler: sig_t?, _ body: () throws -> Void) rethrows {
      var action = sigaction()
      action.__sigaction_u.__sa_handler = handler
      sigemptyset(&action.sa_mask)
      var former = sigaction()
      sigaction(SIGPIPE, &action, &former)
      defer { sigaction(SIGPIPE, &former, nil) }
      try body()
    }

    @Test(arguments: [false, true])
    func dropsAMessageThatNobodyReadsAndLeavesSIGPIPEAsItWas(ignored: Bool) throws {
      let ends = try StandardDescriptorsTests.makePipe()
      close(ends.read)
      defer { close(ends.write) }
      handlingPipe(ignored ? SIG_IGN : SIG_DFL) {
        let before = current()
        // Where the signal is not ignored meanwhile, this write ends the test process.
        StandardDescriptors.writeMessage("a message\n", to: ends.write)
        #expect(current() == before)
      }
    }

    @Test func writesAMessageAsItIs() throws {
      let ends = try StandardDescriptorsTests.makePipe()
      defer { close(ends.read) }
      StandardDescriptors.writeMessage("a message\n", to: ends.write)
      close(ends.write)
      let received = FileHandle(fileDescriptor: ends.read, closeOnDealloc: false).readDataToEndOfFile()
      #expect(String(decoding: received, as: UTF8.self) == "a message\n")
    }
  }
}
