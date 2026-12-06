"""Test-only, after a real installation (CI, a test HOME): print what
dependencies.py observes, the record of what this run resolved (issue #74),
and check SSC's own checkouts are at their pins and a Fastfetch .deb SSC
installed is the pinned version.

    python3 tests/check_dependencies.py
"""
import json
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import dependencies  # noqa: E402

report = dependencies.observe(dependencies.load())
print(json.dumps(report, indent=1))
problems = [f"{name} is {entry['state']}, not at its pin" for name, entry in report["checkouts"].items()
            if entry["state"] != "pinned" and not (name == "fzf-legacy" and entry["state"] == "absent")]
deb = report["artifacts"].get("fastfetch-deb")
if deb and deb["installed_by_ssc"] == "official .deb" and \
        (deb["installed"] or {}).get("version", "").split("-")[0] != deb["version"]:
    problems.append(f"the Fastfetch .deb installed is {deb['installed']}, not {deb['version']}")
if report["checkouts"].get("oh-my-zsh", {}).get("state") != "pinned":
    problems.append("Oh My Zsh is missing")
for problem in problems:
    print("FAIL", problem, file=sys.stderr)
sys.exit(1 if problems else 0)
