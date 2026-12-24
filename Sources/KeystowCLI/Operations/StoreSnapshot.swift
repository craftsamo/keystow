import KeystowCore

/// What `check` reports: one problem of the store, or of one item in it (decision 0003).
enum StoreProblem {
  case storeUnavailable(reason: String)
  case passwordLost(path: String)
  case rekeyUnfinished
  case missingReference(item: ItemName, field: FieldKey, target: ItemName)
  case expired(item: ItemName, expires: String)
  case unreadable(item: ItemName)
  case unopenable(item: ItemName, why: Protection.Unopenable)

  var object: [String: Any] {
    switch self {
    case .storeUnavailable: ["kind": "store-unavailable"]
    case .passwordLost: ["kind": "password-lost"]
    case .rekeyUnfinished: ["kind": "rekey-unfinished"]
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
    case .passwordLost(let path): "problem: \(KeystowError.passwordLost(path: path).message)"
    case .rekeyUnfinished: "problem: \(Self.cutShort)"
    case .missingReference(let item, let field, let target):
      "problem: \(item): field \(field) refers to \(target), which does not exist"
    case .expired(let item, let expires): "problem: \(item): expired on \(expires)"
    case .unreadable(let item): "problem: \(item): this version of keystow cannot read it"
    case .unopenable(let item, let why): "problem: \(item): this Mac's keys do not open it: \(Self.describe(why))"
    }
  }

  /// What the line says of a replacement of the recovery key that was cut short.
  private static let cutShort =
    "a replacement of the recovery key was cut short, so some protected items may need the new key and others the one "
    + "before: keystow rekey --existing finishes it with the new key, or keystow recover with both; keep both until then"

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

  /// The problems of `items`, in the order of their names: an item this version cannot read, a reference to a
  /// missing item, an item whose `expires` date is before `today`, and a protected item among `unopenable`, which
  /// this Mac's keys do not open. The problems of the store itself are not among them.
  static func found(
    in items: [StoredItem], unopenable: [ItemName: Protection.Unopenable] = [:], today: String
  ) -> [StoreProblem] {
    let names = Set(items.map(\.name))
    return items.flatMap { item -> [StoreProblem] in
      guard let document = item.document else { return [.unreadable(item: item.name)] }
      var found: [StoreProblem] = document.references.filter { !names.contains($0.target) }.map {
        .missingReference(item: item.name, field: $0.field, target: $0.target)
      }
      if case .text(let expires)? = document.fields[FieldKey(.expires)], expires < today {
        found.append(.expired(item: item.name, expires: expires))
      }
      if let why = unopenable[item.name] { found.append(.unopenable(item: item.name, why: why)) }
      return found
    }
  }
}

/// The store as `check` finds it: its path, whether it opened, every item in it, and every problem, first that an open
/// store has lost its password, then that a replacement of its recovery key was cut short. It writes to no stream and
/// asks for no Touch ID (decision 0003).
struct StoreSnapshot {
  /// Whether the store is there, and whether it opened.
  enum State: String {
    case absent, unlocked, unavailable
  }

  let path: String
  let state: State
  /// Every item, in the order the store gives them; none where the store is absent or unavailable.
  let items: [StoredItem]
  let problems: [StoreProblem]

  /// Reads the store of `context`, and finds its problems as of `today`, written `YYYY-MM-DD`, which is asked for once
  /// the items are listed and their protection is checked, and not at all for a store that is absent or cannot be
  /// opened. A store that cannot be opened is a state, not an error; any other failure, and a store path that cannot
  /// be found, is thrown.
  static func read(in context: Context, today: () -> String) throws -> StoreSnapshot {
    let path = try context.storePath()
    do {
      let store = try context.makeStore()
      guard store.exists else {
        try store.checkItsFileIsNotLost()
        return StoreSnapshot(path: path, state: .absent, items: [], problems: [])
      }
      let items = try store.items()
      let unopenable = try context.protection(of: store).unopenable(among: items)
      var ofTheStore: [StoreProblem] = try store.hasLostItsPassword() ? [.passwordLost(path: path)] : []
      if try hasUnfinishedReplacement(store) { ofTheStore.append(.rekeyUnfinished) }
      return StoreSnapshot(
        path: path, state: .unlocked, items: items,
        problems: ofTheStore + StoreProblem.found(in: items, unopenable: unopenable, today: today()))
    } catch let error as KeystowError {
      // A store that cannot be opened is the problem check reports, not a failure of check.
      guard case .storeUnavailable = error else { throw error }
      return StoreSnapshot(
        path: path, state: .unavailable, items: [], problems: [.storeUnavailable(reason: error.message)])
    }
  }

  /// Whether a replacement of the store's recovery key was cut short. A note or a record that this version cannot read
  /// beside a note leaves it unknown that the replacement was done, so it counts as cut short.
  private static func hasUnfinishedReplacement(_ store: Store) throws -> Bool {
    do {
      return try store.unfinishedReplacement() != nil
    } catch KeystowError.keysRecordUnreadable {
      return true
    }
  }
}
