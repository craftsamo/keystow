# Launch measurements

`launch.swift` is a prototype of the path a launch takes, measured for [decision 0004](../../docs/decisions/0004-injection.md). Started through a link named after a wrapped command, it reads the configuration and the repository's declaration, checks that the declaration is allowed, reads the declared items from the store, and replaces itself with the real command found further down `PATH`. It leaves out what adds no Keychain call: variants, `required`, `KEYSTOW_NO_REVEAL` and the checks on a declaration's keys.

It works only in a throwaway directory that `run.zsh` creates: the configuration, the data directory and the store must lie in a `keystow-launch.*` directory, or it refuses to run. `fixture.swift` makes the throwaway store, with twenty items that may reach a launch, one whose exposure keeps it from launches and 300 items in other folders, and records declarations as allowed, as `keystow allow` would. A Keychain call that would ask the user fails instead of showing a dialog, and no value is printed. The real command `check` reports only how many variables reached it.

| Case        | What the launch does                                                                                                |
| ----------- | ------------------------------------------------------------------------------------------------------------------- |
| `true`      | `/usr/bin/true` started directly, for comparison                                                                    |
| `nothing`   | A wrapped `true` in a repository with no declaration: it reads the configuration and the `.env` names, and no store |
| `one`       | The same in a repository whose allowed declaration maps one variable to an item                                     |
| `twenty`    | Twenty variables mapped to twenty items, one by one                                                                 |
| `folder`    | One folder of twenty items, which also holds an item whose exposure keeps it from launches, found among 321 items   |
| `unallowed` | A declaration that is not allowed: the launch hashes it, finds no record, warns and injects nothing                 |

`launchbench.c` is [`research/startup/spawnbench.c`](../startup/spawnbench.c) with a label and a working directory for each case, and it counts the starts that do not exit with 0. `run.zsh` builds the three programs into `build/`, which git ignores, sets up the store, the configuration and the repositories, shows what reaches the real command in each repository, times the cases and removes the store.

## Running

On a Mac with the Command Line Tools:

```sh
research/launch/run.zsh        # 1,000 starts of each case
research/launch/run.zsh 200    # or as many as given
```

## Measuring keystow itself

`measure.zsh` times the built `keystow` in place of the prototype, with the same store, configuration, repositories and cases, so that its figures stand beside the prototype's in decision 0004. It builds `keystow` in release mode and links the wrapped commands to it. The real `true` is a program that does nothing, built into the throwaway directory, so that `PATH` holds nothing outside it.

`keystow` is started with five variables and nothing else: `PATH`, `HOME`, `CFFIXED_USER_HOME`, `XDG_CONFIG_HOME` and `XDG_DATA_HOME`, each inside the throwaway directory. It finds its configuration and its data through `HOME` and the XDG variables, and the login keychain through `CFFIXED_USER_HOME`, so it reads no configuration, store or keychain of the person who runs it.

It times two cases more, which the prototype has no part of: a launch inside a command that stands outside repositories. Both are started with a variable that such a command passed, whose value is the word `passed`, and with `KEYSTOW_PASSED`, which names it, beside the five variables. They are taken in turn with each other, after the six.

| Case       | What the launch does                                                                                   |
| ---------- | ------------------------------------------------------------------------------------------------------ |
| `added`    | In a repository whose declaration maps another variable: it adds that item, and leaves what was passed |
| `replaced` | In the repository of `one`, which maps the passed variable: it sets the item in place of the entry     |

A last group times a launch in a linked worktree, and beside it the same launch in the main worktree. A linked worktree is made of the three files that git writes for one, as [`research/worktrees`](../worktrees) shows them, and its declaration has no record of its own, so it is allowed where its repository's is. The five are taken in turn with each other, with the five variables.

| Case       | What the launch does                                                                                      |
| ---------- | --------------------------------------------------------------------------------------------------------- |
| `main`     | `one` again, in the main worktree                                                                         |
| `linked`   | In a linked worktree of that repository: it reads the three files, finds the repository's record, injects |
| `mainno`   | `unallowed` again, in the main worktree                                                                   |
| `linkedno` | In a linked worktree of that repository: it reads the three files, finds no record and injects nothing    |
| `linked20` | In a linked worktree of the repository of `twenty`: it injects twenty items                               |

On a Mac with Xcode, whose Swift builds the package:

```sh
research/launch/measure.zsh        # 1,000 starts of each case
research/launch/measure.zsh 200    # or as many as given
```

## What an environment that changes costs

`environment.zsh` shows why a launch leaves the environment of a command the same from one start to the next. SwiftPM keeps what it read of a package's manifest under a key that the whole environment goes into. The program builds keystow's own package in a throwaway directory, and then times `swift package describe` and `swift build` with nothing to do, with a variable that has the same value in every start and with one that has another each time. Nothing of keystow is started.

```sh
research/launch/environment.zsh       # 10 starts of each
research/launch/environment.zsh 30    # or as many as given
```
