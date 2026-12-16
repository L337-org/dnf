# The signing key

The maintainer's side of the key the [README](../README.md#the-signing-key) describes: why it is
built as it is, and the steps for changing it.  Read this before changing `site/l337-rpm.asc`.

## Why it is built this way

- **A main key that only certifies, and a signing subkey.**  Every project that releases an RPM,
  and this repository, holds the subkey, so a leak of it has to be survivable.  Whoever has the subkey can sign packages
  until it is revoked, but cannot issue another, change the key, or stop it being revoked.
- **No expiry.**  rpm refuses a package signed after the expiry in the copy
  of the key it holds.  Extending the expiry does not reach it, and rpm 4.19 keeps its old copy
  even when the extended key is imported.
- **RSA rather than Ed25519.**  RSA is the type older tools accept too.
- **Not the apt repository's key.**  This one has to be held by every project that signs, and the
  apt key must not be.

## Working with the main key

Always in an empty folder of its own, never in `~/.gnupg`, so that it is gone from the machine
afterwards and no command can pick up another key.  Make the folder:

    mkdir -m 700 ~/l337-rpm-key && cd ~/l337-rpm-key
    export GNUPGHOME=$PWD/home && mkdir -m 700 $GNUPGHOME

Save `l337-rpm-primary-SECRET.asc` from the backup into it, then:

    gpg --import l337-rpm-primary-SECRET.asc
    FPR=EF5168F5D9AB5735E38F9B6F4CE42875C620DEEF

When finished, delete the folder.  **If the key was changed, store the new backup first**, in both
places the [README](../README.md#the-signing-key) names, and open each copy to check it: the folder
holds the only other one.

    gpgconf --kill all; unset GNUPGHOME; cd ~ && rm -rf ~/l337-rpm-key

## Giving a project the subkey

With the main key imported as above, and the project's environment and tag ruleset
[already in place](https://github.com/L337-org/github-workflows#signing-an-rpm):

    gpg --export-secret-subkeys $FPR | base64 | gh secret set RPM_GPG_PRIVATE_KEY -R L337-org/NAME --env rpm-signing

This repository holds it too, to sign the index, in an environment
[set up differently](publishing.md#what-has-to-be-set-up):

    gpg --export-secret-subkeys $FPR | base64 | gh secret set RPM_GPG_PRIVATE_KEY -R L337-org/dnf --env publish

## Replacing the subkey

When it has leaked, or may have.

1. Import the main key as above.
2. Run `gpg --edit-key $FPR`, then `key 1`, `revkey` and `save`, giving the reason it asks for.
   Choose the number of the subkey being replaced, as `gpg` lists them.
   - **Compromised** makes every package it ever signed stop installing for anyone who imports the
     new copy.  That is right after a leak, and means every project must release again.
   - **Superseded** leaves those packages installing.
3. Add the new one: `gpg --quick-add-key $FPR rsa4096 sign never`.
4. Back up the main key again, since the backup does not hold the new subkey:
   `gpg --armor --export-secret-keys $FPR > l337-rpm-primary-SECRET.asc`.  Store it in both
   places now, in place of the old one.
5. Export the public key, `gpg --armor --export $FPR > l337-rpm.asc`, and open a pull request here
   that replaces `site/l337-rpm.asc` with it.  Do not merge it yet.
6. Give the new subkey to this repository and to every project that holds the old one.  To find
   them, run `gh api repos/L337-org/NAME/environments/rpm-signing/secrets` for each.
   This repository's is in `publish`.
7. After a leak, delete the `.rpm` from every release the old subkey signed, because a publish stops
   at a package the new copy of the key does not accept.  A project left with none stops it too, so
   remove its entry from `repos.yaml` in the same pull request, until its next release.
8. Merge the pull request.  The publish checks its own signature against the new copy, so it fails,
   and changes nothing, if this repository still holds the old subkey.
9. After a leak, publish a new release of each project, and put its entry back.
10. Tell users, here and in each project's release notes: until they remove the old copy and import
   the new one, their systems refuse new packages and still accept whatever the leaked subkey signs.

The fingerprint does not change, because it is the main key's.

## Replacing the main key

When the main key itself has leaked, or every backup of it is lost.

1. Create a new key with the same name, since users remove the old copy by its name, and store its
   backup and revocation certificate in both places.  In an empty folder as above:

       gpg --batch --passphrase '' --quick-gen-key "L337.org RPM signing key" rsa4096 cert never
       FPR=$(gpg --with-colons -k | awk -F: '/^fpr/{print $10; exit}')
       gpg --batch --passphrase '' --quick-add-key $FPR rsa4096 sign never
       gpg --armor --export $FPR > l337-rpm.asc
       gpg --armor --export-secret-keys $FPR > l337-rpm-primary-SECRET.asc
       cp $GNUPGHOME/openpgp-revocs.d/$FPR.rev l337-rpm-revocation.asc
2. Make a revoked copy of the old key, and add it as `site/l337-rpm-revoked.asc`, so anyone holding
   a package it signed can see that it was revoked.  Import the old public key and
   `l337-rpm-revocation.asc` into an empty folder as above, then export the key.  gpg writes a colon
   before the certificate's first line so it cannot be imported by accident: delete it first.
3. Put the new fingerprint everywhere the old one is:
   - this repository's `README.md`, `site/index.html` and this file;
   - the default of `rpm-sign`'s `fingerprint` input in `L337-org/github-workflows`;
   - the organisation's profile, `profile/README.md` in `L337-org/.github`.
4. Publish the new key as `site/l337-rpm.asc`, in the same pull request as the revoked copy, then
   follow steps 6 to 10 above.  Every package the old key signed has to go, as after a leak.
