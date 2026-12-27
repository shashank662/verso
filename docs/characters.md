# Characters

Verso comes with a spider. The [build with more characters](../README.md#to-build-it-yourself) also includes 14 looks. Right-click the figure and pick one under **Character**. A usable folder on your Mac takes precedence over a bundled look with the same name. Removing an imported copy makes the default available again.

Verso mirrors characters from sheets on the right half of the screen so they look towards the middle. Leave text out of the pictures or it will read backwards. If your character was drawn facing left, click **Turn around** under **Icon** in Settings.

## Colours and movement

In Settings, choose the first theme to follow the figure, or use its menu to keep one character’s colours. Verso takes them from the resting picture unless you put a `character.json` beside the sheets (also accepted above a `sheets/` folder).

```json
{ "colours": { "ground": "#3B0D0D", "accent": "#F2C02A" }, "farewell": "flare", "carry": "suit" }
```

Every field is optional. Use six hex digits per colour. Missing or invalid fields take their defaults from [Characters.json](../Support/Characters.json) by original name, then from the picture. Keep the file within 4 KiB. For the traces of a dismissed bubble, choose `leaf`, `flare`, `ember`, `web`, `bolt`, `goldBolt`, `blueBolt`, `ring`, `blueRing`, `wing`, `star`, `goldStar`, `chip`, `drop`, `cut` or `gem`.

While you drag or throw a character it looks where it is going, and it turns into the screen again once it has landed. The `held` animation only plays on the way: held still, the character stands as usual. Draw it moving to the right. Characters normally lean into the movement. With `"carry": "suit"` they bank like an aircraft, with a jet at their back.

## Make your own

An image generator such as Gemini can draw all the animations. You need nothing but the prompt below.

1. Put a name or a description in `[CHARACTER]` and paste the prompt into a new chat. The more exact, the better: "a calm grey cat with a red scarf" works better than "a cat".
2. It draws a reference picture first. Not happy? Say what to change before you go on, because every sheet follows it.
3. Type `1`, then `2`, and so on. Each number is one sheet with one animation. **Only `1 idle` is needed.** The first nine are the ones you see most, so stop whenever you like: without its own animation, an occasion gets a small hop.
4. Save each picture under the word next to its number, such as `idle.png` or `speaking.png`, all in one folder. The folder has the name of the character.
5. Drag the folder onto the figure on your screen. That is all. Verso cuts out the frames, removes the green, and changes over.

A new character can move in with just a working `idle`, but when you drop the whole folder again, Verso keeps the old pictures until all the new ones work.

Several characters to choose from? Put their folders into `~/Library/Application Support/Verso/Characters/`. The next time you open Settings, they are in the list. After you have changed some of the sheets, click the character again to take over the new ones. One that you have changed by hand, or that came in with an older version, keeps its pictures until you drop its folder onto the figure.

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
- Turned slightly to the RIGHT of the picture. Whatever the character holds, uses or fights is on that side.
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
9 leaving: backpack on, checks a watch, waves, then goes off to the RIGHT the way it travels or through its own portal, smaller and smaller, only a glint is left in frame 7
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
34 held LOOP: travels to the RIGHT in the way this character would (swings on a line, flies, leaps or glides), same pose throughout, both legs swing together a little and late, nobody pedals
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
46 paste: sends a small white sheet of paper to the RIGHT in one quick move with its own power or tool, a small burst where it lands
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
| paint, send, paste | It has something to say and draws the balloon for it, it sends something to your phone, or you pasted from the clipboard window |
| christmas, newyear, sankranti, flag, holi, eid, rakhi, ganesh, dussehra, diwali | That day. `flag` is for Republic Day and Independence Day. Unless you add a resting sheet, the last calm picture of each is what your character wears from three days before, so keep the hat on until the end |

Seven drawings are enough for a move. On Macs that support it, your Mac draws the pictures in between, even for the small gesture that goes with a notification on a special day.

If you make your own animated `held.png`, Verso normally matches the eyes to the idle sheet to keep the character the same size. For a centered side view with flames below the feet, you can set the PNG Description to `Verso boots 0.84` if the soles are 84% of the way down the visible drawing in frame one. Measure from the top of the head to the end of the flames, ignoring transparent margins. Verso accepts fractions from 0.65 to 1.

For somebody who hangs from a rope or lies in the air, `Verso stands 0.7 0.4 0.1` in the same place says it all. It only works for an animated picture, because a sheet is cut up on the way in: standing, he would be 70% as tall as the first drawing, with his feet 40% from its left edge and 10% above its lower edge (a minus sign for below).

No animation is ever shown for longer than about three seconds, whatever its file says.

## At rest on special days

Paste this into the same chat with the reference picture. Save the sheets as `christmas-rest.png`, `newyear-rest.png`, `sankranti-rest.png`, `flag-rest.png`, `holi-rest.png`, `rakhi-rest.png`, `ganesh-rest.png`, `dussehra-rest.png`, `diwali-rest.png` and `eid-rest.png`. Drop the folder on the figure or a single sheet on its day in Settings. Click the day to see the celebration followed by the small gesture. At rest he just breathes and blinks.

```
The attached picture shows my character. Make sprite sheets of exactly this character AT REST on special days: standing calmly in a festive outfit, with one small gesture. ONE sheet per message: make number 1 now, and each time I write a number, make that one. Never combine two.

RULES FOR EVERY SHEET
- Wide image, 2048 x 1024: 4 columns by 2 rows of equal cells. No lines, numbers or text.
- 7 frames, left to right, top to bottom. The 8th cell, bottom right, stays empty: only background.
- Frames 1, 2 and 3 are THE SAME DRAWING three times: standing relaxed, facing the viewer, a friendly look, already wearing and holding everything festive. Only the eyelids differ: 1 open, 2 half closed, 3 closed. Nothing else changes, not even a strand of hair.
- Whatever the character holds is on the RIGHT of the picture.
- Frames 4 to 7 are the gesture. It is small and calm, with arms and head only. 4 begins it. 5 and 6 are its two opposite ends and will alternate a few times. 7 is almost back in the pose of frame 1.
- Legs and feet are the same in all 7 frames. No steps, no jumps, no turning around.
- Same face, hair, clothes, colours, outlines and size in every frame. The character keeps its own clothes, the festive things are added to them.
- Whole body visible, with clear green space above the hat and on all sides. Nothing crosses into the next cell.
- Everything is held close to the body: no frame is wider than the character is tall. Nothing ever covers the eyes.
- Modern 2D cartoon, clean outlines, flat colours with one soft shadow tone, as in the picture. No pixel art, no 3D, no blur.
- Flames, light, powder and sparkles are small solid shapes with crisp edges, never see-through.
- Background: one flat pure green #00FF00, no ground shadow. Use that green nowhere else.

SHEETS
1 Christmas: a red hat with white trim and a white bobble, a small present with a golden ribbon held in both hands. Gesture: 4 lifts the present to one ear, curious. 5 shakes it, present and bobble swing left. 6 present and bobble swing right, a grin. 7 lowers it again.
2 New Year: a small shiny golden party hat, a paper streamer over one shoulder, a slim glass with a golden sparkling drink in one hand. Gesture: 4 raises the glass to the viewer. 5 the glass tips left, a few golden bubbles rise, a smile. 6 the glass tips right, a wide smile. 7 lowers it again.
3 Makar Sankranti: a yellow scarf with red ends, a small red and yellow diamond kite on a short string. The kite floats right next to the head and is smaller than the head. Gesture: 4 tugs at the string. 5 the kite tips left, the eyes follow it. 6 the kite tips right, the eyes follow it. 7 the kite is calm again.
4 Flag of India: a small flag on a short pole, held upright close to the shoulder. It is saffron on top, white with a small navy blue wheel in the middle and dark green #0B6623 at the bottom. A ribbon in the same three colours on the chest. Gesture: 4 the free hand goes to the heart. 5 the cloth waves up, a proud look. 6 the cloth waves down. 7 the hand is lowered again.
5 Holi: pink, yellow and blue powder on hair, cheeks and clothes, a small bowl of pink powder in one hand. Gesture: 4 takes a pinch of powder. 5 a small pink puff hops from the fingers, delighted. 6 the puff is a little higher and rounder, laughing. 7 the hand is back at the bowl.
6 Rakhi: a red and gold scarf, a red thread with a large golden flower around one wrist, held at chest height. Gesture: 4 raises the wrist and looks at it. 5 turns it left, a golden glint on the flower. 6 turns it right, a glint on its other side, a warm smile. 7 lowers it again.
7 Ganesh Chaturthi: a garland of orange marigolds around the neck, a small brass plate of white modak dumplings in one hand. Gesture: 4 lifts one dumpling to the mouth. 5 chews with the left cheek full, eyes shut with joy. 6 chews with the right cheek full. 7 the hand is back at the plate, content.
8 Dussehra: a red headband with a golden edge, a quiver of arrows on the back, a wooden bow held upright close to the body. Gesture: 4 takes an arrow from the quiver. 5 twirls it in the fingers, its golden tip points left. 6 the tip points right. 7 the arrow is back in the quiver.
9 Diwali: a red and gold scarf, a small burning clay lamp on the open palm at chest height, warm light on the face. Gesture: 4 the other hand comes up to shield the flame. 5 the flame leans left. 6 the flame leans right and is brighter, a warm smile. 7 the hand is lowered again.
10 Eid: an embroidered white cap, a small brass lantern with a warm glow in one hand. Gesture: 4 lifts the lantern and looks at it. 5 the lantern swings left, its light glints. 6 it swings right, a warm smile. 7 lowers it again.
```
