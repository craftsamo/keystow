import KeystowCore

/// A row of the tree (decision 0008: "What it shows"). `depth` is 0 for the top level.
enum TreeRow: Equatable, Sendable {
  case folder(Folder, depth: Int, isOpen: Bool)
  /// An item, with the `type` it shows and whether `check` finds a problem with it. `type` is `nil` for an item with no known type, and for one that is not readable.
  case item(ItemName, depth: Int, type: ItemType?, isReadable: Bool, hasProblem: Bool)

  /// What the row stands for.
  var identity: RowIdentity {
    switch self {
    case .folder(let folder, _, _): .folder(folder)
    case .item(let name, _, _, _, _): .item(name)
    }
  }

  /// How many folders lie above the row.
  var depth: Int {
    switch self {
    case .folder(_, let depth, _), .item(_, let depth, _, _, _): depth
    }
  }
}

/// What a row stands for, which a row keeps when the rows around it change.
enum RowIdentity: Hashable, Sendable {
  case folder(Folder)
  case item(ItemName)

  /// The folders above the row, the outermost first: `acme/web/TOKEN` lies in `acme/` and `acme/web/`.
  var enclosingFolders: [Folder] {
    let path =
      switch self {
      case .folder(let folder): folder.path
      case .item(let name): name.rawValue
      }
    let parts = path.split(separator: "/")
    return parts.indices.dropLast().map { last in
      // Each part of a valid path is valid.
      try! Folder(parts[...last].joined(separator: "/") + "/")
    }
  }
}

extension ItemName {
  /// Whether the name holds `filter`, whatever the case of ASCII letters. An empty filter is held by every name.
  func holds(_ filter: String) -> Bool {
    filter.isEmpty || Self.lowercased(rawValue).contains(Self.lowercased(filter))
  }

  /// What an ASCII capital letter has to add to become its small letter.
  private static let asciiCaseOffset: UInt8 = 0x20

  /// `text` with the ASCII capital letters made small, and every other byte as it is.
  private static func lowercased(_ text: String) -> String {
    String(
      decoding: text.utf8.map {
        (UInt8(ascii: "A")...UInt8(ascii: "Z")).contains($0) ? $0 + asciiCaseOffset : $0
      },
      as: UTF8.self)
  }
}

/// The rows for `items` (in the order of `ls`): each folder where its first item falls, so that `aws/prod` and the
/// folder `aws/prod/` both show; the items and folders inside a folder only when it is in `open`. With a non-empty
/// `filter`, only the items whose full name holds it (ASCII case ignored), with every folder above them shown open
/// whatever `open` says. `problems` names the items that check finds a problem with.
func treeRows(_ items: [StoredItem], open: Set<Folder>, filter: String, problems: Set<ItemName>) -> [TreeRow] {
  var rows: [TreeRow] = []
  var shown: Set<Folder> = []
  for item in items where item.name.holds(filter) {
    var isHidden = false
    for (depth, folder) in RowIdentity.item(item.name).enclosingFolders.enumerated() {
      let isOpen = !filter.isEmpty || open.contains(folder)
      if shown.insert(folder).inserted { rows.append(.folder(folder, depth: depth, isOpen: isOpen)) }
      if !isOpen {
        isHidden = true
        break
      }
    }
    if isHidden { continue }
    let depth = item.name.rawValue.split(separator: "/").count - 1
    rows.append(
      .item(
        item.name, depth: depth, type: item.document?.type, isReadable: item.document != nil,
        hasProblem: problems.contains(item.name)))
  }
  return rows
}
