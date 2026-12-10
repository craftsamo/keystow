# A protected value, sealed two ways

A prototype, for [decision 0006](../../docs/decisions/0006-touch-id-tier.md), of how keystow keeps a value behind Touch ID: sealed to two keys of the Mac's Secure Enclave and to a recovery key, and opened by either. The record holds the results and the decision they support.

- `format.swift` is the form of a sealed value: an [age](https://c2sp.org/age) file in its armored form with two stanzas. The Mac's stanza is keystow's own, HPKE in its mode with a pre-shared key on CryptoKit, to a P-256 key and an ML-KEM-768 key. The recovery stanza is age's `mlkem768x25519`.
- `main.swift` checks the format with software keys, makes the two keys in the Secure Enclave and a recovery key, seals three made-up values, and opens them with the recovery key alone.
- `guided.swift` is the part that needs the owner of the Mac. It measures what a Touch ID prompt does: what one approval covers, what the dialog says, what cancelling and not answering return, how long an approval lasts, and what a locked screen changes. Each step says what to do, and a step done another way is asked for again.

`run.zsh` builds the program twice into `build/`, which git ignores, so that keys made by one build are used by another, as an upgrade of keystow would use them. It then runs the self-test, the setup by the first build, the guided part by the second, and the recovery, and has the `age` program open each value with the recovery key.

The prototype touches no keychain. Its values are made up, and so is its recovery key, which it writes to a file for `age` to read; keystow would show a recovery key once and keep it nowhere. What restores the keys lies in a throwaway directory that `run.zsh` removes, and without it the keys are gone, since a key of the Secure Enclave lives only in what restores it.

## Running

On a Mac with macOS 26 or later, Touch ID with a finger enrolled, the Command Line Tools, and `age` 1.3.0 or later for the last step:

```sh
research/touch-id/run.zsh          # about four minutes, of which the guided part asks for a touch, a click and a locked screen
research/touch-id/run.zsh silent   # without the guided part: nothing asks for Touch ID
```

The guided part raises Touch ID dialogs in the name of `keystow-touch-id-probe`, and writes what it found to `build/results.txt`.
