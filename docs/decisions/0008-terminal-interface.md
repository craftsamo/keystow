# The interface at a terminal

Settled on 2026-12-16 in [#76](https://github.com/craftsamo/keystow/issues/76). What its building settled, the reads and changes on threads of their own, the value row that waits for the other rows, the scrolling of long lists and reports, and how a copy that a stop or a failure overtakes is cleared, was added on 2026-12-17 in the same issue. That a store that has lost its password opens no form for a value was added on 2026-12-24 in [#89](https://github.com/craftsamo/keystow/issues/89), that `v` never makes an item on the same day in [#92](https://github.com/craftsamo/keystow/issues/92), and how the loop waits on the same day in [#103](https://github.com/craftsamo/keystow/issues/103).

## Decision

- **`keystow` with no command opens an interface at a terminal.** It takes the whole screen: the store's items as a tree of folders, the fields of the one that is selected, what `check` finds, and the changes that `set`, `edit`, `mv` and `rm` make. Anywhere but at a terminal, `keystow` prints its usage, as it always did.
- **Its kind is reveal.** It copies a value to the clipboard, after a touch of Touch ID each time, and writes as the commands do. [Decision 0003](0003-commands.md) lists it with the reveal commands.
- **Each change runs the command's own code**, with its checks, its order and its warnings, and the interface shows what the command would write on standard error.
- **A value never shows.** It is typed into a field that shows nothing of it, and leaves keystow only for the clipboard, marked so that a clipboard history leaves it out, for this Mac only, and cleared 30 seconds later.
- **keystow draws the interface itself**, on termios and ANSI sequences, as the prompt of `set` works, with no library.

### When it opens

- **At a terminal.** `keystow` with no argument opens the interface when standard input and standard output are both terminals, and `TERM` names a terminal that has an alternate screen: it is set, and is not `dumb`, as `rekey` asks of a terminal before it shows a recovery key ([decision 0006](0006-touch-id-tier.md)).
- **Anywhere else, the usage.** With a pipe or a file for either, or under a `TERM` that names no such terminal, `keystow` prints its usage on standard output and exits with 0. `keystow help`, `keystow --help`, `keystow -h` and `keystow --version` print what they printed, at a terminal too.
- **How it ends.** It exits with 0 when it is left by a key, and with 1 when the terminal's settings or its size cannot be read or changed. A hangup or a termination ends keystow by its signal, after the terminal is put back and the clipboard cleared, as the prompt of `set` ends.
- **It opens whatever the store's state.** A store that does not exist yet shows no item, and the first item that is stored creates it, as `set` does. A store that is unavailable shows no item either, and the problem that `check` would report. A read that fails for another reason shows the store unavailable with that reason, and a reload that fails keeps what was read before and says why.
- **It reads the store on a thread of its own**, since a read waits on the keychain and on the `security` tool that keeps the store's password, and a hangup, a termination or Control-Z has to reach the interface meanwhile. Until the first read arrives, the bottom line says that the store is being read, and only the keys that leave or stop act; on a terminal that is too small they are the only ones that act as well.

### What it shows

```
 keystow  ~/Library/Application Support/keystow/keystow.keychain-db  unlocked   ! 2
╭─ items ─────────────────────────╮╭─ acme/web/TOKEN ─────────────────────────────╮
│ ▾ acme/                         ││ exposure     inject                          │
│   ▾ web/                        ││ type         token                           │
│ ›     TOKEN           token     ││ description  CI token for acme web           │
│       DATABASE_URL    connection││ url          https://github.com/settings/to… │
│ ▸ aws/                          ││ account      → me/work-email                 │
│ ▾ me/                           ││ expires      2027-03-31                      │
│       SIGNING_KEY     private-k…││                                              │
│ !     OLD_TOKEN       token     ││ referred by  acme/web/DEPLOY                 │
│                                 ││ created      2026-12-09 06:38                │
╰─────────────────────────────────╯╰──────────────────────────────────────────────╯
 / filter  n new  v value  e edit  m move  d remove  y copy  o open  c check  ? keys
```

- **The top line** names the store's path, with the home directory written `~`, its state as `check` names it, `absent`, `unlocked` or `unavailable`, and how many problems `check` finds.
- **The tree** holds every item, each folder where its first item falls in the order of `ls`, so that `aws/prod` and the folder `aws/prod/` both show. Each item shows its type, and `!` before an item that `check` finds a problem with. Folders start closed; the filter opens those that hold a match. An item that this version cannot read is listed and marked unreadable.
- **The item** shows what `show` prints, but its name in the frame: its exposure, its fields, the names that its references hold, marked `→`, and marked missing when no such item exists, the names of the items that refer to it, and when it was created and last changed. An item that this version cannot read shows that and nothing more.
- **The bottom line** lists the keys, and in their place for a while what a change said: a warning, a refusal, or how many seconds a copied value stays on the clipboard.
- **The size.** From 80 columns the tree and the item stand side by side. Below that one shows at a time, Enter goes from the tree to the item and Escape back. Below 40 columns or 10 lines the interface says that the terminal is too small, and draws nothing else until it grows.
- **Every text** that the interface draws, names, fields, paths and messages, goes through the escaping that the commands use for display ([decision 0003](0003-commands.md)), and a text that is wider than its place is cut, by the cells that it takes, with `…`.

### The keys

| Key                                         | Does                                                                                             |
| ------------------------------------------- | ------------------------------------------------------------------------------------------------ |
| ↑ ↓, `k` `j`, Page Up, Page Down, Home, End | moves in the tree, or in the item                                                                |
| → `l`, ← `h`                                | opens a folder; closes it, or goes to the folder above                                           |
| Tab                                         | goes between the tree and the item                                                               |
| `/`                                         | narrows the tree to the items whose names hold the text typed, whatever its case; Escape ends it |
| `c`                                         | lists the problems that `check` finds; Enter goes to the item                                    |
| `o`                                         | opens the item's `url` in the browser, as `open` does                                            |
| `n`                                         | stores a new item, as `set` does                                                                 |
| `v`                                         | gives the item a new value, as `set --replace` does with no field, and never makes one           |
| `e`                                         | changes the item's fields, references and exposure, as `edit` does                               |
| `m`                                         | renames the item, or the folder with every item under it, as `mv` does                           |
| `d`                                         | removes the item, as `rm` does                                                                   |
| `y`                                         | copies the item's value to the clipboard                                                         |
| `r`                                         | reads the store again                                                                            |
| `?`                                         | lists every key; the arrows and the page keys scroll the list                                    |
| Escape                                      | goes back: from the item to the tree, out of a filter, a list, a box or a form                   |
| `q`                                         | leaves the interface, from the list of keys and the list of problems too                         |
| Control-C                                   | leaves the interface from anywhere                                                               |
| Control-Z                                   | stops keystow, as at a shell; `fg` brings the interface back                                     |

### Forms

- **A form for each change.** `n` shows a name, a type, an exposure, the well-known fields, any number of other fields, and a hidden field for the value. `e` shows the same but the name and the value. `v` shows a hidden field alone, `m` the new name, and `d` the item with the names of the items that refer to it, to be confirmed with `y`.
- **Fields.** A text field takes one line. The type and the exposure are chosen with ← and →, and a new item's exposure follows its type, as `set` would give it, until it is chosen. A field holds a text or a reference, as the commands take `KEY=TEXT` and `--ref KEY=NAME`, and Control-R turns one into the other. Emptying a field removes it, as `KEY=` does.
- **Checked as it is typed.** Each field says what the command would refuse it for: a name that is not valid or is taken, a field name or text that 0003 refuses, a `url` or an `expires` that is not well formed, a protected exposure in a store that cannot seal, with the store's own reason, which names `keystow rekey` or `keystow recover`, and for a move, an item that this version cannot read before anything about the new name, then a folder moved into itself. A name that still ends in `/`, as the folder that a new item's form starts with does, is said to be wrong only once the form is saved.
- **A value only for a change that can pass.** A form with such a field is not saved, and its value row takes no key until every other row passes, so that a value is never typed for a change that would be refused, as `set` checks a name before it asks for a value. A save that is refused goes to the first row with a problem. `v` on a protected item in a store that cannot seal says why, and opens no form, and so do `n` and `v` in a store that has lost its password ([decision 0002](0002-keychain-storage.md)).
- **Saving and leaving.** Enter on the last field, or Control-S anywhere, saves. Escape leaves the form, and what was typed into its hidden field is cleared from memory. An edit saved with no change closes, where `keystow edit` with nothing to change is a usage error. A text wider than its field shows the part around the cursor.

### The value

- **Its field shows nothing of it.** The hidden field shows no character and no length, only whether something was typed. Backspace takes the last character off, and Control-U empties it.
- **A paste is taken whole**, as one paste, since the interface asks the terminal for bracketed pastes. A paste whose only newline is its last character loses that newline, as on standard input. A paste of several lines is refused, as at the prompt of `set`, and the bottom line names `keystow set NAME`, or `keystow set --replace NAME` for a new value, with the value on standard input. A paste of more than 64 KiB is refused whole.
- **Refused as by `set`.** A value that is empty, holds a NUL character or is not UTF-8 is not saved. Bytes that the terminal's input cannot hold as a value mark it refused until it is emptied.
- **Gone afterwards.** The value is held as bytes in a buffer that one owner keeps and overwrites, never as a string. keystow overwrites what was typed once the change is made, when the form is left and before an ending signal ends keystow, and the copy that goes to the thread that stores it once it is stored or refused.

### After a change

- **On a thread of its own.** A change runs on a thread of its own, as a read does, and the interface takes no key but those that leave or stop until it is done.
- **What the command would write.** A change says in the bottom line, or in a box when there are several lines, what its command writes on standard error: a warning about a reference to a missing item, about the references to a removed item, or about the references that `mv` could not rewrite, and a refusal with its reason. A box longer than the screen scrolls with the arrows and the page keys, and says when lines are hidden.
- **A change that stops partway** says its cause and each change that it made before, as the command does.
- **The store is read again** after each change, and after each failure, which may have changed some items, and the selection stays on the item, under its new name after `mv`.
- **Touch ID.** A change that opens a protected value, as `edit` does when it takes an item's protection off, shows its dialog as the command does ([decision 0006](0006-touch-id-tier.md)), and the interface says that it waits for it.

### Copying a value

- **`y` copies the selected item's value**, whatever its exposure, after a touch.
- **A touch each time.** keystow asks with `LAContext.evaluatePolicy` and `.deviceOwnerAuthenticationWithBiometrics`, which takes a finger and no password, and gives the reason `copy the item NAME to the clipboard`, which macOS shows as `"keystow" is trying to copy the item NAME to the clipboard.` A protected item takes one dialog, the one that opens it, with that reason, as decision 0006 asks. Like every dialog of keystow, it is taken down after 60 seconds with no answer.
- **No touch, no copy.** Where Touch ID is not in reach, as on a Mac without it or with its lid closed, where no finger is enrolled, or where Touch ID is locked after tries that failed, nothing is copied and nothing asks. The bottom line says why. A dialog that is cancelled, not answered or taken away copies nothing either.
- **The pasteboard.** keystow writes the value as text to the general pasteboard, for this Mac only, with `NSPasteboard.ContentsOptions.currentHostOnly`, and adds, each with no data, the types `org.nspasteboard.ConcealedType`, `org.nspasteboard.TransientType` and `org.nspasteboard.AutoGeneratedType`, which ask a clipboard manager to leave the value out of its history, and `org.nspasteboard.source`, which names no application ([nspasteboard.org](https://nspasteboard.org)).
- **Cleared 30 seconds later.** keystow notes the pasteboard's change count, and the moment, right after it writes. 30 seconds after the write, when the interface is left in any way, and before Control-Z stops it, it clears the pasteboard if the change count is still the one it noted, and leaves it as it is otherwise. It never reads the pasteboard back, and puts back nothing that was there before. A second copy takes the place of the first, and its 30 seconds start then.
- **A copy that something overtakes.** A copy that still waits for its dialog when the interface is left or stopped is revoked: it asks for nothing more, and if its value was written meanwhile, keystow clears it at once. A copy whose item another process took out of `protected` between the read of its exposure and the read of its value is refused before anything is asked.
- **A write that fails.** Preparing the pasteboard for this Mac only empties it, and no call of AppKit replaces its contents at once with that option, so a write that fails after that point leaves the clipboard empty, and the message says so. Every check that can fail comes before it.
- **AppKit when a value is copied.** The `keystow` executable does not link AppKit. keystow loads it at the first copy and reaches `NSPasteboard` through the Objective-C runtime.
- **Not under `KEYSTOW_NO_REVEAL`.** With the variable set and not empty, the interface opens and `y` copies nothing, and asks for nothing.

### The terminal

- **Raw mode and the alternate screen.** The interface turns off echo, line editing, the keys that raise signals and flow control, takes the alternate screen, hides the cursor outside a field, and asks for bracketed pastes. It asks for no mouse.
- **Put back every way.** It puts all of it back as it was when it is left by a key, after an error, and before a hangup or a termination ends keystow. These signals, and an interrupt or a quit that another process sends, reach the loop of the interface, which puts the terminal back and clears the clipboard before keystow ends by the signal. Control-Z, as a key or as a signal, puts the terminal back and clears the clipboard before keystow stops, and when it continues, the interface takes the terminal again and draws itself anew.
- **A change of size** redraws it.
- **Drawing.** The interface keeps what is on the screen and writes only the cells that change. It uses the 16 colors of ANSI and no other, and none at all when `NO_COLOR` is set and not empty ([no-color.org](https://no-color.org)), where the selection shows in reverse.
- **Keys.** An Escape that no other byte follows within 50 ms is the Escape key; the sequences of the arrows, Home, End, Page Up, Page Down, Delete and Shift-Tab are read in their common forms.
- **While a Touch ID dialog waits**, the interface takes no key and says that it waits, and still clears the clipboard on time and redraws after a change of size.

## Context

keystow's commands are run by people, by scripts and by coding agents ([decision 0003](0003-commands.md)). A person at a terminal who looks for an item lists the names, shows one and types the next command with a name taken from the output, and finding the items that expire soon, renaming a folder or removing an item that others refer to each takes several commands. Decision 0003 foresaw an interactive picker, and left picking to tools such as `fzf` reading `keystow ls` for as long as keystow has none ([#15](https://github.com/craftsamo/keystow/issues/15) left a picker to an issue of its own).

A value that a person takes out of keystow most often goes into another program: a web page's form, a settings screen, a chat with a colleague's tool. `keystow get NAME | pbcopy` does that today with nothing asked, nothing marked and nothing cleared.

## Why `keystow` alone

- It is the shortest thing to type, and what it printed, the usage, stays where scripts and agents meet it: without a terminal, and under `keystow help` and `--help` everywhere.
- Tools whose screen is their main use open it when started with no arguments, as `tig` opens its main view ([tig(1)](https://jonas.github.io/tig/doc/tig.1.html)).
- A command of its own, such as `keystow ui`, would be one more name for the same thing, while `keystow` alone did nothing that a person at a terminal would miss.

## Why its kind is reveal, and why that move holds

- Decision 0003 has a command never move to a riskier kind, so that a harness that allows a command by its name never lets it reveal. `keystow` alone printed its usage, a read, and the interface copies values, a reveal.
- The move holds because what reveals needs a terminal and a person. Without a terminal, as scripts and pipes run it, `keystow` does what it did. At a terminal, a value leaves keystow only after a touch, which no process can give, and `KEYSTOW_NO_REVEAL` turns the copy off.
- What does reach further is a harness that gives an agent's commands a pseudo-terminal and allows `keystow` alone by its name: the agent could then drive the interface's writes, which a harness otherwise asks about. Such a harness allows `keystow help` instead. Until 1.0.0 the command line may still change ([decision 0007](0007-license-and-distribution.md)), and this is such a change.

## Why each change is the command's

- Decision 0003 and decision 0006 give each command checks in a set order: a name before a value, a store that can seal before a value, every name before the first change, a warning for each reference left pointing at nothing. Written twice, the two would drift apart, and the one that drifted would be the one that people use most.
- So the work of each command moves into an operation that writes to no stream and returns what it found, its warnings and, when it stops partway, what it did. The command prints them as before, and the interface shows them.
- The interface reads the store again after every change, since a change that failed may have changed some items, as decision 0003 says of `mv`, `rm`, `import` and `restore`.

## Why a value is never shown

- A terminal keeps what is drawn on it in its memory, and some keep what was on the alternate screen, in a log or a recording. A screen can be seen and recorded. The interface shows names and fields, which hold no secret ([decision 0002](0002-keychain-storage.md)).
- The hidden field shows no length, since a length narrows down what a value can be, and the prompt of `set` shows nothing at all either.
- A paste of several lines is refused because the field cannot show what came: a paste that brought more than was meant, such as a whole file, would be stored unseen. Standard input takes such a value and shows what it is.

## Why a copy, and a touch for each

- Without a copy the interface would end where a value is needed, and a person would leave it for `keystow get NAME | pbcopy`, whose value carries no mark, is not kept to this Mac, and stays until something else is copied.
- `get` asks for nothing, because its output goes where its caller sends it. The interface is driven by keys, which any process that can write to the terminal can send: a harness that runs it in a pseudo-terminal, or a program that types into the terminal. A touch is the one input that no process can send.
- A touch with no password in its place, as decision 0006 asks for protected items, since a password can be watched or guessed. `.deviceOwnerAuthenticationWithBiometrics` fails where Touch ID is not available or no finger is enrolled ([LAPolicy](https://developer.apple.com/documentation/localauthentication/lapolicy/deviceownerauthenticationwithbiometrics)), so a Mac without Touch ID copies nothing.
- The approval is of one copy: keystow asks again for the next one, as a read of a protected item asks for each command.

## Why this Mac only, the marks, and the change count

- `currentHostOnly` makes what is written available on the current device only ([Apple](https://developer.apple.com/documentation/appkit/nspasteboard/contentsoptions/currenthostonly)), which keeps the value from Universal Clipboard, which otherwise hands it to the account's devices nearby. Where it was measured, an iPhone nearby got a value copied without it, and not one copied with it.
- The types of nspasteboard.org are a convention that clipboard managers honor: Maccy leaves out what is concealed, transient or generated by default, and Alfred leaves out what is concealed unless told otherwise ([nspasteboard.org](https://github.com/NSPasteboard/NSPasteboard.org/blob/main/index.md), [Alfred](https://www.alfredapp.com/help/features/clipboard/)). keystow writes them as well. Where it was measured, the clipboard history of Spotlight left a marked value out, and took one with no marks ([Measurements](#measurements)).
- `pbcopy` writes plain text and takes no type ([pbcopy(1)](https://keith.github.io/xcode-man-pages/pbcopy.1.html)), so it can neither mark a value nor keep it on this Mac.
- The change count rises with every write to the pasteboard. Comparing it tells whether something was copied since, without reading the value back, so a copy that a person made in between is never wiped.

## Why no process left behind, and nothing put back

- `pass -c` leaves a process behind that sleeps for 45 seconds and then puts back what the clipboard held before, when it still holds the value ([password-store.sh](https://git.zx2c4.com/password-store/tree/src/password-store.sh)).
- A process left behind would exist only to clear the clipboard. The interface runs while a person works with it, and clears the clipboard on time and whenever it is left, so only a `kill -9`, or a crash, leaves a value there, until something else is copied.
- Putting back what was there before copies it again, into every history that keeps what is copied, and races with whatever is copied meanwhile.

## Why AppKit when a value is copied

- Every launch of a wrapped command loads every framework that the executable links ([decision 0001](0001-language-and-binary-form.md)), and the clipboard is the one part of keystow that needs AppKit. Linked, it would cost each launch about 0.2 ms at the median, for a framework that no launch uses. Loaded at the first copy, it costs that copy 2 to 3 ms, after a touch that takes far longer ([Measurements](#measurements)).
- The price is code that calls `NSPasteboard` through the Objective-C runtime, with no help from the compiler. It is a few messages, the ones that the probe sends to the real pasteboard, and the tests check that the executable links no AppKit, and send those messages to a pasteboard of their own, which they read back with AppKit.
- `NSPasteboard` is the interface to the pasteboard that macOS documents, and there is none below it that a program may use.

## Why the loop takes the signals

- Putting the terminal back is safe in a signal handler, as the prompt of `set` does it, but clearing the pasteboard is not: AppKit may not be called there.
- So the handlers only tell the loop, and the loop puts the terminal back, clears the clipboard and ends keystow by the same signal, so that the shell sees how it ended. A hangup is what a terminal window that is closed sends.
- Control-Z stops a process that cannot keep time while it is stopped, so the clipboard is cleared before it stops.
- The loop waits with `select(2)`. The `poll(2)` of macOS does not support devices ([poll(2)](https://keith.github.io/xcode-man-pages/poll.2.html)): on `/dev/tty` it answers at once that the descriptor is not open. A script whose own input is a pipe opens the interface with `keystow </dev/tty`, and there a loop on `poll(2)` would wait in its read for a key, and neither show the store nor clear the clipboard on time.

## Why no library

- No library for a full-screen interface in Swift fits keystow. SwiftTUI/swift-tui declares Swift 6.4 as the least it builds with ([Package.swift](https://github.com/SwiftTUI/swift-tui/blob/main/Package.swift)), and keystow builds with 6.2, 6.3 and 6.4 ([decision 0007](0007-license-and-distribution.md)). TermKit builds its library in the Swift 5 language mode and links ncurses ([Package.swift](https://github.com/migueldeicaza/TermKit/blob/main/Package.swift)). rensbreur/SwiftTUI has had no commit since 9 July 2024 ([537133031b](https://github.com/rensbreur/SwiftTUI/commit/537133031bc2b2731048d00748c69700e1b48185)). Tuist's Noora draws prompts and progress, and not a screen ([README](https://github.com/tuist/Noora/blob/main/README.md)).
- keystow already turns echo off, holds signals and uses the alternate screen in the prompt of `set`, and the interface needs little beyond that: a few modes, a few sequences, and a grid of cells.
- A library would also bring code of its own into the process that holds a value, and keystow depends on swift-argument-parser alone.

## Alternatives turned down

- **A picker of keystow's own**, as decision 0003 foresaw: it hands a name to the next command, which `fzf` reading `keystow ls` does already.
- **Asking for what is missing in each command**, as `keystow set` with no name would: each command stays one step, and finding an item stays the work of `ls` and `show`.
- **A command of its own, such as `keystow ui`**: one more name for what `keystow` alone does.
- **An interface that only reads**, of the kind read: finding an item is mostly the start of a change to it.
- **No copy, so that the interface stays a write**: the value would leave through `get` and `pbcopy`, unmarked and uncleared.
- **A copy with no touch for an item that is not protected**: the interface is driven by keys, which other processes can send.
- **Showing a value, even when asked**: a terminal keeps what it shows.
- **A hidden field that shows a mark for each character**: it shows the length.
- **Values of several lines in the hidden field**: what came could not be seen.
- **`pbcopy`**: no marks, and not for this Mac only.
- **A process left behind to clear the clipboard, and putting back what was there**: as above.
- **Clearing the clipboard whatever it holds**: it would wipe what a person copied in between.
- **Reading the pasteboard back to compare**: a read of the value for no gain over the change count.
- **Linking AppKit**: every launch of a wrapped command would pay for it.
- **A library for the interface**: as above.
- **The mouse**: a terminal that reports it takes over selecting text with it, which a person uses to copy a name.

## What it does not keep from others

- **The marks are a request.** A clipboard manager that ignores them keeps the value in its history. The clipboard history of macOS, in Spotlight, is off until it is turned on, and since macOS 26.1 keeps what is copied for 30 minutes, 8 hours or 7 days ([9to5Mac](https://9to5mac.com/2025/11/04/macos-tahoe-26-1-adds-new-tools-for-spotlights-clipboard-feature/)). Where it was measured it left a marked value out, but Apple has not said that it honors the marks ([thread 794798](https://developer.apple.com/forums/thread/794798)), so a later macOS may not.
- **This Mac only, as far as macOS keeps to it.** Where it was measured, a value copied with `currentHostOnly` did not reach an iPhone nearby, which a value without it did. Apple documents the option, but not how Universal Clipboard keeps to it.
- **While the value is on the clipboard**, every process of the user can read it, as it can read every item that is not protected ([decision 0002](0002-keychain-storage.md)).
- **A touch approves a copy**, and not the place where the value is pasted.
- **The interface holds the value in its memory** from the read to the write, and a hidden field holds what was typed until the change is made. keystow overwrites its own copies afterwards, but the pasteboard and AppKit keep theirs, and a debugger can attach to keystow, as decision 0006 says.

## Consequences

- Decision 0003 lists `keystow` with no command among the reveal commands, and says that a harness allows `keystow help` rather than `keystow` alone. Decision 0006 counts the copy among what opens a protected value.
- The work of `ls`, `show`, `check`, `open`, `set`, `edit`, `mv` and `rm` lies in operations that the commands and the interface share. What a command prints and the codes it exits with do not change.
- The launch of a wrapped command does not change, and loads no framework more than before. [Decision 0004](0004-injection.md#with-the-interface) has its figures, measured beside those of 0.2.0.
- A copy costs a touch. A Mac without Touch ID copies no value from the interface.
- The interface is tested without a terminal, by its state and by the text of the screens it draws, and on a pseudo-terminal, by the modes it sets and puts back. Touch ID and the pasteboard have stand-ins in the interface's tests, which approve, refuse and record. The clipboard's own write and clear are tested on a pasteboard of a unique name, read back with AppKit. The option for this Mac only cannot be read back from a pasteboard, so the probe alone shows it.

## Measurements

[`research/clipboard`](../../research/clipboard) holds the probe and `run.zsh`, which builds and runs it. The probe imports Foundation and LocalAuthentication, and not AppKit, and writes made-up values as the interface will write a value. Measured on 2026-12-16 and 2026-12-17 on Apple silicon with macOS 27.2.1 and Swift 6.4.4.

- **No AppKit in the executable.** `otool -L` lists no AppKit for the probe. It loaded AppKit with `dlopen`, reached `NSPasteboard` through the Objective-C runtime, and wrote one `NSPasteboardItem` with the text and the four types, after `prepareForNewContentsWithOptions:` with the option for this Mac only. The pasteboard then listed the text and the four types.
- **The first copy** took 2.0 to 3.3 ms, the load of AppKit in it.
- **The change count** rose by one with the write. `clearContents` at that count left no type on the pasteboard. After another copy the count had risen, so nothing was cleared, and the other copy stayed.
- **What linking AppKit would cost each launch**, from 600 starts of each program with `spawnbench`, taken in turn as in [decision 0001](0001-language-and-binary-form.md):

  | Program                             | Median ms | 90th percentile ms |
  | ----------------------------------- | --------: | -----------------: |
  | Swift, print and exit               |      1.17 |               1.25 |
  | Swift linking Foundation            |      2.70 |               2.90 |
  | Swift linking Foundation and AppKit |      2.90 |               3.08 |

- **Touch ID** asked with `.deviceOwnerAuthenticationWithBiometrics` from the probe, which has the linker's signature as keystow does. A touch approved, and Cancel refused with `LAError.userCancel`, -2.
- **Spotlight's clipboard history**, turned on, took a value with no marks, which showed there a few seconds after it was copied. The value with the marks did not show, then or when the history was looked at again later.
- **Universal Clipboard**, with an iPhone nearby on the same Apple Account: the iPhone pasted a value with no marks. After the value with the marks and this Mac's option was copied, it pasted the value from before, so the marked one did not reach it.
- **The program that copies keeps running.** In both steps the program that copied stayed running while the person looked, as the interface does for 30 seconds after a copy. In a first run it ended at once after it wrote, and neither the history nor the iPhone showed anything that it wrote; that run also showed that a write which is not preceded by `clearContents` or `prepareForNewContentsWithOptions:` writes nothing.

### What was not measured

- Clipboard managers other than Spotlight's history. nspasteboard.org lists which say that they honor the marks.
- macOS 26 itself. The history and the option were measured on macOS 27.2.1, and Apple documents neither what the history leaves out nor that a later macOS will keep doing so.
- A Mac with Touch ID out of reach, as with its lid closed, and one with no finger enrolled: the probe asks only whether Touch ID can be asked for, and it could.
