# Reviewing a change

For people and for coding assistants. Read every changed file from top to bottom, not only the lines that changed, and whatever calls it. Then hold the change against this list.

Say what goes wrong for whom: the exact input or order of events, the line that proves it, and the test that would fail without a fix. If you can't name those, it is a question and not a finding. Nothing is dropped in silence: what won't be fixed goes on a short list with the reason.

**Must not happen**: something somebody wrote is lost or shown to the wrong person, a secret gets out, Verso crashes or hangs, something is done twice.

## Data

- A missing or stale id never turns into “all of them”. Values are bound to a query, never pasted into it.
- Whatever comes from outside has a limit before it is read, decoded, stored or sent: answers of servers, files, pipes, drops, pictures, lists, text.
- Lists that grow for ever are read in portions. What is remembered for each watch stays small.
- Writes that belong together are one transaction. A file and its row can’t part ways: a crash at any line leaves something that is right, or that heals at the next start.
- A save that failed is said out loud, and what was typed stays in its field. The screen never shows more than the disk has.
- Older data still opens: databases, settings, saved JSON, character folders, files in the inbox. A database from a newer Verso is left alone.
- What has to be unique is unique in the database. A query on a table that grows has an index.

## Time and order

- After every `await` the world may have changed. Is the item still there, is it still the same one, is this still the newest request? A late answer never replaces a newer choice.
- Everything can happen twice: a double click, a notification, a retry, an event read again after a crash.
- Timers, tasks, observers, processes, sockets and files end when their owner goes, also when something failed. For each timer and retry: what if the thing it waits for fails, never comes, or says the same again?
- Sleep, wake, lock, midnight, another time zone, a display that is gone, no network.
- Nothing holds up the main thread for longer than a frame. No disk, network or decoding there, and no query in a loop.

## The world outside

- No secret and nothing personal in code, tests, the database, arguments, errors or crash notes. A token stays in the Keychain, or inside an encrypted backup, and goes only to the server it belongs to, also after a redirect.
- Text from outside is shown as text. A link opens only after a click, and only http or https.
- Private things stay out of sight until it is their time, and on the lock screen, unless somebody has switched notifications on for it. That includes counts, search, menus and what VoiceOver reads.
- Few requests, each with a time limit. After a failure Verso waits longer, and it does what `Retry-After` says.
- Half an answer is not an answer. A missing page, broken JSON or an entry that can’t be read never looks like “all fine”.
- Nothing from outside can break a `!`, an index or a conversion.

## What people see

- Every action has an answer. What takes longer than a moment shows it. An error says what to do.
- A control does what its words say, in every state, and so do its tooltip and its VoiceOver label.
- It works without a mouse and without perfect eyes: the focus can be seen, every icon button has a name, text reaches 4.5:1 on the ground it really stands on, and no meaning hangs on colour alone.
- It fits into 440 × 380, with long names, many labels and big numbers. Nothing is cut off, and nothing jumps while somebody reads or clicks.
- It is quiet: no animation over 3.4 seconds, no loop but the breathing, Reduce Motion and Low Power Mode respected, and nothing runs while nothing happens.
- Sizes, fonts and colours come from the theme.

## Code

- One job, one place. Look for a function that does it already, perhaps under another name.
- A number or a sentence that two places must agree on has one definition. That includes a limit and the words that mention it.
- Nothing unused, and no warnings.
- Every fix comes with a test that fails without it. Tests never touch the real screen, Keychain, data folder or network (only `KeychainTests` uses the Keychain, with entries of its own that it removes), and never depend on how fast the Mac is.
- Views draw, the model decides, `VersoCore` knows no windows.
- A name says what something is for. A comment says why.

**The fix for a finding is new code.** It gets a review of its own, by somebody who didn’t write it.
