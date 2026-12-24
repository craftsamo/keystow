import KeystowCore

/// What the interface asks its loop to do after a key.
enum InterfaceEffect: Equatable, Sendable {
  case quit, suspend, reload
  /// Open the `url` of the item, as `open` does.
  case openURL(ItemName)
  /// Store the item `name` with `changes` and `value`, as `set` does, and as `set --replace` when `replace` is true.
  /// `value` is a copy that the form made for the change, in a buffer that whoever stores owns and wipes: the form keeps
  /// its own, for a change that fails.
  case store(name: ItemName, changes: FieldChanges, replace: Bool, value: SecretBytes)
  /// Change the fields and exposure of the item `name`, as `edit` does.
  case edit(name: ItemName, changes: FieldChanges)
  /// Rename an item, or a folder and every item in it, and rewrite the references to them, as `mv` does.
  case move(MoveTarget)
  /// Remove the item `name`, as `rm` does.
  case remove(ItemName)
  /// Copy the value of the item `name` to the clipboard, after a touch of Touch ID.
  case copy(ItemName)
}

/// What a change said, until the next key: one line for the bottom of the screen, or several, which show in a box over
/// the panes.
struct InterfaceMessage: Equatable, Sendable {
  var lines: [String]
  var isError: Bool

  init(lines: [String], isError: Bool) {
    self.lines = lines
    self.isError = isError
  }

  init(text: String, isError: Bool) {
    self.init(lines: [text], isError: isError)
  }

  /// The message as one line.
  var text: String { lines.joined(separator: "; ") }
}

extension StoreProblem {
  /// The item that the problem is about; `nil` for a problem of the store.
  var item: ItemName? {
    switch self {
    case .storeUnavailable, .passwordLost, .rekeyUnfinished: nil
    case .missingReference(let item, _, _), .expired(let item, _), .unreadable(let item), .unopenable(let item, _):
      item
    }
  }
}

/// Everything the interface shows, changed by keys alone (decision 0008). It touches no terminal and no store: the
/// loop hands it the snapshot of the store, and does what its effects ask.
struct InterfaceState {
  /// Which part of the interface the keys that move go to.
  enum Focus: Equatable, Sendable {
    case tree, item
  }

  /// What covers the tree and the item, and takes the keys until it is closed.
  enum Overlay: Equatable, Sendable {
    /// The list of keys, scrolled by `offset` lines. The state does not know how long the list is: see
    /// `limitHelpScroll(to:)`.
    case help(offset: Int)
    /// The list of what `check` finds, with the problem that Enter would go to.
    case problems(selected: Int)
  }

  /// How far a scroll to the end goes before the loop limits it to what there is to scroll.
  private static let furthestScroll = Int.max / 2

  /// What the bottom line says when `v` finds no item selected.
  private static let selectToGiveValue = "select an item to give it a new value"

  /// What the bottom line says when `e` finds no item selected.
  private static let selectToEdit = "select an item to edit it"

  /// What a form says of a change that failed with something that is not a `KeystowError`.
  private static let unchangedItem = "the item could not be changed"

  /// What a form says of a store that failed with something that is not a `KeystowError`.
  private static let unstoredItem = "the item cannot be stored"

  /// What the bottom line says when `c` finds no problem.
  private static let noProblems = "no problems found"

  /// What the bottom line says when `o` finds no item selected.
  private static let selectToOpen = "select an item to open its url"

  /// What the bottom line says when `d` finds nothing selected.
  private static let selectToRemove = "select an item to remove it"

  /// What the bottom line says when `d` finds a folder selected.
  private static let selectToRemoveNotAFolder = "select an item to remove it; rm takes no folder"

  /// What the bottom line says when `m` finds nothing selected.
  private static let selectToMove = "select an item or a folder to move it"

  /// What the bottom line says when a form that edits an item asks for no change.
  private static let nothingChanged = "nothing changed"

  /// What the bottom line says when `y` finds nothing selected, or a folder.
  private static let selectToCopy = "select an item to copy its value"

  /// What the bottom line says of a copy that failed with something that is not a `KeystowError`.
  private static let uncopiedValue = "the value could not be copied"

  /// What the bottom line says once the clipboard was cleared.
  private static let clipboardCleared = "the clipboard was cleared"

  /// What the store held at the last load.
  private(set) var snapshot: StoreSnapshot

  /// The folders that are open. Folders start closed.
  private(set) var open: Set<Folder> = []

  /// The selected row, kept across reloads by what it stands for. It is always one of `rows`, or `nil` when there is
  /// none; a change of it puts the item's scroll back at the top.
  private(set) var selected: RowIdentity? {
    didSet { if selected != oldValue { itemScroll = 0 } }
  }

  /// The text that narrows the tree, which stays after `isFiltering` ends.
  private(set) var filter = ""

  /// Whether the keys edit `filter`.
  private(set) var isFiltering = false

  /// Where the keys that move go, when the tree and the item stand side by side.
  private(set) var focus = Focus.tree

  /// What covers the tree and the item now, or `nil` when nothing does.
  private(set) var overlay: Overlay?

  /// The first visible row of the tree, kept so that the selected row stays in view.
  private(set) var treeTop = 0

  /// The lines that the item is scrolled by. The state does not know how long the item is: see `limitItemScroll(to:)`.
  private(set) var itemScroll = 0

  /// Whether the item shows instead of the tree, when one shows at a time.
  private(set) var showsItem = false

  /// What the bottom line says in place of the keys; the next key clears it, but for the keys that scroll a message of
  /// several lines, which shows in a box.
  var message: InterfaceMessage? {
    didSet { if message != oldValue { messageScroll = 0 } }
  }

  /// The lines that the box of a message is scrolled by. The state does not know how many lines fit: see
  /// `limitMessageScroll(to:)`.
  private(set) var messageScroll = 0

  /// Whether the first read of the store is still to arrive. Until `apply(_:selecting:)` takes it, the state holds no
  /// snapshot to speak of, and only the keys that leave or stop act.
  private(set) var isReading = false

  /// Whether the store can seal a protected value, as the last read of it found.
  private(set) var canSeal = false

  /// Why the store cannot seal, as `set` would refuse: what the last read found when `canSeal` is false.
  private(set) var sealRefusal = KeystowError.noRecoveryKey

  /// The form that covers the tree and the item, and takes the keys until it is closed; `nil` when none is open.
  private(set) var form: ItemForm?

  /// Whether the change of the form, or of the removal, is being made. Neither takes a key but the ones that leave or
  /// stop.
  private(set) var isSaving = false

  /// The item that the box of a removal asks about, until `y` confirms it or a key cancels it.
  private(set) var removal: ItemName?

  /// Whether the change that is being made waits for a Touch ID dialog, as `edit` does when it takes an item out of
  /// `protected`.
  private(set) var waitsForTouchID = false

  /// Why `y` copies nothing, which the loop sets from its context's environment: the refusal of a reveal under
  /// `KEYSTOW_NO_REVEAL`. `nil` when values are revealed. The state asks no one, so that no thread starts and no dialog
  /// comes up for a copy that is refused.
  var copyRefusal: KeystowError?

  /// Whether a copy is being made, which waits for a Touch ID dialog. It takes no key but the ones that leave or stop.
  private(set) var isCopying = false

  /// The value that is on the clipboard now, and when it is cleared, or `nil` when the interface put none there.
  private(set) var held: HeldCopy?

  /// The seconds that the bottom line says the held copy has left, as of the last `tick(at:)`.
  private(set) var secondsToClear = 0

  /// The rows that fit in the tree's pane at the last key or `fit(to:)`, or `nil` before there was one.
  private var visibleRows: Int?

  /// The state for `snapshot`, with the first row selected.
  init(snapshot: StoreSnapshot) {
    self.snapshot = snapshot
    settle()
  }

  /// The state of an interface whose first read of the store is still to arrive.
  init() {
    snapshot = StoreSnapshot(path: "", state: .absent, items: [], problems: [])
    isReading = true
  }

  /// The rows of the tree as they are now.
  var rows: [TreeRow] {
    treeRows(snapshot.items, open: open, filter: filter, problems: Set(snapshot.problems.compactMap(\.item)))
  }

  /// The place of the selected row among `rows`.
  var selectedRow: Int? { selectedRow(in: rows) }

  /// The selected item with what `show` adds to it; `nil` when a folder or nothing is selected.
  var selectedDetails: ItemDetails? {
    guard case .item(let name)? = selected else { return nil }
    return try? ItemDetails.of(name, among: snapshot.items)
  }

  /// Changes the state by `key`, which is read as decision 0008 lists the keys, and returns what the loop is to do.
  /// `layout` says whether the tree and the item stand side by side, and how many rows the tree shows. A paste or
  /// bytes that are no key do nothing and leave the message, unless a form is open: they are the form's.
  ///
  /// While a form is open its keys are the form's, after Control-C, which wipes what was typed for the value and leaves,
  /// and Control-Z, which stops and keeps the form.
  mutating func handle(_ key: Key, layout: InterfaceLayout) -> InterfaceEffect? {
    if key == .control("c") { form?.wipe() }
    // A paste that the state does not use, or that the form does not take, leaves a buffer that may hold a value.
    defer { if case .paste(let pasted) = key { pasted.wipe() } }
    if form == nil {
      switch key {
      case .paste, .pasteTooLarge, .invalid: return nil
      default: break
      }
    }
    if layout.isTooSmall || isReading || isCopying { return leavingEffect(of: key) }
    if scrollsMessage(by: key, layout: layout) { return nil }
    message = nil
    visibleRows = layout.visibleRows
    let effect: InterfaceEffect?
    switch key {
    case .control("c"): effect = .quit
    case .control("z"): effect = .suspend
    default:
      if form != nil {
        effect = handleForm(key)
      } else if let removal {
        effect = handleRemoval(key, of: removal)
      } else if let overlay {
        effect = handleOverlay(key, overlay, layout: layout)
      } else if isFiltering {
        handleFiltering(key)
        effect = nil
      } else {
        effect = handleBrowsing(key, layout: layout)
      }
    }
    settle()
    return effect
  }

  /// Takes a new snapshot after a reload. The selection stays on the same row, or on `renamed` when it is given and
  /// exists, or goes to the nearest row before it that is still there. Open folders that no longer exist are dropped.
  /// `canSeal` says whether the store can protect a value, which the forms check, and `sealRefusal` why not.
  mutating func apply(
    _ snapshot: StoreSnapshot, canSeal: Bool = false, sealRefusal: KeystowError = .noRecoveryKey,
    selecting renamed: RowIdentity? = nil
  ) {
    isReading = false
    self.canSeal = canSeal
    self.sealRefusal = sealRefusal
    let oldRows = self.rows
    let oldIndex = selectedRow(in: oldRows)
    self.snapshot = snapshot
    open.formIntersection(Set(snapshot.items.flatMap { RowIdentity.item($0.name).enclosingFolders }))
    let newRows = self.rows
    let present = Set(newRows.map(\.identity))
    if let renamed, exists(renamed) {
      if isHiddenByFilter(renamed) {
        filter = ""
        isFiltering = false
      }
      selected = renamed
    } else if let current = selected, !present.contains(current) {
      let nearest = oldIndex.flatMap { oldRows[..<$0].last { present.contains($0.identity) } }
      selected = nearest?.identity ?? fallbackSelection(in: newRows)
    }
    switch overlay {
    case .problems(let index)?:
      overlay = snapshot.problems.isEmpty ? nil : .problems(selected: min(index, snapshot.problems.count - 1))
    default: break
    }
    settle()
  }

  /// Selects the item named `name`, if there is one: opens every folder above it, ends a filter that hides it and
  /// closes the overlay.
  mutating func select(_ name: ItemName) {
    guard snapshot.items.contains(where: { $0.name == name }) else { return }
    if !name.holds(filter) {
      filter = ""
      isFiltering = false
    }
    open.formUnion(RowIdentity.item(name).enclosingFolders)
    selected = .item(name)
    overlay = nil
    settle()
  }

  /// Keeps the selected row in view for a tree that shows `layout.visibleRows` rows, as when the terminal changes size.
  mutating func fit(to layout: InterfaceLayout) {
    visibleRows = layout.visibleRows
    settle()
  }

  /// Keeps the item's scroll within `maximum`, the most that its text can scroll, which only what draws the item knows.
  mutating func limitItemScroll(to maximum: Int) {
    itemScroll = min(itemScroll, max(0, maximum))
  }

  /// Keeps the box of a message scrolled within `maximum`, the most that it can scroll, which only what draws it knows.
  mutating func limitMessageScroll(to maximum: Int) {
    messageScroll = min(messageScroll, max(0, maximum))
  }

  /// Keeps the list of keys scrolled within `maximum`, the most that it can scroll, which only what draws it knows.
  mutating func limitHelpScroll(to maximum: Int) {
    guard case .help(let offset)? = overlay else { return }
    overlay = .help(offset: min(offset, max(0, maximum)))
  }

  /// The change was made: closes the form, overwriting what was typed for the value, and says what came of it, which is
  /// the warnings that the command would write, a line for each, or else what was done.
  mutating func finishChange(_ outcome: ChangeOutcome) {
    closeForm()
    removal = nil
    message = InterfaceMessage(
      lines: outcome.notices.isEmpty ? [outcome.done] : outcome.notices.map(\.message), isError: false)
  }

  /// The change failed. A failure that stopped part way, after it changed something, says its cause and each change
  /// before it, as its command writes them, and closes the form, whose change is not the one to try again. Any other
  /// failure leaves the form open with what was typed, and says why.
  mutating func failChange(_ error: any Error) {
    if let failure = error as? PartialFailure {
      closeForm()
      removal = nil
      let lines = partialFailureLines(failure.cause, changes: failure.changes.map(\.description))
      message = InterfaceMessage(lines: lines, isError: true)
    } else if removal != nil {
      removal = nil
      isSaving = false
      message = InterfaceMessage(text: Self.unchangedReason(of: error), isError: true)
    } else {
      failStoring(Self.unchangedReason(of: error))
    }
  }

  /// The change of the form was refused or failed: the form stays open with what was typed, and says why.
  mutating func failStoring(_ reason: String) {
    isSaving = false
    waitsForTouchID = false
    form?.show(reason)
  }

  /// The copy was made: the value is on the clipboard until `duration` after it was written, in place of any value that
  /// the interface put there before, whose time is over with it. The bottom line, as of `now`, says how long it stays,
  /// and a copy whose time is over by now is due at once, which the loop clears.
  mutating func finishCopy(_ outcome: CopyOutcome, at now: ContinuousClock.Instant, lasting duration: Duration) {
    isCopying = false
    message = nil
    held = HeldCopy(name: outcome.name, changeCount: outcome.changeCount, clearsAt: outcome.writtenAt + duration)
    tick(at: now)
  }

  /// The copy failed, or was refused: nothing was copied, and the bottom line says why. A value that is held stays held.
  mutating func failCopy(_ error: any Error) {
    isCopying = false
    message = InterfaceMessage(text: (error as? KeystowError)?.message ?? Self.uncopiedValue, isError: true)
  }

  /// The copy that waited was revoked, as the interface stops: nothing is waited for any more, and no message is made.
  mutating func abandonCopy() {
    isCopying = false
  }

  /// Brings the seconds that the bottom line says the held copy has left up to `now`.
  mutating func tick(at now: ContinuousClock.Instant) {
    secondsToClear = held?.secondsLeft(at: now) ?? 0
  }

  /// Takes the held copy away, for the loop to clear: it is no longer shown as held.
  mutating func release() -> HeldCopy? {
    defer {
      held = nil
      secondsToClear = 0
    }
    return held
  }

  /// Says in the bottom line that the clipboard was cleared, which the loop asks for when its clear did clear.
  mutating func announceCleared() {
    message = InterfaceMessage(text: Self.clipboardCleared, isError: false)
  }

  /// Closes the form, if one is open, after overwriting what was typed for the value.
  mutating func closeForm() {
    form?.wipe()
    form = nil
    isSaving = false
    waitsForTouchID = false
  }

  /// What a form or the bottom line says of a change that failed with `error`.
  private static func unchangedReason(of error: any Error) -> String {
    (error as? KeystowError)?.message ?? unchangedItem
  }

  // MARK: Keys

  /// While a message of several lines shows in its box, the arrows, the pages, Home and End scroll it and the message
  /// stays. Any other key is not taken here: it clears the message and does what it does. Returns whether `key` scrolled.
  private mutating func scrollsMessage(by key: Key, layout: InterfaceLayout) -> Bool {
    guard let message, message.lines.count > 1 else { return false }
    let page = max(1, layout.visibleRows - 1)
    switch key {
    case .up: messageScroll = max(0, messageScroll - 1)
    case .down: messageScroll += 1
    case .pageUp: messageScroll = max(0, messageScroll - page)
    case .pageDown: messageScroll += page
    case .home: messageScroll = 0
    case .end: messageScroll = Self.furthestScroll
    default: return false
    }
    return true
  }

  /// What a key asks while nothing else acts, as when the terminal is too small, the store is not read yet or a copy
  /// waits for its dialog: only the keys that leave or stop. `q` is text while the filter is typed, and no key while a
  /// copy waits.
  private func leavingEffect(of key: Key) -> InterfaceEffect? {
    switch key {
    case .control("c"): .quit
    case .control("z"): .suspend
    case .character("q"): isFiltering || form != nil || removal != nil || isCopying ? nil : .quit
    default: nil
    }
  }

  /// A key while the form is open. The form takes it, unless the change is being made. A form that asks to be saved is
  /// saved when it has no problem, and otherwise goes to the row of its first problem, whose reason shows.
  private mutating func handleForm(_ key: Key) -> InterfaceEffect? {
    let (existing, canSeal) = (existingNames, canSeal)
    guard !isSaving, let outcome = form?.handle(key, existing: existing, canSeal: canSeal) else { return nil }
    switch outcome {
    case .cancel:
      closeForm()
      return nil
    case .save:
      switch form?.kind {
      case .edit?: return editEffect()
      case .moveItem?, .moveFolder?: return moveEffect()
      default: return storeEffect()
      }
    }
  }

  /// Whether the form has no problem. When it has one, the focus goes to the row of the first problem, whose reason
  /// shows.
  private mutating func formCanSave() -> Bool {
    let (existing, unreadable) = (existingNames, unreadableNames)
    guard form?.canSave(existing: existing, canSeal: canSeal, unreadable: unreadable) == true else {
      form?.focusFirstProblem(existing: existing, canSeal: canSeal, unreadable: unreadable)
      return false
    }
    return true
  }

  /// What moves what the form's move names, or `nil` when the form has a problem.
  private mutating func moveEffect() -> InterfaceEffect? {
    guard formCanSave() else { return nil }
    do {
      guard let target = try form?.moveTarget() else { return nil }
      isSaving = true
      return .move(target)
    } catch {
      form?.show(Self.unchangedReason(of: error))
      return nil
    }
  }

  /// What edits the form's item, or `nil` when the form has a problem, or asks for no change: the form then closes. The
  /// edit waits for a Touch ID dialog when it takes the item out of `protected`.
  private mutating func editEffect() -> InterfaceEffect? {
    guard formCanSave() else { return nil }
    guard case .edit(let name, let current)? = form?.kind else { return nil }
    do {
      guard let changes = try form?.fieldChanges() else { return nil }
      guard !changes.isEmpty else {
        closeForm()
        message = InterfaceMessage(text: Self.nothingChanged, isError: false)
        return nil
      }
      isSaving = true
      waitsForTouchID = current.exposure == .protected && changes.exposure.map { $0 != .protected } ?? false
      return .edit(name: name, changes: changes)
    } catch {
      form?.show(Self.unchangedReason(of: error))
      return nil
    }
  }

  /// What stores the form's item, or `nil` when the form has a problem. The form is not copied, so that what was typed
  /// for the value has no other copy that its wipe would miss.
  private mutating func storeEffect() -> InterfaceEffect? {
    guard formCanSave() else { return nil }
    guard let name = form?.itemName, let kind = form?.kind else { return nil }
    do {
      guard let changes = try form?.fieldChanges(), let value = try form?.valueInput.copyOfBytes() else { return nil }
      let replace = if case .newValue = kind { true } else { false }
      isSaving = true
      return .store(name: name, changes: changes, replace: replace, value: value)
    } catch {
      form?.show((error as? KeystowError)?.message ?? Self.unstoredItem)
      return nil
    }
  }

  /// The names that the store's items have, which a form checks a new name against.
  private var existingNames: Set<ItemName> { Set(snapshot.items.map(\.name)) }

  /// The names of the items that this version cannot read, which a move is refused for before anything else.
  var unreadableNames: Set<ItemName> { Set(snapshot.items.filter { $0.document == nil }.map(\.name)) }

  /// Whether the last read found that the store has lost its password, which the bottom line then says: a form that
  /// stores a value is not opened, since what it stores would be refused.
  private mutating func refusesNewValues() -> Bool {
    for case .passwordLost(let path) in snapshot.problems {
      message = InterfaceMessage(text: KeystowError.passwordLost(path: path).message, isError: true)
      return true
    }
    return false
  }

  /// `n`: opens the form of a new item, in the folder of the selected row, or says why it cannot.
  private mutating func openNewItemForm() {
    guard !refusesNewValues() else { return }
    let folder =
      switch selected {
      case .folder(let folder)?: folder.path
      case .item(let name)?: RowIdentity.item(name).enclosingFolders.last?.path ?? ""
      case nil: ""
      }
    form = ItemForm(.newItem(folder: folder))
  }

  /// `v`: opens the form of a new value for the selected item, or says why it cannot.
  private mutating func openNewValueForm() {
    guard !refusesNewValues() else { return }
    guard case .item(let name)? = selected else {
      message = InterfaceMessage(text: Self.selectToGiveValue, isError: true)
      return
    }
    guard snapshot.items.contains(where: { $0.name == name && $0.document != nil }) else {
      message = InterfaceMessage(text: KeystowError.unreadable(name).message, isError: true)
      return
    }
    let isProtected = snapshot.items.first { $0.name == name }?.document?.exposure == .protected
    guard canSeal || !isProtected else {
      // `set --replace` seals the new value, so it would be refused for the same reason.
      message = InterfaceMessage(text: sealRefusal.message, isError: true)
      return
    }
    form = ItemForm(.newValue(name))
  }

  /// `e`: opens the form of the selected item's fields and exposure, or says why it cannot.
  private mutating func openEditForm() {
    guard case .item(let name)? = selected else {
      message = InterfaceMessage(text: Self.selectToEdit, isError: true)
      return
    }
    guard let document = snapshot.items.first(where: { $0.name == name })?.document else {
      message = InterfaceMessage(text: KeystowError.unreadable(name).message, isError: true)
      return
    }
    form = ItemForm(.edit(name, current: document))
  }

  /// A key while the box of a removal asks: `y` removes the item, Escape and `n` cancel, and no other key does anything.
  /// Once the item is being removed, no key does.
  private mutating func handleRemoval(_ key: Key, of name: ItemName) -> InterfaceEffect? {
    guard !isSaving else { return nil }
    switch key {
    case .character("y"):
      isSaving = true
      return .remove(name)
    case .character("n"), .escape: removal = nil
    default: break
    }
    return nil
  }

  /// `d`: opens the box that asks whether to remove the selected item, or says why it cannot.
  private mutating func openRemoval() {
    switch selected {
    case .item(let name)?: removal = name
    case .folder?: message = InterfaceMessage(text: Self.selectToRemoveNotAFolder, isError: true)
    case nil: message = InterfaceMessage(text: Self.selectToRemove, isError: true)
    }
  }

  /// `y`: the effect that copies the selected item's value, or says why it cannot: values are not revealed, nothing or a
  /// folder is selected, or this version cannot read the item. Nothing is asked of anyone before it is known that the
  /// copy can be made.
  private mutating func copyEffect() -> InterfaceEffect? {
    if let copyRefusal {
      message = InterfaceMessage(text: copyRefusal.message, isError: true)
      return nil
    }
    guard case .item(let name)? = selected else {
      message = InterfaceMessage(text: Self.selectToCopy, isError: true)
      return nil
    }
    guard snapshot.items.contains(where: { $0.name == name && $0.document != nil }) else {
      message = InterfaceMessage(text: KeystowError.unreadable(name).message, isError: true)
      return nil
    }
    isCopying = true
    return .copy(name)
  }

  /// `m`: opens the form of a new name for the selected item, or a new path for the selected folder, or says that there
  /// is none.
  private mutating func openMoveForm() {
    switch selected {
    case .item(let name)?: form = ItemForm(.moveItem(name))
    case .folder(let folder)?: form = ItemForm(.moveFolder(folder))
    case nil: message = InterfaceMessage(text: Self.selectToMove, isError: true)
    }
  }

  /// A key while `overlay` is shown. `q` leaves the interface from either list.
  private mutating func handleOverlay(_ key: Key, _ overlay: Overlay, layout: InterfaceLayout) -> InterfaceEffect? {
    if key == .character("q") { return .quit }
    switch overlay {
    case .help(let offset): handleHelp(key, offset: offset, page: max(1, layout.visibleRows))
    case .problems(let index): handleProblems(key, selected: index, layout: layout)
    }
    return nil
  }

  /// A key in the list of keys: the arrows, the pages, Home and End scroll it, and any other key closes it.
  private mutating func handleHelp(_ key: Key, offset: Int, page: Int) {
    switch key {
    case .up: overlay = .help(offset: max(0, offset - 1))
    case .down: overlay = .help(offset: offset + 1)
    case .pageUp: overlay = .help(offset: max(0, offset - page))
    case .pageDown: overlay = .help(offset: offset + page)
    case .home: overlay = .help(offset: 0)
    case .end: overlay = .help(offset: Self.furthestScroll)
    default: overlay = nil
    }
  }

  /// A key in the list of problems: the arrows move, Enter goes to the item, which shows, and Escape closes it.
  private mutating func handleProblems(_ key: Key, selected index: Int, layout: InterfaceLayout) {
    let problems = snapshot.problems
    switch key {
    case .up: overlay = .problems(selected: max(0, index - 1))
    case .down: overlay = .problems(selected: min(problems.count - 1, index + 1))
    case .enter:
      guard problems.indices.contains(index), let item = problems[index].item else { return }
      select(item)
      if layout.isSideBySide { focus = .item } else { showsItem = true }
    case .escape: overlay = nil
    default: break
    }
  }

  /// A key while the filter is typed: text edits it, Enter keeps it, Escape clears it, and the arrows still move.
  private mutating func handleFiltering(_ key: Key) {
    switch key {
    case .character(let character): filter.append(character)
    case .backspace: if !filter.isEmpty { filter.removeLast() }
    case .enter: isFiltering = false
    case .escape:
      isFiltering = false
      filter = ""
    case .up: moveSelection(by: -1)
    case .down: moveSelection(by: 1)
    default: break
    }
  }

  /// A key with no overlay and no filter typed. Returns what the loop is to do, if the key asks for it.
  private mutating func handleBrowsing(_ key: Key, layout: InterfaceLayout) -> InterfaceEffect? {
    let isSideBySide = layout.isSideBySide
    let isItemFocused = isSideBySide ? focus == .item : showsItem
    let page = max(1, layout.visibleRows)
    switch key {
    case .up, .character("k"): move(by: -1, scrollingItem: isItemFocused)
    case .down, .character("j"): move(by: 1, scrollingItem: isItemFocused)
    case .pageUp: move(by: -page, scrollingItem: isItemFocused)
    case .pageDown: move(by: page, scrollingItem: isItemFocused)
    case .home:
      if isItemFocused { itemScroll = 0 } else { moveSelection(by: -rows.count) }
    case .end:
      if isItemFocused { itemScroll = Self.furthestScroll } else { moveSelection(by: rows.count) }
    case .right, .character("l"):
      if !isItemFocused { goRight(isSideBySide: isSideBySide) }
    case .left, .character("h"):
      if !isSideBySide && showsItem { showsItem = false } else if !isItemFocused { goLeft() }
    case .enter: activateSelection(isSideBySide: isSideBySide)
    case .tab:
      if isSideBySide { focus = focus == .tree ? .item : .tree } else { showsItem.toggle() }
    case .escape:
      if !isSideBySide && showsItem {
        showsItem = false
      } else if focus == .item {
        focus = .tree
      } else {
        filter = ""
      }
    case .character("/"):
      // The filter narrows the tree, which a person who looks at the item alone has to see.
      if !isSideBySide { showsItem = false }
      isFiltering = true
    case .character("c"):
      if snapshot.problems.isEmpty {
        message = InterfaceMessage(text: Self.noProblems, isError: false)
      } else {
        overlay = .problems(selected: 0)
      }
    case .character("n"): openNewItemForm()
    case .character("v"): openNewValueForm()
    case .character("e"): openEditForm()
    case .character("m"): openMoveForm()
    case .character("d"): openRemoval()
    case .character("y"): return copyEffect()
    case .character("o"):
      if case .item(let name)? = selected { return .openURL(name) }
      message = InterfaceMessage(text: Self.selectToOpen, isError: true)
    case .character("r"): return .reload
    case .character("?"): overlay = .help(offset: 0)
    case .character("q"): return .quit
    default: break
    }
    return nil
  }

  /// Moves the selection by `delta` rows, or scrolls the item by `delta` lines.
  private mutating func move(by delta: Int, scrollingItem: Bool) {
    if scrollingItem { itemScroll = max(0, itemScroll + delta) } else { moveSelection(by: delta) }
  }

  /// Moves the selection by `delta` rows, and stops at the first row and the last.
  private mutating func moveSelection(by delta: Int) {
    let rows = self.rows
    guard !rows.isEmpty else { return }
    let current = selectedRow(in: rows) ?? (delta > 0 ? -1 : rows.count)
    selected = rows[min(max(current + delta, 0), rows.count - 1)].identity
  }

  /// Right: opens a closed folder, goes into an open one, and shows the item when one shows at a time.
  private mutating func goRight(isSideBySide: Bool) {
    let rows = self.rows
    guard let index = selectedRow(in: rows) else { return }
    switch rows[index] {
    case .folder(let folder, let depth, let isOpen):
      if !isOpen {
        open.insert(folder)
      } else if index + 1 < rows.count, rows[index + 1].depth > depth {
        selected = rows[index + 1].identity
      }
    case .item:
      if !isSideBySide { showsItem = true }
    }
  }

  /// Left: closes an open folder, and otherwise goes to the folder above. A filter shows every folder open, so it
  /// closes none.
  private mutating func goLeft() {
    let rows = self.rows
    if let index = selectedRow(in: rows), case .folder(let folder, _, true) = rows[index], filter.isEmpty {
      open.remove(folder)
    } else if let parent = selected?.enclosingFolders.last {
      selected = .folder(parent)
    }
  }

  /// Enter: opens or closes a folder, and goes to the item.
  private mutating func activateSelection(isSideBySide: Bool) {
    let rows = self.rows
    guard let index = selectedRow(in: rows) else { return }
    switch rows[index] {
    case .folder(let folder, _, let isOpen):
      guard filter.isEmpty else { return }
      if isOpen { open.remove(folder) } else { open.insert(folder) }
    case .item:
      if isSideBySide { focus = .item } else { showsItem = true }
    }
  }

  // MARK: Consistency

  /// The place of the selected row among `rows`.
  private func selectedRow(in rows: [TreeRow]) -> Int? {
    guard let selected else { return nil }
    return rows.firstIndex { $0.identity == selected }
  }

  /// Whether the store holds the item, or an item in the folder.
  private func exists(_ identity: RowIdentity) -> Bool {
    switch identity {
    case .item(let name): snapshot.items.contains { $0.name == name }
    case .folder(let folder): snapshot.items.contains { folder.contains($0.name) }
    }
  }

  /// Whether the filter leaves the row of `identity` out: an item whose name does not hold it, or a folder none of whose
  /// items does.
  private func isHiddenByFilter(_ identity: RowIdentity) -> Bool {
    switch identity {
    case .item(let name): !name.holds(filter)
    case .folder(let folder): !snapshot.items.contains { folder.contains($0.name) && $0.name.holds(filter) }
    }
  }

  /// Where the selection goes when its row is gone: the first row, or with a filter the first item that it leaves.
  private func fallbackSelection(in rows: [TreeRow]) -> RowIdentity? {
    guard !filter.isEmpty else { return rows.first?.identity }
    return (rows.first { if case .item = $0 { true } else { false } } ?? rows.first)?.identity
  }

  /// After a change: puts the selection on a row that exists, opening the folders above it unless a filter is in
  /// the way, and moves `treeTop` so that it is in view.
  private mutating func settle() {
    if filter.isEmpty, let selected { open.formUnion(selected.enclosingFolders) }
    let rows = self.rows
    if selectedRow(in: rows) == nil { selected = fallbackSelection(in: rows) }
    guard let visible = visibleRows, visible > 0 else { return }
    var top = treeTop
    if let index = selectedRow(in: rows) {
      if index < top { top = index } else if index >= top + visible { top = index - visible + 1 }
    }
    treeTop = max(0, min(top, rows.count - visible))
  }
}
