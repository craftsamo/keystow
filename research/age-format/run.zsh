#!/bin/zsh -f
# Checks a probe of scrypt and of the age format in Swift, for decision 0005: scrypt against the test vectors of
# RFC 7914 and by the clock, and the format for one passphrase against the `age` program and against the test vectors
# of the format. Every payload is made here and holds no secret, the passphrases are made-up strings, and everything
# but the build in build/ lies in a throwaway directory that is removed afterwards. No keychain is touched.
# Usage: run.zsh   (needs `age` 1.3.0 or later with its batchpass plugin, as Homebrew installs it, and curl)
set -euo pipefail
here=${0:A:h}
build=$here/build
mkdir -p $build
dir=$(mktemp -d "${TMPDIR:-/tmp}/keystow-age.XXXXXX")
trap 'rm -rf $dir' EXIT
cd $dir

swiftc -O $here/scrypt.swift $here/time.swift -o $build/time
swiftc -Onone $here/scrypt.swift $here/time.swift -o $build/time-debug
swiftc -O $here/scrypt.swift $here/agefile.swift -o $build/agefile

print "scrypt, in release mode:"
$build/time 5 10 14 18 20
print "\nscrypt, in a debug build:"
$build/time-debug 1 10 18 | grep 'work factor'

# The probe writes and `age` opens, then `age` writes and the probe opens, at sizes around the 64 KiB of a chunk.
export PROBE_PASSPHRASE='a made-up passphrase for a probe'
export AGE_PASSPHRASE=$PROBE_PASSPHRASE
printf '' > empty
printf 'a short text\nof two lines\n' > short
head -c 65536 /dev/urandom > one-chunk
head -c 65537 /dev/urandom > one-chunk-and-a-byte
head -c 131072 /dev/urandom > two-chunks
head -c 200000 /dev/urandom > four-chunks

print "\nage $(age --version):"
for name in empty short one-chunk one-chunk-and-a-byte two-chunks four-chunks; do
  $build/agefile encrypt 18 < $name > $name.probe.age
  if age -d -j batchpass $name.probe.age > $name.by-age 2> /dev/null && cmp -s $name $name.by-age; then
    first="age opens what the probe wrote"
  else
    first="AGE DOES NOT OPEN WHAT THE PROBE WROTE"
  fi
  if age -e -j batchpass -o $name.age.age $name 2> /dev/null &&
    $build/agefile decrypt < $name.age.age > $name.by-probe 2> /dev/null && cmp -s $name $name.by-probe; then
    second="the probe opens what age wrote"
  else
    second="THE PROBE DOES NOT OPEN WHAT AGE WROTE"
  fi
  printf '%-22s %7d bytes: %s; %s\n' $name $(stat -f %z $name) $first $second
done
print "the stanza that age writes: $(sed -n 2p short.age.age | cut -d' ' -f1,2,4)"

print "\nwith another passphrase:"
code=0
PROBE_PASSPHRASE='another made-up passphrase' $build/agefile decrypt < short.age.age > /dev/null 2>&1 || code=$?
print "  the probe on age's file exits with $code"
code=0
AGE_PASSPHRASE='another made-up passphrase' age -d -j batchpass short.probe.age > /dev/null 2>&1 || code=$?
print "  age on the probe's file exits with $code"

print "\nwith one byte of the payload changed:"
size=$(stat -f %z four-chunks.probe.age)
{
  head -c $((size - 20)) four-chunks.probe.age
  tail -c 20 four-chunks.probe.age | head -c 1 | LC_ALL=C tr '\000-\377' '\001-\377\000'
  tail -c 19 four-chunks.probe.age
} > changed.age
code=0
$build/agefile decrypt < changed.age > /dev/null 2>&1 || code=$?
print "  the probe exits with $code"
code=0
age -d -j batchpass changed.age > /dev/null 2>&1 || code=$?
print "  age exits with $code"

# The test vectors of the format for a passphrase, from C2SP/CCTV at one commit. They are only ever read as data.
commit=b88c4b206254ac543df240097e0f1fcc6a664821
base=https://raw.githubusercontent.com/C2SP/CCTV/$commit/age/testdata
mkdir vectors
print "\nthe scrypt test vectors of C2SP/CCTV at ${commit[1,7]}:"
failed=0
for name in scrypt scrypt_and_x25519 scrypt_bad_tag scrypt_double scrypt_extra_argument scrypt_long_file_key \
  scrypt_no_match scrypt_not_canonical_body scrypt_not_canonical_salt scrypt_salt_long scrypt_salt_missing \
  scrypt_salt_short scrypt_uppercase scrypt_work_factor_23 scrypt_work_factor_hex \
  scrypt_work_factor_leading_garbage scrypt_work_factor_leading_plus scrypt_work_factor_leading_zero_decimal \
  scrypt_work_factor_leading_zero_octal scrypt_work_factor_missing scrypt_work_factor_negative \
  scrypt_work_factor_overflow scrypt_work_factor_trailing_garbage scrypt_work_factor_wrong scrypt_work_factor_zero; do
  curl -fsSL --max-time 30 $base/$name -o vectors/$name
  printf '  %-42s ' $name
  $build/agefile vector < vectors/$name || failed=$((failed + 1))
done
print "$failed of them did not go as expected"
