# AGENTS.md

The shared instruction file for this repository. Every assistant reads this one; `CLAUDE.md` and
`.github/copilot-instructions.md` are pointers to it.

## Read this before changing the matching area

| Before changing | Read |
|---|---|
| `site/l337-rpm.asc`, or any fingerprint | [architecture/signing-key.md](architecture/signing-key.md) |

## Project Overview

`dnf` owns <https://dnf.l337.org/>, a GitHub Pages site published from `site/` by
`.github/workflows/publish.yaml`. It serves the public half of the key that signs every L337-org
project's RPM packages, and the instructions for trusting it. It has no application code.

- **Nothing here is secret, and nothing here signs.** The main key is offline, and each project
  holds the signing subkey in its own `rpm-signing` environment. Never ask for either.
- **The key's address is permanent.** Users and package tools refer to
  `https://dnf.l337.org/l337-rpm.asc`, so the file keeps that name and place.
- **The fingerprint appears in several files**, on purpose, so that someone can compare them.
  `scripts/check-key.sh` fails if the ones here disagree with the key.

## Conventions

- `scripts/test-check-key.sh` is the tests for `scripts/check-key.sh`, run by `premerge.yaml`. It
  needs bash and gpg.
- Bash scripts run under `set -euo pipefail` and pass `shellcheck`. Comments carry the reason for a
  non-obvious step.
- Every third-party action is pinned to a commit SHA, and `L337-org/github-workflows` to its
  major-version tag.

<!-- BEGIN GENERATED -->
## Read these when they apply

- Read `.agents/policy/review-context.md` always - these apply to every activity.
- Read `.agents/policy/testing.md` when writing or running tests, or adding behaviour that needs them.
- Read `.agents/policy/architecture.md` when changing module structure, public surface, docstrings, generated files, deprecation, or log levels.

<!-- END GENERATED -->
