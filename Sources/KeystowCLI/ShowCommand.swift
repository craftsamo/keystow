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
    let items = try context.makeStore().items()
    guard let item = items.first(where: { $0.name == name }) else { throw KeystowError.notFound(name) }
    let referredBy = items.filter { other in
      other.document?.references.contains { $0.target == name } ?? false
    }.map(\.name)
    if json {
      var object = JSONOutput.item(item)
      object["referred_by"] = referredBy.map(\.rawValue)
      context.streams.output(JSONOutput.encode(["format": JSONOutput.format, "item": object]))
    } else {
      context.streams.output(Self.describe(item, referredBy: referredBy, existing: Set(items.map(\.name))))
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
    guard let document = try context.makeStore().item(name).document else { throw KeystowError.unreadable(name) }
    // The url field holds only an https: or http: URL, so only the browser starts.
    guard case .text(let url)? = document.fields[FieldKey(.url)] else { throw KeystowError.noURL(name) }
    try context.openURL(url)
  }
}
