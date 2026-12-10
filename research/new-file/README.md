# A new file where something stands

`probe.c` and `run.zsh` show what macOS does when a file is created or renamed where a symbolic link or another file already stands, for [decision 0005](../../docs/decisions/0005-import-and-backups.md), which decides how `keystow backup` writes its file. The record holds the results.

| Step | What it tries                                                                                             |
| ---- | --------------------------------------------------------------------------------------------------------- |
| 1    | `rename` onto a symbolic link that points at a file: which of the two is replaced                         |
| 2    | `renamex_np` with `RENAME_EXCL` onto a file, a link to a file, a link that points nowhere and a free name |
| 3    | `open` with `O_CREAT \| O_EXCL` on a link that points nowhere                                             |
| 4    | The mode of a file opened with mode 0600, before its first byte, under a umask of 022 and of 077          |
| 5    | `link` onto a name that is taken                                                                          |
| 6    | A name claimed with `O_CREAT \| O_EXCL`, then given a finished file by `rename`                           |

The probe works only inside an empty throwaway directory, on files that hold no secret, and `run.zsh` removes the directory afterwards.

## Running

On a Mac with the Command Line Tools:

```sh
research/new-file/run.zsh             # in the temporary directory
research/new-file/run.zsh DIRECTORY   # or on the file system that holds DIRECTORY
```
