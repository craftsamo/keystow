#!/bin/zsh -f
# The check of the README's walkthrough: takes the walkthrough out of the README, runs its commands in one shell at a
# pseudo-terminal, as a person types them at a terminal, and holds what each command prints to what the README shows.
#
# What it reads between the heading `## Walkthrough` and the next heading of that level:
#   a fenced block `console`   each line that begins with `$ ` is a command, and the lines after it are what the
#                              command prints. `…` stands for text that differs from run to run: within a line for
#                              a part of it, and as a whole line for any lines. `~` stands for the home directory.
#   <!-- file: PATH -->        the fenced block after it is the content of the file PATH, which is written
#   <!-- types: TEXT -->       the next command asks at a prompt that does not echo, and TEXT is typed there
#
# By default the walkthrough runs in a throwaway directory: keystow is built from this package and started with a
# home inside that directory and with nothing else of the environment, and a helper makes the empty store there that
# keystow itself would make with the login keychain. So it reads no configuration, store or keychain of the person
# who runs it, and every value is the made-up one that the README shows.
#
# Usage: run.zsh [record] [--keystow FILE] [--fresh]
#   record           prints what each command printed, in the README's form, for whoever writes the walkthrough
#   --keystow FILE   checks that keystow, which is not built then
#   --fresh          runs in the home of the account itself, with its login keychain and the keystow that PATH
#                    finds, as on a Mac that never had keystow: keystow makes the store. Only for a Mac that is
#                    thrown away afterwards, such as a runner of CI. It refuses a home that holds a store or a
#                    configuration of keystow's, and removes nothing that it made.
set -uo pipefail
setopt extended_glob
zmodload zsh/datetime zsh/system zsh/zpty

usage="usage: run.zsh [record] [--keystow FILE] [--fresh]"
mode=check fresh=0 given=""
while (( $# )); do
  case $1 in
    record) mode=record ;;
    --fresh) fresh=1 ;;
    --keystow) (( $# > 1 )) || { print -u2 $usage; exit 2 }; given=${2:A}; shift ;;
    *) print -u2 $usage; exit 2 ;;
  esac
  shift
done

here=${0:A:h}
root=${here:h:h}
readme=$root/README.md
heading="## Walkthrough"
# What the shell prints after each command, with the command's exit status in it.
mark="@@ keystow walkthrough"

# The steps of the walkthrough in the README's order: `file` with a path and its content, `types` with a text, and
# `run` with a command and what it prints.
typeset -a kinds firsts seconds
add() { kinds+=($1) firsts+=("$2") seconds+=("$3") }

# Reads the steps out of the README.
parse() {
  local line inside=0 fenced=0 language="" target="" block="" command="" printed="" began=0
  local -a lines
  lines=("${(@f)$(<$readme)}")
  for line in "${lines[@]}"; do
    if (( ! fenced )) && [[ $line == "## "* ]]; then
      (( inside )) && break
      [[ $line == $heading ]] && inside=1
      continue
    fi
    (( inside )) || continue
    if (( ! fenced )); then
      if [[ $line == '<!-- file: '*' -->' ]]; then
        target=${${line#'<!-- file: '}%' -->'}
      elif [[ $line == '<!-- types: '*' -->' ]]; then
        add types "${${line#'<!-- types: '}%' -->'}" ""
      elif [[ $line == '```'* ]]; then
        fenced=1 language=${line#'```'} block="" command="" printed="" began=0
      fi
      continue
    fi
    if [[ $line != '```' ]]; then
      if [[ -n $target ]]; then
        block+=$line$'\n'
      elif [[ $language == console ]]; then
        if [[ $line == '$ '* ]]; then
          (( began )) && add run "$command" "$printed"
          command=${line#'$ '} printed="" began=1
        elif (( began )); then
          printed+=$line$'\n'
        fi
      fi
      continue
    fi
    fenced=0
    if [[ -n $target ]]; then
      add file "$target" "$block"
      target=""
    elif (( began )); then
      add run "$command" "$printed"
    fi
  done
  (( inside )) || { print -u2 "run.zsh: $readme has no heading $heading"; exit 1 }
  (( ${kinds[(I)run]} )) || { print -u2 "run.zsh: the walkthrough of $readme has no command"; exit 1 }
}
parse

if (( fresh )); then
  home=$HOME
  [[ -n $given ]] && path=(${given:h} $path)
  for kept in "$home/Library/Application Support/keystow" $home/.config/keystow $home/.local/share/keystow; do
    [[ ! -e $kept ]] || { print -u2 "run.zsh: $kept is there, and --fresh is for a Mac that never had keystow"; exit 1 }
  done
  (( $+commands[keystow] )) || { print -u2 "run.zsh: PATH finds no keystow"; exit 1 }
  dir=""
else
  build=$here/build
  mkdir -p $build
  dir=$(mktemp -d "${TMPDIR:-/tmp}/keystow-walkthrough.XXXXXX")
  dir=${dir:A}
  home=$dir/home
  store="$home/Library/Application Support/keystow"
  if [[ -z $given ]]; then
    print "building keystow ..."
    swift build -c release --package-path $root --product keystow -Xswiftc -suppress-warnings > /dev/null || exit 1
    given=$(swift build -c release --package-path $root --show-bin-path)/keystow
  fi
  swiftc -O -suppress-warnings $root/research/touch-id/store.swift -o $build/store || exit 1
  # keystow is found as an installed one is: under its own name, in a directory of PATH.
  mkdir -p $dir/bin $store
  ln -s $given $dir/bin/keystow
  # The store that keystow makes with the first secret, when it has a login keychain to keep the password in.
  $build/store create $store keystow || exit 1
  environment=(PATH=$dir/bin:/usr/bin:/bin:/usr/sbin:/sbin HOME=$home CFFIXED_USER_HOME=$home TERM=xterm)
fi

# Only the process that made the directory removes it, since what a pseudo-terminal runs ends with this trap too.
owner=$sysparams[pid]
cleanup() {
  (( sysparams[pid] == owner )) || return 0
  zpty -d session 2> /dev/null
  [[ -n $dir ]] || return 0
  [[ -e $store/keystow.keychain-db ]] && $build/store delete $store keystow 2> /dev/null
  rm -rf $dir
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

# The shell that runs the walkthrough: one for all of it, so that a directory it changes to and a variable it sets
# hold for the commands after, and at a pseudo-terminal, where keystow asks for a value.
if (( fresh )); then
  session() { cd $home && exec /bin/zsh -f +i -s }
else
  session() { cd $home && exec /usr/bin/env -i $environment /bin/zsh -f +i -s }
fi
zpty -b session session

# say TEXT: types TEXT and Return at the terminal.
say() { zpty -w session "$1" }
# shown SECONDS: reads what the terminal shows into `seen` until the shell has printed its mark, and leaves the
# exit status that the mark holds in `code`. It gives up after SECONDS.
shown() {
  local chunk until=$(( EPOCHREALTIME + $1 ))
  while (( EPOCHREALTIME < until )); do
    if zpty -r -t session chunk 2> /dev/null; then
      seen+=$chunk
      if [[ $seen == (#b)(*)"$mark "(<->)" @@"* ]]; then
        seen=$match[1] code=$match[2]
        return 0
      fi
    else
      sleep 0.02
    fi
  done
  return 1
}
# asked SECONDS: reads on until the terminal shows a line that has not ended and nothing more comes, as when a prompt
# waits for an answer.
asked() {
  local chunk until=$(( EPOCHREALTIME + $1 )) quiet=0
  while (( EPOCHREALTIME < until )); do
    if zpty -r -t session chunk 2> /dev/null; then
      seen+=$chunk quiet=0
    else
      sleep 0.05
      (( quiet += 1 ))
      [[ -n $seen && $seen != *$'\n' ]] && (( quiet >= 8 )) && return 0
    fi
  done
  return 1
}
# The end of every line that is typed: it has the shell print its mark with the exit status of the command before.
# It is on the command's own line, since keystow refuses a value at its prompt when more input waits behind it.
finish="; print -r -- \"$mark \$? @@\""

# What a command printed, as the README shows it: no carriage returns, no blanks at the end of a line, no empty lines
# at the end, and `~` for the home directory.
as_shown() {
  local text=${1//$'\r'/}
  text=${text//${(b)home}/\~}
  local -a lines
  lines=("${(@f)text}")
  lines=("${(@)lines%%[[:blank:]]##}")
  while (( $#lines )) && [[ -z $lines[-1] ]]; do lines[-1]=(); done
  print -r -- ${(F)lines}
}
# matches PRINTED SHOWN: whether what a command printed is what the README shows, in which `…` stands for any text.
matches() {
  local pattern=${(b)2}
  pattern=${pattern//…/*}
  [[ $1 == ${~pattern} ]]
}
# indented TEXT: prints TEXT under a line of this check's report.
indented() { print -r -- "$1" | sed 's/^/        /' }

# The terminal no longer shows what is typed, so that it shows only what the commands print.
seen=""
say "stty -echo$finish"
shown 20 || { print -u2 "run.zsh: the shell did not start"; exit 1 }

failed=0 ran=0 typed=""
for (( step = 1; step <= $#kinds; step++ )); do
  case $kinds[step] in
    file)
      # A file of the walkthrough lies in the home directory, and nothing is written anywhere else.
      target=${firsts[step]/#\~/$home}
      if [[ $target != $home/* || $target == */../* ]]; then
        print -u2 "run.zsh: the walkthrough's file $firsts[step] does not lie in the home directory"
        exit 1
      fi
      mkdir -p ${target:h}
      print -rn -- $seconds[step] > $target
      ;;
    types)
      typed=$firsts[step]
      ;;
    run)
      command=$firsts[step] expected=$(as_shown "$seconds[step]")
      seen="" code=""
      say "$command$finish"
      if [[ -n $typed ]]; then
        if asked 30; then say "$typed"; else code=none; fi
        typed=""
      fi
      [[ $code == none ]] || shown 60 || code=none
      printed=$(as_shown "$seen")
      (( ran += 1 ))
      if [[ $mode == record ]]; then
        print -r -- "\$ $command"
        [[ -n $printed ]] && print -r -- "$printed"
        [[ $code == 0 ]] || print -r -- "(exit status ${code})"
        continue
      fi
      if [[ $code == 0 ]] && matches "$printed" "$expected"; then
        print -r -- "ok    \$ $command"
        continue
      fi
      (( failed += 1 ))
      print -r -- "FAIL  \$ $command"
      [[ $code == 0 ]] || print -r -- "      it ended with ${code/none/no exit status}"
      print -r -- "      the README shows:"
      indented "$expected"
      print -r -- "      it printed:"
      indented "$printed"
      [[ $code == none ]] && break
      ;;
  esac
done

[[ $mode == record ]] && exit 0
print
if (( failed )); then
  print "$failed of the $ran commands of the walkthrough did not do what the README shows."
  exit 1
fi
print "Each of the $ran commands of the walkthrough did what the README shows."
