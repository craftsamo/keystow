import Foundation
import KeystowCore

/// A backup's document (decision 0005): the document of `ls --json`, with each item's value added, or for a protected
/// item its sealed value, and with the store's record of its keys (decision 0006).
enum BackupDocument {
  /// The largest file that `restore` reads, and so the largest that `backup` writes, in bytes.
  static let maximumFileSize = 64 << 20

  /// An item of a backup, checked against the rules of decisions 0002 and 0003.
  struct Item: Equatable {
    let name: ItemName
    /// What the store keeps as the item's data: its value, or for a protected item its sealed value.
    let value: SecretValue
    let document: ItemDocument
  }

  /// What a backup's document holds.
  struct Contents: Equatable {
    /// The items, in the document's order.
    let items: [Item]
    /// The record of its keys that the store had when the backup was made, or `nil` when it had none.
    let protection: ProtectionRecord?
  }

  /// Why a document is not one that this version restores: a fixed phrase, with an item's name where it has one that
  /// an item may have, and never with a value.
  struct Refusal: Error, Equatable {
    let reason: String
  }

  // The keys of the document, which `JSONOutput` and `encode` write.
  private static let formatKey = "format"
  private static let itemsKey = "items"
  private static let nameKey = "name"
  private static let valueKey = "value"
  private static let sealedKey = "sealed"
  private static let exposureKey = "exposure"
  private static let fieldsKey = "fields"
  private static let referenceKey = "ref"
  private static let protectionKey = "protection"

  // The reasons a document is refused. Each is a fixed phrase: none holds a value, and a name is only one that
  // `ItemName` took.
  private static let notABackup = "it is no backup of keystow's"
  private static let otherFormat = "it is a backup in a format that this version cannot read"
  private static let badProtection = "its record of a store's keys is not one that this version can read"
  private static let noProtection = "it holds protected items, and no record of the keys that they are sealed to"

  private static func noName(item number: Int) -> String { "item \(number) has no name that an item may have" }
  private static func twice(_ name: ItemName) -> String { "\(name) is in it twice" }
  private static func badValue(_ name: ItemName) -> String { "the value of \(name) is not one that an item may hold" }
  private static func badSealed(_ name: ItemName) -> String {
    "\(name) is protected, and what it holds is not a sealed value as this version writes one"
  }
  private static func notSealed(_ name: ItemName) -> String {
    "\(name) is protected, and has a value that is not sealed"
  }
  private static func sealedInTheOpen(_ name: ItemName) -> String { "\(name) has a sealed value, and is not protected" }
  private static func badExposure(_ name: ItemName) -> String {
    "the exposure of \(name) is not one that this version knows"
  }
  private static func badField(_ name: ItemName) -> String { "a field of \(name) is not one that an item may have" }

  /// The document for `items`, in the order given, and for `protection`, the store's record of its keys, when it has
  /// one: one line of JSON, ended by a newline. A protected item's data goes under `sealed`, as the store keeps it,
  /// and any other item's under `value`.
  static func encode(_ items: [(item: StoredItem, value: SecretValue)], protection: ProtectionRecord? = nil) -> [UInt8]
  {
    let entries = items.map { entry in
      var object = JSONOutput.item(entry.item)
      let isProtected = entry.item.document?.exposure == .protected
      object[isProtected ? sealedKey : valueKey] = String(decoding: entry.value.data, as: UTF8.self)
      return object
    }
    var document: [String: Any] = [formatKey: JSONOutput.format, itemsKey: entries]
    if let protection, let record = try? JSONSerialization.jsonObject(with: Data(protection.encoded())) {
      document[protectionKey] = record
    }
    return Array(JSONOutput.encode(document).utf8)
  }

  /// What `bytes`, a backup's document, holds. Throws a ``Refusal`` for anything this version cannot restore as it
  /// stands. Every other key of the document or of an item is passed over, the dates among them.
  static func decode(_ bytes: [UInt8]) throws -> Contents {
    guard let document = (try? JSONSerialization.jsonObject(with: Data(bytes))) as? [String: Any],
      let format = integer(document[formatKey])
    else { throw Refusal(reason: notABackup) }
    guard format == JSONOutput.format else { throw Refusal(reason: otherFormat) }
    guard let entries = document[itemsKey] as? [[String: Any]] else { throw Refusal(reason: notABackup) }

    var items: [Item] = []
    var names = Set<ItemName>()
    for (offset, entry) in entries.enumerated() {
      let item = try decodeItem(entry, number: offset + 1, earlier: names)
      names.insert(item.name)
      items.append(item)
    }
    let protection = try decodeProtection(document[protectionKey])
    // A sealed value opens with the keys that the record names, or with its recovery key, so neither goes alone.
    guard protection != nil || !items.contains(where: { $0.document.exposure == .protected }) else {
      throw Refusal(reason: noProtection)
    }
    return Contents(items: items, protection: protection)
  }

  /// The record of a store's keys that `raw` holds, as the store writes one, or `nil` when the document has none.
  private static func decodeProtection(_ raw: Any?) throws -> ProtectionRecord? {
    guard let raw else { return nil }
    guard let object = raw as? [String: Any], let data = try? JSONSerialization.data(withJSONObject: object),
      let record = ProtectionRecord(decoding: Array(data))
    else { throw Refusal(reason: badProtection) }
    return record
  }

  /// The item that `entry`, the `number`th of the document (from 1), holds, whose name is not one of `earlier`.
  private static func decodeItem(_ entry: [String: Any], number: Int, earlier: Set<ItemName>) throws -> Item {
    guard let text = entry[nameKey] as? String, let name = try? ItemName(text) else {
      throw Refusal(reason: noName(item: number))
    }
    guard !earlier.contains(name) else { throw Refusal(reason: twice(name)) }
    guard let text = entry[exposureKey] as? String, let exposure = Exposure(rawValue: text) else {
      throw Refusal(reason: badExposure(name))
    }
    return Item(
      name: name, value: try data(of: name, exposure: exposure, in: entry),
      document: ItemDocument(exposure: exposure, fields: try fields(entry[fieldsKey], of: name)))
  }

  /// What the store is to keep as the data of the item named `name`: for a protected item its sealed value, which
  /// `entry` has under `sealed`, and for any other its value, under `value`. An entry has the one and not the other.
  private static func data(of name: ItemName, exposure: Exposure, in entry: [String: Any]) throws -> SecretValue {
    if exposure == .protected {
      guard entry[valueKey] == nil else { throw Refusal(reason: notSealed(name)) }
      guard let text = entry[sealedKey] as? String, let sealed = try? SealedValue(text: text) else {
        throw Refusal(reason: badSealed(name))
      }
      return sealed.itemData
    }
    guard entry[sealedKey] == nil else { throw Refusal(reason: sealedInTheOpen(name)) }
    guard let text = entry[valueKey] as? String, let value = try? SecretValue(Array(text.utf8)) else {
      throw Refusal(reason: badValue(name))
    }
    return value
  }

  /// The fields that `raw` holds, none when it is absent. Each key is a field name, and each value is a text or a
  /// reference that passes the rules of decision 0003.
  private static func fields(_ raw: Any?, of name: ItemName) throws -> [FieldKey: FieldValue] {
    guard let raw else { return [:] }
    guard let object = raw as? [String: Any] else { throw Refusal(reason: badField(name)) }
    var fields: [FieldKey: FieldValue] = [:]
    for (text, raw) in object {
      guard let key = try? FieldKey(text), let value = fieldValue(raw), (try? validateField(key, value)) != nil else {
        throw Refusal(reason: badField(name))
      }
      fields[key] = value
    }
    return fields
  }

  /// A field's value: a string is a text, and an object with the one key `ref` and a name is a reference.
  private static func fieldValue(_ raw: Any) -> FieldValue? {
    if let text = raw as? String { return .text(text) }
    guard let reference = raw as? [String: Any], reference.count == 1, let target = reference[referenceKey] as? String,
      let name = try? ItemName(target)
    else { return nil }
    return .reference(name)
  }

  /// `raw` when it is a JSON integer: not a Boolean and not a fraction.
  private static func integer(_ raw: Any?) -> Int? {
    guard let number = raw as? NSNumber, CFGetTypeID(number) == CFNumberGetTypeID(),
      !CFNumberIsFloatType(number as CFNumber)
    else { return nil }
    return number.intValue
  }
}
