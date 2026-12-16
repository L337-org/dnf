# L337-org RPM packages

This repository owns <https://dnf.l337.org/>, the dnf repository for every
[L337-org](https://github.com/L337-org) project that releases an RPM, and the key that signs it.
It supports the current Fedora and Enterprise Linux 10.

## Installing from the repository

Add it once, then install any project by name:

    sudo curl -fsSLo /etc/yum.repos.d/l337.repo https://dnf.l337.org/l337.repo
    sudo dnf install johomu

The first time, dnf shows the signing key and asks whether to trust it.  Compare the fingerprint it
shows with [the one below](#the-signing-key), which is also in the
[organisation's profile](https://github.com/L337-org).  After that, `sudo dnf upgrade` brings new
releases with everything else.

- **Both signatures are checked**: each package's, and the index's, which lists the packages.
- **A new release can take a few hours to be offered**, because dnf keeps its copy of the index for
  a while.  `sudo dnf upgrade --refresh` looks now.
- **If this repository cannot be used, dnf carries on without it**, with a warning, so a fault here
  does not stop your system's own updates.

### Pre-releases

To take release candidates as well, add the testing repository beside the main one:

    sudo curl -fsSLo /etc/yum.repos.d/l337-testing.repo https://dnf.l337.org/l337-testing.repo

dnf takes the highest version across both, and a pre-release is lower than its final release, so
the final release replaces it.  A project that has only published pre-releases is only there.
Deleting that file stops further pre-releases, and leaves one already installed in place until a
newer full release.

## Installing a downloaded package

A package from a project's Releases page needs the key imported first.  To check the key before
trusting it, download it and compare its fingerprint:

    curl -fsSLO https://dnf.l337.org/l337-rpm.asc
    gpg --show-keys l337-rpm.asc
    sudo rpm --import l337-rpm.asc
    sudo dnf install --setopt=localpkg_gpgcheck=1 ./package.rpm

**The option matters.**  Without it, dnf may install a local file without checking its signature,
depending on the distribution.  `rpm --checksig package.rpm` checks one without installing it: look
for `signatures OK`, because an unsigned package is reported as `digests OK`.

## The signing key

| | |
|---|---|
| Fingerprint | `EF5168F5D9AB5735E38F9B6F4CE42875C620DEEF` |
| Address | <https://dnf.l337.org/l337-rpm.asc> |
| Type | RSA 4096 |
| Expiry | None |
| Owner | The maintainer, [@GavinLucas](https://github.com/GavinLucas) |

- **The main key is kept offline.**  It only certifies, so it signs no package.  Its backup, with
  its revocation certificate, is in the maintainer's password manager and in a second, offline copy.
- **A subkey signs the packages and this repository's index.**  Each project that releases an RPM
  holds it, in an environment only its release tags can use.  This repository holds it too, in
  one that must be limited to its `main`.
  [How a project is given it](https://github.com/L337-org/github-workflows#signing-an-rpm) is
  described with the action that signs.
- **It does not expire, on purpose.**  On the day a key expires, every user's system starts
  refusing new packages, and one that keeps its old copy of a key would go on refusing them until
  the user removed it.

### When the key is replaced or revoked

**Nothing tells you that it has been.**  rpm does not look for a newer copy, so a notice here and
in each project's release notes is the only announcement.  Remove the copy you have, then import
the new one.  Importing alone is not enough: some versions of rpm keep the copy they have.

    sudo rpm -e $(rpm -q gpg-pubkey --qf '%{name}-%{version}-%{release} %{summary}\n' | awk '/L337.org RPM signing key/ { print $1 }')
    sudo rpm --import https://dnf.l337.org/l337-rpm.asc

The first command finds the key by its name, so it works whichever copy you have.  Newer versions of
rpm warn that removing a key this way is deprecated, and still do it.

How the maintainer replaces or revokes it is in
[architecture/signing-key.md](architecture/signing-key.md).

## Adding a project

1. Make its release workflow [sign its packages](https://github.com/L337-org/github-workflows#signing-an-rpm)
   and attach them to the GitHub release.  One marked pre-release goes to the testing repository,
   and any other to the main one.
2. Once it has released one, add it to `repos.yaml` here.
3. To have each release published at once, share the organisation's secrets
   `PUBLISH_ARTEFACT_APP_ID` and `PUBLISH_ARTEFACT_PRIVATE_KEY` with it, and
   [start this repository's `publish.yaml`](https://github.com/L337-org/github-workflows#starting-a-pulling-repositorys-workflow)
   from the step that attaches them.  Without that, a release waits for the schedule, which GitHub
   can run many hours late.

## How the site is published

`.github/workflows/publish.yaml` collects the packages, refuses any not signed by the key, builds
the index, signs it, and publishes the result.  It runs when a project's release starts it, when
`main` changes, and on a schedule.  Two more check what the address serves, on schedules of their own:
`channel-install.yaml` installs every package, and `published-key.yaml` imports the key.

Why it works this way, and what has to be set up for it, is in
[architecture/publishing.md](architecture/publishing.md).
