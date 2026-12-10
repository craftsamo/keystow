# scrypt and the age format in Swift

A probe, for [decision 0005](../../docs/decisions/0005-import-and-backups.md), of what it takes to write and open a file encrypted to a passphrase in the [age format](https://c2sp.org/age), in Swift and with no dependency. The record holds the results and the decision they support.

- `scrypt.swift` is scrypt ([RFC 7914](https://www.rfc-editor.org/rfc/rfc7914)) on CryptoKit's HMAC. `time.swift` checks it against the RFC's test vectors and times it at the parameters of the format.
- `agefile.swift` is the format for one `scrypt` recipient: the header with its stanza and its HMAC, and the payload in chunks of ChaCha20-Poly1305. It encrypts and decrypts standard input, and runs a test vector of the format.

`run.zsh` builds them into `build/`, which git ignores, and then:

1. checks and times scrypt in release mode and in a debug build;
2. has the probe write and the `age` program open, and `age` write and the probe open, payloads of six sizes around the 64 KiB of a chunk, then gives both another passphrase, and a payload with one byte changed;
3. fetches the 25 test vectors for the `scrypt` recipient from [C2SP/CCTV](https://github.com/C2SP/CCTV/tree/main/age) at one commit and runs the probe on each. A vector says whether its file must open, and the probe is right when it opens exactly those that must, to the payload the vector names.

Every payload is made by the script and holds no secret, the passphrases are made-up strings, and everything but the build lies in a throwaway directory that is removed afterwards. No keychain is touched.

## Checking keystow's own code

`check.zsh` sets the code that keystow ships against the `age` program in the same way. It compiles `Sources/KeystowCore/Scrypt.swift` and `AgeFile.swift` with `implementation.swift`, a small command line for the two, has that program and `age` open what the other wrote at the same six sizes, gives both another passphrase, and a payload with one byte changed, and times the sealing and the opening of 1 MiB. keystow itself is not started.

```sh
research/age-format/check.zsh
```

`fetch-vectors.zsh` fetches the test vectors that keystow's own tests run, those for the `scrypt` recipient and for the payload, into [`Tests/KeystowCoreTests/Vectors/age`](../../Tests/KeystowCoreTests/Vectors/age), whose README says what it changes in them.

## Running

On a Mac with the Command Line Tools, curl, and `age` 1.3.0 or later with its `age-plugin-batchpass`, as Homebrew installs it:

```sh
research/age-format/run.zsh
```
