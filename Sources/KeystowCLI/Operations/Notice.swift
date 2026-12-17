import KeystowCore

/// A warning that a command writes on standard error and that the interface shows; it never holds a value.
enum Notice: Equatable {
  /// A field written to `item` refers to `target`, which does not exist.
  case missingReference(item: ItemName, field: FieldKey, target: ItemName)

  /// A field of `item` refers to `target`, which was removed.
  case removedReference(item: ItemName, field: FieldKey, target: ItemName)
  /// `count` items that this version cannot read may still refer to names that were renamed.
  case unreadableItemsMayReferToOldNames(count: Int)

  /// The text of the warning, after `keystow: ` and before the newline.
  var message: String {
    switch self {
    case .missingReference(let item, let field, let target):
      "warning: \(item): field \(field) refers to \(target), which does not exist"
    case .removedReference(let item, let field, let target):
      "warning: \(item): field \(field) refers to \(target), which was removed"
    case .unreadableItemsMayReferToOldNames(let count):
      "warning: \(count) item(s) this version cannot read may still refer to the old names"
    }
  }
}

/// Writes each of `notices` to `streams` as the commands always did: `keystow: ` and the message, on standard error.
func report(_ notices: [Notice], to streams: any Streams) {
  for notice in notices {
    streams.error("keystow: \(notice.message)\n")
  }
}
