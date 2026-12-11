#!/bin/zsh -f
# Sets keystow's own code for sealed values against the `age` program, for decision 0006: the armored form, the
# stanza for a recovery key and both texts of the key, as Sources/KeystowCore has them, compiled with a small command
# line of their own. keystow itself is not started, no keychain is touched, and nothing asks for Touch ID: the keys
# that stand for a Mac's are keys of software. Every value is made here and holds no secret, every recovery key is
# made here and guards nothing, and everything but the build in build/ lies in a throwaway directory that is removed
# afterwards.
# Usage: check.zsh   (needs macOS 26 or later, and `age` 1.3.0 or later with its age-keygen)
set -euo pipefail
here=${0:A:h}
root=${here:h:h}
build=$here/build
mkdir -p $build
dir=$(mktemp -d "${TMPDIR:-/tmp}/keystow-sealed.XXXXXX")
trap 'rm -rf $dir' EXIT
cd $dir

# The whole of keystow's core is compiled, since a sealed value rests on much of it. Only the code for sealed values
# runs.
swiftc -O -suppress-warnings $root/Sources/KeystowCore/*.swift $here/sealed.swift -o $build/sealed
sealed=$build/sealed

print "age $(age --version):"

# A recovery key that keystow's code made, and one that age-keygen made. Each program must give the other's key the
# same public half.
$sealed newkey keystow.key > keystow.recipient
age-keygen -pq -o age.key 2> /dev/null
age-keygen -y age.key > age.recipient
for key in keystow age; do
  if [[ $(age-keygen -y $key.key) == $(< $key.recipient) && $($sealed recipient $key.key) == $(< $key.recipient) ]]; then
    print "the key that ${key/age/age-keygen} made: both give it the same public half, of $(($(wc -c < $key.recipient) - 1)) characters"
  else
    print "THE KEY THAT ${key:u} MADE: THE PUBLIC HALVES DIFFER"
  fi
done

# Values of text at sizes around the 64 KiB of a chunk: base64 of random bytes, which holds no secret.
printf 'not-a-real-value-1' > short
printf 'a made-up value\nof two lines\n' > two-lines
head -c 150000 /dev/urandom | base64 | tr -d '\n' > text
head -c 65535 text > one-chunk-less-a-byte
head -c 65536 text > one-chunk
head -c 65537 text > one-chunk-and-a-byte
head -c 200000 text > four-chunks

for key in keystow age; do
  print "\nwith the key that ${key/age/age-keygen} made:"
  for name in short two-lines one-chunk-less-a-byte one-chunk one-chunk-and-a-byte four-chunks; do
    $sealed seal $(< $key.recipient) < $name > $name.$key.sealed
    if age -d -i $key.key $name.$key.sealed > $name.$key.by-age 2> /dev/null && cmp -s $name $name.$key.by-age; then
      first="age opens what keystow's code sealed"
    else
      first="AGE DOES NOT OPEN WHAT KEYSTOW'S CODE SEALED"
    fi
    if $sealed open $key.key < $name.$key.sealed > $name.$key.by-keystow 2> /dev/null &&
      cmp -s $name $name.$key.by-keystow; then
      second="so does keystow's code"
    else
      second="KEYSTOW'S CODE DOES NOT"
    fi
    if age -e -a -r $(< $key.recipient) -o $name.$key.age $name 2> /dev/null &&
      $sealed openage $key.key < $name.$key.age > $name.$key.from-age 2> /dev/null &&
      cmp -s $name $name.$key.from-age; then
      third="keystow's code opens what age wrote"
    else
      third="KEYSTOW'S CODE DOES NOT OPEN WHAT AGE WROTE"
    fi
    printf '  %-22s %7d bytes: %s, and %s; %s\n' $name $(stat -f %z $name) $first $second $third
  done
done

print "\na value of $(stat -f %z short) bytes is sealed as $(stat -f %z short.keystow.sealed) bytes of text, in $(wc -l < short.keystow.sealed | tr -d ' ') lines"
stanzas=$(sed '1d;$d' short.keystow.sealed | tr -d '\n' | base64 -d | LC_ALL=C grep -a '^-> ' | cut -d' ' -f2 | paste -sd' ' -)
print "its stanzas, in order: $stanzas"
$sealed newkey other.key > /dev/null

print "\nwith another recovery key:"
code=0
age -d -i other.key short.keystow.sealed > /dev/null 2>&1 || code=$?
print "  age exits with $code"
code=0
$sealed open other.key < short.keystow.sealed > /dev/null 2>&1 || code=$?
print "  keystow's code exits with $code"

print "\nwith one character of the armor changed, where the payload is:"
lines=$(wc -l < four-chunks.keystow.sealed | tr -d ' ')
awk -v target=$((lines - 3)) 'NR == target { $0 = (substr($0, 1, 1) == "A" ? "B" : "A") substr($0, 2) } { print }' \
  four-chunks.keystow.sealed > changed.sealed
code=0
age -d -i keystow.key changed.sealed > /dev/null 2>&1 || code=$?
print "  age exits with $code"
code=0
$sealed open keystow.key < changed.sealed > /dev/null 2>&1 || code=$?
print "  keystow's code exits with $code"
