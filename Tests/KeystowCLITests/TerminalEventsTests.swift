import Darwin
import Foundation
import Synchronization
import Testing

@testable import KeystowCLI

extension SignalSuites {
  /// Each test opens a pseudo-terminal: it types on the primary side, and the events wait on the secondary side. No test
  /// sends the process a signal that would end or stop it: those arrive through `TerminalEvents.deliver`, which is what
  /// a handler calls.
  @Suite struct TerminalEventsTests {
    @Test func bytesTypedComeOutAsInput() throws {
      try withPseudoTerminal { primary, secondary in
        makeRaw(secondary)
        let events = try TerminalEvents(input: secondary)
        defer { events.release() }
        #expect(write(primary, "not-a-real-token", 16) == 16)
        #expect(events.next(timeout: .seconds(5)) == .input(Array("not-a-real-token".utf8)))
      }
    }

    @Test func anotherThreadWakesTheWait() throws {
      try withPseudoTerminal { _, secondary in
        let events = try TerminalEvents(input: secondary)
        defer { events.release() }
        Thread.detachNewThread {
          usleep(20_000)
          events.wake()
        }
        #expect(events.next(timeout: .seconds(5)) == .wakeUp)
        events.wake()
        events.wake()
        #expect(events.next(timeout: .seconds(5)) == .wakeUp)
        #expect(events.next(timeout: .milliseconds(20)) == .timeout)
      }
    }

    @Test func timesOutWhenNothingComes() throws {
      try withPseudoTerminal { _, secondary in
        let events = try TerminalEvents(input: secondary)
        defer { events.release() }
        let start = ContinuousClock.now
        #expect(events.next(timeout: .milliseconds(50)) == .timeout)
        #expect(ContinuousClock.now - start >= .milliseconds(45))
        #expect(events.next(timeout: .zero) == .timeout)
      }
    }

    @Test func aChangeOfSizeAndAContinueComeOutAsEvents() throws {
      try withPseudoTerminal { _, secondary in
        let events = try TerminalEvents(input: secondary)
        defer { events.release() }
        // Neither signal does the test process any harm.
        #expect(raiseOnAThread(SIGWINCH))
        #expect(events.next(timeout: .seconds(5)) == .resized)
        #expect(raiseOnAThread(SIGCONT))
        #expect(events.next(timeout: .seconds(5)) == .continued)
      }
    }

    @Test func signalsThatEndOrStopComeOutThroughWhatTheHandlerCalls() throws {
      try withPseudoTerminal { _, secondary in
        let events = try TerminalEvents(input: secondary)
        defer { events.release() }
        for signalNumber in [SIGHUP, SIGTERM, SIGINT, SIGQUIT] {
          TerminalEvents.deliver(signalNumber)
          #expect(events.next(timeout: .seconds(5)) == .end(signal: signalNumber))
        }
        TerminalEvents.deliver(SIGTSTP)
        #expect(events.next(timeout: .seconds(5)) == .stop)
      }
    }

    @Test func severalSignalsComeOutOneAtATimeEndingFirstThenBeforeTheWakeUpAndTheInput() throws {
      try withPseudoTerminal { primary, secondary in
        makeRaw(secondary)
        let events = try TerminalEvents(input: secondary)
        defer { events.release() }
        #expect(write(primary, "x", 1) == 1)
        events.wake()
        TerminalEvents.deliver(SIGWINCH)
        TerminalEvents.deliver(SIGCONT)
        TerminalEvents.deliver(SIGTSTP)
        TerminalEvents.deliver(SIGTERM)
        TerminalEvents.deliver(SIGWINCH)
        #expect(events.next(timeout: .seconds(5)) == .end(signal: SIGTERM))
        #expect(events.next(timeout: .seconds(5)) == .stop)
        #expect(events.next(timeout: .seconds(5)) == .continued)
        // A signal that came twice before it was taken counts once.
        #expect(events.next(timeout: .seconds(5)) == .resized)
        #expect(events.next(timeout: .seconds(5)) == .wakeUp)
        #expect(events.next(timeout: .seconds(5)) == .input([UInt8(ascii: "x")]))
        #expect(events.next(timeout: .milliseconds(20)) == .timeout)
      }
    }

    @Test func anEndingSignalIsNotLostWhenThePipeIsFull() throws {
      try withPseudoTerminal { _, secondary in
        let events = try TerminalEvents(input: secondary)
        defer { events.release() }
        // The pipe holds a few thousand bytes, and nothing reads it.
        for _ in 0..<200_000 { TerminalEvents.deliver(SIGWINCH) }
        TerminalEvents.deliver(SIGTERM)
        #expect(events.next(timeout: .seconds(5)) == .end(signal: SIGTERM))
        #expect(events.next(timeout: .seconds(5)) == .resized)
        #expect(events.next(timeout: .milliseconds(20)) == .timeout)
      }
    }

    @Test func aDeadlineThatHasPassedTimesOutAtOnce() throws {
      try withPseudoTerminal { _, secondary in
        let events = try TerminalEvents(input: secondary)
        defer { events.release() }
        // A negative timeout is a deadline in the past, which `poll` must never be given as a negative number.
        for timeout in [Duration.milliseconds(-500), .seconds(-3), .zero] {
          let answer = Mutex<TerminalEvent?>(nil)
          let done = DispatchSemaphore(value: 0)
          Thread.detachNewThread {
            let event = events.next(timeout: timeout)
            answer.withLock { $0 = event }
            done.signal()
          }
          #expect(done.wait(timeout: .now() + 5) == .success)
          #expect(answer.withLock { $0 } == .timeout)
        }
      }
    }

    @Test func theEndOfTheInputIsAHangup() throws {
      var primary: Int32 = -1
      var secondary: Int32 = -1
      guard openpty(&primary, &secondary, nil, nil, nil) == 0 else { throw NoPseudoTerminal() }
      defer { close(secondary) }
      makeRaw(secondary)
      let events = try TerminalEvents(input: secondary)
      defer { events.release() }
      close(primary)
      #expect(events.next(timeout: .seconds(5)) == .end(signal: SIGHUP))
    }

    @Test func releasePutsBackTheActionsThatWereThere() throws {
      try withPseudoTerminal { _, secondary in
        let before = action(SIGWINCH)
        let events = try TerminalEvents(input: secondary)
        #expect(handler(action(SIGWINCH)) != handler(before))
        events.release()
        #expect(handler(action(SIGWINCH)) == handler(before))
        events.release()
        events.wake()
        #expect(handler(action(SIGWINCH)) == handler(before))
        // A second set of events can follow the first.
        let again = try TerminalEvents(input: secondary)
        again.release()
      }
    }

    @Test func aSignalThatIsIgnoredStaysIgnored() throws {
      try withPseudoTerminal { _, secondary in
        let before = signal(SIGQUIT, SIG_IGN)
        defer { signal(SIGQUIT, before) }
        let events = try TerminalEvents(input: secondary)
        #expect(handler(action(SIGQUIT)) == handler(action(SIGQUIT, ignored: true)))
        #expect(handler(action(SIGHUP)) != handler(action(SIGQUIT)))
        events.release()
        #expect(handler(action(SIGQUIT)) == handler(action(SIGQUIT, ignored: true)))
      }
    }

    @Test func endsByTheSignalThatCameThroughWhatItIsGiven() {
      var ended: [Int32] = []
      TerminalEvents.end(by: SIGHUP, ending: { ended.append($0) })
      TerminalEvents.end(by: SIGTERM, ending: { ended.append($0) })
      #expect(ended == [SIGHUP, SIGTERM])
    }
  }
}

/// Raises `signalNumber` on a thread of its own, which takes it before it ends, and tells whether it did in time. A test
/// runs on a thread of the system's pool, which takes no signal that is sent to it, and a signal that is sent to the
/// process may be given to such a thread, and never reach the handler; the thread made here lets the signal through.
private func raiseOnAThread(_ signalNumber: Int32) -> Bool {
  let raised = DispatchSemaphore(value: 0)
  Thread.detachNewThread {
    var unblocked = sigset_t()
    sigemptyset(&unblocked)
    sigaddset(&unblocked, signalNumber)
    pthread_sigmask(SIG_UNBLOCK, &unblocked, nil)
    raise(signalNumber)
    raised.signal()
  }
  return raised.wait(timeout: .now() + 5) == .success
}

/// Leaves what is typed readable as it arrives, as a taken terminal does, without a session.
private func makeRaw(_ terminal: Int32) {
  var raw = settings(terminal)
  cfmakeraw(&raw)
  tcsetattr(terminal, TCSANOW, &raw)
}

private func action(_ signalNumber: Int32, ignored: Bool = false) -> sigaction {
  var action = sigaction()
  if ignored {
    action.__sigaction_u.__sa_handler = SIG_IGN
  } else {
    sigaction(signalNumber, nil, &action)
  }
  return action
}

/// The address of an action's handler, to compare.
private func handler(_ action: sigaction) -> Int {
  unsafeBitCast(action.__sigaction_u.__sa_handler, to: Int.self)
}
