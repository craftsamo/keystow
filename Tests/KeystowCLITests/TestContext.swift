import KeystowCLI
import KeystowCore
import KeystowTestSupport
import Synchronization

/// Input that a test supplies: standard input's bytes, or what a prompt answers when standard input is a terminal.
final class FakeInput: InputSource {
  let isTerminal: Bool
  private let state: Mutex<(standardInput: [UInt8], answers: [PromptAnswer], prompts: Int, reads: Int)>

  /// Input from a pipe or a file.
  init(standardInput: [UInt8] = []) {
    isTerminal = false
    state = Mutex((standardInput: standardInput, answers: [], prompts: 0, reads: 0))
  }

  /// Input from a terminal, whose prompts answer in turn.
  init(prompts answers: [PromptAnswer]) {
    isTerminal = true
    state = Mutex((standardInput: [], answers: answers, prompts: 0, reads: 0))
  }

  /// How many times standard input was read, and how many prompts were shown.
  var reads: Int { state.withLock { $0.reads } }
  var prompts: Int { state.withLock { $0.prompts } }

  func readAll() throws -> [UInt8] {
    state.withLock { state in
      state.reads += 1
      return state.standardInput
    }
  }

  func prompt(_ message: String) throws -> PromptAnswer {
    state.withLock { state in
      state.prompts += 1
      return state.answers.isEmpty ? .cancelled : state.answers.removeFirst()
    }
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

/// The result of running a command line: its exit code and what it wrote.
struct Run {
  let code: Int32
  let output: String
  let error: String
}

/// Runs `arguments` with `testStore` as the store, and the input, environment and terminal a test gives. A `keeper`
/// given in place of the store's own stands for a login keychain that no longer keeps the store's password.
func run(
  _ arguments: [String], store testStore: TestStore? = nil, keeper otherKeeper: SecurityToolPasswordKeeper? = nil,
  input: FakeInput = FakeInput(), environment: [String: String] = [:], outputIsTerminal: Bool = false,
  openings: StoreOpenings = StoreOpenings(), opened: OpenedURLs = OpenedURLs(),
  workingDirectory: String = "/nonexistent"
) -> Run {
  let streams = CapturedStreams()
  let path = testStore?.path
  let keeper = otherKeeper ?? testStore?.keeper
  let context = Context(
    streams: streams, environment: environment, input: input, outputIsTerminal: outputIsTerminal,
    workingDirectory: workingDirectory,
    directories: Directories(environment: ["HOME": "/nonexistent/home"], accountHome: { "/nonexistent/home" }),
    configuration: { Configuration() }, storePath: { path ?? "/nonexistent/keystow.keychain-db" },
    makeStore: {
      openings.record()
      guard let path, let keeper else { throw KeystowError.storeUnavailable(reason: "the test gave no store") }
      return try Store(path: path, keeper: keeper)
    },
    openURL: { opened.record($0) }, backupWorkFactor: 4)
  let code = CLI.run(arguments, context: context)
  return Run(code: code, output: streams.output, error: streams.error)
}

/// Runs `arguments` in a context that finds keystow's files through `environment`, as the `keystow` process does.
/// `testStore`'s keeper stands in for the login keychain, and the account's home directory is `home`, so nothing of
/// the user is read. Without a store, opening one fails.
func runFinding(
  _ arguments: [String], environment: [String: String], home: String, workingDirectory: String = "/",
  store testStore: TestStore? = nil, input: FakeInput = FakeInput()
) -> Run {
  let streams = CapturedStreams()
  let storeKeeper = testStore?.keeper
  let context = Context.finding(
    environment: environment, accountHome: { home }, workingDirectory: workingDirectory, streams: streams, input: input,
    outputIsTerminal: false,
    keeper: {
      guard let storeKeeper else { throw KeystowError.storeUnavailable(reason: "the test gave no store") }
      return storeKeeper
    },
    openURL: { _ in })
  let code = CLI.run(arguments, context: context)
  return Run(code: code, output: streams.output, error: streams.error)
}
