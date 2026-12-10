import KeystowCore

/// A backup's document (decision 0005): the document of `ls --json`, with each item's value added.
enum BackupDocument {
  /// The largest file that `restore` reads, and so the largest that `backup` writes, in bytes.
  static let maximumFileSize = 64 << 20

  /// The document for `items`, in the order given: one line of JSON, ended by a newline.
  static func encode(_ items: [(item: StoredItem, value: SecretValue)]) -> [UInt8] {
    let entries = items.map { entry in
      var object = JSONOutput.item(entry.item)
      object["value"] = String(decoding: entry.value.data, as: UTF8.self)
      return object
    }
    return Array(JSONOutput.encode(["format": JSONOutput.format, "items": entries]).utf8)
  }
}
