# keystow

Developer secrets on macOS: a keychain of keystow's own, declared secrets injected into the commands you launch, and a Touch ID tier for the keys that matter most.

- **A secret has a name.** An item such as `acme/dev/DATABASE_URL` lives in a keychain file of keystow's own, with a type, a description and other fields beside it. Listings show names and fields, and never a value.
- **A command receives what is declared for it.** A repository declares what the commands launched in it receive, and a command what it needs everywhere. keystow starts the commands you wrap with those variables set, and nothing is typed or copied.
- **A few secrets sit behind Touch ID.** A protected item is stored sealed. It opens after a touch at that moment, or with a recovery key that only you keep.
- **Coding agents work with names.** Each command reads names, writes, or reveals a value, and which of the three follows from its name alone, so a harness can allow the first, ask about the second and refuse the third.

keystow is one command-line program, with no service and no account behind it. The [decisions](docs/decisions) record why it is built as it is.

## What it needs

- macOS 26 or later. keystow is tested on Apple silicon.
- [Homebrew](https://brew.sh), and the Command Line Tools for Xcode or Xcode itself, since Homebrew builds keystow from source on your Mac.
- Touch ID with a finger enrolled, for the Touch ID tier alone.

## Installing

```sh
brew install craftsamo/tap/keystow
```

The full name installs from keystow's tap and trusts that one formula. Nothing else is installed with it, and the build took 18 seconds where it was measured. A later release is another build: `brew upgrade craftsamo/tap/keystow`.

## Walkthrough

Every name here begins with `demo/`, and every value is made up. `~` in what a command prints stands for your home directory, and `…` for what differs from run to run.

### A first secret

Store a secret under a name. keystow asks for its value at a prompt that does not echo; here the value is `not-a-real-token`.

<!-- types: not-a-real-token -->

```console
$ keystow set demo/API_TOKEN type=token description="A token for this walkthrough"
Value for demo/API_TOKEN:
```

The first secret creates the store, a keychain file of keystow's own. keystow makes up its password and keeps it in your login keychain, so the store unlocks by itself once you are logged in.

A name is a path, and `demo/` is a folder. A listing shows names and what is known of an item, and never its value:

```console
$ keystow ls
demo/API_TOKEN
$ keystow show demo/API_TOKEN
name: demo/API_TOKEN
exposure: inject
description: A token for this walkthrough
type: token
created: …
modified: …
$ keystow check
store: ~/Library/Application Support/keystow/keystow.keychain-db (unlocked)
no problems found
```

Only a read that you ask for prints a value:

```console
$ keystow get demo/API_TOKEN
not-a-real-token
```

### A command that receives it

keystow wraps no command until you name it. Its configuration is `~/.config/keystow/config.toml`, and an entry there wraps a command and says what it receives:

<!-- file: ~/.config/keystow/config.toml -->

```toml
[commands.printenv]

[commands.printenv.secrets]
API_TOKEN = "demo/API_TOKEN"
```

`printenv` stands here for a command of yours that takes a token from its environment. `keystow link` makes a link for each entry in `~/.local/share/keystow/shims`, and that directory goes first in `PATH`, which your shell's profile should say as well:

```console
$ export PATH="$HOME/.local/share/keystow/shims:$PATH"
$ keystow link
keystow: linked printenv
$ printenv API_TOKEN
not-a-real-token
```

The `printenv` that ran is the real one. keystow started it with `API_TOKEN` added to its environment, and passed its arguments on as they were.

A version manager such as pyenv, rbenv, asdf, aqua or mise has a directory of its own in `PATH`. keystow's goes before it, so in the profile the line above comes after those that set up the version manager. A command that both know is then started by keystow and picked by the version manager, and where that has no version of it, the next one in `PATH` runs.

### A repository that declares its secrets

A repository says in a `keystow.toml` at its root what the commands launched in it receive.

```console
$ mkdir ~/keystow-demo
$ cd ~/keystow-demo
$ git init --quiet
```

It gets two secrets of its own, a connection string for development and one for production. Their values here are `postgres://dev.example/app` and `postgres://prod.example/app`.

<!-- types: postgres://dev.example/app -->

```console
$ keystow set demo/dev/DATABASE_URL type=connection
Value for demo/dev/DATABASE_URL:
```

<!-- types: postgres://prod.example/app -->

```console
$ keystow set demo/prod/DATABASE_URL type=connection
Value for demo/prod/DATABASE_URL:
```

The declaration is `~/keystow-demo/keystow.toml`:

<!-- file: ~/keystow-demo/keystow.toml -->

```toml
[secrets]
DATABASE_URL = "demo/dev/DATABASE_URL"

[settings]
LOG_LEVEL = "debug"

[variants.production.secrets]
DATABASE_URL = "demo/prod/DATABASE_URL"
```

A declaration is a file that other people may write, so it does nothing until you allow it, and nothing again after it changes:

```console
$ keystow export
keystow: ~/keystow-demo/keystow.toml is not allowed, so it is left out; run keystow allow to allow it
$ keystow allow
keystow: ~/keystow-demo/keystow.toml maps:
  secret DATABASE_URL: demo/dev/DATABASE_URL
  setting LOG_LEVEL: "debug"
  variant production:
    secret DATABASE_URL: demo/prod/DATABASE_URL
keystow: allowed ~/keystow-demo/keystow.toml
```

From here on a wrapped command that is launched in the repository receives what the repository declares, beside what its own entry gives it:

```console
$ printenv DATABASE_URL
postgres://dev.example/app
$ printenv LOG_LEVEL
debug
```

A variant is asked for with `KEYSTOW_VARIANT` and in no other way, so production is never reached by accident:

```console
$ KEYSTOW_VARIANT=production printenv DATABASE_URL
keystow: variant production
postgres://prod.example/app
```

`keystow export` prints the same variables for a script that loads them itself, as in `eval "$(keystow export)"`:

```console
$ keystow export
export DATABASE_URL='postgres://dev.example/app'
export LOG_LEVEL='debug'
```

### Tidying up

```console
$ cd ~
$ keystow rm demo/API_TOKEN demo/dev/DATABASE_URL demo/prod/DATABASE_URL
$ rm -r ~/keystow-demo ~/.config/keystow/config.toml
$ keystow link
keystow: removed printenv
```

[`research/walkthrough`](research/walkthrough) runs this walkthrough as it is written here, and holds what each command prints to what is shown. CI runs it against the keystow that the formula installs, on a runner that never had keystow.

## Items

- **Names.** A name is a path of parts separated by `/`. A part holds letters, digits, `.`, `_` and `-`, and case matters. A folder is written with a final `/`, as in `acme/web/`.
- **Values.** A value is text, of one line or of many. `set` asks for it at a prompt when it runs at a terminal, and reads standard input otherwise, so `pbpaste | keystow set acme/API_KEY` stores what the clipboard holds and a file comes in with `<`. No command takes a value as an argument.
- **Fields** say what a secret is, and are shown in listings, so they never hold a secret: `description`, `type`, `url` for the page that issues the secret, `account`, `expires` as `YYYY-MM-DD`, and any other name you give. `KEY=TEXT` sets one, `KEY=` removes it, and `--ref KEY=NAME` makes it a reference to another item.
- **Types**: `api-key`, `token`, `password`, `connection`, `private-key`, `mnemonic-phrase` and `identifier`, for a value that is private but not secret.
- **Exposure** says who may receive an item. `inject`: a launch may. `explicit`: only a read that names it. `protected`: only after Touch ID. A new item is `explicit` when its type is `private-key` or `mnemonic-phrase`, and `inject` otherwise; `--exposure` sets another.

| Command                         | What it does                                                                             |
| ------------------------------- | ---------------------------------------------------------------------------------------- |
| `keystow`                       | at a terminal, opens [the interface](#the-interface); anywhere else, prints the usage    |
| `keystow ls [FOLDER]`           | prints the names, one per line; `--type`, `--exposure`, `--field` and more filter them   |
| `keystow show NAME`             | prints an item's fields, what it refers to and what refers to it                         |
| `keystow check`                 | says where the store is, and reports what is wrong: a missing reference, an expired item |
| `keystow open NAME`             | opens the item's `url` in the browser                                                    |
| `keystow set NAME [KEY=TEXT…]`  | stores a new item; `--replace` gives an existing one a new value                         |
| `keystow edit NAME [KEY=TEXT…]` | changes fields and exposure, and never the value                                         |
| `keystow mv OLD NEW`            | renames an item, or a folder when both end in `/`, and rewrites the references           |
| `keystow rm NAME…`              | removes items                                                                            |
| `keystow get NAME`              | writes the value to standard output                                                      |

`ls`, `show` and `check` take `--json`, and `keystow help COMMAND` has every option. [Decision 0003](docs/decisions/0003-commands.md) has the commands in full, with what each exit code means.

## The interface

`keystow` alone, at a terminal, opens an interface on the whole screen: the items as a tree of folders beside the selected item's fields, the items that refer to it, and what `check` finds.

| Key      | What it does                                                                                         |
| -------- | ---------------------------------------------------------------------------------------------------- |
| `/`      | narrows the tree to the items whose names hold the text typed                                        |
| `n`, `v` | stores a new item, or gives the item a new value, typed or pasted into a field that shows none of it |
| `e`      | changes the item's fields, references and exposure                                                   |
| `m`, `d` | moves the item or a folder, or removes the item after it names what refers to it                     |
| `y`      | copies the item's value to the clipboard, after a touch                                              |
| `o`, `c` | opens the item's `url`, or lists the problems                                                        |
| `?`, `q` | lists every key, or leaves                                                                           |

- **Each change is the command's.** The interface runs the code of `set`, `edit`, `mv` and `rm`, with their checks and their warnings, and reads the store again afterwards. Taking an item out of protection asks for a touch, as `edit` does.
- **A value never shows.** It is typed or pasted into a field that shows neither its characters nor its length, and the interface leaves no screen that holds one. A value of several lines comes on standard input, through `keystow set`.
- **A copy takes a touch, each time**, whatever the item's exposure, and nothing is copied where Touch ID is out of reach. The value goes on the clipboard for this Mac only, marked so that a clipboard history that honors the marks leaves it out, and keystow clears it 30 seconds later, or when the interface is left or stopped, unless something else was copied since.
- **Anywhere else**, with a pipe or a file for standard input or output, or with `TERM` unset or `dumb`, `keystow` prints its usage as before, and so do scripts and the commands that an agent runs.

[Decision 0008](docs/decisions/0008-terminal-interface.md) has all of it, with what the clipboard did where it was measured.

## Wrapped commands

The configuration names the commands that keystow wraps and what each receives wherever it runs:

```toml
[commands.terraform]
folders = ["acme/aws/"]

[commands.gh]
repository = false

[commands.gh.secrets]
GH_TOKEN = "github/TOKEN"
```

- **`folders`** gives a command every item directly inside a folder, each under the last part of its name, so `acme/aws/AWS_ACCESS_KEY_ID` becomes `AWS_ACCESS_KEY_ID`. **`[secrets]`** maps one variable to one item, **`[settings]`** a variable to a value that is no secret, and **`required`** lists the variables without which the command is not started.
- **`repository = false`** keeps the declarations of repositories from a command. It suits a command that works on no project itself and starts others in many: a coding agent, an editor, a terminal multiplexer. A wrapped command that is started inside it is launched as from a shell.
- **After a change**, `keystow link` makes the links that are missing and removes those that no entry names.

What a launch does:

- **It adds variables, and leaves what is set.** A variable that the environment already holds is left as it is, and so is one that `.env` or `.env.local` names in the repository, and its item is not read. The one exception is what a command with `repository = false` passed: where a repository declares that variable, a launch inside the command sets the repository's value in its place.
- **It receives only items whose exposure is `inject`**, and only those that a declaration names.
- **It starts the command with what it can supply**, and names the rest on standard error. Only a `required` variable that is missing keeps the command from starting, with exit code 125.
- **It then replaces itself with the real command**, whose signals and exit status are its own.

[Decision 0004](docs/decisions/0004-injection.md) has all of it, with what a launch costs: about 7 ms when it has nothing to pass, and 22 to 26 ms for twenty items.

## Declarations and variants

A repository's `keystow.toml` has the same keys as a command's entry: `folders`, `required`, `[secrets]` and `[settings]`. Where both give one variable, the repository's wins.

- **`keystow allow`** shows what the declaration maps and records it as allowed. The record lies outside the repository and names the file's content, so a checkout or a pull that changes the declaration allows nothing. An approval is of what the declaration maps, and not of the code beside it, so it holds in every worktree of the repository: once a content is allowed, it is allowed in the main worktree and in each linked one, those made later included.
- **`[variants.<name>]`** holds the same keys, laid over the rest when `KEYSTOW_VARIANT` names it. A launch says on standard error which variant it applied, and a launch inside it keeps to that variant. A command with `repository = false` holds nothing to a variant: a launch inside it takes the one that is asked for.
- **`keystow export`** prints what a launch in the directory would receive from the repository, as `export NAME='value'` lines or with `--json`.

## Secrets behind Touch ID

Some secrets must never be read without you: a signing key, a recovery phrase, a production credential that nothing automated needs. Their exposure is `protected`.

A store takes protected items once it has a recovery key:

```sh
keystow rekey
```

It shows the key once, on a screen of the terminal that leaves no scrollback, and has you type it back. Write it down where the Mac is not: keystow keeps no copy, and whoever holds it opens every protected value. Then:

```sh
keystow set acme/SIGNING_KEY type=private-key --exposure protected
keystow get acme/SIGNING_KEY
keystow run SIGNING_KEY=acme/SIGNING_KEY -- ./release.sh
```

- **`set` asks for no touch.** The value is sealed to two keys that the Secure Enclave of your Mac holds and to the recovery key, and the store keeps the sealed value. `keystow edit NAME --exposure protected` seals a value that is stored already.
- **`get` asks for one**, in a dialog that names the item, and waits for 60 seconds. A read that is not approved exits with 3, and one that cannot be asked for with 7, with no dialog.
- **`run` starts a command with the items it names**, after one dialog however many of them are protected. No launch of a wrapped command and no `export` ever passes a protected item.
- **Anyone else gets the sealed value**: `security`, a copy of the store's file, a backup and a process that reads the keychain all do.

The Mac's keys work only with the fingers that were enrolled when they were made, and no password stands in for a finger. So a finger added or removed, and a new Mac, lead to recovery:

```sh
keystow recover
```

It asks for the recovery key, makes keys for this Mac and seals every protected value to them. Where a key does not open every item it asks for another, and it leaves as it is what no key opens. `keystow rekey` on a store that has a key replaces it, which takes a touch once the store holds protected items. Keep the old key for as long as a backup that was made before, and both keys for as long as `keystow check` reports that the replacement was cut short or that a protected item does not open. Without keystow, the [`age`](https://age-encryption.org) program opens a sealed value with the recovery key.

[Decision 0006](docs/decisions/0006-touch-id-tier.md) has the format, what a touch approves and what was measured.

## Imports and backups

```sh
keystow import .env acme/dev/
keystow backup ~/keystow-backup.age
keystow restore ~/keystow-backup.age
```

- **`import`** stores the variables of a dotenv file as the items of a folder. It takes a line only when the common readers of dotenv read it alike, and names every line that it left out.
- **`backup`** writes every item with its value to a new file, encrypted to a passphrase that it asks for. The file is in the age format, so `age` opens it too. `--plaintext` writes the JSON document as it is.
- **`restore`** stores the items of a backup. A name that is taken stops it before it writes anything, unless `--replace` is given.
- **A protected item stays sealed** in a backup, whose passphrase opens none. On the Mac that made the backup it reads with a touch again, and on another Mac after `keystow recover`.
- **Keep a backup, and a copy of it off this Mac.** Only your login keychain keeps the store's password. When your login password was reset and the old one is not known, macOS puts a new login keychain in its place, and after the next logout nothing opens the store. Until then `keystow check` reports it, no new value is stored, and `keystow backup` still writes every item. Move the store's file away after that, and `keystow restore` makes a new store.

[Decision 0005](docs/decisions/0005-import-and-backups.md) has the lines that `import` takes and the document of a backup.

## Coding agents

| Kind   | What it does                                                                             | Commands                                                                                                        |
| ------ | ---------------------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------- |
| read   | prints names and fields, never a value                                                   | `ls`, `show`, `check`, `open`, `help`                                                                           |
| write  | stores, changes or removes, and never prints a value                                     | `set`, `edit`, `mv`, `rm`, `link`, `allow`, `import`, `restore`, `recover`                                      |
| reveal | prints a value, writes values to a file, hands them to a process or shows a recovery key | `get`, `export`, `backup`, `rekey`, `run`, every launch of a wrapped command, and `keystow` alone at a terminal |

No option moves a command to another kind, and each command has one name. A harness that runs commands for an agent can therefore allow the first kind by name, ask about the second and refuse the third. `keystow` alone copies values at a terminal and prints its usage elsewhere, so a harness that gives its commands a terminal allows `keystow help` for the usage, and not `keystow` alone.

`KEYSTOW_NO_REVEAL`, set to anything, turns the reveals off for whatever runs under it: `get`, `export`, `backup`, `rekey` and `allow` exit with 8, `run` starts nothing, a launch passes settings and no secret, and the interface copies nothing. It guards against a mistake, not against a process that unsets it.

## What keystow protects, and what it does not

- **An unprotected item is readable by every process that runs as you** while the store is unlocked, which it is from keystow's first use after login until logout: through keystow, through `security` or through the Keychain APIs. macOS allows that, and keystow does not pretend otherwise. What it adds there is order: no value in a command line, a log or a listing, a launch that receives only what is declared and allowed, and a variant only when it is asked for.
- **A protected item opens only after a touch at that moment.** What any process reads of it is the sealed value, and the login password opens nothing. A touch approves a process and not a value, so a dialog that comes when you asked for nothing is one to cancel.
- **Whoever holds the recovery key and a sealed value opens it**, on any machine and with no finger.
- **A locked store protects the file**: in a copy, in a backup of the disk, and while you are logged out. Other users of the Mac cannot read your items.
- **A copied value is on the clipboard** for up to 30 seconds, where every process that runs as you can read it. Its marks ask clipboard managers to leave it out of their history, and one that ignores them keeps it; where it was measured, the clipboard history of Spotlight left a marked value out, and an iPhone nearby did not receive it. A touch approves a copy, and not the place where the value is pasted.
- **Not covered**: code that runs as you, for unprotected items; an administrator, who can run code as you; a person who is made to touch the sensor; and a Mac whose system an attacker has changed.
- **What runs is what your Mac compiled** from the source of a release. keystow has the signature that the linker gives it, with no Developer ID and no notarization.

Decisions [0002](docs/decisions/0002-keychain-storage.md) and [0006](docs/decisions/0006-touch-id-tier.md) have the threat models in full, and [SECURITY.md](SECURITY.md) says how to report a flaw.

## What was not measured

- **Recovery on a second Mac.** The check of the Touch ID tier has one Mac stand for two: it takes the record of the keys out of a restored store, as on a Mac that never had them, and recovers there with the recovery key. `age` opens a sealed value with the recovery key and no Mac at all.
- **An Intel Mac.** Nothing was run on one.
- **A finger added or removed, no finger enrolled, and Touch ID locked after tries that failed.** keystow's tests run what it does then with keys of software, and not with a Secure Enclave in that state.
- **Clipboard managers other than Spotlight's history, and macOS 26 itself for the clipboard.** What the clipboard did with a copied value was measured on macOS 27.2.1, and keystow's tests write to a clipboard of their own, never to the real one.

## Versions

keystow follows [Semantic Versioning](https://semver.org/). From 0.1.0 on, a later version reads whatever an earlier one stored, and an exit code, a key of the JSON output or of a configuration keeps its meaning. Until 1.0.0 the rest of the command line may still change. The [releases](https://github.com/craftsamo/keystow/releases) have the notes of each version, and [decision 0007](docs/decisions/0007-license-and-distribution.md) what a version promises.

## Contributing

[CONTRIBUTING.md](CONTRIBUTING.md) has the setup and the checks, and [AGENTS.md](AGENTS.md) the rules that the code follows.

## License

keystow is under the [Apache License, Version 2.0](LICENSE).
