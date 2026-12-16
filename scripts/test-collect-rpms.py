#!/usr/bin/env python3
"""Tests collect-rpms.py against made-up releases, so it needs neither gh nor a network.

The releases have the fields GitHub's REST API documents for a release and its assets:
https://docs.github.com/en/rest/releases/releases
"""

import contextlib
import hashlib
import importlib.util
import io
import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from typing import Any
from unittest import mock

# Importing the script would otherwise leave a __pycache__ in the checkout.
sys.dont_write_bytecode = True

spec = importlib.util.spec_from_file_location("collect_rpms", Path(__file__).with_name("collect-rpms.py"))
assert spec and spec.loader
collect = importlib.util.module_from_spec(spec)
spec.loader.exec_module(collect)

CONTENT = b"a package"


def asset(name: str, **changes: Any) -> dict[str, Any]:
    """Return an asset as GitHub lists it."""
    url = f"https://github.com/o/r/releases/download/v1/{name}"
    digest = f"sha256:{hashlib.sha256(CONTENT).hexdigest()}"
    return {"name": name, "browser_download_url": url, "size": len(CONTENT), "digest": digest, **changes}


def release(*names: str, prerelease: bool = False) -> dict[str, Any]:
    """Return a release carrying files of these names."""
    return {"prerelease": prerelease, "assets": [asset(name) for name in names]}


class CollectCase(unittest.TestCase):
    """What each test needs: a directory, and a way to read a refusal."""

    def setUp(self) -> None:
        """Make the directory, which is left for the system to clear."""
        self.directory = Path(tempfile.mkdtemp())

    def refuses(self, text: str, call: Any, *args: Any) -> None:
        """Check that a call stops the run with an error containing the text."""
        with self.assertRaises(SystemExit) as caught, contextlib.redirect_stdout(io.StringIO()):
            call(*args)
        self.assertIn("::error::collect-rpms: ", str(caught.exception))
        self.assertIn(text, str(caught.exception))


class ProjectList(CollectCase):
    """Reading repos.yaml."""

    def load(self, text: str) -> Any:
        """Read a project list holding this text."""
        path = self.directory / "repos.yaml"
        path.write_text(text, encoding="utf-8")
        return collect.load_repos(path)

    def test_this_repositorys_own_list_is_accepted(self) -> None:
        """The file that is published from has to load."""
        self.assertTrue(collect.load_repos(Path(__file__).parent.parent / "repos.yaml"))

    def test_an_explicitly_empty_list_is_accepted(self) -> None:
        """It is how every package is withdrawn."""
        self.assertEqual(self.load("repos: []"), [])

    def test_each_mistake_is_named(self) -> None:
        """Each is something a person could type."""
        for text, said in {
            "": "must hold a repos: list",
            "repos:": "must hold a repos: list",
            "- repo: o/r": "must hold a repos: list",
            "repos: [": "cannot read",
            "repos: [o/r]": "entry 1 is not a mapping",
            "repos: [{keep_last_n: 1}]": "repo=None",
            "repos: [{repo: r}]": "repo='r'",
            "repos: [{repo: 'o/ r'}]": "repo='o/ r'",
            "repos: [{repo: o/r}, {repo: o/r}]": "entry 2 lists o/r a second time",
            "repos: [{repo: o/r, keep_last: 2}]": "unknown keys ['keep_last']",
            "repos: [{repo: o/r, keep_last_n: 0}]": "keep_last_n=0",
            "repos: [{repo: o/r, keep_last_n: true}]": "keep_last_n=True",
            "repos: [{repo: o/r, keep_last_n_testing: two}]": "keep_last_n_testing='two'",
        }.items():
            with self.subTest(text=text):
                self.refuses(said, self.load, text)

    def test_a_missing_file_is_named(self) -> None:
        """The path is in the message."""
        self.refuses("absent.yaml", collect.load_repos, self.directory / "absent.yaml")


class Selection(CollectCase):
    """Choosing what each directory serves."""

    def select(self, releases: dict[str, list[dict[str, Any]]], **settings: int) -> dict[str, list[str]]:
        """Choose from these releases, given by project."""
        repos = [{"repo": repo, **settings} for repo in releases]
        with (
            mock.patch.object(collect, "releases_for", releases.__getitem__),
            contextlib.redirect_stdout(io.StringIO()),
        ):
            return {directory: sorted(assets) for directory, assets in collect.select(repos).items()}

    def test_pre_releases_go_to_testing_alone(self) -> None:
        """GitHub's flag decides, whatever the file is called."""
        chosen = self.select({"o/r": [release("b-rc.rpm", prerelease=True), release("a.rpm")]})
        self.assertEqual(chosen, {"packages": ["a.rpm"], "testing": ["b-rc.rpm"]})

    def test_each_directory_keeps_its_own_newest(self) -> None:
        """Many pre-releases do not push out a full release, and one without an .rpm is not counted."""
        releases = [release(f"rc{n}.rpm", prerelease=True) for n in range(9)]
        releases += [release("notes.deb"), *(release(f"full{n}.rpm") for n in range(9))]
        chosen = self.select({"o/r": releases}, keep_last_n=2, keep_last_n_testing=1)
        self.assertEqual(chosen, {"packages": ["full0.rpm", "full1.rpm"], "testing": ["rc0.rpm"]})

    def test_only_binary_packages_are_taken(self) -> None:
        """A release also carries other files."""
        chosen = self.select({"o/r": [release("a.x86_64.rpm", "a.aarch64.rpm", "a.src.rpm", "a.deb")]})
        self.assertEqual(chosen["packages"], ["a.aarch64.rpm", "a.x86_64.rpm"])

    def test_a_project_with_no_packages_stops_the_run(self) -> None:
        """Even while another has some: publishing would remove the first one's packages."""
        self.refuses("no .rpm found in any release of o/b", self.select, {"o/a": [release("a.rpm")], "o/b": []})

    def test_one_name_twice_is_refused(self) -> None:
        """Between projects or within one, since only one file could be served."""
        twice = [release("a.rpm")]
        self.refuses("published by both o/a and o/b", self.select, {"o/a": twice, "o/b": twice})
        self.refuses("more than one release", self.select, {"o/a": twice * 2})


class Listing(CollectCase):
    """Asking GitHub for a project's releases."""

    def listing(self, returncode: int = 0, stdout: str = "", stderr: str = "") -> Any:
        """List releases with gh answering this."""
        answer = subprocess.CompletedProcess([], returncode, stdout, stderr)
        with mock.patch("shutil.which", return_value="gh"), mock.patch("subprocess.run", return_value=answer):
            return collect.releases_for("o/r")

    def test_every_page_is_read(self) -> None:
        """Gh wraps the pages in one list."""
        self.assertEqual(self.listing(stdout=json.dumps([[{"id": 1}], [{"id": 2}]])), [{"id": 1}, {"id": 2}])

    def test_gh_is_given_only_what_it_needs(self) -> None:
        """Nothing else this process holds, such as another secret."""
        answer = subprocess.CompletedProcess([], 0, "[[]]", "")
        held = {"PATH": "/bin", "GH_TOKEN": "t", "OTHER_SECRET": "s"}
        with (
            mock.patch.dict("os.environ", held, clear=True),
            mock.patch("shutil.which", return_value="gh"),
            mock.patch("subprocess.run", return_value=answer) as run,
        ):
            collect.releases_for("o/r")
        self.assertEqual(run.call_args.kwargs["env"], {"PATH": "/bin", "GH_TOKEN": "t"})

    def test_each_failure_names_the_project(self) -> None:
        """And quotes what gh said."""
        self.refuses("o/r's releases failed, exit 1: HTTP 503", self.listing, 1, "", "HTTP 503\n")
        self.refuses("o/r's releases is not JSON", self.listing, 0, "<html>")
        self.refuses("o/r's releases is not a list of pages", self.listing, 0, '{"message": "no"}')


class Download(CollectCase):
    """Fetching one package."""

    def fetch(self, content: bytes = CONTENT, name: str = "a.rpm", **changes: Any) -> bytes:
        """Fetch a package that GitHub serves with this content."""
        target = self.directory / "fetched"
        with mock.patch("urllib.request.urlopen", return_value=io.BytesIO(content)):
            collect.download(asset(name, **changes), target)
        return target.read_bytes()

    def test_a_package_is_fetched(self) -> None:
        """With or without a digest, which older assets lack."""
        self.assertEqual(self.fetch(), CONTENT)
        self.assertEqual(self.fetch(digest=None), CONTENT)

    def test_anything_but_what_github_lists_is_refused(self) -> None:
        """By length first, then by content."""
        self.refuses("a.rpm is not the 9 bytes", self.fetch, CONTENT[:-1])
        self.refuses("a.rpm is not the 9 bytes", self.fetch, CONTENT * 2)
        self.refuses("a.rpm has the SHA-256", self.fetch, b"b package")
        with self.assertRaises(SystemExit):
            self.fetch(size=collect.MAX_PACKAGE_BYTES + 1)

    def test_a_slow_download_is_given_up(self) -> None:
        """However steadily it arrives."""
        with mock.patch("time.monotonic", side_effect=[0, collect.MAX_DOWNLOAD_SECONDS + 1]):
            self.refuses("a.rpm took longer than", self.fetch)

    def test_only_github_is_fetched_from(self) -> None:
        """The address arrives in a response, so it is not trusted."""
        for url in ("http://github.com/a", "https://github.com.example/a", "file:///etc/passwd"):
            with self.subTest(url=url), self.assertRaises(SystemExit) as caught:
                self.fetch(browser_download_url=url)
            self.assertIn("expected an https address on github.com", str(caught.exception))

    def test_a_name_cannot_leave_the_directory(self) -> None:
        """Nor hide in it."""
        for name in ("../a.rpm", ".rpm"):
            with self.subTest(name=name), self.assertRaises(SystemExit) as caught:
                self.fetch(name=name)
            self.assertIn("is not a plain file name", str(caught.exception))

    def test_a_failed_fetch_names_the_package(self) -> None:
        """And its address."""
        with (
            mock.patch("urllib.request.urlopen", side_effect=TimeoutError("timed out")),
            self.assertRaises(SystemExit) as caught,
        ):
            collect.download(asset("a.rpm"), self.directory / "fetched")
        self.assertIn("fetching a.rpm from https://github.com/", str(caught.exception))


if __name__ == "__main__":
    unittest.main()
