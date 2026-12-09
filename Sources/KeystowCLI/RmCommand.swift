import ArgumentParser
import KeystowCore

/// `keystow rm NAME...`, a write command: removes items (decision 0003).
struct RmCommand: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "rm",
    abstract: "Remove items.")

  @Argument(help: "The names of the items to remove; a folder is not taken.")
  var names: [String]

  func run() throws {
    let context = Context.running
    var names: [ItemName] = []
    for raw in self.names {
      let name = try ItemName(raw)
      if !names.contains(name) { names.append(name) }
    }
    let store = try context.makeStore()
    // Every name is checked first, so a missing one removes nothing.
    let existing = Set(try store.items().map(\.name))
    if let missing = names.first(where: { !existing.contains($0) }) { throw KeystowError.notFound(missing) }
    var removed: [ItemName] = []
    do {
      for name in names {
        try store.remove(name)
        removed.append(name)
      }
    } catch {
      // Once something is removed, the code of the cause would mislead: exit code 4 says that nothing was.
      guard !removed.isEmpty else { throw error }
      reportPartialFailure(error, changes: removed.map { "\($0) was removed" }, to: context.streams)
      throw ExitCode(1)
    }
    let gone = Set(removed)
    for item in try store.items() {
      for (field, target) in item.document?.references ?? [] where gone.contains(target) {
        context.streams.error("keystow: warning: \(item.name): field \(field) refers to \(target), which was removed\n")
      }
    }
  }
}

/// Reports a failure that stopped a command part way: its cause, then each change made before it. The command then
/// exits with 1, as decision 0003 gives a failure after a partial change.
func reportPartialFailure(_ error: any Error, changes: [String], to streams: any Streams) {
  let cause = (error as? KeystowError)?.message ?? "an unexpected error"
  streams.error("keystow: \(cause)\n")
  for change in changes { streams.error("keystow: before the failure, \(change)\n") }
}
