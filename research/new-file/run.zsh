#!/bin/zsh -f
# Shows what macOS does when a file is created or renamed where a symbolic link or another file already stands, for
# decision 0005. The probe works only inside an empty throwaway directory, which is removed afterwards, on files that
# hold no secret.
# Usage: run.zsh [DIRECTORY]   (a directory on the file system to probe; the temporary directory by default)
set -euo pipefail
here=${0:A:h}
build=$here/build
mkdir -p $build
dir=$(mktemp -d "${1:-${TMPDIR:-/tmp}}/keystow-new-file.XXXXXX")
trap 'rm -rf $dir' EXIT

clang -O1 -Wall $here/probe.c -o $build/probe
$build/probe $dir
