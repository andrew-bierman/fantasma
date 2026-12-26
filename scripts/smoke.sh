#!/usr/bin/env bash
# The smoke cases (launch, typing, reopen toggle, focus loss, Cmd+W) are part of
# the GUI walkthrough. This name stays for existing callers.
set -euo pipefail
exec "$(dirname "${BASH_SOURCE[0]}")/e2e.sh" "$@"
