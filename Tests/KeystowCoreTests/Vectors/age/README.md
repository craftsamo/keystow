# Test vectors of the age format

`testdata/` holds 53 of the test vectors of the age format from [C2SP/CCTV](https://github.com/C2SP/CCTV/tree/main/age), at commit `b88c4b2`: the 25 for the `scrypt` recipient and the 28 for the payload. keystow's tests run its own age code against them ([decision 0005](../../../../docs/decisions/0005-import-and-backups.md)).

A vector is lines of `key: value`, an empty line and an age file, which is compressed with zlib when the vector says `compressed: zlib`. `expect` says whether the file must open, and `payload` is the SHA-256 of what it must open to. Each file is as CCTV has it but for its `identity:` line. That line holds a private key of the test suite, which keystow's tests have no use for: they open a payload with the `file key` that every vector gives.

[`research/age-format/fetch-vectors.zsh`](../../../../research/age-format/fetch-vectors.zsh) fetched the files and fetches them again. CCTV's authors make the vectors available under the Zero-Clause BSD licence, CC0 1.0 or the Unlicense, at the user's choice.
