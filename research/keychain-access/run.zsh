#!/bin/zsh -f
# Runs the keychain-access probe on a throwaway keychain and removes the keychain afterwards. Every step
# names the throwaway keychain, so the user's own keychains are never searched, read or changed, and no
# value is printed.
# Usage: run.zsh [--in-library-keychains]
#   By default the throwaway keychain lives in the temporary directory. With --in-library-keychains it lives
#   in a directory of its own in ~/Library/Keychains, where a new keychain takes the format that records
#   partitions, as the login keychain does.
set -euo pipefail
here=${0:A:h}
build=$here/build
mkdir -p $build/copy
case ${1:-} in
  --in-library-keychains) dir=$(mktemp -d "$HOME/Library/Keychains/keystow-probe.XXXXXX") ;;
  "") dir=$(mktemp -d "${TMPDIR:-/tmp}/keystow-probe.XXXXXX") ;;
  *) print -u2 "usage: run.zsh [--in-library-keychains]"; exit 2 ;;
esac
keychain=$dir/probe.keychain-db
probe=$build/probe
# The service the probe stores its items under, and the value of the item made by Apple's security tool.
service=keystow-probe
tool_value=probe-value-tool

cleanup() {
  # The teardown step deletes the keychain; this catches a run that stopped half way.
  if [[ -e $keychain ]]; then /usr/bin/security delete-keychain $keychain 2>/dev/null || true; fi
  rm -rf $dir
}
trap cleanup EXIT

swiftc -O -suppress-warnings $here/probe.swift -o $probe
cp $probe $build/copy/probe

$probe $keychain setup
$probe $keychain add
# An item made by Apple's security tool, which any program may decrypt. The value goes in on standard input.
print -r -- "add-generic-password -A -s $service -a tool -w $tool_value $keychain" | /usr/bin/security -i >/dev/null

$probe $keychain read "the program that created them"
$build/copy/probe $keychain read "a copy at another path"
swiftc -O -suppress-warnings -D PROBE_REBUILT $here/probe.swift -o $probe
$probe $keychain read "the same path, rebuilt"

# Apple's security tool reads the item it made. The value is compared, never printed.
out=$(print -r -- "find-generic-password -s $service -a tool -w $keychain" | /usr/bin/security -i 2>&1 || true)
if [[ $out == *$tool_value* ]]; then print "read tool as Apple's security tool: ok"; else print "read tool as Apple's security tool: failed"; fi
unset out

$probe $keychain access
$probe $keychain batch
$probe $keychain write "the same path, rebuilt"
$probe $keychain delete "the same path, rebuilt"
$probe $keychain teardown
