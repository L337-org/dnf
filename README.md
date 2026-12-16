# L337-org RPM packages

This repository owns <https://dnf.l337.org/>, which publishes the key that signs every
[L337-org](https://github.com/L337-org) project's RPM packages.

## Trusting the key

One key signs every project's packages, so this is done once:

    sudo rpm --import https://dnf.l337.org/l337-rpm.asc

To check the key before trusting it, download it and compare its fingerprint with the one below,
which is also in the [organisation's profile](https://github.com/L337-org):

    curl -fsSLO https://dnf.l337.org/l337-rpm.asc
    gpg --show-keys l337-rpm.asc

## Installing a package

With the key imported, and a package downloaded from its project's Releases page:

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
- **A subkey signs the packages.**  Each project that releases an RPM holds it, in an environment
  only its release tags can use.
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

## How the site is published

`.github/workflows/publish.yaml` publishes `site/` when it changes on `main`, then checks that the
address serves the key this repository holds.  `.github/workflows/published-key.yaml` repeats that
check daily, and imports the key from its address on each supported distribution.
