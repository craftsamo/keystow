import Darwin
import KeystowCore
import Synchronization

/// What the interface's loop waits for (decision 0008: "Why the loop takes the signals").
enum TerminalEvent: Equatable, Sendable {
  /// Bytes read from the terminal, as many as were waiting, up to `TerminalEvents.readSize`. Whoever receives them owns
  /// them, and they may hold part of a typed value: they are not kept, logged or passed on beyond what needs them.
  case input([UInt8])
  /// The terminal's size changed (SIGWINCH).
  case resized
  /// Another process sent SIGTSTP. Control-Z itself arrives as a byte, since the terminal raises no signals.
  case stop
  /// The process continued (SIGCONT), as after SIGSTOP: the terminal is to be taken again and drawn anew.
  case continued
  /// The interface is to end by `signal`: SIGHUP, SIGTERM, SIGINT or SIGQUIT, or SIGHUP when the input reaches its end,
  /// as it does when the terminal went away.
  case end(signal: Int32)
  /// Another thread called `TerminalEvents.wake()`.
  case wakeUp
  /// Nothing came in the time that was given.
  case timeout
}

/// Installs handlers for SIGWINCH, SIGTSTP, SIGCONT, SIGHUP, SIGTERM, SIGINT and SIGQUIT that only set the signal's flag
/// and write a byte to a pipe, as a handler may, and waits on the terminal, that pipe and a wake-up pipe with
/// `poll(2)`. The flag is what says that a signal came, so that none is lost when the pipe is full. The loop of the
/// interface does what the signals ask, so that it can clear the clipboard first, which a handler may not.
///
/// Only one `TerminalEvents` may be live, from `init` to `release()`, because the handlers are the process's: a second
/// one stops the program with a precondition failure.
final class TerminalEvents: @unchecked Sendable {
  /// The most that one `.input` holds.
  static let readSize = 4096

  /// How many bytes `drainWakeUps()` and `drainSignalPipe()` read at a time.
  private static let wakeDrainSize = 64

  /// The signals that end the interface; one that the process ignores stays ignored.
  private static let ending: [Int32] = [SIGHUP, SIGTERM, SIGINT, SIGQUIT]

  /// The signals that are always taken, as they ask for no ending: a change of size, a stop and a continue.
  private static let taken: [Int32] = [SIGWINCH, SIGTSTP, SIGCONT]

  /// Whether a `TerminalEvents` is live.
  private static let live = Mutex(false)

  private let input: Int32
  private let signalsRead: Int32
  private let signalsWrite: Int32
  private let wakeRead: Int32
  private let wakeWrite: Int32
  private let previousActions: [Int32: sigaction]
  /// Whether `release()` has run, held while a descriptor is written or closed, so that `wake()` never writes to a
  /// descriptor that is closed, and maybe another's by then.
  private let released = Mutex(false)

  /// Takes the signals, with the terminal on `input` to wait on. The pipes are close-on-exec and do not block; the
  /// handlers restart what they interrupt, and the actions that were there are kept for `release()`. Throws
  /// `KeystowError.terminalNeeded` when a pipe cannot be made.
  init(input: Int32) throws {
    let claimed = Self.live.withLock { live in
      defer { live = true }
      return !live
    }
    precondition(claimed, "only one TerminalEvents may be live")
    let signals: (read: Int32, write: Int32)
    let wake: (read: Int32, write: Int32)
    do {
      signals = try Self.makePipe()
      do {
        wake = try Self.makePipe()
      } catch {
        close(signals.read)
        close(signals.write)
        throw error
      }
    } catch {
      Self.live.withLock { $0 = false }
      throw error
    }
    self.input = input
    signalsRead = signals.read
    signalsWrite = signals.write
    wakeRead = wake.read
    wakeWrite = wake.write
    // The flags are made here, before a handler can read them, so that the handler allocates nothing.
    pendingSignals.initialize(repeating: 0, count: Int(NSIG))
    signalPipeWriteEnd = signals.write
    var previousActions: [Int32: sigaction] = [:]
    for signalNumber in Self.taken + Self.ending {
      var previous = sigaction()
      sigaction(signalNumber, nil, &previous)
      guard Self.taken.contains(signalNumber) || !isIgnored(previous) else { continue }
      var action = sigaction()
      action.__sigaction_u.__sa_handler = { TerminalEvents.deliver($0) }
      sigemptyset(&action.sa_mask)
      action.sa_flags = SA_RESTART
      sigaction(signalNumber, &action, nil)
      previousActions[signalNumber] = previous
    }
    self.previousActions = previousActions
  }

  /// What a handler does: sets the signal's flag, which is where the loop learns of it, and writes one byte to the pipe
  /// to wake the loop, if the pipe has room: a full pipe is already waking it, so that nothing is lost when it has
  /// none. It is safe in a signal handler: it allocates nothing, takes no lock and leaves `errno` as it was.
  ///
  /// A handler that began before `release()` took the descriptor away may still write to it after it is closed, which
  /// is a window of a few instructions, and one byte, in a process that has just stopped taking signals.
  static func deliver(_ signalNumber: Int32) {
    let saved = errno
    if signalNumber > 0, signalNumber < NSIG { pendingSignals[Int(signalNumber)] = 1 }
    let descriptor = signalPipeWriteEnd
    if descriptor >= 0 {
      var byte = UInt8(truncatingIfNeeded: signalNumber)
      _ = Darwin.write(descriptor, &byte, 1)
    }
    errno = saved
  }

  /// The next event. The signals that wait come out one per call, and before the wake-up and the input, in this order,
  /// whatever the order they arrived in: the ending signals (SIGHUP, SIGTERM, SIGINT, SIGQUIT), then a stop, a
  /// continue and a change of size. A signal that comes again before the loop has taken it counts once. `.timeout`
  /// when nothing comes within `timeout`, which is `nil` to wait as long as it takes. A signal that interrupts the
  /// wait does not shorten it.
  func next(timeout: Duration?) -> TerminalEvent {
    let deadline = timeout.map { ContinuousClock.now + $0 }
    var waiting = [
      pollfd(fd: signalsRead, events: Int16(POLLIN), revents: 0),
      pollfd(fd: wakeRead, events: Int16(POLLIN), revents: 0),
      pollfd(fd: input, events: Int16(POLLIN), revents: 0),
    ]
    while true {
      if let event = takePendingSignal() { return event }
      let ready = poll(&waiting, nfds_t(waiting.count), PollTimeout.milliseconds(until: deadline))
      if ready < 0 {
        if errno == EINTR || errno == EAGAIN { continue }
        return .end(signal: SIGHUP)
      }
      if ready == 0 { return .timeout }
      if waiting[0].revents & Int16(POLLIN) != 0 {
        drainSignalPipe()
        continue
      }
      if waiting[1].revents & Int16(POLLIN) != 0 {
        drainWakeUps()
        return .wakeUp
      }
      if waiting[2].revents != 0, let event = readInput() { return event }
    }
  }

  /// Makes the next `next(timeout:)` come out with `.wakeUp`, or the one that waits now. It may be called from any
  /// thread, and does nothing once `release()` has run.
  func wake() {
    released.withLock { released in
      guard !released else { return }
      var byte: UInt8 = 0
      _ = Darwin.write(wakeWrite, &byte, 1)
    }
  }

  /// Puts back the actions that were there before, then takes the pipe away from the handlers, and closes the pipes.
  /// Safe to call twice.
  func release() {
    released.withLock { released in
      guard !released else { return }
      released = true
      for (signalNumber, var previous) in previousActions { sigaction(signalNumber, &previous, nil) }
      signalPipeWriteEnd = -1
      for descriptor in [signalsRead, signalsWrite, wakeRead, wakeWrite] { close(descriptor) }
      Self.live.withLock { $0 = false }
    }
  }

  /// Ends the process by `signal`, as the loop does after it has put the terminal back and cleared the clipboard, so
  /// that the shell sees how it ended. `ending` ends it; the default gives the signal its default action and raises
  /// it, and exits with 128 plus the signal's number when the process is still there.
  static func end(by signal: Int32, ending: (Int32) -> Void = TerminalEvents.raiseDefault) {
    ending(signal)
  }

  /// The ending that `end(by:ending:)` does by default; it does not return.
  static func raiseDefault(_ signalNumber: Int32) {
    var action = sigaction()
    action.__sigaction_u.__sa_handler = SIG_DFL
    sigemptyset(&action.sa_mask)
    sigaction(signalNumber, &action, nil)
    var unblocked = sigset_t()
    sigemptyset(&unblocked)
    sigaddset(&unblocked, signalNumber)
    sigprocmask(SIG_UNBLOCK, &unblocked, nil)
    raise(signalNumber)
    exit(128 + signalNumber)
  }

  /// A pipe whose ends close on exec, and neither of which blocks.
  private static func makePipe() throws -> (read: Int32, write: Int32) {
    var ends: [Int32] = [-1, -1]
    guard pipe(&ends) == 0 else {
      throw KeystowError.terminalNeeded(reason: "the interface cannot wait for signals")
    }
    for descriptor in ends {
      guard fcntl(descriptor, F_SETFD, FD_CLOEXEC) == 0,
        fcntl(descriptor, F_SETFL, fcntl(descriptor, F_GETFL) | O_NONBLOCK) == 0
      else {
        close(ends[0])
        close(ends[1])
        throw KeystowError.terminalNeeded(reason: "the interface cannot wait for signals")
      }
    }
    return (ends[0], ends[1])
  }

  /// The event of the first signal whose flag is set, in the order `next(timeout:)` names, and clears that flag. A
  /// signal that comes between reading the flag and clearing it counts with the one that is reported, which the loop
  /// loses nothing by: it reads the size and takes the terminal after the event, not before.
  private func takePendingSignal() -> TerminalEvent? {
    for signalNumber in Self.ending + [SIGTSTP, SIGCONT, SIGWINCH] where pendingSignals[Int(signalNumber)] != 0 {
      pendingSignals[Int(signalNumber)] = 0
      switch signalNumber {
      case SIGTSTP: return .stop
      case SIGCONT: return .continued
      case SIGWINCH: return .resized
      default: return .end(signal: signalNumber)
      }
    }
    return nil
  }

  /// Reads the bytes that the handlers wrote, which only woke the loop: the flags say what came.
  private func drainSignalPipe() {
    var buffer = [UInt8](repeating: 0, count: Self.wakeDrainSize)
    while read(signalsRead, &buffer, buffer.count) > 0 {}
  }

  /// Reads the bytes of the wake-ups that wait, so that several of them make one event.
  private func drainWakeUps() {
    var buffer = [UInt8](repeating: 0, count: Self.wakeDrainSize)
    while read(wakeRead, &buffer, buffer.count) > 0 {}
  }

  /// The bytes that wait on the terminal, as `.input`, with what was read wiped from the buffer once copied out; the
  /// end of the input, or an input that cannot be read, as the end by SIGHUP. `nil` when a signal or an empty read
  /// interrupted it, to wait again.
  private func readInput() -> TerminalEvent? {
    var buffer = [UInt8](repeating: 0, count: Self.readSize)
    let count = read(input, &buffer, buffer.count)
    if count > 0 {
      let bytes = Array(buffer[0..<count])
      buffer.withUnsafeMutableBytes { _ = memset_s($0.baseAddress, $0.count, 0, $0.count) }
      return .input(bytes)
    }
    if count < 0, errno == EINTR || errno == EAGAIN { return nil }
    return .end(signal: SIGHUP)
  }
}

/// The write end of the pipe that the signal handler writes to, and -1 when there is none. Read in a handler, so it is
/// plain and set only while `TerminalEvents` is live; `release()` sets it to -1 before it closes the pipe.
nonisolated(unsafe) private var signalPipeWriteEnd: Int32 = -1

/// One flag for each signal, set by the handler and cleared by the loop, so that an ending signal is never lost when the
/// pipe is full. Made once and never freed, so a handler that is late reads memory that is there; `init` sets the flags
/// to 0, before a handler is installed.
nonisolated(unsafe) private let pendingSignals = UnsafeMutablePointer<Int32>.allocate(capacity: Int(NSIG))
