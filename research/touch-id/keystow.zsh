#!/bin/zsh -f
# A check of keystow itself, for decision 0006: runs the built keystow against two throwaway stores on this Mac's
# Secure Enclave, and says after each step whether keystow did what the decision has. It checks what needs nobody:
# nothing in it asks for Touch ID. A recovery key is shown to the script, at a pseudo-terminal of its own, and typed
# back by it.
#
# Every value is made up, and so are the recovery keys. keystow is started with a home, a configuration and a PATH
# inside a throwaway directory and with nothing else, so it reads no configuration, store or keychain of the person
# who runs it. The directory and both stores are removed afterwards.
#
# Usage: keystow.zsh
# Needs macOS 26 or later with Xcode, Touch ID with a finger enrolled, and for one step `age` 1.3.0 or later.
set -uo pipefail
zmodload zsh/datetime zsh/system zsh/zpty

here=${0:A:h}
root=${here:h:h}
build=$here/build
mkdir -p $build
dir=$(mktemp -d "${TMPDIR:-/tmp}/keystow-guided.XXXXXX")
dir=${dir:A}
home=$dir/home
shims=$dir/data/keystow/shims
results=$build/keystow-results.txt

# Only the process that made the directory removes it: a part of this script that runs as a process of its own, as
# what a pseudo-terminal runs does, ends with this trap too, and removes nothing.
owner=$sysparams[pid]
cleanup() {
  (( sysparams[pid] == owner )) || return 0
  zpty -d terminal 2> /dev/null
  for name in first second; do
    if [[ -e $dir/$name.keychain-db ]]; then $build/store delete $dir $name 2>/dev/null || true; fi
  done
  rm -rf $dir
}
trap cleanup EXIT
# A signal that would end the script ends it as an exit does, so that the stores are removed then too.
trap 'exit 1' HUP INT TERM

print "building keystow and the helper of this check ..."
swift build -c release --package-path $root --product keystow -Xswiftc -suppress-warnings >/dev/null || exit 1
built=$(swift build -c release --package-path $root --show-bin-path)/keystow
swiftc -O -suppress-warnings $here/store.swift -o $build/store || exit 1

# The whole environment of every keystow that is started: each variable inside the throwaway directory, and the name
# of a terminal that has an alternate screen, which keystow asks for before it shows a recovery key.
mkdir -p $dir/config/keystow $shims $dir/bin $home
environment=(
  PATH=$shims:$dir/bin HOME=$home CFFIXED_USER_HOME=$home XDG_CONFIG_HOME=$dir/config XDG_DATA_HOME=$dir/data
  TERM=xterm
)
keystow() { /usr/bin/env -i $environment $built "$@" }

# Names the store that keystow opens, and adds what else the configuration is to hold.
use_store() { print -r -- "store = \"$dir/$1.keychain-db\"${2:-}" > $dir/config/keystow/config.toml }

# The values are made up, and no step prints one: a step compares what it got with what it stored.
plain=not-a-real-value-0
secret=not-a-real-value-1
second=not-a-real-value-2
lines=$'not-a-real-line-1\nnot-a-real-line-2'

# What Apple's security command gives as the data of the item $1 in the store $2. It writes data that holds a line
# feed as hex, which is turned back here.
hex='^([0-9a-f][0-9a-f])+$'
through_security() {
  local held
  held=$(/usr/bin/security find-generic-password -s keystow -a $1 -w $dir/$2.keychain-db 2> /dev/null) || return 1
  if [[ $held =~ $hex ]]; then print -rn -- $held | /usr/bin/xxd -r -p; else print -rn -- $held; fi
}

passed=0
failed=0
# verdict WHAT STATUS: says and keeps whether a step did WHAT, which it did when STATUS is 0.
verdict() {
  local mark=ok
  if (( $2 == 0 )); then
    passed=$((passed + 1))
  else
    failed=$((failed + 1))
    mark=FAIL
  fi
  print -r -- "      ${(r:6:)mark}$1"
  print -r -- "${(r:6:)mark}$1" >> $results
}
# note WHAT: says and keeps WHAT, which explains the verdict after it.
note() {
  print -r -- "      note  $1"
  print -r -- "note  $1" >> $results
}
# Keeps what keystow said on standard error in the command before, which holds no value, above the verdict of it.
said() { sed 's/^/      | /' $dir/stderr >> $results }

# keystow at a terminal, where it shows a recovery key and takes one: it takes a key from a terminal and from nothing
# else. The terminal is a pseudo-terminal of this script, which reads what keystow shows there and types as a person
# would, so that the person at the Mac has no key to copy. What keystow says on standard error goes to a file, and
# its exit code to another. The pause lets what keystow wrote last be read before the terminal goes.
at_terminal() {
  keystow "$@" 2> $dir/stderr
  print $? > $dir/status
  sleep 0.5
}
# What keystow wrote at the terminal since it was started there.
screen=
# start_at_terminal ARGUMENT...: starts keystow with the arguments at the terminal.
start_at_terminal() {
  screen=
  rm -f $dir/status
  zpty -b terminal at_terminal "$@"
}
# until_shown TEXT SECONDS: reads what keystow writes until that ends with TEXT, as it does when keystow waits for an
# answer there. It gives up once keystow has ended, or after SECONDS.
until_shown() {
  local chunk
  local -F limit=$(( EPOCHREALTIME + $2 ))
  while [[ $screen != *$1 ]] && (( EPOCHREALTIME < limit )); do
    if zpty -r -t terminal chunk 2> /dev/null; then
      screen+=$chunk
    elif [[ -s $dir/status ]]; then
      break
    else
      sleep 0.05
    fi
  done
  [[ $screen == *$1 ]]
}
# until_done SECONDS: reads on until keystow has ended, takes the terminal away, and returns keystow's exit code, or
# 124 when keystow had not ended after SECONDS.
until_done() {
  local chunk
  local -F limit=$(( EPOCHREALTIME + $1 ))
  while [[ ! -s $dir/status ]] && (( EPOCHREALTIME < limit )); do
    if zpty -r -t terminal chunk 2> /dev/null; then screen+=$chunk; else sleep 0.05; fi
  done
  while zpty -r -t terminal chunk 2> /dev/null; do screen+=$chunk; done
  zpty -d terminal 2> /dev/null
  [[ -s $dir/status ]] || return 124
  return $(<$dir/status)
}
# keep_key FILE: keeps in FILE the recovery key that the terminal shows.
keep_key() {
  [[ $screen =~ 'AGE-SECRET-KEY-PQ-1[A-Z0-9]+' ]] || return 1
  print -r -- $MATCH > $1
}
# type_key FILE: types the recovery key that FILE holds, and Return.
type_key() { zpty -w terminal "$(<$1)" }
# on_alternate_screen_alone FILE: whether keystow wrote the recovery key that FILE holds on the terminal's alternate
# screen and nowhere else: after it went there, before it cleared that screen and left it, and not on standard error.
on_alternate_screen_alone() {
  [[ -s $1 ]] || return 1
  local key=$(<$1) enter=$'\e[?1049h' leave=$'\e[2J\e[?1049l'
  [[ $screen == *$enter*$key*$leave* && ${screen%%$enter*} != *$key* && ${screen##*$leave} != *$key* ]] &&
    [[ $(<$dir/stderr) != *$key* ]]
}

print -r -- "keystow $(keystow --version), macOS $(sw_vers -productVersion), $(sysctl -n machdep.cpu.brand_string), $(date +%F)" \
  > $results

print "\n== what needs nobody"
$build/store create $dir first && $build/store create $dir second
verdict "two throwaway stores were made" $?
use_store first
out=$(keystow check 2> $dir/stderr)
[[ $? == 0 && $out == *"(unlocked)"*"no problems found"* ]]
verdict "keystow opens the first store and finds no problem in it" $?
print -rn -- $plain | keystow set guided/PLAIN 2> $dir/stderr
verdict "an item that is not protected is stored" $?
[[ $(keystow get guided/PLAIN 2> $dir/stderr) == $plain ]]
verdict "and read with nobody asked" $?
[[ $($build/store copy $dir first guided/PLAIN) == "not sealed" ]]
verdict "a copy of the store's file, unlocked with the store's password, holds that item as it is" $?
$build/store sealed $dir first guided/PLAIN > /dev/null 2>&1
(( $? != 0 ))
verdict "and the helper of this check prints no value" $?
print -rn -- $lines | keystow set guided/LINES 2> $dir/stderr
[[ $? == 0 && $(through_security guided/LINES first) == $lines ]]
verdict "security gives an item of two lines as the store keeps it" $?
print -rn -- $secret | keystow set guided/SECRET --exposure protected 2> $dir/stderr
code=$?
said
[[ $code == 7 && $(<$dir/stderr) == *"keystow rekey"* ]]
verdict "a protected item is refused before the store has a recovery key, with 7 and keystow rekey named" $?
keystow rekey < /dev/null 2> $dir/stderr
code=$?
said
[[ $code == 1 ]]
verdict "rekey shows no key without a terminal, and exits with 1" $?

start_at_terminal rekey
until_shown "Type the key to go on: " 30 && keep_key $dir/key-1 && type_key $dir/key-1
until_done 30
code=$?
said
[[ $code == 0 && $(<$dir/stderr) == *"the store has a recovery key and keys of this Mac"* ]]
verdict "at a terminal rekey showed a recovery key, took it typed back, and gave the store that key and keys of this Mac" $?
on_alternate_screen_alone $dir/key-1
verdict "keystow wrote the key on the terminal's alternate screen alone, which it cleared and left" $?
print -rn -- $secret | keystow set guided/SECRET --exposure protected 2> $dir/stderr
code=$?
print -rn -- $second | keystow set guided/SECOND --exposure protected 2> $dir/stderr
(( code == 0 && $? == 0 ))
verdict "two protected items were stored" $?

use_store first $'\n\n[commands.guided-env.secrets]\nS = "guided/SECRET"\nP = "guided/PLAIN"'
ln -s $built $shims/guided-env
# The real command says which variables reached it, and never a value.
cat > $dir/bin/guided-env <<'EOF'
#!/bin/sh
s=no; [ -n "${S+set}" ] && s=yes
p=no; [ -n "${P+set}" ] && p=yes
echo "S set: $s; P set: $p"
EOF
chmod +x $dir/bin/guided-env
out=$(cd $dir && /usr/bin/env -i $environment $shims/guided-env 2> $dir/stderr)
code=$?
said
[[ $code == 0 && $out == "S set: no; P set: yes" ]]
verdict "a launch passes the item that is not protected, and not the protected one" $?
held=$(through_security guided/SECRET first)
[[ $held == "-----BEGIN AGE ENCRYPTED FILE-----"* && $held != *$secret* ]]
verdict "security gives the sealed value of the protected item, and nothing of its value" $?
[[ $($build/store copy $dir first guided/SECRET) == sealed ]]
verdict "a copy of the store's file, unlocked with the store's password, holds the sealed value as well" $?
keystow backup --plaintext $dir/backup.json 2> $dir/stderr
code=$?
said
backup=$(<$dir/backup.json)
[[ $code == 0 && $backup == *'"sealed"'* && $backup == *'"protection"'* && $backup != *$secret* && $backup != *$second* ]]
verdict "a backup holds the protected items sealed, with the record of the keys, and neither value" $?

use_store second
keystow restore $dir/backup.json 2> $dir/stderr
code=$?
said
[[ $code == 0 ]]
verdict "restore stored the items in the second store" $?
# On this Mac the backup's record names keys that are this Mac's own, so the restored store would read with a touch.
# Taking the record away stands in for a Mac that never had the keys.
$build/store forget $dir second
out=$(keystow check 2> $dir/stderr)
[[ $? == 9 && $out == *"guided/SECRET: this Mac's keys do not open it"* ]]
verdict "check reports the protected items as ones that this Mac's keys do not open, with 9" $?
out=$(keystow get guided/SECRET 2> $dir/stderr)
code=$?
said
[[ $code == 7 && -z $out && $(<$dir/stderr) == *"keystow recover"* ]]
verdict "a read is refused before any dialog, with 7 and keystow recover named" $?
start_at_terminal recover
until_shown "Recovery key: " 30 && type_key $dir/key-1
until_done 30
code=$?
said
[[ $code == 0 && $(<$dir/stderr) == *"sealed 2 protected items"* ]]
verdict "at a terminal recover took the recovery key, made keys for this Mac and sealed both items to them" $?
out=$(keystow check 2> $dir/stderr)
[[ $? == 0 && $out == *"no problems found"* ]]
verdict "and check finds no problem in that store any more" $?
if command -v age > /dev/null; then
  $build/store sealed $dir second guided/SECRET > $dir/value.age
  [[ $? == 0 && $(age -d -i $dir/key-1 $dir/value.age 2> /dev/null) == $secret ]]
  verdict "age $(age --version) opens the sealed value with the recovery key alone" $?
else
  note "age is not installed, so the recovery key was not tried without keystow"
fi

print "\n$passed passed, $failed failed. Nothing asked for Touch ID."
exit $failed
