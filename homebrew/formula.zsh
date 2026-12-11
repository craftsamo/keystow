#!/bin/zsh -f
# Writes keystow's formula for one source archive to standard output: the template beside this script, with the
# archive's URL and its SHA-256 where the template has its two marks, under a line that says where it comes from.
# Homebrew reads the version out of the URL, which ends in `keystow-<version>.tar.gz` or in `v<version>.tar.gz`.
#
# Usage: formula.zsh URL SHA256
#   URL   where the archive is: an https URL for the source of a release, or a file URL for an archive on the Mac
#         itself, as CI makes one of a commit
set -euo pipefail
setopt extended_glob

(( $# == 2 )) || { print -u2 "usage: formula.zsh URL SHA256"; exit 2 }
url=$1 sum=$2
if [[ $url != (https|file)://* || $url == *[\"\\[:space:]]* ]]; then
  print -u2 "formula.zsh: the first argument is no URL of an archive"
  exit 2
fi
[[ $sum == [0-9a-f](#c64) ]] || { print -u2 "formula.zsh: a SHA-256 is 64 hexadecimal digits"; exit 2 }

template=${0:A:h}/keystow.rb
formula=$(<$template)
[[ $formula == *'"@URL@"'*'"@SHA256@"'* ]] || { print -u2 "formula.zsh: $template lacks a mark"; exit 1 }
formula=${formula/@URL@/$url}
formula=${formula/@SHA256@/$sum}

print -r -- "# Written from homebrew/keystow.rb of keystow's repository, where a change to it belongs."
print -r -- $formula
