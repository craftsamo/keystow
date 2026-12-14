#!/bin/zsh -f
# Shows what git writes for a linked worktree, and what git makes of a directory that only claims to be one, for
# decision 0004. Everything lies in a throwaway directory that is removed afterwards, shown here as <dir>. git reads
# no configuration of the user or of the system, and nothing of keystow is started.
# Usage: probe.zsh
set -euo pipefail
dir=$(mktemp -d "${TMPDIR:-/tmp}/keystow-worktrees.XXXXXX")
dir=${dir:A}
trap 'rm -rf $dir' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
export GIT_AUTHOR_NAME=probe GIT_AUTHOR_EMAIL=probe@example.invalid
export GIT_COMMITTER_NAME=probe GIT_COMMITTER_EMAIL=probe@example.invalid

# Prints its arguments with the throwaway directory written as <dir>.
show() { print -r -- "${*//$dir/<dir>}" }
# Says whether the file that is named is there.
there() { [[ -e $1 ]] && print yes || print no }

print "$(git --version)"
git init --quiet $dir/repo
git -C $dir/repo commit --quiet --allow-empty -m first
git -C $dir/repo worktree add --quiet -b one $dir/wt

print "\n== A linked worktree, with absolute paths, the default"
show ".git file:              $(<$dir/wt/.git)"
show "worktrees/wt/gitdir:    $(<$dir/repo/.git/worktrees/wt/gitdir)"
show "worktrees/wt/commondir: $(<$dir/repo/.git/worktrees/wt/commondir)"
print "the .git file is a regular file and no link: $([[ -f $dir/wt/.git && ! -L $dir/wt/.git ]] && print yes || print no)"

print "\n== A linked worktree, with relative paths"
if git -C $dir/repo worktree add --quiet --relative-paths -b two $dir/rel 2>/dev/null; then
  show ".git file:               $(<$dir/rel/.git)"
  show "worktrees/rel/gitdir:    $(<$dir/repo/.git/worktrees/rel/gitdir)"
  show "worktrees/rel/commondir: $(<$dir/repo/.git/worktrees/rel/commondir)"
else
  print "this git has no --relative-paths"
fi

print "\n== The worktree of a bare repository"
git clone --quiet --bare $dir/repo $dir/bare.git
git -C $dir/bare.git worktree add --quiet -b three $dir/bwt
show ".git file:               $(<$dir/bwt/.git)"
show "worktrees/bwt/gitdir:    $(<$dir/bare.git/worktrees/bwt/gitdir)"
show "worktrees/bwt/commondir: $(<$dir/bare.git/worktrees/bwt/commondir)"
print "the bare repository holds .git itself: $(there $dir/bare.git/.git)"

print "\n== A submodule"
git -C $dir/repo -c protocol.file.allow=always submodule --quiet add $dir/bare.git sub
show ".git file:               $(<$dir/repo/sub/.git)"
print "its git directory holds commondir: $(there $dir/repo/.git/modules/sub/commondir)"
print "its git directory holds gitdir:    $(there $dir/repo/.git/modules/sub/gitdir)"

print "\n== A directory whose .git file only names the entry of the worktree wt"
mkdir $dir/forged
print -r -- "gitdir: $dir/repo/.git/worktrees/wt" > $dir/forged/.git
if toplevel=$(git -C $dir/forged rev-parse --show-toplevel 2>/dev/null); then
  show "git works in it; its top level: $toplevel"
  show "its common directory:           $(git -C $dir/forged rev-parse --path-format=absolute --git-common-dir)"
else
  print "git refuses to work in it"
fi
show "the entry still names:          $(<$dir/repo/.git/worktrees/wt/gitdir)"

print "\n== git worktree repair, run in that directory"
show "$(cd $dir/forged && git worktree repair 2>&1)"
show "the entry now names:            $(<$dir/repo/.git/worktrees/wt/gitdir)"

print "\n== A worktree whose directory is deleted, and not removed with git"
rm -rf $dir/rel
print "the entry is still there:       $(there $dir/repo/.git/worktrees/rel/gitdir)"
git -C $dir/repo worktree prune
print "after git worktree prune:       $(there $dir/repo/.git/worktrees/rel/gitdir)"
