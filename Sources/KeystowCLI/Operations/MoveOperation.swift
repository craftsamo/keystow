import KeystowCore

/// What `mv` renames: an item to an item, or a folder to a folder (decision 0003).
struct MoveTarget: Equatable {
  private enum Kind: Equatable {
    case item(from: ItemName, to: ItemName)
    case folder(from: Folder, to: Folder)
  }

  private let kind: Kind

  /// The two items, when the target renames an item.
  var item: (from: ItemName, to: ItemName)? {
    guard case .item(let from, let to) = kind else { return nil }
    return (from, to)
  }

  /// The two folders, when the target renames a folder.
  var folder: (from: Folder, to: Folder)? {
    guard case .folder(let from, let to) = kind else { return nil }
    return (from, to)
  }

  /// The target that `old` and `new` name, checked as `mv` checks its command line: both are items, or both are
  /// folders, which end in `/`, and a folder is never moved into itself. It is the only way to make one. Nothing of
  /// the store is read.
  static func parse(old: String, new: String) throws -> MoveTarget {
    switch (old.hasSuffix("/"), new.hasSuffix("/")) {
    case (false, false):
      return MoveTarget(kind: .item(from: try ItemName(old), to: try ItemName(new)))
    case (true, true):
      let from = try Folder(old)
      let to = try Folder(new)
      guard !from.contains(to) else {
        throw KeystowError.invalidUsage(reason: "a folder cannot move into itself or a folder inside it")
      }
      return MoveTarget(kind: .folder(from: from, to: to))
    default:
      throw KeystowError.invalidUsage(reason: "mv renames an item to an item, or a folder to a folder ending in /")
    }
  }

  /// The renames to make, shortest old name first. When a folder moves up, an item's new name can be the old name of
  /// another item in it, whose old name is shorter, so that one has to move first.
  fileprivate func plannedMoves(_ items: [StoredItem]) throws -> [(from: ItemName, to: ItemName)] {
    switch kind {
    case .item(let from, let to):
      return [(from, to)]
    case .folder(let from, let to):
      let moves = try items.filter { from.contains($0.name) }.map { ($0.name, try from.rename($0.name, to: to)) }
      guard !moves.isEmpty else { throw KeystowError.emptyFolder(from) }
      return moves.sorted { ($0.0.rawValue.utf8.count, $0.0) < ($1.0.rawValue.utf8.count, $1.0) }
    }
  }
}

/// Renames what `target` names in the store of `context`, and rewrites every reference to a moved item (decision
/// 0003). It writes to no stream. Every name is checked before anything changes, and a reference is rewritten only
/// while its item has the document that it was read with. It returns the notice about items that this version cannot
/// read, when there is one. A failure after a rename throws `PartialFailure`; a failure before any rename throws its
/// own error.
func move(_ target: MoveTarget, in context: Context) throws -> [Notice] {
  let store = try context.makeStore()
  let items = try store.items()
  let moves = try target.plannedMoves(items)
  try refuseUnsafeRenames(moves, against: items)

  var renamed: [CompletedChange] = []
  var rewritten: [CompletedChange] = []
  do {
    for rename in moves {
      try store.rename(rename.from, to: rename.to)
      renamed.append(.renamed(from: rename.from, to: rename.to))
    }
    let newNames = Dictionary(uniqueKeysWithValues: moves.map { ($0.from, $0.to) })
    var unreadable = 0
    for item in try store.items() {
      guard let document = item.document else {
        unreadable += 1
        continue
      }
      if let changed = document.renamingReferences({ newNames[$0] }) {
        try store.update(item.name, document: changed, expecting: document)
        rewritten.append(.referencesRewritten(in: item.name))
      }
    }
    return unreadable > 0 ? [.unreadableItemsMayReferToOldNames(count: unreadable)] : []
  } catch {
    guard !renamed.isEmpty else { throw error }
    throw PartialFailure(cause: error, changes: renamed + rewritten)
  }
}

/// Refuses the renames before anything changes: a missing or unreadable item, or a new name that is taken.
private func refuseUnsafeRenames(_ moves: [(from: ItemName, to: ItemName)], against items: [StoredItem]) throws {
  let documents = Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.document) })
  let moving = Set(moves.map(\.from))
  for rename in moves {
    guard let document = documents[rename.from] else { throw KeystowError.notFound(rename.from) }
    guard document != nil else { throw KeystowError.unreadable(rename.from) }
    if documents[rename.to] != nil, !moving.contains(rename.to) { throw KeystowError.alreadyExists(rename.to) }
  }
}
