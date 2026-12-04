#!/bin/bash
# ClashGuard — start the read-only dashboard in the foreground.
# Open http://127.0.0.1:8787 in a browser. Ctrl-C stops it.
cd "$(dirname "$0")" || exit 1
exec /usr/bin/python3 server.py
