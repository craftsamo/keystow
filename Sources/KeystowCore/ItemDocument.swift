import Foundation

/// What keystow keeps in an item's generic attribute (decision 0002): the format version, the exposure and the
/// fields, as a JSON document such as `{"exposure":"inject","fields":{"type":"token"},"v":1}`.
public struct ItemDocument: Equatable, Sendable {
  /// The format this version writes, and the only one it reads.
  public static let format = 1

  /// Who may reach the item's value.
  public var exposure: Exposure

  /// The item's fields, which never hold a secret.
  public var fields: [FieldKey: FieldValue]

  public init(exposure: Exposure, fields: [FieldKey: FieldValue] = [:]) {
    self.exposure = exposure
    self.fields = fields
  }

  /// The item's type, when its `type` field names one.
  public var type: ItemType? {
    guard case .text(let text)? = fields[FieldKey(.type)] else { return nil }
    return ItemType(rawValue: text)
  }

  /// The document's references: each field that holds one, with the name it holds, sorted by field.
  public var references: [(field: FieldKey, target: ItemName)] {
    fields.compactMap { key, value in
      guard case .reference(let target) = value else { return nil }
      return (field: key, target: target)
    }.sorted { $0.field < $1.field }
  }

  /// The document with each reference that `newName(for:)` gives a new name for pointing at that name, or `nil` when
  /// no reference changes.
  public func renamingReferences(_ newName: (ItemName) -> ItemName?) -> ItemDocument? {
    var changed = self
    for (field, target) in references {
      if let renamed = newName(target) { changed.fields[field] = .reference(renamed) }
    }
    return changed == self ? nil : changed
  }

  /// The document as the store writes it: JSON with sorted keys, so the same document is always the same bytes.
  public func encoded() -> [UInt8] {
    var fieldsObject: [String: Any] = [:]
    for (key, value) in fields {
      switch value {
      case .text(let text): fieldsObject[key.rawValue] = text
      case .reference(let name): fieldsObject[key.rawValue] = ["ref": name.rawValue]
      }
    }
    let object: [String: Any] = ["v": Self.format, "exposure": exposure.rawValue, "fields": fieldsObject]
    // A dictionary of strings and numbers always serializes.
    let data = try! JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
    return Array(data)
  }

  /// Reads a document the store holds. It is `nil` when this version cannot read it: a later format, or a document
  /// that breaks the rules of decision 0002, such as one with a key this format does not have.
  public init?(decoding bytes: [UInt8]) {
    guard let object = try? JSONSerialization.jsonObject(with: Data(bytes)) as? [String: Any],
      Set(object.keys) == ["v", "exposure", "fields"],
      let version = object["v"] as? NSNumber, CFGetTypeID(version) == CFNumberGetTypeID(),
      !CFNumberIsFloatType(version as CFNumber), version.intValue == Self.format,
      let exposureName = object["exposure"] as? String, let exposure = Exposure(rawValue: exposureName),
      let fieldsObject = object["fields"] as? [String: Any]
    else { return nil }
    var fields: [FieldKey: FieldValue] = [:]
    for (name, raw) in fieldsObject {
      guard let key = try? FieldKey(name), let value = Self.fieldValue(raw),
        (try? validateField(key, value)) != nil
      else { return nil }
      fields[key] = value
    }
    self.init(exposure: exposure, fields: fields)
  }

  private static func fieldValue(_ raw: Any) -> FieldValue? {
    if let text = raw as? String { return .text(text) }
    guard let reference = raw as? [String: Any], reference.count == 1, let target = reference["ref"] as? String,
      let name = try? ItemName(target)
    else { return nil }
    return .reference(name)
  }
}

/// An item as the store lists it: its name, its document and its dates, never its value.
public struct StoredItem: Sendable {
  public let name: ItemName

  /// The item's document; `nil` when this version cannot read it.
  public let document: ItemDocument?

  /// When the item was created, as the keychain records it.
  public let created: Date?

  /// When the item last changed, as the keychain records it.
  public let modified: Date?

  public init(name: ItemName, document: ItemDocument?, created: Date?, modified: Date?) {
    self.name = name
    self.document = document
    self.created = created
    self.modified = modified
  }
}
