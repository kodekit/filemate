#!/bin/bash
# Tests the built app itself. Part 1 gives it one rule for each condition and action, drops files of
# many types, and compares the disk with what the app reports. Part 2 creates a rule by clicking and
# checks Dry Run and Run Now. Part 3 checks what happens with a folder that FileMate may not read.
# Reports all problems at the end.
set -uo pipefail
cd "$(dirname "$0")/.."

APP="$PWD/build/FileMate.app"
SHOTS="$PWD/build/screenshots"
BASE="$(mktemp -d)"; BASE="$(cd "$BASE" && pwd -P)"
UI="$BASE/ui"
PROBLEMS=()
PID=""
mkdir -p "$SHOTS"
trap '[[ -n "$PID" ]] && kill "$PID" 2>/dev/null; rm -rf "$BASE"' EXIT

problem() { echo "PROBLEM: $1"; PROBLEMS+=("$1"); screencapture -x "$SHOTS/problem-${#PROBLEMS[@]}.png"; }
expect() { # description, command…
    local text="$1"; shift
    if "$@"; then echo "ok: $text"; else problem "$text"; fi
}
launch() { # data directory, arguments…
    open -n "$APP" --args -DataDirectory "$@"; sleep 5
    PID="$(pgrep -nx FileMate)" || { echo "The app quit by itself."; exit 1; }
}
quit() { kill "$PID"; while kill -0 "$PID" 2>/dev/null; do sleep 0.2; done; PID=""; }
shot() { screencapture -x "$SHOTS/$1.png"; }
ui() { "$UI" "$@" || { problem "Could not $*"; "$UI" text > "$SHOTS/problem-${#PROBLEMS[@]}.txt" 2>&1; }; }
shows() { "$UI" text > "$BASE/text.txt" && grep -qF "$1" "$BASE/text.txt"; }
lacks() { shows "" && ! grep -qF "$1" "$BASE/text.txt"; }
showsLater() { for _ in $(seq 60); do shows "$1" && return 0; sleep 4; done; return 1; }
menu() { osascript -e "tell application \"System Events\" to tell process \"FileMate\" to click menu item \"$2\" of menu \"$1\" of menu bar 1" >/dev/null || problem "Could not choose $1 > $2"; }
key() { osascript -e "tell application \"System Events\" to key code $1"; sleep 1; } # 36 Return, 53 Escape
present() { [[ -e "$1" ]]; }
absent() { [[ ! -e "$1" ]]; }
appears() { for _ in $(seq 20); do [[ -e "$1" ]] && return 0; sleep 1; done; return 1; }

swiftc -swift-version 5 Scripts/ui.swift -o "$UI" || exit 1

# Part 1
WORLD="$BASE/World"
phase() {
    FILEMATE_ACCEPTANCE="$1" FILEMATE_BASE="$WORLD" swift test --skip-build --filter "AcceptanceTests/$1" > "$BASE/$1.txt" 2>&1 \
        && grep -q "Test run with 1 test" "$BASE/$1.txt" || { grep "✘" "$BASE/$1.txt" | cut -c1-600; problem "Phase $1 failed"; }
}
mkdir -p "$WORLD"
swift build --build-tests >/dev/null
phase prepare
launch "$WORLD/Data"; sleep 5
phase drop
LAST=""
for _ in $(seq 30); do
    sleep 5; NOW="$(sqlite3 "$WORLD/Data/filemate.sqlite" "SELECT COUNT(*) FROM activity")"
    [[ "$NOW" != 0 && "$NOW" == "$LAST" ]] && break; LAST="$NOW"
done
echo "The app reports $NOW steps for $(ls "$WORLD/Watch" | wc -l | tr -d ' ') rules."
shot all-rules
phase verify
quit
phase undo

# Part 2
WATCH="$BASE/Watch"; MOVE="$BASE/Move"; DB="$BASE/Own/filemate.sqlite"
mkdir -p "$WATCH" "$MOVE"
# Hosted Macs cannot open the system's folder panel, not even in TextEdit, so FolderPanelAnswer stands in for it.
launch "$BASE/Own" -FolderPanelAnswer "$WATCH"
menu File "Add Folder…"; sleep 2
expect "The folder is watched" shows "Watching 1 folder"
quit
launch "$BASE/Own" -FolderPanelAnswer "$MOVE"
menu File "New Rule"; sleep 1
ui click Conditions; sleep 1
ui choose Extension "File type"; sleep 1
ui choose Image Video; sleep 1; shot 1-condition
ui click Actions; sleep 1
ui click "Choose…"; sleep 1; shot 2-action
ui click General; sleep 1
ui click Save; sleep 1; shot 3-saved
expect "The rule was saved, switched off" [ "$(sqlite3 "$DB" "SELECT json_extract(CAST(body AS TEXT), '\$.isEnabled') FROM rules")" = 0 ]
for name in clip.mp4 movie.mov photo.jpg song.mp3 report.pdf archive.zip notes.txt; do echo "$name" > "$WATCH/$name"; done
sleep 8
expect "A rule that is off leaves files alone" present "$WATCH/clip.mp4"
menu Rule "Dry Run…"; sleep 2; shot 4-dry-run
expect "Dry Run finds 2 videos" shows "2 of 7 items"
sleep 6
expect "Dry Run moves nothing" present "$WATCH/clip.mp4"
key 53
menu Rule "Run Now…"; sleep 2; shot 5-run-now
expect "Run Now finds 2 videos" shows "2 of 7 items"
key 36; sleep 2; shot 6-run-now-finished
expect "Run Now reports 2 files" shows "2 completed, 0 skipped, 0 failed"
expect "Run Now moved the first video" present "$MOVE/clip.mp4"
expect "Run Now moved the second video" present "$MOVE/movie.mov"
expect "Run Now left the photo" present "$WATCH/photo.jpg"
key 53
ui click "Rule enabled"; sleep 2; shot 6b-switched-on
expect "The switch works at once" [ "$(sqlite3 "$DB" "SELECT json_extract(CAST(body AS TEXT), '\$.isEnabled') FROM rules")" = 1 ]
# What went wrong in 1.0.0: the rule is on, and Dry Run opens right after a file arrived.
echo new > "$WATCH/new.mp4"; sleep 1
menu Rule "Dry Run…"; sleep 9; shot 7-dry-run-rule-on
expect "Dry Run finds the new video" shows "1 of 6 items"
expect "Automation waits while Dry Run is open" present "$WATCH/new.mp4"
key 53
expect "Automation goes on afterwards" appears "$MOVE/new.mp4"
menu Rule "Dry Run…"; sleep 2; shot 8-dry-run-already-handled
expect "Dry Run says that the files were handled" shows "This rule already handled 3 files"
key 53
menu Rule "Run Now…"; sleep 2; shot 9-run-now-already-handled
expect "Run Now says that the files were handled" shows "This rule already handled 3 files"
key 53
quit

# Part 3
# macOS asks about Documents and similar folders only while System Integrity Protection is on, which
# hosted Macs do not have. A folder without read permission takes the same path through the app.
csrutil status
ACCESS="$BASE/Access"; LOCKED="$BASE/Protected"
mkdir -p "$LOCKED/Moved" "$ACCESS"
FILEMATE_BASE="$ACCESS" FILEMATE_ACCESS_FOLDER="$LOCKED" swift test --skip-build --filter createAccessData >/dev/null 2>&1
chmod 000 "$LOCKED"
launch "$ACCESS/Data" -FolderPanelAnswer "$LOCKED"; shot access-1-blocked
expect "The window says that access is missing" shows "macOS is blocking “Protected”"
chmod 755 "$LOCKED"
ui click "Allow Access…"; sleep 4; shot access-2-allowed
expect "The message is gone" lacks "macOS is blocking"
echo x > "$LOCKED/clip.mp4"
expect "The rule works after access was allowed" appears "$LOCKED/Moved/clip.mp4"
quit

mkdir -p "$BASE/Locked2"; chmod 000 "$BASE/Locked2"
launch "$BASE/Fresh" -FolderPanelAnswer "$BASE/Locked2"
menu File "Add Folder…"
# The icon service of hosted Macs does not answer, which holds up the first alert of every app for three minutes.
expect "Adding a folder that is blocked asks for access" showsLater "FileMate needs access to “Locked2”"
shot access-3-new-folder
chmod 755 "$BASE/Locked2"
ui click "Allow Access…"; sleep 4; shot access-4-allowed
expect "The new folder is watched" shows "Watching 1 folder"
expect "No message is left" lacks "macOS is blocking"
quit

echo
if [[ ${#PROBLEMS[@]} == 0 ]]; then echo "Acceptance test passed."; else printf 'Failed: %s\n' "${PROBLEMS[@]}"; exit 1; fi
