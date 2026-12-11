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

The prototype's stanza for the Mac's keys is the one that the decision first had, with three arguments. keystow's own has a tag as well, which [#18](https://github.com/craftsamo/keystow/issues/18) added.

## Checking keystow's own code

`check.zsh` sets the code that keystow ships for sealed values against the `age` program. It compiles `Sources/KeystowCore` with `sealed.swift`, a small command line for that code, and then:

1. has keystow's code make a recovery key and `age-keygen -pq` make another, and has each program give the public half of both;
2. has keystow's code seal values of six sizes around the 64 KiB of a chunk to each key, and `age` and keystow's code open them with the key alone;
3. has `age` encrypt the same values to each key, and keystow's code open them;
4. gives both another recovery key, and a sealed value with one character changed.

keystow itself is not started, no keychain is touched, and nothing asks for Touch ID: the keys that stand for a Mac's are keys of software, made for one run. The values are made up, and so are the recovery keys, which lie in a throwaway directory for `age` to read and are removed with it.

```sh
research/touch-id/check.zsh   # needs macOS 26 or later, and age 1.3.0 or later
```

`keys.zsh` runs the code that keystow ships for the Mac's keys on this Mac's Secure Enclave, as far as that goes with nobody there. It compiles `Sources/KeystowCore` with `keys.swift`, a small command line for that code, and then:

1. asks whether Touch ID can be asked for;
2. makes the two keys;
3. asks whose keys the bytes are that restore them, as they were made and changed in eleven ways, each in a process of its own, since CryptoKit ends the process on some bytes;
4. seals a made-up value to the keys, and has it opened with nobody to ask.

Every context is forbidden to show a dialog, so nothing asks for Touch ID: where keystow would ask, the program fails instead. No keychain is touched, and the keys are gone afterwards, since what restores them lies in a throwaway directory. Behind a locked screen the Secure Enclave makes no key, and the run stops at its second step.

```sh
research/touch-id/keys.zsh   # needs macOS 26 or later on a Mac with a Secure Enclave, and its screen unlocked
```
