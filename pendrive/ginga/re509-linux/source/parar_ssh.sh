#!/bin/sh
R=${R:-/tmp/re509ssh}
for f in "$R/pid" "$R/pid.shell"; do [ -f "$f" ] && kill "$(cat "$f")" 2>/dev/null; done
rm -f "$R/pid" "$R/pid.shell"
echo "PARADO"
