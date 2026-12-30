# Working on Verso

Swift, AppKit and SwiftUI, and no packages from others. You need what the [README](README.md#to-build-it-yourself) says for installing, nothing more.

## Build and test

```
./build.sh                    # the app, in build/
swift test                    # storage, parsing, dates, alerts, crashes, damaged files: a minute or two
swift run VersoCheck drive    # clicks and types through the real windows, with throwaway data: some minutes
Tests/build-test.sh           # build.sh itself, in a folder of its own
```

- You can go on working meanwhile. The windows of the tests can't be seen and never take the keyboard. The Keychain tests put a few entries called `verso-test-…` into yours and remove them again.
- `VERSO_HOME=/tmp/verso build/Verso.app/Contents/MacOS/Verso` runs your build next to the installed one, with data of its own. It leaves start at login alone. Only one Verso at a time works with a data folder.
- `./build.sh` also works with Apple's Command Line Tools alone. If you call `swift` yourself and have no Xcode, do this first:
  `export SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX26.sdk`
  From the SDK of macOS 27 on, `@State` is a macro, and the plug-in for SwiftUI's macros only comes with Xcode. That is also why `@Entry`, `#Preview` and `@Animatable` stay out of the sources.

`VersoCheck` can do more. Put `swift run` in front:

| | |
|---|---|
| `VersoCheck drive tasks` | One part of the walk. The names are in `Sources/VersoCheck/Drive.swift`, and `fluid` finds what stutters |
| `VersoCheck shots /tmp/verso dark tasks` | Pictures of pages. `VERSO_SIZE=440x380` in front for the smallest window. The one in the README is made of `reminders`, `pipeline` and `icon` |
| `VersoCheck check preview cat/*.png` | Whether sheets are good enough, and what to ask the image generator for |
| `VersoCheck sheet cat.png done /tmp` | What a sheet turns into. `moves out.png done.png` shows it from moment to moment, drawing and body together |
| `VersoCheck prompts > Support/animation-prompts.md` | After a change to the occasions in `Pose.swift` |
| `VersoCheck appicon .build/Logo.iconset && iconutil -c icns .build/Logo.iconset -o Support/AppIcon.icns` | After a change to the logo in `AppIconArt.swift` |

For pictures of the notebook, set `VERSO_PAGES` to an existing folder and run `swift run VersoCheck drive notebook`. It uses a private pasteboard and takes pictures at both panel widths, in light and dark. Always give clipboard tests a unique named pasteboard.

Verso runs a second copy of itself with `--draw-between` to let VideoToolbox draw the pictures between frames. The helper leaves them in `Home.ready` for next time, so a move never waits for it.

## Make a disk image

Run `./build.sh dmg`. Share `build/Verso-1.1.0.dmg` and the [three steps for opening it](README.md#download). The app and command run on both Apple silicon and Intel. The build number is the commit count, or 1 without Git. It only has the spider, whatever characters and colours you keep yourself. It leaves your normal build and installed app alone.

Then publish it under the number that the app itself has, `CFBundleShortVersionString` in `Support/Info.plist`. With another one, people would be told about it again and again. Copy `Support/Release.md` to `build/notes.md`. It says how to open and update Verso. Write what is new on top:

```sh
number=$(plutil -extract CFBundleShortVersionString raw Support/Info.plist)
gh release create "v$number" "build/Verso-$number.dmg" --title "Verso $number" --notes-file build/notes.md --target main --latest
```

Versions have three numbers, such as 1.1.0. There are two kinds:

- **Big and stable** counts up the second number and starts the third again: 1.2.0, with `--latest`. Change the file name in the README as well, which links to it. Every Verso from 1.1.0 on tells people about it. Only for what has been in use for a while.
- **Small** counts up the third: 1.1.1, with `--prerelease` instead. Nobody is told, and the README stays with the stable one.

A fix that everybody needs can be a small number and stable: use `--latest` for it. A release without a `.dmg` isn’t mentioned to anybody.

The Finder layout and background are ready to copy in `Support/Disk/`. To change them, follow the first lines of `layout.py` and `paper.swift`. Commit the new `Layout` and `Paper.tiff` with the scripts.

## Where things are

| | |
|---|---|
| `Sources/VersoCore` | Storage (SQLite), parsing, reminders, the watch engine, voice files. No interface |
| `Sources/VersoUI` | The figure, the windows, themes, animations |
| `Sources/verso-cli` | The `verso` command |
| `Sources/VersoCheck` | Walks through the app, takes pictures, checks sheets |

[How Verso works](docs/architecture.md) has UML diagrams of the parts and of what happens in which order. Within each target, start with the feature you’re changing.

- In `VersoCore`, `Storage` owns migrations and transactions. `Watches` handles scheduling, checking and incoming events. `Integrations` contains adapters for individual services. `Planning` covers dates, reminders and text entry.
- In `VersoUI`, start at `Controller` for window coordination or `AppModel` for commands from the views. For characters, start at `Characters/Wardrobe.swift` for imports, outfits and which animation plays, and at `Characters/IconWindow.swift` for the floating figure itself. `Animation` handles stance, motion and playback. `Notifications` contains the speech bubble, placement and dismissal effects. The service desks live in `Desks`.
- In `VersoCheck`, `Drive.swift` lists the journeys. The longer ones are in `Journeys`. The command-line tools for sheets and visual checks are in `Tools`.

The source folders belong to existing SwiftPM targets. No separate file list is needed.

## Add a character

It takes no code. [Here’s how to make your own](docs/characters.md). Keep the pictures in Verso’s data folder and out of this repository.

Characters from films, comics and games belong to their owners. Their pictures, names and colours stay out of Git, the releases and the disk image. Colours travel in a `character.json` beside the pictures. `Support/Characters.json` is for the built-in spider only. For characters of your own without such a file, `Support/Characters.private.json` in the same form goes into your builds, but never into Git or the disk image.

## The rules of the house

- **Small and quiet.** Verso floats over somebody's work. Nothing large, nothing that repeats, no animation over 3.4 seconds. Look at every page in the smallest window, 440 × 380.
- **What somebody typed is never lost.** If it can't be saved, say so, and leave the words where they are.
- **Nothing leaves the Mac** unless the person has set it up. The one exception asks GitHub for the latest version, and says nothing about anybody. Tokens live in the Keychain, and never in the database, a log, an argument or an error. The one other place is a backup, which is encrypted as a whole.
- **When nothing happens, nothing runs.** Animations go to Core Animation in one piece. A timer needs a good reason.
- **Say what to do**, not whose fault it is. Short, friendly and concrete.
- **Few types, no layers for their own sake.** A comment says why, in plain words.
- **No packages from others.**

## Before you send something

Run `swift test` and `swift run VersoCheck drive`, and hold your change against [the review list](docs/reviewing.md). Leave the display on and unlocked meanwhile: nothing moves on one that sleeps, and no window hears of the pointer behind the lock screen. For a bug, write the check that fails first. A test never needs a permission, the network or somebody's real data: use a stand-in, and names you made up, in pictures too. GitHub builds everything and runs only the logic tests and the one for `build.sh`. Run all of them (`swift test`) yourself before a merge. Say what you tried and what you couldn't. Whatever you send is under the [MIT licence](LICENSE), like everything else here.
