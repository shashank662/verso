# Verso

A little companion that floats on your Mac's screen. It keeps your ideas, tasks and reminders one click away, keeps an eye on things for you, and tells you when something happens.

![A reminder being typed in Verso's window, and next to it the figure, saying that something has been deployed](docs/verso.png)

- **Write the way you think.** `call mom tomorrow at 6 #family` becomes a reminder, from any app.
- **Stop checking.** Verso tells you when important mail arrives, a pipeline fails, a site goes down, a price crosses your line or the notes of a meeting are ready.
- **It stays out of your way.** The figure is small, sits where you put it and can be anybody you like. While nothing happens, nothing runs.
- **What you write stays on your Mac,** unless you connect something yourself. No account and no server. Native Swift, nothing but what ships with macOS.

## Install

### Download

**[Download Verso for Mac](https://github.com/shashank662/verso/releases/latest/download/Verso-1.1.0.dmg)**, about 22 MB. You need macOS 26 or later, on Apple silicon or Intel. No developer tools are needed.

1. Double-click `Verso-1.1.0.dmg`.
2. Drag **Verso** onto **Applications**, then eject the Verso disk.
3. Open **Verso** from Applications. The first time, you’ll see a few short setup questions.

**The first time, macOS says Verso was “Not Opened”**, because it has no certificate from Apple’s paid developer program. Only go on if you downloaded it from this page or trust the person who sent it. Click **Done**, not the blue button, which would throw Verso away. In **System Settings → Privacy & Security**, scroll to **Security** and click **Open Anyway**. Confirm and enter your Mac login password if asked. The button stays for about an hour. If it’s gone, try opening Verso again. macOS may ask once more after an update.

Verso asks GitHub at every start, and once a day, whether there is a new stable version, and tells you when there is. It sends nothing about you, and never loads anything by itself. Small versions in between, such as 1.1.1, are on the [releases page](https://github.com/shashank662/verso/releases) for anybody who wants them first. To **update**, download it again, quit Verso, drag in the new copy and choose **Replace**. Your version is at the end of Verso’s Settings. To **remove** it, turn off **Start at login** in Verso’s Settings and remove the terminal command if you added it. Quit Verso and move it to the Trash. Your data stays in `~/Library/Application Support/Verso`, and tokens stay in the Keychain. To remove those, look for “Verso watch” in Keychain Access.

If you built Verso yourself before, run `./build.sh uninstall` first, or you will have two. Your data stays.

### More characters

Verso comes with a spider. [Making your own character](docs/characters.md) takes a prompt and no code. Folders with characters go into `~/Library/Application Support/Verso/Characters/`, and then they are listed under **Settings → Character**.

### To build it yourself

You need macOS 26 or later, and either Apple's Command Line Tools or Xcode, 26 or later. If `git` works in your terminal, you have one of them. If not, run `xcode-select --install` first.

```
git clone https://github.com/shashank662/verso.git verso
cd verso
./build.sh install
```

If anything is missing, it says what and how to get it. A minute or two later Verso is on your screen, and the app in `~/Applications`.

| | |
|---|---|
| Update | `git pull && ./build.sh install`. Your data and permissions stay |
| Remove | `./build.sh uninstall`. What you wrote down stays. With `--data` that goes as well, after asking |

## First steps

Verso begins with a few short questions: who it should be, how it fits in, what it should keep an eye on, and whether it may use your calendars. Skip them if you like. All of it is in Settings, and "Set up again" there brings the questions back.

1. **Click the figure** and type `book a table friday at 8pm`. What it understood shows under the field, and Return saves it.
2. **Drag it** to where it suits you, and **right-click it** for everything else.
3. Leave **Start at login** on. From your next login on, macOS also brings it back if it ever crashes.

Choose what to keep in **Settings → Features** or during setup. Drag rows to order the tabs, or use the arrow keys. Right-click any tab to turn it off. Its shortcuts and background work stop, and your data stays here. Turn it back on to pick up where you left off. Missed reminders appear as late without ringing, and Watch takes a quiet first look. Done always keeps your history.

## What it can do

### The figure

| Do this | To |
|---|---|
| Click it, or `⌃⌥⌘C` in any app | Open or close Verso |
| Drag it, or throw it | Put it anywhere, on any display. Catch it whenever you like |
| Right-click it | See everything else, including "Back to the corner" and "Hide for an hour" |
| Drop text or a link on it | Save it as an idea |
| Drop a picture or a folder on it | Change how it looks |
| `⌃⌥⌘N` in any app | Write something down. Tab switches between idea, task, reminder, event and question |
| `⌥Space` in any app | Add, edit, tick off, move, snooze, open or delete something by typing a few letters |
| `⌃⌥⌘V` in any app | Start or stop a voice note |
| `⌃⌥⌘A` in any app | Ask Claude, ChatGPT, Antigravity or T3 Code. ⌘Return makes a prompt of it instead |
| `⌘1` to `⌘8` in Verso | Switch pages. Hold `⌘` to see the numbers. The same number again goes on to the next part of a page, such as from the clipboard to your books |
| `⌘F` in Verso | Search everything. In Settings, `⌘F` finds a setting by what you want from it, such as `quiet` or `dark mode`. Drag a tab to put it somewhere else |

### Typing is enough

- `call mom tomorrow at 6 #family`
- `standup every weekday at 10:30am`
- `Fix login !high #auth by friday`
- `bug: crash on launch`

Do all of it without leaving the app you are in, with `⌥Space`:

- `add buy milk` offers it as a task, a reminder and an idea. Or say which: `add reminder call anna tomorrow at 5`, `add task fix login #auth`
- A new task goes to the project on the Tasks page. Click another one below the list, or name it at the end: `add fix login in work`. `delete` looks in all of them, and `delete login in work` in that one.
- **Add with details**, or ⌘Return, adds it and opens everything about it: description, date, priority, checklist, labels. The same is in the window for writing something down.
- `edit login` opens all of that for what is there already, whether it is a task, a reminder or an idea. It is saved while you type, and stays open while you look something up in another app.
- `done login` lists what has "login" in it. Return ticks off the chosen one.
- `move` becomes a sentence with two blanks: **Move** `which task?` **to** `where?` Each has a list. Or type it all at once: `move login to in progress`
- `snooze anna to tomorrow 9am`, `open bank` and `delete old laptop`
- With only a few letters of a title you choose the item first, and then what to do with it.

A title that begins with one of these words is found too: `finish the report` ticks off “Finish the report”. With `add` and `delete` such a title is offered as it is, and you choose what to do with it. The line that Return takes is always the highlighted one.

Backspace goes back a blank. A bubble next to the figure offers **Undo**, except for edits: in the text, `⌘Z` takes back what was typed. Should another app use the same keys, such as ChatGPT, choose other ones in Settings. `⌥Space` no longer types a no-break space then.

Ticking something off moves it to **Done**, which is never cleaned up. Deleting an idea, task, reminder or watch can be undone right away.

Voice notes are turned into text on your Mac, which takes Apple silicon. The recording is kept either way.

### Notebook

Keep text, code and pictures on pages, grouped into chapters and books. In a block, Return saves, and ⇧Return or ⌘Return starts a new line. The same goes for the details of a task and for notes.

**Formatting** works in ideas, the details of a task, notes and the text of a page. Type the marks or use the keys, which are also under **Aa**. While you write you see the marks, and afterwards what they mean. A checkbox can be ticked right there.

| | Type | Keys |
|---|---|---|
| **Bold**, *italic*, underline | `**bold**`, `*italic*`, `__underline__` | ⌘B, ⌘I, ⌘U |
| ~~Strikethrough~~, `code` | `~~gone~~`, `` `code` `` | ⇧⌘X, ⌘E |
| Block of code | three backticks above and below | ⇧⌘E |
| Heading, quote | `# Plan`, `> words` | ⇧⌘H, ⇧⌘9 |
| List, numbered list, checklist | `- milk`, `1. milk`, `- [ ] milk` | ⇧⌘8, ⇧⌘7, ⇧⌘L |
| Link | `[words](https://…)` | ⌘K |

A new line goes on with a list, and an empty point ends it.
 Pin a block to copy it from the figure’s right-click menu, or pin a page to open it there. Search understands parts of code and small spelling mistakes.

**Keep what I copy** starts off. Turn it on in Notebook and choose **Always Allow** when macOS asks to paste from other apps. Click a copy to use it again, pin it or choose **To book…**. Pause for an hour, exclude apps or clear unpinned copies whenever you like.

Copies stay on this Mac, out of Ask and iPhone alerts. **Everything you copy is kept**, also passwords, keys and what an app marks as private. Only what you choose in **Settings → Notebook** is left out: apps you add under **Never from these apps**, text that matches expressions you add, and copies from your iPhone if you switch **Copies from my iPhone** off. A copy can hold up to 1 MB of text or a picture of 25 MB. Unpinned copies stay out of daily backups and leave after seven days or 200 copies, whichever comes first. Change both limits in **Settings → Notebook**. Pictures in that list share 500 MB. Daily backups include what you write in books and pins. Their pictures stay in `Notebook/` and need a separate backup.

In **Settings → Notebook**, choose **Bring over…** to copy your history and pins from another clipboard app without changing anything there. Verso offers those it finds on your Mac: **Maccy**, **Alfred**, **Clipy** (1.3 or later), **Flycut**, **Jumpcut** and **Paste** (7). Clipy and Jumpcut don’t say which app a copy came from, so apps you exclude can’t be left out there. Snippets, favourites and pinboards become pins. From **Raycast** it takes the file that Export Snippets makes, because Raycast encrypts its history. macOS may keep Verso from reading another app’s data. Then allow it under **Privacy & Security → Files & Folders**, or under **Full Disk Access** until you are done. Verso skips private copies, keeps available pin letters and raises your limits as needed, up to the newest 1,000 copies and 500 MB of pictures.

### Clipboard window

While Notebook is keeping copies, press **⇧⌘V** in any app. This takes over plain paste in apps that use those keys. Change or remove it in **Settings → Shortcuts that work in every app**. Type to search copies, pins and books, even with a typo. The newest copy starts selected below your pins. Choose another with the arrow keys or by pointing at it.

It opens beside Verso’s own windows as well. Whatever you choose goes to where you were typing: into a task or a page of your book, or into the other app.

| Keys | What happens |
| --- | --- |
| ↑ ↓, ⌃P ⌃N, Page Up / Down, Home / End | Move the selection |
| Return or click | Paste into the app you were using |
| ⌥Return or ⌥click | Copy only |
| ⇧Return or ⇧click | Use plain text |
| ⌘1 through ⌘9 | Choose a visible row. Hold ⌘ to see numbers. Option copies. Shift uses plain text except on ⇧⌘3, ⇧⌘4 and ⇧⌘5, which macOS uses for screenshots. Use ⇧Return there |
| ⌘P or ⌥P | Pin or unpin |
| ⌥K, then a letter | Give the selected pin a shortcut. Press Delete to remove it or Escape to cancel. You can also choose **Shortcut** from the pin’s menu here or in Notebook |
| ⌘ and the pin’s letter | Paste that pin, even while searching. Option copies and Shift uses plain text |
| ⌘Delete or ⌥Delete, then ⌘Z | Delete a copy or loose pin. Press ⌘Z repeatedly to undo deletions made in the last five seconds |
| ⌘Y, or Space on a picture with an empty search field | Show or hide the preview |
| Escape or the shortcut again | Close |

Without Accessibility access, Verso copies and leaves **⌘V** to you. Choose **Allow…** to let Verso paste. If you switch apps, it only copies. The same goes while secure input is on, as in a password field, unless you pick a pin. Turn off **Paste right away** in **Settings → Notebook** to always copy. Choose where the window opens there, too.

Verso keeps up to 1 MB of RTF and HTML together with the text. For up to 100 Finder files it remembers only their addresses. For larger selections it keeps the names as text. Keep the originals in place. Use **Name pin…** in Notebook to give a pin a searchable name. The window’s **…** menu and the figure’s right-click menu let you skip the next copy for up to five minutes or pause for an hour. Settings also lets you exclude text with up to five regular expressions and opt into copies from your iPhone.

### If you lead a team

Switch on **Tasks have a person** in Settings, and a task can say who is on it: `fix the export @anna by friday`. Somebody new with two names needs quotes once, `@"Anna Berg"`, and after that `@anna` is enough. Cards show the initials, the board can be narrowed to one person, and the search finds what somebody has and had. It is a name on a card and nothing more: nobody is told, and nothing leaves your Mac. Switched off again, all of that is out of sight, and still there should you want it back.

### Verso tells you

The figure says alerts and reminders itself, with no more noise than a short sound, which you can switch off. What it says stays until you answer, also through a restart. Good news leaves by itself after a while, but only if somebody was at the Mac to read it. When several things wait, Clear all puts them away at once: alerts stay in their list, reminders stay open. If you would rather have macOS notifications, choose them in Settings.

Turn on **Also while locked** to see what comes in on the lock screen, as macOS notifications. They show just what is waiting: what you deal with elsewhere goes from there too, and private things keep to their hours. Passing remarks are left out, and so is what you had in sight before you locked, except for the question whether you are logging out. When you unlock, they go away and the bubble stays. System Settings decides whether the words can be read there. While they are there, macOS keeps the words, also if you encrypt Verso’s data.

Drag a speech bubble to put it somewhere comfortable. Verso remembers its position relative to the figure, even after a restart. Double-click the title to restore automatic placement. Animated figures leave room overhead by putting the bubble beside them when there’s space. A quick flick dismisses it. The last traces fade like leaves, sparks or little shapes that depend on the character. Reduce Motion skips this effect.

On weekdays at 7 pm, unless you have the day or the afternoon off, it asks whether you are logging out and lists what is still open, ready to tick. It says nothing when everything is closed out, or while the Mac is asleep or locked. With **Also while locked** it comes all the same: it lights up a dark screen once, waits on the lock screen, and comes back there each time you lock, until you have answered or the day is over. A Mac that sleeps at seven shows it when you open it. To be reminded on every working day, turn on **Also when nothing is open**. Time and switches are in Settings.

### Calendars and work hours

Connect your calendars in Settings, and Verso tells you about birthdays and anniversaries: on the day, the day before, and a week before if you like. They come from the calendars your Mac has, so any number of Google, iCloud or other accounts will do. Add them in System Settings under Internet Accounts. Leave Contacts on there as well if you want the birthdays from Google Contacts.

Every account is personal or work. While you work, Monday to Friday from 9:30 am to 6:45 pm unless you change that, nothing personal is said, neither on your Mac nor on your iPhone. A personal dialog that is still open goes when work starts, and comes back when you are done if it isn't over by then. On days off personal things wait until ten. What is in a work calendar is only said during work.

A birthday that is in both is said at work the way your work calendar has it, and after work the way your own has it. Once you have closed it, it isn't said again.

An account can also tell you about everything that is in it: a short note ten minutes before something starts. Right-click the icon to switch to Work or Personal by hand, for the rest of the day.

Open **Calendar** to see the next two weeks. Scroll for more, or pick a day in the strip above the list. Type `Lunch tomorrow 1pm at Cafe Zoe`, `Review 3-4:30pm` or `Trip 25 to 27 Dec` and press Return. Choose a calendar beside the field. Click an event to edit it or delete it. Undo keeps Calendar from seeing a deletion until the notice disappears. Calendar handles syncing and guest notices. Verso remembers your unfinished lines and the identifier of the last calendar you used. Changes to an existing event stay in memory until saved to Calendar. With Add Events Only, you can write to the default calendar. Choose Full Access in System Settings to see events too.

During work, personal events and events from new accounts show only their time. **Show** reveals them until the panel closes. Search covers the last three months and the year ahead, with the same privacy choice. Turn Calendar off under **Settings → Features** to stop reading events and announcing occasions. Work hours and days off stay in Settings while Watch or the evening question uses them.

Verso changes your calendars only when you add, edit or delete an event. It says nothing at all about a new account until you have chosen whose it is. One that you removed and added again is new as well, unless it has the same name, calendars and e-mail address as before.

### Days off

In Settings, under **Calendars** (or **Work hours and days off** when Calendar is off), choose **Add…** for a day, several days together or half a day. Half days divide your usual shift in two, to the nearest half hour. A night shift belongs to the day it starts. An all-day event called “Leave”, “PTO”, “Out of office” or “Holiday: Republic Day” in a Work account counts as well. Remove a calendar date here and it stays out. Verso keeps up to 200 entries, and forgets old ones after a week.

While you’re off, personal occasions follow the weekend schedule and the evening question stays quiet if you’re off for the afternoon. Automatic checks of GitLab, GitHub, meeting notes and work mail wait until work starts again. Pins keep their last result. You can still open the list, refresh or choose **Check now** without an announcement. You can turn this off beside your work hours. Prices, sites and scripts carry on. When you come back, more than three alerts from that first look get one message. Open Watch to see each one.

**greytHR.** Choose **Connect…**, enter the company name from its web address, or the whole address if your company has its own, and sign in on greytHR’s own page. Verso reads general holidays and approved leave in that same window. Optional and restricted holidays only count once approved as leave. If the history has more pages, Verso adds the approved dates it sees and removes requests shown as cancelled, withdrawn or rejected. Other known leave stays until a complete read. It keeps holiday names and dates, and calls all leave “Leave”. The sign-in cookies go into the login Keychain. They give access to your account, so keep them as private as your password. Disconnect removes the sign-in and the dates from greytHR.

There’s no official way for an employee’s app to read these dates. Verso reads the pages you can see, so a change to those pages can stop it working. It looks again at most once a day during work, while you’re at the Mac. For these later visits it uses the saved cookies, with scripts, pictures, fonts and styles from greytHR’s own hosts and your company’s address. If the session ends or the cookies alone aren’t enough, sign in again in Settings. If a page has changed, the last dates stay and **Copy what I saw** copies its structure without the words on it.

### Watchlist

Prices, sites going down, web page changes, a value in a JSON response, RSS and Atom feeds, important mail in Gmail, GitLab, GitHub, Notion, the notes of your meetings in Wispr Flow, the output of a command, and files or folders. Each watch has a Test button that shows what it sees right now.

- An outage needs two failed checks in a row, and Verso first makes sure it isn't your own connection.
- A price hovering at your limit alerts once, not on every check.
- A watch that can't be read says so once and keeps the last good value.
- More than six alerts an hour from one watch are listed quietly.
- Prices come from Yahoo Finance's public feed, which is unofficial. If it ever changes, price watches say so.

Tokens for private addresses are kept in the login Keychain, through macOS's own `security` command, so an update never makes macOS ask for your password. The price: other programs you run could ask that command for them too.

**This Mac.** The third page of Watch says in a sentence what your Mac is busy with: “Mostly Swift build · shop. It uses 75% of the processor, for 4 minutes now.” Below it is one line for each app with all its helpers, for commands with the folder they work in, and for the parts of macOS by what they do. Click a time in the last six hours to see what slowed it down then. The small power button at the end of a row ends what is in the way, with everything that belongs to it. Verso asks once more, and an app asks about unsaved work itself. What is still there after eight seconds can be forced, and what comes back within two minutes says “Started again”: Verso doesn't touch login items or what else starts it. macOS, Verso and sessions kept by tmux and the like can't be ended from there. Commands that were over too quickly to be seen are listed together as “Short commands”. Verso looks once a minute, every three seconds while you watch, and not at all while the Mac sleeps, is locked or its display is off. It keeps all of it in memory only. Settings → Watch turns it off.

**GitLab.** Hear when a pipeline of yours has deployed something, passes, fails or waits for you, with the branch, the time it took and the jobs that failed, and when somebody asks for your review, mentions you or assigns you something. Verso also tells you about comments and approvals on your own merge requests. After three comments it stays quiet about further comments on that request until you open it in Verso or the next day begins. It looks every two minutes, and every minute while something is running. If you use GitLab's command line tool, `verso connect gitlab` takes over its sign-in. Otherwise add GitLab under Watch with a token of your own: `read_api` is enough, since Verso only ever reads.

**GitHub.** Hear when your workflows finish, when somebody asks for your review, and about comments and approvals on your pull requests. As on GitLab, after three comments it stays quiet. `verso connect github` takes over your sign-in from `gh`. If GitHub stops accepting it, Verso asks `gh` (2.40 or newer) for a fresh token of the same account and tries again. Or add GitHub under Watch and press **Get one** for a token. Choose the repositories of one owner, yourself or an organization. Read access to Actions, pull requests and issues is enough. Verso keeps the token in your Keychain and only ever reads.

**Your company’s own server.** For GitLab and GitHub, enter its address up to the end of the domain, such as `https://gitlab.yourcompany.com`. That works for servers a company runs itself and for `yourcompany.ghe.com`. A GitLab in a folder, such as `https://yourcompany.com/gitlab`, needs the folder too.

**Pinned pipelines and workflows.** Click GitLab or GitHub under Watch to see pipelines or workflows and open requests, and filter them by author. Click a row to open it, or the pin at the end to follow its branch. A pin follows the newest run on a branch, whoever started it. Try `release-*` for a new branch with every release. A green pipeline can have a deploy step in it that failed or that nobody has started yet, so Verso looks at the jobs. It knows them by their names and those of their stages, such as `staging_deploy` or `production`. Pins stand at the top of Watch and in the menu of the figure, and stay quiet.

**Notion.** Under Watch, choose Notion and **Get one**. On [Notion’s token page](https://www.notion.so/developers/tokens), choose **New token** and copy it into Verso. Press **Test**, tick the databases you want and choose **Start watching**. If one is missing, paste its database link and press **Find**. A personal token sees what you can see. Guests can’t make one and your workspace may need an owner’s approval. With an internal connection instead, share the databases with it and choose your name in Verso. Notion’s token can do more than read. Verso keeps it in your Keychain and **only reads**. When it expires, open the watch and choose **Connection**, then **Replace**.

The first check is quiet. Every five minutes Verso looks for assignments, changes to their status or due date, and comments on your 15 most recently edited open pages. After three comments on one page it waits until you open it from Verso or tomorrow. **Add my to-do** brings the title, due date and link to your board. Click the watch for the open pages in due order. Verso keeps up to 200 and tells you when the list is incomplete. Once a day it gathers what’s due today into one message. Choose **During work** or **After work** to keep the account quiet the rest of the day. Switch off **Only what’s mine** to follow new pages even in databases without an assignee.

**Gmail.** Add it under Watch with your address and an app password, and Verso tells you when something important arrives: who wrote, and what it is about. A click opens it, in the right account. It looks every two minutes for unread mail in the main inbox that Gmail itself has marked as important, or for all of it if you like, and for mail from anybody you name. Promotions, social mail, updates and forums stay out of it. Private accounts can wait until after work, as addresses at gmail.com do unless you say otherwise, and then everything comes in one piece.

Google makes the app password at [myaccount.google.com/apppasswords](https://myaccount.google.com/apppasswords), in about a minute. It takes 2-Step Verification, and some companies don't allow it. It is a key to the whole mailbox, so treat it like one. Verso keeps it in your Keychain, opens the inbox for reading only and fetches sender and subject, never the mail itself. You can take the password back on the same page at any time.

**Wispr Flow.** `verso connect wispr`, or Wispr Flow under Watch, makes Verso tell you when the notes of a meeting are ready: what it was about, and which next steps are yours. One click puts those on your board. Those of others, or where it isn't clear whose they are, can be added one by one. The notes are read from Wispr Flow's own database on this Mac, and nothing there is ever changed. That database isn't documented. Should an update change it, this one watch says that it can't be read.

**Your own scripts.** Install the command in Settings, then:

```
verso notify "Deploy finished" "v2.3 is live" --hook deploys --detail env=prod --link https://example.com
verso task "Rotate the keys !urgent by tomorrow"
verso connect github
git log -1 --format=%s | verso idea
long-command; verso notify "Finished" "exit code $?"
make 2>&1 | tail -3 | verso notify "Build finished" -
```

Events wait in a private folder, so they arrive even if Verso was closed. There is no open port. `verso help` lists everything.

### Claude, ChatGPT, Antigravity and T3 Code

Ask one of them under **Ask**, or from any app with `⌃⌥⌘A`. No other window opens. The answer comes into Verso, and if you have closed it meanwhile, the figure tells you when it is there. Every question can begin a new chat or go on with an earlier one.

- **They have to be on your Mac and signed in:** Claude Code for Claude, the ChatGPT app for ChatGPT, the [Antigravity CLI](https://antigravity.google/cli) for Antigravity (sign in with `agy login` in Terminal), T3 Code for its threads. Verso uses their own command line tools and never sees a password. What you ask counts towards your plan there.
- **Claude, ChatGPT and Antigravity** get your question and what was said in that chat, and nothing else. Verso starts them without any way to your files and without the means to run something on your Mac, and stops them should they have more than that. They may look things up on the web.
- **Which Claude answers** is your choice: Settings, under Assistants. It is Opus until you choose another one, whatever Claude Code itself is set to. The larger the model, the faster it uses up your plan.
- MCP servers, hooks and plugins that you have given **Antigravity** stay out of it as well. Google’s terms allow other programs to ask through its own, unchanged command line tool. That is all Verso does, and only when you ask something.
- **T3 Code** is different: its threads work in the project you choose, as if you had started them there, and can change files in it. Verso shows the threads that are there already, so you can go on with one of them.
- An arrow at the top of a chat opens the app itself. Antigravity’s has no way to show a chat, so there it is missing.

**Make a prompt.** Type what you want in your own words, and press the wand or ⌘Return instead of Return. Claude, ChatGPT or Antigravity turns it into a prompt that says everything by itself: what to achieve, what to keep, what to find out or ask first, and how to tell that it is right. Put it right by hand, copy it for any other app, or ask with it right there.

- It also works from any app: `⌃⌥⌘A`, type, ⌘Return. The figure tells you when the prompt is ready, with a button to copy it.
- With T3 Code chosen, one of the others writes the prompt, because a thread would set to work at once. You can still ask T3 Code with it.
- A prompt is no chat. It stays under **Ask** until you remove it, and is kept with your other unfinished texts.

**On this Mac**, next to **Chats**, lists the sessions you already have in Claude Code, Codex and T3 Code, over all projects and the latest first: up to 200 of the last 60 days. Look for one by its title or folder, or show one app only.

- A click opens it where it lives. Verso never goes on with it by itself. Codex opens in the ChatGPT app and T3 Code in its own. Claude Code opens in the Claude app, which takes over a session that you began in a terminal. Without that app, your terminal opens in the right folder and goes on with it. Right-click a session of Claude Code to copy the command.
- Verso looks shortly after it starts and then once a day. The round arrow looks again. If T3 Code wasn’t running, so does a click on **On this Mac**, and the threads from last time stay until it answers.
- The list is only kept in memory. It is in no database, backup, sync, search or log, and never goes to your iPhone. For Claude Code and Codex, Verso reads the beginning and the end of the files that both keep in your home folder, and changes nothing there.
- What helpers and scripts did is left out, and so is what you have settled in T3 Code or archived in Codex. T3 Code can only be asked about one project at a time. Verso asks about all those you chose under **Ask**, and about up to 12 others where a thread has used Claude or Codex. It says so when there are more. A folder that has been deleted can’t say which project it belonged to. If its threads are missing, choose the project under **Ask**.
- Codex compresses sessions that nobody has used for a while. Those are listed without their folder, and only if Codex has given them a title.
- Don’t want it? Turn off **Sessions on this Mac** in Settings, under Assistants.

### On your iPhone

macOS can't pass on what an app on the Mac has to say, so this goes through the app [Pushover](https://pushover.net), which is free for 30 days and costs about $5 once after that. Settings, iPhone leads you there in four steps.

- Alerts, reminders, birthdays and the answers of assistants are sent when you are away: the Mac is locked, its display is off, or nobody has touched it for two minutes. What you have answered, read or closed by then stays on the Mac. If you choose "Always", everything is sent at once. Either way, nothing from a personal calendar or about private mail is sent while you work.
- Each of them goes to the iPhone once. If the connection breaks while one is on its way, it can arrive twice. More than three that are waiting become one message.
- Title, text and link are encrypted on your Mac, with a key that only your Mac and your iPhone have. Pushover sees whom a message is for, when it happened and roughly how long it is, but not what it says. What can't be encrypted isn't sent.
- Nothing can be sent while the Mac sleeps. What is waiting goes right before that, and what comes due in the meantime follows once it is awake.

Your codes for Pushover and the key are kept in the login Keychain, like the tokens of the watchlist. A key you copy is taken off the clipboard again after 3 minutes.

### Make it yours

**Character.** It starts as a spider. Have an image generator [draw anybody you like](docs/characters.md) and drop the folder on the figure. For several characters, put their folders in `Characters/` under [your data](#your-data). They look towards the middle of the screen, whichever side you put them on. When you choose somebody else, the one before says goodbye and leaves, and the new one arrives the way they travel. With **Movement → Never** they simply swap places.

**Picture.** Any picture or animation works too: GIF, WebP, APNG, HEIC, PNG, JPEG, SVG or PDF. In Settings you can take its background away, cut it to a circle, or give it a cartoon finish.

**On the lock screen.** Switch it on in Settings, under Icon, and he stays where you put him when you lock your Mac. The figure brings no badge or speech bubble with him. Lock screen notifications have their own switch under Alerts and reminders. macOS has no official way to do this, so a later version may take it away again. Then he simply isn’t there.

**Animations.** Every occasion can have its own: a bug fixed, a reminder ringing, each kind of watch, and so on. Settings, Animations has a slot for each. It takes an animation, a still picture, or a sprite sheet on plain green, blue or magenta. Verso finds the grid, removes the backdrop, evens out small wobbles, and keeps the figure the same size in all of them. An idle sheet becomes a figure that takes three quiet breaths in fifteen seconds and blinks when chance has it, never twice within two seconds. The chest fills, the shoulders follow and the head barely moves. On Macs that support it, seven drawings are enough for a smooth move. Your Mac draws the pictures in between for next time. "Copy one prompt for all of them" gives you the text for an image generator, which is also in [Support/animation-prompts.md](Support/animation-prompts.md). Without an animation, the figure makes a small hop.

**Theme.** The colours follow your character to start with. In Settings, open the menu on the first theme to keep one character’s colours even when you switch figures. Or choose Tokyo Night, Catppuccin, Rosé Pine, Flexoki, Kanagawa, Everforest and Verso's own, each light and dark. Windows follow the Liquid Glass slider in System Settings, Appearance, also while they are open. Or set your own opacity, down to clear glass. It changes what is behind the words, never the colours of the theme.

**Special days.** From New Year to Christmas, with the big Indian festivals in between, Verso wears the day’s outfit from three days before and greets you on the day. Add a [resting sheet](docs/characters.md#at-rest-on-special-days) so he blinks at rest and makes a small gesture when he tells you something. In Settings you choose your days, turn off **Dress up**, or turn off **Celebrate them** and never see any of it.

## Your data

`~/Library/Application Support/Verso/`

| | |
|---|---|
| `verso.sqlite` | Everything written down |
| `Notebook/` | Pictures in books and pins |
| `Clipboard/` | Unpinned copies and their pictures |
| `Voice/` | Recordings, as ordinary `.m4a` files unless encrypted |
| `Backups/` | One copy a day, the last seven |
| `lock.json` | Only with [encryption](#encrypting-it): what this Mac’s security chip needs to open the rest |
| `Icon/` | Your own characters and animations |
| `Characters/` | Optional: more characters for the list. One folder for each, named after the character, with at least an `idle.png` sprite sheet in it. It is in the list the next time you open Settings. Choosing it takes a copy, and choosing it again after you changed the sheets takes the new ones. |

The pictures your Mac draws for smooth moves are in `~/Library/Caches/local.verso/`. They can go at any time, and it draws them again.

### Backing it up

`Backups/` helps when a file is damaged. For the day the whole Mac is gone, choose **Settings → Backup → Turn on…**

1. Verso shows you a **backup code**. Keep it somewhere other than this Mac. On another Mac only this code opens your backups, and nobody can make you a new one. If you would rather remember something, choose **Use a password instead**. A long one is a must there: whoever gets hold of the file can go on guessing for as long as they like.
2. Choose a folder on another disk, or one that is synced, such as iCloud Drive.

Verso then puts one encrypted file there every day, week or month, as you like, and keeps the last three from this Mac. Several Macs can use the same folder. One that was missed, because the Mac slept or the disk was away, is made up for. Everything you wrote, the notebook and all settings are always in it. You decide whether copies, recordings, characters, and your passwords and tokens come along. What Verso borrows from other programs, such as the sign-ins of `gh`, `glab`, Claude or Codex, stays with them.

**To bring one back**, choose **Restore a backup…** on the first page of a new Verso, or in Settings. Verso checks all of it before anything changes, and then restarts. What was there before is kept in a folder called `Before restore` with the date, and you can throw that away once all is well. Your passwords and tokens are the exception: with a backup that has them, the ones from before are replaced for good. A GitHub sign-in in an older backup may have run out, and then you sign in again. Encryption is off afterwards, so turn it on again if you had it. A readable copy lies in Verso’s folder from the moment you choose **Restore and restart**.

The file is encrypted with AES-256-GCM, with a key made from your code, or from your password with PBKDF2 (HMAC-SHA-512, 2,000,000 rounds). That key also lies in your login Keychain, so that backups work by themselves.

### Encrypting it

Any program you run can read those files. If you would rather it couldn’t, choose **Settings → Verso → Encrypt my data**. It is off to start with.

1. Verso shows you a **recovery code**. Keep it somewhere other than this Mac, such as a password manager on your phone or on paper. If the Mac breaks or is erased, only this code opens your data, and nobody can make you a new one.
2. Verso restarts and asks for Touch ID or your login password, now and at every start. Then it encrypts what is there. Until you have unlocked it, it doesn’t show up. Reminders you get as macOS notifications still ring, because macOS keeps those itself, and their words with them.

Encrypted are the databases with everything you write and copy, their backups, pictures and finished recordings, with AES-256-GCM. The key can only be opened by your Mac’s security chip, with ML-KEM-1024. Both are meant to withstand quantum computers.

What it doesn’t do:

- It protects the files. A program that watches your screen or keyboard, or changes Verso itself, can still see what you see. One that reads Verso’s files all the time while it runs could test guesses at a short text you just saved.
- Pictures of characters stay readable, and so do events from the `verso` command until Verso has read them, and a recording while you make it or while it is being turned into text. Tokens stay in the Keychain as before.
- A [backup](#backing-it-up) has a code of its own, and is encrypted with or without this.
- Copies you bring over stay readable in the other app, and for a moment in a temporary folder that only you can open.
- Copies made earlier, for example by Time Machine, stay as they were. Turn on FileVault as well: it covers the whole disk, including what has been deleted.
- A Verso from before this feature can’t open encrypted data and would start empty. Turn encryption off before you go back to one.

Turn it off in the same place, and everything becomes readable again.

### If something is damaged

If the database is damaged, Verso keeps the damaged file and tries to rebuild the indexes from your saved data. If that fails, it restores the newest good backup. It tells you what happened.

## How it is made

[CONTRIBUTING.md](CONTRIBUTING.md) says how to build, test and change it.

### Why it is light

- The figure's animation is handed to the window server once. Verso's own process sleeps while it plays. At rest that is up to 26 small pictures (about 1 MB), shown at 20 frames a second.
- Whatever slides, glides or springs runs in step with the screen, up to 120 times a second, and for exactly as long as it moves.
- A window that changes its size lays out its content once, for the final size. It is built when opened and released soon after closing.
- One timer covers the whole app and lines up with other wake-ups. File changes and script events come from the kernel, so nothing polls for them.
- Checks run at low priority on the efficiency cores, half as often in Low Power Mode, and not at all while the Mac sleeps.
- Speech is turned into text on the Neural Engine.

### How things move

`Physics.swift` follows Apple's fluid interfaces: springs described by response and damping and solved exactly, the scroll view's exponential slowdown (0.998 for each millisecond), rubber banding with 0.55, and one rule above all others: anything that moves can be caught or sent somewhere else at any moment, and keeps its speed. Reduce Motion switches all of it off.

## Credits

The spider is an original character drawn for this app.

Theme palettes, each under its own open licence: [Catppuccin](https://github.com/catppuccin/catppuccin) (MIT), [Rosé Pine](https://rosepinetheme.com) (MIT), [Tokyo Night](https://github.com/folke/tokyonight.nvim) (Apache 2.0), [Flexoki](https://stephango.com/flexoki) by Steph Ango (MIT), [Kanagawa](https://github.com/rebelot/kanagawa.nvim) (MIT), [Everforest](https://github.com/sainnhe/everforest) (MIT).

## Licence

The code uses the [MIT licence](LICENSE). What comes from others is listed under Credits. Your own pictures stay with your data.
