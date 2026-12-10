import Foundation
import KeystowCore

/// A backup's document (decision 0005): the document of `ls --json`, with each item's value added.
enum BackupDocument {
  /// The largest file that `restore` reads, and so the largest that `backup` writes, in bytes.
  static let maximumFileSize = 64 << 20

  /// An item of a backup, checked against the rules of decisions 0002 and 0003.
  struct Item: Equatable {
    let name: ItemName
    let value: SecretValue
    let document: ItemDocument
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
  private static let exposureKey = "exposure"
  private static let fieldsKey = "fields"
  private static let referenceKey = "ref"

  // The reasons a document is refused. Each is a fixed phrase: none holds a value, and a name is only one that
  // `ItemName` took.
  private static let notABackup = "it is no backup of keystow's"
  private static let otherFormat = "it is a backup in a format that this version cannot read"

  private static func noName(item number: Int) -> String { "item \(number) has no name that an item may have" }
  private static func twice(_ name: ItemName) -> String { "\(name) is in it twice" }
  private static func badValue(_ name: ItemName) -> String { "the value of \(name) is not one that an item may hold" }
  private static func protectedItem(_ name: ItemName) -> String {
    "\(name) is protected, and this version restores no protected item"
  }
  private static func badExposure(_ name: ItemName) -> String {
    "the exposure of \(name) is not one that this version knows"
  }
  private static func badField(_ name: ItemName) -> String { "a field of \(name) is not one that an item may have" }

  /// The document for `items`, in the order given: one line of JSON, ended by a newline.
  static func encode(_ items: [(item: StoredItem, value: SecretValue)]) -> [UInt8] {
    let entries = items.map { entry in
      var object = JSONOutput.item(entry.item)
      object[valueKey] = String(decoding: entry.value.data, as: UTF8.self)
      return object
    }
    return Array(JSONOutput.encode([formatKey: JSONOutput.format, itemsKey: entries]).utf8)
  }

  /// The items of `bytes`, a backup's document, in its order. Throws a ``Refusal`` for anything this version cannot
  /// restore as it stands. Every other key of the document or of an item is passed over, the dates among them.
  static func decode(_ bytes: [UInt8]) throws -> [Item] {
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
    return items
  }

  /// The item that `entry`, the `number`th of the document (from 1), holds, whose name is not one of `earlier`.
  private static func decodeItem(_ entry: [String: Any], number: Int, earlier: Set<ItemName>) throws -> Item {
    guard let text = entry[nameKey] as? String, let name = try? ItemName(text) else {
      throw Refusal(reason: noName(item: number))
    }
    guard !earlier.contains(name) else { throw Refusal(reason: twice(name)) }
    guard let text = entry[valueKey] as? String, let value = try? SecretValue(Array(text.utf8)) else {
      throw Refusal(reason: badValue(name))
    }
    guard let text = entry[exposureKey] as? String, let exposure = Exposure(rawValue: text) else {
      throw Refusal(reason: badExposure(name))
    }
    guard exposure != .protected else { throw Refusal(reason: protectedItem(name)) }
    return Item(
      name: name, value: value,
      document: ItemDocument(exposure: exposure, fields: try fields(entry[fieldsKey], of: name)))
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
