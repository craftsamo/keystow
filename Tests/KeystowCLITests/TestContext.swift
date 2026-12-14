import KeystowCLI
import KeystowCore
import KeystowTestSupport
import Synchronization

/// Input that a test supplies: standard input's bytes, or what a prompt answers when standard input is a terminal.
final class FakeInput: InputSource {
  /// What a prompt on the terminal of a test is answered with.
  enum Answer: Sendable {
    /// An answer as it is.
    case answer(PromptAnswer)
    /// The recovery key on the screen that was shown last, as someone types it back who kept it.
    case keyShown
    /// That key with one character wrong.
    case keyShownMistyped
  }

  /// What a test gave, and what the command did with it.
  private struct State {
    var standardInput: [UInt8] = []
    var answers: [Answer] = []
    var prompts = 0
    var reads = 0
    var shown: [String] = []
    var messages: [String] = []
  }

  let isTerminal: Bool
  private let state: Mutex<State>

  /// What a recovery key's private half begins with, by which a screen's key is found.
  private static let keyPrefix = "AGE-SECRET-KEY-PQ-1"

  /// Input from a pipe or a file.
  init(standardInput: [UInt8] = []) {
    isTerminal = false
    state = Mutex(State(standardInput: standardInput))
  }

  /// Input from a terminal, whose prompts answer in turn.
  init(prompts answers: [PromptAnswer]) {
    isTerminal = true
    state = Mutex(State(answers: answers.map(Answer.answer)))
  }

  /// Input from a terminal, whose prompts and screens answer in turn, with what a screen showed where an answer asks
  /// for it.
  init(terminal answers: [Answer]) {
    isTerminal = true
    state = Mutex(State(answers: answers))
  }

  /// How many times standard input was read, and how many prompts were shown, the screens among them.
  var reads: Int { state.withLock { $0.reads } }
  var prompts: Int { state.withLock { $0.prompts } }
  /// The text of each screen that was shown and taken away, in order.
  var shown: [String] { state.withLock { $0.shown } }
  /// The message of each prompt, in order, the ones under a screen among them.
  var messages: [String] { state.withLock { $0.messages } }

  /// The recovery key on the screen that was shown last, or `nil` when no screen held one.
  var keyShown: String? {
    guard let text = shown.last, let start = text.range(of: Self.keyPrefix) else { return nil }
    return String(text[start.lowerBound...].prefix { !$0.isWhitespace })
  }

  func readAll() throws -> [UInt8] {
    state.withLock { state in
      state.reads += 1
      return state.standardInput
    }
  }

  func prompt(_ message: String) throws -> PromptAnswer {
    let answer: Answer? = state.withLock { state in
      state.prompts += 1
      state.messages.append(message)
      return state.answers.isEmpty ? nil : state.answers.removeFirst()
    }
    switch answer {
    case nil: return .cancelled
    case .answer(let answer)?: return answer
    case .keyShown?: return .line(Array((keyShown ?? "").utf8))
    case .keyShownMistyped?:
      // Q and P are both of the key's alphabet, so the text is still written as a key is.
      var key = Array(keyShown ?? "")
      if key.count > 30 { key[30] = key[30] == "Q" ? "P" : "Q" }
      return .line(Array(String(key).utf8))
    }
  }

  func show(_ text: String, prompt message: String) throws -> PromptAnswer {
    state.withLock { $0.shown.append(text) }
    return try prompt(message)
  }
}

/// Counts how many times a command opened the store.
final class StoreOpenings: Sendable {
  private let count = Mutex(0)
  var value: Int { count.withLock { $0 } }
  func record() { count.withLock { $0 += 1 } }
}

/// Records the URLs a command asked to open, in place of the browser.
final class OpenedURLs: Sendable {
  private let urls = Mutex<[String]>([])
  var value: [String] { urls.withLock { $0 } }
  func record(_ url: String) { urls.withLock { $0.append(url) } }
}

/// Records the programs that a command would have replaced the process with, in place of starting one.
final class Replacements: Sendable {
  /// One program that was to be started.
  struct Replacement: Equatable {
    let command: String
    let arguments: [String]
    let variables: [Injection.Variable]
  }

  private let made = Mutex<[Replacement]>([])
  private let fails = Mutex(false)

  /// The programs that were to be started, in order.
  var value: [Replacement] { made.withLock { $0 } }

  /// Whether the next program cannot be run, as a file that is no program cannot.
  var cannotRun: Bool {
    get { fails.withLock { $0 } }
    set { fails.withLock { $0 = newValue } }
  }

  /// Takes the place of the program: records it, or throws when it cannot be run.
  func replace(_ command: String, _ arguments: [String], _ variables: [Injection.Variable]) throws {
    guard !cannotRun else { throw ProcessNotReplaced() }
    made.withLock { $0.append(Replacement(command: command, arguments: arguments, variables: variables)) }
  }
}

/// The result of running a command line: its exit code and what it wrote.
struct Run {
  let code: Int32
  let output: String
  let error: String
}

/// Runs `arguments` with `testStore` as the store, and the input, environment and terminal a test gives. A `keeper`
/// given in place of the store's own stands for a login keychain that no longer keeps the store's password. `keys`
/// stand for the Mac's Secure Enclave and Touch ID: keys of software, and an approval that the test gives or
/// withholds. No program is started: `replacements` records the one that would have been.
func run(
  _ arguments: [String], store testStore: TestStore? = nil, keeper otherKeeper: SecurityToolPasswordKeeper? = nil,
  input: any InputSource = FakeInput(), environment: [String: String] = [:], outputIsTerminal: Bool = false,
  openings: StoreOpenings = StoreOpenings(), opened: OpenedURLs = OpenedURLs(),
  workingDirectory: String = "/nonexistent", keys: SoftwareMacKeys = SoftwareMacKeys(),
  replacements: Replacements = Replacements()
) -> Run {
  let streams = CapturedStreams()
  let context = testContext(
    streams: streams, store: testStore, keeper: otherKeeper, input: input, environment: environment,
    outputIsTerminal: outputIsTerminal, openings: openings, opened: opened, workingDirectory: workingDirectory,
    keys: keys, replacements: replacements)
  let code = CLI.run(arguments, context: context)
  return Run(code: code, output: streams.output, error: streams.error)
}

/// The context that `run` gives a command, for a test of what a command is made of. It writes to `streams`.
func testContext(
  streams: CapturedStreams = CapturedStreams(), store testStore: TestStore? = nil,
  keeper otherKeeper: SecurityToolPasswordKeeper? = nil, input: any InputSource = FakeInput(),
  environment: [String: String] = [:], outputIsTerminal: Bool = false, openings: StoreOpenings = StoreOpenings(),
  opened: OpenedURLs = OpenedURLs(), workingDirectory: String = "/nonexistent",
  keys: SoftwareMacKeys = SoftwareMacKeys(), replacements: Replacements = Replacements()
) -> Context {
  let path = testStore?.path
  let keeper = otherKeeper ?? testStore?.keeper
  return Context(
    streams: streams, environment: Environment(environment), input: input, outputIsTerminal: outputIsTerminal,
    workingDirectory: workingDirectory,
    directories: Directories(
      environment: Environment(["HOME": "/nonexistent/home"]), accountHome: { "/nonexistent/home" }),
    configuration: { Configuration() }, storePath: { path ?? "/nonexistent/keystow.keychain-db" },
    makeStore: {
      openings.record()
      guard let path, let keeper else { throw KeystowError.storeUnavailable(reason: "the test gave no store") }
      return try Store(path: path, keeper: keeper)
    },
    openURL: { opened.record($0) }, macKeys: { keys }, replaceProcess: replacements.replace, backupWorkFactor: 4)
}

/// Gives `testStore` a record of keys, as `keystow rekey` leaves one: a pair of `keys`, and a recovery key that is
/// made for the test and guards nothing. It returns the recovery key.
@discardableResult
func setUpTier(of testStore: TestStore, keys: SoftwareMacKeys) throws -> RecoveryKey {
  let recovery = try RecoveryKey()
  try testStore.open().setProtectionRecord(ProtectionRecord(keys: try keys.make(), recovery: recovery.recipient))
  return recovery
}

/// Runs `arguments` in a context that finds keystow's files through `environment`, as the `keystow` process does.
/// `testStore`'s keeper stands in for the login keychain, and the account's home directory is `home`, so nothing of
/// the user is read. Without a store, opening one fails. Keys of software stand for the Mac's.
func runFinding(
  _ arguments: [String], environment: [String: String], home: String, workingDirectory: String = "/",
  store testStore: TestStore? = nil, input: FakeInput = FakeInput()
) -> Run {
  let streams = CapturedStreams()
  let storeKeeper = testStore?.keeper
  let context = Context.finding(
    environment: Environment(environment), accountHome: { home }, workingDirectory: workingDirectory, streams: streams,
    input: input,
    outputIsTerminal: false,
    keeper: {
      guard let storeKeeper else { throw KeystowError.storeUnavailable(reason: "the test gave no store") }
      return storeKeeper
    },
    openURL: { _ in }, macKeys: { SoftwareMacKeys() }, replaceProcess: { _, _, _ in })
  let code = CLI.run(arguments, context: context)
  return Run(code: code, output: streams.output, error: streams.error)
}
