#!/bin/zsh -f
# Fetches the test vectors of the age format that keystow's tests run, from C2SP/CCTV at one commit, into
# Tests/KeystowCoreTests/Vectors/age/testdata: the vectors for the scrypt recipient, the payload, the header and its
# stanzas, the header's MAC, the armor and the mlkem768x25519 recipient.
#
# A vector is lines of `key: value`, an empty line and an age file. Each is kept as it is but for its `identity:`
# line, which holds a private key of the test suite. keystow's tests have no use for it where they open a file with
# the file key that every vector gives. The vectors for the mlkem768x25519 recipient keep the line: that stanza opens
# with nothing but the identity, which the test suite publishes and which guards nothing.
# Usage: fetch-vectors.zsh [DESTINATION]   (needs curl, python3 and the network)
set -euo pipefail
here=${0:A:h}
destination=${1:-${here:h:h}/Tests/KeystowCoreTests/Vectors/age/testdata}
commit=b88c4b206254ac543df240097e0f1fcc6a664821
base=https://raw.githubusercontent.com/C2SP/CCTV/$commit/age/testdata
dir=$(mktemp -d "${TMPDIR:-/tmp}/keystow-vectors.XXXXXX")
trap 'rm -rf $dir' EXIT

# The vectors that are opened with their file key, and lose their `identity:` line.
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
  empty header_crlf version_unsupported
  stanza_bad_start stanza_base64_padding stanza_empty_argument stanza_empty_body stanza_empty_last_line
  stanza_invalid_character stanza_long_line stanza_missing_body stanza_missing_final_line
  stanza_multiple_short_lines stanza_no_arguments stanza_not_canonical stanza_spurious_cr stanza_valid_characters
  hmac_bad hmac_extra_space hmac_garbage hmac_missing hmac_no_space hmac_not_canonical hmac_trailing_space
  hmac_truncated
  armor_cr_between_padding armor_cr_in_body armor_cr_line_start armor_crlf armor_double_crlf armor_empty
  armor_empty_last_line armor_empty_line_begin armor_empty_line_end armor_eol_between_padding armor_full_last_line
  armor_garbage_encoded armor_garbage_leading armor_garbage_trailing armor_header_crlf armor_headers armor_hybrid
  armor_invalid_character_header armor_invalid_character_payload armor_long_line armor_lowercase armor_no_end_line
  armor_no_eol armor_no_match armor_no_padding armor_not_canonical armor_pgp_checksum armor_scrypt armor_short_line
  armor_whitespace_begin armor_whitespace_end armor_whitespace_eol armor_whitespace_last_line
  armor_whitespace_line_start armor_whitespace_outside armor_wrong_type armor_x25519
)

# The vectors for the mlkem768x25519 recipient, which keep their `identity:` line.
with_identity=(
  hybrid hybrid_and_x25519 hybrid_bad_tag hybrid_currupted_enc_mlkem hybrid_currupted_enc_x25519
  hybrid_extra_argument hybrid_grease hybrid_identity hybrid_long_file_key hybrid_long_share hybrid_low_order
  hybrid_multiple_recipients hybrid_no_match hybrid_not_canonical_body hybrid_not_canonical_enc hybrid_short_share
  hybrid_uppercase hybrid_x25519_arg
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
for name in $with_identity; do
  curl -fsSL --max-time 60 $base/$name -o $dir/vectors/$name
done

rm -rf $destination
mkdir -p ${destination:h}
mv $dir/vectors $destination
print "$(($#names + $#with_identity)) vectors of C2SP/CCTV at ${commit[1,7]} are in $destination"
