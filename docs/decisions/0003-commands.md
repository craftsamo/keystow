# Commands and their output

Settled on 2026-12-09 in [#11](https://github.com/craftsamo/keystow/issues/11). The default exposure, the picker, what field text and usage errors refuse to hold, the prompt's signals and `protected` items before Touch ID were brought up to date on 2026-12-09 in [#15](https://github.com/craftsamo/keystow/issues/15). The commands of injection, and what a launch does under `KEYSTOW_NO_REVEAL`, were added on 2026-12-10 in [#12](https://github.com/craftsamo/keystow/issues/12). The commands of import and backups, and the exit code 11, were added on 2026-12-10 in [#17](https://github.com/craftsamo/keystow/issues/17). What a read of a `protected` item exits with was added on 2026-12-10 in [#13](https://github.com/craftsamo/keystow/issues/13). `rekey`, `recover` and `run`, `protected` items in `set`, `edit` and `get`, and what `check` reports of them were added on 2026-12-11 in [#18](https://github.com/craftsamo/keystow/issues/18). `keystow` with no command, which opens the interface of [decision 0008](0008-terminal-interface.md) at a terminal, was added on 2026-12-16 in [#76](https://github.com/craftsamo/keystow/issues/76). How long the prompt discards what follows its line was added on 2026-12-24. That keystow edits that line itself, and which characters it may hold, was added on the same day in [#90](https://github.com/craftsamo/keystow/issues/90). What `check` reports of a store that has lost its password, and which commands refuse one, were added on 2026-12-24 in [#89](https://github.com/craftsamo/keystow/issues/89). That an item which changed while a command waited is left as it is was added on 2026-12-24 in [#92](https://github.com/craftsamo/keystow/issues/92). What a command does when standard output or standard error cannot be written to was added on 2026-12-24 in [#93](https://github.com/craftsamo/keystow/issues/93). What `check` reports of a replacement of the recovery key that was cut short, and what `recover` does with an item that a key does not open, were added on 2026-12-24 in [#95](https://github.com/craftsamo/keystow/issues/95).

## Decision

- **Three kinds of command.** Every command is one of three kinds, and the kind of each is part of this record:

  | Kind   | What it does                                                                                                    | Commands                                                                                                                  |
  | ------ | --------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------- |
  | read   | prints names and fields, never a value                                                                          | `ls`, `show`, `check`, `open`, `help`                                                                                     |
  | write  | stores, changes or removes items, or keystow's own links and records, and never prints a value                  | `set`, `edit`, `mv`, `rm`, `link`, `allow`, `import`, `restore`, `recover`                                                |
  | reveal | prints a value, writes values to a file, hands them to a process that keystow launches, or shows a recovery key | `get`, `export`, `backup`, `rekey`, `run`, every launch of a wrapped command, and `keystow` with no command at a terminal |

  A command never moves to a riskier kind. Commands added later, for injection ([#12](https://github.com/craftsamo/keystow/issues/12)), for import and backups ([#17](https://github.com/craftsamo/keystow/issues/17)) and for Touch ID ([#13](https://github.com/craftsamo/keystow/issues/13)), take a kind by the same rule. keystow has no picker, and leaves picking to tools such as `fzf` reading `keystow ls`. `keystow` with no command, which printed its usage, opens an interface of keystow's own at a terminal, which copies a value after a touch and so is a reveal; without a terminal it still prints its usage. [Decision 0008](0008-terminal-interface.md) has the interface, and why this one move to a riskier kind holds.

- **The kind follows from the name alone.** No option turns a read or write command into one that prints a value. Each command has one name, with no aliases and no abbreviations, and no option comes before the command name: `keystow --help`, `keystow -h` and `keystow --version` stand alone. A harness that runs commands for a coding agent can therefore allow read commands such as `keystow ls`, `keystow show` and `keystow check` by name, ask about the write commands, and refuse `keystow get`, `keystow export`, `keystow backup`, `keystow rekey` and `keystow run`. A harness that gives its commands a terminal allows `keystow help` for the usage, and not `keystow` alone.
- **`KEYSTOW_NO_REVEAL` turns `get` off.** When the variable is set and not empty, whatever its value, as `NO_COLOR` is read ([no-color.org](https://no-color.org)), `get` fails with exit code 8 before it opens the store. A harness sets it for the commands its agents run. It holds however the command line is written, but a process that unsets it gets around it: it guards against mistakes, not against a process that means to read a value. Under it a launch withholds every secret, and `export` and `allow` exit with 8 as `get` does ([decision 0004](0004-injection.md)). So do `backup` ([decision 0005](0005-import-and-backups.md)) and `rekey` ([decision 0006](0006-touch-id-tier.md)), and `run` starts no command and exits with 125, the code of a launch that is refused. The interface of [decision 0008](0008-terminal-interface.md) opens under it, and copies no value.
- **A value never travels on a command line.** It comes in on standard input, through a hidden prompt or in a file that `import` or `restore` reads, and leaves on the standard output of `get` and `export`, in the file that `backup` writes or in a process that keystow launches. No command takes a value as an argument, and no message, warning or listing holds one; the value of an `identifier` item is a value too. Since an argument may be a value passed by mistake, a usage error says only that the command line is not valid and shows the command's usage, and repeats no argument.
- **Standard output carries a command's result and nothing else**: names, a JSON document or a value, and nothing at all from a write command or from `backup`, whose result is its file. Messages, warnings and errors go to standard error. The one name per line that `ls` prints is stable; the human forms of `show` and `check` may change, and scripts read their `--json`. A result that cannot be written ends the command with 1, or by SIGPIPE where nobody reads the pipe any more, as it ends any program. A message that cannot be written is dropped.

## The commands

### `ls [FOLDER]` — read

Prints the name of every item under FOLDER, at any depth, or of every item when FOLDER is left out: one full name per line, sorted by their bytes. Folders themselves are not printed. FOLDER may be written with or without its final `/`.

| Option                  | Keeps the items that                         |
| ----------------------- | -------------------------------------------- |
| `--type TYPE`           | have that type                               |
| `--exposure EXPOSURE`   | have that exposure                           |
| `--field KEY`           | have the field KEY, of either kind           |
| `--field KEY=TEXT`      | hold exactly TEXT, as text, in the field KEY |
| `--refers-to NAME`      | hold a reference to NAME in any field        |
| `--expires-before DATE` | expire before DATE, a `YYYY-MM-DD`           |

An item is listed when it passes every option given, and `--field` may be repeated. TEXT is compared exactly, byte for byte and case included, and `--field KEY=` is a usage error; a reference is found with `--refers-to`, whose NAME need not exist, so that references to a missing item can be listed. `--json` prints the JSON document described below instead of names. Listing nothing is not a failure.

### `show NAME` — read

Prints one item: its name, type, exposure and fields, the names that its references hold, marked as references, the names of the items that refer to it, and when it was created and last changed. It never prints the value. `--json` prints the JSON document.

### `check` — read

Prints the store's path, its state and every problem it finds. The state is `absent` when the store does not exist yet, `unlocked` when keystow opened it, and `unavailable` when it does not open or unlock, or when its file is missing while its password is kept, a store that decision 0002 does not make again. An unavailable store is a problem, and its items are then not checked. An open store that has lost its password is a problem too (decision 0002): it is `unlocked`, its loss is named first, and its items are checked. The other problems are a replacement of the recovery key that was cut short ([decision 0006](0006-touch-id-tier.md)), a reference to a missing item, an item past its `expires` date in the user's time zone, an item that this version cannot read, and a `protected` item that this Mac's keys do not open, as far as that shows without a Touch ID dialog ([decision 0006](0006-touch-id-tier.md)). `check` exits with 9 when it finds a problem; an absent store has none. `--json` prints the JSON document.

### `open NAME` — read

Opens the item's `url` in the default browser, through macOS's `open -u`, and prints nothing. Since `url` holds only an `https:` or `http:` URL, and `-u` takes it as a URL even where a file of the same name exists, `open` starts the browser and nothing else. What macOS's `open` itself writes is dropped, since in the interface of [decision 0008](0008-terminal-interface.md) it would land on the screen; a failure exits as before. An item with no `url` fails with 4.

### `set NAME [KEY=TEXT...]` — write

Stores a new item with a value read as [Values in and out](#values-in-and-out) describes, and the fields given.

- Without `--replace`, `set` refuses an existing NAME with exit code 5. With `--replace`, an existing item gets the new value and the fields and exposure given, and keeps the others; a missing one is created.
- `--ref KEY=NAME` and `--exposure EXPOSURE` work as in `edit`. Without `--exposure`, a new item gets the default exposure of its type that decision 0002 gives: `explicit` for `private-key` and `mnemonic-phrase`, and `inject` for any other type or none.
- keystow checks that NAME may be written before it asks for the value. The first write creates the store.
- An item whose exposure is `protected` gets its value sealed, which asks for no Touch ID ([decision 0006](0006-touch-id-tier.md)). A store that cannot seal one, for want of a recovery key or because its keys are another Mac's, exits with 7 before the value is asked for. `set --replace` seals the new value of a `protected` item, or stores it unsealed under another exposure, and opens nothing either way.

### `edit NAME [KEY=TEXT...]` — write

Changes an item's fields and exposure, and never its value. `--ref KEY=NAME` sets a reference, and `--exposure EXPOSURE` sets the exposure to `inject`, `explicit` or `protected`. It needs at least one assignment, `--ref` or `--exposure`; one that changes nothing, such as removing a field the item lacks, still succeeds. An exposure that becomes `protected` seals the value that the item has, which asks for nothing. One that stops being `protected` opens the value and stores it unsealed, after a Touch ID dialog that says so, as decision 0006 has it.

### `mv OLD NEW` — write

Renames the item OLD to NEW. When both end in `/`, it renames every item under the folder OLD, at any depth, to the same name under NEW, and NEW may not lie inside OLD; when only one of them ends in `/`, it is a usage error. Every reference that names a moved item is rewritten to its new name. keystow checks every name before it changes anything: a missing OLD, or a folder with no item, fails with 4, and a NEW name already taken with 5. Declarations, in repositories and in keystow's configuration ([decision 0004](0004-injection.md)), are not rewritten.

### `rm NAME...` — write

Removes the named items. keystow checks every name first: when one is missing, it removes nothing and exits with 4. `rm` takes no folder. It warns about each item left with a reference to a removed one.

### `recover` — write

Makes keys for this Mac in a store whose `protected` values its keys do not open, as [decision 0006](0006-touch-id-tier.md) has it. It asks for the recovery key at the terminal, opens the `protected` values with it, and seals each again to a new pair of keys of this Mac and to the recovery key.

- It names each item that the key does not open, and asks for another key, until every item is open or an empty line says that there is none. When no key opened an item, it then exits with 11 with nothing changed.
- An item that stays closed is left as it is, and so is a damaged one. The others are recovered, and the command exits with 11.
- It needs a terminal, and exits with 1 without one, and prints nothing on standard output. It asks for Touch ID only where an item that no typed key opens is sealed to this Mac's own keys, which it is about to replace.
- It is not refused under `KEYSTOW_NO_REVEAL`: like `restore`, it takes a secret in and prints none.

### `get NAME` — reveal

Writes the value of NAME to standard output, as [Values in and out](#values-in-and-out) describes. `get` reads its command line first, so a usage error exits with 2 and `--help` prints its usage; then, under `KEYSTOW_NO_REVEAL`, it exits with 8 before it opens the store. Reading a `protected` item needs Touch ID, as [decision 0006](0006-touch-id-tier.md) has it: one dialog for the command, and the exit code 3 when the read is not approved or 7 when it cannot be asked for.

### `rekey [--existing]` — reveal

Gives the store a recovery key, as [decision 0006](0006-touch-id-tier.md) has it: a new one, which it shows once on the terminal's alternate screen and has typed back, or with `--existing` one that is typed in.

- On a store that has no keys it also makes the Mac's keys of the Touch ID tier, and it creates the store when there is none. On a store that has a recovery key it replaces it, after one Touch ID dialog when the store holds `protected` items, and says to keep the old key for as long as a backup that was made before.
- It needs a terminal, and exits with 1 without one: a recovery key is never read from standard input or a file, and never written to standard output, to standard error or to a file. It prints nothing on standard output.
- Under `KEYSTOW_NO_REVEAL` it exits with 8 before it opens the store.

### `run VAR=NAME... -- COMMAND [ARGUMENT...]` — reveal

Starts COMMAND with each variable VAR set to the value of the item NAME, whatever the item's exposure, as [decision 0006](0006-touch-id-tier.md) has it. It is how a `protected` item reaches a command that takes it from its environment: however many of them it names, there is one Touch ID dialog.

- VAR is a variable's name as [decision 0004](0004-injection.md) defines one, and is set once. A variable that the environment holds already is set to the item's value.
- Everything from the first VAR on is taken as it is written, so an option after the `--` is COMMAND's.
- COMMAND is found as `execvp` finds one, and keystow replaces itself with it, so its signals and its exit status are its own.
- Where it starts no command it exits as a launch does: with 127 when there is no COMMAND, which shows before anything is read, with 126 when COMMAND cannot be run, and with 125 for whatever else keeps keystow from starting it, such as a missing item, a read that is not approved or `KEYSTOW_NO_REVEAL`. A command line that is not valid exits with 2, as for every command.

### `keystow` with no command — reveal

At a terminal, opens the interface of [decision 0008](0008-terminal-interface.md): when standard input and standard output are both terminals, and `TERM` is set and is not `dumb`. The interface shows names and fields, never a value, makes the changes of `set`, `edit`, `mv` and `rm` through their own code, and copies a value to the clipboard after a touch of Touch ID. It exits with 0 when it is left by a key, and with 1 when it cannot take the terminal. Anywhere else, `keystow` prints its usage on standard output and exits with 0, as `help` does.

### `help [COMMAND]`, `--help`, `--version` — read

Print the usage of keystow or of one command, and keystow's version. `-h` is the same as `--help`, and `COMMAND --help` the same as `help COMMAND`.

### What every command does

- **A store that does not exist yet is empty.** `ls` prints nothing, `check` reports it `absent`, and `show`, `open`, `edit`, `mv`, `rm`, `get` and `backup` exit with 4. Only a command that adds an item creates the store, `set`, `import` and `restore`, the interface when it stores an item, and `rekey` and `recover`, which give a store its keys. A store whose file is missing while its password is kept reads as empty too, but `check` reports it `unavailable`, and none of them makes it again.
- **A store that has lost its password takes no new value**, since nothing opens it after the next logout (decision 0002). `set`, `import`, `restore`, `rekey` and `recover` then exit with 7 before they change anything, and name `keystow backup`, which still reads every item. They ask for no value, no touch and no recovery key first; `restore` has read its file by then, and asked for the passphrase that opens it. The interface opens no form for a new item or a new value. Everything else works as before. A launch asks the login keychain for nothing more, and neither does any other command but `check`.
- **An item this version cannot read**, written by a later keystow in a later format, is listed by `ls` under its name and passes no option but FOLDER. `show` prints its name and marks it unreadable, `check` reports it, and `rm` removes it. `get`, `open`, `edit`, `set --replace`, `mv` and `backup`, and `import` and `restore` with `--replace`, refuse it with exit code 7 before they change anything, and a `mv` warns that it could not rewrite the references such items hold. `rekey` and `recover` refuse a store that holds one, since they cannot tell whether such an item is `protected`.
- **An item that changed meanwhile is left as it is.** A command may wait between the moment it reads an item and the moment it writes it: for a value, or for Touch ID. Right before it writes, it reads the item again. When the item is gone, or its exposure or its fields are not the ones that the command read at first, the command leaves it as it is, says so and exits with 1. So does an `edit` that writes the value back, sealed or opened, when the item holds another value by then, and a `set --replace` that found no item at first, when there is one by then. A new value takes the place of whatever value the item holds, so for `set --replace` a value that changed meanwhile is no reason to stop. The second read and the write are two calls of the Keychain, one right after the other, and keystow takes no lock.
- **Writes are read back.** `set` and `edit` change one item in one keychain call. `mv`, `rm`, `import` and `restore` check every name first, then change one item at a time; when a keychain error stops them partway, they exit with 1 and list on standard error the items they already changed. `rekey` and `recover` seal one `protected` value at a time the same way. A write that does not read back as written exits with 1 and names the item.

## Names, fields and references on the command line

- **Names.** An item's name is a path of parts separated by `/`, as [decision 0002](0002-keychain-storage.md) defines, with no `/` at either end and no empty part. A folder is written the same way and ends in `/`, such as `acme/web/`. A name may be both an item and a folder: `aws/prod` and `aws/prod/ACCESS_KEY` can both exist. An argument after `--` is never read as an option, so a name that starts with `-` is written after it, as in `keystow show -- -draft`.
- **Fields.** `KEY=TEXT` sets the field KEY to TEXT, `KEY=` removes the field KEY, and `--ref KEY=NAME` sets it to a reference to NAME. The removal works for a field of either kind. The first `=` ends KEY, and a KEY given twice in one command is a usage error. TEXT may not start with `=`: a base64 value passed by mistake, such as `dGVzdA==`, would otherwise become a field that every listing shows, so it is refused without being repeated.
- **Field names.** KEY is a well-known field of decision 0002 or a free-form field: letters, digits, `_` and `-`, starting with a letter. `value` and `exposure` are refused as field names: `value=` would put a secret on the command line and in every listing, and the exposure is set with `--exposure`. A free-form name that differs from one of these, or from a well-known field, only in case is refused too, so `VALUE=` and `Type=` fail instead of making a new field.
- **Field contents.** TEXT is one line with no control characters, no line or paragraph separators, and no characters that change the direction of text, which could make a listing read as something it is not. keystow checks the well-known fields: `type` is one of the types of decision 0002, `url` an absolute `https:` or `http:` URL, and `expires` a date written `YYYY-MM-DD`.
- **References to missing items.** A reference to an item that does not exist yet is written, with a warning.

A field may be written on the command line because fields never hold a secret (decision 0002). A value may not.

## Values in and out

- **From standard input.** When standard input is not a terminal, `set` reads it to its end. When the only newline in it is its last character, that newline is removed, so `echo "$TOKEN" | keystow set …` stores the token alone. Any other input is stored as given, so a PEM key or a JSON document keeps every line and its final newline.
- **From a prompt.** When standard input is a terminal, `set` asks once, through a prompt that does not echo, and reads one line, however long it is. The prompt is written to the terminal, not to standard output, and the end of the line is not part of the value.
  - keystow edits the line itself, with the keys that the terminal is set to: Backspace takes off the last character, Control-W the last word and Control-U the whole line. A line that the terminal edits holds at most 1,024 bytes on macOS, which drops the rest and the Return after it, so a long value would be stored in part, as if it were whole.
  - A line that holds any other control character but a tab, as an arrow key adds one, is refused with exit code 6, since nothing shows that it is there. A value that is to hold one comes on standard input.
  - Input that comes after that line, as when a value with several lines is pasted, is discarded, so the shell never runs it, and the value is refused with exit code 6: a value with several lines comes on standard input. A terminal may send a paste in pieces, so keystow goes on discarding until nothing has come for 200 ms.
  - When keystow cannot turn echo off, it does not ask, and exits with 1.
  - A prompt closed with no input (Control-D) cancels with exit code 3. Control-C, Control-\, a hangup or a termination restores the terminal and ends keystow by the signal, so the shell sees 130 for Control-C. Control-Z takes back what was typed before it, and stops keystow only once the prompt is done, so the terminal is never left without echo.
- **Values refused.** A value that is empty, holds a NUL character or is not UTF-8 is refused with exit code 6.
- **`get`'s output.** `get` writes the value as it is stored. It adds a newline only when standard output is a terminal and the value does not end with one.

## Exit codes

| Code       | Meaning                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                           |
| ---------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| 0          | Success.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                          |
| 1          | A failure no other code covers, such as a keychain error keystow does not expect, a write that does not read back as written, a result that cannot be written to standard output, a prompt that cannot turn echo off, a configuration or declaration that cannot be read ([decision 0004](0004-injection.md)), a file that `import`, `backup` or `restore` cannot read or write ([decision 0005](0005-import-and-backups.md)), a recovery key that cannot be shown or typed where `rekey` or `recover` runs, an item that changed while the command waited, a store that changed while `rekey` ran ([decision 0006](0006-touch-id-tier.md)), or a terminal that the interface cannot take ([decision 0008](0008-terminal-interface.md)).                                                                                                                                                                                          |
| 2          | Usage: an unknown command or option, a missing or extra argument, an option before the command name, or a name, folder, field or option value that breaks the rules above.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                        |
| 3          | Cancelled: a prompt closed with no input, or a Touch ID dialog that was cancelled, had no answer in time, met no finger that Touch ID knows or was taken away by macOS ([decision 0006](0006-touch-id-tier.md)).                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                  |
| 4          | Not found: a named item does not exist, the folder that `mv` names holds no item, the item that `open` names has no `url`, `allow` finds no declaration to allow, `export` is asked for a variant that the declaration lacks or whose name cannot be a variant's, the file that `import` or `restore` names does not exist, or `backup` finds no item in the store.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                               |
| 5          | Already exists: `set`, `import` or `restore` without `--replace` would write an existing item, a name `mv` would write is taken, or the file that `backup` would write exists.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                    |
| 6          | Value refused: the value is empty, holds a NUL character or is not UTF-8, or a prompt received more than one line, or a control character other than a tab. A backup's passphrase is refused the same way, and when it is not repeated the same, and `import` exits with 6 when it left a line out. A recovery key that is not typed back as it was shown, or that is typed in and is none, exits with 6 after three tries ([decision 0006](0006-touch-id-tier.md)).                                                                                                                                                                                                                                                                                                                                                                                                                                                              |
| 7          | Store unavailable: the store's file does not open or unlock, for example because its password is missing from the login keychain, or an item the command must read or change is in a format this version cannot read. `check` reports it instead. A command that would store a value in an open store that has lost its password, or give it keys, exits with 7 as well ([decision 0002](0002-keychain-storage.md)). A `protected` item that cannot be opened where the command runs exits with 7 too: Touch ID is not available, or the Mac's keys do not open it. So does a value that cannot be protected there: the store has no recovery key yet, or its keys are another Mac's ([decision 0006](0006-touch-id-tier.md)). And so do a backup whose `protected` items are sealed to another recovery key than the store's, and a `protected` item that no backup could restore ([decision 0005](0005-import-and-backups.md)). |
| 8          | Refused: `get`, `export`, `backup`, `rekey` or `allow` while `KEYSTOW_NO_REVEAL` is set and not empty, or `export` asked, inside a launch, for a variant other than the launch's.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                 |
| 9          | `check` found a problem.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                          |
| 10         | Required variable missing: `export` could not supply a variable that a declaration lists in `required`, and printed nothing.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                      |
| 11         | Not opened: the passphrase does not open the backup that `restore` was given ([decision 0005](0005-import-and-backups.md)), or `recover` left a `protected` item as it was, because no recovery key that was typed opens it or because it is damaged ([decision 0006](0006-touch-id-tier.md)).                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                    |
| 125 to 127 | A launch of a wrapped command, and `run`: 125 when keystow refuses or fails, 126 when the command cannot be run, and 127 when there is none ([decision 0004](0004-injection.md)). Otherwise both exit with the started process's status, as POSIX `env` and GNU `timeout` do.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                     |

A code keeps its meaning once released; a new condition gets a new code.

## JSON

`ls`, `show` and `check` take `--json` and then print one JSON document whose `format` is `1`:

```json
{
  "format": 1,
  "items": [
    {
      "name": "acme/web/TOKEN",
      "exposure": "inject",
      "fields": { "type": "token", "expires": "2027-03-31", "account": { "ref": "me/work-email" } },
      "created": "2026-12-09T06:38:10Z",
      "modified": "2026-12-09T06:38:10Z"
    }
  ]
}
```

- **An item** has its `name`, its `exposure`, its `fields`, and the dates it was `created` and last `modified`, in UTC as RFC 3339. `fields` holds the fields as decision 0002 stores them: a text as a string, a reference as `{"ref": "<name>"}`, and a field the item lacks is left out. An item that this version cannot read has only its `name` and `"readable": false`.
- **`ls`** prints `{"format": 1, "items": [...]}`, in the order of its names.
- **`show`** prints `{"format": 1, "item": {...}}`, whose item also has `referred_by`: the names of the items that refer to it.
- **`check`** prints `{"format": 1, "store": {"path": "...", "state": "unlocked"}, "problems": [...]}`, with the `state` `absent`, `unlocked` or `unavailable`. Each problem has a `kind`, and a problem about an item names it in `item`:
  - `store-unavailable`;
  - `password-lost`, for an open store that has lost its password;
  - `rekey-unfinished`, for a replacement of the recovery key that was cut short;
  - `missing-reference`, with the `field` and the `target` it names;
  - `expired`, with the `expires` date;
  - `unreadable`;
  - `unopenable`, for a `protected` item that this Mac's keys do not open.
- **A backup's document** is `ls`'s with each item's `value` added, or for a `protected` item its `sealed` value, and with the store's record of its keys under `protection`. `backup` writes it to a file, encrypted unless plaintext is asked for, and never prints it ([decision 0005](0005-import-and-backups.md)).
- **A command that fails prints no document**, except `check`, which prints its document when it exits with 9. The exit code and the message on standard error say why.
- **Format 1 only gains keys**: none is removed or renamed, and none changes its meaning or its type. A reader ignores the keys it does not know, and allows for values it does not know in `kind`, `type` and `exposure`, which a later version may add within format 1. A change that breaks this makes format 2, which keystow prints only when asked for it.

## Context

keystow's commands are run by people, by scripts and by coding agents. An agent runs commands through a harness that allows each one, asks about it or refuses it, by rules that the user writes. Whatever a command prints becomes part of the agent's transcript. A script needs to tell failures apart without reading messages, and to read listings in a form that does not change under it.

## Why the kind follows from the name

- Harnesses match a command by its text or its leading arguments. Claude Code and opencode match the text with `*` wildcards, Codex matches a prefix of the arguments, and Gemini CLI and Cursor match a prefix of the text ([Claude Code](https://code.claude.com/docs/en/permissions), [Codex](https://learn.chatgpt.com/docs/config-file/config-advanced), [opencode](https://opencode.ai/docs/permissions), [Gemini CLI](https://geminicli.com/docs/reference/policy-engine/), [Cursor](https://cursor.com/docs/reference/permissions)).
- A rule written for a subcommand misses the same command written with an option before the subcommand, with a full path or inside `sh -c`, and Claude Code's documentation warns that such a rule is not a security boundary. A deny rule therefore fails open on a form its author did not foresee. An allow rule fails safe: in a harness that asks before running what no rule allows, a command the rule does not match is asked about.
- So the rules that matter are allow rules for the read commands. They work only when a read command can never print a value, whatever options follow its name. Several secrets CLIs reveal a value through an option of a command that otherwise conceals it, such as `op item get --reveal`, `security find-generic-password -w` and gopass `--unsafe` ([op item](https://developer.1password.com/docs/cli/reference/management-commands/item/), [security](https://keith.github.io/xcode-man-pages/security.1.html), [gopass](https://man.archlinux.org/man/gopass.1.en)). With such a command, `show` could not be allowed by name.
- One name per command keeps each rule to one line, and refusing options before the command name closes one of the forms that a deny rule on `keystow get` would miss.

## Why `KEYSTOW_NO_REVEAL`

keystow reads the variable itself, so it holds where a harness's rules do not: behind a full path, inside `sh -c`, in a script that an agent runs, and in a `get` nested in an allowed command. `keystow show "$(keystow get X)"` passes a rule that allows `keystow show` by its text, and the not-found message would then print the value.

Claude Code sets a variable for an agent's commands with its `env` setting, Codex with `shell_environment_policy.set` and opencode with a plugin hook. Gemini CLI and Cursor document no such setting, so the variable is exported before they start ([Claude Code settings](https://code.claude.com/docs/en/settings-reference), [opencode plugins](https://opencode.ai/docs/build/plugins/effect/), [Gemini CLI shell](https://geminicli.com/docs/tools/shell/), [Cursor sandbox](https://cursor.com/docs/reference/sandbox)). Codex and Gemini CLI can also drop inherited variables whose names contain `KEY`, as `KEYSTOW_NO_REVEAL`'s does. Both filters are off by default, and Codex keeps a value its own `set` adds. The variable is a second guard, behind the harness's rules.

## Why these commands

- **`get` alone reveals.** It is the verb that `bw get`, `keyring get`, `vault kv get` and `doppler secrets get` use for reading a value. `ls`, `mv` and `rm` follow `pass` and gopass, which name secrets by paths as keystow does.
- **`show` never prints a value**, unlike `pass show` and `gopass show`. Someone who expects a value from it gets the item's fields, which is the safe way round for a mix-up.
- **`mv`** exists because references hold names: renaming an item by hand would leave the references that name it pointing at nothing.
- **`check`** gathers the missing references and the expired items that decision 0002 promises to report, in a form an automation can act on.
- **`open`** opens the page that issues or manages a secret, which decision 0002 gives as a reason for the well-known `url`, so rotating a value starts from one command.

## Why `set` creates only

A keychain item keeps no earlier value, so a value overwritten by mistake is gone. Refusing an existing name stops such an overwrite, for example by a setup step run twice; rotating a value takes `--replace`. `security add-generic-password` refuses an existing item unless given `-U`, `pass insert` asks before overwriting unless given `--force`, and Vault writes only a new key with `-cas=0` ([pass](https://man.archlinux.org/man/pass.1.en), [vault kv put](https://developer.hashicorp.com/vault/docs/commands/kv/put)).

## Why `key=text` and `--ref`

Writing a field as `key=text` is short and matches how 1Password and Vault take fields. A reference written as `key=@name` could not be told from text that starts with `@`, such as a handle in `account`, so references take an option of their own. An empty assignment is the one way to remove a field, whichever kind it holds.

## Why fixed exit codes

A script has to tell a missing item from a locked store without parsing messages, which may change. Few secrets CLIs document their exit codes: gopass keeps a fixed table of small numbers, one per condition, and Vault uses 0, 1 and 2 ([gopass](https://github.com/gopasspw/gopass/blob/v1.17.7/internal/action/exit/errors.go), [Vault](https://developer.hashicorp.com/vault/docs/commands)). keystow keeps a fixed table as gopass does, with numbers of its own. 2 for usage is what gopass and many Unix tools use, though Swift ArgumentParser exits with 64, its `EX_USAGE`, unless told otherwise ([Platform.swift](https://github.com/apple/swift-argument-parser/blob/56a2bc5f22e05cce8d3dfddda6112bd7aca01141/Sources/ArgumentParser/Utilities/Platform.swift#L154-L163)). 125 to 127 stay free because a launcher returns its child's status, and POSIX `env` and GNU `timeout` use those codes for their own failures ([env](https://pubs.opengroup.org/onlinepubs/9699919799/utilities/env.html), [timeout](https://www.gnu.org/software/coreutils/manual/html_node/timeout-invocation.html)).

## Why a format number in the JSON

None of the secrets CLIs reviewed versions its JSON, so a reader cannot tell which shape it was given. Homebrew does version its JSON: it adds fields within a version and makes a new version for a breaking change ([Homebrew](https://docs.brew.sh/Querying-Brew)). keystow puts the number in the document, so that a reader can check it, and keeps format 1 for as long as it only gains keys.

## Alternatives turned down

- **Reveal commands under a shared prefix**, such as `keystow value get`: it would shorten deny rules, which are the weak side, and lengthen every `get`.
- **An option that reveals a value**, such as `show --reveal`: `show` could no longer be allowed by name.
- **Aliases and abbreviations**, such as `list` for `ls`: each is one more rule for every harness to carry.
- **Options before the command name**, such as a global `--verbose`: a deny rule on `keystow get` would miss `keystow --verbose get`.
- **`set` replacing an existing item by default**: an overwritten value cannot be recovered.
- **`key=@name` for references**: ambiguous with text that starts with `@`.
- **Options for every field**, such as `--field key=text` and `--unset key`: longer, for no gain in clarity.
- **The codes of `sysexits.h`**: FreeBSD calls them deprecated and not portable ([sysexits](https://man.freebsd.org/cgi/man.cgi?query=sysexits&sektion=3)), and they name mail-delivery conditions rather than a missing item or a cancelled prompt.
- **Only 0, 1 and 2**: a script would parse messages to tell a missing item from a locked store.
- **Unversioned JSON**: a reader could not tell a new shape from the old one.
- **Removing every trailing newline from standard input, or none**: the first would change files that end with a newline, such as PEM keys, and the second would keep a newline at the end of every token that `echo` pipes in.

## Where a value goes after `get`

keystow writes the value nowhere but standard output: not to a log, a file or a message. A shell's history keeps the command, and so only the name. Where the output goes decides the rest:

- **A coding agent's command**: the output becomes part of the agent's transcript, which is sent to the model's provider and kept with the session. This is why harnesses refuse `get` and set `KEYSTOW_NO_REVEAL`.
- **A terminal**: the value stays in the scrollback, and some terminals save window contents to restore them later.
- **A file**, as in `keystow get … > file`: the value is on disk, in backups of it, and in a repository if the file is committed.
- **The clipboard**, as in `keystow get … | pbcopy`: other applications can read it, and clipboard managers may keep it in their history.
- **A variable**, as in `export TOKEN="$(keystow get …)"`: every process the shell starts afterwards receives it.
- **An argument of another command**, as in `tool --token "$(keystow get …)"`: other processes of the user can see the argument while the command runs, and `set -x` prints it to standard error. Standard input, as in `keystow get … | tool --token-stdin`, or injection ([#12](https://github.com/craftsamo/keystow/issues/12)) avoids both.

## Consequences

- The exit codes and JSON format 1 are a contract from the first release: a code keeps its meaning, and format 1 only gains keys.
- Launches and `export` are reveals, and [decision 0004](0004-injection.md) has them withhold every secret under `KEYSTOW_NO_REVEAL`. A Touch ID dialog comes from `get` and `run`, from `edit` when it takes an item's protection off, from `rekey` when it replaces a recovery key and from `recover` for an item that this Mac's own keys may open and no typed key does ([decision 0006](0006-touch-id-tier.md)), and from every copy of a value in the interface ([decision 0008](0008-terminal-interface.md)).
- No command takes the store's path, which decision 0002 lets the user change; [decision 0004](0004-injection.md) puts it in keystow's configuration.
- The implementation maps Swift ArgumentParser's usage error to exit code 2, and refuses options before the command name.
