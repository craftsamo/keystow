# Security policy

keystow holds developer secrets and hands them to the commands you launch. A flaw in it can expose a secret to a
process, a file or a log that should never see it, so please report one privately.

## Supported versions

Fixes go into the latest release. Install the new release to get a fix.

## Reporting a vulnerability

Report it through [GitHub Security Advisories](https://github.com/craftsamo/keystow/security/advisories/new). Do not
open a public issue or pull request for it. keystow has no bug bounty.

A useful report says:

- what an attacker can do, and what they need to do it
- the version and the part of the project affected
- the steps to reproduce it

## Scope

In scope:

- A secret value reaching a command line, a log, a listing, a backup written in plaintext without being asked for, or
  any output other than an explicit read.
- A secret reaching a process it was not meant for: an item kept out of injection being injected, a variant's value
  injected without that variant being asked for, a repository's declaration taking effect before it was allowed, or
  one repository's secrets reaching a command launched in another.
- A protected secret being read without Touch ID, and a recovery key reaching anything but the terminal that it is
  shown on.
- A write that silently loses or replaces a secret.

Out of scope:

- What a process does with a secret it was given on purpose.
- Reading an unprotected secret by a process that runs as you while your Keychain is unlocked: macOS allows it, and the
  Touch ID tier exists for the secrets that must not be read that way.
- An attacker with administrator rights or physical access to an unlocked Mac.
- Flaws in macOS, the Keychain or the tools keystow calls; report those to their maintainers.

Hardening ideas that are not vulnerabilities are welcome as ordinary issues.

## Disclosure

We aim to confirm a report within a week, keep you informed in the advisory, and publish the advisory once a fixed
release is out. Reporters are credited in it unless they ask not to be.
