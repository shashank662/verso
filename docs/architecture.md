# How Verso works

UML diagrams of the code: what there is, who uses whom, and what happens in which order. Start with the components, then follow the sequence of what you want to change. Names are those in the code, with the main members only. When a change makes a diagram wrong, change the diagram too.

| To find out | Look at |
| --- | --- |
| which module does what | [Components](#components) |
| who holds whom, and what can be replaced in a test | [Classes](#classes), [What reaches outside](#what-reaches-outside), [Windows](#windows) |
| what happens in which order | [Start](#sequence-verso-starts), [a reminder](#sequence-a-reminder), [a watch](#sequence-a-watch-notices-something), [the clipboard](#sequence-copy-and-paste), [another character](#sequence-another-character) |
| which states there are | [Clipboard](#states-the-clipboard), [voice notes](#states-a-voice-note) |
| what is saved | [Database](#database) |

## Components

`VersoCore` keeps and works things out, and knows no windows. `VersoUI` shows them.

```mermaid
flowchart LR
    subgraph programs["Programs"]
        verso["«executable»<br/>Verso"]
        cli["«executable»<br/>verso-cli"]
        check["«executable»<br/>VersoCheck<br/>drives the windows, for tests"]
    end
    subgraph ui["«module» VersoUI"]
        controller["Controller, AppModel"]
        desks["Desks"]
        views["Views"]
        figure["Windows, Characters,<br/>Animation, Notifications"]
    end
    subgraph core["«module» VersoCore"]
        watches["Watches"]
        integrations["Integrations"]
        planning["Planning"]
        notebook["Notebook"]
        storage["Storage"]
        secrets["Secrets"]
    end
    verso --> controller
    check --> controller
    cli -->|a file in Inbox| watches
    controller --> desks & figure & watches & planning & storage & integrations
    figure --> views --> controller
    views --> storage
    desks --> storage & notebook & integrations & watches
    desks --> secrets
    watches --> integrations & storage
    storage --> sqlite[("SQLite")]
    watches --> secrets --> keychain[("Keychain")]
```

## Classes

`Controller` places the windows and handles dragging and speech. `Wardrobe` chooses the character, its outfit and its next animation. Loading a picture, saying goodbye and arriving share one owner so each can check what changed while it was waiting. `AppModel` is what the views see. Each desk has one subject of its own. A filled diamond means: made by it, and gone with it.

```mermaid
classDiagram
    direction TB
    class Controller {
        +start()
        +stop()
        +showPanel(tab)
        +say(SpeechNote)
        +announce([Alert])
        -notes [SpeechNote]
    }
    class Wardrobe {
        +pick(name)
        +become(name)
        +perform([Pose])
    }
    class AppModel {
        <<Observable>>
        +tab Tab
        +addIdea(text) Bool
        +addReminder(Parsed) Bool
        +addIssue(Parsed) Issue
        +save(WatchDraft) Bool
        +toast Toast
    }
    class Store {
        <<Observable>>
        +ideas, issues, reminders
        +watches, alerts, chats
        +problem String
        +remindersChanged()
        +watchesChanged()
    }
    class WatchEngine {
        +start()
        +checkNow(id)
        +announce([Alert])
        -running, at most 4
    }
    class Preferences {
        <<Observable>>
        +persona Persona
        +usesBubble Bool
    }
    class Checker {
        <<struct>>
        +check(WatchSource) CheckResult
    }
    class NotebookDesk {
        <<Observable>>
        +receive(Copied)
        +write(id) Written
    }
    class Clips {
        <<Observable>>
        +add() Clip
        +list() [Clip]
    }
    class ClipWatch {
        +state State
    }
    class ClipWindow {
        +toggle()
        +choose(index)
    }
    class PhoneDesk
    class VoiceDesk
    class AskDesk
    class SessionDesk
    class CalendarDesk
    class EventBook
    class DayOffDesk
    class PinDesk
    class MacDesk {
        <<Observable>>
        +now MacMoment
        +history MacHistory
        +rest(Bool)
        +end(Share, Way)
    }
    class MacReader {
        <<actor>>
        +read() MacReading
    }

    Controller *-- Wardrobe
    Wardrobe *-- CharacterImports
    Controller *-- AppModel
    Controller *-- Store
    Controller *-- WatchEngine
    Controller *-- Preferences
    Controller *-- VoiceDesk
    Controller *-- PhoneDesk
    Controller *-- ClipWindow
    AppModel --> Store
    AppModel --> WatchEngine
    AppModel --> Preferences
    AppModel --> AskDesk
    AskDesk *-- SessionDesk
    AppModel *-- NotebookDesk
    AppModel *-- CalendarDesk
    AppModel *-- EventBook
    AppModel *-- DayOffDesk
    AppModel *-- "0..1" PinDesk
    AppModel *-- MacDesk
    MacDesk *-- MacReader
    EventBook --> CalendarDesk
    NotebookDesk *-- ClipWatch
    NotebookDesk *-- "0..1" Clips
    NotebookDesk --> Store
    ClipWindow --> NotebookDesk
    Preferences --> Store
    WatchEngine --> Store
    WatchEngine --> Checker
```

What the model can't do itself, such as closing the panel or changing the figure, it asks for through closures that `Controller.connect()` fills in. The compiler requires every one of them.

`MacDesk` is behind the page This Mac. `MacReader` asks the kernel, and `ps` for what isn't the user's own. Two looks in a row make a `MacMoment`: who has worked how much in between, by the names of `MacGroup`. Several moments joined are what the page shows, and one a minute stays in `MacHistory`, in memory only. A process that has finished hands its time to whoever started it, so `MacMoment` takes off what was counted before. `Controller.lookAtMac()` lets it rest while the Mac sleeps, is locked or its display is off, and it starts afresh afterwards. Whom a click may end, and how, is decided in `MacEnding.swift`. Tests put closures of their own in place of reading and ending.

## What reaches outside

Accounts, calendars, assistants and notifications are behind a protocol. Tests and `VersoCheck` put a stand-in there, so they never use the real ones. Some ways out have none. For example, web requests go through `Fetcher`, which tests point at a server of their own, the microphone and pasting into other apps have a switch for tests, and small things such as opening a link or asking `glab` and `gh` are closures on `AppModel`.

```mermaid
classDiagram
    direction LR
    class Secrets {
        <<protocol>>
        +headers(watch, address)
        +set(headers, watch, address)
    }
    class PhoneLine {
        <<protocol>>
        +send(PhoneMessage) PhoneOutcome
    }
    class MailLine {
        <<protocol>>
        +look(address, password) MailLook
    }
    class AssistantLine {
        <<protocol>>
        +ask(AssistantQuestion)
        +threads(place)
        +sessions(places)
    }
    class Notifier {
        <<protocol>>
        +plan([PlannedRing])
        +post(Alert)
    }
    class CalendarSource {
        <<protocol>>
        +look(windows)
    }
    class EventSource {
        <<protocol>>
        +add(EventFields)
        +change(Occurrence)
        +remove(Occurrence)
    }
    class DayOffSource {
        <<protocol>>
        +read(company) DayOffReport
    }
    Secrets <|.. KeychainSecrets
    Secrets <|.. MemorySecrets
    PhoneLine <|.. Pushover
    MailLine <|.. Gmail
    AssistantLine <|.. AssistantTools
    Notifier <|.. SystemNotifier
    CalendarSource <|-- EventSource
    CalendarSource <|.. SystemCalendars
    EventSource <|.. SystemCalendars
    DayOffSource <|.. GreytHR
    WatchEngine --> Secrets
    PhoneDesk --> PhoneLine
    PhoneDesk --> Secrets
    AskDesk --> AssistantLine
    SessionDesk --> AssistantLine
    Controller --> Notifier
    CalendarDesk --> CalendarSource
    DayOffDesk --> DayOffSource
    DayOffDesk --> Secrets
    Checker --> MailLine
```

## Windows

```mermaid
classDiagram
    direction TB
    class NSPanel
    class FloatingPanel {
        +fill(content)
        +appear(place, source)
        +leave()
        +orderFrontRegardless()
        shows on every space, takes the keyboard without the app
    }
    class IconWindow {
        the figure
        +icon IconView
    }
    class SpeechWindow {
        the speech bubble
    }
    class Stage {
        plays one animation, over the figure
    }
    class ClipPanel {
        the clipboard
    }
    class SceneryWindow {
        a special day
    }
    class Parting {
        a bubble that leaves
    }
    NSPanel <|-- FloatingPanel
    FloatingPanel <|-- IconWindow
    FloatingPanel <|-- SpeechWindow
    FloatingPanel <|-- Stage
    FloatingPanel <|-- ClipPanel
    FloatingPanel <|-- SceneryWindow
    FloatingPanel <|-- Parting
    IconWindow *-- "0..1" Stage
```

The panel, quick capture, the recorder and the setup are plain `FloatingPanel`s with a SwiftUI page in them.

## Sequence: Verso starts

```mermaid
sequenceDiagram
    participant A as VersoApp
    participant C as Controller
    participant S as Store
    participant W as IconWindow
    participant E as WatchEngine
    A->>A: is another Verso using this data?
    A->>A: Restore.finish(), if a backup is waiting
    A->>C: init
    C->>S: open the database, or restore a backup
    A->>C: start()
    C->>C: connect() the parts
    C->>W: load the character and show it
    C->>C: restoreNotes(), lookAtClock()
    Note over C: what came due while Verso was closed
    alt crashed several times in a row
        C->>C: leave the watches alone and ask first
    else
        C->>E: start()
    end
```

## Sequence: a backup, and back again

```mermaid
sequenceDiagram
    participant D as BackupDesk
    participant F as BackupFolder
    participant B as Backup
    participant R as Restore
    participant K as Keychain
    participant A as VersoApp
    Note over D: at the start, at midnight, after sleep
    D->>K: the key, made from the code on paper
    D->>F: save()
    F->>B: make() under another name, then read all of it once more
    F->>F: rename, and keep the newest three
    Note over D: somebody chooses a backup and enters the code
    D->>R: prepare()
    R->>B: unpack and check everything in Restoring/
    R->>K: the key of this backup
    R->>R: write restore.json. From here on it happens
    D->>A: restart
    A->>R: finish(), before anything is open
    R->>R: old folders to Before restore, new ones in. The database is last
    A->>R: bringSignIns(), into the Keychain
```

Cut short before `restore.json` is written, nothing has happened. Cut short after it, the next start goes on where it was.

## Sequence: a reminder

```mermaid
sequenceDiagram
    actor P as Person
    participant V as View
    participant M as AppModel
    participant S as Store
    participant C as Controller
    participant B as SpeechWindow
    P->>V: "call mom tomorrow at 6", Return
    V->>M: addReminder(QuickParse.Parsed)
    M->>S: addReminder(title, due)
    alt it can't be saved
        S-->>M: nil, and problem says why
        M-->>V: false, the words stay in the field
    else
        S->>C: remindersChanged()
        C->>C: planReminders(), one timer for the next ring
        M-->>V: true, the field is empty again
    end
    Note over C: tomorrow at 6
    C->>C: lookAtClock()
    alt Verso says it (the default)
        C->>C: say(SpeechNote)
        C->>B: the bubble, with Done and later
        P->>B: Done, 10 minutes or 1 hour
    else chosen in Settings
        Note over C: macOS shows the notification it was given by planReminders()
    end
```

## Sequence: a watch notices something

```mermaid
sequenceDiagram
    participant E as WatchEngine
    participant K as Secrets
    participant H as Checker
    participant J as WatchJudge
    participant S as Store
    participant C as Controller
    participant T as PhoneDesk
    loop when the next check is due, at most four at once
        E->>K: headers for this watch and this address
        E->>H: check(source), off the main actor
        H-->>E: found, same, offline, down or unreadable
        E->>E: is the watch still the same as before?
        E->>J: judge(watch, result)
        J-->>E: the new state, and a draft if it is news
        E->>S: record(state, draft)
    end
    E->>C: announce(alerts), together, but at most ten seconds late
    alt private during work, or work outside of it
        C->>C: keep it until its time has come
    else
        C->>C: perform(pose), and the bubble or macOS says it
    end
    C->>T: offer(alert)
    Note over T: only if set up. Waits until nobody is<br/>at the Mac, unless "always" is chosen
```

A changed file goes from `FileWatcher` through `FileCheck` to `Store`, and a script's `verso notify` through `Inbox`. Both end in the same `announce`.

While the Mac is locked, and if somebody wants that, `Controller.tellLockScreen()` hands `Notifier` the whole list of notes that are waiting. That goes for alerts, reminders and events alike, every time the list changes.

## Sequence: copy and paste

```mermaid
sequenceDiagram
    actor P as Person
    participant O as Other app
    participant W as ClipWatch
    participant N as NotebookDesk
    participant D as Clips
    participant L as ClipWindow
    participant X as Paster
    P->>O: ⌘C
    W->>W: poll(): has something been copied?
    Note over W: once a second, every three in Low Power Mode,<br/>when another app comes to the front, and at ⇧⌘V
    alt private, a key, or an app to leave out
        W->>W: not kept
    else
        W->>N: receive(Copied)
        N->>D: add()
    end
    P->>L: ⇧⌘V
    L->>N: search and list
    Note over N: copies come from Clips, pins and pages from Store
    P->>L: choose a row
    L->>N: write(id) to the clipboard
    L->>L: close
    L->>X: paste(into the app from before)
    alt allowed, and no password field
        X->>O: ⌘V
    else
        L->>P: "Copied. Press ⌘V to paste."
    end
```

An ordinary copy never goes into a password field by itself. A pin does if somebody picks it.

## Sequence: another character

```mermaid
sequenceDiagram
    actor P as Person
    participant C as Controller
    participant D as Wardrobe
    participant F as Preferences
    participant I as CharacterImports
    participant R as Resting
    participant W as IconWindow
    P->>C: choose a character
    C->>D: pick(name)
    opt known already
        D->>F: become(name)
        D->>W: the old one says goodbye (Crossing)
        D->>R: load() the breath and a minute of blinks
        R-->>D: frames
        D->>W: show the new character and play its arrival
    end
    opt new, or its pictures have changed
        D->>I: cut out the drawings and copy them into Icon/
        I->>F: save the Persona
        D->>W: show the new pictures
    end
```

## States: the clipboard

`ClipWatch.State`. `refresh()` decides it again whenever one of these things changes.

```mermaid
stateDiagram-v2
    [*] --> off
    off --> watching: switched on, and macOS allows it
    off --> needsPermission: macOS hasn't been asked yet
    off --> askEveryTime: macOS asks each time
    off --> denied: macOS says no
    needsPermission --> watching: Always Allow
    askEveryTime --> watching: Always Allow
    denied --> watching: Always Allow
    watching --> paused: Pause for an hour
    paused --> watching: time is up, or Resume
    watching --> needsPermission: macOS wants to be asked again
    watching --> askEveryTime: changed in System Settings
    watching --> denied: changed in System Settings
    watching --> off: locked, asleep or switched off
    off --> paused: back before the time is up
    paused --> off: locked, asleep or switched off
```

The three states without permission also go to `off` when the Mac is locked, asleep or the clipboard is switched off, and to each other when macOS says something else.

⇧⌘V only belongs to Verso in the state `watching`.

## States: a voice note

`VoiceDesk.State`

```mermaid
stateDiagram-v2
    [*] --> idle
    idle --> starting: start()
    starting --> idle: cancel()
    starting --> blocked: no microphone allowed
    starting --> recording: the microphone runs
    starting --> failed: it can't start
    recording --> idle: finished, or cancelled
    recording --> failed: interrupted, and what was said is kept if possible
    idle --> failed: the finished recording could not be saved
    blocked --> starting: start()
    failed --> starting: start()
    blocked --> idle: dismissProblem()
    failed --> idle: dismissProblem()
```

## Database

`verso.sqlite`, without the notebook, the search index and two small lists for tidying up (`received`, `discarded_recordings`). Copies have a file of their own, `Clipboard/clips.sqlite`.

```mermaid
erDiagram
    projects ||--o{ columns : has
    projects ||--o{ issues : has
    columns ||--o{ issues : holds
    issues ||--o{ steps : "is made of"
    issues ||--o{ activity : "remembers"
    issues |o--o{ reminders : "may ring"
    watches ||--o| watch_texts : "last text"
    watches ||--o{ samples : "numbers over time"
    watches |o--o{ alerts : noticed
    chats ||--o{ messages : contains
    ideas
    history
    settings
```

A change to the tables is a new step at the end of `Storage/Schema.swift`. Older databases still have to open.

## Who may do what

- **`VersoCore` never imports AppKit or SwiftUI.** What needs a window belongs in `VersoUI`.
- **Views draw, the model decides.** A view may hand a finished edit straight to `Store`. As soon as something has to be decided, it goes through `AppModel` or a desk.
- **`Controller` decides which windows are open** and what is said. Only what belongs to one window opens from there, such as the notice of the clipboard window.
- **`Store`, `AppModel`, the desks and the windows live on the main actor.** Network, decoding and drawing happen elsewhere, and what comes back is checked: is it still wanted, is it still the newest?
