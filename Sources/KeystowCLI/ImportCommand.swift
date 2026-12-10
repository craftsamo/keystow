import ArgumentParser
import KeystowCore

/// `keystow import FILE FOLDER`, a write command: stores the variables of a dotenv file as the items of a folder,
/// naming every line it leaves out (decision 0005).
struct ImportCommand: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "import",
    abstract: "Store the variables of a dotenv file as the items of a folder.")

  private static let nothingToImport = "no variable to import"

  @Argument(help: "The dotenv file to read.")
  var file: String

  @Argument(help: "The folder that takes the items; each is named FOLDER/NAME.")
  var folder: String

  @Flag(help: "Replace the values of the items that exist already.")
  var replace = false

  func run() throws {
    let context = Context.running
    // The folder is checked before the file is read, so a usage error is one whatever the file holds.
    let folder = try Folder(self.folder, requiresFinalSlash: false)
    let path = context.absolutePath(file)
    guard let dotenv = try DotenvFile.read(path) else { throw KeystowError.noFile(path: path) }
    for leftOut in dotenv.leftOut { context.streams.error("keystow: \(leftOut.message(file: path))\n") }
    let refusals = dotenv.leftOut.filter(\.isRefusal).count
    // No document: a new item gets the default one, and an existing item keeps its own.
    let entries = try dotenv.variables.map {
      ItemsToWrite.Entry(
        name: try ItemName(folder.path + "/" + $0.name), value: try SecretValue($0.value), document: nil)
    }
    guard !entries.isEmpty else {
      guard refusals == 0 else { throw KeystowError.linesLeftOut(path: path, count: refusals) }
      context.streams.error("keystow: \(DisplayText.escaped(path)): \(Self.nothingToImport)\n")
      return
    }

    let store = try context.makeStore()
    try ItemsToWrite(entries: entries).write(to: store, replacing: replace, context)
    let count = entries.count
    context.streams.error("keystow: stored \(count) \(count == 1 ? "item" : "items") in \(folder)\n")
    if refusals > 0 { throw KeystowError.linesLeftOut(path: path, count: refusals) }
  }
}
