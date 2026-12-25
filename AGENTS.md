# For AI assistants

Verso is a small companion for macOS 26 and later: a figure that floats at the edge of the screen and keeps tasks, reminders, ideas, voice notes and a watchlist. Native Swift (AppKit and SwiftUI), no packages from others. Read `README.md` for what it does.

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
- Asked to review a change, or done with one of your own: go through `docs/reviewing.md`.

## Where things are

| | |
| --- | --- |
| `Sources/VersoCore` | Storage (SQLite), parsing, reminders, the watch engine. No interface, everything can be tested directly |
| `Sources/VersoUI` | The figure, the panel, the dialog, animations |
| `Sources/verso-cli` | The `verso` command |
| `Sources/VersoCheck` | Drives the windows and checks what happens. Also the tools for sheets |

## Rules of the house

- **Compact, on the sidelines, never distracting.** Verso floats over somebody's work. Nothing large, nothing that repeats, no animation over 3.4 seconds. Check every layout in the smallest window, 440 × 380.
- Nothing leaves the Mac unless the user has set it up. Tokens live in the Keychain and never in the database, a log or an argument.
- What was typed is never lost: say so when something could not be saved, and keep the words where they are.
- When nothing happens, nothing runs. Animations are handed to Core Animation in one piece, and no timer ticks without a reason.
- No packages from others. Short comments that say why, in plain words.
- No `@Entry`, `#Preview`, `@Animatable` or other macros whose plug-in only comes with Xcode, or the Command Line Tools can't build it any more.
