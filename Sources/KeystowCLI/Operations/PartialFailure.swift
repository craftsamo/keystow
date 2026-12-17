import KeystowCore

/// A change that a command made before a failure stopped it part way (decision 0003).
enum CompletedChange: Equatable, Sendable {
  /// The item `from` was renamed to `to`.
  case renamed(from: ItemName, to: ItemName)
  /// The references in the item were rewritten to the new names.
  case referencesRewritten(in: ItemName)
  /// The item was removed.
  case removed(ItemName)

  /// The change in words, as a failure reports it after `before the failure, `.
  var description: String {
    switch self {
    case .renamed(let from, let to): "\(from) was renamed to \(to)"
    case .referencesRewritten(let item): "the references in \(item) were rewritten"
    case .removed(let name): "\(name) was removed"
    }
  }
}

/// A failure that stopped a write after it had changed something: its cause, and each change before it, in order.
struct PartialFailure: Error {
  let cause: any Error
  let changes: [CompletedChange]
}

/// The lines that report a failure that stopped a command part way, as the command writes them after `keystow: `: its
/// cause, then each change made before it.
func partialFailureLines(_ error: any Error, changes: [String]) -> [String] {
  let cause = (error as? KeystowError)?.message ?? "an unexpected error"
  return [cause] + changes.map { "before the failure, \($0)" }
}

/// Reports a failure that stopped a command part way: its cause, then each change made before it. The command then
/// exits with 1, as decision 0003 gives a failure after a partial change.
func reportPartialFailure(_ error: any Error, changes: [String], to streams: any Streams) {
  for line in partialFailureLines(error, changes: changes) { streams.error("keystow: \(line)\n") }
}

/// Reports `failure` as the string form does: its cause, then each change made before it.
func reportPartialFailure(_ failure: PartialFailure, to streams: any Streams) {
  reportPartialFailure(failure.cause, changes: failure.changes.map(\.description), to: streams)
}
