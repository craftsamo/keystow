# dotenv readers, side by side

`run.zsh` reads the same small dotenv files with several readers and shows where they agree, for [decision 0005](../../docs/decisions/0005-import-and-backups.md): the dotenv package for Node, dotenv-expand on top of it in its last version before 1000 and in 1000, the reader in Node itself (`util.parseEnv`), and python-dotenv. The record holds what the run showed and the decision it supports.

`cases.py` writes one file for each case, such as a `#` inside an unquoted value or a `$` in single quotes, so that a reader that stumbles over one line cannot change what it reads from another case. Every value is made up, and none is a secret. `read-node.js` and `read-python.py` print what each reader read as JSON, and `table.py` puts the results side by side: `same` for a case that every reader read to the same variables and values, and `DIFFER`, with each reader's result, for one that they read differently.

The readers come from npm and PyPI at the versions that `run.zsh` names, into a throwaway directory, without their install scripts. Everything runs from that directory with an environment that holds `PATH` and a throwaway `HOME` and nothing else, so no variable of the person who runs it reaches the readers' code, and the directory is removed afterwards.

## Running

With node, npm, python3 and the network:

```sh
research/dotenv-readers/run.zsh
```
