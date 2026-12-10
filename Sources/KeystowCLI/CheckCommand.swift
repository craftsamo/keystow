import ArgumentParser
import Foundation
import KeystowCore

/// `keystow check`, a read command: reports the store's path and state, and every problem it finds (decision 0003).
struct CheckCommand: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "check",
    abstract: "Report references to missing items, expired items, and items this version cannot read.")

  /// The exit code when `check` finds a problem.
  static let problemsExitCode: Int32 = 9

  @Flag(help: "Print a JSON document.")
  var json = false

  /// What `check` reports.
  enum Problem {
    case storeUnavailable(reason: String)
    case missingReference(item: ItemName, field: FieldKey, target: ItemName)
    case expired(item: ItemName, expires: String)
    case unreadable(item: ItemName)

    var object: [String: Any] {
      switch self {
      case .storeUnavailable: ["kind": "store-unavailable"]
      case .missingReference(let item, let field, let target):
        ["kind": "missing-reference", "item": item.rawValue, "field": field.rawValue, "target": target.rawValue]
      case .expired(let item, let expires): ["kind": "expired", "item": item.rawValue, "expires": expires]
      case .unreadable(let item): ["kind": "unreadable", "item": item.rawValue]
      }
    }

    var line: String {
      switch self {
      case .storeUnavailable(let reason): "problem: \(reason)"
      case .missingReference(let item, let field, let target):
        "problem: \(item): field \(field) refers to \(target), which does not exist"
      case .expired(let item, let expires): "problem: \(item): expired on \(expires)"
      case .unreadable(let item): "problem: \(item): this version of keystow cannot read it"
      }
    }
  }

  func run() throws {
    let context = Context.running
    let storePath = try context.storePath()
    var state = "absent"
    var problems: [Problem] = []
    do {
      let store = try context.makeStore()
      if store.exists {
        let items = try store.items()
        state = "unlocked"
        problems = Self.problems(in: items, today: Self.today())
      } else {
        try store.checkItsFileIsNotLost()
      }
    } catch let error as KeystowError {
      // A store that cannot be opened is the problem check reports, not a failure of check.
      guard case .storeUnavailable = error else { throw error }
      state = "unavailable"
      problems = [.storeUnavailable(reason: error.message)]
    }
    if json {
      context.streams.output(
        JSONOutput.encode([
          "format": JSONOutput.format, "store": ["path": storePath, "state": state],
          "problems": problems.map(\.object),
        ]))
    } else {
      var lines = ["store: \(storePath) (\(state))"] + problems.map(\.line)
      if problems.isEmpty { lines.append("no problems found") }
      context.streams.output(lines.joined(separator: "\n") + "\n")
    }
    if !problems.isEmpty { throw ExitCode(Self.problemsExitCode) }
  }

  /// The problems of `items`, in the order of their names: an item this version cannot read, a reference to a
  /// missing item, and an item whose `expires` date is before `today`.
  static func problems(in items: [StoredItem], today: String) -> [Problem] {
    let names = Set(items.map(\.name))
    return items.flatMap { item -> [Problem] in
      guard let document = item.document else { return [.unreadable(item: item.name)] }
      var found: [Problem] = document.references.filter { !names.contains($0.target) }.map {
        .missingReference(item: item.name, field: $0.field, target: $0.target)
      }
      if case .text(let expires)? = document.fields[FieldKey(.expires)], expires < today {
        found.append(.expired(item: item.name, expires: expires))
      }
      return found
    }
  }

  /// Today's date where the user is, written `YYYY-MM-DD` as an `expires` date is. Its year is the Gregorian one
  /// whatever calendar the Mac is set to, such as the Japanese or the Buddhist one: only the time zone is taken from
  /// `calendar`.
  static func today(_ now: Date = Date(), calendar: Calendar = .current) -> String {
    var gregorian = Calendar(identifier: .gregorian)
    gregorian.timeZone = calendar.timeZone
    let parts = gregorian.dateComponents([.year, .month, .day], from: now)
    return String(format: "%04ld-%02ld-%02ld", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
  }
}
