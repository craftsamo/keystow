#!/bin/zsh -f
# Reads the same small dotenv files with several readers and shows where they agree, for decision 0005: the dotenv
# package, dotenv-expand on top of it in two versions, the reader in Node itself, and python-dotenv. Every value in
# the files is made up, and none is a secret.
#
# The readers are installed from npm and PyPI into a throwaway directory, at the versions named below and without
# their install scripts, and everything is run from that directory with an environment that holds PATH and a throwaway
# HOME and nothing else, so no variable of the person who runs it reaches them. The directory is removed afterwards.
# Usage: run.zsh   (needs node, npm and python3, and the network)
set -euo pipefail
here=${0:A:h}
dir=$(mktemp -d "${TMPDIR:-/tmp}/keystow-dotenv.XXXXXX")
trap 'rm -rf $dir' EXIT
mkdir -p $dir/home $dir/node $dir/cases
clean=(/usr/bin/env -i PATH=$PATH HOME=$dir/home)

cd $dir/node
$clean npm install --ignore-scripts --no-audit --no-fund --no-update-notifier --silent \
  dotenv@18.0.10 dotenv-expand@1000.0.0 dotenv-expand-12@npm:dotenv-expand@12.0.3
cd $dir
$clean python3 -m venv $dir/python
$clean $dir/python/bin/python -m pip install --quiet --no-input --disable-pip-version-check python-dotenv==1.2.4

$clean python3 -I $here/cases.py $dir/cases
$clean NODE_PATH=$dir/node/node_modules node $here/read-node.js $dir/cases > $dir/node.json
$clean $dir/python/bin/python -I $here/read-python.py $dir/cases > $dir/python.json
print "node $($clean node --version), $($clean python3 --version)"
$clean python3 -I $here/table.py $dir/node.json $dir/python.json
