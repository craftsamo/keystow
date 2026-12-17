import KeystowCore

/// Whether a field row holds text or a reference to another item, as the commands take `KEY=TEXT` and `--ref KEY=NAME`.
enum FieldKind: Equatable, Sendable {
  case text, reference

  /// The other kind.
  mutating func toggle() {
    self = self == .text ? .reference : .text
  }
}

/// What a field row holds: the text typed, read as a text or as the name of the item that it refers to.
struct FormField: Equatable, Sendable {
  var input: TextInput
  var kind: FieldKind

  init(input: TextInput = TextInput(), kind: FieldKind = .text) {
    self.input = input
    self.kind = kind
  }

  /// The field as an item holds it.
  init(_ value: FieldValue) {
    switch value {
    case .text(let text): self.init(input: TextInput(text), kind: .text)
    case .reference(let target): self.init(input: TextInput(target.rawValue), kind: .reference)
    }
  }
}

/// A field with a name of the person's choosing: a row for its name, which stands still on a field that the item has
/// already, and a row for what it holds.
struct FreeField: Equatable, Sendable {
  /// What names its rows. It stays the same as other rows come and go.
  let id: Int
  var key: TextInput
  var field: FormField
  /// Whether the item has the field already, so that its name is not the person's to change.
  let isExisting: Bool
}

/// A row of a form, as it is named to ask a form about it.
enum RowID: Hashable, Sendable {
  case name, type, exposure
  /// A well-known field other than `type`, which has its own row.
  case field(WellKnownField)
  case freeKey(Int)
  case freeText(Int)
  case addField
  case value
}

/// What a form asks of whoever holds it.
enum FormOutcome: Equatable, Sendable {
  /// Save, if the form's checks allow it.
  case save
  case cancel
}
