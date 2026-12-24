import KeystowCore

/// What a change that the interface made comes to, which the thread that made it hands to the loop (decision 0008:
/// "After a change"). It never holds a value.
struct ChangeOutcome: Sendable {
  /// The row to select once the store is read again, or `nil` to leave the selection to the rows that are left.
  let select: RowIdentity?
  /// The warnings that the command would write.
  let notices: [Notice]
  /// What the bottom line says when there is no warning.
  let done: String

  /// An item that was stored, or that was given a new value when `replace` is true.
  static func stored(_ name: ItemName, replace: Bool, notices: [Notice]) -> ChangeOutcome {
    ChangeOutcome(
      select: .item(name), notices: notices, done: replace ? "gave \(name) a new value" : "stored \(name)")
  }

  /// What `target` moved: the selection follows the item or the folder to its new name.
  static func moved(_ target: MoveTarget, notices: [Notice]) -> ChangeOutcome {
    if let item = target.item {
      return ChangeOutcome(select: .item(item.to), notices: notices, done: "moved \(item.from) to \(item.to)")
    }
    guard let folder = target.folder else { return ChangeOutcome(select: nil, notices: notices, done: "moved") }
    return ChangeOutcome(select: .folder(folder.to), notices: notices, done: "moved \(folder.from) to \(folder.to)")
  }

  /// An item that was removed. The selection goes to the nearest row, and the warnings are about the references that
  /// it left pointing at nothing.
  static func removed(_ name: ItemName, notices: [Notice]) -> ChangeOutcome {
    ChangeOutcome(select: nil, notices: notices, done: "removed \(name)")
  }

  /// An item whose fields or exposure were changed.
  static func edited(_ name: ItemName, notices: [Notice]) -> ChangeOutcome {
    ChangeOutcome(select: .item(name), notices: notices, done: "edited \(name)")
  }
}

/// The work of a change, which the loop runs on a thread of its own, with the context that it runs in.
typealias ChangeWork = @Sendable (Context) throws -> ChangeOutcome

extension InterfaceEffect {
  /// The change that the effect asks for: its work, and the buffer of the value that the work takes, if it takes one,
  /// which whoever runs the work wipes. `nil` for an effect that is no change. The work calls the code of the command,
  /// so that its checks, its order and its warnings are the command's (decision 0008: "Why each change is the
  /// command's").
  var change: (work: ChangeWork, secret: SecretBytes?)? {
    switch self {
    case .store(let name, let changes, let replace, let value):
      return (
        { context in
          let prepared = try PreparedSet.prepare(
            name, changes: changes, for: replace ? .existing : .new, in: context)
          return .stored(name, replace: replace, notices: try prepared.write(try value.secretValue()))
        }, value
      )
    case .edit(let name, let changes):
      return ({ .edited(name, notices: try KeystowCLI.edit(name, changes: changes, in: $0)) }, nil)
    case .move(let target):
      return ({ .moved(target, notices: try KeystowCLI.move(target, in: $0)) }, nil)
    case .remove(let name):
      return ({ .removed(name, notices: try KeystowCLI.remove([name], in: $0)) }, nil)
    case .quit, .suspend, .reload, .openURL, .copy:
      return nil
    }
  }
}
