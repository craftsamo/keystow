# Startup measurements

These programs measure how long a process takes to start, for choosing keystow's implementation language and the form its binary ships in. Their results, and the decision they support, are in [decision 0001](../../docs/decisions/0001-language-and-binary-form.md). None of them calls the Keychain: the calls in them sit behind a condition that is false when they are timed.

| Program                   | What it measures                                                                                  |
| ------------------------- | ------------------------------------------------------------------------------------------------- |
| `/usr/bin/true`           | A process that does nothing                                                                       |
| `print.rs`, `print.swift` | A Rust and a Swift program that print a word and exit                                             |
| `/bin/zsh -f -c :`        | A shell that reads no startup files                                                               |
| `link_security.swift`     | A Swift program linking Security alone, the least a program that reads the Keychain loads         |
| `link_foundation.swift`   | A Swift program linking Security and Foundation                                                   |
| `link_all.swift`          | A Swift program linking every framework keystow uses                                              |
| `gen_large.zsh`           | Writes a program with the frameworks of `link_all.swift` and about 6 MB more code that never runs |

`spawnbench.c` starts each command in turn with `posix_spawn`, discards its output, and prints the median, the mean and the 90th percentile of the time from spawn to exit. `run.zsh` builds the programs into `build/`, which git ignores, and times them with it.

## Running

On a Mac with the Command Line Tools, and Rust for the Rust program:

```sh
research/startup/run.zsh        # 600 starts of each program
research/startup/run.zsh 1000   # or as many as given
```
