#!/usr/bin/env python3
"""SemVer helper for the create-release skill.

Commands:
  validate <version>
    Validate strict SemVer (MAJOR.MINOR.PATCH), reject 'v' prefix,
    and fail if the tag already exists.

  suggest
    Print suggested next patch and minor versions based on the latest
    SemVer tag in git. If none exists, base is 0.0.0.
"""

from __future__ import annotations

import re
import subprocess
import sys
from dataclasses import dataclass

SEMVER_RE = re.compile(r"^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)$")


@dataclass(order=True, frozen=True)
class Version:
    major: int
    minor: int
    patch: int

    @classmethod
    def parse(cls, text: str) -> "Version | None":
        match = SEMVER_RE.match(text)
        if not match:
            return None
        return cls(int(match.group(1)), int(match.group(2)), int(match.group(3)))

    def patch_bump(self) -> "Version":
        return Version(self.major, self.minor, self.patch + 1)

    def minor_bump(self) -> "Version":
        return Version(self.major, self.minor + 1, 0)

    def __str__(self) -> str:
        return f"{self.major}.{self.minor}.{self.patch}"


def git_tags() -> list[str]:
    proc = subprocess.run(
        ["git", "tag", "--list"],
        capture_output=True,
        text=True,
        check=True,
    )
    return [line.strip() for line in proc.stdout.splitlines() if line.strip()]


def latest_semver(tags: list[str]) -> Version:
    versions = [v for t in tags if (v := Version.parse(t)) is not None]
    if not versions:
        return Version(0, 0, 0)
    return max(versions)


def validate(version_text: str) -> int:
    if version_text.startswith("v"):
        print("error: do not use a 'v' prefix")
        return 1

    version = Version.parse(version_text)
    if version is None:
        print("error: version must match MAJOR.MINOR.PATCH")
        return 1

    if version_text in set(git_tags()):
        print(f"error: tag already exists: {version_text}")
        return 1

    print(f"ok: valid release version {version_text}")
    return 0


def suggest() -> int:
    base = latest_semver(git_tags())
    print(f"latest={base}")
    print(f"patch={base.patch_bump()}")
    print(f"minor={base.minor_bump()}")
    return 0


def main(argv: list[str]) -> int:
    if len(argv) < 2:
        print("usage: release_semver.py <validate VERSION|suggest>")
        return 2

    command = argv[1]
    if command == "validate":
        if len(argv) != 3:
            print("usage: release_semver.py validate <version>")
            return 2
        return validate(argv[2])

    if command == "suggest":
        if len(argv) != 2:
            print("usage: release_semver.py suggest")
            return 2
        return suggest()

    print(f"unknown command: {command}")
    return 2


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
