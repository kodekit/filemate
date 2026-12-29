# FileMate: working notes

Native Swift app that sorts files by rules, for macOS 26 (Tahoe) on Intel. Hazel is the main inspiration, then Forel, but neither is copied. It should stay minimal, light, fast, private and safe. README.md covers features, build commands, code layout, how to add conditions and actions, and references. This file holds what the code does not show.

## Status (29 December 2026)

- Current version: 1.1.0. This branch, `handover`, holds its full code with the latest version of this file. Start new work from here, on a new `v<version>` branch.
- `v1.1.0` has the same code. `v1.0.0` has the old 1.0.0 without this file, and GitHub still opens it by default, so check the branch after cloning.
- 1.1.0 answers the owner's feedback on 1.0.0. **The owner has not yet confirmed it on their own Mac.** All automated tests passed on a hosted Intel Mac with macOS 26.7.3.
- Never tested on a real Mac: the system's folder panel and permission question in 1.1.0 (Add Folder, Allow Access), launch at login, notifications, dragging folders in, unplugging a disk. Start there.
- The app is not notarized, so the first start needs System Settings > Privacy & Security > Open Anyway. Each build is signed locally, so macOS may ask for folder access again after an update.
- Known flaw: on the hosted Mac, the strip at the top of the sidebar has a slightly different shade.
- Left out on purpose to stay minimal: searching inside documents (OCR), scripts, app cleanup.

## The owner's rules

- Work and test locally first, then push. One new `v<version>` branch per version. No pull requests.
- Do not design an app icon. The owner supplies `Resources/AppIcon.icns`; until then the icon is blank.
- Target macOS 26 on Intel. Do not test older hardware or systems unless asked.
- Keep paid Mac runs few, and avoid other unneeded cost.
- Clean code with proper references, open to later upgrades.
- The interface follows the owner's mockup. Show a design before changing it. Say "file type", never "file kind". Tabs are rectangular, like the other controls. The sidebar says "Logs", as in the owner's specification.
- Test every condition and action through the real app, with a watched folder of mixed files and a separate destination. 1.0.0 was tested mostly in the engine, and that missed a real problem.
- Show screenshots of the app running on a Mac with each version.

## Building and testing

- `FileMateCore` builds and tests on Linux with a Swift 6.2 or later toolchain and the SQLite headers (`libsqlite3-dev`). `swift test` there runs everything except the Mac parts. The `FileMate` target only compiles on a Mac; `swiftc -frontend -parse Sources/FileMate/*.swift` at least checks its syntax elsewhere.
- `.github/workflows/build.yml` runs on a push to a `v*` branch that touches the paths it lists. Documentation does not start it. A run takes 10 to 20 minutes on `macos-26-intel`: build, `swift test`, smoke test, acceptance test. The artifact holds the disk image and screenshots for 7 days.
- `Scripts/acceptance-test.sh` gives the built app 57 rules that cover every condition and action, and compares the disk with what the app reports. Then it creates a rule by clicking and checks Dry Run, Run Now and blocked folders. Add new conditions and actions to `Tests/FileMateCoreTests/AcceptanceCases.swift`, with expected names written by hand.
- `Scripts/ui.swift` drives the window through the accessibility interface. AppleScript cannot see the names of SwiftUI's text buttons.
- For version bumps, change `VERSION`.

Launch arguments for tests: `-DataDirectory <path>` uses separate data, `-FolderPanelAnswer <path>` replaces the folder panel, `-section activity|logs|settings` and `-editorTab general|conditions|actions` choose what is shown.

Limits of hosted Macs, which are not FileMate bugs:
- The system's folder panel does not open, not even in TextEdit.
- The first alert of each app can take three to nine minutes, because the icon service does not answer.
- macOS never asks for folder permission, because System Integrity Protection is off. The test uses a folder without read permission instead.

## Behaviour to keep

- New rules start switched off. In 1.0.0 they were on at once and moved files before Dry Run looked, which then showed 0.
- While Dry Run or Run Now is open, automation waits for that folder (`AutomationEngine.hold` and `release`).
- The switch in the editor takes effect at once. Turning on a changed rule also saves it.
- A scheduled run that skips a file because it just changed comes back after a few seconds, not after a whole interval.
- Files that are in a folder when it is added are recorded but not touched, except by a schedule or Run Now.
- Nothing is overwritten silently or deleted permanently, and there is no network code. The smoke test checks for networking.
- Rules from 1.0.0 must keep working. The name token `{kind}` is still read as `{type}`.
- Database steps in `Store.migrate` are never edited, only added.
