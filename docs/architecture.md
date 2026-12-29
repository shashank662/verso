# How Verso works

What the code does, and where. Start with the first chart. The others follow one thing each, from what somebody does to what they see. Change the chart when you change the way.

## The parts

`VersoCore` keeps and works things out, and knows no windows. `VersoUI` shows them. Everything on a screen goes through `Controller`, `AppModel` or one of the desks.

```mermaid
flowchart TB
    app["Verso<br/>the app"] --> controller
    cli["verso-cli<br/>the verso command"] -->|a file| inbox

    subgraph ui["VersoUI: what you see"]
        controller["Controller<br/>opens and closes the windows,<br/>decides what is said and when"]
        model["AppModel<br/>what the windows show,<br/>and what a click does"]
        views["Views<br/>SwiftUI pages"]
        windows["Windows, Characters,<br/>Animation, Notifications<br/>figure, panel, speech bubble"]
        desks["Desks<br/>clipboard, calendar, assistants,<br/>voice, iPhone, days off, pins"]
        prefs["Preferences"]
    end

    subgraph core["VersoCore: no windows"]
        engine["WatchEngine<br/>when to check what"]
        checker["Checker<br/>one check"]
        integrations["Integrations<br/>GitLab, GitHub, Notion, Gmail …"]
        planning["Planning<br/>typed text, dates, reminders"]
        store["Store and Clips<br/>everything that is saved"]
        secrets["Secrets<br/>tokens"]
        inbox["Inbox<br/>a folder for scripts"]
    end

    controller --> model
    controller --> windows
    windows --> views
    views --> model
    model --> desks
    model --> prefs
    model --> planning
    model --> engine
    controller --> engine
    desks --> store
    model --> store
    prefs --> store
    engine --> checker --> integrations
    engine --> store
    engine --> secrets
    inbox --> engine
    store --> disk[("SQLite files")]
    secrets --> keychain[("Keychain")]
```

`VersoCheck` is not in the chart. It drives the same `Controller` with throwaway data and stand-ins for everything outside.

## Something is typed

```mermaid
flowchart LR
    type["Somebody types<br/>book a table friday 8pm"] --> parse["QuickParse<br/>what it means"]
    parse --> hint["The line under the field"]
    type -->|Return| model["AppModel<br/>addReminder, addIssue, addIdea"]
    model --> store["Store"]
    store -->|saved| page["The list shows it"]
    store -->|it failed| keep["The words stay in the field,<br/>and Verso says so"]
    store -->|remindersChanged| plan["Controller.planReminders<br/>the time of the next ring"]
    plan --> timer["One timer"]
    timer --> look["Controller.lookAtClock"]
    look --> say["Controller.say<br/>speech bubble"]
    plan -.->|if chosen in Settings| macos["macOS notification"]
```

Files: `Planning/QuickParse.swift`, `AppModel.swift`, `Storage/Store+Tasks.swift`, `Planning/ReminderPlan.swift`, `Controller.swift` (Reminders).

## A watch notices something

```mermaid
flowchart LR
    due["WatchEngine<br/>one timer, at most four checks at once"] --> checker["Checker"]
    files["FileWatcher<br/>a file has changed"] --> filecheck["FileCheck<br/>what is new in it?"]
    filecheck --> store
    checker --> judge["WatchJudge<br/>is that news?"]
    judge -->|no| wait["Wait for the next time.<br/>After a failure, longer"]
    judge -->|yes| store["Store<br/>an alert"]
    script["A script<br/>verso notify"] --> inbox["Inbox"] --> store
    store --> announce["Controller.announce"]
    announce --> hour{"Private, and<br/>still working hours?"}
    hour -->|yes| later["Kept until work is over"]
    hour -->|no| how{"Speech bubble or<br/>macOS notification?"}
    how --> bubble["Speech bubble,<br/>and the figure acts it out"]
    how --> macos["macOS notification"]
    announce --> phone["PhoneDesk<br/>nobody at the Mac? iPhone, if set up"]
```

Files: `Watches/`, `Integrations/`, `Controller.swift` (What is still to be said), `Notifications/`, `Desks/PhoneDesk.swift`.

## Something is copied

```mermaid
flowchart LR
    copy["⌘C in any app"] --> watch["ClipWatch<br/>looks once a second"]
    watch --> private{"Marked as private,<br/>a known kind of key,<br/>or an app to leave out?"}
    private -->|yes| nothing["Not kept"]
    private -->|no| desk["NotebookDesk.receive"]
    desk --> clips["Clips<br/>a database of its own"]
    keys["⇧⌘V"] --> window["ClipWindow<br/>search and choose"]
    clips --> window
    window -->|Return, a click, ⌘1 to ⌘9| board["The clipboard"]
    board --> paster["Paster<br/>⌘V into the app you were in"]
    paster -->|not allowed, or a password field| notice["Copied. Press ⌘V yourself"]
```

An ordinary copy never goes into a password field. A pin does if somebody picks it.

Files: `Desks/ClipWatch.swift`, `Notebook/PrivateCopy.swift`, `Desks/NotebookDesk.swift`, `Storage/Clips.swift`, `Windows/ClipWindow.swift`, `Desks/Paste.swift`.

## A character moves in

```mermaid
flowchart LR
    folder["A folder with pictures<br/>dropped on the figure, or in Characters/"] --> sheet["SpriteSheet<br/>cuts out the drawings"]
    sheet --> imports["CharacterImports<br/>copies them into Icon/"]
    imports --> persona["Preferences<br/>a Persona: pictures, colours, ways"]
    persona --> controller["Controller.become"]
    controller --> goodbye["Crossing<br/>the old one leaves"]
    controller --> load["IconLoader and Resting<br/>breath and blinks, worked out once"]
    load --> icon["IconWindow<br/>Core Animation repeats it"]
    goodbye --> icon
    moment["Something happens<br/>Controller.perform"] --> pose["Pose<br/>which animation fits"]
    pose --> stage["Stage<br/>plays it once, over the figure"]
    stage --> icon
```

Files: `Characters/`, `Animation/`, `Controller.swift` (The icon, Characters, Animations for occasions).

## Who may do what

These hold the parts together. A change that breaks one needs a good reason.

- **`VersoCore` never imports AppKit or SwiftUI.** What needs a window belongs in `VersoUI`.
- **Views draw, the model decides.** A view may hand a finished edit straight to `Store`. As soon as something has to be decided, it goes through `AppModel` or a desk.
- **`Controller` decides which windows are open** and what is said. A page asks for it through a closure on `AppModel`. Only what belongs to one window opens from there, such as the notice of the clipboard window.
- **`Store`, `AppModel`, the desks and the windows live on the main actor.** Network, decoding and drawing happen elsewhere, and what comes back is checked: is it still wanted, is it still the newest?
- **What reaches outside can be replaced**: `Secrets`, `Checker`, `PhoneLine`, `MailLine`, `AssistantLine`, `CalendarSource`, `DayOffSource`, `Notifier`, the pasteboard. That is how `VersoCheck` and the tests leave the real ones alone.
