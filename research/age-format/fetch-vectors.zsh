#!/bin/zsh -f
# Fetches the test vectors of the age format that keystow's tests run, from C2SP/CCTV at one commit, into
# Tests/KeystowCoreTests/Vectors/age/testdata: the vectors for the scrypt recipient and those for the payload.
#
# A vector is lines of `key: value`, an empty line and an age file. Each is kept as it is but for its `identity:`
# line, which holds a private key of the test suite. keystow's tests have no use for it: they open a payload with the
# file key that every vector gives.
# Usage: fetch-vectors.zsh [DESTINATION]   (needs curl, python3 and the network)
set -euo pipefail
here=${0:A:h}
destination=${1:-${here:h:h}/Tests/KeystowCoreTests/Vectors/age/testdata}
commit=b88c4b206254ac543df240097e0f1fcc6a664821
base=https://raw.githubusercontent.com/C2SP/CCTV/$commit/age/testdata
dir=$(mktemp -d "${TMPDIR:-/tmp}/keystow-vectors.XXXXXX")
trap 'rm -rf $dir' EXIT

names=(
  scrypt scrypt_and_x25519 scrypt_bad_tag scrypt_double scrypt_extra_argument scrypt_long_file_key scrypt_no_match
  scrypt_not_canonical_body scrypt_not_canonical_salt scrypt_salt_long scrypt_salt_missing scrypt_salt_short
  scrypt_uppercase scrypt_work_factor_23 scrypt_work_factor_hex scrypt_work_factor_leading_garbage
  scrypt_work_factor_leading_plus scrypt_work_factor_leading_zero_decimal scrypt_work_factor_leading_zero_octal
  scrypt_work_factor_missing scrypt_work_factor_negative scrypt_work_factor_overflow
  scrypt_work_factor_trailing_garbage scrypt_work_factor_wrong scrypt_work_factor_zero
  stream_257_chunks stream_257_chunks_full stream_258_chunks stream_bad_tag stream_bad_tag_second_chunk
  stream_bad_tag_second_chunk_full stream_empty_payload stream_last_chunk_empty stream_last_chunk_full
  stream_last_chunk_full_second stream_missing_tag stream_no_chunks stream_no_final stream_no_final_full
  stream_no_final_two_chunks stream_no_final_two_chunks_full stream_no_nonce stream_short_chunk stream_short_nonce
  stream_short_second_chunk stream_three_chunks stream_trailing_garbage_long stream_trailing_garbage_short
  stream_two_chunks stream_two_final_chunks stream_two_final_chunks_full stream_two_final_chunks_second
  stream_two_final_chunks_short
)

# Drops the `identity:` lines of a vector's header and leaves every other byte alone.
without_identity='
import sys
data = open(sys.argv[1], "rb").read()
head, separator, body = data.partition(b"\n\n")
lines = [line for line in head.split(b"\n") if not line.startswith(b"identity: ")]
open(sys.argv[2], "wb").write(b"\n".join(lines) + separator + body)
'

mkdir $dir/fetched $dir/vectors
for name in $names; do
  curl -fsSL --max-time 60 $base/$name -o $dir/fetched/$name
  python3 -I -c $without_identity $dir/fetched/$name $dir/vectors/$name
done

rm -rf $destination
mkdir -p ${destination:h}
mv $dir/vectors $destination
print "$#names vectors of C2SP/CCTV at ${commit[1,7]} are in $destination"
