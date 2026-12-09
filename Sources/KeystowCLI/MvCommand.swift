import ArgumentParser
import KeystowCore

/// `keystow mv OLD NEW`, a write command: renames an item, or every item in a folder, and rewrites the references
/// that name them (decision 0003).
struct MvCommand: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "mv",
    abstract: "Rename an item, or every item in a folder, and the references to them.")

  @Argument(help: "The item or folder to rename; a folder ends in /.")
  var old: String

  @Argument(help: "Its new name; a folder ends in /.")
  var new: String

  /// What the command line names: two items, or two folders.
  private enum Target {
    case item(from: ItemName, to: ItemName)
    case folder(from: Folder, to: Folder)
  }

  func run() throws {
    let context = Context.running
    // The command line is checked before the store opens, so a usage error is one whatever the store's state.
    let target = try parsedTarget()
    let store = try context.makeStore()
    let items = try store.items()
    let moves = try plannedMoves(target, items)
    try check(moves, against: items)

    var renamed: [String] = []
    var rewritten: [String] = []
    do {
      for move in moves {
        try store.rename(move.from, to: move.to)
        renamed.append("\(move.from) was renamed to \(move.to)")
      }
      let newNames = Dictionary(uniqueKeysWithValues: moves.map { ($0.from, $0.to) })
      var unreadable = 0
      for item in try store.items() {
        guard let document = item.document else {
          unreadable += 1
          continue
        }
        if let changed = document.renamingReferences({ newNames[$0] }) {
          try store.update(item.name, document: changed)
          rewritten.append("the references in \(item.name) were rewritten")
        }
      }
      if unreadable > 0 {
        context.streams.error(
          "keystow: warning: \(unreadable) item(s) this version cannot read may still refer to the old names\n")
      }
    } catch {
      guard !renamed.isEmpty else { throw error }
      reportPartialFailure(error, changes: renamed + rewritten, to: context.streams)
      throw ExitCode(1)
    }
  }

  private func parsedTarget() throws -> Target {
    switch (old.hasSuffix("/"), new.hasSuffix("/")) {
    case (false, false):
      return .item(from: try ItemName(old), to: try ItemName(new))
    case (true, true):
      let from = try Folder(old)
      let to = try Folder(new)
      guard !from.contains(to) else {
        throw KeystowError.invalidUsage(reason: "a folder cannot move into itself or a folder inside it")
      }
      return .folder(from: from, to: to)
    default:
      throw KeystowError.invalidUsage(reason: "mv renames an item to an item, or a folder to a folder ending in /")
    }
  }

  /// The renames to make, shortest old name first. When a folder moves up, an item's new name can be the old name of
  /// another item in it, whose old name is shorter, so that one has to move first.
  private func plannedMoves(_ target: Target, _ items: [StoredItem]) throws -> [(from: ItemName, to: ItemName)] {
    switch target {
    case .item(let from, let to):
      return [(from, to)]
    case .folder(let from, let to):
      let moves = try items.filter { from.contains($0.name) }.map { ($0.name, try from.rename($0.name, to: to)) }
      guard !moves.isEmpty else { throw KeystowError.emptyFolder(from) }
      return moves.sorted { ($0.0.rawValue.utf8.count, $0.0) < ($1.0.rawValue.utf8.count, $1.0) }
    }
  }

  /// Refuses the renames before anything changes: a missing or unreadable item, or a new name that is taken.
  private func check(_ moves: [(from: ItemName, to: ItemName)], against items: [StoredItem]) throws {
    let documents = Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.document) })
    let moving = Set(moves.map(\.from))
    for move in moves {
      guard let document = documents[move.from] else { throw KeystowError.notFound(move.from) }
      guard document != nil else { throw KeystowError.unreadable(move.from) }
      if documents[move.to] != nil, !moving.contains(move.to) { throw KeystowError.alreadyExists(move.to) }
    }
  }
}
