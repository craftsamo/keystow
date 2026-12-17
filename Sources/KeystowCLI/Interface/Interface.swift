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
  /// Control-Z, as `TerminalSession.suspend` does. Before `end` is called, a form that is open is closed and what was
  /// typed for its value is overwritten, and so is the value of a change that is being made; `ending` gets the state
  /// then, for a test to look at.
  static func run(
    in context: Context, input: Int32, output: Int32, end: (Int32) -> Void = { TerminalEvents.end(by: $0) },
    stop: () -> Void = TerminalSession.stopProcess, ending: (InterfaceState) -> Void = { _ in }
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
    defer {
      loop.decoder.discard()
      loop.state.closeForm()
      loop.storing?.wipe()
    }
    try loop.run(end: end, stop: stop, ending: ending)
  }

  /// What the bottom line says of a change that failed with something that is not a `KeystowError`.
  private static let unstorableItem = "the item could not be stored"

  /// The store as the interface shows it.
  private static func readSnapshot(in context: Context) throws -> StoreSnapshot {
    try StoreSnapshot.read(in: context, today: { CheckCommand.today() })
  }

  /// Why the store of `context` cannot seal a protected value (decision 0006), as `set` would refuse it, or `nil` when it
  /// can. It asks for no Touch ID. A store that cannot be asked, or a failure of another kind, is the lack of a
  /// recovery key.
  private static func sealRefusal(in context: Context) -> KeystowError? {
    guard let store = try? context.makeStore() else { return .noRecoveryKey }
    do {
      _ = try context.protection(of: store).sealer()
      return nil
    } catch let error as KeystowError {
      return error
    } catch {
      return .noRecoveryKey
    }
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
    /// Whether a thread reads the store now.
    var isReadingStore = false
    /// Whether a read was asked for while one ran, which may have begun before what asked for the second: it starts when
    /// the first ends.
    var readsAgain = false
    /// The row to select when the read that follows a change arrives.
    var selectAfterRead: RowIdentity?
    /// The value of the change that is being made, which the thread that makes it wipes, and an ending signal wipes at
    /// once if it comes first.
    var storing: SecretBytes?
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
    mutating func run(end: (Int32) -> Void, stop: () -> Void, ending: (InterfaceState) -> Void) throws {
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
          state.closeForm()
          storing?.wipe()
          storing = nil
          session.putBack()
          events.release()
          ending(state)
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
        case .store(let name, let changes, let replace, let value):
          store(name, changes: changes, replace: replace, value: value)
        }
      }
      return true
    }

    /// Reads the store on a thread of its own and posts what it read, and whether it can seal, to the mailbox. A read
    /// that is asked for while one runs follows it, since the one that runs may not hold what changed meanwhile.
    /// `item` is the row to select when the read arrives.
    private mutating func startReadingStore(selecting item: RowIdentity? = nil) {
      if let item { selectAfterRead = item }
      guard !isReadingStore else {
        readsAgain = true
        return
      }
      isReadingStore = true
      let (context, mailbox) = (context, mailbox)
      Thread.detachNewThread {
        let snapshot = Result { try Interface.readSnapshot(in: context) }
        var refusal: KeystowError? = .noRecoveryKey
        if case .success(let read) = snapshot, read.state == .unlocked { refusal = Interface.sealRefusal(in: context) }
        mailbox.post(.snapshot(snapshot, sealRefusal: refusal))
      }
    }

    /// Ends the read that arrived, and returns the row to select for it. A read that was asked for meanwhile starts, and
    /// the one that arrived is not the one that the selection waits for.
    @discardableResult
    private mutating func endRead() -> RowIdentity? {
      isReadingStore = false
      guard !readsAgain else {
        readsAgain = false
        startReadingStore()
        return nil
      }
      defer { selectAfterRead = nil }
      return selectAfterRead
    }

    /// Stores the item on a thread of its own, as `set` does, and posts what came of it to the mailbox. The thread owns
    /// `value` from here: it wipes it when it is done, whether the item was stored or not.
    private mutating func store(_ name: ItemName, changes: FieldChanges, replace: Bool, value: SecretBytes) {
      storing = value
      let (context, mailbox) = (context, mailbox)
      Thread.detachNewThread {
        // The value that `write` takes is made and let go of inside this closure. It is a copy with storage of its own,
        // so that the wipe below, which comes once the closure has ended, overwrites the one storage that `value` owns
        // and leaves no other reference to it.
        let outcome = Result {
          let prepared = try PreparedSet.prepare(name, changes: changes, replace: replace, in: context)
          return (name: name, notices: try prepared.write(try value.secretValue()))
        }
        value.wipe()
        mailbox.post(.stored(outcome))
      }
    }

    /// Does what a thread's result asks. A read that fails shows its message: as the problem of an unavailable store
    /// when it was the first, and in the bottom line, over the snapshot that is kept, when it was a reload. A change
    /// that stores an item closes its form, and a change that fails keeps it, and the store is read again either way,
    /// as a failure may have changed some of it.
    private mutating func apply(_ result: BackgroundResult) {
      switch result {
      case .snapshot(.success(let snapshot), let refusal):
        state.apply(
          snapshot, canSeal: refusal == nil, sealRefusal: refusal ?? .noRecoveryKey, selecting: endRead())
      case .snapshot(.failure(let error), _):
        endRead()
        let message = (error as? KeystowError)?.message ?? Interface.unreadableStore
        if state.isReading {
          let path = (try? context.storePath()) ?? ""
          state.apply(
            StoreSnapshot(path: path, state: .unavailable, items: [], problems: [.storeUnavailable(reason: message)]))
        } else {
          state.message = InterfaceMessage(text: message, isError: true)
        }
      case .stored(.success(let stored)):
        storing = nil
        state.finishStoring(stored.name, notices: stored.notices)
        startReadingStore(selecting: .item(stored.name))
      case .stored(.failure(let error)):
        storing = nil
        state.failStoring((error as? KeystowError)?.message ?? Interface.unstorableItem)
        startReadingStore()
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
