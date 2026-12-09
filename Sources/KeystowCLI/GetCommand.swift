import ArgumentParser
import KeystowCore

/// `keystow get NAME`, the one reveal command: writes an item's value to standard output (decision 0003).
struct GetCommand: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "get",
    abstract: "Write an item's value to standard output.")

  /// The variable that turns the reveal commands off.
  static let noRevealVariable = "KEYSTOW_NO_REVEAL"

  @Argument(help: "The item's name.")
  var name: String

  func run() throws {
    let context = Context.running
    // The command line is read first, so a usage error and --help behave the same under the variable.
    let name = try ItemName(self.name)
    if let flag = context.environment[Self.noRevealVariable], !flag.isEmpty {
      throw KeystowError.refused(reason: "values are not revealed while \(Self.noRevealVariable) is set")
    }
    let store = try context.makeStore()
    // The exposure is checked on the same read that returns the value.
    let (document, value) = try store.reveal(name)
    guard document.exposure != .protected else { throw KeystowError.protected(name) }
    var bytes = value.data
    if context.outputIsTerminal, bytes.last != UInt8(ascii: "\n") { bytes.append(UInt8(ascii: "\n")) }
    context.streams.output(String(decoding: bytes, as: UTF8.self))
  }
}
