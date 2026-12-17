#!/bin/zsh -f
# Builds the clipboard probe for decision 0008 of #76 into build/ and runs it: whether a program that does not link
# AppKit can write to the general pasteboard with marks that clipboard managers respect, whether it clears the
# pasteboard only when nothing was copied since, whether Touch ID can be asked for, and what linking AppKit costs at
# launch. It replaces what the clipboard holds and clears it before it exits. No keychain is touched and every value
# is made up.
# Usage: run.zsh [--yes] [--texts FILE] [guided | guided-only | guided-clipboard] [runs]   (in any order)
#   --yes         does not wait for Return before the clipboard is replaced
#   --texts FILE  replaces what the person is told and asked, for one who reads another language: a line of FILE is
#                 NAME=TEXT, for a name that `text` has below; an empty line and a line that begins with # say
#                 nothing. The answers stay y, n, skip and none, and the typed tag, and what is written to the
#                 results and the ok: and NOT AS EXPECTED: lines stay in English.
#   guided        adds the part for a person at the Mac: two Touch ID dialogs, Spotlight's clipboard history and
#                 Universal Clipboard; what the person answers is written to build/results.txt, and shown at the end
#   guided-only   runs the guided part alone, with none of the automatic checks and no timing, to run it again quickly
#   guided-clipboard  runs only the Spotlight and Universal Clipboard steps of the guided part, with no Touch ID
#   runs          starts of each program that are timed (600 by default)
# In the clipboard steps the program that copied stays running while the person looks (copy --hold), as the interface
# does for 30 seconds after a copy, and is stopped after the answer.
set -euo pipefail
here=${0:A:h}
build=$here/build
results=$build/results.txt
mkdir -p $build

# How long the person has to paste on the other device after a copy, in seconds.
paste_seconds=20

# How long a copy of the clipboard steps stays alive at most, in seconds, and how long the script waits for it to
# say what it wrote.
hold_seconds=120
writer_wait_seconds=10

# What the person at the Mac is told and asked, each text under its name. %tag%, %seconds% and %file% stand for the
# tag of the value just written, the seconds to paste in and the path of the results file.
typeset -A text=(
  warn "This replaces what the clipboard holds with a made-up value, and clears the clipboard before it ends."
  press_return "Press Return to go on, or Control-C to stop."
  guided_begin "The guided part, with you at the Mac. What you answer is written to %file%."
  answers "A question is answered with y for yes, n for no or skip to leave it out, and Return."
  approve_touch "Touch ID, first dialog: when it comes, touch the sensor. Press Return, and the dialog comes."
  approve_cancel "Touch ID, second dialog: when it comes, click Cancel in the dialog. Do not touch the sensor. Press Return, and the dialog comes."
  held_note "In the steps that follow, the program that copied stays running while you look, as keystow's interface will for 30 seconds after a copy. It is stopped when you have answered."
  spotlight_setting "Spotlight's clipboard history is turned on in System Settings > Spotlight, with the setting for clipboard results (Results from Clipboard). Turn it on BEFORE the copy, or this step shows nothing."
  spotlight_go "Is it on? Press Return to go on, or type skip to leave this step out."
  spotlight_ask "Open Spotlight's clipboard history: press Command-Space, then Command-4. Look for an entry whose text ends in %tag%. Does one show? [y/n/skip]"
  universal_device "Is another Apple device near, signed in to the same Apple Account, with Bluetooth, Wi-Fi and Handoff on? [y/n]"
  universal_prepare "On that device open a text field, in Notes for example. After each copy below you have %seconds% seconds to paste there."
  universal_other "Copy nothing else on any device. Press Return, and the next value is copied."
  universal_paste "A value was copied. Paste it on the other device now, within %seconds% seconds. Then type here everything that comes after not-a-real-value- in what was pasted, or none when nothing was pasted or something else was:"
  results_head "The clipboard is cleared. What the steps found, as written to %file%:"
)

usage="usage: run.zsh [--yes] [--texts FILE] [guided | guided-only | guided-clipboard] [runs]"
assume_yes=0
guided=0
guided_only=0
clipboard_only=0
runs=600
while (( $# > 0 )); do
  case $1 in
    --yes) assume_yes=1 ;;
    guided) guided=1 ;;
    guided-only) guided=1; guided_only=1 ;;
    guided-clipboard) guided=1; guided_only=1; clipboard_only=1 ;;
    <1->) runs=$1 ;;
    --texts)
      if (( $# < 2 )); then print -u2 $usage; exit 2; fi
      # An empty line says nothing, and neither does one that begins with #.
      while IFS= read -r line || [[ -n $line ]]; do
        [[ -z $line || $line == \#* ]] && continue
        name=${line%%=*}
        if [[ $line != *=* ]] || (( ! ${+text[$name]} )); then
          print -u2 "run.zsh: $2: no text is named $name"
          exit 1
        fi
        text[$name]=${line#*=}
      done < $2 || exit 1
      shift
      ;;
    *) print -u2 $usage; exit 2 ;;
  esac
  shift
done

swiftc -O -swift-version 6 -parse-as-library $here/copy.swift -o $build/copy
swiftc -O $here/link_appkit.swift -o $build/link_appkit
swiftc -O $here/../startup/link_foundation.swift -o $build/link_foundation
swiftc -O $here/../startup/print.swift -o $build/print
clang -O2 -Wall $here/../startup/spawnbench.c -o $build/spawnbench

# The change count of the last write, which the exit clears the clipboard by, so that nothing made up stays on it.
last_count=
last_tag=
# The process id of a writer that is still running, which the exit stops before it clears.
writer_pid=
stop_writer() {
  if [[ -n $writer_pid ]]; then
    kill $writer_pid 2> /dev/null || true
    wait $writer_pid 2> /dev/null || true
    writer_pid=
  fi
}
clear_at_exit() {
  stop_writer
  if [[ -n $last_count ]]; then $build/copy clear-if $last_count > /dev/null 2>&1 || true; fi
}
trap clear_at_exit EXIT

# Runs a write of the probe, shows what it says, and keeps its change count and, when it has one, its tag.
write() {
  local output
  local -a lines
  output=$($build/copy $1)
  print -r -- "$output"
  lines=("${(@f)output}")
  last_count=${lines[-1]#count=}
  last_tag=${${(M)lines:#tag: *}#tag: }
}

# Starts a write of the probe that stays alive in the background, as the interface does after a copy, waits for it to
# say what it wrote, shows that, and keeps its change count and tag. `stop_writer` ends it.
write_held() {
  local output=$build/writer.out waited=0
  : > $output
  $build/copy $1 --hold $hold_seconds > $output &
  writer_pid=$!
  until grep -q '^count=' $output; do
    if (( ++waited > writer_wait_seconds * 10 )); then
      print -u2 "run.zsh: the writer said nothing in $writer_wait_seconds seconds"
      exit 1
    fi
    sleep 0.1
  done
  cat $output
  last_count=$(sed -n 's/^count=//p' $output)
  last_tag=$(sed -n 's/^tag: //p' $output)
}

# Says whether what happened is what was expected.
verdict() {
  if [[ $1 == yes ]]; then print "ok: $2"; else print "NOT AS EXPECTED: $2"; fi
}

# The checks that need nobody: what the probe links, Touch ID, the marks, the clear, and the launch times.
automatic_checks() {
  print "\nlinks:"
  local program name
  for program in copy link_appkit; do
    name=${program/copy/the probe}
    print "otool -L $program:"
    otool -L $build/$program | tail -n +2 | sed 's/ (.*//; s/^\t/  /'
    if otool -L $build/$program | grep -q 'AppKit.framework'; then
      print "$name links AppKit: yes"
    else
      print "$name links AppKit: no"
    fi
  done

  print "\nTouch ID:"
  $build/copy touchid

  print "\ncopy with the marks:"
  write copy
  local count=$last_count types cleared left type missing=
  print "types:"
  types=$($build/copy types)
  print -r -- "$types" | sed 's/^/  /'
  for type in public.utf8-plain-text org.nspasteboard.ConcealedType org.nspasteboard.TransientType \
    org.nspasteboard.AutoGeneratedType org.nspasteboard.source; do
    [[ $types == *${type}* ]] || missing+=" $type"
  done
  verdict $([[ -z $missing ]] && print yes || print no) "the item has the plain text and the four marks${missing:+, missing:$missing}"
  cleared=$($build/copy clear-if $count)
  print "clear-if $count: $cleared"
  verdict $([[ $cleared == cleared ]] && print yes || print no) "the pasteboard is cleared when nothing was copied since"
  types=$($build/copy types)
  print "types after the clear: ${types:-none}"
  verdict $([[ -z $types ]] && print yes || print no) "no type is left after the clear"

  print "\ncopy, then another copy, then clear-if:"
  write copy
  count=$last_count
  write other
  left=$($build/copy clear-if $count)
  print "clear-if $count: $left"
  verdict $([[ $left == left:* ]] && print yes || print no) "the pasteboard is left alone when something was copied since"

  print "\ncopy with no marks:"
  write marked-plain
  types=$($build/copy types)
  verdict $([[ $types == public.utf8-plain-text ]] && print yes || print no) "the plain item has the plain text and no mark"

  print "\nlaunch times, $runs starts of each:"
  $build/spawnbench $runs $build/print $build/link_foundation $build/link_appkit
}

# The text called `name`, with the tag of the last write, the seconds to paste in and the results file put in.
told() {
  local words=$text[$1]
  words=${words//'%tag%'/$last_tag}
  words=${words//'%seconds%'/$paste_seconds}
  words=${words//'%file%'/$results}
  print -r -- $words
}

# Shows the text called `name` and waits for Return.
wait_return() {
  local ignored
  read -r "ignored?$(told $1) "
}

# Asks the text called `question`, waits for the answer, and writes `name (tag): answer` to the results.
ask() {
  local answer
  read -r "answer?$(told $3) "
  print "$1 ($2): $answer" >> $results
}

# Asks what the other device pasted, and writes what the person typed and what it means to the results. `kind` is
# `plain` or `marked` and tells what an arrival means for the value.
ask_pasted() {
  local name=$1 kind=$2 tag=$3 typed meaning
  read -r "typed?$(told universal_paste) "
  if [[ $typed == none ]]; then
    meaning="nothing arrived"
  elif [[ $typed == $tag && $kind == plain ]]; then
    meaning="the plain value arrived"
  elif [[ $typed == $tag ]]; then
    meaning="the marked value arrived, so currentHostOnly did not keep it on this Mac"
  else
    meaning="something else arrived: $typed"
  fi
  print "$name ($tag, held): $typed → $meaning" >> $results
}

# The part for a person at the Mac. A device pastes the last thing that was advertised to it, and `other` comes
# before each value so that what an earlier step advertised, which has the same prefix, cannot be what is pasted.
guided_part() {
  : > $results
  local spotlight universal

  print "\n$(told guided_begin)"
  told answers

  if (( ! clipboard_only )); then
    wait_return approve_touch
    local approved=$($build/copy approve)
    print "approve: $approved"
    print "approve, touched: $approved" >> $results
    wait_return approve_cancel
    local cancelled=$($build/copy approve)
    print "approve: $cancelled"
    print "approve, cancelled: $cancelled" >> $results
  fi

  print
  told held_note
  print
  told spotlight_setting
  read -r "spotlight?$(told spotlight_go) "
  if [[ $spotlight != skip ]]; then
    write_held marked-plain
    ask "spotlight, plain" "$last_tag, held" spotlight_ask
    stop_writer
    write_held copy
    ask "spotlight, marked" "$last_tag, held" spotlight_ask
    stop_writer
  else
    print "spotlight: skipped" >> $results
  fi

  print
  read -r "universal?$(told universal_device) "
  if [[ $universal == y ]]; then
    told universal_prepare
    write other
    write_held marked-plain
    ask_pasted "universal, plain" plain $last_tag
    stop_writer
    write other
    wait_return universal_other
    write_held copy
    ask_pasted "universal, marked" marked $last_tag
    stop_writer
  else
    print "universal: skipped" >> $results
  fi

  clear_at_exit
  last_count=
  print "\n$(told results_head)"
  cat $results
}

if (( ! assume_yes )); then
  told warn
  read -r "?$(told press_return) "
fi

if (( ! guided_only )); then automatic_checks; fi
if (( guided )); then guided_part; fi
