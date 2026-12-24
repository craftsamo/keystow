# Behind keystow's links, a version manager's shims

`run.zsh` starts commands that keystow wraps where the shims of a version manager stand behind keystow's links, and shows what ran. Each manager has a shim for the command and no version of its own to start, so it looks for the command elsewhere in `PATH`, and finds keystow's link there. [Decision 0004](../../docs/decisions/0004-injection.md) has what a launch does about it, and the table of what this shows.

Each case runs twice: with the directories of the shims alone before the real command, and with keystow's links before them. The real command is a small script at the end of `PATH` that prints its arguments, the setting that keystow passes it, and which launch in a row started it. A command that is still running after ten seconds is killed.

| Case                                                  | What its shim is, and what it does with no version                                             |
| ----------------------------------------------------- | ---------------------------------------------------------------------------------------------- |
| pyenv and rbenv                                       | A script. It leaves its own directory out, searches `PATH` from the front and `exec`s the file |
| rbenv and then pyenv, where both have a shim          | The same, so that two shims have to be passed over                                             |
| asdf, and asdf with `asdf` wrapped by keystow as well | A script that `exec`s `asdf` from `PATH`, which does the same                                  |
| aqua, and aqua with `aqua` wrapped by keystow as well | A link to one program, `aqua-proxy`, which `exec`s `aqua` from `PATH`, which does the same     |
| Volta                                                 | A link to one program, which starts a child with its own directory taken out of `PATH`         |

At the end pyenv has a version set, and its command is started twice. The version's own command prints `KEYSTOW_STARTED`, which has to be the same both times.

The managers are the real ones, at the commits and releases that `run.zsh` names, fetched from GitHub into a throwaway directory and checked against the digests beside them. They and keystow run with a home, a configuration and a `PATH` inside that directory and with nothing else, so nothing of the person who runs it is read or changed, and the directory is removed afterwards.

## Running

On a Mac with Apple silicon, the Command Line Tools and the network:

```sh
swift build
research/version-managers/run.zsh                    # the debug build of this repository
research/version-managers/run.zsh /path/to/keystow   # or another keystow
```
