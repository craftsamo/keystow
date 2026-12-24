#!/bin/zsh -f
# Starts commands that keystow wraps where the shims of a version manager stand behind keystow's links, and shows what
# ran, for decision 0004. Each manager has a shim for the command and no version of its own to start, so it looks for
# the command elsewhere in PATH, where keystow's link comes first.
#
# The managers are the real ones, at the commits and releases named below, fetched from GitHub into a throwaway
# directory and checked against the digests below. They and keystow run with a home, a configuration and a PATH inside
# that directory and with nothing else, and the directory is removed afterwards. The commands at the end of PATH are
# made up, and the setting that keystow passes them is no secret.
# Usage: run.zsh [KEYSTOW]   (the debug build of this repository unless another is given; Apple silicon, the network)
set -uo pipefail
zmodload zsh/datetime zsh/zselect
here=${0:A:h}
keystow=${${1:-$here/../../.build/debug/keystow}:A}
[[ -x $keystow ]] || { print -u2 "no keystow at $keystow"; exit 1 }
dir=$(mktemp -d "${TMPDIR:-/tmp}/keystow-version-managers.XXXXXX")
dir=${dir:A}
trap 'rm -rf $dir' EXIT
# How many seconds a command gets before it is taken for one that never ends.
limit=10

# Fetches a commit of a repository into $dir/$1: name, repository, commit.
clone() {
  git init --quiet $dir/$1 && git -C $dir/$1 fetch --quiet --depth 1 https://github.com/$2 $3 &&
    git -C $dir/$1 checkout --quiet FETCH_HEAD || exit 1
}
# Unpacks an archive of a release into $dir/$1: name, address below github.com, SHA-256.
unpack() {
  mkdir $dir/$1
  curl -fsSL -o $dir/$1.tar.gz https://github.com/$2 || exit 1
  [[ ${$(shasum -a 256 $dir/$1.tar.gz)[(w)1]} == $3 ]] || { print -u2 "$2 is another file than expected"; exit 1 }
  tar -xzf $dir/$1.tar.gz -C $dir/$1 || exit 1
}
clone pyenv pyenv/pyenv 5d0b59c65816bf2b7b533ad984634a943c78bbb5
clone rbenv rbenv/rbenv 305403b95d9676f60218904ea7bdd33694ba366e
unpack asdf asdf-vm/asdf/releases/download/v0.20.2/asdf-v0.20.2-darwin-arm64.tar.gz \
  81638f812ec0e6bf8fe6f446f92a270f5682d001d1b15aa93e87fe6805e4ab3c
unpack aqua aquaproj/aqua/releases/download/v2.66.7/aqua_darwin_arm64.tar.gz \
  c348eac49741df55ef39e13c36c2c028aead1300085198197e82efbf0c9dc07c
unpack aqua-proxy aquaproj/aqua-proxy/releases/download/v1.2.14/aqua-proxy_darwin_arm64.tar.gz \
  ef088450b7af7f44e064d9c4f4c9b40ac79166c379532234dda2cd9dff5961b6
unpack volta volta-cli/volta/releases/download/v2.0.2/volta-2.0.2-macos.tar.gz \
  57f7b51d6fb975f5c48b5ddf68f75103055e19fd822e3e2ce58d2be6ab78977d

# The commands at the end of PATH, which say that they ran, with what, and which launch in a row started them.
home=$dir/home links=$dir/links system=$dir/system
mkdir -p $home/.config/keystow $links $system
for name in python3 ruby gh npm; do
  print -r -- '#!/bin/sh
launch=${KEYSTOW_STARTED%%:*}
arguments=$(for each in "$@"; do printf "[%s]" "$each"; done)
echo "'$name' ran with $arguments and S=$S${launch:+, by launch $launch in a row}"' > $system/$name
  chmod +x $system/$name
  ln -s $keystow $links/$name
  print -rl -- "[commands.$name.settings]" 'S = "passed"' >> $home/.config/keystow/config.toml
done
print -rl -- '[commands.asdf]' '[commands.aqua]' >> $home/.config/keystow/config.toml

# A shim of each manager: pyenv, rbenv and asdf make theirs for the commands of the versions they hold, and those of
# aqua and Volta are links to one program.
version() {
  mkdir -p $1
  print -rl -- '#!/bin/sh' 'echo "a version of its own ran with KEYSTOW_STARTED=$KEYSTOW_STARTED"' > $1/$2 && chmod +x $1/$2
}
clean=(/usr/bin/env -i HOME=$home CFFIXED_USER_HOME=$home XDG_CONFIG_HOME=$home/.config XDG_DATA_HOME=$home/.local/share
  TERM=dumb PYENV_ROOT=$dir/pyenv RBENV_ROOT=$dir/rbenv ASDF_DATA_DIR=$dir/asdf-data AQUA_ROOT_DIR=$dir/aqua-root
  VOLTA_HOME=$dir/volta-home)
version $dir/pyenv/versions/3.99.0/bin python3
version $dir/rbenv/versions/9.9.9/bin ruby
version $dir/rbenv/versions/9.9.9/bin python3
version $dir/asdf-data/installs/made-up/1.0.0/bin python3
$clean PATH=/usr/bin:/bin $dir/pyenv/bin/pyenv rehash
$clean PATH=/usr/bin:/bin $dir/rbenv/bin/rbenv rehash
mkdir -p $dir/asdf-data/plugins/made-up/bin
print -r -- 'made-up system' > $home/.tool-versions
$clean PATH=$dir/asdf:/usr/bin:/bin asdf reshim made-up 1.0.0
mkdir -p $dir/aqua-root/bin $dir/volta-home/bin
ln -s $dir/aqua-proxy/aqua-proxy $dir/aqua-root/bin/gh
ln -s $dir/volta/volta-shim $dir/volta-home/bin/npm

# Runs a command in the home directory with a PATH, and prints how it ended and how long it took: PATH, command and
# arguments. The command leads a process group of its own, which is killed at the end, so that nothing is left behind.
run() {
  local searched=$1 began=$EPOCHREALTIME; shift
  cd $home
  /usr/bin/perl -e 'setpgrp; exec @ARGV; exit 127' $clean PATH=$searched "$@" < /dev/null > $dir/out 2>&1 &
  local pid=$! ended=yes
  while kill -0 $pid 2> /dev/null; do
    (( EPOCHREALTIME - began > limit )) && { ended=no; break }
    zselect -t 1
  done
  kill -KILL -- -$pid 2> /dev/null
  wait $pid 2> /dev/null
  local code=$?
  local said=${"$(tail -n 1 $dir/out)"//$dir/<dir>}
  if [[ $ended == no ]]; then
    print -r -- "still running after $limit s"
  else
    printf '%s (exit %d, %.2f s)\n' "$said" $code $(( EPOCHREALTIME - began ))
  fi
}
# Shows a command with the directories of the shims alone, and with keystow's links before them: title, the
# directories, command and arguments.
show() {
  local title=$1 between=$2; shift 2
  print "\n== $title"
  print "alone:          $(run $between:$system:/usr/bin:/bin "$@")"
  print "behind keystow: $(run $links:$between:$system:/usr/bin:/bin "$@")"
}
print "$($keystow --version | sed 's/^/keystow /')"
show "pyenv, with no version set" $dir/pyenv/shims python3 a "b c"
show "rbenv, with the version system" $dir/rbenv/shims ruby a "b c"
show "pyenv behind rbenv, both with a shim and no version" $dir/rbenv/shims:$dir/pyenv/shims python3 a "b c"
show "asdf, with the version system" $dir/asdf-data/shims:$dir/asdf python3 a "b c"
ln -s $keystow $links/asdf
show "asdf, when keystow wraps asdf as well" $dir/asdf-data/shims:$dir/asdf python3 a "b c"
show "aqua, with the command in no configuration" $dir/aqua-root/bin:$dir/aqua gh a "b c"
ln -s $keystow $links/aqua
show "aqua, when keystow wraps aqua as well" $dir/aqua-root/bin:$dir/aqua gh a "b c"
show "Volta, with no version set" $dir/volta-home/bin npm a "b c"

print "\n== pyenv, with a version set, started twice behind keystow"
repeat 2; do run $links:$dir/pyenv/shims:$system:/usr/bin:/bin env PYENV_VERSION=3.99.0 python3 a; done
