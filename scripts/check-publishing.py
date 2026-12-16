#!/usr/bin/env python3
"""Check the two rules that keep the signing key and the published packages out of others' reach.

1. Every action in the publishing workflow is at a commit SHA, and none is from the shared workflows
   repository, so that only a pull request here changes what runs with the key.
2. No workflow that can be dispatched takes inputs.  Other projects' releases hold a token that can
   dispatch any workflow here with any inputs it declares.

Usage: check-publishing.py [WORKFLOWS_DIRECTORY]
"""

import re
import sys
from pathlib import Path
from typing import Any

import yaml

PUBLISHING = "publish.yaml"
SHARED = "l337-org/github-workflows/"


def problems(directory: Path) -> list[str]:
    """Return what breaks a rule in the workflows of a directory, or could not be checked."""
    found = []
    workflows: dict[str, dict[Any, Any]] = {}
    for path in sorted([*directory.glob("*.yaml"), *directory.glob("*.yml")]):
        try:
            document = yaml.safe_load(path.read_text(encoding="utf-8"))
        except (OSError, yaml.YAMLError) as exc:
            found.append(f"{path.name} cannot be read: {exc}")
            continue
        if not isinstance(document, dict):
            found.append(f"{path.name} is not a workflow")
            continue
        workflows[path.name] = document
        # YAML 1.1, which PyYAML follows, reads the bare key `on` as true.
        triggers = document.get("on", document.get(True))
        if isinstance(triggers, dict) and triggers.get("workflow_dispatch"):
            found.append(f"{path.name} takes inputs when dispatched, and another project's release could set them")

    jobs = workflows.get(PUBLISHING, {}).get("jobs", {})
    used = [job["uses"] for job in jobs.values() if "uses" in job]
    used += [step["uses"] for job in jobs.values() for step in job.get("steps", []) if "uses" in step]
    if not used:
        found.append(f"{PUBLISHING} uses no action, so this check is not reading it as intended")
    found += [
        f"{PUBLISHING} uses {name}, which is not at a commit SHA"
        for name in used
        if not name.startswith("./") and not re.fullmatch(r"[^@\s]+@[0-9a-f]{40}", name)
    ]
    found += [
        f"{PUBLISHING} uses {name}, from the shared workflows" for name in used if name.lower().startswith(SHARED)
    ]
    return found


if __name__ == "__main__":
    broken = problems(Path(sys.argv[1] if len(sys.argv) > 1 else ".github/workflows"))
    for problem in broken:
        print(f"::error::check-publishing: {problem}", file=sys.stderr)
    sys.exit(1 if broken else 0)
