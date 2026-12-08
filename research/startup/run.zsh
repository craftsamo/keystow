#!/bin/zsh -f
# Builds the startup programs into build/ and times them with spawnbench. None of them touches a keychain.
# Usage: run.zsh [runs]   (600 starts of each command by default)
set -euo pipefail
here=${0:A:h}
build=$here/build
mkdir -p $build

swiftc -O $here/print.swift -o $build/swift_print
swiftc -O $here/link_security.swift -o $build/swift_security
swiftc -O $here/link_foundation.swift -o $build/swift_foundation
swiftc -O $here/link_all.swift -o $build/swift_all
$here/gen_large.zsh > $build/large.swift
swiftc -O $build/large.swift -o $build/swift_all_large
clang -O2 -Wall $here/spawnbench.c -o $build/spawnbench

programs=(/usr/bin/true)
if (( $+commands[rustc] )); then
  rustc -C opt-level=3 $here/print.rs -o $build/rust_print
  programs+=($build/rust_print)
else
  print -u2 "rustc not found: the Rust program is left out"
fi
programs+=(
  $build/swift_print
  "/bin/zsh -f -c :"
  $build/swift_security
  $build/swift_foundation
  $build/swift_all
  $build/swift_all_large
)

print "swift_all_large: $(stat -f %z $build/swift_all_large) bytes"
$build/spawnbench ${1:-600} $programs
