import KeystowCore

/// One field of a form as the person has it: the rows of its name and of its text, which are the one row for a field
/// that has a row of its own, and what is typed.
struct FormFieldEntry {
  let keyRow: RowID
  let textRow: RowID
  /// The field's name as typed, or fixed for a field that has a row of its own.
  let key: String
  let field: FormField

  /// Whether the person has typed anything for the field, its name or its text. A row that holds nothing is no field.
  var isActive: Bool { !key.isEmpty || !field.input.isEmpty }

  /// What the field holds, or `nil` when its text is empty: text, or a reference when the name typed is a valid one.
  func value() throws -> FieldValue? {
    let text = field.input.text
    guard !text.isEmpty else { return nil }
    switch field.kind {
    case .text: return .text(text)
    case .reference: return .reference(try ItemName(text))
    }
  }
}

extension ItemForm {
  /// The move that a form of an item or a folder asks for, as `mv` checks its command line: the old name or path, and
  /// what the name row holds. `nil` for a form that moves nothing. Throws what `mv` would refuse.
  func moveTarget() throws -> MoveTarget? {
    switch kind {
    case .moveItem(let item): try MoveTarget.parse(old: item.rawValue, new: name.text)
    case .moveFolder(let folder): try MoveTarget.parse(old: folder.description, new: name.text)
    case .newItem, .newValue, .edit: nil
    }
  }

  /// Every field the form has, the type first, then the well-known fields, then the free-form ones.
  var fieldEntries: [FormFieldEntry] {
    let typeEntry = FormFieldEntry(
      keyRow: .type, textRow: .type, key: WellKnownField.type.rawValue,
      field: FormField(input: TextInput(type?.rawValue ?? "")))
    let known = Self.formFields.map {
      FormFieldEntry(keyRow: .field($0), textRow: .field($0), key: $0.rawValue, field: fields[$0] ?? FormField())
    }
    let free = freeFields.map {
      FormFieldEntry(keyRow: .freeKey($0.id), textRow: .freeText($0.id), key: $0.key.text, field: $0.field)
    }
    return [typeEntry] + known + free
  }

  /// The changes that the form asks for, as the command line would give them: each field that is set to what it holds,
  /// and, for an edit, a field that was emptied removed. A field that holds what the item has already is no change. A new
  /// item's exposure is given only when the person chose it, and an edit's only when it differs from the item's.
  /// Throws what the commands would refuse, so a form that `problems` finds none in does not throw.
  func fieldChanges() throws -> FieldChanges {
    var current: [FieldKey: FieldValue] = [:]
    var exposure: Exposure?
    switch kind {
    case .newItem:
      exposure = exposureIsDefault ? nil : self.exposure
    case .newValue, .moveItem, .moveFolder:
      break
    case .edit(_, let document):
      current = document.fields
      exposure = self.exposure == document.exposure ? nil : self.exposure
    }
    var changes: [(key: FieldKey, change: FieldChanges.Change)] = []
    for entry in fieldEntries where entry.isActive {
      let key = try FieldKey(entry.key)
      let value = try entry.value()
      guard value != current[key] else { continue }
      changes.append((key: key, change: value.map { .set($0) } ?? .remove))
    }
    return try FieldChanges(changes: changes, exposure: exposure)
  }
}
