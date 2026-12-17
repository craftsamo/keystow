import KeystowCore

/// The form of one change to the store, a list of rows with one of them focused, changed by keys alone (decision 0008:
/// "Forms"). It touches no terminal and no store. What it holds of a value is a `HiddenInput`, which shows no byte of it,
/// and whose buffer a copy of the form shares until one of them changes it.
///
/// Control-C and Control-Z are not its keys: the interface takes them before the form sees a key.
struct ItemForm: Sendable {
  /// The change that the form is for.
  enum Kind: Equatable, Sendable {
    /// A new item, in the folder whose path this is, empty for the top level. The form has every row.
    case newItem(folder: String)
    /// A new value for an item that exists: the value row alone.
    case newValue(ItemName)
    /// The fields and exposure of an item that exists, as `current` holds them: every row but the name and the value.
    /// Emptying a field removes it.
    case edit(ItemName, current: ItemDocument)
    /// A new name for an item that exists: the name row alone, which starts as the item's name.
    case moveItem(ItemName)
    /// A new path for a folder: the name row alone, which starts as the folder's path and its `/`. Every item in the
    /// folder moves with it.
    case moveFolder(Folder)
  }

  /// The well-known fields that have a row of their own, in the order of the rows: all but `type`.
  static let formFields = WellKnownField.allCases.filter { $0 != .type }

  let kind: Kind

  /// The new item's name, prefilled with its folder's path and a `/`.
  private(set) var name = TextInput()

  /// The chosen type, or none.
  private(set) var type: ItemType?

  /// The exposure shown. For a new item it is the default of the type until the person chooses one.
  private(set) var exposure = Exposure.default(for: nil)

  /// The well-known fields other than `type`, each one's row.
  private(set) var fields = Dictionary(uniqueKeysWithValues: ItemForm.formFields.map { ($0, FormField()) })

  /// The fields that have a name of the person's choosing, in the order of their rows.
  private(set) var freeFields: [FreeField] = []

  /// The value, which only a new item and a new value have a row for.
  private(set) var valueInput = HiddenInput()

  /// The focused row.
  private(set) var focus = RowID.value

  /// What the last key was refused for, if it was: shown until the next key.
  private(set) var message: String?

  /// Whether the form asked to be saved. The checks report an empty name or value only from then on, as the person has
  /// not had the chance to fill them in before.
  private(set) var saveAsked = false

  private var exposureIsChosen = false
  private var nextFreeID = 0

  init(_ kind: Kind) {
    self.kind = kind
    switch kind {
    case .newItem(let folder):
      name = TextInput(folder.isEmpty ? "" : folder + "/")
    case .newValue:
      break
    case .moveItem(let item):
      name = TextInput(item.rawValue)
    case .moveFolder(let folder):
      name = TextInput(folder.description)
    case .edit(_, let current):
      type = current.type
      exposure = current.exposure
      for (key, value) in current.fields.sorted(by: { $0.key < $1.key }) where key.wellKnown != .type {
        if let known = key.wellKnown {
          fields[known] = FormField(value)
        } else {
          freeFields.append(
            FreeField(id: nextFreeID, key: TextInput(key.rawValue), field: FormField(value), isExisting: true))
          nextFreeID += 1
        }
      }
    }
    focus = rows[0]
  }

  /// The rows, from the first to the last.
  var rows: [RowID] {
    let fieldRows: [RowID] =
      [.type, .exposure] + Self.formFields.map(RowID.field)
      + freeFields.flatMap { [RowID.freeKey($0.id), .freeText($0.id)] } + [.addField]
    switch kind {
    case .newItem: return [.name] + fieldRows + [.value]
    case .newValue: return [.value]
    case .edit: return fieldRows
    case .moveItem, .moveFolder: return [.name]
    }
  }

  /// Whether the exposure shown is the one that the type gives, which a new item's is until it is chosen.
  var exposureIsDefault: Bool {
    if case .newItem = kind { return !exposureIsChosen }
    return false
  }

  /// The name of the item the change is for: the name typed for a new item, when it is valid, and the item's own
  /// otherwise. A folder has none.
  var itemName: ItemName? {
    switch kind {
    case .newItem: try? ItemName(name.text)
    case .newValue(let item), .edit(let item, _), .moveItem(let item): item
    case .moveFolder: nil
    }
  }

  /// The text that the row holds, for a row that holds some.
  func input(of row: RowID) -> TextInput? {
    switch row {
    case .name: name
    case .field(let field): fields[field]?.input
    case .freeKey(let id): freeField(id)?.key
    case .freeText(let id): freeField(id)?.field.input
    case .type, .exposure, .addField, .value: nil
    }
  }

  /// Whether the row holds a text or a reference, for a field's row, or its name's.
  func fieldKind(of row: RowID) -> FieldKind? {
    switch row {
    case .field(let field): fields[field]?.kind
    case .freeKey(let id), .freeText(let id): freeField(id)?.field.kind
    case .name, .type, .exposure, .addField, .value: nil
    }
  }

  /// Whether the row is the name of a field that the item has already, which stays as it is.
  func isLocked(_ row: RowID) -> Bool {
    guard case .freeKey(let id) = row else { return false }
    return freeField(id)?.isExisting == true
  }

  /// Changes the form by `key`. Up, Down, Tab and Shift-Tab move between rows. Enter moves to the next row, adds a field
  /// on the row for that, and asks to save on the last row; Control-S asks to save from any row, and Escape asks to
  /// cancel. Control-R turns a field's text into a reference and back. Left and Right choose a type or an exposure. Any
  /// other key goes to the focused row, and a refusal of it is the `message`.
  ///
  /// `existing` and `canSeal` are what `problems` checks against. While a row other than the value has a problem, the
  /// value row takes no key (`valueIsLocked`), so that a value is never typed for a change that would be refused.
  mutating func handle(_ key: Key, existing: Set<ItemName> = [], canSeal: Bool = true) -> FormOutcome? {
    message = nil
    // A row that does not take a paste leaves its buffer, which may hold a value: it is wiped here.
    defer { if case .paste(let pasted) = key { pasted.wipe() } }
    switch key {
    case .up, .backTab:
      move(by: -1)
    case .down, .tab:
      move(by: 1)
    case .escape:
      return .cancel
    case .control("s"):
      return asksToSave()
    case .enter:
      if focus == .addField {
        addFreeField()
      } else if focus == rows.last {
        return asksToSave()
      } else {
        move(by: 1)
      }
    case .control("r"):
      toggleKind()
    default:
      if case .refused(let reason) = edit(key, existing: existing, canSeal: canSeal) { message = reason }
    }
    return nil
  }

  /// Moves the focus to the first row that `problems` names, so that its reason shows. The focus stays where it is when
  /// no row has a problem.
  mutating func focusFirstProblem(existing: Set<ItemName>, canSeal: Bool, unreadable: Set<ItemName> = []) {
    let problems = problems(existing: existing, canSeal: canSeal, unreadable: unreadable)
    if let row = rows.first(where: { problems[$0] != nil }) { focus = row }
  }

  /// Shows `reason`, which the store gave for refusing the change, until the next key.
  mutating func show(_ reason: String) {
    message = reason
  }

  /// The value, checked as `set` checks it, and overwritten afterwards, whether it was taken or refused.
  mutating func takeValue() throws -> SecretValue {
    defer { valueInput.wipe() }
    return try valueInput.value()
  }

  /// Overwrites what was typed for the value. The interface calls it when the form is left.
  mutating func wipe() {
    valueInput.wipe()
  }

  private func freeField(_ id: Int) -> FreeField? {
    freeFields.first { $0.id == id }
  }

  private mutating func asksToSave() -> FormOutcome {
    saveAsked = true
    return .save
  }

  private mutating func move(by step: Int) {
    guard let index = rows.firstIndex(of: focus) else { return }
    focus = rows[min(max(index + step, 0), rows.count - 1)]
  }

  private mutating func addFreeField() {
    freeFields.append(FreeField(id: nextFreeID, key: TextInput(), field: FormField(), isExisting: false))
    focus = .freeKey(nextFreeID)
    nextFreeID += 1
  }

  private mutating func toggleKind() {
    switch focus {
    case .field(let field):
      fields[field]?.kind.toggle()
    case .freeKey(let id), .freeText(let id):
      if let index = freeFields.firstIndex(where: { $0.id == id }) { freeFields[index].field.kind.toggle() }
    case .name, .type, .exposure, .addField, .value:
      break
    }
  }

  /// Gives `key` to the focused row.
  private mutating func edit(_ key: Key, existing: Set<ItemName>, canSeal: Bool) -> InputResult {
    switch focus {
    case .name:
      return name.handle(key)
    case .field(let field):
      return fields[field]?.input.handle(key) ?? .ignored
    case .freeKey(let id):
      guard let index = freeFields.firstIndex(where: { $0.id == id }), !freeFields[index].isExisting else {
        return .ignored
      }
      return freeFields[index].key.handle(key)
    case .freeText(let id):
      guard let index = freeFields.firstIndex(where: { $0.id == id }) else { return .ignored }
      return freeFields[index].field.input.handle(key)
    case .type:
      guard let step = Self.step(of: key) else { return .ignored }
      type = Self.cycled([nil] + ItemType.allCases.map(Optional.some), from: type, by: step)
      if exposureIsDefault { exposure = .default(for: type) }
      return .taken
    case .exposure:
      guard let step = Self.step(of: key) else { return .ignored }
      exposure = Self.cycled(Exposure.allCases, from: exposure, by: step)
      exposureIsChosen = true
      return .taken
    case .addField:
      return .ignored
    case .value:
      guard !valueIsLocked(existing: existing, canSeal: canSeal) else { return .ignored }
      let result = valueInput.handle(key)
      guard case .refused(let reason) = result else { return result }
      // The command that takes a value of several lines: `set` with the item's name, and `--replace` for an item that
      // has a value already.
      let command = if case .newValue = kind { "set --replace " } else { "set " }
      return .refused(reason.replacing("set NAME", with: command + (itemName?.rawValue ?? "NAME")))
    }
  }

  /// How far a key moves a choice: left is back, right is on.
  private static func step(of key: Key) -> Int? {
    switch key {
    case .left: -1
    case .right: 1
    default: nil
    }
  }

  /// The choice `step` places from `current`, going round at the ends.
  private static func cycled<Choice: Equatable>(_ choices: [Choice], from current: Choice, by step: Int) -> Choice {
    let index = choices.firstIndex(of: current) ?? 0
    return choices[(index + step + choices.count) % choices.count]
  }
}
