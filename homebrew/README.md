# keystow's formula

keystow is installed from a Homebrew tap, `craftsamo/homebrew-tap`, whose formula builds it from source ([decision 0007](../docs/decisions/0007-license-and-distribution.md)). The formula is written from here, so a change to how keystow is built is reviewed with the source that it builds, and CI installs through it before it reaches the tap.

- **`keystow.rb`** is the formula, with one mark where the URL of a source archive goes and one for the archive's SHA-256.
- **`formula.zsh URL SHA256`** writes the formula for one archive to standard output.
- **`check.zsh TAP FORMULA`** puts a formula into a tap of the Mac's own Homebrew and installs keystow through it by its full name, with Homebrew's style check and audit, a build from source and the formula's test. It installs into Homebrew's prefix, so it is for a Mac that is thrown away afterwards, such as a runner of CI.
- **`push.zsh CLONE SUBJECT REMOTE`** commits the formula in a clone of the tap and pushes it, to GitHub with the tap's deploy key. `--rehearse` leaves the tap as it is.

The `Formula` job of CI does this for the source of each commit that could change what is installed, on a runner that never had keystow, and then runs the [README's walkthrough](../research/walkthrough) against the keystow that was installed.

A release does the same for its tag, in a job that its workflow calls, `.github/workflows/tap.yml`: it writes the formula with the URL and the SHA-256 of the tag's source archive, installs keystow through it from the tap, runs the walkthrough, and only then pushes the formula to the tap. The workflow "Update the tap", which a person starts, calls the same job in the same way. Started as a rehearsal, it does all of it for the commit it runs on and changes nothing in the tap.
