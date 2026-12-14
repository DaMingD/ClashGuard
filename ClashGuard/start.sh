#!/bin/sh
# ClashGuard — start the read-only dashboard in the foreground.
# Open http://127.0.0.1:8787 in a browser. Ctrl-C stops it.
cd "$(dirname "$0")" || exit 1
if [ -n "${CLASHGUARD_PYTHON:-}" ]; then
    python=$CLASHGUARD_PYTHON
else
    python=python3
fi
if ! "$python" -c 'import sys; sys.exit(sys.version_info < (3, 9))'; then
    printf '%s\n' 'ClashGuard needs Python 3.9 or later. Set CLASHGUARD_PYTHON to its executable path.' >&2
    exit 1
fi
exec "$python" -B server.py
