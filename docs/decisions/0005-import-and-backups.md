# Import and backups

Settled on 2026-12-10 in [#17](https://github.com/craftsamo/keystow/issues/17). What `import --replace` does with a `protected` item, and what a backup holds of such an item and of a store's keys, were added on 2026-12-11 in [#18](https://github.com/craftsamo/keystow/issues/18). What a backup is for once a store has lost its password was added on 2026-12-24 in [#89](https://github.com/craftsamo/keystow/issues/89). That a value of several lines is left out as a whole, and which names a message leaves out, was added on 2026-12-24 in [#91](https://github.com/craftsamo/keystow/issues/91).

## Decision

- **Three commands.** `keystow import FILE FOLDER` stores the variables of a dotenv file as items, `keystow backup FILE` writes every item to a new file, and `keystow restore FILE` stores the items of a backup. In the kinds of [decision 0003](0003-commands.md), `import` and `restore` write, and `backup` reveals.
- **An import never guesses.** `import` takes a line only when the common readers of dotenv read it to the same value. It names every other line, stores the rest, and says with its exit code that something was left out.
- **A backup is encrypted to a passphrase**, in the [age format](https://c2sp.org/age) and by code of keystow's own, unless plaintext is asked for. The file and its passphrase are all that another Mac needs, and the `age` program opens the file too.
- **A backup is a new file, whole or not written.** `backup` never overwrites a file, writes with mode 0600, gives the file its name only when it is complete, and leaves no item out.
- **A name that is taken stops an import and a restore** before they write anything, unless `--replace` is given.
- **A backup holds a `protected` item sealed**, as the store keeps it, and the store's record of its keys with it ([decision 0006](0006-touch-id-tier.md)). Neither `backup` nor `restore` opens one, so neither asks for Touch ID, and a backup's passphrase opens no protected value.

### `keystow import FILE FOLDER` — write

Stores each variable that the dotenv file FILE gives a value as the item `FOLDER/NAME`, with the default exposure of [decision 0002](0002-keychain-storage.md) and no fields. FOLDER is a folder as decision 0003 writes one, with or without its final `/`. FILE is a regular file of at most 1 MiB, in UTF-8.

A line ends at a line feed, and a carriage return before the line feed is no part of the line. A blank is a space or a tab. `import` reads the file line by line:

- **A blank line**, and a line whose first character after blanks is `#`, is passed over.
- **An assignment** is an optional `export` and blanks, a key, optional blanks, `=`, optional blanks and a value. A key is letters, digits, `_`, `.` and `-`, the characters of one part of an item's name.
- **A value without quotes** runs to the end of the line, without the blanks around it and without a comment, which begins at a `#` that follows a blank. It is taken when it holds no `$`, no backslash, no `#` and no control character but a tab, when it does not begin with a quote or a backtick, when it is not `=` alone, once or more, when it does not begin a block of several lines, and when it neither begins nor ends with white space of another kind.
- **A value in single or double quotes** ends at the next quote of its kind, on that line or a later one, and is what stands between the two, with the end of each line as one line feed. It is taken when it holds no `$` and no carriage return but the one that ends a line, and, in single quotes, no backslash before a `'` or before another backslash, or, in double quotes, no backslash but that of `\n`, which is a line feed. After the closing quote only blanks and a comment may follow.
- **Every other line is left out**: an assignment whose value is not taken, `KEY: value`, every line of a key that the file gives twice, and a line that is none of the above.
- **A value of several lines is left out as a whole** where its end can be told. One in quotes or in backticks ends at the closing one, when only blanks and a comment follow it. A block, such as a key or a certificate, begins with `-----BEGIN ` and ends with the first line after it that begins with `-----END `, whether it is a value in no quotes, stands after a quote that is not closed so, or stands on lines of its own. Blocks that follow each other line on line, as in a chain of certificates, are one. Any other value that is left out ends with the line it began on, so the next line is read on its own.

What it then does:

- Each line left out is named on standard error by the file, its line and, when it has one, its variable, with the reason and never with its text. A variable whose name holds both a lowercase and an uppercase letter is not named, and neither is one whose value is `=` alone, since the last line of a text in base64 can read as either. The variables that were taken are still stored, and `import` exits with 6.
- A variable with an empty value is left out with a note of its own, since decision 0002 stores no empty value. Such notes alone do not change the exit code.
- When a name it would write is taken, `import` writes nothing, names every such item and exits with 5. With `--replace`, an existing item gets the new value and keeps its fields and its exposure, as with `set --replace`. A `protected` item so keeps its protection: its new value is sealed, which asks for no Touch ID ([decision 0006](0006-touch-id-tier.md)).
- It says on standard error how many items it stored, and prints nothing on standard output. When no variable is taken, it opens no store: it says that the file has none to import, or exits with 6 when it left lines out.

### `keystow backup FILE` — reveal

Writes every item of the store to the new file FILE, encrypted to a passphrase, or as it is with `--plaintext`.

- **The document** is one JSON document of format 1 under decision 0003's rules, `{"format": 1, "items": [...]}`, in which each item is as `ls --json` prints it, with its `value` added, in the order of the names. It holds nothing else of the store but what the next point names, so no backup holds the store's unlock password.
- **A `protected` item** has `sealed` where another item has `value`: its sealed value, the armored text that the store keeps as its data. A store that has a record of its keys gives the document `protection`, that record as the store writes it: what restores the Mac's two keys, and the public half of the recovery key. None of it is a secret, and a sealed value opens only with those keys, after Touch ID on the Mac that has them, or with the recovery key.
- **The encrypted file** is an age file in its binary form, whose payload is the document and whose one recipient is `scrypt` with the work factor 18, a cost of 2^18 to scrypt, which the reference implementation writes too.
- **The passphrase** is asked for twice, without echo, when standard input is a terminal, and is read from standard input, as `set` reads a value, when it is not. It follows a value's rules: not empty, no NUL character, UTF-8. One that breaks them, or is not repeated the same, exits with 6, and a prompt closed with no input with 3. keystow makes up no passphrase, and with `--plaintext` it reads none.
- **The file** must have a free name. A file or a symbolic link of that name exits with 5, before the store is read or a passphrase is asked for. The backup is written to a temporary file beside it, created with mode 0600, and takes its name only when it is complete: the name is first claimed by a creation that fails where anything stands, a symbolic link included, and the finished file is then renamed onto it. A backup larger than the 64 MiB that `restore` reads is not written.
- **A backup is whole.** An item in a format this version cannot read exits with 7 and is named, and a store with no item exits with 4. A `protected` item that could not be restored exits with 7 too: one whose data is no sealed value, and any in a store that has no record of keys. Nothing is written then.
- Under `KEYSTOW_NO_REVEAL` it exits with 8 before it opens the store. It says on standard error how many items it wrote, and prints nothing on standard output.

### `keystow restore FILE` — write

Stores every item of a backup with the name, value, fields, references and exposure that the backup holds.

- FILE is a regular file of at most 64 MiB. One that begins as an age file is opened with a passphrase, which is asked for once when standard input is a terminal and read from it when it is not. Any other file is read as the document.
- A passphrase that does not open the file exits with 11. An age file that is armored, that has anything but one `scrypt` stanza, that names a work factor above 22 or that is damaged exits with 1, and whatever of this its header shows is refused before a passphrase is asked for.
- The document must be of format 1, and each item must have a name, a value, an exposure and fields that decisions 0002 and 0003 allow. An exposure that this version does not know, a name given twice and anything else that breaks those rules exits with 1, and nothing is written. Keys that this version does not know are passed over, and so are the dates: the keychain gives a restored item its own.
- A `protected` item must have `sealed`, a sealed value as this version writes one, and no `value`, and any other item `value` and no `sealed`. A document that holds a protected item must have `protection`, and a `protection` must be a record that this version reads. Anything else exits with 1, as above.
- When a name it would write is taken, `restore` writes nothing, names every such item and exits with 5. With `--replace`, an existing item gets the backup's value, exposure and fields in place of its own, a `protected` one included: nothing is opened. An item that the backup lacks is left alone.
- **A protected item is stored as the backup holds it**, sealed. A store that has no record of keys takes the backup's first, so on the Mac that made the backup the restored store reads its protected items with Touch ID alone.
- **A store has one recovery key.** One whose recovery key is another than the backup's refuses a backup that holds a protected item, with 7 and before it writes anything: `keystow rekey --existing` gives the store the backup's key first. A store that has a record of its own keeps it otherwise.
- **On another Mac** the restored items are sealed to keys that it does not have. `restore` says how many of them this Mac's keys do not open, and names `keystow recover`, which makes keys for this Mac with the recovery key, and asks for another where one does not open every item.
- A reference to an item that is neither in the backup nor in the store is written with a warning, as `set` writes one.
- It says on standard error how many items it stored, and prints nothing on standard output. For a document with no item it says so and opens no store.

### What `import` and `restore` share

- They read FILE in full and check every item before they write, then write one item at a time. When a keychain error stops them partway, they exit with 1 and list what they had written, as `mv` and `rm` do. The first write creates the store.
- With `--replace` they refuse an existing item in a format this version cannot read, with 7, before they change anything. `import` refuses an existing `protected` item only when the store cannot seal its new value, for want of a recovery key or because its keys are another Mac's.
- They store nothing in a store that has lost its password, and exit with 7 ([decision 0002](0002-keychain-storage.md)). `backup` still writes every item of it. With that store's file moved away, `restore` makes a new store, which has a password of its own.
- They are not refused under `KEYSTOW_NO_REVEAL`: like `set`, they take values in and print none.

### Exit codes

| Code | `import`                                                                       | `backup`                                                           | `restore`                                                                                                                                                          |
| ---- | ------------------------------------------------------------------------------ | ------------------------------------------------------------------ | ------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| 1    | FILE cannot be read or is not UTF-8                                            | the file cannot be written                                         | FILE cannot be read, is damaged or is not a document of format 1                                                                                                   |
| 3    |                                                                                | the prompt was closed with no input                                | the prompt was closed with no input                                                                                                                                |
| 4    | FILE does not exist                                                            | the store holds no item                                            | FILE does not exist                                                                                                                                                |
| 5    | a name it would write is taken                                                 | FILE's name is taken                                               | a name it would write is taken                                                                                                                                     |
| 6    | a line was left out                                                            | the passphrase breaks a value's rules or was not repeated          | the passphrase breaks a value's rules                                                                                                                              |
| 7    | `--replace` meets an item it cannot change, or the store has lost its password | an item cannot be read, or a `protected` one could not be restored | `--replace` meets an item it cannot change, the backup's `protected` items are sealed to another recovery key than the store's, or the store has lost its password |
| 8    |                                                                                | `KEYSTOW_NO_REVEAL` is set                                         |                                                                                                                                                                    |
| 11   |                                                                                |                                                                    | the passphrase does not open FILE                                                                                                                                  |

11 is a new code. The others keep the meaning that decision 0003 gives them, and its table gains these conditions. As for every command, a store that is unavailable exits with 7 and a configuration that cannot be read with 1.

## Context

Most projects keep their secrets in `.env` files, so that is where a store's first items come from. Many libraries read those files, and they agree on a plain `KEY=value` and on little else. A secret stored with the wrong value fails later and far from its cause, in a program that a service turns away.

Secrets also have to outlive the Mac that holds them. The store is a keychain file whose password lies in the login keychain ([decision 0002](0002-keychain-storage.md)), so a copy of the file opens nowhere else. A backup that lacks an item, or that does not open, is found out only on the day it is needed.

## Why only the lines that readers agree on

- The readers differ wherever a value holds `#`, `$`, a backslash or a backtick. Read with five of them, 20 of 43 small files came back in two or three ways ([Measurements](#measurements)): `KEY=abc#123` was `abc` to four readers and `abc#123` to python-dotenv, and `$2b$10$…`, the shape of a bcrypt hash, became `$2b$10` after dotenv-expand, which Next.js and Vite apply to what dotenv read ([Next.js](https://nextjs.org/docs/app/guides/environment-variables), [Vite](https://vite.dev/guide/env-and-mode)). By their sources and documentation, godotenv, Docker Compose and Ruby dotenv differ again: godotenv and Compose expand `$NAME`, and Ruby dotenv also runs `$(command)` ([godotenv](https://github.com/joho/godotenv/blob/main/parser.go), [Compose](https://docs.docker.com/compose/how-tos/environment-variables/variable-interpolation/), [Ruby dotenv](https://github.com/bkeepers/dotenv/blob/master/lib/dotenv/parser.rb)).
- keystow cannot know which reader a file was written for, so a line that two readers read differently has no value it could store with certainty. What the readers read alike is narrow, but it holds the usual lines: a plain value, a quoted one, a private key in double quotes with `\n` between its lines, and a JSON document in single quotes.
- A line that is left out costs one `keystow set`. A value stored wrongly costs an afternoon, so `import` stores the rest, names what it left out, and exits with 6 so that a script and a shell prompt show that the file was not taken whole.
- On one point `import` goes with the many against the one: `\n` in double quotes is a line feed to every reader but Ruby dotenv, which leaves it as written unless its legacy mode is on, and it is how a key of several lines is most often written ([Ruby dotenv](https://github.com/bkeepers/dotenv/blob/master/README.md)). A key given twice had its last value in every reader that was run, and has its first in Deno ([Deno](https://docs.deno.com/runtime/reference/env_variables/)), so it is left out: a file that gives a key twice most likely holds a mistake.
- A key or a certificate that spans lines ends in base64, whose last line often ends in `=`. Read on its own, that line is an assignment whose variable is a part of the secret: with one `=` a message would repeat it, and with two an item would have it for its name, which every listing shows. So the lines of a value that is left out are passed over with it, and a line that could still be the end of such a text is neither stored nor named.
- `import` leaves the file as it is. A launch leaves out a variable that `.env` or `.env.local` still names ([decision 0004](0004-injection.md)), so whoever imports a file takes the lines out of it afterwards.

## Why a name that is taken stops the command

A keychain item keeps no earlier value, which is why `set` refuses an existing name without `--replace` (decision 0003). An import or a restore of many items would overwrite many at once, so both list every name that is taken and write nothing. `gh secret set --env-file` creates or updates every name without asking, and `fnox import` lists the keys and asks first ([set.go](https://github.com/cli/cli/blob/trunk/pkg/cmd/secret/set/set.go), [fnox import](https://fnox.jdx.dev/cli/import.html)).

`--replace` means what each command is for. An import brings values, so it changes the value alone, as `set --replace` does. A restore reproduces what was backed up, so the backup's exposure and fields take the place of the item's own. Neither removes an item: a backup that is older than the store must not delete what was added since.

## Why a passphrase

- A passphrase needs nothing but itself on the other Mac. An age file for a passphrase has one `scrypt` stanza, which wraps the file's key under scrypt of the passphrase and must be the only stanza of its file ([specification](https://c2sp.org/age)).
- It is symmetric, so it has no public key for a quantum computer to attack. age's public keys are changing for that reason: 1.3.0 added recipients that pair ML-KEM-768 with X25519, and 1.4.0 calls itself post-quantum by default ([1.3.0](https://github.com/FiloSottile/age/releases/tag/v1.3.0), [1.4.0](https://github.com/FiloSottile/age/releases/tag/v1.4.0)). CryptoKit has ML-KEM only from macOS 26, which keystow did not need yet when this was decided ([MLKEM768](https://developer.apple.com/documentation/cryptokit/mlkem768), [decision 0007](0007-license-and-distribution.md)).
- It comes from standard input where there is no terminal, so a backup can be made with no one present ([#8](https://github.com/craftsamo/keystow/issues/8)).
- keystow makes up no passphrase. `age -p` prints one of ten words when none is typed ([age.go](https://github.com/FiloSottile/age/blob/main/cmd/age/age.go)), which would put a secret on the terminal, where decision 0003 puts none but the value that `get` is asked for.

## Why the age format, by code of keystow's own

- A format that another program opens keeps a backup readable without keystow: `age -d` opens it. A format of keystow's own would tie every backup to this program.
- No framework of Apple's computes scrypt: CommonCrypto derives keys with PBKDF2 alone ([CommonKeyDerivation.h](https://github.com/Apple-FOSS-Mirror/CommonCrypto/blob/master/CommonCrypto/CommonKeyDerivation.h)). Everything else that the format needs is in CryptoKit: ChaCha20-Poly1305, HKDF and HMAC.
- The packages do not fit. AgeKit says of its passphrase files that they have compatibility issues with the reference tool, and it builds a C library for scrypt ([README](https://github.com/jamesog/AgeKit/blob/7d3a1c53d056c410a7b459671c3f37ad4c654544/README.md), [Package.swift](https://github.com/jamesog/AgeKit/blob/7d3a1c53d056c410a7b459671c3f37ad4c654544/Package.swift)). SwiftRage downloads the Rust implementation as a prebuilt library of about 30 MB and needs macOS 26 ([README](https://github.com/matiaskorhonen/swift-rage/blob/0.2.0/README.md)). swift-crypto has scrypt, on BoringSSL, which the build would then compile for one function ([Scrypt_boring.swift](https://github.com/apple/swift-crypto/blob/main/Sources/CryptoExtras/Key%20Derivation/Scrypt/BoringSSL/Scrypt_boring.swift)).
- Running the `age` program would hand every secret to whichever program `PATH` finds under that name. `age` also reads a passphrase from the terminal alone, so keystow would have to go through its batchpass plugin ([term.go](https://github.com/FiloSottile/age/blob/v1.4.0/internal/term/term.go), [plugin-batchpass.go](https://github.com/FiloSottile/age/blob/v1.3.0/cmd/age-plugin-batchpass/plugin-batchpass.go)). chezmoi and passage run `age`; sops, gopass and fnox link a library ([chezmoi](https://www.chezmoi.io/user-guide/encryption/age/), [passage](https://github.com/FiloSottile/passage), [sops](https://github.com/getsops/sops/blob/main/age/keysource.go), [gopass](https://github.com/gopasspw/gopass/blob/master/docs/backends/age.md), [fnox](https://fnox.jdx.dev/providers/age.html)).
- The format for one passphrase is small, and every step of it is fixed: a probe of scrypt and the format took about 230 lines, gave the results of RFC 7914 and worked with `age` in both directions ([Measurements](#measurements)). Test vectors hold such code: RFC 7914 gives three of practical size for scrypt, and the format has 147, of which 25 are for the `scrypt` stanza, and each gives its file key, so the header and the payload are tested apart from any recipient ([RFC 7914](https://www.rfc-editor.org/rfc/rfc7914), [CCTV](https://github.com/C2SP/CCTV/tree/main/age)). The random bytes and the ciphers are CryptoKit's.
- keystow writes the work factor that the reference implementation writes, 18, and opens up to the 22 that it opens ([scrypt.go](https://github.com/FiloSottile/age/blob/main/scrypt.go)).

## Why the file is new, private and whole

- A backup that replaced another could destroy the only good copy, so `backup` writes only under a free name and has no option to overwrite. `age-keygen -o` creates its file with `O_EXCL` and mode 0600 and never overwrites one either ([keygen.go](https://github.com/FiloSottile/age/blob/v1.2.1/cmd/age-keygen/keygen.go)).
- The mode is 0600 for the encrypted file as well: one writer, and a passphrase is weaker than the store's random password. Proton Pass's CLI creates its export with mode 0600, and `op read --out-file` defaults to it ([pass-cli](https://protonpass.github.io/pass-cli/commands/export), [op read](https://developer.1password.com/docs/cli/reference/commands/read)).
- A file that had its name while it was written would look like a backup after a crash. So the backup is written under a temporary name and renamed once it is complete.
- A creation with `O_CREAT | O_EXCL` fails where anything stands, a symbolic link included, and creates nothing behind a link, and `rename` replaces a link, never the file behind it ([Measurements](#measurements)). Claiming the name that way and renaming the finished file onto it works on every file system. `renamex_np` with `RENAME_EXCL` does both at once, but only where the file system offers it ([rename(2)](https://manp.gs/mac/2/rename)). Apple warns that Foundation's atomic write can be turned against a link in a directory that others can write to ([NSData](https://developer.apple.com/documentation/foundation/nsdata/writingoptions/atomic)).
- A backup with an item missing would be found out too late, so an item that cannot be read stops it. So does a `protected` item that no restore could take: one that holds no sealed value, and one in a store with no record of the keys that it is sealed to.

## Why a protected item stays sealed

- A backup that held a protected value unsealed would undo the tier. `backup` would have to ask for Touch ID, so a backup made with no one present would hold no protected item, and what guards the value afterwards would be the backup's passphrase, or nothing at all with `--plaintext`.
- A sealed value is text that needs nothing of the store to be read ([decision 0006](0006-touch-id-tier.md)), so a document holds it as it is. `backup` and `restore` open nothing and ask for nothing, and a protected value has the same two ways in wherever its backup lies: the Mac's keys after a touch, and the recovery key.
- The record of the keys goes with the items because a sealed value opens with what the record names. With it, a store restored on the Mac that made the backup works at once, and on another Mac `keystow recover` takes the recovery key and nothing else. The record holds no secret.
- A store keeps one recovery key, so that one key opens every protected value of it. Protected items of a backup that is sealed to another key would lie beyond the store's key, so `restore` refuses them and names the command that gives the store the backup's key.

## Why `backup` reveals

Whoever runs `backup` chooses the passphrase, and so can read every value from the file. An encrypted backup is therefore a reveal like the plaintext one, and `--plaintext` moves the command to no other kind. Under `KEYSTOW_NO_REVEAL` it is refused as `get` is, and a harness refuses `keystow backup` by name.

## Why the document is `ls --json` with values

A reader of `ls --json` already reads a backup's items, and format 1 only gains keys (decision 0003), so a later version that adds a key still writes backups that this one restores. The dates are recorded because `ls --json` has them. They are not restored: the keychain sets an item's dates itself, and the store has no way to set them.

## Alternatives turned down

- **Reading a dotenv file as one reader does**, such as the dotenv package: `KEY=abc#123` would be stored as `abc` for a project that reads it as `abc#123`.
- **Expanding `$NAME`**, as dotenv-expand does: the readers that expand do it by different rules, and one now puts a command's output in place of `$(command)`.
- **Refusing a file in which any line is not taken**: people would edit the file only to import it.
- **Storing an empty value**: decision 0002 stores none, and a line such as `DEBUG=` is a placeholder.
- **Overwriting by default on import**, as `gh secret set --env-file` does: an overwritten value cannot be recovered.
- **An option that keeps the items that exist** and writes only the others: one more way to merge, which can be added when someone needs it.
- **Removing or rewriting the dotenv file** after an import: the file may be the only copy of what was left out, and it is not keystow's.
- **One `import` for dotenv files and backups**: they differ in what they hold and in the arguments they need.
- **Encryption to age recipients**: X25519 alone would refuse the keys that hold ML-KEM, and ML-KEM needs macOS 26. It can be a decision of its own.
- **A cipher format of keystow's own**, such as AES-GCM under PBKDF2: no other program would open a backup.
- **A copy of the keychain file as the backup**: it opens only with a password that lies in the login keychain of the Mac that made it.
- **Asking for the passphrase once**, or making one up: a typing mistake would lock the backup, and a passphrase that keystow printed would be a secret on the terminal.
- **A backup on standard output**: keystow could not set the file's mode, refuse a name that is taken or hold back an incomplete file.
- **Leaving out the items that cannot be read**, with a warning: the backup would look whole.
- **Restoring the dates**: the keychain sets them.

## Consequences

- The exit code 11 and the document's shape are part of the contract of decision 0003 from the first release.
- A value that readers read differently is set by hand with `keystow set`. A project that reads its file with Ruby dotenv gets a line feed where it had `\n` in double quotes.
- A passphrase that is lost loses its backup: keystow keeps none.
- Opening or writing an encrypted backup takes about 0.3 s and 256 MiB of memory for scrypt.
- A backup restores in the version that wrote it and in later ones. An earlier version refuses a document of a later format, and an exposure it does not know.
- A backup's passphrase opens no `protected` value. Whoever restores a backup on another Mac needs the recovery key for those, and whoever has lost both the Mac and that key has lost them, backup or not. The key is the one that the store had when the backup was made: `keystow rekey` says to keep the key that it replaces for as long as such a backup.
- The scrypt and age code are keystow's to keep right: its tests run the test vectors, and a change to it runs the check against `age` again.

## Measurements

### dotenv's readers

[`research/dotenv-readers`](../../research/dotenv-readers) writes 43 small dotenv files, one case each, and reads them with dotenv 18.0.10, with dotenv-expand 12.0.3 and 1000.0.0 on top of it, with the reader in Node 24.19.0 and with python-dotenv 1.2.4. Run on 2026-12-10.

- All five read 23 of the files alike: a plain line, blanks around `=` and after the value, a comment after a blank, a quote inside a value without quotes, single and double quotes around a `#`, `\n` in double quotes as a line feed and in single quotes as written, a quoted value of two lines, a comment after a closing quote, `export`, an empty value, a carriage return before the line feed, and the last value of a key given twice.
- They read the other 20 in two or three ways each. `KEY=abc#123` was `abc#123` to python-dotenv alone. With `$`, dotenv, Node and python-dotenv kept `$2b$10$abcdefghijklmnopqrstuv` and `pa$$word` whole, and dotenv-expand made `$2b$10` and `pa$` of them; python-dotenv expanded `${OTHER}`, inside single quotes too, and left `$OTHER`.
- `"say \"hi\""` and `'it\'s'` gave three values each, and so did a value in double quotes with a word after it. `\t` and `\\` were decoded by python-dotenv alone, and `\r` by all but Node. Backticks quote a value in dotenv and Node and are part of it in python-dotenv. `KEY: value` is read by dotenv alone.
- A quote that nothing closes lost its variable in python-dotenv alone, and the next line was read by all. A byte order mark became part of the first key in Node alone.
- By its changelog, dotenv-expand has put a command's output in place of `$(command)` since 1000.0.0 of 2026-07-29 ([changelog](https://github.com/dotenvx/dotenv-expand/blob/master/CHANGELOG.md)).

### scrypt and the age format

[`research/age-format`](../../research/age-format) holds a probe in Swift: scrypt in about 80 lines on CryptoKit's HMAC, and the age format for one `scrypt` recipient in about 150 more. Measured on 2026-12-10 on Apple Silicon with macOS 27.2.1, Swift 6.4.2 and `age` 1.3.1.

- scrypt gave the results of the three test vectors of RFC 7914 that fit in memory.
- At `r = 8` and `p = 1`, the median of five runs in release mode:

  | Work factor | Memory    |     Time |
  | ----------- | --------- | -------: |
  | 10          | 1 MiB     |   1.0 ms |
  | 14          | 16 MiB    |  15.6 ms |
  | 18          | 256 MiB   | 268.5 ms |
  | 20          | 1,024 MiB | 1,108 ms |

  Another run took 280 ms at 18. A debug build took 29.6 s at 18 and 116 ms at 10, so tests encrypt at a low work factor, as the format's own test vectors do.

- `age` opened what the probe wrote, and the probe opened what `age` wrote, for payloads of 0, 26, 65,536, 65,537, 131,072 and 200,000 bytes: none, less than one chunk, one chunk, one chunk and a byte, two chunks, and more. Both refused another passphrase, and a payload with one byte changed. `age` wrote the work factor 18.
- Of the 25 test vectors for the `scrypt` stanza at commit `b88c4b2` of C2SP/CCTV, the probe opened the one that must open, to the payload it names, and refused the other 24.

`check.zsh`, beside the probe, sets keystow's own code against `age` in the same way: `Scrypt.swift` and `AgeFile.swift` of `Sources/KeystowCore`, compiled in release mode behind a small command line. `age` 1.3.1 opened what it wrote and it opened what `age` wrote at the same six sizes, and both refused another passphrase, and a payload with one byte changed. Sealing 1 MiB at the work factor 18 took 292 ms and opening it 285 ms, in the first of three runs that lay within 9 ms of each other. keystow's tests run the same code against the three vectors of RFC 7914 and against 53 vectors of the format at that commit: the 25 for the `scrypt` stanza, each with the failure it must give, and the 28 for the payload.

### A new file

[`research/new-file`](../../research/new-file) tries, on APFS, each way of putting a file where something may stand. Run on 2026-12-10 on macOS 27.2.1.

- A file opened with `O_CREAT | O_EXCL` and mode 0600 has mode 0600 before its first byte, under a umask of 022 and of 077.
- That call fails on a symbolic link that points nowhere, and creates nothing where the link points.
- `rename` onto a symbolic link that points at a file replaces the link, and the file behind it keeps its content.
- `renamex_np` with `RENAME_EXCL` refuses a name that a file, a link to a file or a link that points nowhere holds, and moves the file onto a free name.
- A name claimed with `O_CREAT | O_EXCL` and then given a finished file by `rename` holds that file, with its mode of 0600.
