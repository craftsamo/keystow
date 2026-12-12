# The README's walkthrough, run as it is written

`run.zsh` takes the walkthrough out of the [README](../../README.md), runs its commands in one shell at a pseudo-terminal, as a person types them at a terminal, and holds what each command prints to what the README shows. A command of the walkthrough that no longer does what the README says fails it, and so does a README that shows what keystow does not print.

It reads what stands between the heading `## Walkthrough` and the next heading of that level:

- **A fenced block `console`.** Each line that begins with `$ ` is a command, and the lines after it are what the command prints, on standard output and on standard error. `…` stands for text that differs from run to run, within a line for a part of it and as a whole line for any lines, and `~` for the home directory.
- **`<!-- file: PATH -->`.** The fenced block after it is the content of the file PATH, which the check writes. PATH lies in the home directory.
- **`<!-- types: TEXT -->`.** The next command asks at a prompt that does not echo, and the check types TEXT there.

A command passes when it exits with 0 and prints what the README shows.

## Running

On a Mac with macOS 26 or later and Xcode:

```sh
research/walkthrough/run.zsh           # builds keystow and checks the walkthrough, in about a minute
research/walkthrough/run.zsh record    # prints what each command printed, in the README's form
```

By default the walkthrough runs in a throwaway directory. keystow is started with a home inside that directory and with nothing else of the environment, so it reads no configuration, store or keychain of the person who runs the check. keystow makes its store with the login keychain, which that home has none of, so the helper of the Touch ID tier's check, `research/touch-id/store.swift`, makes the empty store there. The directory and the store are removed afterwards, and `build/`, which git ignores, keeps the compiled helper.

`--keystow FILE` checks that keystow in place of one that it builds.

`--fresh` is for a Mac that is thrown away afterwards, such as a runner of CI: the walkthrough runs in the home of the account itself, with its login keychain and the keystow that `PATH` finds, so keystow makes the store as it does on a Mac that never had it. It refuses a home that holds a store or a configuration of keystow's, and removes nothing that it made.
