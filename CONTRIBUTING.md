# Working on Verso

Swift, AppKit and SwiftUI, and no packages from others. You need what the [README](README.md#install) says for installing, nothing more.

## Build and test

```
./build.sh                    # the app, in build/
swift test                    # storage, parsing, dates, alerts, crashes, damaged files: a minute or two
swift run VersoCheck drive    # clicks and types through the real windows, with throwaway data: some minutes
Tests/build-test.sh           # build.sh itself, in a folder of its own
```

- You can go on working meanwhile. The windows of the tests can't be seen and never take the keyboard. The Keychain tests put a few entries called `verso-test-…` into yours and remove them again.
- `VERSO_HOME=/tmp/verso build/Verso.app/Contents/MacOS/Verso` runs your build next to the installed one, with data of its own. If Verso starts at login, open the installed one again afterwards: macOS starts whichever ran last.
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

Verso runs a second copy of itself with `--draw-between` to let VideoToolbox draw the pictures between frames. The helper leaves them in `Home.ready` for next time, so a move never waits for it.

## Where things are

| | |
|---|---|
| `Sources/VersoCore` | Storage (SQLite), parsing, reminders, the watch engine, voice files. No interface |
| `Sources/VersoUI` | The figure, the windows, themes, animations |
| `Sources/verso-cli` | The `verso` command |
| `Sources/VersoCheck` | Walks through the app, takes pictures, checks sheets |

## Add a character

**For your own screen** it takes no code: [docs/characters.md](docs/characters.md).

**For everybody** the pictures have to be free to pass on: your own, or in the public domain. Nobody from a film or a game. One character is one picture in `Support/Characters`, 1728 × 1280 with nine columns and five rows of poses, in the order that `poses` in `Sources/VersoUI/Cast.swift` lists. Add its name to `Cast` in the same file, and where it is from to `Support/Characters/License.txt`. Then look at every occasion with `swift run VersoCheck cast out.png <name>`, and run `swift run VersoCheck drive characters`.

## The rules of the house

- **Small and quiet.** Verso floats over somebody's work. Nothing large, nothing that repeats, no animation over 3.4 seconds. Look at every page in the smallest window, 440 × 380.
- **What somebody typed is never lost.** If it can't be saved, say so, and leave the words where they are.
- **Nothing leaves the Mac** unless the person has set it up. Tokens live in the Keychain, and never in the database, a log, an argument or an error.
- **When nothing happens, nothing runs.** Animations go to Core Animation in one piece. A timer needs a good reason.
- **Say what to do**, not whose fault it is. Short, friendly and concrete.
- **Few types, no layers for their own sake.** A comment says why, in plain words.
- **No packages from others.**

## Before you send something

Run `swift test` and `swift run VersoCheck drive`. For a bug, write the check that fails first. A test never needs a permission, the network or somebody's real data: use a stand-in, and names you made up, in pictures too. Say what you tried and what you couldn't. Whatever you send is under the [MIT licence](LICENSE), like everything else here.
