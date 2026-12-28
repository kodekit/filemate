#!/bin/bash
S=$PWD/build/screenshots; mkdir -p $S; B=$(mktemp -d); B=$(cd $B && pwd -P); swiftc -swift-version 5 Scripts/ui.swift -o $B/ui
M() { osascript -e "tell application \"System Events\" to tell process \"FileMate\" to click menu item \"$2\" of menu \"$1\" of menu bar 1"; }
try() { # name folder
  open -n build/FileMate.app --args -DataDirectory $B/$1 -FolderPanelAnswer "$2"; sleep 6; P=$(pgrep -nx FileMate)
  date; M File "Add Folder…"; sleep 4
  sample $P 3 -file $S/$1-sample.txt >/dev/null
  for i in $(seq 20); do sleep 4; L=$($B/ui text | wc -l); date; echo "$1 lines $L"; [ $L -gt 5 ] && break; done
  $B/ui text | grep -i "sheet\|access\|macOS\|OK"; screencapture -x $S/$1.png; kill $P; sleep 1
}
try message /System
mkdir $B/L; chmod 000 $B/L; try blocked $B/L
