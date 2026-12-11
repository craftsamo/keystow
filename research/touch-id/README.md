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

## Checking keystow itself, with its owner

`keystow.zsh` runs the built `keystow` against two throwaway stores on this Mac's Secure Enclave, and says after each step whether keystow did what the decision has. `store.swift` makes the stores, which keystow itself makes only with the login keychain, looks into them, and says whether the screen is locked.

The first part needs nobody, and nothing in it asks for Touch ID:

1. An item that is not protected, what `security` and a copy of the store's file give of it, a protected item refused before the store has a recovery key, and `rekey` without a terminal.
2. `keystow rekey` at a terminal: a recovery key on the alternate screen, typed back, and this Mac's keys.
3. What a launch, `security`, a copy of the store's file and a backup get of a protected item.
4. The backup restored into the second store, whose record of keys is then taken away, as on a Mac that never had them. Then `keystow recover` with the recovery key, and `age` with that key.

The second part needs the owner of the Mac, for eight Touch ID dialogs. Before each one the script says what to do with it, and waits for Return:

1. A read after a touch.
2. A dialog that is cancelled, one that nobody answers for a minute, and one behind a locked screen.
3. `keystow run` with two protected items, after one dialog.
4. A read in the store that was recovered.
5. Another recovery key, and the protection taken off an item.

A step whose dialog met another end than the step asks for, as with a touch where a cancel was asked for, is done again, three times at most.

Nobody copies or types a recovery key. keystow takes one from a terminal and from nothing else, so the script starts it at a pseudo-terminal of its own, reads the key that keystow shows there, and types it back. It keeps the key in a file in the throwaway directory, for the later steps and for `age`.

`keystow` is started with a home, a configuration and a `PATH` inside a throwaway directory and with nothing else, so it reads no configuration, store or keychain of the person who runs it. The values are made up, and so are the recovery keys. The directory and both stores are removed afterwards. What the steps found is in `build/keystow-results.txt`, with what keystow said on standard error.

```sh
research/touch-id/keystow.zsh                # a minute alone, then about five minutes with the owner of the Mac
research/touch-id/keystow.zsh preflight      # only the first part
research/touch-id/keystow.zsh --texts FILE   # with what the person is told and asked taken from FILE
```

What the person is told and asked is in English. A file that is given with `--texts` replaces any of it, for a person who reads another language: a line of it is `NAME=TEXT`, for the names that the script has at its top. The verdicts, which the decision quotes, stay as they are.

It needs macOS 26 or later with Xcode, Touch ID with a finger enrolled, and `age` 1.3.0 or later for the steps that use it.
