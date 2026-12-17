import KeystowCore

extension ItemForm {
  /// Why a protected exposure is refused in a store that cannot seal, when nothing says more.
  static let cannotProtectProblem = "this store cannot protect a value yet"

  /// Why a move that keeps the name is refused.
  static let sameNameProblem = "the name is the same"

  /// What each row would be refused for, as the commands would refuse it (decision 0008: "Checked as it is typed"), one
  /// reason for each row that has one. `existing` holds the names that items have, `unreadable` those that this version
  /// cannot read, and `canSeal` says whether the store can protect a value, and `sealRefusal` why not. An empty name, a
  /// name that ends in `/` and an empty value are reported once the form has asked to be saved.
  ///
  /// - A name that is not valid, or is taken.
  /// - For a move, an item that this version cannot read among those that move, which comes before any refusal of the
  ///   new name.
  /// - A field's name that `FieldKey` refuses, or that two fields have.
  /// - A field's text that starts with `=` or that `validateField` refuses, and a reference to a name that is not valid.
  ///   A reference to an item that does not exist is no problem: it is written with a warning.
  /// - A protected exposure, for an item that is not protected already, when the store cannot seal.
  /// - A value that dropped bytes, or that is empty.
  func problems(
    existing: Set<ItemName>, canSeal: Bool, sealRefusal: String = ItemForm.cannotProtectProblem,
    unreadable: Set<ItemName> = []
  ) -> [RowID: String] {
    problems(
      existing: existing, canSeal: canSeal, sealRefusal: sealRefusal, unreadable: unreadable, reportsEmpty: saveAsked)
  }

  /// Whether the form could be saved: it has no problem, an empty name or value included.
  func canSave(existing: Set<ItemName>, canSeal: Bool, unreadable: Set<ItemName> = []) -> Bool {
    problems(
      existing: existing, canSeal: canSeal, sealRefusal: Self.cannotProtectProblem, unreadable: unreadable,
      reportsEmpty: true
    ).isEmpty
  }

  /// Whether the row of the value takes no key: a row other than the value has a problem, or the name is not finished
  /// (empty, or a folder's prefill that ends in `/`), so that a value is never typed for a change that would be
  /// refused. A form with no value row has none to lock.
  func valueIsLocked(existing: Set<ItemName>, canSeal: Bool) -> Bool {
    rows.contains(.value)
      && problems(
        existing: existing, canSeal: canSeal, sealRefusal: Self.cannotProtectProblem, unreadable: [], reportsEmpty: true
      ).keys.contains { $0 != .value }
  }

  private func problems(
    existing: Set<ItemName>, canSeal: Bool, sealRefusal: String, unreadable: Set<ItemName>, reportsEmpty: Bool
  ) -> [RowID: String] {
    var problems = fieldProblems()
    if case .newItem = kind, let problem = nameProblem(existing: existing, reportsEmpty: reportsEmpty) {
      problems[.name] = problem
    }
    if let problem = moveProblem(existing: existing, unreadable: unreadable, reportsEmpty: reportsEmpty) {
      problems[.name] = problem
    }
    if exposure == .protected, !canSeal, !isProtectedAlready {
      problems[.exposure] = sealRefusal
    }
    switch kind {
    case .newItem, .newValue:
      if let refusal = valueInput.refusal {
        problems[.value] = KeystowError.valueRefused(reason: refusal).message
      } else if valueInput.isEmpty, reportsEmpty {
        problems[.value] = KeystowError.valueRefused(reason: "is empty").message
      }
    case .edit, .moveItem, .moveFolder:
      break
    }
    return problems
  }

  /// Why `mv` would refuse the name that the row holds, for a form that moves. An item that this version cannot read
  /// among those that move comes first, as `mv` refuses it before it looks at where they go, with the message that `mv`
  /// gives. Nothing is said of an unchanged name, or of one that is empty or ends in `/` where an item is moved, until
  /// save is asked for: they are how the form starts, or not finished. The refusals are then those of
  /// `MoveTarget.parse`, and a new name, or a name in the moved folder's new place, that an item has already.
  private func moveProblem(existing: Set<ItemName>, unreadable: Set<ItemName>, reportsEmpty: Bool) -> String? {
    let old: String
    let movesItem: Bool
    // The items that move, shortest name first, as `mv` takes them.
    let moving: [ItemName]
    switch kind {
    case .moveItem(let item): (old, movesItem, moving) = (item.rawValue, true, [item])
    case .moveFolder(let folder):
      (old, movesItem) = (folder.description, false)
      moving = existing.filter { folder.contains($0) }.sorted {
        ($0.rawValue.utf8.count, $0) < ($1.rawValue.utf8.count, $1)
      }
    case .newItem, .newValue, .edit: return nil
    }
    if let unreadableItem = moving.first(where: unreadable.contains) {
      return KeystowError.unreadable(unreadableItem).message
    }
    let new = name.text
    if new == old { return reportsEmpty ? Self.sameNameProblem : nil }
    if new.isEmpty || (movesItem && new.hasSuffix("/")), !reportsEmpty { return nil }
    do {
      let target = try MoveTarget.parse(old: old, new: new)
      var moves: [(from: ItemName, to: ItemName)] = target.item.map { [$0] } ?? []
      if let folder = target.folder {
        moves = existing.filter { folder.from.contains($0) }.sorted().compactMap { name in
          (try? folder.from.rename(name, to: folder.to)).map { (name, $0) }
        }
      }
      let leaving = Set(moves.map(\.from))
      return moves.first { existing.contains($0.to) && !leaving.contains($0.to) }.map {
        KeystowError.alreadyExists($0.to).message
      }
    } catch {
      return Self.message(of: error)
    }
  }

  private var isProtectedAlready: Bool {
    guard case .edit(_, let current) = kind else { return false }
    return current.exposure == .protected
  }

  private func nameProblem(existing: Set<ItemName>, reportsEmpty: Bool) -> String? {
    // A name that is empty, or that ends in `/` as a folder's prefill does, is not finished: it is reported once save is
    // asked.
    if name.isEmpty || name.text.hasSuffix("/") { return reportsEmpty ? KeystowError.invalidName.message : nil }
    do {
      let item = try ItemName(name.text)
      return existing.contains(item) ? KeystowError.alreadyExists(item).message : nil
    } catch {
      return Self.message(of: error)
    }
  }

  /// The problems of the fields' names and texts, on the rows that hold them. A field that is given twice is reported
  /// on the row of its name, and a row has the first reason that it is refused for.
  private func fieldProblems() -> [RowID: String] {
    let entries = fieldEntries.filter(\.isActive)
    var counts: [String: Int] = [:]
    for entry in entries where !entry.field.input.isEmpty { counts[entry.key, default: 0] += 1 }
    var problems: [RowID: String] = [:]
    for entry in entries {
      let key: FieldKey
      do {
        key = try FieldKey(entry.key)
      } catch {
        problems[entry.keyRow] = Self.message(of: error)
        continue
      }
      if counts[entry.key, default: 0] > 1 {
        problems[entry.keyRow] = KeystowError.invalidField(key: entry.key, reason: "is given more than once").message
      }
      do {
        if let value = try entry.value() {
          _ = try FieldChanges(changes: [(key: key, change: .set(value))], exposure: nil)
        }
      } catch {
        if problems[entry.textRow] == nil { problems[entry.textRow] = Self.message(of: error) }
      }
    }
    return problems
  }

  private static func message(of error: any Error) -> String {
    (error as? KeystowError)?.message ?? "\(error)"
  }
}
