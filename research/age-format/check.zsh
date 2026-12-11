#!/bin/zsh -f
# Sets keystow's own age code against the `age` program, for decision 0005: scrypt and the age format as
# Sources/KeystowCore has them, compiled with a small command line of their own. keystow itself is not started, and no
# keychain is touched. Every payload is made here and holds no secret, the passphrases are made-up strings, and
# everything but the build in build/ lies in a throwaway directory that is removed afterwards.
# Usage: check.zsh   (needs `age` 1.3.0 or later with its batchpass plugin, as Homebrew installs it)
set -euo pipefail
here=${0:A:h}
root=${here:h:h}
build=$here/build
mkdir -p $build
dir=$(mktemp -d "${TMPDIR:-/tmp}/keystow-age.XXXXXX")
trap 'rm -rf $dir' EXIT
cd $dir

core=$root/Sources/KeystowCore
swiftc -O $core/Scrypt.swift $core/AgeFormat.swift $core/AgeHeader.swift $core/AgePayload.swift $core/AgeArmor.swift \
  $core/AgeFile.swift $here/implementation.swift -o $build/implementation

# keystow's code writes and `age` opens, then `age` writes and keystow's code opens, at sizes around the 64 KiB of a
# chunk.
export PROBE_PASSPHRASE='a made-up passphrase for a check'
export AGE_PASSPHRASE=$PROBE_PASSPHRASE
printf '' > empty
printf 'a short text\nof two lines\n' > short
head -c 65536 /dev/urandom > one-chunk
head -c 65537 /dev/urandom > one-chunk-and-a-byte
head -c 131072 /dev/urandom > two-chunks
head -c 200000 /dev/urandom > four-chunks

print "age $(age --version):"
for name in empty short one-chunk one-chunk-and-a-byte two-chunks four-chunks; do
  $build/implementation encrypt < $name > $name.keystow.age
  if age -d -j batchpass $name.keystow.age > $name.by-age 2> /dev/null && cmp -s $name $name.by-age; then
    first="age opens what keystow's code wrote"
  else
    first="AGE DOES NOT OPEN WHAT KEYSTOW'S CODE WROTE"
  fi
  if age -e -j batchpass -o $name.age.age $name 2> /dev/null &&
    $build/implementation decrypt < $name.age.age > $name.by-keystow 2> /dev/null && cmp -s $name $name.by-keystow; then
    second="keystow's code opens what age wrote"
  else
    second="KEYSTOW'S CODE DOES NOT OPEN WHAT AGE WROTE"
  fi
  printf '%-22s %7d bytes: %s; %s\n' $name $(stat -f %z $name) $first $second
done
print "the stanza that keystow's code writes: $(sed -n 2p short.keystow.age | cut -d' ' -f1,2,4)"

print "\nwith another passphrase:"
code=0
PROBE_PASSPHRASE='another made-up passphrase' $build/implementation decrypt < short.age.age > /dev/null 2>&1 || code=$?
print "  keystow's code on age's file exits with $code"
code=0
AGE_PASSPHRASE='another made-up passphrase' age -d -j batchpass short.keystow.age > /dev/null 2>&1 || code=$?
print "  age on the file of keystow's code exits with $code"

print "\nwith one byte of the payload changed:"
size=$(stat -f %z four-chunks.keystow.age)
{
  head -c $((size - 20)) four-chunks.keystow.age
  tail -c 20 four-chunks.keystow.age | head -c 1 | LC_ALL=C tr '\000-\377' '\001-\377\000'
  tail -c 19 four-chunks.keystow.age
} > changed.age
code=0
$build/implementation decrypt < changed.age > /dev/null 2>&1 || code=$?
print "  keystow's code exits with $code"
code=0
age -d -j batchpass changed.age > /dev/null 2>&1 || code=$?
print "  age exits with $code"

print "\nby the clock, three times:"
for run in 1 2 3; do $build/implementation time; done
