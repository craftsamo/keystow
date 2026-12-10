# A build from source, and the hardened runtime

`run.zsh` makes two measurements for [decision 0007](../../docs/decisions/0007-license-and-distribution.md), which decides how keystow is installed and signed. The record holds the results.

- **A build from source.** It builds keystow as a Homebrew formula would: `swift package resolve`, then `swift build --configuration release --product keystow`, with caches of their own that start empty, so the dependency is fetched anew. It says how long each step took, how large the executable is, which libraries it links, what its signature is and which macOS it is built for. The keystow that it builds is never run.
- **The hardened runtime.** `launcher.c` stands for a program that starts another one in its own place, as a shim does, `started.c` for the command that it starts, and `inserted.c` for a library that `DYLD_INSERT_LIBRARIES` asks dyld to load into both. The launcher is signed ad hoc in three ways: as the linker signs it, with the hardened runtime, and with the hardened runtime and the entitlement in `dyld-variables.plist`. For each, the script says where the library ran, and whether a variable of dyld's and a variable of another name reached the started program.

Nothing here touches a keychain or raises a dialog. The build writes into a throwaway directory, which the script removes, and the C programs go into `build/`, which git ignores. Whether a debugger attaches to a program under the hardened runtime is not measured: on a Mac that is not set up for development the attempt raises a dialog.

## Running

On a Mac with macOS 26 or later and the Command Line Tools, and with a network connection for the build:

```sh
research/distribution/run.zsh           # both measurements, about half a minute
research/distribution/run.zsh runtime   # the hardened runtime alone
```
