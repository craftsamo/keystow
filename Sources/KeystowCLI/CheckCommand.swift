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

  func run() throws {
    let context = Context.running
    let snapshot = try StoreSnapshot.read(in: context, today: { Self.today() })
    let storePath = snapshot.path
    let state = snapshot.state.rawValue
    let problems = snapshot.problems
    if json {
      try context.streams.output(
        JSONOutput.encode([
          "format": JSONOutput.format, "store": ["path": storePath, "state": state],
          "problems": problems.map(\.object),
        ]))
    } else {
      var lines = ["store: \(storePath) (\(state))"] + problems.map(\.line)
      if problems.isEmpty { lines.append("no problems found") }
      try context.streams.output(lines.joined(separator: "\n") + "\n")
    }
    if !problems.isEmpty { throw ExitCode(Self.problemsExitCode) }
  }

  /// The problems of `items`, in the order of their names: an item this version cannot read, a reference to a
  /// missing item, an item whose `expires` date is before `today`, and a protected item among `unopenable`, which
  /// this Mac's keys do not open.
  static func problems(
    in items: [StoredItem], unopenable: [ItemName: Protection.Unopenable] = [:], today: String
  ) -> [StoreProblem] {
    StoreProblem.found(in: items, unopenable: unopenable, today: today)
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
