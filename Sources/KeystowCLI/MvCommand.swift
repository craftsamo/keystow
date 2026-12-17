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

  func run() throws {
    let context = Context.running
    // The command line is checked before the store opens, so a usage error is one whatever the store's state.
    let target = try MoveTarget.parse(old: old, new: new)
    do {
      report(try move(target, in: context), to: context.streams)
    } catch let failure as PartialFailure {
      reportPartialFailure(failure, to: context.streams)
      throw ExitCode(1)
    }
  }
}
