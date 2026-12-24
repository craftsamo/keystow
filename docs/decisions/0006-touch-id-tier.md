# The Touch ID tier

Settled on 2026-12-10 in [#13](https://github.com/craftsamo/keystow/issues/13). The tag of the Mac's stanza, what keystow checks before it asks, the checks of keystow's own code and of keystow itself, how an item is protected, what `keystow rekey`, `keystow recover` and `keystow run` do and what a backup holds of the tier were added on 2026-12-11 in [#18](https://github.com/craftsamo/keystow/issues/18). The copy of a protected value from the interface of [decision 0008](0008-terminal-interface.md) was added on 2026-12-16 in [#76](https://github.com/craftsamo/keystow/issues/76). That a store that has lost its password is given no keys was added on 2026-12-24 in [#89](https://github.com/craftsamo/keystow/issues/89), that a value is sealed to the keys of the moment it is stored on the same day in [#92](https://github.com/craftsamo/keystow/issues/92), and what a replacement of the recovery key that was cut short leaves behind, and how `recover` ends it, on the same day in [#95](https://github.com/craftsamo/keystow/issues/95).

## Decision

- **A protected value is stored sealed.** The data of an item whose exposure is `protected` is an [age](https://c2sp.org/age) file whose payload is the value. Two stanzas open it, each alone: one for the Mac that sealed it, and one for a recovery key.
- **The Mac's stanza is to two keys of its Secure Enclave**, which work only after Touch ID, with a finger that was enrolled when they were made. No password stands in for the finger.
- **A read asks once per command**, in a dialog that says what keystow is about to read, and waits for an answer for 60 seconds at most.
- **A recovery key opens every protected value without the Mac.** keystow makes it, shows its private half once and keeps its public half only, and a store takes no protected value before it has one.
- **Both stanzas hold against a quantum computer.** That takes ML-KEM, and so macOS 26, which [decision 0007](0007-license-and-distribution.md) makes the oldest macOS for keystow as a whole.

`set`, `edit` and `get` work with protected items, `keystow rekey` gives a store its recovery key, `keystow recover` gives a Mac its keys and `keystow run` reads for a command, as [decision 0003](0003-commands.md) lists them, and [decision 0005](0005-import-and-backups.md) says what a backup holds of a protected item.

### A sealed value

- **The item.** A protected item is an item as [decision 0002](0002-keychain-storage.md) lays one out, and only its data differs: where another item has its value, it has the sealed file, in the armored form, which is text. Its name, its fields and its exposure are read as any item's are, so listings ask for nothing.
- **The file** is an age file of version 1 in the strict PEM that the format calls its ASCII armor. Its header has two stanzas, the Mac's and then the recovery key's, and its payload is the value.
- **The Mac's stanza** is keystow's own. Its type is `github.com/craftsamo/keystow/mlkem768p256`, a fully-qualified name, as the format advises for a stanza that is not native. It wraps the file key with HPKE ([RFC 9180](https://www.rfc-editor.org/rfc/rfc9180)) in the mode with a pre-shared key:

  | Part of HPKE       | What it is                                                                   |
  | ------------------ | ---------------------------------------------------------------------------- |
  | KEM                | DHKEM(P-256, HKDF-SHA256), to the Mac's P-256 key                            |
  | KDF and AEAD       | HKDF-SHA256 and ChaCha20-Poly1305                                            |
  | `info`             | the stanza's type                                                            |
  | The pre-shared key | the shared secret of an ML-KEM-768 encapsulation to the Mac's ML-KEM-768 key |
  | Its identifier     | that encapsulation                                                           |

  The stanza has four arguments: its type, a tag of 4 bytes, the encapsulation of 1,088 bytes, and HPKE's encapsulated key, an uncompressed point of 65 bytes, the last three in the format's base64. Its body is the 32 bytes that HPKE makes of the file key.

- **The tag** says which keys the Mac's stanza is for, to whoever has their public halves. It is computed as the format's tagged recipient types compute theirs:

  ```
  tag = HKDF-Extract-SHA-256(ikm = enc || SHA-256(curve || lattice)[:4], salt = type)[:4]
  ```

  `enc` is HPKE's encapsulated key, `curve` the Mac's P-256 public key as an uncompressed point, `lattice` its ML-KEM-768 public key, and `type` the stanza's type.

- **The recovery stanza** is age's `mlkem768x25519`: HPKE in its base mode with ML-KEM-768 and X25519.
- **The Mac's keys** are a P-256 key for key agreement and an ML-KEM-768 key, which CryptoKit makes in the Secure Enclave under an access control of `.privateKeyUsage` and `.biometryCurrentSet`. A store has one pair. What restores them, the `dataRepresentation` of each, is kept in the store beside the items, together with the recovery key's public half, in a record that no listing shows ([decision 0002](0002-keychain-storage.md)). None of the three is a secret, and neither is the note that lies beside the record while the recovery key is replaced ([The recovery key](#the-recovery-key)).
- **Sealing asks for nothing.** A value is sealed to public halves, so protecting a value, and replacing a protected one, need no Touch ID.

### Protecting an item

- **`--exposure protected`**, on `set` and on `edit`, protects an item: `set` stores its value sealed, and `edit` seals the value that the item has. `set --replace` and `import --replace` seal the new value of a protected item.
- **A store that cannot seal takes no protected value.** Without a recovery key the command exits with 7 and names `keystow rekey`. With keys that are not this Mac's own it names `keystow recover`, since this Mac could not open what it sealed. It refuses before it asks for a value or writes anything. The value is sealed to the keys and the recovery key that the store has when it is stored, which `rekey` may have replaced while the command waited for it.
- **Taking the protection off** is `edit` with another exposure. The value is opened, after a dialog that says that the protection is taken off the item, and stored unsealed. `set --replace` with another exposure stores the new value unsealed and opens nothing, so it asks for nothing.
- **`check` reports each protected item that this Mac's keys do not open**, as far as that shows without a dialog: the store has no record of keys, or one that this version cannot read, its keys are not this Mac's own, the item is sealed to other keys, or what it holds is no sealed value. It reports a replacement of the recovery key that was cut short as well.

### Reading for a command

- **A protected item is never injected.** A launch and `keystow export` pass an item only when its exposure is `inject` ([decision 0004](0004-injection.md)), so a protected item reaches a command through `get`, or through `keystow run`, which names it.
- **`keystow run VAR=NAME... -- COMMAND [ARGUMENT...]`** starts COMMAND with each variable VAR set to the value of the item NAME, whatever the item's exposure. However many protected items it names, there is one dialog, and its reason names what is read and the command that it is for, by the last part of the command's path.
- **The command line is what is asked for.** A variable that the environment holds already is set to the item's value, where a launch leaves such a variable alone. COMMAND is found before anything is read, so nobody is asked for a touch for a command that is not there, and keystow then replaces itself with it.
- **Where it starts no command it exits as a launch does**: with 125 for a missing item, an item that cannot be read, a read that is not approved or cannot be asked for, and `KEYSTOW_NO_REVEAL`, with 126 for a command that cannot be run, and with 127 for one that is not there.

### What a read asks

- **First, what needs no dialog.** keystow checks that the store has a record of keys, that the keys are this Secure Enclave's own to use, that each value it is to open is sealed to them, which its tag says, and that Touch ID can be asked for. A read that fails one of these exits with 7 and raises no dialog.
- **Once per command.** Before it opens the first protected value, keystow asks for the right to use the keys, with `LAContext.evaluateAccessControl`, and gives a reason that says what it is about to read: the item's name, or how many items when there are several, and under `run` the command that they are for. `edit` says that the protection is taken off the item, and `rekey` that the items are sealed to a new recovery key. macOS shows the reason inside a sentence of its own, which names the program that asks: in English, `"keystow" is trying to <reason>.`
- **No dialog after that one.** keystow then forbids the context to show a dialog, so that an operation which would ask again fails instead, opens the values, and invalidates the context, which gives the approval up.
- **Sixty seconds.** A dialog that has no answer after 60 seconds is taken down, by invalidating its context.
- **What a read exits with**, in the codes of [decision 0003](0003-commands.md):

  | Code | When                                                                                                                                                                                                                                                                                                                                                                                                                                       |
  | ---- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
  | 3    | The read was not approved: the dialog was cancelled, had no answer in 60 seconds, met no finger that Touch ID knows, or was taken away by macOS, which happens at once behind a locked screen.                                                                                                                                                                                                                                             |
  | 7    | The read could not be asked for, or the keys do not open the value. Before a dialog: the store has no keys for this Mac, its keys are another Mac's, the value is sealed to other keys, no Touch ID is in reach, no finger is enrolled, or Touch ID is locked after tries that failed. After an approval: the keys refuse to work, as they do once fingers were added or removed. The message says which, and when recovery is the way on. |

- **Whatever opens a protected value asks**: `get`, `run`, `edit` when it takes an item's protection off, `rekey` when it replaces the recovery key of a store that holds protected items, and a copy of a protected item's value in the interface of [decision 0008](0008-terminal-interface.md), whose one dialog gives the reason of the copy. Listing, renaming, removing, backing up and restoring open nothing, and ask for nothing. `recover` opens with the recovery key, and asks only where what was typed leaves a value closed that this Mac's own keys may open.

### The recovery key

- **What it is.** An identity of age's post-quantum kind: 32 random bytes, written as `AGE-SECRET-KEY-PQ-1…` in 77 characters that end in a checksum. Its public half is an `age1pq1…` recipient of 1,959 characters.
- **How it is made.** `keystow rekey` makes it and shows the private half once: on the terminal, never on standard output, in a file or in a message, and on the terminal's alternate screen, as a pager shows its text, so that it does not stay in the scrollback. It then asks for the key to be typed back, without echo, and goes on only when what was typed is the key: after a try that fails it shows the key again, and after three it exits with 6 with nothing changed. It keeps the public half in the store and the private half nowhere.
- **At a terminal, and one that can show a text once.** A recovery key is never read from standard input or a file, so `rekey` exits with 1 without a terminal. A terminal that names itself `dumb` in `TERM`, or not at all, has no alternate screen, and `rekey` shows no key there: it exits with 1 as well.
- **A key that exists already** is typed in, with `keystow rekey --existing`, instead of a new one being made: the key of another Mac's store, so that one key serves them all, or one that `age-keygen -pq` made. It has three tries too, and each try that fails says whether a character was wrong or the text is no key.
- **First of all.** A store takes no protected value before it has a recovery key. On a store that has no keys, `rekey` also makes the Mac's two keys, which asks for nothing but needs a Mac on which Touch ID can be asked for, and it creates the store when there is none.
- **Recovering.** `keystow recover` is for a Mac whose keys do not open the store's protected values: after a store came from another Mac, after fingers were added or removed, and for a new store that is to share a recovery key that exists. The person types the recovery key at the terminal, with three tries, and keystow tries it on every protected value. It names each one that the key does not open, and asks for another key, for as long as a value is closed and a key is typed. It then records a new pair of keys for that Mac with the recovery key, and seals each value that was opened again to both. It needs a Mac on which Touch ID can be asked for, which alone makes keys.
- **What no typed key opens.** An empty line says that there is no further key. When no typed key opened anything, none is a key of this store, and the command exits with 11 and has changed nothing. Otherwise a closed value that is sealed to this Mac's own keys is opened with those, after one touch, before the new pair takes their place. A touch that is not approved ends the command with nothing changed.
- **When the Mac's keys refuse after that touch**, they may work again, where a finger was added, once it is removed, but not once they are replaced. The command says so, and asks once more for a key, or for Return to replace them all the same. A prompt that is closed there leaves everything as it was.
- **What is still closed then stays exactly as it is**, and so does a damaged item: one that holds no sealed value, or one whose content was changed after it was sealed, which shows when a key fits it and the rest does not. The command recovers the others, says how many it left, and exits with 11. It can be run again with the key that was missing.
- **Which key becomes the store's**, when several were typed: of those that opened a value, the one that a replacement which was cut short was to record, else the one that the record names, else the last one. The command says which it is, by its number. With one key typed it says so when that is not the one that the replacement was to record, or not the one that the store had.
- **Replacing it** takes Touch ID on a Mac whose keys work: `rekey` on a store that has a recovery key opens every protected value, under one dialog, and seals each again to the Mac's keys and to the new recovery key. A store that holds no protected item gets its new key with nothing asked.
- **In what order.** The dialog comes before the new key is shown. Once its owner has the key, keystow reads the store again, and leaves it as it is, with exit code 1, when its keys or its protected items changed meanwhile. It then leaves a note in the store, that a replacement is under way and the public half of the new key, seals one value at a time, records the new key once every value is sealed to it, and removes the note. After a keychain error it says that nothing was changed only when it has read back that nothing was. Otherwise it lists what it had sealed, and says to keep both keys, since `keystow rekey --existing` finishes with the new one.
- **A replacement that was cut short**, by an error or because the process was ended, leaves the note. `check` reports it, as `rekey-unfinished`, until every value is sealed to one key: `keystow rekey --existing` sees to that after a touch, and `keystow recover`, with both keys, where this Mac's keys do not open the values.
- **A backup that was made before** holds its protected items sealed to the key that was replaced, so `rekey` says to keep that key for as long as the backup.
- **What stops `rekey` before it asks for anything.** Keys that are not this Mac's own, a value sealed to other keys, and protected items in a store with no record of keys: each exits with 7 and names `keystow recover`. An item that this version cannot read, of which it cannot tell whether it is protected, and a protected item that holds no sealed value: each exits with 7 and names the item. A store that has lost its password ([decision 0002](0002-keychain-storage.md)) stops `rekey` and `recover` alike: each exits with 7 and names `keystow backup`.
- **Without keystow.** The `age` program opens a sealed value with the recovery key: it reads the armored form, takes the stanza it knows and passes over the other.

## Context

Some secrets must never be read silently ([#8](https://github.com/craftsamo/keystow/issues/8)): a private key acts as its owner, and a mnemonic phrase yields every key derived from it. keystow's store cannot guard them. Every item in it lets any program of the user decrypt it, because automations read their secrets with no one there, and a build from source cannot carry the entitlement that the data protection keychain asks for ([decision 0002](0002-keychain-storage.md)). A file-based keychain has no access control that asks for a finger either: protection with biometrics exists in the data protection keychain alone ([TN3137](https://developer.apple.com/documentation/technotes/tn3137-on-mac-keychains)).

So a protected value has to be ciphertext before it reaches the store, under a key that works only with a finger on the sensor. A key that one Mac's hardware alone can use is lost with that Mac, so the value needs a second way in that does not pass through it.

## Why keys of the Secure Enclave, used by keystow itself

- CryptoKit makes a key in the Secure Enclave under an access control, and what it hands back is "an encrypted block that only the same Secure Enclave can later use to restore the key" ([Storing CryptoKit keys in the keychain](https://developer.apple.com/documentation/cryptokit/storing-cryptokit-keys-in-the-keychain)). The key is kept wherever that block is kept, so it needs no keychain that asks for an entitlement.
- The prototype made such keys, and used them after Touch ID, from an executable with the linker's ad-hoc signature and no entitlement, which is what Homebrew builds ([decision 0002](0002-keychain-storage.md)). Keys that one build made were used by another with another code hash, so an upgrade keeps them ([The prototype](#the-prototype)).
- Nothing more is installed, and keystow holds the `LAContext`, so one approval can serve a whole command.
- The price is that the block is no secret. Any process of the user can read it from the store and ask the Secure Enclave for the same operation, so the dialog is the only gate. The [threat model](#threat-model) says what that leaves open.

## Why two keys for the Mac, and a stanza of keystow's own

- age 1.4.0, of 2026-12-01, calls keys on X25519 legacy: "we don't believe age's original X25519-based keys are up to that job anymore". It makes post-quantum keys by default, warns on every use of another, and is to refuse to encrypt to one ([release notes](https://github.com/FiloSottile/age/releases/tag/v1.4.0), [age and post-quantum cryptography](https://age-encryption.org/pq-warning)). A protected value is a secret of lasting worth, a recovery key is kept for years, and a copy of a ciphertext that is taken today can be opened whenever its curve is broken. A P-256 key of the Secure Enclave is such a curve.
- So each stanza pairs ML-KEM-768 with a curve, and stays closed for as long as either holds: ML-KEM is young, and the curves are what a quantum computer breaks. CryptoKit has ML-KEM, Secure Enclave keys for it and X-Wing, the pair of ML-KEM-768 and X25519, from macOS 26 on.
- The Secure Enclave has no key that is both at once, and CryptoKit's HPKE has no KEM that pairs ML-KEM with P-256. RFC 9180 names the way to join them: with a pre-shared key, HPKE's secrecy is "preserved through the use of a pre-shared key" when "a non-quantum-resistant KEM used with HPKE is broken by a quantum computer" ([section 9.1.1](https://www.rfc-editor.org/rfc/rfc9180#section-9.1.1)). The shared secret of the ML-KEM encapsulation is that pre-shared key, and every step is CryptoKit's.
- The stanza that age itself writes for hardware keys, `mlkem768p256tagv2`, would have other programs read keystow's files. But it replaced `mlkem768p256tag` on 2026-12-01, its specification was a draft on 2026-12-10, and the format's test vectors hold none for it ([C2SP#402](https://github.com/C2SP/C2SP/pull/402), [CCTV](https://github.com/C2SP/CCTV/tree/main/age/testdata)). Its KEM is not in CryptoKit's HPKE, so keystow would carry an HPKE of its own.
- Only the Mac that wrote the Mac's stanza can ever read it. The stanza that other programs read, the recovery key's, is age's own.

## Why the Mac's stanza has a tag

- A store can hold values that its Mac's keys do not open: a backup of one Mac restored into the store of another that shares its recovery key, or an older backup restored after the keys were made anew. Without a tag, that shows only when the keys fail, which is after a touch.
- The age format has tags for this. Its tagged recipient types "are designed for hardware keys, where decryption potentially requires user presence. With knowledge of the public key, it is possible to check if a stanza was addressed to a specific recipient before attempting decryption" ([age](https://c2sp.org/age)). keystow's tag is theirs, over both of the Mac's public halves.
- The public halves are in the store's record of its keys, so keystow can tell before it asks for anything that a value is sealed to other keys, and say that recovery is the way on.
- The tag gives nothing away that the store does not hold beside it, and HPKE does not cover it. The header's MAC does, as it covers every argument: a tag that was changed closes the value.

## Why keystow checks before it asks

- A touch should not be asked for a read that cannot work. Most of what stops a read shows without a dialog: a store with no record of keys, keys of another Mac, a value sealed to other keys, and a Mac on which Touch ID cannot be asked for.
- **Restoring a key shows nothing.** CryptoKit restores a key from its bytes without asking the Secure Enclave: a key came back from bytes with one bit changed, with the public half that the changed bytes held ([The Mac's keys, with nobody there](#the-macs-keys-with-nobody-there)).
- **A private operation that may show no dialog does.** Under a context that is forbidden to show one, a key of this Secure Enclave fails for want of an approval, with `LAError.notInteractive`, and bytes that are not its own to use fail as the Secure Enclave's refusal, with `TKErrorCodeCorruptedData`, in milliseconds. keystow tries one such operation of each key and reads which it was.
- **`LAContext.canEvaluatePolicy`** says whether Touch ID can be asked for, and [`LAError.Code`](https://developer.apple.com/documentation/localauthentication/laerror-swift.struct/code) why not: no biometry in reach, no finger enrolled, or biometry "locked because there were too many failed attempts".
- **One thing is expected to show only after a touch**: keys that no longer work because fingers were added or removed. The dialog is evaluated against an access control that names no finger, so a finger that was enrolled later should be approved, and the keys should then refuse. keystow takes keys that refuse after an approval for that. It was not measured, since it would change how the Mac of the measurements unlocks.

## Why one age file, in the armored form

- Both stanzas wrap one file key under one header, whose MAC covers them both, so the two ways in open the same value or neither.
- The `age` program opens the file with the recovery key, so recovery does not depend on keystow. An implementation "MUST ignore unrecognized stanzas", and the format's test vectors hold a file with a stanza of an unknown type beside an `mlkem768x25519` one ([age](https://c2sp.org/age), [CCTV](https://github.com/C2SP/CCTV/tree/main/age/testdata)).
- The armored form is text. An item's data stays text, as decision 0002 has it, and a document of [decision 0005](0005-import-and-backups.md) can hold a sealed value as it is stored.
- keystow reads and writes the age format already (decision 0005). The tier adds two stanzas, the armor and the keys' Bech32 to that code.

## Why one prompt per command, asked for ahead

- One approval covers every operation of its `LAContext`. In the prototype one touch opened three values with both keys, and the context still opened values a minute and a half later. A second context asked again.
- A process that means harm therefore gets every protected value from one approval, whatever keystow does in its own process. A prompt per value would cost the person a touch per value and cost such a process nothing.
- Left to itself, CryptoKit asks at the first operation, and the dialog says only that the program "needs to authenticate to continue", as a user of age-plugin-se wrote it down ([fnox discussion 756](https://github.com/jdx/fnox/discussions/756)). Asking ahead with `evaluateAccessControl` puts keystow's reason into the dialog, as `"<appname>" is trying to <localized reason>.` (the header of LocalAuthentication), and its outcomes are the documented errors of LocalAuthentication ([LAError](https://developer.apple.com/documentation/localauthentication/laerror-swift.struct)).
- With `interactionNotAllowed` set after the approval, no second dialog can come from an operation that keystow did not foresee: it fails with `LAError.notInteractive` instead.
- Invalidating the context ends the approval, so keystow holds one no longer than the read takes.

## Why the fingers enrolled then, and no password

- `.biometryCurrentSet` is "invalidated if fingers are added or removed", `.biometryAny` is "still accessible by Touch ID if fingers are added or removed", and `.userPresence` takes "either biometry or passcode" ([biometryCurrentSet](https://developer.apple.com/documentation/security/secaccesscontrolcreateflags/biometrycurrentset), [biometryAny](https://developer.apple.com/documentation/security/secaccesscontrolcreateflags/biometryany), [userPresence](https://developer.apple.com/documentation/security/secaccesscontrolcreateflags/userpresence)).
- macOS enrolls a finger for whoever enters the login password ([Use Touch ID on Mac](https://support.apple.com/guide/mac-help/use-touch-id-mchl16fbf90a/mac)). With any enrolled finger, whoever knows that password and sits at the Mac enrolls a finger of their own and reads. With the password in a finger's place, the password alone reads, and a password can be watched, guessed or phished.
- With the fingers enrolled then, neither works. The price is that a finger added or removed stops the keys from working, until the values are recovered or, as age-plugin-se notes of such keys, the added finger is removed ([README](https://github.com/remko/age-plugin-se/blob/v0.3.0/README.md)). The recovery key is there for it.
- A Mac with no Touch ID in reach reads no protected value. The tier is for secrets that a person uses at the Mac.

## Why a dialog whenever a read is asked for, and 60 seconds

- keystow cannot tell an automation from a tool that a person uses without a terminal, such as the helper of a graphical Git client. A Touch ID dialog needs no terminal, and such a tool is where it serves best.
- Two things keep an automation from waiting for an answer that never comes. Behind a locked screen macOS refuses the dialog at once, and with it the read. And a dialog that nobody answers is taken down after 60 seconds, long enough to notice it, read it and reach the sensor.
- The two exit codes tell a script what happened without its reading a message: 3 when someone could have approved and did not, 7 when asking again will not help until something changes.

## Why keystow makes the recovery key, and has it typed back

- The recovery key is the one way back when the Mac is lost, or when its fingers change. A copy that does not work must show on the day it is made, not on the day it is needed, so keystow has it typed back. Its Bech32 checksum finds any slip of up to four characters in a key of this length ([BIP173](https://github.com/bitcoin/bips/blob/master/bip-0173.mediawiki)).
- keystow keeps the public half, which seals, and never the private half, which opens. A private half that lay on the Mac would be read by any process of the user, and the tier would guard nothing.
- A terminal keeps what was printed in its scrollback, and some terminals save that to disk (decision 0003). The alternate screen is not part of the scrollback, so the key is gone from the terminal once it was typed back.
- The key is age's own kind, so `age-keygen -pq` makes one too, and whoever would rather make it elsewhere types it in. Typing a key in is also how a second Mac's store comes to share the first one's key, so a person keeps one key, not one per Mac.
- A terminal with no alternate screen keeps what it prints, in a buffer or in a log. One that names itself `dumb`, as a shell that runs in an editor's buffer may, is such a terminal, and so is one that names itself not at all. keystow shows no key there, and a key that was made elsewhere can still be typed in.

## Why the dialog comes before the new key

- Keys that no longer work because fingers were added or removed show only after a touch ([Why keystow checks before it asks](#why-keystow-checks-before-it-asks)). With the key shown first, its owner would hold a new key, and might have discarded the old one, at the moment the Mac's keys refuse. The old key is then the only way to the values.
- A dialog that is cancelled, or that nobody answers, likewise leaves no key behind that was shown and never recorded.
- The price is that the values that were opened stay in keystow's memory while its owner copies the key, and that the store can change meanwhile. So keystow reads the store again before it writes, and leaves a store that changed as it is: sealing what it opened would put an old value over a new one.
- The record is written last, so that it never names a key to which a value is not sealed. Which recovery key a value is sealed to does not show, its stanza having no tag ([age](https://c2sp.org/age)). After a failure part way keystow therefore says what it sealed, and `rekey --existing` seals every value again, the ones that are sealed to the key already among them.
- A process that is ended part way says nothing. So the note is written before the first value, and is there until the record names the new key. It lies beside the record and is no part of it: a version up to 0.3.1 refuses a record that holds more than it knows, and every protected item with it, but does not see an entry that it does not ask for.

## Why `run`, and no dialog in a launch

- A launch reads what a declaration names, whenever a wrapped command starts. A dialog there would come when nobody asked for one, for a secret that the command may not use, and the [threat model](#threat-model) has the moment of a dialog as the check that a person has. So a launch passes no protected item, and a protected item goes to a command only when a person names it on a command line.
- `get` covers a command that takes its secret on standard input or as text. `run` is for the many that take it from their environment, and it asks once for a command that needs several.
- `op run -- <command>`, `aws-vault exec <profile> -- <command>` and `dotenvx run -- <command>` put their own arguments before the `--` and the command after it ([op run](https://developer.1password.com/docs/cli/reference/commands/run/), [aws-vault](https://github.com/99designs/aws-vault/blob/master/README.md), [dotenvx run](https://dotenvx.com/docs/cli/run)). `run` does the same, and takes everything from its first variable on as it is written, so that an option after the `--` is the command's.
- It exits as a launch does, with the codes of GNU `env`, since it is the same kind of thing to a script: a command that was started, or one of three reasons why none was ([env](https://www.gnu.org/software/coreutils/manual/html_node/env-invocation.html)).

## Why `recover` records the new keys first

- What restores a key of the Secure Enclave exists nowhere but where keystow puts it. A value that was sealed to a pair whose record was never written would open with the recovery key alone, so the record of the new pair comes before the first value.
- A failure after that leaves values of two pairs in the store. The ones that the recorded pair does not open show by their tag, `check` reports them, and running `recover` again opens every value with the recovery key and seals them all to one pair.

## Why `recover` takes more than one key

- After a replacement that was cut short no one key opens every value, and nothing shows which key opens which. Up to 0.3.1 `recover` took one key and exited with 11 for either of the two, so a person who held both was left with the `age` program. A backup from before a replacement, restored beside newer items, leads to the same place.
- One value that no key opened kept all the others from being recovered. What stays closed is therefore left as it was, and nothing of it is removed or written over, so that a key which turns up later still opens it.
- The command gives the Mac new keys. An item that the old ones alone could open, because its recovery key was not typed, would lose its last way in without anyone having said so. Whether those keys still work shows only after a touch ([Why keystow checks before it asks](#why-keystow-checks-before-it-asks)), so the command asks for one there, and nowhere else. Where they refuse, only the person knows whether a finger was added that can be removed again, so the person decides whether the keys are given up.
- Damage is named as damage, since no further key would help. It shows once a key has unwrapped the file key, and the header's MAC or the payload then fails. A recovery stanza that was itself changed looks like one for another key.

## Alternatives turned down

- **A signed helper with a biometric item in the data protection keychain**: the one design in which other processes can neither read the item nor raise its prompt. It needs a paid Apple Developer account and a signed bundle with a provisioning profile, which decision 0002 turned down for a build from source.
- **Running `age` with age-plugin-se**: two more programs, of which Homebrew ships the plugin for macOS 26 only, a prompt per value, since each value is a process of its own, and every value handed to whichever program `PATH` finds under those names (decision 0005).
- **Keys on curves alone**, X25519 for recovery and P-256 for the Mac: they would run on macOS 15, and `age` 1.4.0 warns at every use of them.
- **ML-KEM alone for the Mac**: one algorithm, standardized in 2024, with nothing behind it.
- **age's stanza for hardware keys**: a draft that changed in the month of this decision, with no test vectors, and an HPKE of keystow's own.
- **A stanza for the Mac with no tag**, as this record first had it: whether a value is sealed to this Mac's keys would show only after a touch.
- **A stanza of the Mac's and a separate file for recovery**: nothing would hold the two to one value.
- **One key for the whole store, wrapped once**, with the values under it: `age` could not open a value, and recovery would need keystow.
- **The item's name sealed with its value**, so that a sealed value cannot be put under another name: `mv` would then need Touch ID, and a process that can write to the store can remove an item anyway.
- **A prompt per value**: more touches, and no protection, as above.
- **Letting CryptoKit ask by itself**: a dialog in the system's words, which says nothing of what is read.
- **Any enrolled finger, or the password in a finger's place**: the login password would then be enough, as above.
- **Asking only at a terminal**: a tool without a terminal that a person uses could read no protected value.
- **No limit on the dialog**: an automation that met a protected item would wait until someone came.
- **A recovery key that the person makes, of which keystow takes the public half**: keystow could not tell whether its owner holds the private half.
- **A recovery passphrase**: an age file for a passphrase has one `scrypt` stanza, which "MUST be the only stanza in the header", so it cannot stand beside the Mac's.
- **Keeping the recovery key for the person**, in the login keychain or in iCloud Keychain: on the Mac, it would open every value for any process of the user.
- **Showing the recovery key in the scrollback, or writing it to a file**: it would stay on the Mac.
- **Passing protected items in a launch, after a dialog**: a dialog whenever a wrapped command starts, whether or not anyone is there and whether or not the command uses the secret.
- **Showing a new recovery key before the dialog**: a dialog that is not approved, or keys that refuse after it, would leave its owner with a key that opens nothing, and perhaps without the old one.
- **Sealing every value to the old and the new recovery key first**, then recording the new one, and then taking the old one out: at every moment one key would open everything. But each value would have a third stanza for a while, which no version up to 0.3.1 reads, and would be written twice, and the stores that were cut short before would need what `recover` does now all the same.
- **The note inside the record of the keys**: a version up to 0.3.1 would then read no protected item of the store.
- **A recovery stanza that tells its key by a tag**: the stanza is age's own and has none, and the `age` program has to read it.
- **Recovering nothing while one item stays closed**, as up to 0.3.1: one damaged item would keep every other from its owner.
- **Leaving a value alone that is sealed to the recovery key already**, when `rekey --existing` is given the key that the store has: after a replacement that stopped part way the values differ in the key that they are sealed to, and nothing shows which.
- **Protection without a recovery key**: a finger added to the Mac would be enough to lose every value.

## Threat model

What the tier is for: no process reads a protected value unless a person at the Mac approves, with a finger, at that moment. What follows holds with the Mac unlocked, and where a locked screen changes something, it says so.

- **Without a touch, nothing opens a protected value.** What any process of the user reads from the store, through keystow, through `security` or through the Keychain APIs, is the sealed file, and so is what a copy of the store's file holds. Opening it takes the Mac's Secure Enclave and a finger, or the recovery key.
- **The login password does not stand in for the finger**, and neither does a finger that was enrolled later.
- **A backup is no way around the finger.** It holds a protected value as the store does, sealed, so its passphrase opens none, and what a reader of a backup has of a protected item is what a reader of the store has.
- **A quantum computer** that breaks P-256 and X25519 opens neither stanza: each needs ML-KEM-768 broken as well.
- **Any process of the user can raise the dialog.** It reads from the store what restores the keys, and asks the Secure Enclave itself, or it runs keystow. The dialog names the program that asks, and a program names itself as it likes.
- **A touch approves a process, not a value.** The process that got the approval can open every protected value of the store, the ones stored later included, for as long as it keeps its context. keystow asks for what a command names, opens that and gives the approval up; a program of another making is held by nothing of the kind. So the check that a person has is the moment: a dialog that comes when they asked for nothing is one to cancel.
- **With the screen locked, no approval can be had.** Asking fails at once, and no dialog waits behind the lock. But a lock does not end an approval: a process that was approved before the screen was locked still opens values behind it.
- **After an approved read, the value is where the command put it**, as decision 0003 says of `get`: on a terminal, in a pipe, in a variable. Under `run` it is in the environment of the command, which the processes that the command starts inherit. It is also in keystow's memory while the command runs, which for `rekey` is as long as its owner takes over the new key. keystow is not built with the hardened runtime ([decision 0007](0007-license-and-distribution.md)), so a debugger may attach to it, for which macOS asks an administrator's password once in a login session, and not at all on a Mac that is set up for development (`DevToolsSecurity(8)`).
- **The tier guards secrecy, not the store.** A process of the user can remove a protected item or put another sealed value in its place, as it can with any item. It can change the store's record of its keys as well, so that values sealed afterwards are sealed to keys of its choosing. And it can put another program where keystow is, since Homebrew's prefix is its user's to write, or ahead of it on `PATH`; such a program gets whatever the person then approves.
- **Whoever holds the recovery key and a sealed value opens it**, anywhere and with no finger. That is what the key is for, and why keystow keeps it nowhere. The key is in keystow's memory, and passes the keyboard, when it is made, when it is typed back and when a Mac is recovered.
- **Other users of the Mac** are kept from the store itself, as decision 0002 says. An administrator can run code as the user, and is then one more process of the user.
- **Not covered**: a person who is made to touch the sensor, and a Mac whose system an attacker has changed.

## Consequences

- The tier needs macOS 26, and with it keystow as a whole does: Homebrew builds keystow against the SDK of the Mac's own macOS, and an SDK without ML-KEM does not compile it ([decision 0007](0007-license-and-distribution.md)).
- A read of protected values costs one touch, about 0.2 s for the first value after it and about 10 ms for each of the others.
- A finger added or removed, a Secure Enclave that was reset and another Mac all lead to recovery. A person who has lost the recovery key replaces it while the Mac's keys still work; one who has lost both has lost the values, since keystow keeps no copy.
- A sealed value takes about 4,500 bytes of the store beyond the value's own, most of them the two encapsulations of ML-KEM-768.
- A store's record of its keys is useless on another Mac, and nothing of it is a secret. A backup holds it beside the sealed values ([decision 0005](0005-import-and-backups.md)): restored on the Mac that made it, a backup needs nothing more, and restored elsewhere it needs the recovery key.
- The exit codes 3 and 7 gain the conditions above in decision 0003's table.
- The stanza's type names this repository. A change to how the stanza is made gets a new type, and keystow keeps reading the old one.
- The Mac's stanza is keystow's to keep right, since no other program reads it: its tests run the same code with software keys in place of the Secure Enclave's, and the check of keystow itself runs it with the real ones ([keystow itself, with its owner](#keystow-itself-with-its-owner)). The recovery stanza, the armor and the header have the format's test vectors, and a check sets them against `age` ([keystow's own code](#keystows-own-code)).
- CryptoKit ends the process on some bytes that are no representation of a key of the Secure Enclave, where keystow would say that the keys are not this Mac's. Nothing that keystow writes has that shape, so only a record that another program changed can end keystow that way.
- A replacement of the recovery key that was cut short leaves the store's record naming the old key while some values are sealed to the new one. Both keys are worth keeping until `check` reports neither that nor a protected item that is sealed to other keys. A store that 0.3.1 or an earlier version left so has no note, and `check` finds nothing there, but `keystow rekey --existing` and `keystow recover` end it the same way.
- An item that `recover` left closed opens with its recovery key alone. For a damaged one there is nothing to recover, and `keystow rm` removes it.

## The prototype

[`research/touch-id`](../../research/touch-id) holds the prototype and `run.zsh`. It seals three made-up values as [A sealed value](#a-sealed-value) has them, to two keys that it makes in the Secure Enclave and to a recovery key of its own making, and opens them with Touch ID and with the recovery key alone. `run.zsh` builds the program twice, with code hashes that differ: the first build makes the keys and seals, and the rebuilt one opens, as an upgraded keystow would. No keychain is touched. Run on 2026-12-10 on Apple silicon with macOS 27.2.1, Swift 6.4.2 and `age` 1.3.1, the part that asks for Touch ID once, with the owner of the Mac at it.

- **The format.** With software keys in place of the Secure Enclave's, a value opened with the Mac's two keys and with the recovery key, with no other key of any of the three kinds, and not after one character of its header or of its payload was changed. A value of 18 bytes was sealed as 4,545 bytes of text.
- **Keys and sealing ask for nothing.** Over four runs the two keys were made in 5 to 31 ms each, by an executable with the linker's ad-hoc signature and no entitlement, and 569 and 1,734 bytes restore them. A value was sealed in under a millisecond. No dialog came up.
- **One approval, three values.** Asked for ahead with a reason that held a number, the dialog was approved with a touch, and the person typed the number back, so the dialog shows the reason. With no further dialog allowed, the three values then opened, the first in 185 ms and the others in 9 ms each: 1 ms to restore the two keys, 2 ms for the operation of the ML-KEM-768 key and 5 ms for that of the P-256 key.
- **Another build's keys.** The program that opened the values was the rebuilt one, and the keys were the first build's.
- **A second context asked again**, and its dialog was cancelled, which gave `LAError.userCancel` (-2).
- **Nobody answered.** Invalidating the context after 8 s took the dialog down and gave `LAError.appCancel` (-9), 4 ms later.
- **No approval, and no dialog allowed**: a new context failed in 9 ms with `LAError.notInteractive` (-1004).
- **The approval lasted.** The context of the first dialog opened values 28 s, 75 s and 99 s after it was approved: the second time behind a locked screen, and the third after the unlock.
- **Behind a locked screen** a new context got nothing. Asking ahead failed in 3 ms with `LAError.systemCancel` (-4), an operation that would have asked by itself failed in 7 ms with the same code, and no dialog was up after the unlock.
- **The approval, given up.** Once its context was invalidated, it opened nothing.
- **Recovery.** The recovery key alone opened the three values, and so did `age`, given the armored files and the key as `age-keygen` writes one.

The prototype's stanza for the Mac's keys has three arguments, as this record first had it. The tag came with keystow's own code.

### keystow's own code

`check.zsh`, beside the prototype, sets the code that keystow ships against `age`: `Sources/KeystowCore`, compiled in release mode behind a small command line, with keys of software in place of the Secure Enclave's. Run on 2026-12-11 on Apple silicon with macOS 27.2.1, Swift 6.4.2 and `age` 1.3.1.

- **The recovery key.** For a key that keystow's code made and for one that `age-keygen -pq` made, both programs gave the same public half, of 1,959 characters.
- **Sealed values.** With each of the two keys, `age` opened what keystow's code had sealed, and keystow's code opened what `age` had encrypted to the key, for values of 18, 29, 65,535, 65,536, 65,537 and 200,000 bytes: less than one chunk, one chunk, one chunk and a byte, and more. Both refused another recovery key, and a sealed value with one character changed.
- **The size.** A value of 18 bytes was sealed as 4,558 bytes of text in 72 lines, with the stanza for the Mac's keys first and the stanza for the recovery key after it.

keystow's tests run the same code against 133 of the format's 147 test vectors at commit `b88c4b2` of C2SP/CCTV: the 37 for the armor, the 25 for a header, its stanzas and its MAC, the 18 for the `mlkem768x25519` recipient, each with the outcome it must give, and the 53 of decision 0005. The 14 for the `X25519` recipient are left out, since keystow reads none. One of the 18 expects a failure that only the `X25519` recipient can find, in a stanza that keystow passes over: keystow does not open that file either, for want of a stanza that is its own.

CryptoKit takes a share of X25519 that is a point of low order, where the format has an `mlkem768x25519` stanza with such a share refused. keystow looks at the share itself, with a key agreement that such a point brings to zero, and two of the vectors hold it to that.

### The Mac's keys, with nobody there

`keys.zsh`, beside the prototype, runs the code that keystow ships for the Mac's keys on a real Secure Enclave, as far as that goes without a dialog: every context is forbidden to show one, so where keystow would ask, the program fails instead. Run four times on 2026-12-11 on an Apple M4 Max with macOS 27.2.1 and Swift 6.4.2. No dialog came up.

- **Touch ID can be asked for**, said `LAContext.canEvaluatePolicy`.
- **The two keys** were made in 12 to 62 ms, and 569 and 1,734 bytes restore them.
- **Keys as they were made** restored, and were this Mac's own, said in 10 to 11 ms: the private operation of each failed with `LAError.notInteractive` (-1004).
- **With one bit changed**, at seven places from the first byte to the last: at five of them the bytes restored and were not this Mac's own, said in 3 to 6 ms, the operation of each key failing with `CryptoTokenKit -3`, which is `TKErrorCodeCorruptedData`. With the first byte changed nothing restored, with the same error. With a bit changed a tenth of the way in, CryptoKit ended the process, at a `try!` of its own.
- **Bytes cut to half, no bytes and random bytes** did not restore. **Each key's bytes in the other's place** ended the process the same way.
- **A value sealed to the keys**, opened with nobody to ask, failed in 3 ms with -1004, before any private operation.
- **Behind a locked screen**, in two more runs on that day: `LAContext.canEvaluatePolicy` still said that Touch ID can be asked for, and no key was made, for which CryptoKit gave `errSecInteractionNotAllowed` (-25308). So what keystow checks before a dialog passes behind a lock, and the dialog is what macOS takes away there. `rekey` and `recover`, which make keys, exit with 7 behind one.
- **Not measured**: the bytes of another Mac's keys, for want of a second Mac. To this Secure Enclave they are bytes that it cannot use, as the changed ones are. Nor fingers added or removed, no finger enrolled, and Touch ID locked after tries that failed, each of which would change how the Mac of the measurements unlocks.

keystow's tests run nothing of this: they fill the place of the Secure Enclave and of Touch ID with keys of software and an approval that a test gives or withholds, and hold the code to what it makes of LocalAuthentication's codes.

### keystow itself, with its owner

`keystow.zsh`, beside the prototype, runs the built `keystow` against two throwaway stores on a real Secure Enclave, with a home, a configuration and a `PATH` inside a throwaway directory and with nothing else. Its first part needs nobody. Its second part raises eight Touch ID dialogs, which the owner of the Mac answers as the script says before each one. keystow takes a recovery key from a terminal and from nothing else, so the script starts it at a pseudo-terminal of its own, reads the key that keystow shows there and types it back. Run on 2026-12-11 on an Apple M4 Max with macOS 27.2.1, Swift 6.4.2 and `age` 1.3.1: each of its 39 checks passed, and no step was done twice.

With nobody there, and with no dialog, as the owner of the Mac said afterwards:

- **Before the store had a recovery key**, a protected item was refused with 7, and the message named `keystow rekey`. Without a terminal, `keystow rekey` showed no key and exited with 1.
- **`keystow rekey` at a terminal** showed a recovery key, took it typed back, and gave the store that key and keys of this Mac. What it wrote to the terminal held the key after it went to the alternate screen and before it cleared that screen and left it, and at no other place, and standard error held nothing of it. Two protected items were then stored.
- **A launch** passed the item that was not protected and not the protected one, whose variable it named as not supplied.
- **`security` and a copy of the store's file**, unlocked with the store's password, gave the sealed value of a protected item, and nothing of its value.
- **A backup** held the protected items sealed, with the record of the keys, and neither value, and `keystow restore` stored them in the second store.
- **Without the record of the keys**, which the check took out of the second store, as on a Mac that never had them, `keystow check` reported the protected items with 9, and a read was refused with 7 before any dialog, the message naming `keystow recover`.
- **`keystow recover` at a terminal** took the recovery key, made keys for this Mac and sealed both items to them, and `keystow check` found no problem any more. `age` opened a sealed value of that store with the recovery key alone.

With the owner of the Mac:

- **A read** wrote the value after a touch, and its dialog said `read the protected item guided/SECRET`.
- **A dialog that was cancelled**: the read wrote nothing and exited with 3.
- **A dialog that nobody answered** was taken down after 60 s, and the read exited with 3.
- **Behind a locked screen**, three seconds after the lock, a read was refused in 0.05 s with 3, keystow said that macOS took the dialog away, and no dialog was up after the unlock.
- **`keystow run`** started a command with two protected values after one touch, in one dialog that said `read 2 protected items for compare`.
- **In the store that was recovered**, a protected item was read after a touch.
- **`keystow rekey` in that store** asked for a touch, in a dialog that said `seal 2 protected items to a new recovery key`, then showed a new key, on the alternate screen alone, and sealed both items to it. `age` opened an item with the new key, and no longer with the one that was replaced.
- **`keystow edit --exposure explicit`** took the protection off after a touch, in a dialog that said `take the protection off the item guided/SECRET`. The store then held the item as it is, and a read asked nobody.
- **Not measured**: a second Mac, in whose place the check takes the record of the keys out of a store. Nor a keychain write that fails part way through `rekey`, `recover` or `restore`, and what the measurements before leave open of fingers added or removed, no finger enrolled and Touch ID locked after tries that failed.
