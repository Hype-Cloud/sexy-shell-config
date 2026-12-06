---
description: Rules for SSC's shell scripts
applyTo: "**/*.sh"
---

- `get.sh` and `install.sh` run with the system's bash: on macOS that is bash
  3.2. Use no newer bash features, such as associative arrays, `mapfile`,
  `${var,,}` or `&>>`.
- `touch_id.sh` is POSIX sh, because `get.sh` runs it before Python exists.
- Keep `shellcheck get.sh install.sh` clean. A disabled check says why in the
  same comment.
