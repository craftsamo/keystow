#!/bin/zsh -f
# Runs keystow's own code for the Mac's keys on this Mac's Secure Enclave, for decision 0006, as far as that goes with
# nobody there: whether Touch ID can be asked for, making the two keys, telling keys that are this Mac's own from
# bytes that are not, and what opening a value comes to when nobody can be asked. Every context is forbidden to show a
# dialog, so nothing here asks for Touch ID. keystow itself is not started, no keychain is touched, and the keys are
# gone afterwards: what restores them lies in a throwaway directory that is removed.
# Usage: keys.zsh   (needs macOS 26 or later on a Mac with a Secure Enclave)
set -uo pipefail
here=${0:A:h}
root=${here:h:h}
build=$here/build
mkdir -p $build
dir=$(mktemp -d "${TMPDIR:-/tmp}/keystow-keys.XXXXXX")
trap 'rm -rf $dir' EXIT

swiftc -O -suppress-warnings $root/Sources/KeystowCore/*.swift $here/keys.swift -o $build/keys || exit 1
keys=$build/keys

$keys state
$keys make $dir || exit 1

# Each case runs in a process of its own: CryptoKit ends the process on some bytes that are no key's.
print "\nwhose keys the bytes are, asked with no dialog:"
for variant in asmade bit:0 bit:10 bit:25 bit:50 bit:75 bit:90 bit:99 half empty random swapped; do
  $keys own $dir $variant 2> $dir/stderr
  code=$?
  if (( code != 0 )); then
    print "$variant: the process ended with $code: $(head -1 $dir/stderr | sed 's/^.*Fatal error/Fatal error/' | cut -c1-110)"
  fi
done | sed 's/^/  /'

print "\nopening a value:"
$keys open $dir | sed 's/^/  /'
