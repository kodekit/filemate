#!/bin/bash
S=build/screenshots; mkdir -p $S; B=$(mktemp -d); mkdir $B/Watch
open -n build/FileMate.app --args -DataDirectory $B/Data; sleep 6
M() { osascript -e "tell application \"System Events\" to tell process \"FileMate\" to click menu item \"$2\" of menu \"$1\" of menu bar 1"; }
M File "New Rule"; sleep 2
cat > /tmp/ax.swift <<'S'
import ApplicationServices
import AppKit
print("trusted", AXIsProcessTrusted())
let app = NSWorkspace.shared.runningApplications.first { $0.localizedName == "FileMate" }!
func get(_ e: AXUIElement, _ a: String) -> CFTypeRef? { var v: CFTypeRef?; return AXUIElementCopyAttributeValue(e, a as CFString, &v) == .success ? v : nil }
func walk(_ e: AXUIElement, _ d: Int) {
  let role = get(e, "AXRole") as? String ?? "?"
  var names: CFArray?; AXUIElementCopyAttributeNames(e, &names)
  var line = String(repeating: " ", count: d) + role
  if role != "AXWindow" { for n in (names as? [String] ?? []) { if let s = get(e, n) as? String, !s.isEmpty { line += " \(n)=\(s)" } else if let s = get(e, n) as? NSAttributedString { line += " \(n)~\(s.string)" } } }
  print(line)
  if d < 40 { for c in (get(e, "AXChildren") as? [AXUIElement]) ?? [] { walk(c, d + 1) } }
}
let root = AXUIElementCreateApplication(app.processIdentifier)
for w in (get(root, "AXWindows") as? [AXUIElement]) ?? [] { walk(w, 0) }
S
swiftc /tmp/ax.swift -o /tmp/ax && /tmp/ax
date; M File "Add Folder…"
for i in 5 20 40; do sleep $i; screencapture -x $S/panel-$i.png; ps ax | grep -i "[o]penAndSave"; osascript -e 'tell application "System Events" to tell process "FileMate" to return {count of windows, count of sheets of window 1}'; done
/tmp/ax | tail -80
log show --last 2m --predicate 'process == "FileMate" OR process CONTAINS "openAndSave"' --style compact | grep -iE "error|fail|panel|denied|timed" | cut -c1-300 | tail -40
pkill -x FileMate
open -a TextEdit; sleep 8; osascript -e 'tell application "System Events" to keystroke "o" using command down'; sleep 15; screencapture -x $S/textedit.png
pkill -x TextEdit
(osascript -e 'choose folder' & sleep 20; screencapture -x $S/osascript.png; pkill osascript)
true
