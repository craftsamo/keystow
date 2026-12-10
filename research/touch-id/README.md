# A protected value, sealed two ways

A prototype, for [decision 0006](../../docs/decisions/0006-touch-id-tier.md), of how keystow keeps a value behind Touch ID: sealed to two keys of the Mac's Secure Enclave and to a recovery key, and opened by either. The record holds the results and the decision they support.

- `format.swift` is the form of a sealed value: an [age](https://c2sp.org/age) file in its armored form with two stanzas. The Mac's stanza is keystow's own, HPKE in its mode with a pre-shared key on CryptoKit, to a P-256 key and an ML-KEM-768 key. The recovery stanza is age's `mlkem768x25519`.
- `main.swift` checks the format with software keys, makes the two keys in the Secure Enclave and a recovery key, seals three made-up values, and opens them with the recovery key alone.

`run.zsh` builds the program into `build/`, which git ignores, runs the self-test, the setup and the recovery, and has the `age` program open each value with the recovery key.

The prototype touches no keychain. Its values are made up, and so is its recovery key, which it writes to a file for `age` to read; keystow would show a recovery key once and keep it nowhere. What restores the keys lies in a throwaway directory that `run.zsh` removes, and without it the keys are gone, since a key of the Secure Enclave lives only in what restores it.

## Running

On a Mac with macOS 26 or later, the Command Line Tools, and `age` 1.3.0 or later for the last step:

```sh
research/touch-id/run.zsh
```

Nothing in it asks for Touch ID: a key is made, and a value is sealed, without an approval.
