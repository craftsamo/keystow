# Keychain access probe

`probe.swift` and `run.zsh` show which programs a file-based keychain lets read an item without asking: the program that created it, a copy of it at another path, the same program rebuilt, and Apple's `security` command. Their results, and the decision they support, are in [decision 0002](../../docs/decisions/0002-keychain-storage.md).

The probe works only on a throwaway keychain that `run.zsh` creates and deletes, and refuses any other path. It turns user interaction off for its own process, so a read that needs approval fails instead of showing a dialog, and it never prints a value. The keychain's password is random and lives only in the process that creates it.

| Step              | What it does                                                                                           |
| ----------------- | ------------------------------------------------------------------------------------------------------ |
| `setup`           | Creates the keychain with no automatic lock, and reports whether it joined the search list             |
| `add`             | Adds an item with the default access, one that any program may decrypt, and 20 more for the batch read |
| `read`            | Reads each item's value and reports only whether the read succeeded                                    |
| `access`          | Prints each item's decrypt entries and the partitions it records                                       |
| `batch`           | Reads every item's attributes in one call, then every value in one call                                |
| `write`, `delete` | Writes a new value and a new comment into each item, then deletes it                                   |
| `teardown`        | Deletes the keychain, and reports whether it is in the search list                                     |

`run.zsh` builds the probe, adds one more item with `security add-generic-password -A`, reads the items as each program, has `security` read the item it made, then rebuilds the probe in place to stand for an upgrade.

## Running

On a Mac with the Command Line Tools:

```sh
research/keychain-access/run.zsh                          # a keychain in the temporary directory
research/keychain-access/run.zsh --in-library-keychains   # a keychain in a directory of its own in ~/Library/Keychains
```

A keychain in `~/Library/Keychains` records partitions, as the login keychain does; one in the temporary directory does not. `run.zsh` removes the keychain and its directory when it ends, and builds into `build/`, which git ignores.
