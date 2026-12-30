# For AI assistants

Codex reads this file by itself. Claude reads it through `CLAUDE.md`, which holds nothing of its own: write rules for both here.

Verso is a small companion for macOS 26 and later: a figure that floats at the edge of the screen and keeps tasks, reminders, ideas, voice notes, a notebook with the clipboard, and a watchlist. Native Swift (AppKit and SwiftUI), no packages from others. Read `README.md` for what it does.

## If somebody wants another character

This is the most common wish, and it needs no code.

1. Ask who it should be, if they haven't said.
2. Open `docs/characters.md`, take **the whole prompt** from there, put their character in place of `[CHARACTER]`, and give it to them in one block they can copy. Tell them to paste it into Gemini (or another image generator) and to type `1` for the first sheet.
3. Tell them how to use the result: save each picture under its word (`idle.png`, `speaking.png` …) in one folder named after the character, then drag that folder onto the figure. `idle` is the only one that is needed.
4. If you can see their files, check them: `swift run VersoCheck check <folder for previews> <sheets>`. It says what is wrong with a sheet and how to ask for a better one.

Pictures of characters stay in Verso’s data folder. Keep them out of this repository, whoever they belong to.

## Install, build, test

- `./build.sh install` builds the app and puts it into `~/Applications`, and `./build.sh uninstall` removes it. Apple's Command Line Tools are enough, or Xcode, 26 or later. With only the tools, calling `swift` yourself takes an `SDKROOT` first: see `CONTRIBUTING.md`.
- After a change to `build.sh`, run `Tests/build-test.sh`. It uses a folder of its own. Never try `install` or `uninstall` out on somebody's real home folder.
- `swift test` runs the unit tests. `swift run VersoCheck drive` walks through the real windows with throwaway data, and `drive <name>` through one part of them (names are in `Sources/VersoCheck/Drive.swift`).
- For a bug, write the check that fails first.

## How a change gets in

1. Look at `git status` first. Somebody else, or another assistant, may be at work in the same folder. Leave what isn't yours alone, or work in a clone of your own.
2. Make a branch from `main` and commit in small steps that each say what changed. Leave out lines that credit an assistant, such as `Co-Authored-By` or “Generated with”, in commits and in pull requests.
3. Run the unit tests, the journeys and, after a change to `build.sh`, its own test. A test that fails only under load still gets an explanation, not a shrug.
4. Have the change read by somebody who didn't write it, or by a fresh session that gets the request and the code but not your conclusions. `docs/reviewing.md` is the list. Prove every finding or refute it, and drop none in silence. A fix is new code and gets read again.
5. Push and open the pull request only when the person you work for has asked for it. Merge with a merge commit once GitHub is green. Never squash, and never rewrite what is on `main`.

GitHub is no place to try things out. When a run fails, find the cause here, look for everything else of the same kind, and push once. It builds with Xcode 26 on a slow Intel Mac without real graphics. So it only builds everything. For a new big version, when the second number in `Support/Info.plist` goes up (1.1.0, 1.2.0; small ones count up the third), it also runs `VersoLogicTests` and tries out `build.sh`. Everything else is up to you: before a push, run here the tests and journeys of what your change touches, and all of them before a big version. The storage and window tests and the journeys don't run there, because they were red or frozen for its slowness and not for a fault. Green on GitHub says nothing about them.

## What must stay untouched

- Never use somebody's real data to try something: not their Verso folder, Keychain, calendars, clipboard or another app's files. A test takes `Home(root:)` and a pasteboard with a name of its own.
- `VERSO_HOME` gives a build only its own folder and its own Keychain entries. Clipboard, calendars, sign-ins and assistants are still the real ones, so try those with `VersoCheck drive`. `VersoCheck gitlab`, `wispr`, `ask`, `threads` and `sessions` use the real ones too.
- A test opens nothing on somebody's screen: no page, no Finder, no app. Every way out goes through `Outside.swift`, which only the installed app unlocks. Never call `NSWorkspace.shared.open` and the like yourself. Run only what has just been built: after a failed build, the old program is still there.
- Don't show or log what is in there either. Counts, sizes and field names are enough to find a fault.
- Before you install over somebody's Verso, copy `verso.sqlite` and `Clipboard/clips.sqlite` with SQLite's backup, not with `cp`, and compare the number of rows afterwards. Encrypted ones (they begin with “Verso sealed”) can’t be opened from outside: quit Verso and copy the whole folder.
- Services such as GitLab, GitHub, Notion, Gmail and greytHR are only read. Verso never writes to them.
- Never cut `gh` short with a time limit. It may be renewing the sign-in, and then the person is signed out.

## Where things are

| | |
| --- | --- |
| `Sources/VersoCore` | Storage (SQLite), parsing, reminders, the watch engine. No interface, everything can be tested directly |
| `Sources/VersoUI` | The figure, the panel, the dialog, animations |
| `Sources/verso-cli` | The `verso` command |
| `Sources/VersoCheck` | Drives the windows and checks what happens. Also the tools for sheets |
| `Tests` | `VersoLogicTests` and `VersoStorageTests` need no window. `VersoIconTests` has everything that uses `VersoUI` |

- `CONTRIBUTING.md` says more about each folder, and `docs/architecture.md` has UML diagrams of the parts and the order of events. Change the diagram when you change the way.
- A setting is a property in `Preferences.swift`: saved in `didSet`, read with a default in `init`, no migration. Its row is in `Views/SettingsView.swift`, and the words that find it are in `SettingsList.swift`. `SettingsListTests` fails without them. The notebook keeps its own in `NotebookDesk.Options`, with rows in `Views/NotebookSettings.swift`.
- The clipboard has two faces: the window (`Windows/ClipWindow.swift`, `Views/ClipWindowView.swift`, journey `clipwindow`) and the page in the notebook (`Views/ClipboardView.swift`, journey `notebook`). Both use `NotebookDesk` and `Clips`.

## Rules of the house

- **Compact, on the sidelines, never distracting.** Verso floats over somebody's work. Nothing large, nothing that repeats, no animation over 3.4 seconds. Check every layout in the smallest window, 440 × 380.
- Every feature can be switched off (`Feature.swift`). Off means no tab, no shortcut and no work in the background, and its data stays.
- Nothing leaves the Mac unless the user has set it up. The one exception is `UpdateDesk`, which asks GitHub for the latest version and says nothing about anybody. Tokens live in the Keychain and never in the database, a log or an argument.
- What was typed is never lost: say so when something could not be saved, and keep the words where they are.
- When nothing happens, nothing runs. Animations are handed to Core Animation in one piece, and no timer ticks without a reason.
- What people have on disk has shipped. Never edit an old migration: add a new one at the end, and test it from the version before. `verso.sqlite` has its list in `Schema.swift`. The clipboard's `clips.sqlite` has its own steps and its own version limit in `ClipArchive.database` (`Clips.swift`).
- A folder can be encrypted (`Storage/Vault.swift` for the lock, `Storage/Sealed.swift` for the files). Whatever new thing you save there goes through `Sealed.pack` and `unpack`, and into `Vault.settle` for what is there already. Never treat a locked file as a damaged one.
- What was copied stays private: it never reaches a backup, a log, Ask or the phone unless somebody pinned it.
- No packages from others. Short comments that say why, in plain words.
- No `@Entry`, `#Preview`, `@Animatable` or other macros whose plug-in only comes with Xcode, or the Command Line Tools can't build it any more.
- It has to build with Xcode 26 too, whose Swift 6.3 is weaker than newer ones. Break up long expressions, and write out both closures of a `Binding`: `Binding(get: f, set: f)` crashes that compiler.
