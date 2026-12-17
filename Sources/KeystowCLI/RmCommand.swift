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
    let names = try self.names.map { try ItemName($0) }
    do {
      report(try remove(names, in: context), to: context.streams)
    } catch let failure as PartialFailure {
      reportPartialFailure(failure, to: context.streams)
      throw ExitCode(1)
    }
  }
}
