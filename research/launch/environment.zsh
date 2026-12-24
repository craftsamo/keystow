#!/bin/zsh -f
# Times SwiftPM with a variable in its environment that is the same in every start and with one that differs from start
# to start, for decision 0004: SwiftPM keeps what it read of a package's manifest under a key that the whole environment
# goes into. It builds keystow's own package, and with it swift-argument-parser, in a throwaway directory that is removed
# afterwards, and then times starts that have nothing to do. Nothing of keystow is started.
# Usage: environment.zsh [starts]   (10 of each by default; needs the network for the dependency)
set -euo pipefail
zmodload zsh/datetime
root=${0:A:h:h:h}
starts=${1:-10}
dir=$(mktemp -d "${TMPDIR:-/tmp}/keystow-environment.XXXXXX")
trap 'rm -rf $dir' EXIT
export KEYSTOW_TEST_VARIABLE
swift build --package-path $root --scratch-path $dir/build > $dir/log 2>&1 || { tail -5 $dir/log; exit 1 }

# median SECONDS...: the median of the times given.
median() { print -l $@ | sort -n | sed -n "$(( ($# + 1) / 2 ))p" }
# times VALUE-MAKER COMMAND...: starts the command with the variable set anew by the function each time, and prints the
# median time in seconds. The first start is not counted.
times() {
  local make=$1 began; shift
  local -a taken=()
  local start
  for start in {0..$starts}; do
    KEYSTOW_TEST_VARIABLE=$($make $start)
    began=$EPOCHREALTIME
    "$@" > /dev/null 2>&1
    (( start > 0 )) && taken+=($(( EPOCHREALTIME - began )))
  done
  median $taken
}
the_same() { print same }
another() { print $1.$EPOCHREALTIME }

print "$(swift --version 2> /dev/null | head -1)"
for command in "package describe" build; do
  arguments=(${=command} --package-path $root --scratch-path $dir/build)
  printf 'swift %s, with nothing to do: %.2f s with the same value, %.2f s with another each time\n' \
    "$command" $(times the_same swift $arguments) $(times another swift $arguments)
done
