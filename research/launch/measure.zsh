#!/bin/zsh -f
# Times the launch of the built keystow, with the store, the configuration and the repositories that run.zsh gives the
# prototype, so that its figures stand beside the prototype's in decision 0004. keystow is built in release mode into
# .build/ at the repository's root. Everything else lies in a throwaway directory that is removed afterwards.
#
# keystow is started with five variables and nothing else: PATH, HOME, CFFIXED_USER_HOME, XDG_CONFIG_HOME and
# XDG_DATA_HOME, each inside the throwaway directory. It finds its configuration and its data through HOME and the XDG
# variables, and the login keychain through CFFIXED_USER_HOME, so it reads no configuration, store or keychain of the
# user, and no value is printed. Two cases, a launch inside a command that stands outside repositories, add to
# those five a variable that such a command passed and KEYSTOW_PASSED, which names it. The last five are a launch in
# a linked worktree, four of them beside the same launch in the main worktree.
# Usage: measure.zsh [runs]   (1,000 starts of each case by default)
set -euo pipefail
here=${0:A:h}
root=${here:h:h}
build=$here/build
mkdir -p $build
dir=$(mktemp -d "${TMPDIR:-/tmp}/keystow-launch.XXXXXX")
dir=${dir:A}
home=$dir/home
store=$dir/store.keychain-db
shims=$dir/data/keystow/shims

cleanup() {
  # fixture delete removes the store; this catches a run that stopped half way.
  if [[ -e $store ]]; then /usr/bin/security delete-keychain $store 2>/dev/null || true; fi
  rm -rf $dir
}
trap cleanup EXIT

swift build -c release --package-path $root --product keystow -Xswiftc -suppress-warnings >/dev/null
keystow=$(swift build -c release --package-path $root --show-bin-path)/keystow
swiftc -O -suppress-warnings $here/fixture.swift -o $build/fixture
clang -O2 -Wall $here/launchbench.c -o $build/launchbench

# The wrapped commands are links to keystow. The real `true` does nothing, and the real `check` reports which
# variables reached it, never a value. Both lie in the throwaway directory, so PATH holds nothing outside it.
mkdir -p $dir/config/keystow $shims $dir/bin $home
print 'int main(void) { return 0; }' | clang -O2 -x c - -o $dir/bin/true
ln -s $keystow $shims/true
ln -s $keystow $shims/check
cat > $dir/bin/check <<'EOF'
#!/bin/sh
count=0
for n in 01 02 03 04 05 06 07 08 09 10 11 12 13 14 15 16 17 18 19 20; do
  eval "[ -n \"\${VAR_$n+set}\" ]" && count=$((count + 1))
done
private=no; [ -n "${PRIVATE_KEY+set}" ] && private=yes
marked=no; [ -n "${KEYSTOW_LAUNCH+set}" ] && marked=yes
first=unset; [ -n "${VAR_01+set}" ] && first=supplied; [ "${VAR_01-}" = passed ] && first=passed
echo "$count of VAR_01 to VAR_20 set; PRIVATE_KEY set: $private; marked: $marked; VAR_01: $first"
EOF
chmod +x $dir/bin/check
cat > $dir/config/keystow/config.toml <<EOF
store = "$store"

[commands.true]

[commands.check]
EOF

# Each repository holds .git and a .env that names an unrelated variable; some hold a declaration.
repository() {
  mkdir -p $dir/repos/$1/.git
  print 'UNRELATED=1' > $dir/repos/$1/.env
  if (( $# > 1 )); then print -r -- $2 > $dir/repos/$1/keystow.toml; fi
}
twenty='[secrets]'
for n in {01..20}; do twenty+=$'\n'"VAR_$n = \"bench/twenty/VAR_$n\""; done
repository none
repository one $'[secrets]\nVAR_01 = "bench/twenty/VAR_01"'
repository twenty $twenty
repository folder 'folders = ["bench/twenty/"]'
repository unallowed $'[secrets]\nVAR_01 = "bench/twenty/VAR_01"'
repository other $'[secrets]\nVAR_02 = "bench/twenty/VAR_02"'

# A linked worktree of a repository, made of the three files that git writes for one (research/worktrees), with the
# repository's declaration and .env. Its declaration has no record of its own: it is allowed where the repository's is.
worktree() {
  local entry=$dir/repos/$2/.git/worktrees/$1
  mkdir -p $entry $dir/repos/$1
  print -r -- "gitdir: $entry" > $dir/repos/$1/.git
  print -r -- "$dir/repos/$1/.git" > $entry/gitdir
  print -r -- "../.." > $entry/commondir
  cp $dir/repos/$2/keystow.toml $dir/repos/$2/.env $dir/repos/$1/
}
worktree linked one
worktree linkedno unallowed
worktree linked20 twenty

# The whole environment of every process that is timed or shown: five variables, each inside the throwaway directory.
environment=(
  PATH=$shims:$dir/bin HOME=$home CFFIXED_USER_HOME=$home XDG_CONFIG_HOME=$dir/config XDG_DATA_HOME=$dir/data
)
# The same inside a command that stands outside repositories and passed VAR_01: the variable, whose value here is the
# word "passed", and the record of its name. A launch in a repository whose declaration maps VAR_01 sets it in place
# of that entry, and one in a repository that maps another variable adds that one and leaves VAR_01 as it is.
outside=($environment VAR_01=passed KEYSTOW_PASSED=VAR_01)

$build/fixture create $dir
for name in one twenty folder other; do XDG_DATA_HOME=$dir/data $build/fixture allow $dir/repos/$name; done

for name in none one twenty folder unallowed; do
  print -n "$name: "
  (cd $dir/repos/$name && /usr/bin/env -i $environment $shims/check 2>/dev/null)
done
for name in other one; do
  print -n "$name, inside a command that passed VAR_01: "
  (cd $dir/repos/$name && /usr/bin/env -i $outside $shims/check 2>/dev/null)
done
for name in linked linkedno linked20; do
  print -n "$name, a linked worktree: "
  (cd $dir/repos/$name && /usr/bin/env -i $environment $shims/check 2>/dev/null)
done

/usr/bin/env -i $environment $build/launchbench ${1:-1000} \
  "true $dir/repos/none $dir/bin/true" \
  "nothing $dir/repos/none $shims/true" \
  "one $dir/repos/one $shims/true" \
  "twenty $dir/repos/twenty $shims/true" \
  "folder $dir/repos/folder $shims/true" \
  "unallowed $dir/repos/unallowed $shims/true"

/usr/bin/env -i $outside $build/launchbench ${1:-1000} \
  "added $dir/repos/other $shims/true" \
  "replaced $dir/repos/one $shims/true"

# A launch in a linked worktree beside the same launch in the main worktree: with one item, and with a declaration
# that is not allowed, which is what a launch that injects nothing costs at most there. The last is twenty items in a
# linked worktree, for the budget of a launch that reads twenty.
/usr/bin/env -i $environment $build/launchbench ${1:-1000} \
  "main $dir/repos/one $shims/true" \
  "linked $dir/repos/linked $shims/true" \
  "mainno $dir/repos/unallowed $shims/true" \
  "linkedno $dir/repos/linkedno $shims/true" \
  "linked20 $dir/repos/linked20 $shims/true"

$build/fixture delete $dir
