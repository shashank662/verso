# Verso

A little companion that floats on your Mac's screen and keeps your ideas, tasks, reminders and watchlist one click away.

Native Swift, only what ships with macOS, no accounts, no servers. Everything stays on your Mac, unless you want to hear from it [on your iPhone](#on-your-iphone).

## Install

```
./build.sh install
```

Needs macOS 26 or later and Xcode. The app goes to `~/Applications/Verso.app`. Run the same command to update; your data and permissions stay.

## Use

| Do this | To |
|---|---|
| Click the icon | Open or close Verso |
| Drag the icon | Put it anywhere, on any display |
| Throw the icon | Let it glide there by itself. Catch it whenever you like |
| Right-click the icon | See everything else, including "Back to the corner" and "Hide for an hour" |
| Drop a picture on the icon | Change how it looks (GIF, WebP, APNG, HEIC, PNG, JPEG, SVG, PDF) |
| Drop text or a link on the icon | Save it as an idea |
| `⌃⌥⌘N` | Write something down from any app. Tab switches between idea, task and reminder |
| `⌃⌥⌘V` | Start or stop a voice note |
| `⌃⌥⌘C` | Open or close Verso |
| `⌘F` in Verso | Search everything |
| `⌘1` to `⌘5` in Verso | Switch tabs |

### Typing is enough

- `call mom tomorrow at 6 #family`
- `standup every weekday at 10:30am`
- `Fix login !high #auth by friday`
- `bug: crash on launch`

What was understood shows under the field before you save.

### Done is forever

Ticking something off moves it to **Done**, which is never cleaned up. Deleting an idea, task, reminder or watch can be undone right away.

### Verso tells you

Alerts and reminders are said by the character itself, in a speech bubble over its head. It moves as if it were talking, and never makes more noise than a short sound, which you can switch off. A bubble stays until you answer it, also through a restart. Good news leaves by itself after a while, but only if somebody was at the Mac to read it. If you would rather have macOS notifications, choose them in Settings.

### On your iPhone

macOS can't pass on what an app on the Mac has to say, so this goes through the app [Pushover](https://pushover.net), which is free for 30 days and costs about $5 once after that. Settings, iPhone leads you there in four steps.

- Alerts and reminders are sent when you are away: the Mac is locked, its display is off, or nobody has touched it for two minutes. What you have answered, read or closed by then stays on the Mac. If you choose "Always", everything is sent at once.
- Each of them goes to the iPhone once. More than three that are waiting become one message.
- Title, text and link are encrypted on your Mac, with a key that only your Mac and your iPhone have. Pushover sees whom a message is for, when it happened and roughly how long it is, but not what it says. What can't be encrypted isn't sent.
- Nothing can be sent while the Mac sleeps. What is waiting goes right before that, and what comes due in the meantime follows once it is awake.

Your codes for Pushover and the key are kept in the login Keychain, like the tokens of the watchlist.

### Before you leave

On weekdays at 7 pm Verso asks whether you are logging out and lists what is still open, ready to tick. It says nothing when everything is closed out, or while the Mac is asleep or locked. Time and switch are in Settings.

## Make it yours

**Icon.** Drop any picture or animation on the icon. In Settings you can take its background away, cut it to a circle, or give it a cartoon finish.

**Resting.** An idle sheet dropped on the icon becomes a figure that breathes: the chest fills, shoulders and head rise, the feet stay put. It blinks and shifts its weight now and then.

**Animations.** Every occasion can have its own: a big task added, a bug fixed, a reminder ringing, each kind of watch, and so on. Settings, Animations has a slot for each. Drop one of these on it:

- a GIF, WebP, APNG or still picture, or
- a sprite sheet on plain green, blue or magenta, the kind an image generator can draw. Verso finds the grid, removes the backdrop and any lines between the cells, evens out small wobbles, and keeps the figure the same size in every animation.

"Copy one prompt for all of them" gives you the text for Gemini or another generator. The same text is in [Support/animation-prompts.md](Support/animation-prompts.md). Slots are optional: without an animation, the icon makes a small hop.

**Theme.** Tokyo Night to start with, or Catppuccin, Rosé Pine, Flexoki, Kanagawa, Everforest and Verso's own, each light and dark.

**Glass.** Windows follow the Liquid Glass slider in System Settings, Appearance, also while they are open. Or set your own opacity. It changes what is behind the words, never the colours of the theme.

## Watchlist

Prices, sites going down, web page changes, a value in a JSON response, RSS and Atom feeds, your GitLab pipelines, the notes of your meetings in Wispr Flow, the output of a command, and files or folders. Each watch has a Test button that shows what it sees right now.

- An outage needs two failed checks in a row, and Verso first makes sure it isn't your own connection.
- A price hovering at your limit alerts once, not on every check.
- A watch that can't be read says so once and keeps the last good value.
- More than six alerts an hour from one watch are listed quietly.

### GitLab

Verso tells you when a pipeline of yours passes or fails, with the branch, the time it took and the jobs that failed, and when somebody asks for your review, mentions you or assigns you something. It looks every two minutes, and every minute while something is running.

If you use GitLab's command line tool, `verso connect gitlab` takes over its sign-in. Otherwise add GitLab under Watch with a token of your own: `read_api` is enough, since Verso only ever reads.

Tokens for private addresses are kept in the login Keychain, through macOS's own `security` command, so an update never makes macOS ask for your password. The price: other programs you run could ask that command for them too, as with the copy `glab` keeps.

Prices come from Yahoo Finance's public feed, which is unofficial: if it ever changes, price watches will say they can't be checked, and everything else carries on.

### Wispr Flow

If you use Wispr Flow for your meetings, `verso connect wispr` (or Wispr Flow under Watch) makes Verso tell you when the notes of a meeting are ready: what it was about, and which next steps are yours. One click puts those on your board. Those of others, or where it isn't clear whose they are, can be added one by one.

The notes are read from Wispr Flow's own database on this Mac. Nothing is sent anywhere, there is nothing to sign in to, and Verso never changes anything there. That database isn't documented, so an update of Wispr Flow may change it. Then this one watch says that it can't be read, and everything else carries on.

### Your own scripts

Install the command in Settings, then:

```
verso notify "Deploy finished" "v2.3 is live" --hook deploys --detail env=prod --link https://example.com
verso task "Rotate the keys !urgent by tomorrow"
git log -1 --format=%s | verso idea
verso connect gitlab
long-command; verso notify "Finished" "exit code $?"
make 2>&1 | tail -3 | verso notify "Build finished" -
```

Events wait in a private folder, so they arrive even if Verso was closed. There is no open port.

## Your data

`~/Library/Application Support/Verso/`

| | |
|---|---|
| `verso.sqlite` | Everything written down |
| `Voice/` | Recordings, as ordinary `.m4a` files |
| `Backups/` | One copy a day, the last seven |
| `Icon/` | Your own icon and animations |

If the database is ever damaged, Verso sets it aside, restores the newest good backup and tells you.

To remove Verso: turn off "Start at login" and remove the terminal command in Settings, quit, then delete the app and this folder.

## For developers

```
swift test                                   # storage, parsing, dates, alerts, crash and corruption tests
swift run VersoCheck drive                    # clicks and types through the real windows, with throwaway data
swift run VersoCheck shots /tmp/verso dark     # pictures of every screen
swift run VersoCheck sheet cat.png done /tmp  # what a sprite sheet turns into
swift run VersoCheck wear cat.png idle        # put a sheet into the installed app (quit it first)
swift run VersoCheck moves out.png bug.png    # how a move looks from moment to moment, drawing and body together
swift run VersoCheck drive fluid              # where it stutters: the longest time nothing could move, for every action
swift run VersoCheck prompts                  # Support/animation-prompts.md
```

| Folder | |
|---|---|
| `Sources/VersoCore` | Storage, parsing, scheduling, the watch engine, voice files. No interface |
| `Sources/VersoUI` | Icon, windows, views, themes |
| `Sources/verso-cli` | The `verso` command |
| `Sources/VersoCheck` | Developer tool that drives the app |

`VERSO_HOME=/some/folder` runs everything against another data folder.

### How things move

`Physics.swift` follows Apple's fluid interfaces: springs described by response and damping and solved exactly, the scroll view's exponential slowdown (0.998 for each millisecond), rubber banding with 0.55, and one rule above all others: anything that moves can be caught or sent somewhere else at any moment, and keeps its speed. Reduce Motion switches all of it off.

### Why it is light

- The icon's animation is handed to the window server once. Verso's own process sleeps while it plays.
- A resting figure is about twenty small pictures (1 MB), shown at 20 frames a second. No picture is redrawn while it breathes.
- Whatever slides, glides or springs runs in step with the screen, up to 120 times a second, and for exactly as long as it moves.
- A window that changes its size lays out its content once, for the final size.
- One timer covers the whole app and lines up with other wake-ups.
- File changes and script events come from the kernel, so nothing polls for them.
- Checks run at low priority on the efficiency cores, half as often in Low Power Mode, and not at all while the Mac sleeps.
- The interface is built when opened and released soon after closing.
- Speech is turned into text on the Neural Engine.

## Credits

Theme palettes, each under its own open licence: [Catppuccin](https://github.com/catppuccin/catppuccin) (MIT), [Rosé Pine](https://rosepinetheme.com) (MIT), [Tokyo Night](https://github.com/folke/tokyonight.nvim) (Apache 2.0), [Flexoki](https://stephango.com/flexoki) by Steph Ango (MIT), [Kanagawa](https://github.com/rebelot/kanagawa.nvim) (MIT), [Everforest](https://github.com/sainnhe/everforest) (MIT).

The built-in spider is an original character drawn for this app.
