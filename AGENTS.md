# AGENTS.md

The shared instruction file for this repository. Every assistant reads this one; `CLAUDE.md` and
`.github/copilot-instructions.md` are pointers to it.

## Read this before changing the matching area

| Before changing | Read |
|---|---|
| `site/l337-rpm.asc`, or any fingerprint | [architecture/signing-key.md](architecture/signing-key.md) |
| `publish.yaml`, `repos.yaml`, `site/*.repo`, or a script they use | [architecture/publishing.md](architecture/publishing.md) |

## Project Overview

`dnf` owns <https://dnf.l337.org/>, a GitHub Pages site built and published by
`.github/workflows/publish.yaml`. It is the dnf repository for every L337-org project that releases
an RPM: `packages/` for full releases and `testing/` for pre-releases, beside the static files in
`site/`. The packages come from the GitHub releases of the projects in `repos.yaml`, which sign
them; this repository signs only the index.

- **The signing subkey must be a secret of the `publish` environment**, limited to `main`, and only
  the job that signs the index is given it. `architecture/publishing.md` says how to check that. The
  main key is offline. Never ask for either.
- **Nothing published is stored here.** Every publish builds the whole site again.
- **The key's address is permanent.** Users and package tools refer to
  `https://dnf.l337.org/l337-rpm.asc`, so the file keeps that name and place.
- **The fingerprint appears in several files**, on purpose, so that someone can compare them.
  `scripts/check-key.sh` fails if the ones here disagree with the key.

## Conventions

- Each `scripts/test-*` is the tests for the script it is named after, except `test-channel.sh`, which
  tests `build-site.sh`, `sign-index.sh` and `check-channel.sh` together. That one needs docker, the
  Python ones need PyYAML, and the `.cjs` ones run with `node --test`.
- Python is checked with `ruff` and `mypy --strict`, at the versions in `requirements-dev.txt`.
- No script deletes a directory, or forces a delete, because a path that is ever wrong would take
  something else with it. This is the maintainer's decision. One that needs an empty directory
  refuses a used one, and temporary directories are left for the system to clear. A secret written to
  a file is deleted by that file's name.
- Bash scripts run under `set -euo pipefail` and pass `shellcheck`. Comments carry the reason for a
  non-obvious step.
- Every third-party action is pinned to a commit SHA, and `L337-org/github-workflows` to its
  major-version tag, but `publish.yaml` uses nothing from that repository.

<!-- BEGIN GENERATED -->
## Read these when they apply

- Read `.agents/policy/review-context.md` always - these apply to every activity.
- Read `.agents/policy/testing.md` when writing or running tests, or adding behaviour that needs them.
- Read `.agents/policy/architecture.md` when changing module structure, public surface, docstrings, generated files, deprecation, or log levels.

<!-- END GENERATED -->
