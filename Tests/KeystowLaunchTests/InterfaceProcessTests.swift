import Foundation
import KeystowTestSupport
import Testing

/// keystow's interface through the built `keystow`, started only through `LaunchSandbox.start`, on a pseudo-terminal
/// that is its controlling one. Every store and every sandbox here is a throwaway one, and what the store holds is made
/// up.
@Suite struct InterfaceProcessTests {
  @Test func showsTheStoreAndANewSizeWithoutAKeyWhenItsInputIsDevTty() throws {
    try expectTheStoreShownWithoutAKey(on: "dev-tty")
  }

  @Test func showsTheStoreAndANewSizeWithoutAKeyOnTheTerminalItself() throws {
    try expectTheStoreShownWithoutAKey(on: "own")
  }

  /// Runs `keystow` with its input and output from `/dev/tty` when the argument is `dev-tty`, and as the terminal gives
  /// them otherwise. It types nothing until the folder of the store's item shows or ten seconds have passed, and then,
  /// once the screen is quiet, gives the terminal another size and waits as long for the folder to be drawn again.
  /// Only then it types `q`. Whether the folder showed each time, and the exit status, go to files in the home
  /// directory.
  private static let script = #"""
    #!/bin/zsh -f
    zmodload zsh/datetime zsh/zpty zsh/zselect

    session() {
      /usr/bin/tty >$HOME/device
      /bin/stty rows 40 cols 120
      export TERM=xterm
      if [[ $input == dev-tty ]]; then
        keystow </dev/tty >/dev/tty
      else
        keystow
      fi
      print -rn -- $? >$HOME/status
    }

    # Takes what the terminal shows, without which a write to it can block, or waits a moment when there is nothing.
    take() {
      local chunk
      if zpty -r -t session chunk; then
        shown+=$chunk
      else
        zselect -t 1
      fi
    }

    # Takes what the terminal shows until the folder is in it, for at most ten seconds, and writes to the file $1
    # whether it came.
    await_folder() {
      local deadline=$(( EPOCHREALTIME + 10 ))
      while (( EPOCHREALTIME < deadline )) && [[ $shown != *acme* ]]; do take; done
      if [[ $shown == *acme* ]]; then
        print -rn -- yes >$1
      else
        print -rn -- no >$1
      fi
    }

    # Ends the script whatever it waits for, since a read from the terminal blocks, and so does a write to it that
    # nothing reads. The terminal closes with the script, which hangs up on what runs there.
    { zselect -t 3000; kill -KILL $$ } </dev/null >/dev/null 2>&1 &
    watchdog=$!

    input=$1
    shown=
    zpty session session

    await_folder $HOME/appeared

    # The new size reaches keystow as SIGWINCH, so it is given only once keystow has drawn and waits.
    repeat 30; do take; done
    shown=
    /bin/stty rows 30 cols 100 <"$(<$HOME/device)"
    await_folder $HOME/redrawn

    zpty -w -n session q
    deadline=$(( EPOCHREALTIME + 10 ))
    while (( EPOCHREALTIME < deadline )) && [[ ! -s $HOME/status ]]; do take; done
    zpty -d session
    kill $watchdog
    """#

  /// Runs ``script`` with `input` in a new sandbox whose configuration names a new store with one item, and holds that
  /// the item showed, and showed again at the new size, before any key, and that `q` ended the interface.
  private func expectTheStoreShownWithoutAKey(on input: String) throws {
    try withTestStore { store throws in
      try withLaunchSandbox { sandbox throws in
        try store.addItem("acme/token")
        try sandbox.configure("", store: store)
        try sandbox.linkBuilt("keystow")
        let script = sandbox.directory + "/open-the-interface"
        try sandbox.writeExecutable(Self.script, to: script)
        let outcome = try sandbox.start(script, [input])
        try #require(outcome.status == 0, "the script did not finish: \(outcome.error)")
        let written = { (name: String) throws -> String in
          try String(contentsOfFile: sandbox.home + "/" + name, encoding: .utf8)
        }
        #expect(try written("appeared") == "yes")
        #expect(try written("redrawn") == "yes")
        #expect(try written("status") == "0")
      }
    }
  }
}
