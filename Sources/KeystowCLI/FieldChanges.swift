import KeystowCore

/// The changes a command line asks for: fields set or removed, and an exposure (decision 0003).
///
/// A field is set with `KEY=TEXT`, split at the first `=`, removed with `KEY=`, and set to a reference with
/// `--ref KEY=NAME`. A field given twice is refused, and so is text that starts with `=`: a base64 value passed by
/// mistake, such as `dGVzdA==`, would otherwise become a field that listings show.
struct FieldChanges {
  /// What happens to one field.
  enum Change: Equatable {
    case set(FieldValue)
    case remove
  }

  private(set) var fields: [FieldKey: Change] = [:]
  private(set) var exposure: Exposure?

  /// Whether the command line asks for no change at all.
  var isEmpty: Bool { fields.isEmpty && exposure == nil }

  init(assignments: [String], references: [String], exposure: String?) throws {
    for assignment in assignments {
      // An argument with no '=', or with text that starts with '=', may be a value written where an assignment
      // belongs, so it is not repeated.
      guard let (key, text) = Self.split(assignment), !text.hasPrefix("=") else {
        throw KeystowError.invalidAssignment
      }
      try add(try FieldKey(key), text.isEmpty ? .remove : .set(.text(text)))
    }
    for reference in references {
      guard let (key, target) = Self.split(reference) else {
        throw KeystowError.invalidUsage(reason: "a reference is written --ref KEY=NAME")
      }
      try add(try FieldKey(key), .set(.reference(try ItemName(target))))
    }
    if let exposure {
      guard let parsed = Exposure(rawValue: exposure) else {
        throw KeystowError.invalidUsage(reason: "the exposure is inject, explicit or protected")
      }
      guard parsed != .protected else {
        throw KeystowError.invalidUsage(
          reason: "protected needs Touch ID, which this version of keystow does not support yet")
      }
      self.exposure = parsed
    }
  }

  /// The references these changes write, each with its field, sorted by field.
  var writtenReferences: [(field: FieldKey, target: ItemName)] {
    fields.compactMap { key, change in
      guard case .set(.reference(let target)) = change else { return nil }
      return (field: key, target: target)
    }.sorted { $0.field < $1.field }
  }

  /// The type these changes set, if they set one.
  var type: ItemType? {
    guard case .set(.text(let text))? = fields[FieldKey(.type)] else { return nil }
    return ItemType(rawValue: text)
  }

  /// `document` with these changes made.
  func applied(to document: ItemDocument) -> ItemDocument {
    var changed = document
    for (key, change) in fields {
      switch change {
      case .set(let value): changed.fields[key] = value
      case .remove: changed.fields[key] = nil
      }
    }
    if let exposure { changed.exposure = exposure }
    return changed
  }

  private mutating func add(_ key: FieldKey, _ change: Change) throws {
    guard fields[key] == nil else {
      throw KeystowError.invalidField(key: key.rawValue, reason: "is given more than once")
    }
    if case .set(let value) = change { try validateField(key, value) }
    fields[key] = change
  }

  /// `argument` split at its first `=`, or `nil` when it has none.
  private static func split(_ argument: String) -> (String, String)? {
    guard let equals = argument.firstIndex(of: "=") else { return nil }
    return (String(argument[..<equals]), String(argument[argument.index(after: equals)...]))
  }
}

extension Store {
  /// Warns about each of `references`, written to `name`, that names an item that does not exist, without stopping
  /// the command.
  func warnAboutMissingReferences(
    _ references: [(field: FieldKey, target: ItemName)], of name: ItemName, to streams: any Streams
  ) throws {
    guard !references.isEmpty else { return }
    KeystowCLI.warnAboutMissingReferences(references, of: name, among: Set(try items().map(\.name)), to: streams)
  }
}

/// Warns about each of `references`, written to `name`, that names an item that is not among `names`, without
/// stopping the command. For a caller that knows the names that exist, so that the store is not listed again.
func warnAboutMissingReferences(
  _ references: [(field: FieldKey, target: ItemName)], of name: ItemName, among names: Set<ItemName>,
  to streams: any Streams
) {
  for (field, target) in references where !names.contains(target) {
    streams.error("keystow: warning: \(name): field \(field) refers to \(target), which does not exist\n")
  }
}
