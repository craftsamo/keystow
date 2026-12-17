import Darwin
import Foundation
import KeystowCore
import Testing

@testable import KeystowCLI

extension SignalSuites {
  /// Each test opens a pseudo-terminal: it types on the primary side, and the session takes the secondary side. The
  /// session puts a terminal back when a test says so, and changes no signal handler.
  @Suite struct TerminalSessionTests {
    /// The input flags that raw mode clears, as `cfmakeraw` does, with INPCK and IXOFF.
    private static let rawInputFlags = tcflag_t(
      IGNBRK | BRKINT | PARMRK | ISTRIP | INLCR | IGNCR | ICRNL | INPCK | IXON | IXOFF)

    @Test func takesRawModeAndTheAlternateScreenAndPutsEverythingBack() throws {
      try withPseudoTerminal { primary, secondary in
        let before = settings(secondary)
        let session = try TerminalSession(input: secondary, output: secondary)
        try session.take()
        let raw = settings(secondary)
        #expect(raw.c_lflag & tcflag_t(ECHO | ECHONL | ICANON | ISIG | IEXTEN) == 0)
        #expect(raw.c_iflag & Self.rawInputFlags == 0)
        #expect(raw.c_cflag & tcflag_t(CSIZE) == tcflag_t(CS8))
        #expect(raw.c_oflag == before.c_oflag)
        #expect(controlCharacter(raw, VMIN) == 1 && controlCharacter(raw, VTIME) == 0)
        #expect(shownText(primary, until: nil) == TerminalSession.takeSequence)

        // Typed and not read: the shell must not read it.
        #expect(write(primary, "not-a-real-token", 16) == 16)
        #expect(waitForQueuedInput(secondary))
        session.putBack()
        let after = settings(secondary)
        #expect(after.c_iflag == before.c_iflag && after.c_oflag == before.c_oflag)
        #expect(after.c_cflag == before.c_cflag && after.c_lflag == before.c_lflag)
        #expect(controlCharacter(after, VMIN) == controlCharacter(before, VMIN))
        #expect(controlCharacter(after, VTIME) == controlCharacter(before, VTIME))
        #expect(shownText(primary, until: nil) == TerminalSession.putBackSequence)
        #expect(unreadBytes(secondary) == 0)

        session.putBack()
        #expect(shownText(primary, until: nil) == "")
      }
    }

    @Test func turnsOffTheInputFlagsThatRawModeClearsAndGivesThemBack() throws {
      try withPseudoTerminal { primary, secondary in
        var flagged = settings(secondary)
        flagged.c_iflag |= tcflag_t(IGNCR | INLCR | IXOFF)
        #expect(tcsetattr(secondary, TCSANOW, &flagged) == 0)
        let before = settings(secondary)
        #expect(before.c_iflag & tcflag_t(IGNCR | INLCR | IXOFF) == tcflag_t(IGNCR | INLCR | IXOFF))
        let session = try TerminalSession(input: secondary, output: secondary)
        try session.take()
        #expect(settings(secondary).c_iflag & Self.rawInputFlags == 0)
        session.putBack()
        #expect(settings(secondary).c_iflag == before.c_iflag)
        _ = shownText(primary, until: nil)
      }
    }

    @Test func putsBackNothingWhenNothingWasTaken() throws {
      try withPseudoTerminal { primary, secondary in
        let session = try TerminalSession(input: secondary, output: secondary)
        session.putBack()
        #expect(shownText(primary, until: nil) == "")
      }
    }

    @Test func takesNothingTwice() throws {
      try withPseudoTerminal { primary, secondary in
        let session = try TerminalSession(input: secondary, output: secondary)
        try session.take()
        try session.take()
        #expect(shownText(primary, until: nil) == TerminalSession.takeSequence)
        session.putBack()
      }
    }

    @Test func takesAgainWhatIsTakenAlready() throws {
      try withPseudoTerminal { primary, secondary in
        let before = settings(secondary)
        let session = try TerminalSession(input: secondary, output: secondary)
        try session.take()
        #expect(shownText(primary, until: nil) == TerminalSession.takeSequence)
        // What a shell may do to a process that it stopped.
        var cooked = before
        cooked.c_lflag |= tcflag_t(ECHO | ICANON)
        #expect(tcsetattr(secondary, TCSANOW, &cooked) == 0)
        try session.takeAgain()
        #expect(settings(secondary).c_lflag & tcflag_t(ECHO | ICANON) == 0)
        #expect(shownText(primary, until: nil) == TerminalSession.takeSequence)
        session.putBack()
        #expect(settings(secondary).c_lflag == before.c_lflag)
        #expect(shownText(primary, until: nil) == TerminalSession.putBackSequence)
      }
    }

    @Test func readsTheSizeOfTheWindow() throws {
      try withPseudoTerminal { primary, secondary in
        var window = winsize(ws_row: 24, ws_col: 80, ws_xpixel: 0, ws_ypixel: 0)
        #expect(ioctl(primary, TIOCSWINSZ, &window) == 0)
        let session = try TerminalSession(input: secondary, output: secondary)
        #expect(try session.size() == TerminalSession.Size(columns: 80, lines: 24))
        window = winsize(ws_row: 50, ws_col: 132, ws_xpixel: 0, ws_ypixel: 0)
        #expect(ioctl(primary, TIOCSWINSZ, &window) == 0)
        #expect(try session.size() == TerminalSession.Size(columns: 132, lines: 50))
      }
    }

    @Test func refusesAWindowWithoutASize() throws {
      try withPseudoTerminal { primary, secondary in
        var window = winsize(ws_row: 0, ws_col: 0, ws_xpixel: 0, ws_ypixel: 0)
        #expect(ioctl(primary, TIOCSWINSZ, &window) == 0)
        let session = try TerminalSession(input: secondary, output: secondary)
        #expect(throws: KeystowError.self) { try session.size() }
      }
    }

    @Test func refusesWhatIsNoTerminal() throws {
      var ends: [Int32] = [-1, -1]
      #expect(pipe(&ends) == 0)
      defer { for descriptor in ends { close(descriptor) } }
      #expect(throws: KeystowError.self) { try TerminalSession(input: ends[0], output: ends[1]) }
    }

    @Test func writesAllOfALargeWriteToAnotherThreadsReader() throws {
      try withPseudoTerminal { primary, secondary in
        let session = try TerminalSession(input: secondary, output: secondary)
        let bytes = [UInt8](repeating: UInt8(ascii: "x"), count: 100_000)
        nonisolated(unsafe) let writer = session
        Thread.detachNewThread { writer.write(bytes) }
        var total = 0
        var buffer = [UInt8](repeating: 0, count: 8192)
        var waiting = pollfd(fd: primary, events: Int16(POLLIN), revents: 0)
        while total < bytes.count, poll(&waiting, 1, 5_000) > 0 {
          let count = read(primary, &buffer, buffer.count)
          guard count > 0 else { break }
          total += count
        }
        #expect(total == bytes.count)
      }
    }

    @Test func givesUpOnAWriteThatTheTerminalDoesNotTakeInTime() throws {
      try withPseudoTerminal { _, secondary in
        try withNonBlockingPipe { _, writeEnd in
          fill(writeEnd)
          let session = try TerminalSession(input: secondary, output: writeEnd)
          session.writeTimeout = .milliseconds(100)
          let start = ContinuousClock.now
          #expect(!session.write("not-a-real-value"))
          let elapsed = ContinuousClock.now - start
          #expect(elapsed >= .milliseconds(90) && elapsed < .seconds(2))
        }
      }
    }

    @Test func putsTheSettingsBackWithoutWaitingForTheOutput() throws {
      try withPseudoTerminal { _, secondary in
        try withNonBlockingPipe { _, writeEnd in
          let before = settings(secondary)
          let session = try TerminalSession(input: secondary, output: writeEnd)
          session.writeTimeout = .milliseconds(100)
          try session.take()
          #expect(settings(secondary).c_lflag & tcflag_t(ECHO | ICANON) == 0)
          // From here the output takes nothing more.
          fill(writeEnd)
          let start = ContinuousClock.now
          session.putBack()
          #expect(ContinuousClock.now - start < .seconds(2))
          #expect(settings(secondary).c_lflag == before.c_lflag)
          #expect(settings(secondary).c_iflag == before.c_iflag)
        }
      }
    }

    @Test func putsTheTerminalBackWhenTheTakeSequenceCannotBeWritten() throws {
      try withPseudoTerminal { _, secondary in
        // A descriptor that is open for reading only: a write to it fails at once.
        let unwritable = open("/dev/null", O_RDONLY)
        #expect(unwritable >= 0)
        defer { close(unwritable) }
        let before = settings(secondary)
        let session = try TerminalSession(input: secondary, output: unwritable)
        #expect(throws: KeystowError.self) { try session.take() }
        let after = settings(secondary)
        #expect(after.c_lflag == before.c_lflag && after.c_iflag == before.c_iflag)
        #expect(after.c_cflag == before.c_cflag && after.c_oflag == before.c_oflag)
        // It was never taken, so there is nothing to put back.
        session.putBack()
      }
    }

    @Test func putsTheTerminalBackBeforeStoppingAndTakesItAgainAfterwards() throws {
      try withPseudoTerminal { primary, secondary in
        let session = try TerminalSession(input: secondary, output: secondary)
        try session.take()
        _ = shownText(primary, until: nil)
        var order: [String] = []
        var echoWhenStopping = false
        var shownWhenStopping = ""
        try session.suspend(
          beforeStopping: {
            order.append("before")
            #expect(settings(secondary).c_lflag & tcflag_t(ECHO) == 0)
          },
          stop: {
            order.append("stop")
            echoWhenStopping = settings(secondary).c_lflag & tcflag_t(ECHO) != 0
            shownWhenStopping = shownText(primary, until: nil)
          })
        #expect(order == ["before", "stop"])
        #expect(echoWhenStopping)
        #expect(shownWhenStopping == TerminalSession.putBackSequence)
        let raw = settings(secondary)
        #expect(raw.c_lflag & tcflag_t(ECHO | ICANON | ISIG) == 0)
        #expect(shownText(primary, until: nil) == TerminalSession.takeSequence)
        session.putBack()
      }
    }

    @Test func throwsWhenTheTerminalCannotBeTakenAgainAfterStopping() throws {
      var ends: [Int32] = [-1, -1]
      #expect(pipe(&ends) == 0)
      defer { for descriptor in ends { close(descriptor) } }
      try withPseudoTerminal { _, secondary in
        let session = try TerminalSession(input: secondary, output: secondary)
        try session.take()
        // While the process is stopped, what the descriptor leads to is no terminal any more.
        #expect(throws: KeystowError.self) {
          try session.suspend(beforeStopping: {}, stop: { _ = dup2(ends[1], secondary) })
        }
        // It was put back before it stopped, so there is nothing left to put back.
        session.putBack()
      }
    }
  }
}

/// Runs `body` with a pipe whose write end does not block, and closes both ends afterwards.
private func withNonBlockingPipe(_ body: (_ readEnd: Int32, _ writeEnd: Int32) throws -> Void) throws {
  var ends: [Int32] = [-1, -1]
  guard pipe(&ends) == 0 else { throw NoPseudoTerminal() }
  defer { for descriptor in ends { close(descriptor) } }
  _ = fcntl(ends[1], F_SETFL, fcntl(ends[1], F_GETFL) | O_NONBLOCK)
  try body(ends[0], ends[1])
}

/// Writes to a pipe that does not block until it has no room left.
private func fill(_ writeEnd: Int32) {
  let chunk = [UInt8](repeating: UInt8(ascii: "x"), count: 4096)
  while Darwin.write(writeEnd, chunk, chunk.count) > 0 {}
}

private func controlCharacter(_ settings: termios, _ index: Int32) -> UInt8 {
  withUnsafeBytes(of: settings.c_cc) { $0[Int(index)] }
}
