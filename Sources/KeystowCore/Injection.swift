/// What the declarations in play come to, for one launch or one `export` (decision 0004).
public struct Injection: Equatable, Sendable {
  /// A variable to set in the environment. Its value never shows itself when printed, dumped or reflected.
  public struct Variable: Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable
  {
    private static let hiddenValue = "<value>"

    /// The variable's name.
    public let name: String
    /// The value's bytes: a setting's text, or an item's value.
    public let value: [UInt8]

    public init(name: String, value: [UInt8]) {
      self.name = name
      self.value = value
    }

    public var description: String { "\(name)=\(Self.hiddenValue)" }
    public var debugDescription: String { description }
    public var customMirror: Mirror { Mirror(self, children: [:]) }
  }

  /// The variables to set, sorted by name. One that gives way stands in place of the entry the environment holds.
  public var variables: [Variable]
  /// The variables that could not be supplied, sorted by name.
  public var unsupplied: [String]
  /// The folders that could not be listed, in the order first met, each once.
  public var unlistedFolders: [Folder]
  /// The items of folders that were left out because the last part of their name cannot be a variable, sorted.
  public var unusableItems: [ItemName]
  /// The `required` variables that are neither supplied nor set already, sorted by name. A set variable that gives way
  /// is missing when the repository's declaration cannot supply it.
  public var missingRequired: [String]
}

/// What ``Injection/resolve(_:)`` works from.
public struct InjectionRequest {
  /// The declarations in play, each laid over those before it.
  public var declarations: [Declaration]
  /// The repository's declaration, laid over `declarations`; nil when none is in play. Where it maps a variable, a
  /// set variable may give way to it.
  public var repository: Declaration?
  /// The variant to lay over each declaration that has it.
  public var variant: String?
  /// Whether a variable is set already. Such a variable is never read, and counts as supplied, unless it gives way.
  public var isSet: (String) -> Bool
  /// Whether a variable that is set was passed by a command outside repositories, so that the repository's
  /// declaration may replace it. It is asked only of a variable that is set and that the repository's declaration
  /// maps.
  public var givesWay: (String) -> Bool
  /// Whether to read no secret, as under `KEYSTOW_NO_REVEAL`: settings alone are passed.
  public var withholdsSecrets: Bool
  /// Opens the store. It is called at most once, and only when a secret or a folder needs it.
  public var openStore: () throws -> Store

  public init(
    declarations: [Declaration], repository: Declaration? = nil, variant: String? = nil,
    isSet: @escaping (String) -> Bool, givesWay: @escaping (String) -> Bool = { _ in false },
    withholdsSecrets: Bool = false, openStore: @escaping () throws -> Store
  ) {
    self.declarations = declarations
    self.repository = repository
    self.variant = variant
    self.isSet = isSet
    self.givesWay = givesWay
    self.withholdsSecrets = withholdsSecrets
    self.openStore = openStore
  }
}

extension Injection {
  private static let listSeparator = ", "

  /// What to say of what could not be passed, each a phrase to follow `keystow: `: the items left out for their names,
  /// the folders not listed and the variables not supplied, in that order and each only when there is something to
  /// say. `withheld` words the last two for secrets kept back under `KEYSTOW_NO_REVEAL`. No phrase holds a value.
  public func notices(withheld: Bool) -> [String] {
    var notices: [String] = []
    if !unusableItems.isEmpty {
      let list = unusableItems.map { DisplayText.escaped($0.rawValue) }.joined(separator: Self.listSeparator)
      notices.append("left out, since the last part of each name cannot be a variable: \(list)")
    }
    if !unlistedFolders.isEmpty {
      let list = unlistedFolders.map { DisplayText.escaped($0.description) }.joined(separator: Self.listSeparator)
      notices.append(
        withheld
          ? "folders not listed while \(KeystowVariable.noReveal) is set: \(list)"
          : "folders that could not be listed: \(list)")
    }
    if !unsupplied.isEmpty {
      let list = unsupplied.map(DisplayText.escaped).joined(separator: Self.listSeparator)
      notices.append(
        withheld
          ? "withheld while \(KeystowVariable.noReveal) is set: \(list)" : "not supplied: \(list)")
    }
    return notices
  }

  /// Works out what `request`'s declarations come to. It never throws: what cannot be read is reported as not
  /// supplied.
  public static func resolve(_ request: InjectionRequest) -> Injection {
    var resolver = Resolver(request)
    return resolver.resolve()
  }
}

/// One resolution: the sources of the variables, and the store as far as it could be read.
private struct Resolver {
  /// Where a variable's value comes from.
  enum Source {
    case setting(String)
    case item(ItemName)
  }

  let request: InjectionRequest
  var sources: [String: Source] = [:]
  /// The variables whose source the repository's declaration gave, which a variable that gives way does not hold off.
  var repositorySourced: Set<String> = []
  /// Whether the declaration being laid is the repository's.
  var isLayingRepository = false
  var required: Set<String> = []
  var unlistedFolders: [Folder] = []
  var unusableItems: Set<ItemName> = []
  /// What each folder listed, so that a folder named twice is listed once.
  var listings: [Folder: [StoredItem]] = [:]
  var store: Store?
  /// Set when the store could not be opened or said it is unavailable; nothing is asked of it after that.
  var storeIsUnreadable = false

  init(_ request: InjectionRequest) {
    self.request = request
  }

  mutating func resolve() -> Injection {
    for declaration in request.declarations { lay(declaration) }
    if let repository = request.repository {
      isLayingRepository = true
      lay(repository)
    }
    var variables: [Injection.Variable] = []
    var unsupplied: [String] = []
    for name in sources.keys.sorted() where !isHeld(name) {
      if let value = value(of: sources[name]!) {
        variables.append(Injection.Variable(name: name, value: value))
      } else {
        unsupplied.append(name)
      }
    }
    let supplied = Set(variables.map(\.name))
    return Injection(
      variables: variables, unsupplied: unsupplied, unlistedFolders: unlistedFolders,
      unusableItems: unusableItems.sorted(),
      missingRequired: required.filter { !supplied.contains($0) && !isHeld($0) }.sorted())
  }

  /// Whether the environment holds `name`, so that it is neither read nor passed: it is set, unless the repository's
  /// declaration maps it and what holds it was passed by a command outside repositories, which gives way.
  private func isHeld(_ name: String) -> Bool {
    request.isSet(name) && !(repositorySourced.contains(name) && request.givesWay(name))
  }

  /// Lays `declaration`'s base over the sources, then its variant where it has the one that is asked for.
  private mutating func lay(_ declaration: Declaration) {
    lay(declaration.base)
    if let variant = request.variant, let mappings = declaration.variants[variant] { lay(mappings) }
  }

  /// Lays `mappings` over the sources: its folders in order, then its secrets, then its settings.
  private mutating func lay(_ mappings: Mappings) {
    for folder in mappings.folders { lay(folder) }
    for (name, item) in mappings.secrets { set(name, .item(item)) }
    for (name, text) in mappings.settings { set(name, .setting(text)) }
    required.formUnion(mappings.required)
  }

  /// Makes `source` the source of the variable `name`, and notes whether the repository's declaration gave it.
  private mutating func set(_ name: String, _ source: Source) {
    sources[name] = source
    if isLayingRepository { repositorySourced.insert(name) }
  }

  /// Maps the variable of each item that lies directly in `folder` and that a launch may receive.
  private mutating func lay(_ folder: Folder) {
    guard let items = listing(of: folder) else { return }
    for item in items {
      if let document = item.document, document.exposure != .inject { continue }
      let name = item.name.rawValue.split(separator: "/").last.map(String.init) ?? ""
      if VariableName.mayBeDeclared(name) {
        set(name, .item(item.name))
      } else {
        unusableItems.insert(item.name)
      }
    }
  }

  /// The items of `folder`, or `nil` after noting it as not listed.
  private mutating func listing(of folder: Folder) -> [StoredItem]? {
    if let listed = listings[folder] { return listed }
    if !unlistedFolders.contains(folder) {
      if !request.withholdsSecrets, let listed = attempt({ try $0.items(directlyIn: folder) }) {
        listings[folder] = listed
        return listed
      }
      unlistedFolders.append(folder)
    }
    return nil
  }

  /// The bytes of the variable's value, or `nil` when it cannot be supplied.
  private mutating func value(of source: Source) -> [UInt8]? {
    switch source {
    case .setting(let text):
      return Array(text.utf8)
    case .item(let name):
      guard !request.withholdsSecrets, let revealed = attempt({ try $0.reveal(name) }),
        revealed.document.exposure == .inject
      else { return nil }
      return revealed.value.data
    }
  }

  /// What `call` gives for the store, or `nil` when the store cannot be opened or the call throws. The store is
  /// opened on the first call and not again; once it proves unreadable nothing more is asked of it.
  private mutating func attempt<Result>(_ call: (Store) throws -> Result) -> Result? {
    guard let store = openedStore() else { return nil }
    do {
      return try call(store)
    } catch KeystowError.storeUnavailable {
      storeIsUnreadable = true
      return nil
    } catch {
      return nil
    }
  }

  private mutating func openedStore() -> Store? {
    if storeIsUnreadable { return nil }
    if let store { return store }
    do {
      let opened = try request.openStore()
      store = opened
      return opened
    } catch {
      storeIsUnreadable = true
      return nil
    }
  }
}
