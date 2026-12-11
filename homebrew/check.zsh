#!/bin/zsh -f
# Installs keystow through a formula, as Homebrew does for whoever installs it, and holds the formula to Homebrew's
# own checks: its style, a build from source with no network after the dependency is fetched, the formula's test,
# and its audit.
#
# It installs keystow on the Mac that runs it, into Homebrew's prefix, so it is for a Mac that is thrown away
# afterwards, such as a runner of CI. The formula goes into the tap TAP of that Mac's Homebrew, which is made when it
# is not there, and is installed by its full name, which trusts that one formula.
#
# Usage: check.zsh TAP FORMULA
#   TAP       the tap to put the formula in, as user/name
#   FORMULA   the formula's file, as formula.zsh writes it
set -euo pipefail
setopt extended_glob

usage="usage: check.zsh TAP FORMULA"
(( $# == 2 )) || { print -u2 $usage; exit 2 }
tap=$1 formula=$2
[[ $tap == [a-z0-9-]##/[a-z0-9-]## ]] || { print -u2 $usage; exit 2 }
[[ -f $formula ]] || { print -u2 "check.zsh: $formula is no file"; exit 1 }

# Homebrew neither updates itself nor tidies up in the middle of the check.
export HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_INSTALL_CLEANUP=1 HOMEBREW_NO_ANALYTICS=1 HOMEBREW_NO_ENV_HINTS=1

taps=$(brew --repository)/Library/Taps
directory=$taps/${tap:h}/homebrew-${tap:t}
[[ -d $directory ]] || brew tap-new --no-git $tap
mkdir -p $directory/Formula
cp $formula $directory/Formula/keystow.rb
name=$tap/keystow

print "== style"
brew style --formula $name
# The install comes before whatever else loads the formula: it is what trusts the formula, as it does for a person
# who installs keystow, and Homebrew loads no formula of a tap that it was not told to trust.
print "== install"
brew install --formula $name
print "== test"
brew test $name
print "== audit"
brew audit --strict --formula $name
print "== installed"
print -r -- "$(command -v keystow) is keystow $(keystow --version)"
brew config | grep -E '^(HOMEBREW_VERSION|macOS|CLT|Xcode):'
