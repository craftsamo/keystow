# AGENTS

keystow is a developer secrets manager for macOS: it keeps secrets by name in a keychain of its own, injects the
secrets a repository or a command declares into the commands launched through it, and keeps high-value secrets behind
Touch ID. The plan is tracked in #8. Each design decision is settled in its own issue and recorded under
`docs/decisions/` before the code that rests on it is written; the programs behind a record's measurements live under
`research/`.

## Rules

- Never print, log, commit or pass on a command line a secret value, in code, tests, fixtures or examples.
- Tests use throwaway keychains they create and remove themselves, and never read or write the user's own.
- Nothing about one machine is built in: no personal paths, project names or lists of wrapped commands. What differs
  between users is configuration with a neutral default.
- Commits and pull requests follow [CONTRIBUTING.md](CONTRIBUTING.md).

## Commands

- `pnpm install` (also installs the commit hook and syncs the shared agents)
- `pnpm run format` / `pnpm run format:check`
- `swift build` / `swift test`
- `swift format --in-place --recursive Sources Tests Package.swift` /
  `swift format lint --strict --recursive Sources Tests Package.swift`
