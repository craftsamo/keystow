# Linked worktrees

`probe.zsh` shows what git writes for a linked worktree, and what git makes of a directory that only claims to be one. [Decision 0004](../../docs/decisions/0004-injection.md) rests on both: an approval of a repository's declaration holds in every worktree that the repository lists, and keystow tells such a worktree by three files that git writes, without running git.

It works in a throwaway directory that it removes afterwards. git reads no configuration of the user or of the system, and nothing of keystow is started.

| What it shows                                                               | What the decision takes from it                                            |
| --------------------------------------------------------------------------- | -------------------------------------------------------------------------- |
| The three files of a linked worktree, with absolute and with relative paths | keystow reads each of them both ways                                       |
| The same for the worktree of a bare repository                              | Its git directory is not named `.git`, and holds none                      |
| A submodule's `.git` file                                                   | It leads to no entry of a worktree, so a submodule stays a root of its own |
| A directory whose `.git` file only names the entry of another worktree      | git works in it, so git's answer does not show that a repository lists it  |
| `git worktree repair`, run in that directory                                | It makes the entry name the directory: a limit of what the files can show  |
| A worktree whose directory is deleted, and not removed with git             | Its entry stays until `git worktree prune`: the same limit                 |

## Running

On a Mac with the Command Line Tools:

```sh
research/worktrees/probe.zsh
```

## What it printed

On 2026-12-14, with the throwaway directory shown as `<dir>`:

```text
git version 2.54.0 (Apple Git-157)

== A linked worktree, with absolute paths, the default
.git file:              gitdir: <dir>/repo/.git/worktrees/wt
worktrees/wt/gitdir:    <dir>/wt/.git
worktrees/wt/commondir: ../..
the .git file is a regular file and no link: yes

== A linked worktree, with relative paths
.git file:               gitdir: ../repo/.git/worktrees/rel
worktrees/rel/gitdir:    ../../../../rel/.git
worktrees/rel/commondir: ../..

== The worktree of a bare repository
.git file:               gitdir: <dir>/bare.git/worktrees/bwt
worktrees/bwt/gitdir:    <dir>/bwt/.git
worktrees/bwt/commondir: ../..
the bare repository holds .git itself: no

== A submodule
.git file:               gitdir: ../.git/modules/sub
its git directory holds commondir: no
its git directory holds gitdir:    no

== A directory whose .git file only names the entry of the worktree wt
git works in it; its top level: <dir>/forged
its common directory:           <dir>/repo/.git
the entry still names:          <dir>/wt/.git

== git worktree repair, run in that directory
repair: gitdir incorrect: <dir>/repo/.git/worktrees/wt/gitdir
the entry now names:            <dir>/forged/.git

== A worktree whose directory is deleted, and not removed with git
the entry is still there:       yes
after git worktree prune:       no
```
