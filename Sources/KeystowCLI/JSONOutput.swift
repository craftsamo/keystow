import Foundation
import KeystowCore

/// The JSON documents of decision 0003, format 1. Format 1 only gains keys; none is removed, renamed or changed.
enum JSONOutput {
  /// The format every document names in its `format` key.
  static let format = 1

  /// One item as format 1 shows it: its name, exposure, fields and dates, or only its name and `"readable": false`
  /// when this version cannot read its document. Never its value.
  static func item(_ item: StoredItem) -> [String: Any] {
    guard let document = item.document else { return ["name": item.name.rawValue, "readable": false] }
    var fields: [String: Any] = [:]
    for (key, value) in document.fields {
      switch value {
      case .text(let text): fields[key.rawValue] = text
      case .reference(let target): fields[key.rawValue] = ["ref": target.rawValue]
      }
    }
    var object: [String: Any] = [
      "name": item.name.rawValue, "exposure": document.exposure.rawValue, "fields": fields,
    ]
    if let created = item.created { object["created"] = timestamp(created) }
    if let modified = item.modified { object["modified"] = timestamp(modified) }
    return object
  }

  /// `object` as one line of JSON with sorted keys, ended by a newline.
  static func encode(_ object: [String: Any]) -> String {
    // A dictionary of strings, numbers, booleans, arrays and dictionaries always serializes.
    let data = try! JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
    return String(decoding: data, as: UTF8.self) + "\n"
  }

  /// A date in UTC, as RFC 3339 writes it: `2026-12-09T06:38:10Z`.
  static func timestamp(_ date: Date) -> String {
    ISO8601DateFormatter().string(from: date)
  }
}
