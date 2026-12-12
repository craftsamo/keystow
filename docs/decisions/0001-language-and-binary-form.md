# Implementation language and binary form

Settled on 2026-12-09 in [#9](https://github.com/craftsamo/keystow/issues/9).

## Decision

- keystow is written in **Swift**.
- keystow ships as **one executable**. Started as `keystow`, it is the command-line interface. Started under any other name, through a link named after a wrapped command, it is that command's shim: it gathers the secrets the command should receive and replaces itself with the real command. How wrapped commands and their links are declared is decided in [decision 0004](0004-injection.md).

## Context

keystow reads and writes the Keychain through Security. Its Touch ID tier uses CryptoKit for keys of the Secure Enclave and LocalAuthentication for Touch ID, as [decision 0006](0006-touch-id-tier.md) has it. The shim runs before every launch of a wrapped command, so whatever it costs is paid on every launch. A Homebrew formula has to be able to build keystow from source.

## Why Swift

- Swift calls Security, CryptoKit and LocalAuthentication directly. Any other language would still need Swift code for the Secure Enclave and Touch ID.
- Startup does not separate the compiled languages: a Swift program that prints and exits starts in 1.26 ms, a Rust one in 1.43 ms ([Measurements](#measurements)). What a launch costs beyond that is loading Security, about 1.8 ms, and the Keychain calls themselves. An earlier measurement in [#9](https://github.com/craftsamo/keystow/issues/9) put a process's first `SecItemCopyMatching` at about 12 ms and each later one well under 1 ms, so a launch's cost follows the number of processes it starts more than the language.
- Homebrew builds a Swift package with the Command Line Tools (`uses_from_macos "swift" => :build`), which it asks for whenever it builds from source, so a formula needs no other toolchain ([language-specific formulae](https://docs.brew.sh/Language-Specific-Formulae), [installation](https://docs.brew.sh/Installation)).

## Why one executable

- **Startup.** The shim loads every framework the command-line interface needs. That makes it start 0.1 to 0.25 ms slower than a shim that links only what it needs, a fraction of the first Keychain call that every launch makes.
- **The program the Keychain sees.** A file-based keychain item created without an access object trusts only the program that created it, and any other program that reads its value meets a confirmation dialog ([SecKeychainItemCreateFromContent](<https://developer.apple.com/documentation/security/seckeychainitemcreatefromcontent(_:_:_:_:_:_:_:)>), [SecAccessCreate](<https://developer.apple.com/documentation/security/secaccesscreate(_:_:_:)>)). A link runs the executable it points at, so the shim is the same program as the `keystow` that stored the item. A separate shim would be a second program for every item to trust. A trusted program's entry also carries data to check that the program has not been altered ([SecTrustedApplicationCreateFromPath](<https://developer.apple.com/documentation/security/sectrustedapplicationcreatefrompath(_:_:)>)), so whatever an upgrade does to that trust would happen to two programs.
- **Paths across upgrades.** Homebrew keeps a formula's files under a versioned `Cellar/<name>/<version>` and links its `bin` into the prefix ([Formula Cookbook](https://docs.brew.sh/Formula-Cookbook)). A link can point at the `keystow` on `PATH`, a path that upgrades keep. A separate shim kept off `PATH`, in `libexec`, would be reached through the version-free `opt/<name>/libexec` ([Formula](https://docs.brew.sh/rubydoc/Formula)), a path keystow would have to know for each way of installing it. One kept on `PATH` would add a command that no one types.
- rustup, and mise on macOS and Linux, work this way: their shims are links to their own executable, which acts on the name it was started under ([rustup-init.rs](https://github.com/rust-lang/rustup/blob/master/src/bin/rustup-init.rs), [mise shims](https://mise.jdx.dev/dev-tools/shims.html)).

## Alternatives turned down

- **Rust.** Its `security-framework` crate covers Keychain items ([docs](https://docs.rs/security-framework/latest/security_framework/item/enum.Location.html)), and it starts about as fast as Swift. The Secure Enclave and Touch ID would go through young Swift-bridge crates ([cryptokit-rs](https://docs.rs/cryptokit-rs)) or through Swift code of keystow's own, so keystow would carry two languages.
- **Go.** It reaches the Keychain through cgo ([go-keychain](https://github.com/keybase/go-keychain)) and has no Secure Enclave library.
- **zsh over `/usr/bin/security`.** It needs no build, but every Keychain call is a process that pays the first call's cost again, so a launch slows with each secret it reads. Elsewhere, shims written as shell scripts take 90 to 250 ms per launch ([asdf](https://stratus3d.com/blog/2025/05/02/asdf-performance-improvements), [asdf-direnv#196](https://github.com/asdf-community/asdf-direnv/issues/196), [pyenv#2802](https://github.com/pyenv/pyenv/issues/2802)).
- **A separate shim executable**, as Volta and proto ship ([Volta's shim.rs](https://github.com/volta-cli/volta/blob/main/crates/volta-core/src/shim.rs), [proto workflows](https://moonrepo.dev/docs/proto/workflows)). It saves 0.1 to 0.25 ms per launch, and costs a second program for every item to trust and a second path to keep across upgrades. proto's stated reasons compare its shim with shell-script shims and with Windows, where symlinks need privileges ([proto v0.26](https://moonrepo.dev/blog/proto-v0.26)); neither applies here. Both executables would ship in one formula at one version, so version skew is no reason either way.
- **Shell-script shims that call keystow**, as asdf and pyenv use ([shims.go](https://github.com/asdf-vm/asdf/blob/master/internal/shims/shims.go), [pyenv-rehash](https://github.com/pyenv/pyenv/blob/master/libexec/pyenv-rehash)). Every launch would start a shell as well as keystow.

## Consequences

- Every launch of a wrapped command loads the frameworks the command-line interface needs, which costs 0.1 to 0.25 ms.
- Only the name `keystow` runs the command-line interface; any other name runs the shim.
- A program started under a name other than its link's, as `exec -a` does, is not recognized as a wrapped command. Any shim reached through a link shares this limit ([BusyBox bug 15481](https://web.archive.org/web/20250417080902/https://bugs.busybox.net/show_bug.cgi?id=15481), in the Internet Archive's copy, since BusyBox has closed that bug tracker).
- The shim's code stays a separate part of the source, so it can become an executable of its own if a later measurement calls for one.
- Items have one program to trust. Whether that trust survives an upgrade is for [#10](https://github.com/craftsamo/keystow/issues/10) to find out.

## Measurements

[`research/startup`](../../research/startup) holds the programs and `run.zsh`, which builds and times them. Each program was started 1,000 times with `posix_spawn`, the programs taken in turn so that drift in the machine's load falls on all of them alike. Measured on 2026-12-09 on Apple Silicon with macOS 27.2.1, Swift 6.4.2 and Rust 1.96. No program calls the Keychain.

| Program                                                               | Median ms | 90th percentile ms |
| --------------------------------------------------------------------- | --------: | -----------------: |
| `/usr/bin/true`                                                       |      0.93 |               1.03 |
| Rust, print and exit                                                  |      1.43 |               1.54 |
| Swift, print and exit                                                 |      1.26 |               1.37 |
| `zsh -f -c :`                                                         |      2.45 |               2.70 |
| Swift linking Security                                                |      3.11 |               3.45 |
| Swift linking Security and Foundation                                 |      2.97 |               3.35 |
| Swift linking Security, Foundation, CryptoKit and LocalAuthentication |      3.14 |               3.53 |
| The same with about 6 MB more code that never runs                    |      3.22 |               3.64 |

From one run to the next, a program's median moved by up to 0.2 ms; within a run the programs alternate, so their differences compare.

The Keychain figures above come from the earlier measurement, which timed lookups of a missing item from a zsh loop. The programs here leave the Keychain alone; [decision 0004](0004-injection.md) measures the launch path against a throwaway keychain.
