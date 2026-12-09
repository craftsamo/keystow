#!/bin/zsh -f
# Builds the launch prototype, sets up a throwaway store, configuration and repositories, shows what reaches the real
# command in each repository, and times the launches. Everything but the build in build/ lies in a throwaway directory
# that is removed afterwards, so the user's own keychains and configuration are never read or changed, and no value is
# printed.
# Usage: run.zsh [runs]   (1,000 starts of each case by default)
set -euo pipefail
here=${0:A:h}
build=$here/build
mkdir -p $build
dir=$(mktemp -d "${TMPDIR:-/tmp}/keystow-launch.XXXXXX")
dir=${dir:A}
store=$dir/store.keychain-db
shims=$dir/data/keystow/shims

cleanup() {
  # fixture delete removes the store; this catches a run that stopped half way.
  if [[ -e $store ]]; then /usr/bin/security delete-keychain $store 2>/dev/null || true; fi
  rm -rf $dir
}
trap cleanup EXIT

swiftc -O -suppress-warnings $here/launch.swift -o $build/launch
swiftc -O -suppress-warnings $here/fixture.swift -o $build/fixture
clang -O2 -Wall $here/launchbench.c -o $build/launchbench

# The wrapped commands are links to the prototype. The real `check` reports which variables reached it, never a value.
mkdir -p $dir/config/keystow $shims $dir/bin
ln -s $build/launch $shims/true
ln -s $build/launch $shims/check
cat > $dir/bin/check <<'EOF'
#!/bin/sh
count=0
for n in 01 02 03 04 05 06 07 08 09 10 11 12 13 14 15 16 17 18 19 20; do
  eval "[ -n \"\${VAR_$n+set}\" ]" && count=$((count + 1))
done
private=no; [ -n "${PRIVATE_KEY+set}" ] && private=yes
marked=no; [ -n "${KEYSTOW_LAUNCH+set}" ] && marked=yes
echo "$count of VAR_01 to VAR_20 set; PRIVATE_KEY set: $private; marked: $marked"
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

export XDG_CONFIG_HOME=$dir/config XDG_DATA_HOME=$dir/data PATH=$shims:$dir/bin:/usr/bin:/bin
unset KEYSTOW_LAUNCH KEYSTOW_VARIANT KEYSTOW_NO_REVEAL PRIVATE_KEY
for n in {01..20}; do unset VAR_$n; done

$build/fixture create $dir
for name in one twenty folder; do $build/fixture allow $dir/repos/$name; done

for name in none one twenty folder unallowed; do
  print -n "$name: "
  (cd $dir/repos/$name && check)
done

$build/launchbench ${1:-1000} \
  "true $dir/repos/none /usr/bin/true" \
  "nothing $dir/repos/none $shims/true" \
  "one $dir/repos/one $shims/true" \
  "twenty $dir/repos/twenty $shims/true" \
  "folder $dir/repos/folder $shims/true" \
  "unallowed $dir/repos/unallowed $shims/true"

$build/fixture delete $dir
