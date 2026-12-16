#!/usr/bin/env python3
"""Download the packages the repository should serve from each project's GitHub releases.

A release goes to ``testing/`` if GitHub marks it pre-release and to ``packages/`` otherwise, each
with its own window, so release candidates never push out full releases.  Both directories are
built afresh on every run: nothing is carried over from what is published, so nothing is pruned.

Usage: collect-rpms.py --repos-config repos.yaml --dest DIRECTORY

Needs gh, signed in, and PyYAML.  It does not check signatures: build-site.sh does.
"""

import argparse
import hashlib
import json
import os
import shutil
import subprocess
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path
from typing import Any, NoReturn

import yaml

PACKAGES = "packages"
TESTING = "testing"
# The repos.yaml key that sets each directory's window, and its default.
WINDOWS = {PACKAGES: ("keep_last_n", 5), TESTING: ("keep_last_n_testing", 3)}
# These bound what one release can make a run download, and for how long.
MAX_PACKAGE_BYTES = 300 * 1024 * 1024
MAX_DOWNLOAD_SECONDS = 300
# What gh needs to find its sign-in, and its way to GitHub.
GH_ENVIRONMENT = ("PATH", "HOME", "XDG_CONFIG_HOME", "GH_CONFIG_DIR", "GH_TOKEN", "GITHUB_TOKEN", "HTTPS_PROXY")


def fail(message: str) -> NoReturn:
    """Stop the run with an error GitHub shows on its page."""
    sys.exit(f"::error::collect-rpms: {message}")


def load_repos(path: Path) -> list[dict[str, Any]]:
    """Read and check the project list, so a mistake in it is reported as one.

    An explicitly empty list is allowed: it is how every package is withdrawn on purpose.
    """
    try:
        config = yaml.safe_load(path.read_text(encoding="utf-8"))
    except (OSError, yaml.YAMLError) as exc:
        fail(f"cannot read {path}: {exc}")
    if not isinstance(config, dict) or not isinstance(config.get("repos"), list):
        fail(f"{path} must hold a repos: list of {{repo: owner/name}} entries")
    repos: list[dict[str, Any]] = config["repos"]
    known = {"repo", *(key for key, _ in WINDOWS.values())}
    seen = set()
    for position, entry in enumerate(repos, start=1):
        where = f"{path}: entry {position}"
        if not isinstance(entry, dict):
            fail(f"{where} is not a mapping: {entry!r}")
        if unknown := sorted(set(map(str, entry)) - known):
            fail(f"{where} has unknown keys {unknown}; the known ones are {sorted(known)}")
        repo = entry.get("repo")
        if not isinstance(repo, str) or repo.count("/") != 1 or not all(repo.split("/")) or repo.split() != [repo]:
            fail(f"{where} has repo={repo!r}, which is not an owner/name")
        if repo in seen:
            fail(f"{where} lists {repo} a second time")
        seen.add(repo)
        for key, default in WINDOWS.values():
            keep = entry.get(key, default)
            if type(keep) is not int or keep < 1:
                fail(f"{where} ({repo}) has {key}={keep!r}, which is not a whole number of 1 or more")
    return repos


def releases_for(repo: str) -> list[dict[str, Any]]:
    """Return every release of a project, newest first, as GitHub lists them."""
    gh = shutil.which("gh")
    if not gh:
        fail("gh is not on PATH, so releases cannot be listed")
    command = [gh, "api", "--paginate", "--slurp", f"repos/{repo}/releases?per_page=100"]
    try:
        result = subprocess.run(  # noqa: S603
            command,
            capture_output=True,
            encoding="utf-8",
            errors="replace",
            env={name: os.environ[name] for name in GH_ENVIRONMENT if name in os.environ},
            check=False,
            timeout=120,
        )
    except subprocess.TimeoutExpired:
        fail(f"listing {repo}'s releases took longer than two minutes")
    if result.returncode != 0:
        fail(f"listing {repo}'s releases failed, exit {result.returncode}: {result.stderr.strip()}")
    try:
        pages = json.loads(result.stdout)
    except json.JSONDecodeError as exc:
        fail(f"GitHub's list of {repo}'s releases is not JSON: {exc}")
    if not isinstance(pages, list) or not all(isinstance(page, list) for page in pages):
        fail(f"GitHub's list of {repo}'s releases is not a list of pages")
    return [release for page in pages for release in page]


def select(repos: list[dict[str, Any]]) -> dict[str, dict[str, dict[str, Any]]]:
    """Choose each directory's packages, as a map of file name to GitHub's asset record."""
    wanted: dict[str, dict[str, dict[str, Any]]] = {PACKAGES: {}, TESTING: {}}
    owner: dict[tuple[str, str], str] = {}
    empty = []
    for entry in repos:
        repo = entry["repo"]
        releases = releases_for(repo)
        taken = {PACKAGES: 0, TESTING: 0}
        for release in releases:
            directory = TESTING if release["prerelease"] else PACKAGES
            key, default = WINDOWS[directory]
            rpms = [a for a in release["assets"] if a["name"].endswith(".rpm") and not a["name"].endswith(".src.rpm")]
            if not rpms or taken[directory] >= entry.get(key, default):
                continue
            taken[directory] += 1
            for asset in rpms:
                name = asset["name"]
                if (other := owner.setdefault((directory, name), repo)) != repo:
                    fail(f"{name} is published by both {other} and {repo}, and {directory}/ can hold only one")
                if name in wanted[directory]:
                    fail(f"{repo} attaches {name} to more than one release, and {directory}/ can hold only one")
                wanted[directory][name] = asset
        print(
            f"{repo}: {len(releases)} release(s), of which {taken[PACKAGES]} with an .rpm go to "
            f"{PACKAGES}/ and {taken[TESTING]} to {TESTING}/"
        )
        if not any(taken.values()):
            empty.append(repo)
    # GitHub has answered with an empty list of releases during an incident.  Publishing on one
    # would remove that project's packages.
    if empty:
        fail(f"no .rpm found in any release of {', '.join(empty)}, so nothing is published; see repos.yaml")
    return wanted


def download(asset: dict[str, Any], destination: Path) -> None:
    """Fetch one package, and check it against the size and digest GitHub gives for it."""
    name, url, size = asset["name"], asset["browser_download_url"], asset["size"]
    if Path(name).name != name or name.startswith("."):
        fail(f"{name!r} is not a plain file name")
    # The address comes from a response rather than from here, so its origin is checked.  GitHub
    # redirects it to its own storage, which is followed.
    parsed = urllib.parse.urlparse(url)
    if parsed.scheme != "https" or parsed.hostname != "github.com":
        fail(f"refusing to fetch {name} from {url!r}: expected an https address on github.com")
    if size > MAX_PACKAGE_BYTES:
        fail(f"{name} is {size} bytes, over the limit of {MAX_PACKAGE_BYTES}")
    digest = hashlib.sha256()
    received = 0
    started = time.monotonic()
    try:
        with urllib.request.urlopen(url, timeout=60) as response, destination.open("wb") as handle:  # noqa: S310
            while chunk := response.read(1024 * 1024):
                # The timeout above is for each read, so it does not bound them all.
                if time.monotonic() - started > MAX_DOWNLOAD_SECONDS:
                    fail(f"fetching {name} took longer than {MAX_DOWNLOAD_SECONDS} seconds")
                received += len(chunk)
                if received > size:
                    break
                digest.update(chunk)
                handle.write(chunk)
    except (OSError, urllib.error.URLError) as exc:
        fail(f"fetching {name} from {url} failed: {exc}")
    if received != size:
        fail(f"{name} is not the {size} bytes GitHub lists: {received} were received before stopping")
    # GitHub gives no digest for a file attached before it began to record them.
    if asset.get("digest") and asset["digest"] != f"sha256:{digest.hexdigest()}":
        fail(f"{name} has the SHA-256 {digest.hexdigest()}, but GitHub lists {asset['digest']}")


def main() -> None:
    """Collect every wanted package into the destination."""
    parser = argparse.ArgumentParser(description="Collect the packages to publish.")
    parser.add_argument("--repos-config", required=True, type=Path, help="path to repos.yaml")
    parser.add_argument("--dest", required=True, type=Path, help="site directory to add packages/ and testing/ to")
    args = parser.parse_args()
    wanted = select(load_repos(args.repos_config))
    for directory, assets in wanted.items():
        target = args.dest / directory
        try:
            target.mkdir()
        except OSError as exc:
            fail(f"cannot create {target}, which must not exist yet: {exc}")
        for name, asset in sorted(assets.items()):
            print(f"fetching {directory}/{name}")
            download(asset, target / name)


if __name__ == "__main__":
    main()
