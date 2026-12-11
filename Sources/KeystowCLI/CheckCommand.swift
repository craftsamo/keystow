import ArgumentParser
import Foundation
import KeystowCore

/// `keystow check`, a read command: reports the store's path and state, and every problem it finds (decision 0003).
/// It opens no protected value, and asks for no Touch ID.
struct CheckCommand: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "check",
    abstract: "Report references to missing items, expired items, and items that cannot be read or opened.")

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
    case unopenable(item: ItemName, why: Protection.Unopenable)

    var object: [String: Any] {
      switch self {
      case .storeUnavailable: ["kind": "store-unavailable"]
      case .missingReference(let item, let field, let target):
        ["kind": "missing-reference", "item": item.rawValue, "field": field.rawValue, "target": target.rawValue]
      case .expired(let item, let expires): ["kind": "expired", "item": item.rawValue, "expires": expires]
      case .unreadable(let item): ["kind": "unreadable", "item": item.rawValue]
      case .unopenable(let item, _): ["kind": "unopenable", "item": item.rawValue]
      }
    }

    var line: String {
      switch self {
      case .storeUnavailable(let reason): "problem: \(reason)"
      case .missingReference(let item, let field, let target):
        "problem: \(item): field \(field) refers to \(target), which does not exist"
      case .expired(let item, let expires): "problem: \(item): expired on \(expires)"
      case .unreadable(let item): "problem: \(item): this version of keystow cannot read it"
      case .unopenable(let item, let why): "problem: \(item): this Mac's keys do not open it: \(Self.describe(why))"
      }
    }

    /// Why this Mac's keys do not open a protected item, in words.
    private static func describe(_ why: Protection.Unopenable) -> String {
      switch why {
      case .noRecord: "the store has no record of keys"
      case .recordUnreadable: "the store's record of its keys is in a format this version of keystow cannot read"
      case .keysNotThisMacs: "the store's keys are another Mac's, or were changed"
      case .sealedToOtherKeys: "it is sealed to other keys than the store's"
      case .notSealed: "what it holds is no sealed value"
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
        let unopenable = try context.protection(of: store).unopenable(among: items)
        problems = Self.problems(in: items, unopenable: unopenable, today: Self.today())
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
  /// missing item, an item whose `expires` date is before `today`, and a protected item among `unopenable`, which
  /// this Mac's keys do not open.
  static func problems(
    in items: [StoredItem], unopenable: [ItemName: Protection.Unopenable] = [:], today: String
  ) -> [Problem] {
    let names = Set(items.map(\.name))
    return items.flatMap { item -> [Problem] in
      guard let document = item.document else { return [.unreadable(item: item.name)] }
      var found: [Problem] = document.references.filter { !names.contains($0.target) }.map {
        .missingReference(item: item.name, field: $0.field, target: $0.target)
      }
      if case .text(let expires)? = document.fields[FieldKey(.expires)], expires < today {
        found.append(.expired(item: item.name, expires: expires))
      }
      if let why = unopenable[item.name] { found.append(.unopenable(item: item.name, why: why)) }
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
