"""Checks a release or internal build version before the Release workflow
builds it (#108).

    python3 tests/release_versions.py VERSION INTERNAL TAGS ARTIFACTS

INTERNAL is "true" for an internal build (a workflow artifact named
ssc-internal-VERSION, never a tag or release). TAGS holds the repository's
tag refs, one per line (refs/tags/v1.1.0); ARTIFACTS the names of its
workflow artifacts, one per line. Exits 1 with the reason when:

- an internal build is not a pre-release (vX.Y.Z-beta.N or -rc.N), reuses
  the version of a tag or of an earlier internal build, is not above every
  pre-release of its X.Y.Z (tagged or internal), or its X.Y.Z is already
  released;
- a release reuses the version of an internal build, whose bytes may differ.
"""

import re
import sys

VERSION = re.compile(
    r"^v(0|[1-9][0-9]{0,8})\.(0|[1-9][0-9]{0,8})\.(0|[1-9][0-9]{0,8})"
    r"(?:-(beta|rc)\.([1-9][0-9]{0,3}))?$")
INTERNAL_PREFIX = "ssc-internal-"


def key(version):
    """Sort key of a valid version: a pre-release sorts below its release
    and beta below rc; None when the version is not valid."""
    match = VERSION.match(version)
    if not match:
        return None
    major, minor, patch, kind, number = match.groups()
    stage = {"beta": 0, "rc": 1, None: 2}[kind]
    return (int(major), int(minor), int(patch), stage, int(number or 0))


def check(version, internal, tags, artifacts):
    """The reason this version may not be built, or None."""
    wanted = key(version)
    if wanted is None:
        return f"{version} is not a valid SSC version."
    tagged = {ref.strip()[len("refs/tags/"):] for ref in tags
              if ref.strip().startswith("refs/tags/")}
    built = {name.strip()[len(INTERNAL_PREFIX):] for name in artifacts
             if name.strip().startswith(INTERNAL_PREFIX)}
    if not internal:
        if version in built:
            return (f"{version} was an internal build; a release with the "
                    "same version could have other bytes. Use a new number.")
        if wanted[3] != 2:
            for previous in built:
                previous_key = key(previous)
                if previous_key and previous_key[:3] == wanted[:3] and previous_key >= wanted:
                    return f"{previous} was an internal build; publish a higher pre-release version."
        return None
    if wanted[3] == 2:
        return (f"An internal build needs a pre-release version "
                f"({version}-beta.N or -rc.N), never a release's.")
    if version in tagged:
        return f"{version} is a tag already."
    if version in built:
        return f"{version} was an internal build already."
    for other in tagged | built:
        other_key = key(other)
        if other_key is None or other_key[:3] != wanted[:3]:
            continue
        if other_key[3] == 2:
            return f"{other} is released already; build a later version."
        if other_key >= wanted:
            return (f"{other} exists; an internal build must be above every "
                    "earlier pre-release of its version.")
    return None


def main(argv):
    if len(argv) != 5:
        print(__doc__.strip(), file=sys.stderr)
        return 2
    version, internal, tags_path, artifacts_path = argv[1:]
    with open(tags_path, encoding="utf-8") as tags, \
            open(artifacts_path, encoding="utf-8") as artifacts:
        reason = check(version, internal == "true", tags.readlines(),
                       artifacts.readlines())
    if reason:
        print(reason, file=sys.stderr)
        return 1
    print(f"{version}: OK")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
