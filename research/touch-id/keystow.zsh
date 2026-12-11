#!/bin/zsh -f
# The guided check of keystow itself, for decision 0006: runs the built keystow against two throwaway stores on this
# Mac's Secure Enclave, and says after each step whether keystow did what the decision has. Its first part needs
# nobody. Its second part needs the owner of the Mac, who answers eight Touch ID dialogs as the script says before
# each one, and has nothing else to do: a recovery key is shown to the script, at a pseudo-terminal of its own, and
# typed back by it.
#
# Every value is made up, and so are the recovery keys. keystow is started with a home, a configuration and a PATH
# inside a throwaway directory and with nothing else, so it reads no configuration, store or keychain of the person
# who runs it. The directory and both stores are removed afterwards.
#
# Usage: keystow.zsh [--texts FILE]   a minute alone, and then about five minutes with the owner of the Mac: five
#                                     touches, a cancel, a minute's wait and a locked screen
#        keystow.zsh preflight        only the part that needs nobody: nothing asks for Touch ID
# FILE replaces what the person is told and asked, for one who reads another language: a line of it is NAME=TEXT,
# for a name that `text` has below.
# Needs macOS 26 or later with Xcode, Touch ID with a finger enrolled, and for two steps `age` 1.3.0 or later.
set -uo pipefail
zmodload zsh/datetime zsh/system zsh/zpty

# What the person at the Mac is told and asked, each text under its name.
typeset -A text=(
  alone "First what needs nobody, for about a minute. There is nothing to do yet."
  answers "A question is answered with y for yes or n for no, and Return."
  no_dialog "Did a Touch ID dialog come up so far?"
  stopped "That part found a problem, so the part that needs you was not begun."
  begin "From here on you are needed, for about five minutes. A Touch ID dialog comes eight times."
  begin_how "Before each one, this says what to do with it, and nothing comes until you press Return."
  head_read "a read"
  head_cancel "a dialog that is cancelled"
  head_leave "a dialog that nobody answers"
  head_lock "behind a locked screen"
  head_run "two protected items for a command"
  head_recovered "an item of the store that was recovered"
  head_rekey "another recovery key"
  head_unprotect "taking the protection off"
  says "The dialog of this step says:"
  same "The same dialog comes again."
  touch "Touch the sensor."
  cancel "This time do not touch the sensor: click Cancel in the dialog."
  leave "This time do nothing at all, no touch and no click: keystow takes the dialog down after 60 seconds."
  lock "This time no dialog is to be seen. After Return, lock the screen within 20 seconds, with Control-Command-Q."
  unlock "Then do not touch the sensor until you hear a sound, and unlock the screen when you do, or after 15 seconds when you hear none."
  key "A new recovery key follows the touch. This script reads it and types it back, so there is nothing to copy."
  ready "Press Return, and the dialog comes."
  ready_lock "Press Return, and then lock the screen."
  said "Did the dialog say that?"
  said_once "Was there one dialog, and did it say that?"
  waited "Was a Touch ID dialog up when you unlocked the screen?"
  again_touch "The dialog was not approved, and this step needs a touch. Once more."
  again_cancel "The dialog was not cancelled, and this step needs a click on Cancel. Once more."
  again_leave "The dialog was answered, and this step needs it left alone. Once more."
  again_lock "The screen was not locked within 20 seconds. Once more."
  passed "passed"
  failed "failed"
  kept "What each step found is in"
)

usage="usage: keystow.zsh [--texts FILE] | keystow.zsh preflight"
mode=guided
while (( $# > 0 )); do
  case $1 in
    preflight) mode=preflight ;;
    --texts)
      if (( $# < 2 )); then print -u2 $usage; exit 64; fi
      # An empty line says nothing, and neither does one that begins with #.
      while IFS= read -r line || [[ -n $line ]]; do
        [[ -z $line || $line == \#* ]] && continue
        name=${line%%=*}
        if [[ $line != *=* ]] || (( ! ${+text[$name]} )); then
          print -u2 "keystow.zsh: $2: no text is named $name"
          exit 1
        fi
        text[$name]=${line#*=}
      done < $2 || exit 1
      shift
      ;;
    *) print -u2 $usage; exit 64 ;;
  esac
  shift
done
if [[ $mode == guided && ( ! -t 0 || ! -t 1 ) ]]; then
  print -u2 "keystow.zsh: the check needs a terminal, and the owner of the Mac at it: keystow.zsh preflight runs what needs nobody"
  exit 1
fi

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

# tell NAME...: says each text that is named to the person at the Mac.
tell() {
  local name
  for name; do print -r -- "==> ${text[$name]}"; done
}
# Takes away what was typed before a question, so that a key pressed while a dialog was up answers nothing.
forget_typed() {
  local typed
  while read -r -t typed; do :; done
}
# ask NAME WANTED WHAT: asks the person the question NAME, and takes WHAT as done when the answer is WANTED, y or n.
ask() {
  local answer=
  forget_typed
  until [[ ${answer:l} == [yn]* ]]; do read -r "answer?==> ${text[$1]} (y/n) " || break; done
  [[ ${answer:l} == $2* ]]
  verdict $3 $?
}
# pause NAME: says the text NAME, and waits for Return.
pause() {
  forget_typed
  read -r "?==> ${text[$1]} "
}
# step NUMBER NAME: begins a step of the part that needs the person, under the text NAME. A store that macOS locked
# in the meantime is unlocked again first, and noted: keystow finds the password of a locked store in the login
# keychain, which the throwaway home has none of.
step() {
  local name
  for name in first second; do
    if [[ $($build/store unlock $dir $name) == "was locked" ]]; then
      note "the store $name was found locked before the step $1, and was unlocked again"
    fi
  done
  print
  print -r -- "== $1/8  ${text[$2]}"
}
# dialog_says REASON: says what the dialog of the step says, which is in English whatever the person reads.
dialog_says() {
  tell says
  print -r -- "        $1"
}

# Whether the screen is locked.
locked() { [[ $($build/store screen) == locked ]] }

# What became of the Touch ID dialog of the keystow that ended with `code`, as keystow said it: left in `ended`.
ended=
end_of_dialog() {
  case $(<$dir/stderr) in
    *"Touch ID dialog was cancelled"*) ended=cancelled ;;
    *"Touch ID dialog had no answer"*) ended=unanswered ;;
    *"took the Touch ID dialog away"*) ended=taken-away ;;
    *"met no finger"*) ended=unmatched ;;
    *) if [[ $code == 0 ]]; then ended=approved; else ended=other; fi ;;
  esac
}
# with_dialog WANTED AGAIN READY STEP: has the person press Return after the text READY, and runs the function STEP,
# which starts a keystow that raises a dialog and leaves in `ended` what became of it. Both are done again, three
# times at most and after the text AGAIN, while the person did another thing with the dialog than the step asks
# for, which is WANTED. What keystow did then is not the person's doing, and is the step's outcome.
with_dialog() {
  local try
  for try in 1 2 3; do
    pause $3
    $4
    [[ $ended == $1 || $ended == other ]] && return
    note "try $try came to \"$ended\", where the step asks for \"$1\""
    (( try < 3 )) && tell $2
  done
}

# The steps that raise a dialog. Each leaves keystow's exit code in `code`, and what keystow wrote in `out`.
out=
code=
start=0
elapsed=0
read_secret() {
  out=$(keystow get guided/SECRET 2> $dir/stderr)
  code=$?
  end_of_dialog
}
left_alone() {
  # The seconds that are left, every ten, so that the person sees that the minute runs.
  print -n "      60"
  ( for left in 50 40 30 20 10; do sleep 10; print -n " $left"; done ) &
  local ticker=$!
  start=$EPOCHREALTIME
  out=$(keystow get guided/SECRET 2> $dir/stderr)
  code=$?
  elapsed=$(( EPOCHREALTIME - start ))
  kill $ticker 2> /dev/null
  wait $ticker 2> /dev/null
  print
  end_of_dialog
}
behind_a_lock() {
  local -F limit=$(( EPOCHREALTIME + 20 ))
  out=
  code=
  : > $dir/stderr
  until locked || (( EPOCHREALTIME > limit )); do sleep 0.2; done
  if ! locked; then
    ended=unlocked
    return
  fi
  # The lock has a moment to settle, and then keystow asks behind it.
  sleep 3
  start=$EPOCHREALTIME
  out=$(keystow get guided/SECRET 2> $dir/stderr)
  code=$?
  elapsed=$(( EPOCHREALTIME - start ))
  end_of_dialog
  # The sound says that the screen may be unlocked, to a person who cannot see the terminal.
  /usr/bin/afplay /System/Library/Sounds/Glass.aiff 2> /dev/null
  limit=$(( EPOCHREALTIME + 300 ))
  while locked && (( EPOCHREALTIME < limit )); do sleep 0.5; done
}
run_compare() {
  keystow run A=guided/SECRET B=guided/SECOND -- compare --flag 2> $dir/stderr
  code=$?
  end_of_dialog
}
rekey_again() {
  start_at_terminal rekey
  # The dialog comes first, and stands for a minute at most. The key is shown after it.
  until_shown "Type the key to go on: " 75 && keep_key $dir/key-2 && type_key $dir/key-2
  until_done 30
  code=$?
  end_of_dialog
}
unprotect() {
  keystow edit guided/SECRET --exposure explicit 2> $dir/stderr
  code=$?
  end_of_dialog
}

print -r -- "keystow $(keystow --version), macOS $(sw_vers -productVersion), $(sysctl -n machdep.cpu.brand_string), $(date +%F)" \
  > $results

print "\n== what needs nobody"
[[ $mode == guided ]] && tell alone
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

if [[ $mode == preflight ]]; then
  print "\n$passed passed, $failed failed. Nothing asked for Touch ID."
  exit $failed
fi
print
if (( failed > 0 )); then
  tell stopped
  print -r -- "==> ${text[kept]} $results"
  exit $failed
fi
tell answers
ask no_dialog n "what needs nobody raised no Touch ID dialog"
tell begin begin_how

# The command of step 5 compares what it was given with what was stored, and prints neither.
cat > $dir/bin/compare <<'EOF'
#!/bin/sh
[ "$A" = "not-a-real-value-1" ] && [ "$B" = "not-a-real-value-2" ] && [ "$1" = "--flag" ] && exit 0
exit 9
EOF
chmod +x $dir/bin/compare
use_store first

step 1 head_read
dialog_says "read the protected item guided/SECRET"
tell touch
with_dialog approved again_touch ready read_secret
said
[[ $ended == approved && $out == $secret ]]
verdict "get wrote the value after a touch" $?
ask said y "the dialog said what was read"

step 2 head_cancel
tell same cancel
with_dialog cancelled again_cancel ready read_secret
said
[[ $ended == cancelled && $code == 3 && -z $out ]]
verdict "a read whose dialog is cancelled writes nothing and exits with 3" $?

step 3 head_leave
tell same leave
with_dialog unanswered again_leave ready left_alone
said
note "the read took $(printf '%.0f' $elapsed) s"
[[ $ended == unanswered && $code == 3 && -z $out ]] && (( elapsed > 55 && elapsed < 70 ))
verdict "a dialog with no answer is taken down after 60 s, and the read exits with 3" $?

step 4 head_lock
tell lock unlock
with_dialog taken-away again_lock ready_lock behind_a_lock
said
note "the read took $(printf '%.2f' $elapsed) s"
[[ $ended == taken-away && $code == 3 && -z $out ]] && (( elapsed < 5 ))
verdict "behind a locked screen a read is refused at once, with 3, and keystow says that macOS took the dialog away" $?
ask waited n "no dialog waited behind the lock"

step 5 head_run
dialog_says "read 2 protected items for compare"
tell touch
with_dialog approved again_touch ready run_compare
said
[[ $ended == approved ]]
verdict "run started the command with both values after one touch" $?
ask said_once y "one dialog said what was read, and for which command"

use_store second
step 6 head_recovered
dialog_says "read the protected item guided/SECRET"
tell touch
with_dialog approved again_touch ready read_secret
said
[[ $ended == approved && $out == $secret ]]
verdict "an item of the store that was recovered is read after a touch" $?

step 7 head_rekey
dialog_says "seal 2 protected items to a new recovery key"
tell touch key
with_dialog approved again_touch ready rekey_again
said
[[ $ended == approved && $(<$dir/stderr) == *"replaced the recovery key, and sealed 2 protected items"* ]]
verdict "rekey asked for a touch, then showed a new key, and sealed both items to it" $?
ask said y "the dialog said that the items are sealed to a new recovery key"
on_alternate_screen_alone $dir/key-2
verdict "keystow wrote the new key on the terminal's alternate screen alone" $?
if command -v age > /dev/null; then
  $build/store sealed $dir second guided/SECRET > $dir/value.age
  [[ $? == 0 && $(age -d -i $dir/key-2 $dir/value.age 2> /dev/null) == $secret ]] &&
    ! age -d -i $dir/key-1 $dir/value.age > /dev/null 2>&1
  verdict "age opens the item with the new recovery key, and no longer with the one that was replaced" $?
fi

step 8 head_unprotect
dialog_says "take the protection off the item guided/SECRET"
tell touch
with_dialog approved again_touch ready unprotect
said
[[ $ended == approved ]]
verdict "edit took the protection off after a touch" $?
ask said y "the dialog said that the protection is taken off"
# A read of an item that is still protected would raise a dialog that no step announced.
if [[ $ended == approved ]]; then
  out=$(keystow get guided/SECRET 2> $dir/stderr)
  [[ $? == 0 && $out == $secret && $($build/store copy $dir second guided/SECRET) == "not sealed" ]]
  verdict "and the store holds the item as it is, which is read with nobody asked" $?
fi

print
print -r -- "==> $passed ${text[passed]}, $failed ${text[failed]}. ${text[kept]} $results"
exit $failed
