# Publishing

How the repository is built and published, why it is done this way, and what has to be set up by
hand.  Read this before changing `publish.yaml`, `repos.yaml`, `site/*.repo` or a script they use.

## The run

`publish.yaml` has three jobs, so that the signing key is never where packages are handled:

| Job | What it does | What it is given |
|---|---|---|
| `build` | Collects the packages, checks their signatures, indexes them, and compares the result with what is served.  If nothing differs, the run ends here. | Nothing secret |
| `sign` | Signs the two index files, and checks the signatures against the published key. | The signing subkey |
| `publish` | Puts the signatures into the site, publishes it, and waits until it is served. | Permission to publish to GitHub Pages |

- **The site is built from nothing every time.**  Nothing is left over from the last publish, so
  there is nothing to prune, and no package is stored in git.
- **A fault stops the publish rather than leaving a package out.**  What is served stays as it was.
  That covers a package not signed by the key, one that is not what GitHub lists, and a project with
  no `.rpm` in any release.  GitHub has returned an empty list of releases during an incident, and
  publishing on it would have removed that project's packages.
- **The same packages give the same index, byte for byte**, because its times are the packages' build
  times.  That is how `compare-live.sh` can tell that there is nothing to publish.  A new version of
  `createrepo_c` can change the index once, which publishes the same packages again.
- **It needs rpm 6.**  Ubuntu 24.04's older rpm does not see the signatures rpm 6 makes, and reports
  those packages as unsigned.
- **`files.txt` lists the site**, so that a file removed from it is noticed and stops being served.
- **It waits for GitHub to list the packaged site.**  `deploy-pages` looks for it once, and
  [can be too early](https://github.com/actions/deploy-pages/issues/451).  `wait-for-artifact.cjs`
  asks the same internal service first, for up to ten minutes, because the public API's list can
  differ.  A fixed wait was rejected: no length is known to be enough, and it delays every publish.
- **If `publish` fails, start a new run instead of re-running the job.**  Re-running it uploads a
  second package of the same name, and `deploy-pages` refuses to choose between them.
- **Tools are installed by `install-tools.sh`**, which reads only Ubuntu's package lists.  The runner
  also lists Microsoft's server, and a refusal from it would otherwise stop a publish.
- **A failed run is posted to Slack**, including one that a project's release started.
- **`publish.yaml` uses nothing from `L337-org/github-workflows`**, and every action in it is at a
  commit SHA, so nothing can change what runs near the key without a pull request here.
  `check-publishing.py` enforces it.

## What users are given

`site/l337.repo` and `site/l337-testing.repo`:

- **`gpgcheck` and `repo_gpgcheck` are both on**, so dnf checks each package and the index.
- **`skip_if_unavailable` is on.**  It does not relax either check.  A repository that fails one is
  left out, with a warning, instead of stopping every other update on the system.
- **`metadata_expire` is shorter than dnf's default**, so that a release is offered sooner.

**Accepted limitation:** GitHub's servers keep each file for up to ten minutes.  Just after a publish
they can serve a new index with the old signature, or the reverse.  dnf then leaves this repository
out, and works again once they agree.

## What has to be set up

Nothing in this repository can create or check these.

1. **The `publish` environment**, allowing only the branch `main`, with the signing subkey as its
   secret `RPM_GPG_PRIVATE_KEY`.  An environment a workflow names that does not exist is created with
   no limit at all, so this comes before the first run.
   [signing-key.md](signing-key.md#giving-a-project-the-subkey) exports the subkey.  A project's
   environment is called `rpm-signing` and is limited to its release tags instead.
2. **The `github-pages` environment**, allowing only `main`, since a run can be started on any branch.
3. **The `publish-artefact` GitHub App**, installed on this repository.  Projects' releases use it to
   start `publish.yaml`.

To verify the first two, each of these must list only `main`:

    gh api repos/L337-org/dnf/environments/publish/deployment-branch-policies
    gh api repos/L337-org/dnf/environments/github-pages/deployment-branch-policies

and the key must be listed by the first of these, and not by the others:

    gh api repos/L337-org/dnf/environments/publish/secrets
    gh api repos/L337-org/dnf/actions/secrets
    gh api repos/L337-org/dnf/actions/organization-secrets

**If the App's key leaks**, whoever has it can start, stop or disable workflows here, so they can stop
publishing, but they cannot push or change what is published.  That holds only while the two
environments allow `main` alone and no workflow here takes inputs when dispatched, which
`check-publishing.py` enforces.

## Tests

`test-channel.sh` builds throwaway packages and keys, and installs, upgrades and refuses them with
each distribution's own dnf.  It takes the place of a pretend dnf, whose idea of a bad signature would
only be ours.  The pull request checks also collect and index the real packages.

Take no check's image from Docker Hub, which `check-images.sh` enforces.  It can refuse a runner that
has not signed in, and the daily checks would then report a fault in a repository that works.  Fedora
and CentOS publish their own on quay.io, and Ubuntu on Amazon's public registry.

Upgrading a project's package, and what its scripts do then, is tested by that project.
