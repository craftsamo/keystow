import KeystowCore

/// keystow's interface at a terminal (decision 0008): its loop, from taking the terminal to giving it back.
enum Interface {
  /// The variable that turns the colors off when it is set and not empty (no-color.org).
  private static let noColor = "NO_COLOR"

  /// Runs the interface on the terminal at `input` and `output` until a key leaves it. Throws
  /// `KeystowError.terminalNeeded` when the terminal cannot be taken (exit code 1), and whatever reading the store
  /// throws besides an unavailable store (which shows as a state). The terminal is given back, and the signals are
  /// released, whichever way it ends. An ending signal puts the terminal back and then calls `end(signal)` (by default
  /// `TerminalEvents.end(by:)`, which ends the process by the signal); when `end` returns, as a test's does, `run`
  /// returns.
  static func run(
    in context: Context, input: Int32, output: Int32, end: (Int32) -> Void = { TerminalEvents.end(by: $0) }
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
      renderer: Renderer(colors: !KeystowVariable.isSet(noColor, in: context.environment)), size: size,
      snapshot: try readSnapshot(in: context))
    defer { loop.decoder.discard() }
    try loop.run(end: end)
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
    let renderer: Renderer
    var size: TerminalSession.Size
    var decoder = KeyDecoder()
    var state: InterfaceState
    /// What the terminal shows, or `nil` when none of it can be relied on and the next frame draws everything.
    var previous: Screen?

    init(
      context: Context, session: TerminalSession, events: TerminalEvents, renderer: Renderer,
      size: TerminalSession.Size, snapshot: StoreSnapshot
    ) {
      self.context = context
      self.session = session
      self.events = events
      self.renderer = renderer
      self.size = size
      state = InterfaceState(snapshot: snapshot)
    }

    /// Draws, and then waits for what happens and does what it asks, until a key leaves or a signal ends it.
    mutating func run(end: (Int32) -> Void) throws {
      try draw()
      while true {
        switch events.next(timeout: decoder.isWaiting ? KeyDecoder.escapeWait : nil) {
        case .input(let bytes):
          guard try handle(decoder.feed(bytes)) else { return }
        case .timeout:
          guard try handle(decoder.flush()) else { return }
        case .resized:
          try redrawEverything()
        case .stop:
          try suspend()
        case .continued:
          // The shell may have changed the terminal while the process was stopped by SIGSTOP, which nothing catches.
          try session.takeAgain()
          try redrawEverything()
        case .end(let signal):
          // The clipboard is cleared here, before the terminal is given back, when copying comes (decision 0008).
          decoder.discard()
          session.putBack()
          events.release()
          end(signal)
          return
        case .wakeUp:
          // Nothing yet: the background work of a later layer posts here.
          continue
        }
        try draw()
      }
    }

    /// Hands each of `keys` to the state and does what it asks. Returns false when a key leaves the interface.
    private mutating func handle(_ keys: [Key]) throws -> Bool {
      for key in keys {
        guard let effect = state.handle(key, layout: InterfaceLayout(size: size)) else { continue }
        guard try perform(effect) else { return false }
      }
      return true
    }

    /// Does `effect`. Returns false for the one that leaves the interface.
    private mutating func perform(_ effect: InterfaceEffect) throws -> Bool {
      switch effect {
      case .quit:
        return false
      case .suspend:
        try suspend()
      case .reload:
        state.apply(try Interface.readSnapshot(in: context))
      case .openURL(let name):
        do {
          try context.openURL(try urlToOpen(name, in: context.makeStore()))
        } catch let error as KeystowError {
          // Nothing is written to standard error while the interface runs: the bottom line says it.
          state.message = InterfaceMessage(text: error.message, isError: true)
        }
      }
      return true
    }

    /// Control-Z, or SIGTSTP from another process: stops the process with the terminal put back, and draws anew after
    /// it continues.
    private mutating func suspend() throws {
      decoder.discard()
      // The clipboard is cleared in `beforeStopping`, when copying comes (decision 0008).
      try session.suspend(beforeStopping: {})
      try redrawEverything()
    }

    /// Reads the size again, and draws all of the screen: after a change of size, and wherever the terminal's own
    /// contents cannot be relied on.
    private mutating func redrawEverything() throws {
      size = try session.size()
      previous = nil
    }

    /// Writes what changed on the screen since the last frame, or all of it when `previous` is `nil`.
    private mutating func draw() throws {
      let layout = InterfaceLayout(size: size)
      state.fit(to: layout)
      state.limitItemScroll(to: InterfaceView.itemLines(state) - layout.visibleRows)
      let drawn = InterfaceView.draw(state, size: size, home: context.directories.home)
      session.write(renderer.frame(from: previous, to: drawn.screen, cursor: drawn.cursor))
      previous = drawn.screen
    }
  }
}
