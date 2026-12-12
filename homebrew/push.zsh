#!/bin/zsh -f
# Brings a formula that was checked to the tap: commits Formula/keystow.rb in a clone of the tap, and pushes the
# commit to the branch that the clone is on.
#
# The tap on GitHub is pushed to over SSH, with a deploy key of the tap that may write to it. The key's private half
# is read from the variable HOMEBREW_TAP_DEPLOY_KEY, and lies in a file only while this script runs. GitHub is taken
# for GitHub by the host key that it publishes, and by no other.
#
# Usage: push.zsh [--rehearse] CLONE SUBJECT REMOTE
#   CLONE       the directory of the clone, which holds the formula to push
#   SUBJECT     the subject of the commit, such as `keystow 0.1.0`
#   REMOTE      where to push: git@github.com:USER/homebrew-NAME.git, or a repository of another kind, for which no
#               key is read
#   --rehearse  does all of it but the change itself: the remote takes the key and is asked whether it would take
#               the commit, and its branch stays as it is
set -euo pipefail

usage="usage: push.zsh [--rehearse] CLONE SUBJECT REMOTE"
rehearse=()
if [[ ${1:-} == --rehearse ]]; then rehearse=(--dry-run); shift; fi
(( $# == 3 )) || { print -u2 $usage; exit 2 }
clone=$1 subject=$2 remote=$3
formula=Formula/keystow.rb
# The host key of github.com, as https://api.github.com/meta has it.
host_key="github.com ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl"

cd $clone
[[ -f $formula ]] || { print -u2 "push.zsh: $clone has no $formula"; exit 1 }
if [[ $remote == git@github.com:* ]]; then
  [[ -n ${HOMEBREW_TAP_DEPLOY_KEY:-} ]] || { print -u2 "push.zsh: HOMEBREW_TAP_DEPLOY_KEY holds no key"; exit 1 }
  keys=$(mktemp -d)
  trap 'rm -rf $keys' EXIT
  (umask 077 && print -r -- $HOMEBREW_TAP_DEPLOY_KEY > $keys/key)
  print -r -- $host_key > $keys/known_hosts
  export GIT_SSH_COMMAND="ssh -i $keys/key -o IdentitiesOnly=yes -o StrictHostKeyChecking=yes"
  GIT_SSH_COMMAND+=" -o UserKnownHostsFile=$keys/known_hosts"
fi

git add $formula
if git diff --cached --quiet; then
  print "the tap has this formula already"
  exit 0
fi
# The commit is the workflow's, under the name that GitHub gives what its workflows commit.
git -c user.name="github-actions[bot]" -c user.email="41898282+github-actions[bot]@users.noreply.github.com" \
  commit --quiet --message $subject
git push --quiet $rehearse $remote HEAD:refs/heads/$(git symbolic-ref --short HEAD)
if (( $#rehearse )); then
  print "the tap would take $(git rev-parse --short HEAD), $subject"
else
  print "pushed $(git rev-parse --short HEAD), $subject"
fi
