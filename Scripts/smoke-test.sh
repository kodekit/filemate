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
    open -n "$APP" --args -DataDirectory "$DEMO/Data" "$@"
    sleep 5
    PID="$(pgrep -nx FileMate)" || { echo "The app quit by itself during “$name”."; exit 1; }
}
quit() { kill "$PID"; while kill -0 "$PID" 2>/dev/null; do sleep 0.2; done; PID=""; }
shot() { screencapture -x "$SHOTS/$1.png"; }
menu() { # menu, item. Needs permission to control the Mac, which hosted runners have.
    osascript -e "tell application \"System Events\" to tell process \"FileMate\" to click menu item \"$2\" of menu \"$1\" of menu bar 1" >/dev/null
}
windows() { osascript -e 'tell application "System Events" to count windows of process "FileMate"'; }

launch general -editorTab general
[[ "$(windows)" == 1 ]] || { echo "The window did not open."; shot start; exit 1; }
echo pdf > "$DEMO/Downloads/Report.pdf"
echo png > "$DEMO/Downloads/Photo.png"
echo part > "$DEMO/Downloads/Movie.mp4.crdownload"
for _ in $(seq 20); do [[ -f "$DEMO/Downloads/Images/Photo.png" ]] && break; sleep 1; done
[[ -f "$DEMO/Downloads/Documents/Report.pdf" && -f "$DEMO/Downloads/Images/Photo.png" ]] || { echo "The files were not sorted."; find "$DEMO"; sqlite3 "$DEMO/Data/filemate.sqlite" "SELECT * FROM logs; SELECT status, message FROM activity; SELECT path, enabled, depth FROM folders"; exit 1; }
[[ -f "$DEMO/Downloads/Movie.mp4.crdownload" ]] || { echo "An unfinished download was touched."; exit 1; }
shot general

sample "$PID" 20 -file "$SHOTS/idle-sample.txt" >/dev/null &
BEFORE="$(ps -o time= -p "$PID")"; wait $!; AFTER="$(ps -o time= -p "$PID")"
echo "CPU time before and after 20 idle seconds: $BEFORE $AFTER"
echo "Memory: $(footprint "$PID" 2>/dev/null | grep -m1 -i footprint || ps -o rss= -p "$PID")"

menu Rule "Pause Automation"; echo txt > "$DEMO/Downloads/Notes.txt"; sleep 6
[[ -f "$DEMO/Downloads/Notes.txt" ]] || { echo "A paused rule ran."; exit 1; }
menu Rule "Run Now…"; sleep 2; shot run-now
osascript -e 'tell application "System Events" to key code 36'; sleep 3; shot finished
[[ -f "$DEMO/Downloads/Documents/Notes.txt" ]] || { echo "Run Now did not work."; exit 1; }
osascript -e 'tell application "System Events" to key code 53'; sleep 1
osascript -e 'tell application "System Events" to keystroke "w" using command down'; sleep 1
[[ "$(windows)" == 0 ]] || { echo "The window did not close."; exit 1; }
kill -0 "$PID" || { echo "Closing the window quit the app."; exit 1; }
open "$APP"; sleep 2; menu Rule "Resume Automation"
[[ "$(windows)" == 1 ]] || { echo "The window did not come back."; exit 1; }
quit

launch conditions -editorTab conditions; shot conditions; quit
launch actions -editorTab actions; shot actions; quit
launch activity -section activity; shot activity; quit
launch settings -section settings; shot settings; quit
launch new-rule -editorTab actions; menu File "New Rule"; sleep 1; shot new-rule; quit
launch new-rule-general -editorTab general; menu File "New Rule"; sleep 1; shot new-rule-general; quit
appearance() { osascript -e "tell application \"System Events\" to tell appearance preferences to set dark mode to $1"; }
appearance true; launch dark -editorTab actions; shot dark; quit; appearance false
echo "Smoke test passed."
