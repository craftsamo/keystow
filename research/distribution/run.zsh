#!/bin/zsh -f
# Two measurements for decision 0007. The first builds keystow from source as a Homebrew formula would, with caches
# of its own that start empty, and says how long that took and what came out. The second shows what the hardened
# runtime changes for a program that starts another one, with small C programs that are signed ad hoc in three
# ways. Nothing here touches a keychain, raises a dialog or runs the keystow that it builds. The build fetches
# keystow's dependency from the network.
# Usage: run.zsh [runtime]   (runtime leaves the build out)
set -euo pipefail
zmodload zsh/datetime
here=${0:A:h}
root=${here:h:h}
build=$here/build
mkdir -p $build

# The flags of a program's signature, such as 0x20002(adhoc,linker-signed).
signature_flags() {
  codesign -d -vvv $1 2>&1 | sed -n 's/^CodeDirectory .*flags=\([^ ]*\).*/\1/p'
}

if [[ ${1:-} != runtime ]]; then
  dir=$(mktemp -d "${TMPDIR:-/tmp}/keystow-distribution.XXXXXX")
  trap 'rm -rf $dir' EXIT
  # What SwiftPM keeps outside a package lies in the throwaway directory as well, so the dependency is fetched anew,
  # as it is in the empty home directory that Homebrew builds in.
  swiftpm=(
    --package-path $root --scratch-path $dir/scratch
    --cache-path $dir/cache --config-path $dir/config --security-path $dir/security
  )
  toolchain=$(swift --version 2>&1)
  if [[ $toolchain =~ 'Swift version ([0-9.]+)' ]]; then toolchain=$match[1]; fi
  print "a build of keystow from source, on $(sysctl -n machdep.cpu.brand_string) with macOS $(sw_vers -productVersion)," \
    "Swift $toolchain and the SDK of macOS $(xcrun --show-sdk-version):"

  started=$EPOCHREALTIME
  swift package $swiftpm resolve > $dir/resolve.log 2>&1 || { cat $dir/resolve.log >&2; exit 1 }
  resolved=$EPOCHREALTIME
  swift build $swiftpm --configuration release --product keystow > $dir/build.log 2>&1 || { cat $dir/build.log >&2; exit 1 }
  built=$EPOCHREALTIME
  executable=$(swift build $swiftpm --configuration release --show-bin-path)/keystow

  printf "  fetching the dependency took %.1f s, and the build %.1f s\n" $((resolved - started)) $((built - resolved))
  print "  the executable has $(stat -f %z $executable) bytes"
  libraries=(${(f)"$(otool -L $executable | tail -n +2 | awk '{print $1}')"})
  others=(${libraries:#(/System/Library/|/usr/lib/)*})
  print "  it links $#libraries libraries, of which $#others are not the system's${others:+: $others}"
  print "  its signature has the flags $(signature_flags $executable)"
  print "  it is built for macOS $(otool -l $executable | awk '$1 == "minos" { print $2 }') or later"
  print
fi

cc -O1 -Wall -o $build/launcher $here/launcher.c
cc -O1 -Wall -o $build/started $here/started.c
cc -O1 -Wall -dynamiclib -o $build/inserted.dylib $here/inserted.c
cp $build/launcher $build/launcher-runtime
codesign --force --sign - --options runtime $build/launcher-runtime 2> /dev/null
cp $build/launcher $build/launcher-runtime-dyld
codesign --force --sign - --options runtime --entitlements $here/dyld-variables.plist $build/launcher-runtime-dyld 2> /dev/null

# Says where the inserted library ran, and which variables reached the started program, for one launcher.
measure() {
  local launcher=$1 out where=()
  print "a launcher $2, with the flags $(signature_flags $launcher):"

  out=$(DYLD_INSERT_LIBRARIES=$build/inserted.dylib $launcher $build/started 2>&1) || out+=$'\n'"exit $?"
  if [[ $out == *"inserted into ${launcher:t}"* ]]; then where+=("the launcher"); fi
  if [[ $out == *"inserted into started"* ]]; then where+=("the started program"); fi
  print "  the inserted library ran in ${${(j: and :)where}:-neither program}"

  out=$(DYLD_LIBRARY_PATH=$build/nowhere KEYSTOW_PROBE_PLAIN=1 $launcher $build/started 2>&1) || out+=$'\n'"exit $?"
  for variable in DYLD_LIBRARY_PATH KEYSTOW_PROBE_PLAIN; do
    if [[ $out == *"started sees $variable"* ]]; then
      print "  $variable reached the started program"
    else
      print "  $variable did not reach the started program"
    fi
  done
}

print "what the hardened runtime changes for a program that starts another one:"
measure $build/launcher "as the linker signs it"
measure $build/launcher-runtime "with the hardened runtime"
measure $build/launcher-runtime-dyld "with the hardened runtime and the entitlement"
