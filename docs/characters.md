# Characters

The figure that floats on your screen can be anybody. Verso comes with seven: a spider and six people and robots drawn by [Kenney](https://kenney.nl) (public domain, see `Support/Characters/License.txt`). Choose one with a right-click, under Character.

## Make your own

An image generator such as Gemini can draw all the animations. You need nothing but the prompt below.

1. Put a name or a description in `[CHARACTER]` and paste the prompt into a new chat. The more exact, the better: "a calm grey cat with a red scarf" works better than "a cat".
2. It draws a reference picture first. Not happy? Say what to change before you go on, because every sheet follows it.
3. Type `1`, then `2`, and so on. Each number is one sheet with one animation. **Only `1 idle` is needed.** The first nine are the ones you see most, so stop whenever you like: without its own animation, an occasion gets a small hop.
4. Save each picture under the word next to its number, such as `idle.png` or `speaking.png`, all in one folder. The folder has the name of the character.
5. Drag the folder onto the figure on your screen. That is all. Verso cuts out the frames, removes the green, and changes over.

If a frame is off, say so: "3 again, frame 5 has a third arm". To check sheets before you use them: `swift run VersoCheck check preview "My Character/"*.png`

Characters from films and games belong to somebody. What you make for your own screen is between you and the generator. Don't add such pictures to this repository or pass them on.

## The prompt

```
Character: [CHARACTER]

Make sprite sheets of this character for a small animated desktop figure. First make ONE reference picture: whole body from the front, friendly, standing, modern 2D cartoon with a big head and small body, clean outlines, flat colours, on flat pure green #00FF00. Then I write a number and you make that sheet, always with exactly the character from the reference. ONE sheet per message, never two in one picture.

EVERY SHEET
- Wide image, 2048 x 1024: 4 columns by 2 rows of equal cells. No lines, numbers or text.
- 7 frames, left to right, top to bottom. The 8th cell, bottom right, stays empty.
- 7 clearly different poses: 1 begins, 3 to 5 are the big moment, 7 is calm. LOOP sheets end where they begin.
- Same face, outfit, colours and size in every frame, whole body, 60% of the cell height, feet on the same spot. Nothing crosses into the next cell.
- Style as in the reference. No pixel art, 3D or blur. Light, smoke and sparks are solid shapes with crisp edges.
- Background flat pure green #00FF00, no shadow. That green nowhere else.
- FIGHT sheets use this character's own signature weapon or power. No blood.

SHEETS
1 idle LOOP: breathes calmly, blinks once
2 speaking LOOP: talks to me, mouth opens and closes, one hand gestures
3 done: jumps, fist up, confetti, thumbs up
4 task: writes in a notebook, snaps it shut
5 idea: raises a finger, a light bulb glows above the head
6 news: holds up a sealed envelope, offers it
7 good: delighted, arms wide, golden sparkles
8 reminder: holds up a shaking alarm clock
9 leaving: checks a watch, shoulders a bag, waves
10 trouble FIGHT: startled, red exclamation mark, blocks a blow
11 strike FIGHT: two crossing blows leave a white X in the air
12 finisher FIGHT: leaps, lands on one knee in a golden burst
13 bug FIGHT: on guard against a round cartoon beetle
14 squash FIGHT: hits the beetle, it pops into smoke
15 guarding FIGHT: salutes, stands guard, looks left and right
16 cleared FIGHT: puts weapon or power away, bows
17 story: unrolls a map, points at a spot
18 noted: ties a red ribbon around a finger
19 listening LOOP: hand behind the ear, nods slowly
20 gitlab: a toy rocket lifts off from the palm
21 meeting: writes with a quill, hands over the page
22 mail: catches a letter fluttering down, opens it, reads the first line
23 price: a chart climbs on a small board, catches a gold coin
24 site: plugs two cable ends together, a spark
25 page: searches a sheet with a magnifying glass
26 json: a blank glass tile turns above the hand
27 feed: catches a newspaper, reads it
28 command: types on a laptop, turns the screen to me
29 file: a folder springs open, papers fly
30 hook: catches a parcel, opens it, warm light
31 paint: sweeps a wide brush over the head, a dark blue stroke follows
32 send: folds a paper plane, throws it up to the right
33 hello: notices me, smiles, waves
34 held LOOP: hangs by the collar, head always at the same spot, legs swing
35 doze LOOP: asleep standing, head sinks and rises, bubble at the nose
36 christmas: red hat, shakes a present, golden stars burst out
37 newyear: party popper, confetti, raises a glass
38 sankranti: flies a small red and yellow kite, left and right
39 flag: waves a small flag of India (green is #0B6623), salutes
40 holi: throws pink powder, clouds of colour, laughs
41 eid: lifts a lit brass lantern, golden crescent and stars
42 rakhi: red and gold thread around the wrist, offers sweets
43 ganesh: marigold garland, tosses petals, offers white modak
44 dussehra: shoots a glowing arrow up, golden sparks rain
45 diwali: lights a clay lamp, swings a sparkler, palms together
```

## What the words mean

| Sheets | When |
| --- | --- |
| idle, speaking, listening | Always, while it talks, while you record a voice note |
| task, story, bug, strike | You add a task, a story, a bug, or something with high priority |
| done, squash, finisher, cleared | You finish a task, a bug, something big, or the last thing for today |
| idea, noted, reminder | An idea or a reminder is saved, a reminder rings |
| news, good, trouble | Any alert, good news, something went wrong |
| price, site, page, json, feed, mail, gitlab, meeting, command, file, hook | An alert from that kind of watch |
| guarding | You add a watch |
| leaving, hello, doze, held | The end of the day, you are back, nobody is around, you drag it |
| paint, send | It paints a dialog, or sends something to your phone |
| christmas, newyear, sankranti, flag, holi, eid, rakhi, ganesh, dussehra, diwali | That day. `flag` is for Republic Day and Independence Day. The last calm picture of each is also what your character wears from three days before, so keep the hat on until the end |

No animation is ever shown for longer than about three seconds, whatever its file says.
