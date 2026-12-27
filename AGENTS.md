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
- Run both before you call something done. For a bug, write the check that fails first.

## How a change gets in

1. Look at `git status` first. Somebody else, or another assistant, may be at work in the same folder. Leave what isn't yours alone, or work in a clone of your own.
2. Make a branch from `main` and commit in small steps that each say what changed. Leave out lines that credit an assistant, such as `Co-Authored-By` or “Generated with”, in commits and in pull requests.
3. Run the unit tests, the journeys and, after a change to `build.sh`, its own test. A test that fails only under load still gets an explanation, not a shrug.
4. Have the change read by somebody who didn't write it, or by a fresh session that gets the request and the code but not your conclusions. `docs/reviewing.md` is the list. Prove every finding or refute it, and drop none in silence. A fix is new code and gets read again.
5. Push and open the pull request only when the owner has asked for it. Merge with a merge commit once GitHub is green. Never squash, and never rewrite what is on `main`.

GitHub is no place to try things out. When a run fails, find the cause here, look for everything else of the same kind, and push once. It builds with Xcode 26 on a slow Intel Mac without real graphics. So it runs only the tests that don't draw or play a mail server, with more time (`VERSO_SLOW`). The others are yours to run before a merge: `swift test`.

## What must stay untouched

- Never use somebody's real data to try something: not their Verso folder, Keychain, calendars, clipboard or another app's files. `VERSO_HOME` gives a build its own folder, `Home(root:)` a test, and a clipboard test takes a pasteboard with a name of its own.
- Don't show or log what is in there either. Counts, sizes and field names are enough to find a fault.
- Before you install over somebody's Verso, copy `verso.sqlite` and `Clipboard/clips.sqlite` with SQLite's backup, not with `cp`, and compare the number of rows afterwards.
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

`CONTRIBUTING.md` says more about each folder.

## Rules of the house

- **Compact, on the sidelines, never distracting.** Verso floats over somebody's work. Nothing large, nothing that repeats, no animation over 3.4 seconds. Check every layout in the smallest window, 440 × 380.
- Every feature can be switched off (`Feature.swift`). Off means no tab, no shortcut and no work in the background, and its data stays.
- Nothing leaves the Mac unless the user has set it up. Tokens live in the Keychain and never in the database, a log or an argument.
- What was typed is never lost: say so when something could not be saved, and keep the words where they are.
- When nothing happens, nothing runs. Animations are handed to Core Animation in one piece, and no timer ticks without a reason.
- What people have on disk has shipped. Change a database only with a new migration at the end, and test it from the version before. Never edit an old one.
- What was copied stays private: it never reaches a backup, a log, Ask or the phone unless somebody pinned it.
- No packages from others. Short comments that say why, in plain words.
- No `@Entry`, `#Preview`, `@Animatable` or other macros whose plug-in only comes with Xcode, or the Command Line Tools can't build it any more.
- It has to build with Xcode 26 too, whose Swift 6.3 is weaker than newer ones. Break up long expressions, and write out both closures of a `Binding`: `Binding(get: f, set: f)` crashes that compiler.
