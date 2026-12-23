import ArgumentParser
import KeystowCore

/// `keystow show NAME`, a read command: shows one item's fields, references and dates, never its value
/// (decision 0003).
struct ShowCommand: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "show",
    abstract: "Show an item's exposure, fields, references and dates, never its value.")

  @Argument(help: "The item's name.")
  var name: String

  @Flag(help: "Print a JSON document.")
  var json = false

  func run() throws {
    let context = Context.running
    let name = try ItemName(self.name)
    let details = try ItemDetails.of(name, among: try context.makeStore().items())
    if json {
      var object = JSONOutput.item(details.item)
      object["referred_by"] = details.referredBy.map(\.rawValue)
      try context.streams.output(JSONOutput.encode(["format": JSONOutput.format, "item": object]))
    } else {
      try context.streams.output(
        Self.describe(details.item, referredBy: details.referredBy, existing: details.existing))
    }
  }

  /// The human form, which may change between versions: one `key: value` line each, the well-known fields first. A
  /// reference is marked before the colon, as `key (ref):` or `key (ref, missing):`, where no field's text can reach.
  static func describe(_ item: StoredItem, referredBy: [ItemName], existing: Set<ItemName>) -> String {
    var lines = ["name: \(item.name)"]
    if let document = item.document {
      lines.append("exposure: \(document.exposure.rawValue)")
      let wellKnown = WellKnownField.allCases.map(FieldKey.init)
      let freeForm = document.fields.keys.filter { $0.wellKnown == nil }.sorted()
      for key in wellKnown + freeForm {
        switch document.fields[key] {
        case .text(let text)?:
          lines.append("\(key): \(text)")
        case .reference(let target)?:
          lines.append("\(key) (ref\(existing.contains(target) ? "" : ", missing")): \(target)")
        case nil:
          break
        }
      }
      if let created = item.created { lines.append("created: \(JSONOutput.timestamp(created))") }
      if let modified = item.modified { lines.append("modified: \(JSONOutput.timestamp(modified))") }
    } else {
      lines.append("unreadable: this version of keystow cannot read this item")
    }
    if !referredBy.isEmpty { lines.append("referred by: " + referredBy.map(\.rawValue).joined(separator: ", ")) }
    return lines.joined(separator: "\n") + "\n"
  }
}

/// `keystow open NAME`, a read command: opens the page in an item's `url` field in the default browser
/// (decision 0003).
struct OpenCommand: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "open",
    abstract: "Open the page in an item's url field in the default browser.")

  @Argument(help: "The item's name.")
  var name: String

  func run() throws {
    let context = Context.running
    let name = try ItemName(self.name)
    try context.openURL(try urlToOpen(name, in: try context.makeStore()))
  }
}
