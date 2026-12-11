# Test vectors of the age format

`testdata/` holds 133 of the 147 test vectors of the age format from [C2SP/CCTV](https://github.com/C2SP/CCTV/tree/main/age), at commit `b88c4b2`. keystow's tests run its own age code against them ([decision 0005](../../../../docs/decisions/0005-import-and-backups.md), [decision 0006](../../../../docs/decisions/0006-touch-id-tier.md)).

| Vectors                                                           | How many | For                                              |
| ----------------------------------------------------------------- | -------: | ------------------------------------------------ |
| `scrypt*`                                                         |       25 | the `scrypt` recipient, a passphrase             |
| `stream*`                                                         |       28 | the payload                                      |
| `stanza*`, `hmac*`, `empty`, `header_crlf`, `version_unsupported` |       25 | the header: its first line, its stanzas, its MAC |
| `armor*`                                                          |       37 | the armored form                                 |
| `hybrid*`                                                         |       18 | the `mlkem768x25519` recipient                   |
| `x25519*`, which are not here                                     |       14 | the `X25519` recipient, which keystow reads none |

A vector is lines of `key: value`, an empty line and an age file, which is compressed with zlib when the vector says `compressed: zlib`. `expect` says whether the file must open, and `payload` is the SHA-256 of what it must open to.

Each file is as CCTV has it but for its `identity:` line, which holds a private key of the test suite. keystow's tests have no use for it where they open a file with the `file key` that every vector gives, so the line is taken out. The 18 vectors for `mlkem768x25519` keep it: that stanza opens with nothing but the identity. The test suite publishes the key, and it guards nothing.

[`research/age-format/fetch-vectors.zsh`](../../../../research/age-format/fetch-vectors.zsh) fetched the files and fetches them again. CCTV's authors make the vectors available under the Zero-Clause BSD licence, CC0 1.0 or the Unlicense, at the user's choice.
