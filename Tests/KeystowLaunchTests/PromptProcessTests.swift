import Foundation
import KeystowCore
import KeystowTestSupport
import Testing

/// `keystow set` at its prompt through the built `keystow`, started only through `LaunchSandbox.start`, on a
/// pseudo-terminal that is its controlling one, where the prompt reads `/dev/tty` as it does at a shell. Every store
/// and every sandbox here is a throwaway one, and what is typed is made up.
@Suite struct PromptProcessTests {
  @Test func leavesTheShellNothingOfALineThatComesAMomentAfterTheFirst() throws {
    try expectNothingLeftToTheShell(typing: ["not-a-real-first-line\n", "not-a-real-second-line\n"])
  }

  @Test func leavesTheShellNothingOfAPasteOfManyLines() throws {
    let paste = (1...200).map { (number: Int) -> String in "not-a-real line \(number)\n" }.joined()
    try expectNothingLeftToTheShell(typing: [paste])
  }

  /// How one try at the prompt ended: the exit status of `set`, what it said, what the next program that read the
  /// terminal got, and the names of the items that the store holds.
  private struct Ending: Equatable {
    let status: String
    let said: String
    let leftover: String
    let names: [String]
  }

  private static let refused = Ending(
    status: "6",
    said: """
      keystow: the value came as several lines at the prompt; a value with several lines comes on standard input

      """,
    leftover: "", names: ["acme/token"])

  /// Types its arguments at the prompt of `keystow set acme/new`, each a moment after the one before, on a
  /// pseudo-terminal that is keystow's controlling one. What `set` ends with and says, and what the terminal's next
  /// reader gets, as the shell would, go to files in the home directory.
  private static let script = #"""
    #!/bin/zsh -f
    zmodload zsh/datetime zsh/zpty zsh/zselect

    session() {
      /bin/stty -echo
      keystow set acme/new 2>$HOME/said
      print -rn -- $? >$HOME/status
      /bin/cat >$HOME/leftover
      print -rn -- done >$HOME/done
    }

    # Waits, for at most ten seconds, until the file $1 holds something.
    await() {
      local deadline=$(( EPOCHREALTIME + 10 ))
      while (( EPOCHREALTIME < deadline )); do
        [[ -s $1 ]] && return
        zselect -t 1
      done
    }

    # Ends the script whatever it waits for, since a read from the terminal blocks, and so does a write to it that
    # nothing reads. The terminal closes with the script, which hangs up on what runs there.
    { zselect -t 3000; kill -KILL $$ } </dev/null >/dev/null 2>&1 &
    watchdog=$!

    zpty session session
    zpty -r session shown '*Value for acme/new: '
    for piece in "$@"; do
      zpty -w -n session "$piece"
      zselect -t 1
    done
    await $HOME/status
    # What was typed is read by now, or waits for cat.
    zselect -t 30
    zpty -w -n session $'\x04'
    await $HOME/done
    zpty -d session
    kill $watchdog
    """#

  /// Types `pieces` at the prompt, and holds that `set` refuses them and that the shell gets none of them. A machine
  /// under load can make the pause between two pieces longer than the time that counts as quiet, after which a line
  /// rightly belongs to the shell, so it tries up to three times, each on a fresh terminal.
  private func expectNothingLeftToTheShell(typing pieces: [String]) throws {
    var ending = try end(typing: pieces)
    for _ in 1..<3 where ending != Self.refused {
      ending = try end(typing: pieces)
    }
    #expect(ending == Self.refused)
  }

  /// Runs ``script`` with `pieces` in a new sandbox whose configuration names a new store. The store holds an item
  /// before `set` runs, so that its file is there: making one takes a login keychain, which a sandbox has none of.
  private func end(typing pieces: [String]) throws -> Ending {
    try withTestStore { store throws in
      try withLaunchSandbox { sandbox throws in
        try store.addItem("acme/token")
        try sandbox.configure("", store: store)
        try sandbox.linkBuilt("keystow")
        let script = sandbox.directory + "/type-at-the-prompt"
        try sandbox.writeExecutable(Self.script, to: script)
        let outcome = try sandbox.start(script, pieces)
        try #require(outcome.status == 0, "the script did not finish: \(outcome.error)")
        let written = { (name: String) throws -> String in
          try String(contentsOfFile: sandbox.home + "/" + name, encoding: .utf8)
        }
        return try Ending(
          status: written("status"), said: written("said"), leftover: written("leftover"),
          names: store.open().items().map { "\($0.name)" })
      }
    }
  }
}
