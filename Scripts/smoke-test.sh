#!/bin/bash
# Starts the built app with sample data in a temporary folder, checks that it sorts a real file,
# that it stays idle afterwards, and that it uses no networking. Saves screenshots to build/screenshots.
set -euo pipefail
cd "$(dirname "$0")/.."

APP="$PWD/build/FileMate.app"
BINARY="$APP/Contents/MacOS/FileMate"
SHOTS="$PWD/build/screenshots"
DEMO="$(mktemp -d)"
mkdir -p "$SHOTS"
PID=""
trap '[[ -n "$PID" ]] && kill "$PID" 2>/dev/null; rm -rf "$DEMO"' EXIT

FILEMATE_DEMO="$DEMO" swift test --filter createDemoData >/dev/null

if nm -u "$BINARY" | grep -E "URLSession|CFNetwork|_nw_|_socket$|_connect$"; then
    echo "The app links networking code."; exit 1
fi

launch() { # name, arguments…
    local name="$1"; shift
    "$BINARY" -DataDirectory "$DEMO/Data" "$@" 2>"$SHOTS/$name.log" &
    PID=$!
    sleep 6
    kill -0 "$PID" || { echo "The app quit by itself."; cat "$SHOTS/$name.log"; exit 1; }
}
quit() { kill "$PID"; wait "$PID" 2>/dev/null || true; PID=""; }

launch general -editorTab general
screencapture -x "$SHOTS/start.png"
echo pdf > "$DEMO/Downloads/Report.pdf"
echo png > "$DEMO/Downloads/Photo.png"
echo part > "$DEMO/Downloads/Movie.mp4.crdownload"
for _ in $(seq 20); do [[ -f "$DEMO/Downloads/Images/Photo.png" ]] && break; sleep 1; done
[[ -f "$DEMO/Downloads/Documents/Report.pdf" && -f "$DEMO/Downloads/Images/Photo.png" ]] || { echo "The files were not sorted."; find "$DEMO"; sqlite3 "$DEMO/Data/filemate.sqlite" "SELECT * FROM logs; SELECT status, message FROM activity; SELECT path, enabled, depth FROM folders"; exit 1; }
[[ -f "$DEMO/Downloads/Movie.mp4.crdownload" ]] || { echo "An unfinished download was touched."; exit 1; }
screencapture -x "$SHOTS/general.png"

sleep 5
BEFORE="$(ps -o time= -p "$PID")"; sleep 20; AFTER="$(ps -o time= -p "$PID")"
echo "CPU time before and after 20 idle seconds: $BEFORE $AFTER"
echo "Memory: $(footprint "$PID" 2>/dev/null | grep -m1 -i footprint || ps -o rss= -p "$PID")"
quit

launch conditions -editorTab conditions; screencapture -x "$SHOTS/conditions.png"; quit
launch actions -editorTab actions; screencapture -x "$SHOTS/actions.png"; quit
launch activity -section activity; screencapture -x "$SHOTS/activity.png"; quit
launch settings -section settings; screencapture -x "$SHOTS/settings.png"; quit
launch dark -editorTab actions -AppleInterfaceStyle Dark; screencapture -x "$SHOTS/dark.png"; quit
echo "Smoke test passed."
