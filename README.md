# FileMate

A small native Mac app that keeps folders in order. Choose a folder, say which files you mean, and say what should happen to them.

Requires macOS 26 (Tahoe). Built for Intel Macs. No account, no network connections, no third-party code.

## Features

**Folders and triggers**
- Watch any folder, with as many rules as you like. Drop a folder on the sidebar to add it.
- Run when files are added, when they are modified, on a schedule, or by hand with Run Now.
- Optionally include subfolders.
- Files that arrive while FileMate is closed or paused are handled when it is back.

**Conditions** (match all or any)
- Name (including patterns such as `*.tmp`), extension, file type, size, file or folder, Finder tags
- Date added, created or modified
- The website a file was downloaded from

**Actions** (any number, in order)
- Move, copy, rename, add or remove Finder tags, compress to ZIP, move to Trash
- Names and subfolders from tokens: `{name}` `{ext}` `{type}` `{date}` `{year}` `{month}` `{day}` `{time}`, using today's date or the file's own

**Safety**
- Dry Run shows every match, why a file did not match, the final name and place, and conflicts. It works before a rule is saved.
- New rules start switched off. While Dry Run or Run Now is open, automation waits for that folder, so the list stays true.
- FileMate asks for access when macOS protects a folder, and says so when access is missing.
- Undo for every kind of action. It refuses when files were changed since.
- Nothing is overwritten and nothing is deleted. "Replace" puts the old file in the Trash.
- Unfinished downloads and files that are still being written are left alone until they are complete.
- Rules cannot loop, also not across several folders.
- A new folder's existing files are not touched until you say so.
- System folders cannot be watched. Symbolic links are never followed.

**Everyday use**
- Menu bar control, launch at login, notifications, light and dark appearance
- Searchable activity with retry, and logs, kept for as long as you choose
- Example rules, import and export as JSON. Imported rules start switched off.

## Build

```sh
Scripts/build-app.sh     # build/FileMate.app and a disk image
swift test               # all tests
Scripts/smoke-test.sh    # starts the built app with sample data and checks it
Scripts/acceptance-test.sh   # every condition and action through the built app, then its windows
```

Xcode 26 or its command line tools are enough. To add an icon, save it as `Resources/AppIcon.icns` and build again.

The disk image is signed locally, not notarized by Apple. macOS therefore blocks the first start: open System Settings > Privacy & Security and choose Open Anyway. With a Developer ID, set `SIGN_IDENTITY` when building, then notarize.

## How it is built

| Part | Purpose |
| --- | --- |
| `FileMateCore/Model` | Folders, rules, conditions, actions, activity |
| `FileMateCore/Rules` | Matching, name patterns, validation, examples, import and export |
| `FileMateCore/Files` | Reading items, safe moves and copies, tags, macOS services |
| `FileMateCore/Engine` | Watching, processing, dry run, undo |
| `FileMateCore/Storage` | SQLite |
| `FileMate` | SwiftUI interface |

`FileMateCore` has no interface code and also builds on Linux, so most tests need no Mac.

To add a condition, extend `ConditionAttribute` and `ConditionEvaluator.test`. To add an action, extend `ActionType`, `ActionExecutor`, `DryRunner` and `UndoService`. The compiler points out every place that is missing. For a database change, add a step in `Store.migrate`.

Data is stored in `~/Library/Application Support/FileMate`.

## References

- [File System Events](https://developer.apple.com/documentation/coreservices/file_system_events)
- [`FileManager.trashItem`](https://developer.apple.com/documentation/foundation/filemanager/trashitem(at:resultingitemurl:))
- [`URLResourceKey.tagNamesKey`](https://developer.apple.com/documentation/foundation/urlresourcekey/tagnameskey)
- [`SMAppService`](https://developer.apple.com/documentation/servicemanagement/smappservice)
- [SQLite](https://www.sqlite.org/docs.html)
- `man renamex_np`, `man ditto`, `man getxattr`
