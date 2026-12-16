#!/usr/bin/env python3
"""Tests check-publishing.py: that it passes this repository's workflows, and refuses each fault."""

import importlib.util
import sys
import tempfile
import unittest
from pathlib import Path

# Importing the script would otherwise leave a __pycache__ in the checkout.
sys.dont_write_bytecode = True

spec = importlib.util.spec_from_file_location("check_publishing", Path(__file__).with_name("check-publishing.py"))
assert spec and spec.loader
check = importlib.util.module_from_spec(spec)
spec.loader.exec_module(check)

SHA = "0123456789abcdef0123456789abcdef01234567"
GOOD = "on:\n  workflow_dispatch:\njobs:\n  a:\n    steps:\n      - uses: actions/checkout@" + SHA + "\n"


class Publishing(unittest.TestCase):
    """Each workflow directory, and what is said of it."""

    def problems(self, **files: str) -> list[str]:
        """Check a directory holding these workflows, each named without its extension."""
        directory = Path(tempfile.mkdtemp())
        for name, text in files.items():
            (directory / f"{name}.yaml").write_text(text, encoding="utf-8")
        found: list[str] = check.problems(directory)
        return found

    def test_this_repositorys_workflows_pass(self) -> None:
        """The rules hold here."""
        self.assertEqual(check.problems(Path(__file__).parent.parent / ".github" / "workflows"), [])

    def test_each_fault_is_found(self) -> None:
        """One at a time, beside a workflow without it."""
        tag = GOOD.replace(SHA, "v7")
        shared = GOOD.replace("actions/checkout", "L337-org/github-workflows/actions/rpm-sign")
        called = GOOD.replace("    steps:\n      - uses", "    uses").replace(SHA, "v2")
        inputs = GOOD.replace("workflow_dispatch:", "workflow_dispatch: {inputs: {ref: {}}}")
        for files, said in (
            ({"publish": tag}, "actions/checkout@v7, which is not at a commit SHA"),
            ({"publish": shared}, "from the shared workflows"),
            ({"publish": called}, "actions/checkout@v2, which is not at a commit SHA"),
            ({"publish": GOOD, "other": inputs}, "other.yaml takes inputs when dispatched"),
            ({"publish": GOOD, "other": "a: ["}, "other.yaml cannot be read"),
            ({"publish": GOOD, "other": ""}, "other.yaml is not a workflow"),
            ({"other": GOOD}, "publish.yaml uses no action"),
        ):
            with self.subTest(said=said):
                found = self.problems(**files)
                self.assertEqual(len(found), 1, found)
                self.assertIn(said, found[0])

    def test_another_workflow_may_use_a_tag(self) -> None:
        """The shared checks allow the shared repository's, outside publishing."""
        self.assertEqual(self.problems(publish=GOOD, other=GOOD.replace(SHA, "v2")), [])


if __name__ == "__main__":
    unittest.main()
