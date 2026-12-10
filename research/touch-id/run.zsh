#!/bin/zsh -f
# Builds the prototype for decision 0006 and runs it: a self-test of the format with software keys, two keys in this
# Mac's Secure Enclave with three made-up values sealed to them and to a recovery key, and the opening of every value
# with the recovery key alone, by the prototype and by the `age` program. Nothing here asks for Touch ID. No keychain
# is touched and every value is made up. What restores the keys lies in a throwaway directory that is removed
# afterwards, and without it the keys are gone.
# Usage: run.zsh   (needs macOS 26 or later, and for its last step `age` 1.3.0 or later)
set -euo pipefail
here=${0:A:h}
build=$here/build
mkdir -p $build
dir=$(mktemp -d "${TMPDIR:-/tmp}/keystow-touch-id.XXXXXX")
trap 'rm -rf $dir' EXIT

probe=$build/keystow-touch-id-probe
swiftc -O $here/format.swift $here/main.swift -o $probe

print "the format, with software keys:"
$probe selftest

print "\ntwo keys in the Secure Enclave, a recovery key and three values:"
$probe setup $dir

print "\nwith the recovery key alone:"
$probe recover $dir
if command -v age > /dev/null; then
  opened=0
  for number in 1 2 3; do
    value=$(age -d -i $dir/recovery-identity.txt $dir/value-$number.age 2> /dev/null) || value=
    if [[ $value == "not-a-real-value-$number" ]]; then opened=$((opened + 1)); fi
  done
  print "age $(age --version) opens $opened of the 3 values with the recovery key alone"
else
  print "age is not installed, so it was not tried"
fi
