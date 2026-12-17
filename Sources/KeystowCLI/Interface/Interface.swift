import Foundation
import KeystowCore

/// keystow's interface at a terminal (decision 0008): its loop, from taking the terminal to giving it back.
enum Interface {
  /// The variable that turns the colors off when it is set and not empty (no-color.org).
  private static let noColor = "NO_COLOR"

  /// What the bottom line says of a read that failed with something that is not a `KeystowError`, which has no message
  /// that is safe to show.
  private static let unreadableStore = "the store cannot be read"

  /// Runs the interface on the terminal at `input` and `output` until a key leaves it. Throws
  /// `KeystowError.terminalNeeded` when the terminal cannot be taken (exit code 1). The store is read on a thread of
  /// its own, so the loop answers keys, signals and a change of size meanwhile, and a read that fails shows on the
  /// screen and ends nothing. The terminal is given back, and the signals are released, whichever way it ends. An
  /// ending signal puts the terminal back and then calls `end(signal)` (by default `TerminalEvents.end(by:)`, which ends
  /// the process by the signal); when `end` returns, as a test's does, `run` returns. `stop` stops the process for
  /// Control-Z, as `TerminalSession.suspend` does.
  static func run(
    in context: Context, input: Int32, output: Int32, end: (Int32) -> Void = { TerminalEvents.end(by: $0) },
    stop: () -> Void = TerminalSession.stopProcess
  ) throws {
    let session = try TerminalSession(input: input, output: output)
    let events = try TerminalEvents(input: input)
    defer { events.release() }
    // The size is read before the terminal is taken, so that a terminal with none is never switched to its alternate
    // screen.
    let size = try session.size()
    try session.take()
    defer { session.putBack() }
    var loop = Loop(
      context: context, session: session, events: events,
      renderer: Renderer(colors: !KeystowVariable.isSet(noColor, in: context.environment)), size: size)
    defer { loop.decoder.discard() }
    try loop.run(end: end, stop: stop)
  }

  /// The store as the interface shows it.
  private static func readSnapshot(in context: Context) throws -> StoreSnapshot {
    try StoreSnapshot.read(in: context, today: { CheckCommand.today() })
  }

  /// What the loop holds between one event and the next.
  private struct Loop {
    let context: Context
    let session: TerminalSession
    let events: TerminalEvents
    let mailbox: InterfaceMailbox
    let renderer: Renderer
    var size: TerminalSession.Size
    var decoder = KeyDecoder()
    var state = InterfaceState()
    /// What the terminal shows, or `nil` when none of it can be relied on and the next frame draws everything.
    var previous: Screen?
    /// Whether a thread reads the store now. A second read waits for the first.
    var isReadingStore = false
    /// Whether the next continue is the one that the interface's own stop brings, which has taken the terminal again.
    var skipsContinue = false

    init(
      context: Context, session: TerminalSession, events: TerminalEvents, renderer: Renderer,
      size: TerminalSession.Size
    ) {
      self.context = context
      self.session = session
      self.events = events
      mailbox = InterfaceMailbox(waking: events)
      self.renderer = renderer
      self.size = size
    }

    /// Starts reading the store, draws, and then waits for what happens and does what it asks, until a key leaves or a
    /// signal ends it.
    mutating func run(end: (Int32) -> Void, stop: () -> Void) throws {
      startReadingStore()
      try draw()
      while true {
        switch events.next(timeout: decoder.isWaiting ? KeyDecoder.escapeWait : nil) {
        case .input(let bytes):
          guard try handle(decoder.feed(bytes), stop: stop) else { return }
        case .timeout:
          guard try handle(decoder.flush(), stop: stop) else { return }
        case .resized:
          try redrawEverything()
        case .stop:
          try suspend(stop: stop)
        case .continued:
          if skipsContinue {
            skipsContinue = false
          } else {
            // Stopped by SIGSTOP, which nothing catches: the shell may have changed the terminal meanwhile.
            decoder.discard()
            try session.takeAgain()
            try redrawEverything()
          }
        case .end(let signal):
          // The clipboard is cleared here, before the terminal is given back, when copying comes (decision 0008).
          decoder.discard()
          session.putBack()
          events.release()
          end(signal)
          return
        case .wakeUp:
          for result in mailbox.takeAll() { apply(result) }
        }
        try draw()
      }
    }

    /// Hands each of `keys` to the state and does what it asks. Returns false when a key leaves the interface.
    private mutating func handle(_ keys: [Key], stop: () -> Void) throws -> Bool {
      for key in keys {
        let effect = state.handle(key, layout: InterfaceLayout(size: size))
        limitScrolls()
        switch effect {
        case nil:
          continue
        case .quit:
          return false
        case .suspend:
          // What was typed after Control-Z was typed before the stop, and is dropped.
          try suspend(stop: stop)
          return true
        case .reload:
          startReadingStore()
        case .openURL(let name):
          try openURL(of: name)
        }
      }
      return true
    }

    /// Reads the store on a thread of its own, unless one does, and posts what it read to the mailbox.
    private mutating func startReadingStore() {
      guard !isReadingStore else { return }
      isReadingStore = true
      let (context, mailbox) = (context, mailbox)
      Thread.detachNewThread {
        mailbox.post(.snapshot(Result { try Interface.readSnapshot(in: context) }))
      }
    }

    /// Does what a thread's result asks. A read that fails shows its message: as the problem of an unavailable store
    /// when it was the first, and in the bottom line, over the snapshot that is kept, when it was a reload.
    private mutating func apply(_ result: BackgroundResult) {
      switch result {
      case .snapshot(.success(let snapshot)):
        isReadingStore = false
        state.apply(snapshot)
      case .snapshot(.failure(let error)):
        isReadingStore = false
        let message = (error as? KeystowError)?.message ?? Interface.unreadableStore
        if state.isReading {
          let path = (try? context.storePath()) ?? ""
          state.apply(
            StoreSnapshot(path: path, state: .unavailable, items: [], problems: [.storeUnavailable(reason: message)]))
        } else {
          state.message = InterfaceMessage(text: message, isError: true)
        }
      }
    }

    /// Opens the `url` of `name`. A refusal shows in the bottom line: nothing is written to standard error while the
    /// interface runs.
    private mutating func openURL(of name: ItemName) throws {
      do {
        try context.openURL(try urlToOpen(name, in: context.makeStore()))
      } catch let error as KeystowError {
        state.message = InterfaceMessage(text: error.message, isError: true)
      }
    }

    /// Control-Z, or SIGTSTP from another process: stops the process with the terminal put back, and draws anew after
    /// it continues. The SIGCONT that the stop brings finds the terminal taken already.
    private mutating func suspend(stop: () -> Void) throws {
      decoder.discard()
      // The clipboard is cleared in `beforeStopping`, when copying comes (decision 0008).
      try session.suspend(beforeStopping: {}, stop: stop)
      skipsContinue = true
      try redrawEverything()
    }

    /// Reads the size again, and draws all of the screen: after a change of size, and wherever the terminal's own
    /// contents cannot be relied on.
    private mutating func redrawEverything() throws {
      size = try session.size()
      previous = nil
    }

    /// Keeps the scroll of the item and of the list of keys within what can scroll at this size, as `End` and the pages
    /// ask for more.
    private mutating func limitScrolls() {
      let visibleRows = InterfaceLayout(size: size).visibleRows
      state.limitItemScroll(to: InterfaceView.itemLines(state) - visibleRows)
      state.limitHelpScroll(to: InterfaceView.helpLines - visibleRows)
    }

    /// Writes what changed on the screen since the last frame, or all of it when `previous` is `nil`. A frame that the
    /// terminal did not take leaves it in a state that no one knows, so the next one draws everything.
    private mutating func draw() throws {
      let layout = InterfaceLayout(size: size)
      state.fit(to: layout)
      limitScrolls()
      let drawn = InterfaceView.draw(state, size: size, home: context.directories.home)
      let taken = session.write(renderer.frame(from: previous, to: drawn.screen, cursor: drawn.cursor))
      previous = taken ? drawn.screen : nil
    }
  }
}
