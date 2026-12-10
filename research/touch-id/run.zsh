#!/bin/zsh -f
# Builds the prototype for decision 0006 and runs it: a self-test of the format with software keys, two keys in this
# Mac's Secure Enclave with three made-up values sealed to them and to a recovery key, the guided part, which needs
# the owner of the Mac and Touch ID, and the opening of every value with the recovery key alone, by the prototype and
# by the `age` program. No keychain is touched and every value is made up. What restores the keys lies in a
# throwaway directory that is removed afterwards, and without it the keys are gone.
# Usage: run.zsh [silent]   (silent leaves the guided part out, so that nothing asks for Touch ID; needs macOS 26
#                            or later, and for its last step `age` 1.3.0 or later)
set -euo pipefail
here=${0:A:h}
build=$here/build
mkdir -p $build/first $build/rebuilt
dir=$(mktemp -d "${TMPDIR:-/tmp}/keystow-touch-id.XXXXXX")
trap 'rm -rf $dir' EXIT

# Two builds of one program. They differ in their code, and so in their code hash, as two versions of keystow do.
sources=($here/format.swift $here/guided.swift $here/main.swift)
first=$build/first/keystow-touch-id-probe
rebuilt=$build/rebuilt/keystow-touch-id-probe
swiftc -O $sources -o $first
swiftc -O -D REBUILT $sources -o $rebuilt
print "the code hashes of the two builds:"
for program in $first $rebuilt; do
  print "  $(codesign -d -vvv $program 2>&1 | grep '^CDHash=')"
done

print "\nthe format, with software keys:"
$first selftest

print "\ntwo keys in the Secure Enclave, a recovery key and three values, by the program as first built:"
$first setup $dir

if [[ ${1:-} != silent ]]; then
  print "\nwith Touch ID, by the rebuilt program:"
  $rebuilt guided $dir $build/results.txt
  print "\nWhat the steps found is in $build/results.txt"
fi

print "\nwith the recovery key alone:"
$rebuilt recover $dir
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
