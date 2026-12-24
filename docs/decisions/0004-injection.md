# Injection into launched commands

Settled on 2026-12-10 in [#12](https://github.com/craftsamo/keystow/issues/12). How the home directory and the XDG variables are read, the part of TOML in full, the names in a declaration, how allowed declarations are recorded, what `keystow link` does with the files it finds, how a launch reads `.env` names, searches `PATH` and treats a declaration it cannot open, when a variant that no declaration has is refused, what `keystow export` reads first, and the measurement of the implementation were added on 2026-12-10 in [#16](https://github.com/craftsamo/keystow/issues/16). How `keystow run` differs from a launch, and the launch measured again with the Touch ID tier in the executable, were added on 2026-12-11 in [#18](https://github.com/craftsamo/keystow/issues/18). What a launch does inside a command that takes no repository's declaration, and the launch measured again with it, were added on 2026-12-14 in [#60](https://github.com/craftsamo/keystow/issues/60). How an approval of a declaration reaches the worktrees of its repository, and a launch measured in a linked worktree, were added on 2026-12-14 in [#67](https://github.com/craftsamo/keystow/issues/67). That a variable is found by the bytes of its name was added on 2026-12-14 in [#66](https://github.com/craftsamo/keystow/issues/66). When a launch names a link that has no entry was added on 2026-12-14 in [#73](https://github.com/craftsamo/keystow/issues/73). The launch measured with the interface of [decision 0008](0008-terminal-interface.md) in the executable was added on 2026-12-17 in [#76](https://github.com/craftsamo/keystow/issues/76). That an approval lies under the repository's own path, and that a repository's root is found by the bytes of a path, was added on 2026-12-24. That a launch starts its command whether or not its messages can be written was added on 2026-12-24 in [#93](https://github.com/craftsamo/keystow/issues/93). What a launch does when another tool's shim leads back to it was added on 2026-12-24 in [#94](https://github.com/craftsamo/keystow/issues/94).

## Decision

- **Nothing is wrapped until the user says so.** An entry `[commands.<name>]` in keystow's configuration wraps the command `<name>`. `keystow link` makes a link for each entry in keystow's `shims` directory and removes the links there that no entry names. Each link points at the `keystow` that `PATH` finds, as `PATH` gives it and with no link resolved, so an upgrade that moves the executable keeps the links working (decision 0001). The user puts the `shims` directory first in `PATH`, and a wrapped command started through it is a launch.
- **A launch receives only what a declaration names.** A repository declares what is launched in it in `keystow.toml` at its root, and a command declares what it receives under its entry in the configuration. A wrapped command receives both, or only its own when its entry says `repository = false`. Where both map one variable, the repository's declaration wins. A repository with no declaration adds nothing.
- **A repository's declaration works only once a person allows it.** `keystow allow` allows the declaration of the repository it runs in, in every worktree of that repository, and any change to the file needs it again. Until then a launch leaves the declaration out and says so on standard error.
- **A value already set wins.** A launch leaves out every variable that its environment holds or, unless the command says `repository = false`, that the project's `.env` files name, and never reads its item. What a command outside repositories passed is the one exception, below.
- **A launch does not stop for a secret it cannot supply, unless told to.** It starts with what it can supply and names the rest on standard error. A declaration's `required` lists the variables without which a launch is refused.
- **A variant is asked for with `KEYSTOW_VARIANT` alone.** The launch that applies it says so on standard error, and the launches inside it keep to it.
- **A launch inside a launch adds only what is missing.** What the outer launch passed is in its environment, so it is not read again.
- **A launch that is led back goes on to the next file.** The shim of a version manager may hand a command back to keystow. A launch finds that out by the note that every launch leaves in the environment, passes over that shim, and takes the next file of the name in `PATH`. A chain of launches that goes round in any other way is stopped.
- **A command that takes no repository's declaration stands outside repositories.** Its launch marks nothing as inside a launch, and records the names of the variables it passed. A launch inside it that takes a repository's declaration is therefore an outermost one: it takes the variant that is asked for, and where the repository's declaration maps a variable that such a command passed, the repository's value takes its place.
- **Under `KEYSTOW_NO_REVEAL` a launch reads no secret.** It passes the settings only.
- **`keystow export` prints what a launch would receive from the repository**, for scripts that load secrets themselves.

### Configuration

keystow's configuration is `config.toml` in `$XDG_CONFIG_HOME/keystow`, by default `~/.config/keystow/config.toml`. A missing file is an empty configuration: nothing is wrapped, and the store is at its default path.

```toml
store = "~/Library/Application Support/keystow/keystow.keychain-db"

[commands.terraform]
folders = ["acme/aws/"]

[commands.gh]
repository = false

[commands.gh.secrets]
GH_TOKEN = "github/TOKEN"
```

- `store` moves the store, whose path is otherwise `~/Library/Application Support/keystow/keystow.keychain-db` (decision 0002). The path is absolute, or starts with `~/` for the home directory. No command takes the store's path (decision 0003), nor the configuration's.
- `[commands.<name>]` wraps the command `<name>`, may be empty, and holds the command's declaration. `<name>` is a file name other than `keystow`, `.` and `..`: a link named `keystow` would be found by `PATH` in place of keystow itself. `repository = false` keeps the repository's declaration, and its `.env` files, from the command, which then stands outside repositories for the launches inside it ([Launching](#launching)).
- keystow's own data lives in `$XDG_DATA_HOME/keystow`, by default `~/.local/share/keystow`: the links in `shims/` and the records of allowed declarations in `allowed/`.
- `XDG_CONFIG_HOME` and `XDG_DATA_HOME` count only when they hold an absolute path, and a relative one is ignored, as the [XDG Base Directory Specification](https://specifications.freedesktop.org/basedir-spec/latest/) asks. `~`, here, in `store` and in the store's default path, is `HOME` when that holds an absolute path, as a shell expands it, and otherwise the account's home directory. The login keychain that keeps the store's password (decision 0002) is always the account's own.

### Declarations

A repository's declaration is `keystow.toml` at the root of the repository a launch runs in: the nearest directory, from the working directory up, that holds `.git`, as a directory or, in a linked worktree or a submodule, as a file. The path is taken apart byte for byte, as the file system reads it, and where a lookup fails in a way that leaves open whether a directory holds `.git`, the launch runs in no repository. The file may be committed, or kept out of the repository's history for one person's use. A command's declaration has the same keys under its entry in the configuration.

```toml
folders = ["acme/web/"]
required = ["DATABASE_URL"]

[secrets]
DATABASE_URL = "acme/dev/DATABASE_URL"
GITHUB_TOKEN = "acme/GITHUB_TOKEN"

[settings]
LOG_LEVEL = "debug"

[variants.production.secrets]
DATABASE_URL = "acme/prod/DATABASE_URL"
```

- `folders` lists folders, each ending in `/`. Each item directly inside one becomes a variable named after the last part of its name, so `acme/web/API_KEY` becomes `API_KEY`. An item whose last part cannot be a variable is left out with a warning. An item whose exposure keeps it from launches is no part of the folder's mapping, and is left out silently. When two folders give the same variable, the folder later in the list wins.
- `[secrets]` maps a variable to an item by its full name, and replaces the same variable from `folders`.
- `[settings]` maps a variable to a value that is not secret. A variable in both `[secrets]` and `[settings]` makes the declaration unreadable.
- `required` lists the variables that a launch must supply, from any table, or it is refused.
- `[variants.<name>]` holds `folders`, `required`, `[secrets]` and `[settings]`, laid over the rest when that variant is asked for. Its folders, secrets and settings replace the same variables, and its `required` adds to the rest.
- Within one declaration, folders come first, then `[secrets]`, then `[settings]`, and the variant after the rest. The repository's declaration then replaces the same variables of the command's.
- Every variable that a declaration names is a variable name, letters, digits and `_` with no digit first, and none starts with `KEYSTOW_`, which keystow keeps for its own variables.
- An item is written as a name and a folder as a folder, as decision 0002 defines them. A variant's name is one part of an item's name: letters, digits, `.`, `_` and `-`. A setting holds any text but a NUL character, which no variable can hold.

Both files are [TOML](https://toml.io/en/v1.0.0), read by a reader of keystow's own that takes only the part keystow uses: tables, bare and quoted keys, basic and literal strings on one line, booleans, arrays of strings, inline tables and comments. A table's header may hold a dotted name, as `[commands.gh.secrets]` does, and a key may not. An array may span lines and end with a comma. Inline tables, and the parts of a header, nest at most 64 deep. A file with anything else, such as another kind of value, a key given twice, a key keystow does not know or a name that breaks the rules above, is unreadable, and so is one that is not UTF-8, is not a regular file or is larger than 1 MiB. The message names the file and the line, and never repeats the file's text.

- An unreadable configuration refuses every launch with 125 and makes every command that reads it fail with 1, so that no `required` is skipped and no command falls back to the default store.
- An unreadable declaration that is allowed refuses a launch that would apply it with 125, and `keystow export` with 1. A declaration that is not allowed is not read at all.

### Allowing a declaration

- `keystow allow` reads the declaration of the repository it runs in and prints on standard error what the declaration maps: each variable with its item or setting, each folder, `required` and the variants. It then records the declaration as allowed, in a file in `$XDG_DATA_HOME/keystow/allowed/` named by the SHA-256 of the declaration's path, a NUL byte and its content. The path is the repository's own: its root with every link resolved, and `keystow.toml` in it. A declaration that is itself a link is recorded there too, and not under the file that it leads to, which may be another repository's. The file holds the path, so that the records of repositories that moved or were deleted can be pruned. A change to the declaration, or a move of the repository, gives another name, so the declaration must be allowed again.
- Each allowed version keeps its record, so a file that returns to an allowed content, as when a branch is switched back, needs no second `keystow allow`. `keystow allow` removes the records whose repository is gone: those that hold a path whose directory is no longer there, or is no directory any more. A record outlives a declaration that is deleted, or that the branch checked out does not have, for as long as that directory stays.
- An approval is of one content in one repository. In a linked git worktree that its repository lists, the path of a record is the one that the declaration has in the repository's main worktree, the directory that holds the repository's git directory. So a declaration that is allowed in one worktree is allowed, with the same content, in the main worktree and in every linked one, those made later included. In a linked worktree `keystow allow` says so: `keystow: allowed <file> in every worktree of <repository>`.
- A directory that holds `.git` is such a worktree when three files show that its repository lists it. Its `.git` is a regular file that says `gitdir:` and the path of the worktree's entry. The entry lies in a directory named `worktrees`, and its `commondir` file leads to the directory two levels above the entry, which is the repository's git directory and is named `.git`. The entry's `gitdir` file names the `.git` file back: its last part is `.git`, and its directory is the worktree's, both with every link resolved. A relative path in any of the three is taken from the directory that holds the file, and none of the three may be a link. keystow reads them as it reads a declaration, and runs no git. Where any of this fails, the directory is a root of its own, with a record of its own: so is a submodule, a worktree of a bare repository, and each worktree of a repository whose git directory lies apart from its main worktree.
- In a linked worktree a launch also takes a record under the declaration's own path, which keystow 0.1.0 wrote there.
- A setting's value is printed between quotes, and a character in it that could change how a terminal shows the line is written as an escape. So is such a character in a path or a command's name that any message of keystow shows, since a directory in a repository that other people wrote may be named anything.
- `keystow allow` exits with 4 when it runs outside a repository or the repository has no declaration, with 1 when it cannot read the declaration, and with 8 under `KEYSTOW_NO_REVEAL`.
- A launch checks the record before it reads the declaration, so a launch never parses a declaration that is not allowed. It leaves the declaration out and names on standard error the file to allow.
- The records lie outside the repository, so committing or checking out files allows nothing.

### Links

- `keystow link` makes a link in `shims` for each entry of the configuration, points a link that points elsewhere at keystow again, and removes the links that no entry names. It prints nothing on standard output, and says on standard error which links it made and removed.
- It removes only links: any other file in `shims` is not keystow's own. When such a file has an entry's name, the command stays unwrapped, and `keystow link` says so and exits with 1.
- It exits with 1 when `PATH` finds no `keystow` for the links to point at. It warns when `PATH` does not find a link first for a command it wraps, which would leave the command unwrapped without a word.

### Launching

A launch, started through a link, takes these steps:

1. It finds the real command: the first executable file in `PATH` named after the link that neither resolves to keystow's own executable nor has led back to keystow. `PATH` is searched as `execvp` searches it: in order, an empty entry being the working directory, for a regular file that may be executed, and `/usr/bin:/bin` when the environment has no `PATH`. A file has led back when `KEYSTOW_STARTED` lists it for this process and these arguments (step 7). If no file is left, the launch exits with 127, and names a file that has led back. It exits with 125 when more than 100 launches would come in a row, each inside the one before.
2. It reads the configuration and the declarations in play: the command's, and, unless the command says `repository = false`, the repository's when it is allowed. When the configuration has no entry for the link's name, the command is not wrapped there, and it runs with nothing passed. The launch then looks for a link of that name in the `shims` directory of its own environment. Where one is there, it takes it for a link that outlived its entry, because the entry or the whole file is gone, and says on standard error that `keystow link` removes the link. Where none is there, it takes the link that started it for another configuration's, and says nothing. A declaration whose bytes cannot be read, because it is no regular file, is too large or may not be opened, cannot have been allowed as it stands, so the launch leaves it out and says so, as it does for one that is not allowed.
3. It takes the variant. Outside a launch, `KEYSTOW_VARIANT`, when set and not empty, names the variant. One that cannot be a variant's name is refused with 125 and not repeated. So is one that no declaration in play has, unless the declarations in play declare nothing at all: with nothing declared there is nothing to fall back on, and the launch runs with nothing passed. Inside another launch, the variant is the one that `KEYSTOW_LAUNCH` names, or none when it names none, and a `KEYSTOW_VARIANT` that asks for another is refused with 125. A declaration that lacks the variant applies its base mappings, and inside a launch this holds even when no declaration in play has the variant. A launch is inside another only where `KEYSTOW_LAUNCH` is set, and a command that says `repository = false` never sets it (step 7): inside such a command alone, a launch is outside a launch.
4. It leaves out every variable that its environment already holds, and, when it takes the repository's declaration, every variable that `.env` or `.env.local` names, in the repository's root or in the working directory. Only the names in those files are read, as the dotenv package reads a key: after an optional `export`, a name followed by `=`, or by `:` and a space. A quoted value may span lines, and a line inside it is no name. A file that cannot be read names nothing. Inside another launch, this leaves out everything the outer launch passed. A `required` variable left out this way counts as supplied. Outside a launch, a variable that `KEYSTOW_PASSED` names was passed by a command that stands outside repositories, and it does not count as held where the repository's declaration maps it: from a folder, `[secrets]` or `[settings]`, in its base or in the variant applied. It is read and set like a variable that is not held, unless `.env` or `.env.local` names it. Where only the command's own declaration maps it, it is left out as before. A folder that cannot be listed maps nothing, so a variable that one of its items would have given is left out too, and counts as supplied.
5. It reads each remaining item from the store: an item named in `[secrets]` together with its document in one call, and the items of folders from one listing of every item's attributes and then one call for each value. An item reaches the launch only when this version can read its document and its exposure is `inject` (decision 0002).
6. It names on standard error each variable it could not supply, because the store cannot be read, the item is missing, its format is one this version cannot read or its exposure is not `inject`, and each folder that it could not list. If one of them is `required`, it exits with 125 without starting the command. A variable that `KEYSTOW_PASSED` names and that could not be supplied keeps the value it has.
7. When it applies a variant outside a launch, it says `keystow: variant <name>` on standard error. When it passes anything or applies a variant, and `KEYSTOW_LAUNCH` is not set yet, it marks what it starts. A command that takes the repository's declaration is marked as a launch: `KEYSTOW_LAUNCH` is set to the variant's name, or to nothing when there is no variant. A command that says `repository = false` is not. When it is passed anything, `KEYSTOW_PASSED` is set instead, to the names of the variables passed together with the names that the variable already holds, sorted and separated by `:`, without any entry that no declaration could name. Whatever it passes, it sets `KEYSTOW_STARTED`, a note for the launches that the command leads to: `TIMES`, how many launches have come in a row, each inside the one before, and in some cases `:PLACE:LAUNCH[:LAUNCH…]` after it. When the file that the launch becomes may be a shim, the launch is listed there: PLACE is how deep its process stands in the tree of processes, and a LAUNCH is a checksum of the arguments, 16 bits long, followed by the file, in which `%` is written as `%25` and `:` as `%3A`. A list goes on at its place alone, and once a launch has gone past a listed file to one that is no shim, it takes the entries of its own name out. A file may be a shim when it is a script that a shell runs, or when it is a program to which a link of another name leads, as `gh` to `aqua-proxy`. Where one of the two names is a part of the other, as with `python3` and `python3.13` or `make` and `gmake`, the link leads to the program itself. The launch then replaces itself with the real command through `execve`, so the command's signals and exit status are the command's own. A launch sets a variable that its environment holds in three cases only: one that `KEYSTOW_PASSED` names, as step 4 has it, `KEYSTOW_PASSED` itself, and `KEYSTOW_STARTED`. The new entry then stands in place of every entry of that name. An entry with no `=` is no variable's entry, as `getenv` reads the environment, and is none of them. Every other entry of the environment, and the arguments it was given, reach the command byte for byte. A command that cannot be run exits with 126.

Wherever keystow reads a variable, in a launch and in every command, it finds the variable as `getenv` finds it: in the first entry whose name, the bytes before the entry's first `=`, is exactly the bytes of the variable's name. An entry whose name is the same text in other bytes, as one that has U+212A KELVIN SIGN where the name has the letter `K`, is another variable's. A command that looks its variable up with `getenv` finds none in such an entry, so a launch that counted the variable as held would leave that command without it.

What a launch has to say never keeps the command from starting. A message that cannot be written to standard error, because the stream is closed or nobody reads its pipe any more, is dropped. The command finds its standard streams, and what SIGPIPE does, as the launch was given them: a stream that is closed for the launch is closed for the command. Until then keystow holds the number of a closed stream with `/dev/null`, so that no file it opens takes that number and receives what is written to the stream.

Under `KEYSTOW_NO_REVEAL`, set and not empty as decision 0003 reads it, a launch opens no store: it passes the settings only, names on standard error the variables it withheld and the folders it did not list, and is refused with 125 when one of the variables is `required`. A withheld variable that `KEYSTOW_PASSED` names keeps the value it has, and a setting of the repository's declaration replaces one as it does otherwise.

### `keystow export`

Prints the variables that a launch in the current directory would receive from the repository's declaration, with the variant laid over, for a script to load: `eval "$(keystow export)"`.

- Each variable is one line, `export NAME='value'`, in which a `'` is written `'\''`, so a value of several lines survives `eval`. `--json` prints `{"format": 1, "variables": {"NAME": "value"}}`, under decision 0003's rules for JSON.
- It keeps a launch's rules: a declaration that is not allowed is left out, a variable that the environment or a `.env` file already holds is neither read nor printed, only items whose exposure is `inject` are printed, and what it cannot supply is named on standard error. It takes the variant as a launch does and announces it, except inside a launch.
- Inside a command that stands outside repositories it does what a launch there does: it prints a variable that `KEYSTOW_PASSED` names where the repository's declaration maps it, and it takes and announces the variant, since it is outside a launch.
- Outside a repository, or with no declaration or one that is not allowed, it prints nothing and exits with 0; for a declaration that is not allowed it names on standard error the file to allow. A declaration whose bytes cannot be read is left out the same way, as in a launch.
- It reads the configuration before it looks for a repository, so a configuration that cannot be read fails it with 1 wherever it runs.
- When a `required` variable cannot be supplied, it prints nothing.
- It prints no dotenv lines.

### Exit codes and kinds

- **A launch** exits with the command's status, or with 125 when keystow refuses or fails, 126 when the real command cannot be run and 127 when there is none, the codes that GNU `env` uses.
- **`keystow run`** is no launch, and exits as one ([decision 0006](0006-touch-id-tier.md)). It reads the items that its command line names and no declaration, whatever their exposure, and sets a variable that is set already. It takes the variables it sets out of `KEYSTOW_PASSED` for the command it starts, so that a launch inside it leaves them as `run` set them. It finds its command as `execvp` finds one, by its path when it holds a `/`, and it passes over no file: a link to keystow that `PATH` finds is started like any other, and is then a launch of its own, which adds what its declaration gives.
- **`keystow export`** exits with 8 under `KEYSTOW_NO_REVEAL`, before it opens the store, and when, inside a launch, it is asked for a variant other than the launch's. It exits with 4 when it is asked for a variant that the repository's declaration lacks, or for one whose name cannot be a variant's, with 10 when a `required` variable cannot be supplied, and with 1 when the configuration or the allowed declaration cannot be read.
- **`keystow allow`** exits with 4, 1 or 8, as above. **`keystow link`** exits with 1 when it cannot make or remove a link, when a file that is not a link stands where one belongs, and when `PATH` finds no `keystow`.
- **Every command that reads the configuration** exits with 1 when it cannot be read: every command that opens the store, `keystow link` and `keystow export`. `check` fails as well rather than report a problem, since it cannot tell which store to check. `help` and `--version` do not read the configuration.
- A launch hands values to the process it starts, so it is a reveal in decision 0003's kinds. `keystow allow` and `keystow link` are write commands, and `keystow export` is a reveal command.

## Context

A wrapped command is one that a developer runs many times a day, such as a package manager, a build tool or a cloud command-line tool. A launch must cost little when it injects nothing, and stay quick when it does. Declarations are files: one that a repository commits, which everyone who clones it runs, and one that the user writes for their own commands. A file committed by others is input that keystow did not write: it can name any of the user's items and set variables that change what a program runs. Launches are also started by coding agents, whose harnesses set `KEYSTOW_NO_REVEAL` (decision 0003).

## Why a configuration under `~/.config`

gh, mise, direnv, fnox, starship, jj and helix keep their configuration in `$XDG_CONFIG_HOME` or `~/.config` on macOS, where dotfile managers look for it, and jj stopped reading `~/Library/Application Support` in 0.36.0 ([gh](https://cli.github.com/manual/gh_help_environment), [mise](https://mise.jdx.dev/directories.html), [fnox](https://fnox.jdx.dev/reference/environment.html), [starship](https://starship.rs/config/), [jj config](https://jj-vcs.github.io/jj/latest/config/), [jj 0.36.0](https://github.com/jj-vcs/jj/releases/tag/v0.36.0), [helix](https://docs.helix-editor.com/configuration.html)). The store stays where decision 0002 put it: it is data, not configuration.

## Why `HOME`, and the account's login keychain

The XDG Base Directory Specification puts its defaults under `$HOME`, the tools above follow it, and a shell expands `~` to `HOME`. A process started with another `HOME` therefore gets another configuration from them, and gets one from keystow as well. Foundation takes the home directory from the password database and does not follow `HOME` ([CFPlatform.c](https://github.com/opensource-apple/CF/blob/3cabb02a29fdb1c00144a402274ffc8cf77eddf0/CFPlatform.c)), so keystow reads the variable itself. The login keychain is the one that macOS unlocks for the account at login, wherever `HOME` points, so the store's password stays there.

## Why a launch says nothing through another configuration's link

A process that gives its children a home of their own, as a test suite does for the programs it starts, usually leaves `PATH` as it is. A wrapped command is then still started through its link, under a configuration that did not make the link and is often no file at all. keystow has nothing to pass there, and the command runs as it would without keystow. A line on standard error would be written at every start of every wrapped command, into output that such a test compares, and what it advises would not help: `keystow link` makes and removes links in the `shims` directory of the environment it runs in, and the link that was started lies in another. So a launch says the line only where its own `shims` directory holds a link of its name, which is the directory that `keystow link` removes links from. It looks for the name there, and not for the link that started it, which a launch that a shell found through `PATH` knows only by its name. What it says rests on that directory alone, and it learns nothing of where a link came from.

Other tools that stand in `PATH` for the commands they manage pass a command on where they have nothing for it, and write no line about it unless they are asked to log. mise runs the next executable of the name in `PATH`, by default, when it cannot resolve a tool for a shim ([shim.rs](https://github.com/jdx/mise/blob/9e8c0717278007d8cb2a727d0b4813961c9d94f0/src/cli/shim.rs#L697-L722)). rbenv and pyenv do so when no version is set ([rbenv-which](https://github.com/rbenv/rbenv/blob/305403b95d9676f60218904ea7bdd33694ba366e/libexec/rbenv-which#L39-L41), [pyenv-which](https://github.com/pyenv/pyenv/blob/479a59872d878094e223ce343d3f65e9a77f1d75/libexec/pyenv-which#L80-L90)), and Volta when no platform is set ([node.rs](https://github.com/volta-cli/volta/blob/5eedd5fb2f682baceb47a242289111fcd79435a5/crates/volta-core/src/run/node.rs#L35-L39)). asdf fails where its shim names a tool and no version is set, and has been asked since 2022 to look for another executable in `PATH` ([cli.go](https://github.com/asdf-vm/asdf/blob/ab17b93dffe53d675500cb6480a18c384c527a7b/internal/cli/cli.go#L698-L720), [asdf-vm/asdf#1314](https://github.com/asdf-vm/asdf/issues/1314)).

## Why TOML, read by keystow's own reader

- mise, fnox, starship, jj and helix are configured in TOML, so the format is familiar and editors understand it.
- Foundation reads JSON and property lists only, and the TOML packages for Swift wrap the C++ parser toml++ ([TOMLKit](https://github.com/LebJe/TOMLKit), [swift-toml](https://github.com/mattt/swift-toml)). keystow reads declarations that other people commit, so it reads them in Swift, without a dependency, and only the part it uses. What lies outside that part is refused rather than guessed at.
- A key that keystow does not know is refused as well: a misspelled `required` would otherwise let a program start without the secret it lists. For the same reason a configuration that cannot be read stops launches instead of running them with nothing injected.
- A message about a file names the line and repeats none of its text, since its writer may have put a secret where a name belongs. Nesting stops at 64 and a file at 1 MiB, and keystow does not wait on something that is no regular file: `keystow allow` reads a declaration that nobody has allowed yet, and every launch reads a declaration's bytes to see whether it is allowed.

## Why a declaration is allowed, and again after every change

A declaration can set a variable that changes what a program runs, such as `NODE_OPTIONS` or `RUBYOPT`, and can hand any of the user's items to the repository's scripts under a name of its choosing. direnv runs no new or changed `.envrc` until the user allows it. mise loads no `[env]` from a directory that is not trusted, but its trust survives edits unless paranoid mode is on, so a change that `git pull` brings in takes effect unseen ([direnv(1)](https://direnv.net/man/direnv.1.html), [mise security](https://mise.jdx.dev/security.html)). fnox and `op run` trust the file as it is ([fnox security](https://fnox.jdx.dev/guide/security.html), [op run](https://developer.1password.com/docs/cli/reference/commands/run)). Allowing each version of the file, with what it maps printed, shows every change to the person whose secrets it reaches. direnv keeps the record of each version it was shown until its records are pruned ([rc.go](https://github.com/direnv/direnv/blob/71d0cd3e73ba2759d9b0dd03f03c0a84ad4f01c6/internal/cmd/rc.go), [cmd_prune.go](https://github.com/direnv/direnv/blob/71d0cd3e73ba2759d9b0dd03f03c0a84ad4f01c6/internal/cmd/cmd_prune.go)), and keystow keeps them as well: an approval is of one content, and switching a branch back brings an approved content back. A coding agent follows the message that names `keystow allow`, and an allowed declaration outlasts the agent's session, so `allow` is refused under `KEYSTOW_NO_REVEAL`.

## Why an approval holds in every worktree of a repository

An approval says that a person has read what a declaration maps. It never said anything of the code beside the declaration: a branch that is switched in a worktree changes every script there, under a declaration that stays allowed. A linked worktree is the same repository with another branch checked out at another path, so an approval that reaches it covers nothing that it did not cover before. One approval for each path, which 0.1.0 had, asks for the same content again in every new worktree, and an approval that is asked for with nothing new to read is given unread.

direnv allows each `.envrc` by its path and its content, and so each worktree on its own ([rc.go](https://github.com/direnv/direnv/blob/3d0b4ae1ed83064a10ada052949596e7463a8768/internal/cmd/rc.go#L371-L392)). mise trusts a config in a linked worktree when the same path in the main checkout is trusted, and with `mise trust --worktrees` in every checkout of a repository. Where its trust is bound to a file's content it shares none, since the content can differ between the branches of two worktrees ([security.md](https://github.com/jdx/mise/blob/e67e75ea4b7144bee2e285aecb6b414956e0ed5c/docs/security.md?plain=1#L381-L410), [config_file/mod.rs](https://github.com/jdx/mise/blob/e67e75ea4b7144bee2e285aecb6b414956e0ed5c/src/config/config_file/mod.rs#L1506-L1520)). keystow's record holds the content, so that reason gives the other answer here: a worktree whose declaration differs has no record, and one whose declaration is the same holds what was read.

- **The repository has to list the worktree.** git works in any directory whose `.git` file names the entry of a worktree, whether or not the entry names that directory ([`research/worktrees`](../../research/worktrees)). So keystow reads the entry: it lies in the git directory that its `commondir` names, and it names the directory back. Whoever can write such an entry can write the repository's git directory, and so its main worktree as well. mise asks the same of a worktree, since "anyone can write a `.git` file naming an existing `worktrees/<name>` entry of somebody else's repository" ([git.rs](https://github.com/jdx/mise/blob/e67e75ea4b7144bee2e285aecb6b414956e0ed5c/crates/mise-util/src/git.rs#L1383-L1404), [git.rs](https://github.com/jdx/mise/blob/e67e75ea4b7144bee2e285aecb6b414956e0ed5c/crates/mise-util/src/git.rs#L1154-L1172)).
- **The record lies under the main worktree's path.** It is the path that the main worktree records under, so the two read one record, and no record written before stops matching.
- **Only a git directory named `.git` counts.** Under a directory named `.git` no entry can come from a commit, since git tracks no path with such a part. Any other directory can hold files that someone committed, `worktrees/<id>/gitdir` and `commondir` among them, and the record that they lead to could be the one of the repository that holds them. So the worktrees of a bare repository share no record. Nor do those of a repository made with `--separate-git-dir`, whose entries look the same from a worktree, and whose main worktree nothing names back.
- **A record goes with its repository, and not with its declaration.** A record under the main worktree's path has to stand where no declaration lies, on a branch without one. It also lets a content that returns be allowed still, whenever `keystow allow` ran in between, which removing a record with its declaration did not.
- **git is not run.** Three small files say what is needed, within what a launch may take, and git's answer does not say whether the repository lists the worktree.

## Why the repository's declaration wins

The narrower scope wins, as a project's settings win over the user's in mise and fnox ([mise environments](https://mise.jdx.dev/configuration/environments.html), [fnox configuration](https://fnox.jdx.dev/reference/configuration.html)). A command declared once for all of the user's work can be pointed elsewhere in one repository, such as `gh` taking a work account's token there. Only an allowed declaration can do so.

## Why a value already set wins

A variable that the environment already holds was set on purpose: exported by hand to try another value, or passed by the launch around this one. A project's `.env` and `.env.local` hold its developer's own settings, and Next.js and Vite read them beside the project but let a variable already in the environment win over them ([Next.js](https://nextjs.org/docs/app/guides/environment-variables), [Vite](https://vite.dev/guide/env-and-mode)), so a value that keystow injected would win over the developer's file unseen. Leaving such a variable out, unread, keeps the developer's choice and spares a Keychain call for a value nobody uses. keystow reads a name wherever the dotenv package would read a key, which is how Next.js reads these files ([main.js](https://github.com/motdotla/dotenv/blob/4c5450405612e4368e0d46d44da01942cf22a707/lib/main.js#L7), [next-env](https://github.com/vercel/next.js/blob/b92cf40ee6e4f201f896a9a8be4039e8a5eaf77a/packages/next-env/index.ts)). Where readers differ, leaving a variable out is the safe side: a program that misses a variable says so, while a value injected over the developer's file goes unseen. dotenvx keeps an exported value unless told to overload it, and Doppler keeps the names given to `--preserve-env`, while envchain, chamber and Doppler by default overwrite it ([dotenvx run](https://dotenvx.com/docs/cli/run), [run.go](https://github.com/DopplerHQ/cli/blob/master/pkg/cmd/run.go), [envchain.c](https://github.com/sorah/envchain/blob/master/envchain.c), [chamber](https://github.com/segmentio/chamber)). A command with `repository = false` reads no `.env` file, since it does not work on the project.

## Why a launch starts without what it cannot supply

Wrapped commands are everyday tools, and the store cannot be read in a session where the login keychain is locked, such as one over SSH. Refusing there would stop every wrapped command, including those that need no secret. A program that needs a variable mostly fails on its own without it, and one that would start unsafely without it, such as a server without its database password, is what `required` is for. fnox, by default, also warns about a secret it cannot resolve and carries on, and Doppler falls back to a snapshot of its last run ([fnox configuration](https://fnox.jdx.dev/reference/configuration.html), [automatic fallbacks](https://docs.doppler.com/docs/automatic-fallbacks)).

## Why `KEYSTOW_VARIANT` alone, and announced

- The command line belongs to the wrapped command, so a variant cannot be an option. mise, fnox and Infisical choose an environment through a variable as well ([mise environments](https://mise.jdx.dev/configuration/environments.html), [fnox configuration](https://fnox.jdx.dev/reference/configuration.html), [Infisical](https://infisical.com/docs/cli/project-config)).
- No file in a repository can choose a variant, so no commit can switch a developer to production.
- A variant exported in a shell outlives the command it was meant for, so the launch that applies one says so. None of the tools reviewed announces a production environment. The launches inside it stay quiet, since a build tool may start hundreds of them.
- A variant that no declaration has is refused, since falling back to the base mappings would run with the wrong secrets unseen. A launch inside a launch is the exception: its command did not ask for the variant, which the outer launch checked, so a declaration without it applies its base mappings rather than stop every tool that a production build starts. A launch whose declarations declare nothing is not refused either. A command that is wrapped only so that repositories' declarations reach it would otherwise stop in every repository without one, for as long as the variable stays exported, though nothing could be passed there by mistake.

## Why a launch inside a launch adds only what is missing

A wrapped command often starts another, such as a package manager that runs a build tool. aws-vault refuses to run inside itself, which it finds by its own variable ([exec.go](https://github.com/99designs/aws-vault/blob/master/cli/exec.go)). In keystow the inner launch finds what the outer one passed in its environment and leaves it out, as it leaves out any variable already set, so nothing is injected twice. It still adds what its own declaration maps, such as `gh`'s token for a `gh` that a wrapped build tool runs, and it still checks its own `required`. The outer launch records its variant in `KEYSTOW_LAUNCH`, so the inner one cannot mix another variant's values with those the outer one passed.

## Why a command that takes no repository's declaration stands outside

A command with `repository = false` does not work on the project. Often it is one that runs for hours and starts other wrapped commands in many repositories: a coding agent, an editor, a terminal multiplexer. As the launch around those others it would hold each of them to what it was given for its own use. Where its declaration and a repository's map one variable, the command started in the repository would receive the outer command's value, and for as long as the outer command ran no launch inside it could ask for a variant. It is the launch around the others only in the order of the processes, so it is not treated as one.

- **It sets no `KEYSTOW_LAUNCH`.** The mark says that a repository's declaration and a variant were applied, and that what is inside keeps to them. A command outside repositories applied neither for a repository. Without the mark, the first launch inside it that takes a repository's declaration is an outermost launch under the rules that were there: it selects a variant, announces it and marks what it starts. Nothing about a launch inside a launch had to change.
- **Only a repository's declaration replaces.** The narrower scope wins, as it does within one launch. The inner command's own declaration is the user's for all of their work, and so is the outer command's, so between those two the value already set stays.
- **It records names, and nothing of a value.** To replace what the outer command passed, a launch must tell it from what a person set. direnv records each variable it changed with its earlier and its new value, and puts the earlier one back without comparing ([env_diff.go](https://github.com/direnv/direnv/blob/3d0b4ae1ed83064a10ada052949596e7463a8768/internal/cmd/env_diff.go#L32-L35), [Patch](https://github.com/direnv/direnv/blob/3d0b4ae1ed83064a10ada052949596e7463a8768/internal/cmd/env_diff.go#L107-L119)). mise records a digest of each value it set, and leaves alone a variable whose value no longer matches ([env_diff.rs](https://github.com/jdx/mise/blob/fad79fecbaef88285361ef9a2b735ed093a95116/crates/mise-util/src/env_diff.rs#L44-L52), [env.rs](https://github.com/jdx/mise/blob/fad79fecbaef88285361ef9a2b735ed093a95116/crates/mise-util/src/env.rs#L1400-L1431)). A digest would let a value set by hand inside the command win, as it does everywhere else. But once a repository's declaration has replaced a variable, the processes inside no longer hold what the outer command passed, and a digest in their environment would tell them something of a value they were not given: mise's source itself notes that a value of low entropy can be found from its digest. keystow records the names alone, and `keystow run` takes the names it sets out of the record.
- **A variable that `.env` names stays.** A launch leaves such a variable out, so the outer command's value remains, and the program's reader of dotenv files does not replace it. Removing the variable would let the file's value show, and would make a launch something that takes variables away.
- **A variant asked for at the outer command's launch is not held back.** `KEYSTOW_VARIANT` stays in the environment of what the command starts, where it works as in a shell that exports it: a launch whose declarations lack the variant is refused. Applying the base mappings instead, as inside a launch, would let a repository's base value replace what the outer command passed under the variant, two variants in one environment.

## Why a launch knows that it was led back

A version manager's shim that has no version to start looks for the command elsewhere in `PATH`: without its own directory, and from the front. keystow's links stand there, as they have to. pyenv, rbenv, asdf and aqua then replace the process with keystow's link, and the launch, which up to 0.3.1 passed over nothing but keystow, found the shim again. The two went round without end ([When a shim leads back](#when-a-shim-leads-back)).

- **The process and its environment are all that lasts.** Each step is an `execve`, which keeps the process and hands the environment on, so the launch leaves its note there. mise keeps such a note of the programs that its shims pass a command on to, under the number of the process ([fallback.rs](https://github.com/jdx/mise/blob/03cab07e3ed0360829d851617d263547d9898008/src/cli/shim/fallback.rs)).
- **The process is told by its place, and not by its number.** A process's number is another one in every start, and there are tools that take the whole environment into the key of a cache. SwiftPM does so for what it reads of a package's manifest ([ManifestLoader.swift](https://github.com/swiftlang/swift-package-manager/blob/899df27cf122f654fb6114632d8b48500afcb72c/Sources/PackageLoading/ManifestLoader.swift#L1095-L1120)). With a variable that had another value each time, `swift build` with nothing to do took more than twice as long ([When a shim leads back](#when-a-shim-leads-back)). How deep a process stands in the tree of processes is the same in every step of an `execve` and in every start, and a child stands one deeper. Only where macOS does not let a launch read its parent, as in a sandbox that shows a process nothing but itself, is the process named by its number and the moment it began.
- **Only in the same process.** A command that starts its own name in a child process mostly means it: `npm test` runs a script that runs `npm test` in another directory, where the version manager may give another version. There the shim has to run again.
- **Only with the same arguments.** A shim hands on what it was given. A command that runs others can come to its own name again in the same process for another purpose: `poetry run ./dev.sh`, where `dev.sh` ends in `exec poetry run server`. Its arguments are other ones then, and it is found again.
- **Only what may be a shim.** A program may start itself again with the same arguments and another environment, as GNU make does through `PATH` once it has remade one of its makefiles ([Remaking Makefiles](https://www.gnu.org/software/make/manual/html_node/Remaking-Makefiles.html)). Passed over, it would give way unseen to another version of itself. The shims of pyenv, rbenv and asdf are shell scripts, and those of aqua and mise are links from each command to one program. `npm`, `poetry` and `aws` are scripts as well, but for node and Python, and are the commands themselves.
- **Launches of other names may come in between.** The shims of pyenv, rbenv and asdf are run by the `bash` that `PATH` finds, and that of asdf then starts `asdf` through `PATH` ([shims.go](https://github.com/asdf-vm/asdf/blob/cb72590e9f9691b6e651aecfe4b0c9334adff41b/internal/shims/shims.go#L457-L467)), as that of aqua starts `aqua` ([xsys.go](https://github.com/aquaproj/aqua-proxy/blob/6a657ea3dac20a0d04cfc79c4cea18ad4f867316/pkg/cli/xsys.go#L13-L27)). Either may be wrapped as well, for a token of its own. So each launch hands the list on, whatever its name.
- **The number of launches is for all else.** A shim that hands the command on through a child process, or that is a program under the command's own name, cannot be told from a command that starts itself on purpose, but for doing it without end. A hundred launches, each inside the one before, are more than any command needs, and few enough to stop soon.
- **A checksum of the arguments, and a short one.** The note goes on to every process inside the command, long after the process that had the arguments is gone, and an argument may hold what should not go along. The note keeps 16 bits of them, enough to tell two calls apart. That still narrows down a short secret, such as a code of four digits, for whoever knows the rest of the command line, but any process of the user can read the arguments themselves while the process runs.

## Why a launch withholds secrets under `KEYSTOW_NO_REVEAL`

Whatever reaches a process that an agent starts, the agent can print, on purpose or inside an error message, and it then becomes part of the agent's transcript (decision 0003). So under the variable a launch withholds every secret, as `get` refuses. A session whose agents should use secrets leaves the variable unset, and its harness's rules for `get` and `export` still apply.

## Why `export` lines and JSON

A script that loads secrets itself evaluates them in its shell or reads them as data. aws-vault prints `export` lines or JSON, and `chamber env` single-quotes values for the shell ([export.go](https://github.com/99designs/aws-vault/blob/master/cli/export.go), [env.go](https://github.com/segmentio/chamber/blob/master/cmd/env.go)). Single quotes keep every character but the quote itself, which `'\''` writes. dotenv has no single grammar: its readers differ in quoting and in values of several lines, and Docker's `--env-file` takes no value of several lines at all ([Doppler and Docker](https://docs.doppler.com/docs/docker-container-env-vars)).

## Alternatives turned down

- **Links made by hand**: nothing would list what is wrapped, or notice a link that is missing or left over.
- **Links to the executable with every link resolved**: an upgrade that moves it would break every link.
- **A line on every launch that finds no entry for its name**, as in 0.1.0: under a home that a test made it is written into the output of every wrapped command, and tells the user to run `keystow link`, which finds no link to remove there.
- **Following a link to the configuration that made it**: a link lies in a data directory, and nothing leads from a data directory to the configuration directory that belongs with it.
- **A variable that silences that line**: whoever makes the other home would have to know of keystow.
- **That line only where standard error is a terminal**: a link that outlived its entry would go unnamed in every script, and under a home that a test made the line would still mislead in a terminal.
- **Silence only where the configuration file is missing**: a link that is left after its configuration was deleted is what the line is for.
- **Repository declarations in keystow's configuration, keyed by the repository's path**: nothing would be committed, but a fresh clone could not show what it needs.
- **One `[env]` table with items written `{ item = "…" }`**, as mise mixes values and secrets: an item written without the braces would pass its name as a value.
- **A TOML package that wraps toml++**: a C++ parser and a dependency, for files that other people commit.
- **JSON**: no comments, which files written by hand need.
- **Foundation's home directory for `~`**: it does not follow `HOME`, which the XDG defaults and a shell's `~` do.
- **Dotted keys**, such as `secrets.TOKEN = "…"`: a second way to write what a table's header writes, with rules of its own for the tables it may add to, in a reader that should stay small enough to check.
- **Trust that survives edits**, as `mise trust` gives: a pulled change would take effect unseen.
- **No approval**, as in fnox and `op run`: a clone's declaration would take effect at once.
- **One record for each path, replaced by every `keystow allow`**: a branch switched back would need the approval again, though its content was approved before.
- **One approval for each worktree**, as in 0.1.0: the same content is asked for again in every new worktree, and an approval that is given unread protects nothing.
- **An approval of a content wherever it lies**: a declaration names items, and any other repository that holds the same bytes would receive them.
- **A flag that widens one approval to every worktree**, as `mise trust --worktrees` does: two kinds of approval to tell apart, where the narrower one keeps nothing back that matters, since the code beside a declaration is in neither.
- **Only the main worktree's approval reaching the linked ones**, as mise shares trust without that flag: a declaration first written on a branch in a linked worktree would be allowed there and again where it lands.
- **A record of their own for the worktrees of a bare repository**, under the repository's directory: a directory that is not named `.git` can hold files that a commit brought, so a repository's own directory could pass for a bare repository, and its record for that of the worktree.
- **Refusing a declaration that is a link**: a person may keep the declaration of a repository elsewhere, among their own configuration files, and an approval of the content that the link leads to says as much as one of a file.
- **Directories under which every declaration is allowed**, as direnv's `whitelist` and mise's `trusted_config_paths` name them: a declaration under one would take effect unseen, changed or not.
- **Asking git which repository a worktree belongs to**: a process in every launch, and an answer that does not say whether the repository lists the worktree.
- **A record keyed by the git directory for every worktree, the main one included**: every record written before would stop matching.
- **The command's declaration winning, or a launch refused when both map a variable**: a repository could not point a command elsewhere, or every overlap would stop a launch.
- **A folder named after the repository** for one with no declaration: it would guess at what a launch receives.
- **Injected values winning over values already set**, as in envchain and chamber: a value exported to try something, or kept in `.env`, would lose to keystow's unseen.
- **Refusing a launch that cannot supply everything**: a locked store would stop every wrapped command.
- **Running with nothing injected when the configuration cannot be read**: one misspelled key would skip every `required`.
- **A hook that the user writes, run before each launch**: a shell started for every launch, for what `required` covers.
- **A variant chosen by a file in the repository**: a commit could switch to production.
- **Announcing only the variants a declaration marks**: a variant left exported would go unnoticed unless someone had marked it.
- **A launch inside a launch injecting nothing**: a wrapped build tool would keep the commands it runs from their own declarations, and from their `required`.
- **A command with `repository = false` as the launch around those inside it**, as in 0.1.0: a repository's declaration would lose to what the outer command was given for itself, and no variant could be asked for while a long-running command runs.
- **Every command's variables giving way** to a repository's declaration inside it, and not only those of a command outside repositories: a launch that takes a repository's declaration has applied it already, so a launch inside it could only mix two repositories, or two variants.
- **A key of its own in a command's entry** for standing outside repositories: a second way to say that a command does not work on the project.
- **Values, or digests of them, beside the names in `KEYSTOW_PASSED`**, as direnv and mise record them: something of each value would travel on to processes that the value itself no longer reaches.
- **Removing variables**, whether everything the outer command passed or only what `.env` names: a launch sets variables and takes none away.
- **Searching `PATH` behind keystow's own directory only**: a shim that leads back stands there first, as it did the first time.
- **Taking the `shims` directory out of the `PATH` that a command gets**, so that no shim finds it: no command that is started inside would be wrapped any more.
- **Passing over a file on the first launch**, because it is known as a version manager's shim: keystow would hold a list of other tools, and would pass over the versions that they manage.
- **Passing over whatever a launch in the process became before**, whatever its arguments: `poetry run ./dev.sh` would start another `poetry` further on in `PATH`, or none.
- **The number of the process in the note**, as mise has it: every start of a command would have another environment.
- **Listing a launch only once its name comes up again in the row**: a shim would run twice before it is passed over, and mise's own guard ends the second run of its shim in one process with an error.
- **The list in a file named after the process** instead of the environment: a launch in a sandbox that lets nothing be written, as those of coding agents do, would go round again.
- **The arguments themselves in the note**: a secret among them would reach every process inside the command.
- **Injecting as usual under `KEYSTOW_NO_REVEAL`**: an agent could print any secret through a command it starts.
- **Refusing every launch under `KEYSTOW_NO_REVEAL`**: commands that need no secret would stop as well.
- **dotenv output**: its readers disagree on quoting and on values of several lines.
- **One budget of 100 ms for twenty secrets**: it would allow several times what the prototype takes, and say nothing of the launches that inject nothing, which every wrapped command pays for.

## Consequences

- keystow gains `keystow link` and `keystow allow`, which are write commands, and `keystow export`, which is a reveal command. Launches are reveals. Decision 0003's table of kinds lists them, and its table of exit codes gains 10.
- The keys of the configuration and of declarations are a contract, as decision 0003's JSON is: a later version adds keys, and an earlier one refuses a key it does not know, so a file written for a later keystow fails as a whole rather than in part.
- No launch reaches an `explicit` item, and decision 0002 now says so.
- An approval that is given in one worktree of a repository holds in all of them, for the same content. A script on a branch that nobody has read receives what the declaration maps as soon as a worktree is made for the branch, as it does when the branch is switched to in the main worktree.
- `git worktree repair`, run in a directory whose `.git` file names a worktree's entry, makes the entry name that directory. The repository then lists it, for git and for keystow. A directory that is put where a deleted worktree stood, before `git worktree prune` removes the entry, is taken for that worktree too.
- A worktree that was moved by hand is a root of its own until `git worktree repair` makes its entry name it again.
- A worktree of a bare repository, and each worktree of a repository whose git directory lies apart from its main worktree, is allowed on its own, as every worktree was in 0.1.0. A main worktree whose `.git` is a link to a git directory elsewhere is allowed apart from its linked worktrees, whose record lies under the directory that holds that git directory.
- A declaration that is a link is recorded as any other, so one approval of it holds in every worktree that has the same content there. Up to 0.3.0 it was recorded under the file that the link leads to, so such a declaration has to be allowed once more.
- A record is no longer removed when its declaration is deleted, or when the branch checked out does not have one, but when the directory that it names is gone.
- A process whose `HOME` is not the account's home directory finds keystow's configuration, its data and the store's default path under that `HOME`, and so starts with no configuration and an empty store.
- A wrapped command that is started where the configuration has no entry for it and the `shims` directory no link of its name runs with nothing passed and nothing said. Under a home that a test made, that is what is wanted. In a shell that points keystow at other directories by mistake it is not, and a launch cannot tell the two apart. `keystow check` names the store that it would open there, which shows such a shell unless the store's path is the same in both.
- On a volume that ignores case, a command that is started under another spelling of its name, such as `GH` for `gh`, has no entry under that spelling and still finds the link. It runs with nothing passed, and the launch names a link that `keystow link` keeps.
- A launch leaves to the program only the names in `.env` and `.env.local`, in the repository's root and the working directory. Other files that a framework reads, such as `.env.development`, are not looked at.
- For a command with `repository = false`, the launches inside it are no longer inside a launch, as they were in 0.1.0. One that takes a repository's declaration replaces what the command passed, and one that is asked for a variant that no declaration in play has is refused, where 0.1.0 applied the base mappings. No key of the configuration or of a declaration changed.
- Inside such a command, a variable that it passed and that is then set by hand cannot be told from the one that was passed, so a repository's declaration that maps it replaces it. An item passed with `keystow run` stays, and so does a variable whose name is taken out of `KEYSTOW_PASSED`.
- A shell script that starts itself again through `PATH`, in the same process and with the same arguments, is taken for a shim, and the next file of its name is started. So is a shim whose program does that. By its path, as with `$0`, a script does not come through keystow at all, and none of the 180 shell scripts in the directories of commands of the Mac of these measurements starts itself by its name.
- A shim that leads back in a way the note does not show, through a child process, with an argument added each time, as a script for another language or as a program under the command's own name, ends in an error after 100 launches, where up to 0.3.1 it did not end. So does a command that starts itself through `PATH` more than 100 deep, however far apart.
- A process whose ancestor has ended stands higher than before, so a launch in it takes the list for another process's, and the shim runs once more. By a rare coincidence it stands where a list that it inherited was written, and then goes past a shim that has not led back.
- A shim that stands before keystow's links in `PATH`, or that is started by its path, has run before a launch can list it, and runs twice. mise 2026.10.9 ends the second run with an error of its own. So the `shims` directory goes before the directories of version managers.
- `KEYSTOW_STARTED` is in the environment of every command that a launch starts. It is the same each time that the command is started with the same arguments at the same place.
- `KEYSTOW_PASSED` is no guard. A process may name any variable of its own environment in it, and an allowed declaration that maps that variable then replaces it.
- The implementation in [#16](https://github.com/craftsamo/keystow/issues/16) keeps within both budgets, measured as below, and so do the executable that holds the Touch ID tier as well, the one that launches commands outside repositories, and a launch in a linked worktree.

## Measurements

[`research/launch`](../../research/launch) holds a prototype of the launch path and `run.zsh`, which sets up a throwaway store, configuration and repositories, checks what reaches the real command in each repository, and times the launches. The prototype takes the steps above that read files and the store, and leaves out variants, `required`, `KEYSTOW_NO_REVEAL` and the refusals of a declaration that breaks the rules. The store holds 321 items: the twenty that the declarations name, one `explicit` item beside them and 300 in other folders. Each case was started 1,000 times with `posix_spawn` from its own working directory, the cases taken in turn. Measured on 2026-12-10 on Apple Silicon with macOS 27.2.1 and Swift 6.4.2, with the store unlocked.

| Case                                             | Median ms | 90th percentile ms |
| ------------------------------------------------ | --------: | -----------------: |
| `/usr/bin/true`                                  |      0.97 |               1.16 |
| A wrapped `true`, with nothing to inject         |      5.37 |               6.30 |
| The same, with a declaration that is not allowed |      5.86 |               6.66 |
| One item to inject                               |      8.99 |              11.14 |
| Twenty items, named one by one                   |     18.31 |              21.54 |
| A folder of twenty items, found among the 321    |     22.14 |              24.74 |

Both budgets hold. A launch that injects nothing takes 6.30 ms at the 90th percentile, against 10 ms, and one that reads twenty items takes 21.54 ms when they are named one by one and 24.74 ms when they come from a folder, against 50 ms. In a second run no 90th percentile moved by more than 0.7 ms. The first item cost about 3.6 ms more than none, and each further item about 0.49 ms, so a launch's first Keychain call costs far less here than the 12 ms that [#9](https://github.com/craftsamo/keystow/issues/9) measured for a first lookup of a missing item. Listing all 321 items for a folder added about 4 ms.

### The implementation

`measure.zsh`, beside it, times the built `keystow` in place of the prototype, in release mode, with the same store, configuration, repositories and cases. The real `true` is a program that does nothing, built into the throwaway directory, so `keystow` is started with a `PATH` that holds nothing outside that directory, and with `HOME`, `CFFIXED_USER_HOME`, `XDG_CONFIG_HOME` and `XDG_DATA_HOME` inside it and no other variable. Measured on 2026-12-10 on the same machine, on the implementation of [#16](https://github.com/craftsamo/keystow/issues/16).

| Case                                             | Median ms | 90th percentile ms |
| ------------------------------------------------ | --------: | -----------------: |
| A program that does nothing                      |      1.21 |               1.35 |
| The same, wrapped, with nothing to inject        |      5.98 |               6.57 |
| The same, with a declaration that is not allowed |      6.41 |               6.91 |
| One item to inject                               |      9.64 |              10.60 |
| Twenty items, named one by one                   |     20.38 |              21.90 |
| A folder of twenty items, found among the 321    |     23.61 |              25.10 |

The implementation keeps within both budgets. A launch that injects nothing takes 6.57 ms at the 90th percentile, against 10 ms, and one that reads twenty items takes 21.90 ms when they are named one by one and 25.10 ms when they come from a folder, against 50 ms. In a second run no 90th percentile moved by more than 1.0 ms. It does what the prototype left out, the variants, `required`, `KEYSTOW_NO_REVEAL` and the checks on a declaration's keys, at about the prototype's cost.

### With the Touch ID tier

The executable of [#18](https://github.com/craftsamo/keystow/issues/18) also holds the Touch ID tier, and so links LocalAuthentication and uses CryptoKit's ML-KEM and HPKE ([decision 0006](0006-touch-id-tier.md)). A launch uses none of it, since it passes no protected item, but it is the same executable. `measure.zsh` was run again on it on 2026-12-11, on the same machine, with the same store, configuration, repositories and cases.

| Case                                             | Median ms | 90th percentile ms |
| ------------------------------------------------ | --------: | -----------------: |
| A program that does nothing                      |      1.14 |               1.33 |
| The same, wrapped, with nothing to inject        |      5.76 |               6.37 |
| The same, with a declaration that is not allowed |      6.42 |               6.94 |
| One item to inject                               |      9.09 |               9.86 |
| Twenty items, named one by one                   |     18.79 |              20.82 |
| A folder of twenty items, found among the 321    |     22.98 |              24.86 |

Both budgets hold as before. A launch that injects nothing takes 6.37 ms at the 90th percentile, against 10 ms, and one that reads twenty items takes 20.82 ms when they are named one by one and 24.86 ms when they come from a folder, against 50 ms. In a second run no 90th percentile moved by more than 0.1 ms. No figure lies above that of #16 by more than two runs of #16 differed, so the tier costs a launch nothing that shows.

### With commands outside repositories

The executable of [#60](https://github.com/craftsamo/keystow/issues/60) reads `KEYSTOW_PASSED` in every launch that is outside a launch, and sets a variable in place of an entry where a repository's declaration replaces what a command outside repositories passed. `measure.zsh` was run again on it on 2026-12-14, on the same machine, with the same store, configuration, repositories and cases, and with two cases more. Those two are started with a variable that such a command passed and with `KEYSTOW_PASSED`, which names it, beside the five variables. One runs in a repository whose declaration maps another variable, so that its launch adds one item. The other runs in the repository that maps the passed variable, so that its launch sets the item in place of the entry. The two were taken in turn with each other, after the six.

| Case                                                  | Median ms | 90th percentile ms |
| ----------------------------------------------------- | --------: | -----------------: |
| A program that does nothing                           |      1.20 |               1.32 |
| The same, wrapped, with nothing to inject             |      6.14 |               6.68 |
| The same, with a declaration that is not allowed      |      6.58 |               7.06 |
| One item to inject                                    |      9.68 |              10.62 |
| Twenty items, named one by one                        |     19.88 |              21.78 |
| A folder of twenty items, found among the 321         |     23.28 |              24.91 |
| One item added, inside a command outside repositories |      9.61 |              10.61 |
| One item set in place of what that command passed     |      9.62 |              10.78 |

Both budgets hold as before. A launch that injects nothing takes 6.68 ms at the 90th percentile, against 10 ms, and one that reads twenty items takes 21.78 ms when they are named one by one and 24.91 ms when they come from a folder, against 50 ms. In a second run no 90th percentile moved by more than 0.8 ms. No figure lies above that of #18 by more than two runs of #16 differed. Setting a variable in place of an entry took 0.17 ms more at the 90th percentile than adding one, and 0.04 ms more in the second run, less than two runs differ by, so what a launch does for commands outside repositories costs nothing that shows.

### In a linked worktree

The executable of [#67](https://github.com/craftsamo/keystow/issues/67) tells a linked worktree that its repository lists by three files. It reads them in a launch that finds a declaration where `.git` is a file, and in a main worktree it adds one `lstat` to such a launch. `measure.zsh` was run again on it on 2026-12-14, on the same machine, with the same store, configuration, repositories and cases as for #60, and with five cases more, taken in turn with each other after the others. Three of them are a launch in a linked worktree, made of the three files as git writes them, whose declaration has no record of its own. Two stand beside the same launch in the main worktree: with one item, and with a declaration that is not allowed, which is the most that a launch that injects nothing does in a linked worktree. The third reads twenty items.

| Case                                                          | Median ms | 90th percentile ms |
| ------------------------------------------------------------- | --------: | -----------------: |
| A program that does nothing                                   |      1.15 |               1.27 |
| The same, wrapped, with nothing to inject                     |      5.91 |               6.51 |
| The same, with a declaration that is not allowed              |      6.34 |               6.82 |
| One item to inject                                            |     10.77 |              11.67 |
| Twenty items, named one by one                                |     21.13 |              22.41 |
| A folder of twenty items, found among the 321                 |     24.16 |              25.50 |
| One item added, inside a command outside repositories         |     11.02 |              11.63 |
| One item set in place of what that command passed             |     11.00 |              11.60 |
| One item, in the main worktree again                          |     11.11 |              11.75 |
| One item, in a linked worktree                                |     10.95 |              11.61 |
| A declaration that is not allowed, in the main worktree again |      6.02 |               6.49 |
| A declaration that is not allowed, in a linked worktree       |      5.93 |               6.44 |
| Twenty items, named one by one, in a linked worktree          |     21.51 |              22.40 |

Both budgets hold in a linked worktree as in a main one. A launch that injects nothing takes at most 6.44 ms there at the 90th percentile, with a declaration that is not allowed, against 10 ms, and one that reads twenty items takes 22.40 ms, against 50 ms. In a second run no 90th percentile moved by more than 0.6 ms. A launch in a linked worktree took 0.14 ms less at the 90th percentile than the same launch in the main worktree, and 0.12 ms more in the second run, so reading the three files costs nothing that shows.

The cases that read items lie up to 1.05 ms above those of #60, while those that read none lie below them. That difference is the machine's and not the code's: an earlier run of the same executable on that day gave 10.42 ms for one item, and in a main worktree this executable does one `lstat` more than that of #60.

### With the interface

The executable of [#76](https://github.com/craftsamo/keystow/issues/76) holds the interface of [decision 0008](0008-terminal-interface.md), which a launch never enters, and links no more frameworks than before: AppKit is loaded only when the interface copies a value. `measure.zsh` was run on it on 2026-12-17, on the same machine, with the same store, configuration, repositories and cases as for #67, right after a run on 0.2.0, built from the commit that the work started from, so that the two stand side by side.

| Case                                                          | Median ms | 90th percentile ms | 90th percentile of 0.2.0 ms |
| ------------------------------------------------------------- | --------: | -----------------: | --------------------------: |
| A program that does nothing                                   |      1.11 |               1.22 |                        1.22 |
| The same, wrapped, with nothing to inject                     |      5.53 |               5.85 |                        5.91 |
| The same, with a declaration that is not allowed              |      5.86 |               6.28 |                        6.34 |
| One item to inject                                            |      9.20 |               9.65 |                        9.74 |
| Twenty items, named one by one                                |     19.80 |              21.27 |                       21.37 |
| A folder of twenty items, found among the 321                 |     22.52 |              24.21 |                       24.30 |
| One item added, inside a command outside repositories         |      9.00 |               9.38 |                        8.81 |
| One item set in place of what that command passed             |      8.99 |               9.38 |                        8.86 |
| One item, in the main worktree again                          |      9.13 |               9.90 |                        9.38 |
| One item, in a linked worktree                                |      9.29 |               9.92 |                        9.45 |
| A declaration that is not allowed, in the main worktree again |      5.80 |               6.16 |                        5.88 |
| A declaration that is not allowed, in a linked worktree       |      5.83 |               6.21 |                        5.93 |
| Twenty items, named one by one, in a linked worktree          |     20.42 |              21.39 |                       20.76 |

Both budgets hold as before. A launch that injects nothing takes 5.85 ms at the 90th percentile, against 10 ms, and one that reads twenty items takes 21.27 ms when they are named one by one and 24.21 ms when they come from a folder, against 50 ms. No 90th percentile lies more than 0.63 ms from that of 0.2.0, some above it and some below, so the interface costs a launch nothing that shows.

Two runs of the same executable earlier that day gave every launch that reads an item about 7 ms more, at the median and at the 90th percentile alike, and those that read none what they gave here. A cost of the first Keychain call that came and went with the machine's state fits that, and a cost of the code does not: run right after 0.2.0, the executable gave 0.2.0's figures.

### When a shim leads back

[`research/version-managers`](../../research/version-managers) starts commands that keystow wraps where a version manager has a shim for them and no version of its own to start, with the real pyenv, rbenv, asdf, aqua and Volta. Run on 2026-12-24 on Apple Silicon with macOS 27.2.1, on the released 0.3.1 and on the executable of [#94](https://github.com/craftsamo/keystow/issues/94). Each command got ten seconds, and the last column has the launch that started the real command.

| Behind keystow's links                             | The shims alone          | keystow 0.3.1            | With the note                |
| -------------------------------------------------- | ------------------------ | ------------------------ | ---------------------------- |
| pyenv, with no version set                         | The real command         | Still running after 10 s | The real command, 2nd launch |
| rbenv, with the version `system`                   | The real command         | Still running after 10 s | The real command, 2nd launch |
| rbenv and then pyenv, both with a shim             | Still running after 10 s | Still running after 10 s | The real command, 3rd launch |
| asdf, with the version `system`                    | The real command         | Still running after 10 s | The real command, 2nd launch |
| asdf, when keystow wraps `asdf` as well            | The real command         | Still running after 10 s | The real command, 3rd launch |
| aqua, with the command in no configuration of aqua | The real command         | Still running after 10 s | The real command, 2nd launch |
| aqua, when keystow wraps `aqua` as well            | The real command         | Still running after 10 s | The real command, 3rd launch |
| Volta, with no version set                         | The real command         | The real command         | The real command, 2nd launch |

Volta takes its directory out of the `PATH` that it hands on, so nothing led back there. rbenv and pyenv lead back to each other without keystow as well, since each leaves out its own directory alone. mise was tried by hand: 2026.10.9 stopped behind 0.3.1 with an error of its own, which names the recursion, and starts the real command behind the note, and 2026.12.16 starts it behind either.

[`research/launch/environment.zsh`](../../research/launch) times what an environment costs that is another one in every start. On the same day `swift package describe` took 0.20 s with a variable that had the same value each time and 0.42 s with one that had another, at the median of 10 starts, and `swift build` with nothing to do 0.83 s and 1.89 s. No median of a second run was more than 0.02 s away.

The note costs a launch nothing that shows. `measure.zsh` was run on this executable and on 0.3.1 in turn, twice on each, with 500 starts of each case. A launch that injects nothing took 5.85 and 5.83 ms at the 90th percentile, against 5.97 and 5.78 ms, and one with one item 9.69 and 9.82 ms, against 9.99 and 9.72 ms.
