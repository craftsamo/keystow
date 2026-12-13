# License, distribution and versioning

Settled on 2026-12-11 in [#14](https://github.com/craftsamo/keystow/issues/14). The toolchains that CI builds with, how a release sets the version, the tap's name, how its formula is written and checked, how a release brings it to the tap and what the first release showed were added on 2026-12-11 and 2026-12-12 in [#19](https://github.com/craftsamo/keystow/issues/19).

## Decision

- **keystow is under the Apache License, Version 2.0.**
- **keystow needs macOS 26 or later**: all of it, and not the Touch ID tier alone.
- **It is installed from a Homebrew tap of its own and built from source** on the Mac that installs it. The tap holds no bottles, and no binary is attached to a release.
- **It runs with the signature that the linker gives it**: ad hoc, with no Developer ID, no notarization and no hardened runtime.
- **Its versions follow Semantic Versioning and start at 0.1.0.** From that release on, a later version reads whatever an earlier one stored. The command line may still change until 1.0.0.

The tap, its formula, the release workflow and the README came with [#19](https://github.com/craftsamo/keystow/issues/19), and this record has what was settled of them there.

### The license

- **The files.** `LICENSE` holds the license's text as the Apache Software Foundation publishes it, with its appendix and with nothing filled in. `NOTICE` holds keystow's name and its copyright line. No source file carries a header.
- **A contribution** is under the same license, as its section 5 has it, and `CONTRIBUTING.md` says so.
- **What is another's keeps its own terms.** The test vectors of the age format lie in a directory of their own, with a note of the licenses that their authors offer them under.
- **The formula and `package.json`** name the license by its SPDX identifier, `Apache-2.0`.

### The Macs

- **macOS 26 or later.** `Package.swift` says so, with the tools version 6.2, the Swift of the first developer tools for macOS 26. The formula says so with `depends_on macos: :tahoe`.
- **Every Swift from 6.2 on.** The formula builds with whichever developer tools a Mac has, so CI builds keystow and runs its tests with three: the Swift 6.2 of Xcode 26.0, the oldest that a Mac with macOS 26 can have, and the default Xcode of GitHub's image for macOS 26 and of its image for Xcode 27, whose Swift is 6.3 and 6.4.
- **Apple silicon** is what keystow is tested on. An Intel Mac with macOS 26 is not ruled out, and nothing is promised there.

### The channel

- **The tap** is `craftsamo/homebrew-tap`, a repository of its own, which may come to hold other formulae.
- **The formula** takes the source of a release from its tag and follows Homebrew's recipe for a Swift package:

  | In the formula                                        | What it does                                                                   |
  | ----------------------------------------------------- | ------------------------------------------------------------------------------ |
  | `uses_from_macos "swift" => :build`                   | builds with the `swift` of the Mac's developer tools, and installs no compiler |
  | `depends_on macos: :tahoe`                            | refuses a macOS before 26                                                      |
  | a `fetch` that runs `swift package resolve`           | fetches keystow's one dependency, at the version that `Package.resolved` pins  |
  | `deny_network_access!`                                | keeps the build itself off the network                                         |
  | `swift build --product keystow` with `std_swift_args` | builds the one executable in the release configuration, which goes into `bin`  |

- **The formula is written from this repository.** Its template is `homebrew/keystow.rb`, with a mark for the URL of a source archive and one for the archive's SHA-256, so a change to how keystow is built is reviewed with the source that it builds. The formula's test holds the version that the installed keystow prints to the formula's.
- **CI installs through it.** For the source of each commit that could change what is installed, a job writes the formula and has Homebrew install keystow through it by its full name, on a runner that never had keystow, with Homebrew's style check, the formula's test and Homebrew's audit. It then runs the README's walkthrough against what was installed, in the runner's own home, where keystow makes its store as it does for whoever follows the README.
- **A release brings its formula to the tap.** Once a release is published, a job of the same workflow writes the formula for the tag, with the URL of the tag's source archive and its SHA-256, and has Homebrew install keystow through it from the tap on a runner, with the checks above and the README's walkthrough. Only then is the formula pushed to the tap, so the tap never holds one that did not install. A release whose tag does not carry its version is refused.
- **The push is made with a deploy key of the tap**, which may write to the tap and to nothing else. Its private half is a secret of an environment of this repository that only `main` may use.
- **The job is called, and its callers pass the key by name.** The release's workflow calls it, and so does a workflow that a person starts: for a release whose formula did not reach the tap, or as a rehearsal, which does all of it for the commit it runs on and leaves the tap as it is.
- **Before keystow installs**, a Mac needs macOS 26 or later, Homebrew, and the Command Line Tools for Xcode or Xcode itself. The formula depends on no other formula, so nothing else is installed with keystow.
- **Installing** is `brew install craftsamo/tap/keystow`. The full name adds the tap and trusts that one formula.
- **An upgrade** is another build, from the source of the new tag.

### The signature

- On Apple silicon the linker signs every executable that it writes, ad hoc, and keystow keeps that signature: `flags=0x20002(adhoc,linker-signed)`. The formula signs nothing, and keystow asks for no entitlement.

### Versions

- **The numbers** are `MAJOR.MINOR.PATCH` as [Semantic Versioning](https://semver.org/) has them, and a release's tag is `v<version>`.
- **Where a number comes from.** A release is drafted from the pull requests merged since the last one, and their labels decide how far the version moves:

  | Label of a merged pull request | Until 1.0.0 | From 1.0.0 on |
  | ------------------------------ | ----------- | ------------- |
  | `breaking`                     | minor       | major         |
  | `feature`                      | minor       | minor         |
  | any other                      | patch       | patch         |

- **The first release is 0.1.0**, published on 2026-12-12, the day the repository became public (#19). The pull requests merged before it carry the labels of their kinds, of which `feature` makes its draft 0.1.0.
- **What is stored stays readable.** From 0.1.0 on, a later version reads whatever an earlier one stored: a store and its items, a backup, and a sealed value. A format that changes gets a new number or a new name, and the code that reads the old one stays.
- **What the earlier records call a contract holds from the first release**, as they say: an exit code keeps its meaning, JSON format 1 only gains keys ([decision 0003](0003-commands.md)), and so do a backup's document ([decision 0005](0005-import-and-backups.md)) and the keys of the configuration and of declarations ([decision 0004](0004-injection.md)).
- **Until 1.0.0 the rest of the command line may change** in a minor version: a command's name, its options and arguments, what it prints for a person to read, and a default. A pull request that does so carries the `breaking` label, and the release notes list it under Breaking Changes.
- **1.0.0 comes** once three months have passed since the last release that held a breaking change, or since 0.1.0 when none did, and no such change is planned. From then on a breaking change raises the major version.
- **`keystow --version`** prints the version of the release that the executable was built from.
- **Where the version is kept.** It is the `version` of `Sources/KeystowCore/version.json`, a file of one key. SwiftPM makes a constant of the file's bytes with its `.embedInCode` rule, so the executable holds the version and needs no file beside it. `package.json` has the same version for the release tooling, and a test holds the two together.
- **How a release sets it.** A release is published from the Actions tab. The tooling sets the draft's version in both files with one commit and publishes the draft on that commit, so the source of a tag carries the tag's version. A draft that is published on the Releases page is tagged before its version is set, and is not how keystow is released.

## Context

Decisions [0001](0001-language-and-binary-form.md) and [0002](0002-keychain-storage.md) planned keystow as a tool that Homebrew builds from source, with the linker's signature. [Decision 0006](0006-touch-id-tier.md) gave the Touch ID tier ML-KEM, which CryptoKit has from macOS 26 on, and left the rest of keystow on macOS 15. Still open were the terms under which keystow is passed on, whether a build from source is the only way to install it, what its signature should be, and what its version numbers promise.

keystow keeps secrets, so the people who install it ask what it is that they run. The choices below lean to what such a person can check: source under terms that say what they grant, compiled on that person's own Mac.

## Why Apache-2.0

- **It speaks of patents.** Each contributor grants "a perpetual, worldwide, non-exclusive, no-charge, royalty-free, irrevocable (except as stated in this section) patent license" for what they contributed, and whoever sues over the work loses theirs (section 3 of [the license](https://www.apache.org/licenses/LICENSE-2.0)). MIT says nothing of patents. keystow carries cryptographic code of its own, the age format and its stanzas (decisions 0005 and 0006), and takes contributions to it.
- **It says what a contribution is under**: the license itself, unless its author says otherwise (section 5). GitHub's terms say as much of any repository with a license, "Whenever you add Content to a repository containing notice of a license, you license that Content under the same terms", so the license adds no step for a contributor ([Terms of Service, D.6](https://docs.github.com/en/site-policy/github-terms/github-terms-of-service#6-contributions-under-repository-license)).
- **It is the license of what keystow is built with.** keystow's one dependency, swift-argument-parser, is under it.
- **Its price** is a text of 202 lines, a `NOTICE` file, and more to do for whoever passes keystow on: a copy of the license, the notices, and a mark on each file that they changed (section 4).
- **Nothing stands in its way.** Homebrew asks nothing of the license of a formula in a tap, and homebrew-core takes a license "compatible with the Debian Free Software Guidelines", which this one is ([Licence Guidelines](https://docs.brew.sh/Licence-Guidelines)). The dependency's license and those of the test vectors allow what keystow does with them.

## Why the text as published, a `NOTICE`, and no headers

- The license's appendix is a note on how to apply it, not a form to fill in. Kept as published, the text is the one that other tools and other people know.
- The copyright line is in `NOTICE` because the license has whoever passes the work on keep "a readable copy of the attribution notices contained within such NOTICE file" (section 4).
- The appendix advises a notice in each file, and the license's terms ask for none. `LICENSE` and `NOTICE` say it once for every file of the repository. A header would say it again in each, and something would have to check that every new file has one.

## Why macOS 26 for all of keystow

- **Homebrew builds against the SDK of the Mac's own macOS** when the developer tools hold one, and hands it to `swift` as `SDKROOT` ([sdk.rb](https://github.com/Homebrew/brew/blob/7.0.20/Library/Homebrew/os/mac/sdk.rb#L83-L99), [the `swift` shim](https://github.com/Homebrew/brew/blob/7.0.20/Library/Homebrew/shims/mac/super/bin/swift#L10-L12)). CryptoKit has ML-KEM from the macOS 26 SDK on. So no build by Homebrew on macOS 15 compiles a keystow that names ML-KEM, whichever compiler runs.
- **The dependency fails there as well.** With the Command Line Tools 26 on macOS 15, swift-argument-parser from 1.6 on does not compile against the macOS 15 SDK that Homebrew points at: "cannot find type 'SendableMetatype' in scope". The issue has been open since October 2025, and 1.8.2 has the same lines ([swift-argument-parser#827](https://github.com/apple/swift-argument-parser/issues/827)).
- **A formula cannot ask for other tools.** It states a macOS with `depends_on macos:` and has no way to ask for a version of the Command Line Tools, and `depends_on xcode:` is met by Xcode.app alone: "Installing just the Command Line Tools is not sufficient" ([xcode_requirement.rb](https://github.com/Homebrew/brew/blob/7.0.20/Library/Homebrew/requirements/xcode_requirement.rb)). On macOS 15 the newest Command Line Tools that Homebrew knows are 16.4, with Swift 6.1 and the macOS 15 SDK ([xcode.rb](https://github.com/Homebrew/brew/blob/7.0.20/Library/Homebrew/os/mac/xcode.rb#L296-L312)).
- **Another tool drew the same line.** age-plugin-se, which took up ML-KEM in its 0.3.0, has `depends_on macos: :tahoe # cannot build on Sequoia with Swift 6.2` in homebrew-core ([formula](https://github.com/Homebrew/homebrew-core/blob/HEAD/Formula/a/age-plugin-se.rb)).
- **One keystow.** The tier would not have worked on macOS 15 in any case. With one floor there is one build, and no code that asks at run time which macOS it runs on.
- **The price** is every Mac that stays on macOS 15, which Homebrew keeps in its first tier until "in or after September 2027" ([Support Tiers](https://docs.brew.sh/Support-Tiers)).
- **Intel.** Homebrew counts an Intel Mac as a configuration of its third tier, which "is not supported", and lists Intel up to macOS 26 ([Support Tiers](https://docs.brew.sh/Support-Tiers)). Nothing of keystow was run on one.

## Why a tap, and a build from source

- **A build is short.** From empty caches, fetching the dependency took about 5 s and the build about 13 s ([Measurements](#measurements)).
- **What runs is what the Mac compiled.** The formula names the source of a tag and its checksum, and no binary of another's making stands between that source and what runs. A tap's bottle comes with an attestation of where it was built, which Homebrew checks only when `HOMEBREW_VERIFY_ATTESTATIONS` is set: "a tap bottle that has no attestation still installs" ([Security and Supply Chain](https://docs.brew.sh/Homebrew-Security-and-Supply-Chain)).
- **Nothing to build and to host.** Homebrew builds no bottles for a tap. Workflows of the tap's own would build one for each macOS version and architecture and publish them as assets of its releases ([Bottles](https://docs.brew.sh/Bottles), [How to Create and Maintain a Tap](https://docs.brew.sh/How-to-Create-and-Maintain-a-Tap)).
- **The tools are at hand.** "Building formulae from source requires developer tools", and keystow is for Macs on which software is developed ([Support Tiers](https://docs.brew.sh/Support-Tiers)).
- **The recipe is Homebrew's own**, and it keeps the network to one step: a formula that defines `fetch` reaches the network there, and `install` then runs without it ([Language-Specific Formulae](https://docs.brew.sh/Language-Specific-Formulae), [formula.rb](https://github.com/Homebrew/brew/blob/7.0.20/Library/Homebrew/formula.rb#L1725-L1734)).
- **homebrew-core is not open to keystow yet.** It takes a formula once its repository shows "public interest beyond its author": 75 stars, or 225 when the owner submits it, and 30 days of age ([Package Acceptance Policy](https://docs.brew.sh/Package-Acceptance-Policy)).
- **The full name trusts the least.** Since Homebrew 6.0.0 a tap that is not Homebrew's own needs explicit trust: "Trusting a tap means accepting that its code may run with your user's privileges whenever Homebrew loads it." An install by the full name "trusts only the formula being installed", and after a bare `brew tap` an install by the short name fails until `brew trust` is run ([Tap Trust](https://docs.brew.sh/Tap-Trust), [How to Create and Maintain a Tap](https://docs.brew.sh/How-to-Create-and-Maintain-a-Tap)).
- **An upgrade's new code hash costs nothing.** Decision 0002 laid the store out so that a keystow built again reads every item, and the keys of decision 0006 work for another build.

## Why a release pushes its formula, and with a key

- **A release takes one step.** Whoever publishes it has nothing to do in a second repository, and the formula of a release cannot be forgotten.
- **The key adds no trust of a new kind.** The release workflow already holds a key that may push to `main` here, past its protection. Whoever could misuse that workflow to change the tap could change the source that the tap's formula builds.
- **The key reaches little.** It is a deploy key, which is good for the tap alone, and an environment that only `main` may use holds it, so a workflow on another branch does not get it.
- **Nothing is pushed that did not install.** The tap has no checks of its own, as the tap that this follows has none: [anomalyco/homebrew-tap](https://github.com/anomalyco/homebrew-tap/tree/ff1d89b5ef828ac8ed6b1be733a8b66922879bff) gets its formulae from the release workflows of the tools that it holds, with a deploy key ([publish-homebrew.sh](https://github.com/anomalyco/opencode/blob/5f8ee0f5074f99a8b5d5cafb94126f879a274b50/.github/release/publish-homebrew.sh)). Here the job that pushes installs first.
- **The formula is written here**, so the recipe changes in the same pull request as the source that needs the change, and CI tries it before any release does.
- **A rehearsal takes the path of a release.** A secret of an environment reaches a job that another workflow calls only when the caller passes it: "If the caller workflow doesn't pass an environment secret, the secret resolves to an empty string in the reusable workflow. The workflow run doesn't show an error" ([Reuse workflows](https://docs.github.com/en/actions/how-tos/reuse-automations/reuse-workflows#using-inputs-and-secrets-in-a-reusable-workflow)). A release publishes before it calls the job, so a key that did not arrive would show only then. The workflow that a person starts therefore calls the job as the release does, and a rehearsal shows that the key arrives.

## Why the linker's signature

- **Nothing reads keystow's signature.** Every item of the store lets any program decrypt it (decision 0002), and the keys of the Secure Enclave work for any process that holds what restores them (decision 0006). A signature would give keystow no right that another program lacks.
- **Gatekeeper does not look.** "Homebrew applies macOS quarantine attributes to Cask downloads so Gatekeeper performs these checks", and to nothing that a formula installs ([Security and Supply Chain](https://docs.brew.sh/Homebrew-Security-and-Supply-Chain)).
- **A Developer ID cannot sign what a user's Mac builds.** It is the certificate of a member of the Apple Developer Program, at 99 USD a year, and is only on what its holder built ([membership](https://developer.apple.com/programs/whats-included/)). It belongs to binaries that are handed out, and notarization with it.
- **The hardened runtime guards one process against a neighbor that has other ways in.** It "protects the runtime integrity of your software by preventing certain classes of exploits, like code injection, dynamically linked library (DLL) hijacking, and process memory space tampering", and an ad-hoc signature can carry it ([Hardened Runtime](https://developer.apple.com/documentation/security/hardened-runtime)). What it would keep out of keystow's process is a process of the same user, which can as well put another program where keystow is, or ahead of it on `PATH` (decision 0006).
- **By itself it breaks a launch.** dyld takes its variables away from such a process, "so that any child processes doesn't see them" ([DyldProcessConfig.cpp](https://github.com/apple-oss-distributions/dyld/blob/main/dyld/DyldProcessConfig.cpp)). A shim would then take `DYLD_LIBRARY_PATH` and its kind from every command that it starts, where decision 0004 has it that "A launch only adds variables". The measurements show it:

  | The signature of a program that starts another one                                     | A library inserted with `DYLD_INSERT_LIBRARIES` runs in it | A `DYLD_` variable reaches the program it starts |
  | -------------------------------------------------------------------------------------- | ---------------------------------------------------------- | ------------------------------------------------ |
  | Ad hoc, as the linker signs                                                            | yes                                                        | yes                                              |
  | Ad hoc with the hardened runtime                                                       | no                                                         | no                                               |
  | The same with the entitlement `com.apple.security.cs.allow-dyld-environment-variables` | no                                                         | yes                                              |

- **So it would bring more with it**: that entitlement, a `codesign` step in the formula, and an executable that is no longer the one that `swift build` writes and the tests run.
- **It can come later.** The step would be the formula's own, so adding it changes nothing in how keystow is installed.

## Why 0.1.0, and what a version promises

- Semantic Versioning has the time before 1.0.0 for this: "Major version zero (0.y.z) is for initial development. Anything MAY change at any time. The public API SHOULD NOT be considered stable." It advises to "start your initial development release at 0.1.0", and says of the other end: "If you have a stable API on which users have come to depend, you should be 1.0.0."
- keystow's commands were decided before anyone used them. Their names, options and defaults will meet their first users after 0.1.0, and what those users find should be free to change them.
- What is stored is another matter. A tool that keeps secrets must not lose them to an upgrade, whatever its version number says. The earlier records already work this way: a later format gets a new number, and decision 0006 has it that "A change to how the stanza is made gets a new type, and keystow keeps reading the old one."
- The same holds for what scripts and files rest on. Decisions 0003 to 0005 made the exit codes, the JSON and the keys of the configuration a contract from the first release, so that a script written against 0.1.0 keeps working. This record leaves them so.
- The release tooling raises the major version for a `breaking` label whatever the version is, so 0.3.0 would become 1.0.0 by a label. A category of the release notes can name an increment of its own, so until 1.0.0 `.github/release-notes.json` has that label raise the minor version.
- Three months without a breaking change is a rule that a calendar can check, and by then the commands have been used. The pull request that declares 1.0.0 puts `breaking` back among the labels that raise the major version and carries the label itself, so that the tooling makes the release that follows 1.0.0.

## Why the version is a file that the build embeds

- **The release tooling sets a version in JSON and YAML files, and in no other.** It does so in the commit that it then tags, and a constant of a Swift source is out of its reach.
- **SwiftPM turns a file into a constant.** Its `.embedInCode` rule, there since Swift 5.9, generates an array of the file's bytes for the module ([release notes](https://github.com/swiftlang/swift-package-manager/blob/main/Sources/PackageManagerDocs/Documentation.docc/ReleaseNotes/5.9.md)). So a JSON file among the sources is both what the tooling can set and what the executable is compiled with, and nothing is read from a file when keystow runs.
- **A tag's source says which release it is.** Whoever builds a tag, Homebrew or a person with a clone, gets an executable that prints the tag's version, and a release takes no step by hand.
- **A launch pays nothing.** The constant is read when the command-line interface is set up, which a launch of a wrapped command never does ([decision 0004](0004-injection.md)).

## Alternatives turned down

- **MIT**: the license of most tools around keystow, and a tenth of the text. It says nothing of patents.
- **MIT and Apache-2.0 together**, as rustup offers: whoever takes the MIT side takes it without the patent license.
- **A header in each source file**: the same lines in every file, and a check to keep them there.
- **Keeping macOS 15 with bottles built in CI**: workflows that build and publish them, and what runs would no longer be what the Mac compiled. A Mac on macOS 15 would get a keystow whose Touch ID tier cannot work there.
- **Keeping macOS 15 with a build that leaves the tier out there**: it would pass or fail with the developer tools that a Mac happens to have, and no formula can ask for others.
- **Bottles in the tap**: workflows that build and publish them, to save a build of 18 seconds.
- **A binary on each release**: software that a browser downloads meets Gatekeeper, and "By default, macOS Catalina and later also requires software to be notarized" ([Apple](https://support.apple.com/en-us/102445)). That takes a Developer ID.
- **homebrew-core**: closed to keystow until its repository has the stars and the age. Its formulae get bottles from Homebrew's own CI, so the day it opens is a day to decide the channel again.
- **A Developer ID signature and notarization**: for binaries that are handed out, which keystow has none of.
- **The hardened runtime, with or without its entitlement**: as above.
- **A pull request in the tap for each release**: no key in this repository, and an approval and a merge every time.
- **A workflow of the tap that looks for a new release once a day**, which `brew tap-new` writes: no key either, and a pull request whose checks a person has to start, since a workflow opened it ([Triggering a workflow](https://docs.github.com/en/actions/writing-workflows/choosing-when-your-workflow-runs/triggering-a-workflow)).
- **A formula that writes the version into the source before it builds**: the source of a tag would say `0.0.0`, and so would every build that is not Homebrew's.
- **A pull request for each release that changes a constant**: a step by hand, and a tag with another release's version when it is forgotten.
- **1.0.0 as the first release**: it would freeze commands that nobody has used.
- **No promise at all before 1.0.0**: a tool that keeps secrets would then be free to stop reading them.

## Consequences

- `Package.swift` names macOS 26 and the tools version 6.2. Decision 0006 no longer has the tier differ from the rest of keystow, and its exit code 7 no longer covers an earlier macOS, on which keystow is not installed at all.
- A Mac on macOS 15 cannot install keystow.
- Every upgrade is a build, of about 18 seconds on the Mac of the measurements, and needs the developer tools.
- The formula builds with whichever developer tools a Mac has, from the Command Line Tools 26.0 on, whose Swift is 6.2 ([xcode.rb](https://github.com/Homebrew/brew/blob/7.0.20/Library/Homebrew/os/mac/xcode.rb#L330-L343), [Xcode support](https://developer.apple.com/support/xcode/)). CI builds with that Swift, with 6.3 and with 6.4, and the measurements of these records ran on 6.4. Swift 6.2 built keystow as it was when CI first ran with it, and every test passed.
- The README has what a Mac needs and the one line that installs keystow, and its walkthrough is held to the keystow that the formula installs.
- A release is published from the Actions tab and nowhere else, and `CONTRIBUTING.md` says so.
- Every pull request is labelled before it merges, since the labels make the version and sort the notes of a release. The 28 that were merged without one got theirs in #19: 18 `feature`, 7 `documentation` and 3 `maintenance`.
- A pull request that makes a caller change something carries the `breaking` label, and `CONTRIBUTING.md` says what each label does to the version.
- Fixes go into the latest release alone, as `SECURITY.md` says.
- The repository is public since 2026-12-12. `main` takes a change through a pull request that passes the check `Required checks`. A deploy key and an administrator of the repository may go past that, and the release's key does, with the commit that sets a version. GitHub's secret scanning with push protection is on, and so is private vulnerability reporting, which `SECURITY.md` sends a report to.
- Decision 0002 names a Developer ID signature as one way on, should keychains outside `~/Library/Keychains` come to record partitions. Such a signature is only on a binary that its holder built, so that day would reopen this record's channel.
- keystow hands out no built executable, and so no copy of its dependency's code. Should it ever do so, the dependency's license carries the Swift project's exception for code that ends up in a product: "you may redistribute such product without providing attribution as would otherwise be required by Sections 4(a), 4(b) and 4(d) of the License."

## Measurements

[`research/distribution`](../../research/distribution) holds the programs and `run.zsh`, which runs both measurements. They touch no keychain and raise no dialog. Run on 2026-12-11 on an Apple M4 Max with macOS 27.2.1, Swift 6.4.2 and the SDK of macOS 27.2.

- **A build from source**, as the formula has it: `swift package resolve`, then `swift build --configuration release --product keystow`, with caches of their own that started empty. Over four runs, fetching the dependency took 4.7 to 5.0 s and the build 12.9 to 13.7 s.
- **What it built**: an executable of 2,828,760 bytes, for macOS 26.0 or later, that links 20 libraries, all of them the system's, and carries `flags=0x20002(adhoc,linker-signed)`. It was not run. With the Touch ID tier and the embedded version in it, measured again on the same day, the executable has 3,200,616 bytes and links 21 libraries, with the same signature, after 4.9 s of fetching and 12.8 s of building.
- **An install through the formula**, in CI on runners of GitHub's with macOS 26.7.2 and 26.7.3, Homebrew 7.0.17 and 7.0.19, and Xcode 26.6. Homebrew trusted the one formula that the full name named, fetched the dependency, built keystow under the formula's `deny_network_access!` and installed it, in 31 to 40 s over five runs. The formula passed Homebrew's style check and its audit, and the installed keystow printed the formula's version. Each of the 23 commands of the README's walkthrough then did what the README shows, with a store that keystow made in the runner's own home.
- **A rehearsal before the first release**, on 2026-12-12, on the commit that the release was then made from, on a runner with macOS 26.7.3 and Homebrew 7.0.19. The key reached the job through the call. Homebrew added the tap, which held no formula yet, and installed keystow through the formula for that commit in 38 s. Asked whether it would take the commit with the formula, the tap answered that it would, and it stayed as it was.
- **The first release**, 0.1.0, on the same day, from the Actions tab. The release set the version in both files with one commit, which its deploy key pushed past the protection of `main`, tagged that commit and published the draft. Its job then wrote the formula for the tag's source archive, and Homebrew installed keystow 0.1.0 through it from the tap in 43 s, on a runner with macOS 26.7.3, Homebrew 7.0.19 and Xcode 26.6. The installed keystow printed `0.1.0`, each of the walkthrough's 23 commands did what the README shows, and the job pushed the formula to the tap. From the start of the release to the formula in the tap, about two minutes passed.
- **An install from the tap as it was published.** Started by hand for the tag of that release, the job ran again on another runner, with macOS 26.7.2 and Homebrew 7.0.17. Homebrew added the tap with its one formula, and the formula that the job wrote was that one, byte for byte. Homebrew installed keystow 0.1.0 through it in 51 s, the walkthrough passed again, and the job pushed nothing, since the tap had the formula already.
- **The hardened runtime.** Three small C programs stand for a launcher that starts a command in its own place, as a shim does, for that command, and for a library that `DYLD_INSERT_LIBRARIES` asks dyld to load. The launcher was signed ad hoc in three ways, and the table [above](#why-the-linkers-signature) has what came out. A variable of another name reached the started command every time. With the entitlement, the inserted library still stayed out of the launcher and ran in the command it started, since the variable now reached it.
- **Not measured**: whether a debugger attaches to a process under the hardened runtime. On a Mac that is not set up for development, the attempt raises a dialog that asks for an administrator's password.
