import Foundation
import KeystowCore

/// keystow's interface at a terminal (decision 0008): its loop, from taking the terminal to giving it back.
enum Interface {
  /// The variable that turns the colors off when it is set and not empty (no-color.org).
  private static let noColor = "NO_COLOR"

  /// What the bottom line says of a read that failed with something that is not a `KeystowError`, which has no message
  /// that is safe to show.
  private static let unreadableStore = "the store cannot be read"

  /// How long a copied value stays on the clipboard before the interface clears it (decision 0008: "Copying a value").
  static let clipboardLifetime: Duration = .seconds(30)

  /// Runs the interface on the terminal at `input` and `output` until a key leaves it. Throws
  /// `KeystowError.terminalNeeded` when the terminal cannot be taken (exit code 1). The store is read on a thread of
  /// its own, so the loop answers keys, signals and a change of size meanwhile, and a read that fails shows on the
  /// screen and ends nothing. The terminal is given back, and the signals are released, whichever way it ends. An
  /// ending signal puts the terminal back and then calls `end(signal)` (by default `TerminalEvents.end(by:)`, which ends
  /// the process by the signal); when `end` returns, as a test's does, `run` returns. `stop` stops the process for
  /// Control-Z, as `TerminalSession.suspend` does. Before `end` is called, a form that is open is closed and what was
  /// typed for its value is overwritten, and so is the value of a change that is being made; `ending` gets the state
  /// then, for a test to look at.
  ///
  /// A value that is copied stays on the clipboard for `clipboardLifetime`. The clipboard is cleared, if the interface
  /// put a value there and nothing was copied since, when the time is up, and in every way that the interface ends: a
  /// key, an ending signal, before `end` is called, and an error, and before `stop` stops the process.
  static func run(
    in context: Context, input: Int32, output: Int32, clipboardLifetime: Duration = Interface.clipboardLifetime,
    end: (Int32) -> Void = { TerminalEvents.end(by: $0) }, stop: () -> Void = TerminalSession.stopProcess,
    ending: (InterfaceState) -> Void = { _ in }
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
      clipboardLifetime: clipboardLifetime)
    defer {
      loop.decoder.discard()
      loop.state.closeForm()
      loop.storing?.wipe()
      // Every way out that returns or throws passes here, the last of the places that clear: a key, an error.
      loop.clearClipboard()
    }
    try loop.run(end: end, stop: stop, ending: ending)
  }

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

  /// What the loop holds between one event and the next. It is not private so that a test can make one over a
  /// pseudo-terminal, post to its mailbox and call `suspend(stop:)`, `applyQueuedResults()` and `keepTimeOfHeldCopy()`
  /// at the moment that it names, which no keys typed to the running interface can fix.
  struct Loop {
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
    /// How long a copied value stays on the clipboard.
    let clipboardLifetime: Duration
    /// The permit of the copy that waits for its dialog, which the interface revokes if it is left or stopped first.
    var copying: CopyPermit?

    init(
      context: Context, session: TerminalSession, events: TerminalEvents, renderer: Renderer,
      size: TerminalSession.Size, clipboardLifetime: Duration
    ) {
      self.context = context
      self.session = session
      self.events = events
      mailbox = InterfaceMailbox(waking: events)
      self.renderer = renderer
      self.size = size
      self.clipboardLifetime = clipboardLifetime
      // Whether values are revealed is the environment's, and does not change while the interface runs.
      do { try context.refuseWhileNotRevealing() } catch { state.copyRefusal = error as? KeystowError }
    }

    /// Starts reading the store, draws, and then waits for what happens and does what it asks, until a key leaves or a
    /// signal ends it.
    mutating func run(end: (Int32) -> Void, stop: () -> Void, ending: (InterfaceState) -> Void) throws {
      startReadingStore()
      try draw()
      while true {
        let (timeout, flushesOnTimeout) = waitForEvents()
        switch events.next(timeout: timeout) {
        case .input(let bytes):
          guard try handle(decoder.feed(bytes), stop: stop) else { return }
        case .timeout:
          // The time of a held copy may be what ran out, and a lone Escape then waits for its own time.
          if flushesOnTimeout { guard try handle(decoder.flush(), stop: stop) else { return } }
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
          // The clipboard is cleared here, on the loop and before the terminal is given back, since no handler may call
          // AppKit and `end` does not return (decision 0008: "Why the loop takes the signals").
          decoder.discard()
          state.closeForm()
          storing?.wipe()
          storing = nil
          clearClipboard()
          session.putBack()
          events.release()
          ending(state)
          end(signal)
          return
        case .wakeUp:
          applyQueuedResults()
        }
        keepTimeOfHeldCopy()
        try draw()
      }
    }

    /// How long the loop waits for an event, and whether a timeout of that wait is the Escape key's: it waits for the end
    /// of a sequence for `escapeWait`, and for the next second of a held copy, and for neither when none is held.
    private func waitForEvents() -> (timeout: Duration?, flushesOnTimeout: Bool) {
      let escapeWait = decoder.isWaiting ? KeyDecoder.escapeWait : nil
      let copyWait = state.held?.timeToNextSecond(at: .now)
      switch (escapeWait, copyWait) {
      case (let escape?, let copy?): return (min(escape, copy), escape <= copy)
      case (let escape?, nil): return (escape, true)
      case (nil, let copy?): return (copy, false)
      case (nil, nil): return (nil, false)
      }
    }

    /// Clears the clipboard when the time of the held copy is up, and says so, if the clear did clear; and otherwise brings
    /// the seconds that the bottom line counts down up to date.
    mutating func keepTimeOfHeldCopy() {
      guard let held = state.held else { return }
      let now = ContinuousClock.now
      if held.isDue(at: now) { clearHeldCopy(announcing: true) } else { state.tick(at: now) }
    }

    /// Clears the clipboard if the interface put a value there that nothing has replaced, and stops holding it: a copy
    /// that waits for its dialog is revoked first, so that it writes nothing afterwards, and a value that it did write
    /// is cleared as well. Every way that the interface ends or stops comes through here, on the loop and never in a
    /// signal handler.
    mutating func clearClipboard() {
      if let permit = copying {
        copying = nil
        state.abandonCopy()
        if let written = permit.revoke() { _ = context.clipboard().clear(ifChangeCount: written) }
      }
      clearHeldCopy(announcing: false)
    }

    /// What has to be done before the process stops: the clipboard is cleared, and a result of a copy that was already in
    /// the mailbox is taken, so that it is cleared by its count if it is the one that the permit just revoked, and no
    /// "copied" line, for a value that is no longer there, shows when the process continues.
    mutating func clearBeforeStopping() {
      clearClipboard()
      applyQueuedResults()
    }

    /// Does what each result that the threads left in the mailbox asks, oldest first.
    mutating func applyQueuedResults() {
      for result in mailbox.takeAll() { apply(result) }
    }

    /// Clears the clipboard if the held copy is still the clipboard's, and forgets it. With `announcing` the bottom line
    /// says that the clipboard was cleared, when it was, and says nothing when something else had been copied meanwhile,
    /// which is left alone.
    private mutating func clearHeldCopy(announcing: Bool) {
      guard let held = state.release() else { return }
      let cleared = context.clipboard().clear(ifChangeCount: held.changeCount)
      if announcing && cleared { state.announceCleared() }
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
        case .copy(let name):
          startCopy(name)
        case .store, .edit, .move, .remove:
          if let change = effect?.change { startChange(change) }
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

    /// Makes a change on a thread of its own, through the code of its command, and posts what came of it to the mailbox.
    /// The thread owns the buffer of the change's value, if it has one, from here: it wipes it when it is done, whether
    /// the change was made or not.
    private mutating func startChange(_ change: (work: ChangeWork, secret: SecretBytes?)) {
      storing = change.secret
      let (context, mailbox) = (context, mailbox)
      Thread.detachNewThread {
        // The value that the work takes is made and let go of inside it. It is a copy with storage of its own, so that
        // the wipe below, which comes once the work has ended, overwrites the one storage that the buffer owns and
        // leaves no other reference to it.
        let outcome = Result { try change.work(context) }
        change.secret?.wipe()
        mailbox.post(.changed(outcome))
      }
    }

    /// Copies the value of `name` to the clipboard on a thread of its own, which waits for the touch, writes, and posts
    /// where the value went, or what refused it, to the mailbox. The thread wipes the buffer of the value once it wrote
    /// it, or failed to. Its permit is the interface's to revoke, if the interface is left or stopped while it waits.
    private mutating func startCopy(_ name: ItemName) {
      let permit = CopyPermit()
      copying = permit
      let (context, mailbox) = (context, mailbox)
      Thread.detachNewThread {
        let outcome = Result { try copyToClipboard(name, in: context, permit: permit) }
        permit.deliver { mailbox.post(.copied(permit, outcome)) }
      }
    }

    /// Does what a thread's result asks. A read that fails shows its message: as the problem of an unavailable store
    /// when it was the first, and in the bottom line, over the snapshot that is kept, when it was a reload. A change
    /// that is made closes its form, and a change that fails keeps it, unless it stopped part way, and the store is read
    /// again either way, as a failure may have changed some of it.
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
      case .changed(.success(let outcome)):
        storing = nil
        state.finishChange(outcome)
        startReadingStore(selecting: outcome.select)
      case .changed(.failure(let error)):
        storing = nil
        state.failChange(error)
        startReadingStore()
      case .copied(let permit, let outcome):
        guard permit === copying else {
          // The copy was revoked after it posted this, as the interface was stopped, and may have been replaced by
          // another since: it is not held, and what it wrote is cleared by its count, which does nothing to what has
          // been written to the clipboard since.
          if case .success(let written) = outcome { _ = context.clipboard().clear(ifChangeCount: written.changeCount) }
          return
        }
        copying = nil
        switch outcome {
        case .success(let written): state.finishCopy(written, at: .now, lasting: clipboardLifetime)
        case .failure(let error): state.failCopy(error)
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
    mutating func suspend(stop: () -> Void) throws {
      decoder.discard()
      // A process that is stopped keeps no time, so the clipboard is cleared before it stops (decision 0008).
      try session.suspend(beforeStopping: { clearBeforeStopping() }, stop: stop)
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
      state.limitMessageScroll(to: InterfaceView.messageScrollLimit(of: state.message, visibleRows: visibleRows))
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
