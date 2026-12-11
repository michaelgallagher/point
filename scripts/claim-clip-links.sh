#!/bin/zsh
# Makes build/Point.app the app that opens point:// links (the clipper's), by registering it
# and unregistering every other copy of Point that macOS knows claims them: old debug builds,
# test builds, scratch copies. They all have the same version, so macOS can't tell which to pick.
# build-mac.sh runs this after each build; run it on its own if clipping opens the wrong app.
set -euo pipefail
cd "$(dirname "$0")/.."

lsregister=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
app="$PWD/build/Point.app"
[[ -d $app ]] || { echo "No $app: run scripts/build-mac.sh first." >&2; exit 1; }

# Every app record whose bundle ID is Point's (or a test build's) and that claims point:.
others=("${(@f)$("$lsregister" -dump | awk '
    /^-{20,}/ { path = ""; id = ""; next }
    /^path:/ { sub(/^path: +/, ""); sub(/ \(0x[0-9a-f]+\)$/, ""); path = $0 }
    /^identifier:/ { id = $2 }
    /^claimed schemes:/ && /[ ,]point:/ && (id ~ /^org\.mikegallagher\.point/ || id ~ /^org\.point\./) { print path }
' | sort -u)}")

for other in $others; do
    [[ -n $other && $other != $app ]] || continue
    "$lsregister" -u "$other" 2>/dev/null || true
    echo "Unregistered $other"
done

"$lsregister" -f "$app"
echo "point:// links now open $app"
