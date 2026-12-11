# Contributing to keystow

Thank you for helping. This guide covers how to propose a change, set up the repository, and get a pull request merged. The rules the code itself follows are in [AGENTS.md](AGENTS.md), which AI coding agents read too.

## Before you start

- Search the [issues](https://github.com/craftsamo/keystow/issues) and [pull requests](https://github.com/craftsamo/keystow/pulls?q=is%3Apr) first, closed ones included.
- Open an issue before starting a large change or a new feature, so it can be agreed first.
- A fix for a bug or a documentation error can go straight to a pull request.
- Report a vulnerability privately as [SECURITY.md](SECURITY.md) describes, not in an issue or pull request.

## Setup

You need macOS 26 or later with Xcode, whose Swift must be 6.2 or later, and Node.js `>=24` for the formatting tools.

```sh
git clone https://github.com/craftsamo/keystow.git
cd keystow
corepack enable
pnpm install
swift build
```

## Checks

Run these before you push:

```sh
pnpm run format:check
swift format lint --strict --recursive Sources Tests Package.swift
swift test
```

`research/walkthrough/run.zsh` runs the walkthrough of the README as it is written, in a throwaway directory, and holds what each command prints to what the README shows. Run it after a change to what a command prints there, or to the walkthrough itself. CI also installs keystow through its [formula](homebrew) on a runner, and runs the walkthrough against what was installed.

CI builds keystow and runs the tests with Swift 6.2, 6.3 and 6.4, since Homebrew builds it with whichever developer tools a Mac has. Code that needs a later Swift than 6.2 does not pass. The formatting check runs with Swift 6.3 alone, since the versions of swift-format do not format alike.

`pnpm run format` and `swift format --in-place --recursive Sources Tests Package.swift` fix what the formatting checks report. The tests create throwaway keychains in the temporary directory and delete them, and never read or write a keychain of yours. Some of them start the built `keystow`, always with an environment of its own that lies in a throwaway directory, so it reads no configuration, store or keychain of yours either.

## Commits

Commits follow [Conventional Commits](https://www.conventionalcommits.org/): `type(scope): subject`, in the imperative.

| Type       | For                                         |
| ---------- | ------------------------------------------- |
| `feat`     | A new command, option or capability         |
| `fix`      | Something that did not work as documented   |
| `docs`     | Documentation only                          |
| `ci`       | This repository's own CI and release jobs   |
| `refactor` | Restructuring without a change in behavior  |
| `test`     | Tests only                                  |
| `chore`    | Anything else, such as tooling or a version |

The scope, when one helps, names the area the commit changes. Keep each commit to one change that passes the checks on its own; the body says why, when the subject cannot. A pre-commit hook refuses a commit of more than 500 reviewable changed lines.

## Pull requests

- Branch from the default branch and keep a pull request to one change.
- Describe what it changes and why, how you checked it, and the issue it closes.

A maintainer labels the pull request. The label decides how far the next version moves:

| Label            | Next version                  |
| ---------------- | ----------------------------- |
| `breaking`       | minor until 1.0.0, then major |
| `feature`        | minor                         |
| `fix`            | patch                         |
| `documentation`  | patch                         |
| `dependencies`   | patch                         |
| any other        | patch                         |
| `skip-changelog` | left out of the release notes |

[Decision 0007](docs/decisions/0007-license-and-distribution.md) says what a version promises, and when 1.0.0 comes.

## Releases

The merged pull requests collect in a draft of the next release, whose version follows from their labels. A maintainer publishes it from the Actions tab, with the workflow "Publish release". The workflow sets the draft's version in `package.json` and in `Sources/KeystowCore/version.json`, which the build makes a constant of the executable, and publishes the draft on that commit. So the tag of a release names a commit that carries the release's version, and `keystow --version` prints it for whoever builds that tag.

Once the release is published, the workflow writes the formula for its tag, has Homebrew install keystow through it on a runner, runs the walkthrough of the README against what was installed, and only then pushes the formula to the tap, with a deploy key of the tap. When that job fails, the release is out and the tap still has the formula of the release before: the workflow "Update the tap", started by hand with the release's tag, does the job again. Started as a rehearsal, it does all of it for the commit it runs on and leaves the tap as it is, which shows before a release that the formula would reach the tap.

A draft that is published on the Releases page is tagged before its version is set, and nothing takes it to the tap, so do not publish one there.

## License

keystow is under the [Apache License, Version 2.0](LICENSE). What you contribute is taken under the same license, as its section 5 says.
