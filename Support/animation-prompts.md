# Animation prompts

For an image generator such as Gemini. Attach a picture of your character, so it can see who it is. Then drop each finished sheet on its slot in Verso: Settings, Animations. Verso cuts it into frames and removes the green.

Every slot is optional. Without one, the icon makes a small hop.

Verso plays the first of these that you have:

- A new task: "Big task added" (high or urgent), then "Bug added" or "Story added", then "Task added".
- A finished task: "Day cleared" (it was the last thing due), then "Big task done", then "Bug fixed", then "Ticked off".
- An alert: the animation for its kind of watch, then "Good news", then "Any alert". When something is wrong, "Trouble" goes first.

## Everything with one prompt

Paste this once. It makes sheet 1. After that, type 2, 3, 4 and so on.

```
The attached picture shows my character. Make animations of exactly this character, as sprite sheets. ONE sheet per message: make number 1 now, and each time I write a number, make that one. Never combine two.

RULES FOR EVERY SHEET
- Wide image, 2048 x 1024: 4 columns by 2 rows of equal cells. No lines, numbers or text.
- 7 frames, left to right, top to bottom. The 8th cell, bottom right, stays empty: only background.
- Frame 1 is a neutral stance, 2 winds up, 3 to 5 are the action in clearly different poses, 6 recovers, 7 is neutral again.
- Same face, hair, outfit, colours and outlines in every frame. Whole body visible and always the same size, about 60% of the cell height, so there is room for props and jumps. The feet stay on the same spot unless the action jumps.
- Turned slightly to the RIGHT of the picture. Whatever the character holds, uses or fights is on that side.
- Nothing crosses into the next cell.
- Modern 2D cartoon, clean outlines, flat colours with one soft shadow tone, as in the picture. No pixel art, no 3D, no blur.
- Slashes, sparks, smoke and light are solid shapes with crisp edges, never see-through.
- Background: one flat pure green #00FF00, no ground shadow. Use that green nowhere else.
- Sheets marked [FIGHT]: this character's own signature weapon or power, used instead wherever it says sword or blades. It appears in frame 2. No blood. In all other sheets there are no weapons in the hands.

SHEETS
1 [FIGHT] Big task added: two fast crossing slashes leave a white X in the air, then points the sword forward
2 [FIGHT] Big task done: leaps with the sword overhead, crashes down on one knee in a burst of golden light, rises proudly
3 [FIGHT] Bug added: a small round cartoon beetle crawls in, drops into a low guard and aims the sword at it
4 [FIGHT] Bug fixed: lunges and slices the cartoon beetle, it pops into grey smoke, flicks the blade clean
5 [FIGHT] Watch added: salutes with the sword upright before the face, a glint runs up the blade, then stands guard looking left and right
6 [FIGHT] Trouble: startled, a red exclamation mark above the head, crosses both blades to block a blow, sparks fly
7 [FIGHT] Day cleared: twirls the sword, puts both blades away, bows with a hand on the chest
8 Reminder rings: holds up a small round alarm clock that shakes left and right, points at it
9 Ticked off: jumps with a fist in the air, confetti, lands with a thumbs up
10 Any alert: holds up a sealed envelope, waves it, offers it to the viewer
11 Logging out?: backpack on, checks a watch, waves, then sets off to the right the way it travels or through its own portal, one last wave over the shoulder, always the same size
12 Recording: a hand cupped behind the ear in every frame, nods slowly, loops smoothly from frame 7 back to 1
13 Idea saved: looks up, raises a finger, a light bulb lights up above the head
14 Task added: takes out a notebook, writes a line, snaps it shut
15 Story added: unrolls a map, studies it, points to a spot on it
16 Reminder set: ties a red ribbon around one finger and holds it up
17 Good news: delighted, opens the arms wide, golden sparkles all around
18 Price: holds a small chart board, its line climbs, catches a gold coin that pops out
19 Site: plugs the two ends of a loose cable together, a spark, a nod
20 Web page: moves a magnifying glass over a sheet of paper, finds a bright spot
21 JSON value: a small blank glass tile turns above the open hand and changes colour
22 Feed: catches a rolled newspaper, unfolds it, reads with raised eyebrows
23 Mail: catches a letter that flutters down, opens it, reads the first line with raised eyebrows
24 Command: sits typing on a small laptop, presses one last key, turns the screen to the viewer
25 File: a closed folder springs open, papers fly out, catches one
26 Your scripts: catches a small parcel from above, opens it, warm light on the face
27 Speaking: talks to the viewer, the mouth opens and closes in clearly different shapes, one hand gestures along, loops smoothly from frame 7 back to 1
28 GitLab: holds a tiny toy rocket on the open palm, it lifts off in a puff of smoke, looks up after it with a grin
29 Meeting notes: writes quickly into a small notebook with a quill, tears out the page and hands it to the viewer
30 Painting his words: sweeps a wide paintbrush over the head to the right and back, a dark blue stroke follows it, then lowers the brush and points up
31 Sent to iPhone: folds a sheet of paper into a small plane, aims and throws it up to the right, looks after it
32 Pasted: sends a small sheet of paper to the right in one quick move with its own signature power or tool, a small burst where it lands
33 You’re back: looks up from a daydream, smiles, waves and bows a little
34 Being carried: travels to the right in its own way (flies, leaps, glides or swings on a line), the same pose throughout, both legs and the clothes swing together a little late, nobody pedals, loops smoothly from frame 7 back to 1
35 Nobody around: both hands on a walking cane, dozes off standing up, the head sinks and comes back up, a small bubble at the nose grows and shrinks, loops smoothly from frame 7 back to 1
36 Christmas: puts on a red hat with a white bobble, holds up a small present with a golden ribbon, shakes it next to the ear, the lid flies off and golden stars burst out, bows with the hat still on
37 New Year: pulls the string of a golden party popper with eyes shut tight, streamers and confetti shoot up, looks up in delight, raises a glass to the viewer
38 Makar Sankranti: throws up a small red and yellow diamond kite, leans back with both hands on the string, the kite swings left, then right, winds the string onto a wooden spool
39 Flag of India: unrolls a small flag of India on a short pole, saffron on top, white with a small navy blue wheel, dark green #0B6623 at the bottom, it waves, a crisp salute, a proud smile
40 Holi: throws a handful of pink powder into the air, clouds of pink, yellow and blue, a splash hits the shoulder, laughs with spots of colour on face and coat
41 Raksha Bandhan: a red and gold thread is tied around the wrist, its golden flower shines, holds the wrist up proudly, offers a small box of sweets
42 Ganesh Chaturthi: a garland of orange marigolds around the neck, tosses petals into the air, palms pressed together with the head bowed, offers a brass plate of small white dumplings
43 Dussehra: lays an arrow on a wooden bow, its tip glows, shoots it up out of sight, golden sparks rain down, a satisfied nod
44 Diwali: lights a small clay lamp on the open palm, sets it down next to two others, swings a sparkler that draws a ring of golden stars, palms pressed together between the lamps
45 Eid: lights a small brass lantern, holds it high, a golden crescent moon and stars appear above, a hand on the chest and a slight bow
```

If one frame is off, say so: "3 again, frame 5 has a third arm".

## At rest on special days

Paste this into the same chat with the reference picture. Save each sheet with “-rest” after its name, such as christmas-rest.png.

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

# One at a time

In more detail, frame by frame. The copy button on each slot gives you the same text.

## Everyday

### Just floating

```
Using exactly the character in the picture, make one sprite sheet for a short animation: a calm idle loop.

- Wide image, 2048 x 1024: 4 columns by 2 rows of equal cells. No lines, numbers or text.
- 7 frames, left to right, top to bottom. The 8th cell, bottom right, stays empty: only background.
- Same face, hair, outfit, colours and outlines in every frame. Whole body visible and always the same size, about 60% of the cell height, so there is room for props and jumps. The feet stay on the same spot unless the action jumps.
- Turned slightly to the RIGHT of the picture. Whatever the character holds, uses or fights is on that side.
- Nothing crosses into the next cell.
- Modern 2D cartoon, clean outlines, flat colours with one soft shadow tone, as in the picture. No pixel art, no 3D, no blur.
- Slashes, sparks, smoke and light are solid shapes with crisp edges, never see-through.
- Background: one flat pure green #00FF00, no ground shadow. Use that green nowhere else.

Frames:
1. neutral
2. breathing in, chest filling, head almost still
3. chest full, shoulders slightly up
4. breathing out slowly, shoulders settling
5. neutral again
6. eyes half closed
7. eyes closed
```

### Speaking

```
Using exactly the character in the picture, make one sprite sheet for a short animation: talking to the viewer, as a seamless loop. One hand gestures along at chest height in every frame.

- Wide image, 2048 x 1024: 4 columns by 2 rows of equal cells. No lines, numbers or text.
- 7 frames, left to right, top to bottom. The 8th cell, bottom right, stays empty: only background.
- Same face, hair, outfit, colours and outlines in every frame. Whole body visible and always the same size, about 60% of the cell height, so there is room for props and jumps. The feet stay on the same spot unless the action jumps.
- Turned slightly to the RIGHT of the picture. Whatever the character holds, uses or fights is on that side.
- Nothing crosses into the next cell.
- Modern 2D cartoon, clean outlines, flat colours with one soft shadow tone, as in the picture. No pixel art, no 3D, no blur.
- Slashes, sparks, smoke and light are solid shapes with crisp edges, never see-through.
- Background: one flat pure green #00FF00, no ground shadow. Use that green nowhere else.

Frames:
1. mouth closed, friendly look
2. mouth half open, eyebrows slightly up
3. mouth wide open as in “ah”, hand opens towards the viewer
4. mouth small and round as in “oh”
5. mouth half open, a small nod down
6. mouth wide open in a smile, hand turns
7. mouth almost closed, back to frame 1
```

### Painting his words

```
Using exactly the character in the picture, make one sprite sheet for a short animation: painting a broad stroke into the air above.

- Wide image, 2048 x 1024: 4 columns by 2 rows of equal cells. No lines, numbers or text.
- 7 frames, left to right, top to bottom. The 8th cell, bottom right, stays empty: only background.
- Same face, hair, outfit, colours and outlines in every frame. Whole body visible and always the same size, about 60% of the cell height, so there is room for props and jumps. The feet stay on the same spot unless the action jumps.
- Turned slightly to the RIGHT of the picture. Whatever the character holds, uses or fights is on that side.
- Nothing crosses into the next cell.
- Modern 2D cartoon, clean outlines, flat colours with one soft shadow tone, as in the picture. No pixel art, no 3D, no blur.
- Slashes, sparks, smoke and light are solid shapes with crisp edges, never see-through.
- Background: one flat pure green #00FF00, no ground shadow. Use that green nowhere else.

Frames:
1. neutral, a wide flat paintbrush appears in the right hand
2. leaning to the left, the brush raised above the left shoulder, wet with dark blue paint
3. sweeping the brush over the head to the right, a short dark blue stroke follows it
4. the arm stretched far to the right, the stroke above the head at its longest
5. sweeping back to the left, a few drops of dark blue paint fly off
6. a last flick, the brush points up, eyes on the work
7. the brush lowered, the free hand invites the viewer to look up, no paint left in the air
```

### Recording

```
Using exactly the character in the picture, make one sprite sheet for a short animation: listening closely, as a seamless loop. One hand is cupped behind the ear in every frame.

- Wide image, 2048 x 1024: 4 columns by 2 rows of equal cells. No lines, numbers or text.
- 7 frames, left to right, top to bottom. The 8th cell, bottom right, stays empty: only background.
- Same face, hair, outfit, colours and outlines in every frame. Whole body visible and always the same size, about 60% of the cell height, so there is room for props and jumps. The feet stay on the same spot unless the action jumps.
- Turned slightly to the RIGHT of the picture. Whatever the character holds, uses or fights is on that side.
- Nothing crosses into the next cell.
- Modern 2D cartoon, clean outlines, flat colours with one soft shadow tone, as in the picture. No pixel art, no 3D, no blur.
- Slashes, sparks, smoke and light are solid shapes with crisp edges, never see-through.
- Background: one flat pure green #00FF00, no ground shadow. Use that green nowhere else.

Frames:
1. leaning in a little, attentive
2. nodding down slightly
3. lowest point of the nod
4. coming back up
5. eyes a little wider, very interested
6. eyes half closed
7. almost back to frame 1
```

### Idea saved

```
Using exactly the character in the picture, make one sprite sheet for a short animation: having a bright idea.

- Wide image, 2048 x 1024: 4 columns by 2 rows of equal cells. No lines, numbers or text.
- 7 frames, left to right, top to bottom. The 8th cell, bottom right, stays empty: only background.
- Same face, hair, outfit, colours and outlines in every frame. Whole body visible and always the same size, about 60% of the cell height, so there is room for props and jumps. The feet stay on the same spot unless the action jumps.
- Turned slightly to the RIGHT of the picture. Whatever the character holds, uses or fights is on that side.
- Nothing crosses into the next cell.
- Modern 2D cartoon, clean outlines, flat colours with one soft shadow tone, as in the picture. No pixel art, no 3D, no blur.
- Slashes, sparks, smoke and light are solid shapes with crisp edges, never see-through.
- Background: one flat pure green #00FF00, no ground shadow. Use that green nowhere else.

Frames:
1. neutral, thinking
2. looking up
3. eyes widen, one finger starts to rise
4. finger up, a small glowing light bulb appears above the head
5. the bulb shines brightly, big smile
6. the bulb fades
7. neutral, pleased
```

### Task added

```
Using exactly the character in the picture, make one sprite sheet for a short animation: writing something down.

- Wide image, 2048 x 1024: 4 columns by 2 rows of equal cells. No lines, numbers or text.
- 7 frames, left to right, top to bottom. The 8th cell, bottom right, stays empty: only background.
- Same face, hair, outfit, colours and outlines in every frame. Whole body visible and always the same size, about 60% of the cell height, so there is room for props and jumps. The feet stay on the same spot unless the action jumps.
- Turned slightly to the RIGHT of the picture. Whatever the character holds, uses or fights is on that side.
- Nothing crosses into the next cell.
- Modern 2D cartoon, clean outlines, flat colours with one soft shadow tone, as in the picture. No pixel art, no 3D, no blur.
- Slashes, sparks, smoke and light are solid shapes with crisp edges, never see-through.
- Background: one flat pure green #00FF00, no ground shadow. Use that green nowhere else.

Frames:
1. taking out a small notebook and a pencil
2. opening the notebook
3. writing, pencil on the left of the page
4. writing, pencil on the right of the page
5. a last firm stroke
6. closing the notebook with a nod
7. neutral
```

### Story added

```
Using exactly the character in the picture, make one sprite sheet for a short animation: planning something bigger with a map.

- Wide image, 2048 x 1024: 4 columns by 2 rows of equal cells. No lines, numbers or text.
- 7 frames, left to right, top to bottom. The 8th cell, bottom right, stays empty: only background.
- Same face, hair, outfit, colours and outlines in every frame. Whole body visible and always the same size, about 60% of the cell height, so there is room for props and jumps. The feet stay on the same spot unless the action jumps.
- Turned slightly to the RIGHT of the picture. Whatever the character holds, uses or fights is on that side.
- Nothing crosses into the next cell.
- Modern 2D cartoon, clean outlines, flat colours with one soft shadow tone, as in the picture. No pixel art, no 3D, no blur.
- Slashes, sparks, smoke and light are solid shapes with crisp edges, never see-through.
- Background: one flat pure green #00FF00, no ground shadow. Use that green nowhere else.

Frames:
1. neutral
2. taking out a rolled map
3. unrolling it with both hands
4. studying the map, eyes moving over it
5. pointing to one spot on the map
6. rolling it up again
7. neutral, determined
```

### Reminder set

```
Using exactly the character in the picture, make one sprite sheet for a short animation: tying a ribbon around a finger so as not to forget.

- Wide image, 2048 x 1024: 4 columns by 2 rows of equal cells. No lines, numbers or text.
- 7 frames, left to right, top to bottom. The 8th cell, bottom right, stays empty: only background.
- Same face, hair, outfit, colours and outlines in every frame. Whole body visible and always the same size, about 60% of the cell height, so there is room for props and jumps. The feet stay on the same spot unless the action jumps.
- Turned slightly to the RIGHT of the picture. Whatever the character holds, uses or fights is on that side.
- Nothing crosses into the next cell.
- Modern 2D cartoon, clean outlines, flat colours with one soft shadow tone, as in the picture. No pixel art, no 3D, no blur.
- Slashes, sparks, smoke and light are solid shapes with crisp edges, never see-through.
- Background: one flat pure green #00FF00, no ground shadow. Use that green nowhere else.

Frames:
1. neutral
2. pulling out a short red ribbon
3. winding it around one raised finger
4. tying a small bow
5. holding the finger with the bow up to the viewer
6. tapping the side of the head with that finger, a wink
7. neutral
```

### Reminder rings

```
Using exactly the character in the picture, make one sprite sheet for a short animation: holding up a ringing alarm clock.

- Wide image, 2048 x 1024: 4 columns by 2 rows of equal cells. No lines, numbers or text.
- 7 frames, left to right, top to bottom. The 8th cell, bottom right, stays empty: only background.
- Same face, hair, outfit, colours and outlines in every frame. Whole body visible and always the same size, about 60% of the cell height, so there is room for props and jumps. The feet stay on the same spot unless the action jumps.
- Turned slightly to the RIGHT of the picture. Whatever the character holds, uses or fights is on that side.
- Nothing crosses into the next cell.
- Modern 2D cartoon, clean outlines, flat colours with one soft shadow tone, as in the picture. No pixel art, no 3D, no blur.
- Slashes, sparks, smoke and light are solid shapes with crisp edges, never see-through.
- Background: one flat pure green #00FF00, no ground shadow. Use that green nowhere else.

Frames:
1. neutral
2. remembering something, eyebrows up
3. holding up a small round alarm clock
4. the clock shakes to the left, short motion lines around it
5. the clock shakes to the right, short motion lines around it
6. pointing at the clock with the other hand
7. lowering the clock
```

### Ticked off

```
Using exactly the character in the picture, make one sprite sheet for a short animation: celebrating something finished.

- Wide image, 2048 x 1024: 4 columns by 2 rows of equal cells. No lines, numbers or text.
- 7 frames, left to right, top to bottom. The 8th cell, bottom right, stays empty: only background.
- Same face, hair, outfit, colours and outlines in every frame. Whole body visible and always the same size, about 60% of the cell height, so there is room for props and jumps. The feet stay on the same spot unless the action jumps.
- Turned slightly to the RIGHT of the picture. Whatever the character holds, uses or fights is on that side.
- Nothing crosses into the next cell.
- Modern 2D cartoon, clean outlines, flat colours with one soft shadow tone, as in the picture. No pixel art, no 3D, no blur.
- Slashes, sparks, smoke and light are solid shapes with crisp edges, never see-through.
- Background: one flat pure green #00FF00, no ground shadow. Use that green nowhere else.

Frames:
1. crouching slightly, about to jump
2. jumping, arms going up
3. highest point, one fist in the air, a few pieces of confetti
4. coming down, confetti falling
5. landing softly
6. thumbs up and a wide smile
7. neutral, happy
```

### Logging out?

```
Using exactly the character in the picture, make one sprite sheet for a short animation: going home after work, wearing a small backpack in every frame.

- Wide image, 2048 x 1024: 4 columns by 2 rows of equal cells. No lines, numbers or text.
- 7 frames, left to right, top to bottom. The 8th cell, bottom right, stays empty: only background.
- Same face, hair, outfit, colours and outlines in every frame. Whole body visible and always the same size, about 60% of the cell height, so there is room for props and jumps. The feet stay on the same spot unless the action jumps.
- Turned slightly to the RIGHT of the picture. Whatever the character holds, uses or fights is on that side.
- Nothing crosses into the next cell.
- Modern 2D cartoon, clean outlines, flat colours with one soft shadow tone, as in the picture. No pixel art, no 3D, no blur.
- Slashes, sparks, smoke and light are solid shapes with crisp edges, never see-through.
- Background: one flat pure green #00FF00, no ground shadow. Use that green nowhere else.

Frames:
1. checking a wristwatch
2. eyebrows raised, it is late
3. a friendly wave
4. turning to the right, ready to go
5. setting off to the right in the way this character travels, or stepping into its own kind of portal
6. well on the way, clothes and backpack trailing behind
7. looking back over the shoulder, one last wave
```

### Sent to iPhone

```
Using exactly the character in the picture, make one sprite sheet for a short animation: sending off a paper plane.

- Wide image, 2048 x 1024: 4 columns by 2 rows of equal cells. No lines, numbers or text.
- 7 frames, left to right, top to bottom. The 8th cell, bottom right, stays empty: only background.
- Same face, hair, outfit, colours and outlines in every frame. Whole body visible and always the same size, about 60% of the cell height, so there is room for props and jumps. The feet stay on the same spot unless the action jumps.
- Turned slightly to the RIGHT of the picture. Whatever the character holds, uses or fights is on that side.
- Nothing crosses into the next cell.
- Modern 2D cartoon, clean outlines, flat colours with one soft shadow tone, as in the picture. No pixel art, no 3D, no blur.
- Slashes, sparks, smoke and light are solid shapes with crisp edges, never see-through.
- Background: one flat pure green #00FF00, no ground shadow. Use that green nowhere else.

Frames:
1. neutral, holding a sheet of paper
2. folding it in half
3. holding up a small white paper plane
4. the arm drawn back, one eye closed, aiming up to the right
5. throwing it, the arm stretched out
6. the plane high up on the right with a short dotted trail, eyes following it
7. one hand shading the eyes, smiling after it, the plane is gone
```

### Pasted

```
Using exactly the character in the picture, make one sprite sheet for a short animation: putting a small sheet of paper where it belongs, quickly and with this character's own signature power or tool.

- Wide image, 2048 x 1024: 4 columns by 2 rows of equal cells. No lines, numbers or text.
- 7 frames, left to right, top to bottom. The 8th cell, bottom right, stays empty: only background.
- Same face, hair, outfit, colours and outlines in every frame. Whole body visible and always the same size, about 60% of the cell height, so there is room for props and jumps. The feet stay on the same spot unless the action jumps.
- Turned slightly to the RIGHT of the picture. Whatever the character holds, uses or fights is on that side.
- Nothing crosses into the next cell.
- Modern 2D cartoon, clean outlines, flat colours with one soft shadow tone, as in the picture. No pixel art, no 3D, no blur.
- Slashes, sparks, smoke and light are solid shapes with crisp edges, never see-through.
- Background: one flat pure green #00FF00, no ground shadow. Use that green nowhere else.

Frames:
1. neutral, a small white sheet of paper appears at one side
2. getting ready, the signature power or tool gathers
3. it takes hold of the sheet
4. the sheet races to the right
5. the sheet is in place on the right with a small burst in this character's own style
6. the burst is fading, a satisfied look
7. neutral, nothing left in the air
```

### You’re back

```
Using exactly the character in the picture, make one sprite sheet for a short animation: greeting somebody who has come back.

- Wide image, 2048 x 1024: 4 columns by 2 rows of equal cells. No lines, numbers or text.
- 7 frames, left to right, top to bottom. The 8th cell, bottom right, stays empty: only background.
- Same face, hair, outfit, colours and outlines in every frame. Whole body visible and always the same size, about 60% of the cell height, so there is room for props and jumps. The feet stay on the same spot unless the action jumps.
- Turned slightly to the RIGHT of the picture. Whatever the character holds, uses or fights is on that side.
- Nothing crosses into the next cell.
- Modern 2D cartoon, clean outlines, flat colours with one soft shadow tone, as in the picture. No pixel art, no 3D, no blur.
- Slashes, sparks, smoke and light are solid shapes with crisp edges, never see-through.
- Background: one flat pure green #00FF00, no ground shadow. Use that green nowhere else.

Frames:
1. looking to the side, lost in thought
2. noticing the viewer, eyes widen
3. a bright smile, standing up straight
4. one arm raised and waving, the hand to the left
5. waving, the hand to the right
6. a small bow, a hand on the chest
7. neutral, friendly look
```

### Being carried

```
Using exactly the character in the picture, make one sprite sheet for a short animation: travelling to the right of the picture in the way this character would, as a seamless loop: flying, leaping, gliding, or swinging on a line held in the raised hand. The whole body turned to the right, the pose the same in every frame, the head always the same size, the feet touch nothing. Only the weight moves: both legs and the clothes swing together, a little later than the body, and nobody pedals.

- Wide image, 2048 x 1024: 4 columns by 2 rows of equal cells. No lines, numbers or text.
- 7 frames, left to right, top to bottom. The 8th cell, bottom right, stays empty: only background.
- Same face, hair, outfit, colours and outlines in every frame. Whole body visible and always the same size, about 60% of the cell height, so there is room for props and jumps. The feet stay on the same spot unless the action jumps.
- Turned slightly to the RIGHT of the picture. Whatever the character holds, uses or fights is on that side.
- Nothing crosses into the next cell.
- Modern 2D cartoon, clean outlines, flat colours with one soft shadow tone, as in the picture. No pixel art, no 3D, no blur.
- Slashes, sparks, smoke and light are solid shapes with crisp edges, never see-through.
- Background: one flat pure green #00FF00, no ground shadow. Use that green nowhere else.

Frames:
1. legs and clothes trailing a little behind, to the left
2. the body rises, legs and clothes swing back
3. legs and clothes farthest back
4. the body at its highest, the legs come forward
5. legs and clothes hang straight down
6. the legs a little ahead, to the right
7. almost back to frame 1
```

### Nobody around

```
Using exactly the character in the picture, make one sprite sheet for a short animation: dozing off on both feet, as a seamless loop. Both hands rest on a walking cane in front in every frame.

- Wide image, 2048 x 1024: 4 columns by 2 rows of equal cells. No lines, numbers or text.
- 7 frames, left to right, top to bottom. The 8th cell, bottom right, stays empty: only background.
- Same face, hair, outfit, colours and outlines in every frame. Whole body visible and always the same size, about 60% of the cell height, so there is room for props and jumps. The feet stay on the same spot unless the action jumps.
- Turned slightly to the RIGHT of the picture. Whatever the character holds, uses or fights is on that side.
- Nothing crosses into the next cell.
- Modern 2D cartoon, clean outlines, flat colours with one soft shadow tone, as in the picture. No pixel art, no 3D, no blur.
- Slashes, sparks, smoke and light are solid shapes with crisp edges, never see-through.
- Background: one flat pure green #00FF00, no ground shadow. Use that green nowhere else.

Frames:
1. eyes closed, head upright, peaceful
2. the head begins to sink
3. the chin almost on the chest, a tiny round bubble at the nose
4. the head at its lowest, the bubble at its largest
5. the head comes up a little, the bubble shrinks
6. one eye opens a crack, the bubble is gone
7. eyes closed again, almost back to frame 1
```

## Big moments

### Big task added

```
Using exactly the character in the picture, make one sprite sheet for a short animation: two fast crossing slashes.

- Wide image, 2048 x 1024: 4 columns by 2 rows of equal cells. No lines, numbers or text.
- 7 frames, left to right, top to bottom. The 8th cell, bottom right, stays empty: only background.
- Same face, hair, outfit, colours and outlines in every frame. Whole body visible and always the same size, about 60% of the cell height, so there is room for props and jumps. The feet stay on the same spot unless the action jumps.
- Turned slightly to the RIGHT of the picture. Whatever the character holds, uses or fights is on that side.
- Nothing crosses into the next cell.
- Modern 2D cartoon, clean outlines, flat colours with one soft shadow tone, as in the picture. No pixel art, no 3D, no blur.
- Slashes, sparks, smoke and light are solid shapes with crisp edges, never see-through.
- Background: one flat pure green #00FF00, no ground shadow. Use that green nowhere else.
- Weapons: this character's own signature weapon or power, used instead wherever it says sword or blades. No blood.

Frames:
1. neutral
2. the weapons appear, body turned away and coiled, about to strike
3. a wide slash from top left to bottom right, a white arc follows the blade
4. a slash from top right to bottom left, a white X hangs in the air
5. holding the end of the slash, low and wide, the X breaks into sparks
6. standing up, sword pointing forward
7. neutral, confident smile
```

### Big task done

```
Using exactly the character in the picture, make one sprite sheet for a short animation: a leaping finishing strike.

- Wide image, 2048 x 1024: 4 columns by 2 rows of equal cells. No lines, numbers or text.
- 7 frames, left to right, top to bottom. The 8th cell, bottom right, stays empty: only background.
- Same face, hair, outfit, colours and outlines in every frame. Whole body visible and always the same size, about 60% of the cell height, so there is room for props and jumps. The feet stay on the same spot unless the action jumps.
- Turned slightly to the RIGHT of the picture. Whatever the character holds, uses or fights is on that side.
- Nothing crosses into the next cell.
- Modern 2D cartoon, clean outlines, flat colours with one soft shadow tone, as in the picture. No pixel art, no 3D, no blur.
- Slashes, sparks, smoke and light are solid shapes with crisp edges, never see-through.
- Background: one flat pure green #00FF00, no ground shadow. Use that green nowhere else.
- Weapons: this character's own signature weapon or power, used instead wherever it says sword or blades. No blood.

Frames:
1. crouching low, the sword drawn back
2. leaping, sword raised overhead with both hands
3. highest point of the leap, sword held high, a glint on the blade
4. coming straight down, blade first, a white arc behind it
5. landing on one knee, the blade hits the ground in a burst of golden light
6. still on one knee, golden sparks rising
7. standing proudly, sword resting on the shoulder
```

### Bug added

```
Using exactly the character in the picture, make one sprite sheet for a short animation: facing a small round cartoon beetle.

- Wide image, 2048 x 1024: 4 columns by 2 rows of equal cells. No lines, numbers or text.
- 7 frames, left to right, top to bottom. The 8th cell, bottom right, stays empty: only background.
- Same face, hair, outfit, colours and outlines in every frame. Whole body visible and always the same size, about 60% of the cell height, so there is room for props and jumps. The feet stay on the same spot unless the action jumps.
- Turned slightly to the RIGHT of the picture. Whatever the character holds, uses or fights is on that side.
- Nothing crosses into the next cell.
- Modern 2D cartoon, clean outlines, flat colours with one soft shadow tone, as in the picture. No pixel art, no 3D, no blur.
- Slashes, sparks, smoke and light are solid shapes with crisp edges, never see-through.
- Background: one flat pure green #00FF00, no ground shadow. Use that green nowhere else.
- Weapons: this character's own signature weapon or power, used instead wherever it says sword or blades. No blood.

Frames:
1. neutral, looking down at a small beetle at the edge of the cell
2. one eyebrow up, the weapons appear
3. dropping into a low guard
4. the beetle rears up, the sword is levelled at it
5. circling the tip of the sword, eyes narrowed
6. the beetle shrinks back
7. on guard, a small challenging smile
```

### Bug fixed

```
Using exactly the character in the picture, make one sprite sheet for a short animation: slicing a small round cartoon beetle, which pops into smoke.

- Wide image, 2048 x 1024: 4 columns by 2 rows of equal cells. No lines, numbers or text.
- 7 frames, left to right, top to bottom. The 8th cell, bottom right, stays empty: only background.
- Same face, hair, outfit, colours and outlines in every frame. Whole body visible and always the same size, about 60% of the cell height, so there is room for props and jumps. The feet stay on the same spot unless the action jumps.
- Turned slightly to the RIGHT of the picture. Whatever the character holds, uses or fights is on that side.
- Nothing crosses into the next cell.
- Modern 2D cartoon, clean outlines, flat colours with one soft shadow tone, as in the picture. No pixel art, no 3D, no blur.
- Slashes, sparks, smoke and light are solid shapes with crisp edges, never see-through.
- Background: one flat pure green #00FF00, no ground shadow. Use that green nowhere else.
- Weapons: this character's own signature weapon or power, used instead wherever it says sword or blades. No blood.

Frames:
1. on guard, the beetle in front
2. drawing the sword back
3. lunging forward, a white arc cuts across the beetle
4. the beetle pops into a puff of grey smoke
5. holding the lunge, the smoke drifts apart
6. standing up, flicking the blade clean
7. neutral, pleased
```

### Watch added

```
Using exactly the character in the picture, make one sprite sheet for a short animation: taking up watch.

- Wide image, 2048 x 1024: 4 columns by 2 rows of equal cells. No lines, numbers or text.
- 7 frames, left to right, top to bottom. The 8th cell, bottom right, stays empty: only background.
- Same face, hair, outfit, colours and outlines in every frame. Whole body visible and always the same size, about 60% of the cell height, so there is room for props and jumps. The feet stay on the same spot unless the action jumps.
- Turned slightly to the RIGHT of the picture. Whatever the character holds, uses or fights is on that side.
- Nothing crosses into the next cell.
- Modern 2D cartoon, clean outlines, flat colours with one soft shadow tone, as in the picture. No pixel art, no 3D, no blur.
- Slashes, sparks, smoke and light are solid shapes with crisp edges, never see-through.
- Background: one flat pure green #00FF00, no ground shadow. Use that green nowhere else.
- Weapons: this character's own signature weapon or power, used instead wherever it says sword or blades. No blood.

Frames:
1. neutral
2. the sword appears, held upright in front of the face as a salute
3. a bright glint runs up the blade
4. sweeping the sword down to the side
5. on guard, looking left
6. on guard, looking right
7. standing watch, both hands resting on the pommel of the sword
```

### Day cleared

```
Using exactly the character in the picture, make one sprite sheet for a short animation: putting the weapons away after a day well spent.

- Wide image, 2048 x 1024: 4 columns by 2 rows of equal cells. No lines, numbers or text.
- 7 frames, left to right, top to bottom. The 8th cell, bottom right, stays empty: only background.
- Same face, hair, outfit, colours and outlines in every frame. Whole body visible and always the same size, about 60% of the cell height, so there is room for props and jumps. The feet stay on the same spot unless the action jumps.
- Turned slightly to the RIGHT of the picture. Whatever the character holds, uses or fights is on that side.
- Nothing crosses into the next cell.
- Modern 2D cartoon, clean outlines, flat colours with one soft shadow tone, as in the picture. No pixel art, no 3D, no blur.
- Slashes, sparks, smoke and light are solid shapes with crisp edges, never see-through.
- Background: one flat pure green #00FF00, no ground shadow. Use that green nowhere else.
- Weapons: this character's own signature weapon or power, used instead wherever it says sword or blades. No blood.

Frames:
1. standing with both blades in hand
2. twirling the sword, a white circle traces its tip
3. the twirl continues on the other side
4. sliding the blades back into place
5. one hand on the chest, a bow begins
6. bowing deeply
7. standing up again, warm smile, golden sparkles around
```

## Any alert

### Any alert

```
Using exactly the character in the picture, make one sprite sheet for a short animation: bringing a message.

- Wide image, 2048 x 1024: 4 columns by 2 rows of equal cells. No lines, numbers or text.
- 7 frames, left to right, top to bottom. The 8th cell, bottom right, stays empty: only background.
- Same face, hair, outfit, colours and outlines in every frame. Whole body visible and always the same size, about 60% of the cell height, so there is room for props and jumps. The feet stay on the same spot unless the action jumps.
- Turned slightly to the RIGHT of the picture. Whatever the character holds, uses or fights is on that side.
- Nothing crosses into the next cell.
- Modern 2D cartoon, clean outlines, flat colours with one soft shadow tone, as in the picture. No pixel art, no 3D, no blur.
- Slashes, sparks, smoke and light are solid shapes with crisp edges, never see-through.
- Background: one flat pure green #00FF00, no ground shadow. Use that green nowhere else.

Frames:
1. neutral
2. perking up
3. holding up a small sealed envelope
4. waving the envelope to the left
5. waving the envelope to the right
6. holding it out towards the viewer
7. neutral, waiting for a reaction
```

### Good news

```
Using exactly the character in the picture, make one sprite sheet for a short animation: sharing good news.

- Wide image, 2048 x 1024: 4 columns by 2 rows of equal cells. No lines, numbers or text.
- 7 frames, left to right, top to bottom. The 8th cell, bottom right, stays empty: only background.
- Same face, hair, outfit, colours and outlines in every frame. Whole body visible and always the same size, about 60% of the cell height, so there is room for props and jumps. The feet stay on the same spot unless the action jumps.
- Turned slightly to the RIGHT of the picture. Whatever the character holds, uses or fights is on that side.
- Nothing crosses into the next cell.
- Modern 2D cartoon, clean outlines, flat colours with one soft shadow tone, as in the picture. No pixel art, no 3D, no blur.
- Slashes, sparks, smoke and light are solid shapes with crisp edges, never see-through.
- Background: one flat pure green #00FF00, no ground shadow. Use that green nowhere else.

Frames:
1. neutral
2. a smile begins
3. hands come together in delight
4. arms open, small golden sparkles around
5. thumbs up, sparkles at their brightest
6. sparkles fade
7. neutral, satisfied
```

### Trouble

```
Using exactly the character in the picture, make one sprite sheet for a short animation: blocking a sudden attack from the side.

- Wide image, 2048 x 1024: 4 columns by 2 rows of equal cells. No lines, numbers or text.
- 7 frames, left to right, top to bottom. The 8th cell, bottom right, stays empty: only background.
- Same face, hair, outfit, colours and outlines in every frame. Whole body visible and always the same size, about 60% of the cell height, so there is room for props and jumps. The feet stay on the same spot unless the action jumps.
- Turned slightly to the RIGHT of the picture. Whatever the character holds, uses or fights is on that side.
- Nothing crosses into the next cell.
- Modern 2D cartoon, clean outlines, flat colours with one soft shadow tone, as in the picture. No pixel art, no 3D, no blur.
- Slashes, sparks, smoke and light are solid shapes with crisp edges, never see-through.
- Background: one flat pure green #00FF00, no ground shadow. Use that green nowhere else.
- Weapons: this character's own signature weapon or power, used instead wherever it says sword or blades. No blood.

Frames:
1. neutral, then startled, eyes wide, a red exclamation mark above the head
2. the weapons appear, turning towards the danger
3. both blades crossed in front of the body, braced
4. a blow hits the crossed blades, big sparks
5. pushed back a little, knees bent, holding firm
6. pushing forward, throwing the blow off
7. on guard, sword pointing towards the danger
```

## By kind of watch

### Price

```
Using exactly the character in the picture, make one sprite sheet for a short animation: watching a price move.

- Wide image, 2048 x 1024: 4 columns by 2 rows of equal cells. No lines, numbers or text.
- 7 frames, left to right, top to bottom. The 8th cell, bottom right, stays empty: only background.
- Same face, hair, outfit, colours and outlines in every frame. Whole body visible and always the same size, about 60% of the cell height, so there is room for props and jumps. The feet stay on the same spot unless the action jumps.
- Turned slightly to the RIGHT of the picture. Whatever the character holds, uses or fights is on that side.
- Nothing crosses into the next cell.
- Modern 2D cartoon, clean outlines, flat colours with one soft shadow tone, as in the picture. No pixel art, no 3D, no blur.
- Slashes, sparks, smoke and light are solid shapes with crisp edges, never see-through.
- Background: one flat pure green #00FF00, no ground shadow. Use that green nowhere else.

Frames:
1. holding a small blank chart board
2. a line starts to climb on the board
3. the line climbs higher
4. the line reaches the top, eyes widen
5. a gold coin pops up
6. catching the coin
7. holding the coin up, pleased
```

### Site

```
Using exactly the character in the picture, make one sprite sheet for a short animation: dealing with an unplugged cable.

- Wide image, 2048 x 1024: 4 columns by 2 rows of equal cells. No lines, numbers or text.
- 7 frames, left to right, top to bottom. The 8th cell, bottom right, stays empty: only background.
- Same face, hair, outfit, colours and outlines in every frame. Whole body visible and always the same size, about 60% of the cell height, so there is room for props and jumps. The feet stay on the same spot unless the action jumps.
- Turned slightly to the RIGHT of the picture. Whatever the character holds, uses or fights is on that side.
- Nothing crosses into the next cell.
- Modern 2D cartoon, clean outlines, flat colours with one soft shadow tone, as in the picture. No pixel art, no 3D, no blur.
- Slashes, sparks, smoke and light are solid shapes with crisp edges, never see-through.
- Background: one flat pure green #00FF00, no ground shadow. Use that green nowhere else.

Frames:
1. holding two ends of a loose cable
2. looking at one end, puzzled
3. looking at the other end
4. bringing the two ends together
5. plugging them together, a small spark
6. a soft glow runs along the cable
7. nodding, all good
```

### Web page

```
Using exactly the character in the picture, make one sprite sheet for a short animation: spotting a change on a page.

- Wide image, 2048 x 1024: 4 columns by 2 rows of equal cells. No lines, numbers or text.
- 7 frames, left to right, top to bottom. The 8th cell, bottom right, stays empty: only background.
- Same face, hair, outfit, colours and outlines in every frame. Whole body visible and always the same size, about 60% of the cell height, so there is room for props and jumps. The feet stay on the same spot unless the action jumps.
- Turned slightly to the RIGHT of the picture. Whatever the character holds, uses or fights is on that side.
- Nothing crosses into the next cell.
- Modern 2D cartoon, clean outlines, flat colours with one soft shadow tone, as in the picture. No pixel art, no 3D, no blur.
- Slashes, sparks, smoke and light are solid shapes with crisp edges, never see-through.
- Background: one flat pure green #00FF00, no ground shadow. Use that green nowhere else.

Frames:
1. holding a sheet of paper
2. raising a magnifying glass
3. moving the glass across the paper to the left
4. moving it to the right
5. stopping, eyes wide, one spot on the paper glows
6. pointing at the glowing spot
7. holding the paper towards the viewer
```

### JSON value

```
Using exactly the character in the picture, make one sprite sheet for a short animation: examining a small glowing number tile.

- Wide image, 2048 x 1024: 4 columns by 2 rows of equal cells. No lines, numbers or text.
- 7 frames, left to right, top to bottom. The 8th cell, bottom right, stays empty: only background.
- Same face, hair, outfit, colours and outlines in every frame. Whole body visible and always the same size, about 60% of the cell height, so there is room for props and jumps. The feet stay on the same spot unless the action jumps.
- Turned slightly to the RIGHT of the picture. Whatever the character holds, uses or fights is on that side.
- Nothing crosses into the next cell.
- Modern 2D cartoon, clean outlines, flat colours with one soft shadow tone, as in the picture. No pixel art, no 3D, no blur.
- Slashes, sparks, smoke and light are solid shapes with crisp edges, never see-through.
- Background: one flat pure green #00FF00, no ground shadow. Use that green nowhere else.

Frames:
1. a blank glowing tile floats above the open hand
2. the tile turns slowly to the side
3. the tile seen from its edge
4. the tile turns back, now in a different colour
5. eyebrows go up
6. tapping the tile with one finger
7. the tile settles, a nod
```

### Feed

```
Using exactly the character in the picture, make one sprite sheet for a short animation: catching a newspaper.

- Wide image, 2048 x 1024: 4 columns by 2 rows of equal cells. No lines, numbers or text.
- 7 frames, left to right, top to bottom. The 8th cell, bottom right, stays empty: only background.
- Same face, hair, outfit, colours and outlines in every frame. Whole body visible and always the same size, about 60% of the cell height, so there is room for props and jumps. The feet stay on the same spot unless the action jumps.
- Turned slightly to the RIGHT of the picture. Whatever the character holds, uses or fights is on that side.
- Nothing crosses into the next cell.
- Modern 2D cartoon, clean outlines, flat colours with one soft shadow tone, as in the picture. No pixel art, no 3D, no blur.
- Slashes, sparks, smoke and light are solid shapes with crisp edges, never see-through.
- Background: one flat pure green #00FF00, no ground shadow. Use that green nowhere else.

Frames:
1. looking up
2. a rolled newspaper flies in from the side
3. reaching for it
4. catching it
5. unfolding it
6. reading, eyebrows up
7. holding it up towards the viewer
```

### Mail

```
Using exactly the character in the picture, make one sprite sheet for a short animation: receiving a letter.

- Wide image, 2048 x 1024: 4 columns by 2 rows of equal cells. No lines, numbers or text.
- 7 frames, left to right, top to bottom. The 8th cell, bottom right, stays empty: only background.
- Same face, hair, outfit, colours and outlines in every frame. Whole body visible and always the same size, about 60% of the cell height, so there is room for props and jumps. The feet stay on the same spot unless the action jumps.
- Turned slightly to the RIGHT of the picture. Whatever the character holds, uses or fights is on that side.
- Nothing crosses into the next cell.
- Modern 2D cartoon, clean outlines, flat colours with one soft shadow tone, as in the picture. No pixel art, no 3D, no blur.
- Slashes, sparks, smoke and light are solid shapes with crisp edges, never see-through.
- Background: one flat pure green #00FF00, no ground shadow. Use that green nowhere else.

Frames:
1. looking up, one hand ready
2. a sealed envelope flutters down from above
3. catching it between two fingers
4. breaking the seal with the thumb
5. unfolding the letter
6. reading the first line, eyebrows up
7. holding the letter out towards the viewer
```

### GitLab

```
Using exactly the character in the picture, make one sprite sheet for a short animation: launching a tiny rocket from the open palm.

- Wide image, 2048 x 1024: 4 columns by 2 rows of equal cells. No lines, numbers or text.
- 7 frames, left to right, top to bottom. The 8th cell, bottom right, stays empty: only background.
- Same face, hair, outfit, colours and outlines in every frame. Whole body visible and always the same size, about 60% of the cell height, so there is room for props and jumps. The feet stay on the same spot unless the action jumps.
- Turned slightly to the RIGHT of the picture. Whatever the character holds, uses or fights is on that side.
- Nothing crosses into the next cell.
- Modern 2D cartoon, clean outlines, flat colours with one soft shadow tone, as in the picture. No pixel art, no 3D, no blur.
- Slashes, sparks, smoke and light are solid shapes with crisp edges, never see-through.
- Background: one flat pure green #00FF00, no ground shadow. Use that green nowhere else.

Frames:
1. neutral, a tiny toy rocket stands on the open palm
2. leaning in, a small spark at the rocket's end
3. smoke puffs out around the hand
4. the rocket lifts off, eyes follow it
5. the rocket high above, a thin trail of smoke
6. shielding the eyes with one hand, looking up, a grin
7. neutral, proud
```

### Meeting notes

```
Using exactly the character in the picture, make one sprite sheet for a short animation: handing over the minutes of a meeting.

- Wide image, 2048 x 1024: 4 columns by 2 rows of equal cells. No lines, numbers or text.
- 7 frames, left to right, top to bottom. The 8th cell, bottom right, stays empty: only background.
- Same face, hair, outfit, colours and outlines in every frame. Whole body visible and always the same size, about 60% of the cell height, so there is room for props and jumps. The feet stay on the same spot unless the action jumps.
- Turned slightly to the RIGHT of the picture. Whatever the character holds, uses or fights is on that side.
- Nothing crosses into the next cell.
- Modern 2D cartoon, clean outlines, flat colours with one soft shadow tone, as in the picture. No pixel art, no 3D, no blur.
- Slashes, sparks, smoke and light are solid shapes with crisp edges, never see-through.
- Background: one flat pure green #00FF00, no ground shadow. Use that green nowhere else.

Frames:
1. neutral, holding a small closed notebook and a quill
2. opening the notebook
3. writing quickly, the quill on the left of the page
4. writing, the quill on the right of the page
5. a last firm full stop, a nod
6. tearing out the page with a flourish
7. holding the page out towards the viewer, friendly look
```

### Command

```
Using exactly the character in the picture, make one sprite sheet for a short animation: finishing work on a small laptop.

- Wide image, 2048 x 1024: 4 columns by 2 rows of equal cells. No lines, numbers or text.
- 7 frames, left to right, top to bottom. The 8th cell, bottom right, stays empty: only background.
- Same face, hair, outfit, colours and outlines in every frame. Whole body visible and always the same size, about 60% of the cell height, so there is room for props and jumps. The feet stay on the same spot unless the action jumps.
- Turned slightly to the RIGHT of the picture. Whatever the character holds, uses or fights is on that side.
- Nothing crosses into the next cell.
- Modern 2D cartoon, clean outlines, flat colours with one soft shadow tone, as in the picture. No pixel art, no 3D, no blur.
- Slashes, sparks, smoke and light are solid shapes with crisp edges, never see-through.
- Background: one flat pure green #00FF00, no ground shadow. Use that green nowhere else.

Frames:
1. sitting with a small laptop, typing with the left hand
2. typing with the right hand
3. typing with the left hand, focused
4. one last key pressed firmly
5. the screen glows
6. looking up from the laptop
7. turning the laptop towards the viewer
```

### File

```
Using exactly the character in the picture, make one sprite sheet for a short animation: a folder springing open.

- Wide image, 2048 x 1024: 4 columns by 2 rows of equal cells. No lines, numbers or text.
- 7 frames, left to right, top to bottom. The 8th cell, bottom right, stays empty: only background.
- Same face, hair, outfit, colours and outlines in every frame. Whole body visible and always the same size, about 60% of the cell height, so there is room for props and jumps. The feet stay on the same spot unless the action jumps.
- Turned slightly to the RIGHT of the picture. Whatever the character holds, uses or fights is on that side.
- Nothing crosses into the next cell.
- Modern 2D cartoon, clean outlines, flat colours with one soft shadow tone, as in the picture. No pixel art, no 3D, no blur.
- Slashes, sparks, smoke and light are solid shapes with crisp edges, never see-through.
- Background: one flat pure green #00FF00, no ground shadow. Use that green nowhere else.

Frames:
1. holding a closed folder
2. the folder bulges a little
3. the folder springs open, startled look
4. a few sheets of paper fly out
5. catching one sheet
6. looking at the sheet
7. showing the sheet to the viewer
```

### Your scripts

```
Using exactly the character in the picture, make one sprite sheet for a short animation: receiving a parcel.

- Wide image, 2048 x 1024: 4 columns by 2 rows of equal cells. No lines, numbers or text.
- 7 frames, left to right, top to bottom. The 8th cell, bottom right, stays empty: only background.
- Same face, hair, outfit, colours and outlines in every frame. Whole body visible and always the same size, about 60% of the cell height, so there is room for props and jumps. The feet stay on the same spot unless the action jumps.
- Turned slightly to the RIGHT of the picture. Whatever the character holds, uses or fights is on that side.
- Nothing crosses into the next cell.
- Modern 2D cartoon, clean outlines, flat colours with one soft shadow tone, as in the picture. No pixel art, no 3D, no blur.
- Slashes, sparks, smoke and light are solid shapes with crisp edges, never see-through.
- Background: one flat pure green #00FF00, no ground shadow. Use that green nowhere else.

Frames:
1. looking up, hands ready
2. a small parcel drops in from above
3. catching it, knees bend a little
4. shaking it gently next to the ear
5. opening the lid, warm light shines out
6. looking inside, delighted
7. holding the open parcel towards the viewer
```

## Special days

### Christmas

```
Using exactly the character in the picture, make one sprite sheet for a short animation: celebrating Christmas.

- Wide image, 2048 x 1024: 4 columns by 2 rows of equal cells. No lines, numbers or text.
- 7 frames, left to right, top to bottom. The 8th cell, bottom right, stays empty: only background.
- Same face, hair, outfit, colours and outlines in every frame. Whole body visible and always the same size, about 60% of the cell height, so there is room for props and jumps. The feet stay on the same spot unless the action jumps.
- Turned slightly to the RIGHT of the picture. Whatever the character holds, uses or fights is on that side.
- Nothing crosses into the next cell.
- Modern 2D cartoon, clean outlines, flat colours with one soft shadow tone, as in the picture. No pixel art, no 3D, no blur.
- Slashes, sparks, smoke and light are solid shapes with crisp edges, never see-through.
- Background: one flat pure green #00FF00, no ground shadow. Use that green nowhere else.

Frames:
1. putting on a red hat with a white bobble
2. the hat on the head, holding up a small present with a golden ribbon
3. shaking the present next to the ear, curious
4. the lid flies off, golden stars burst out
5. arms wide open, golden stars all around
6. a hand on the chest, bowing, the hat still on
7. standing up again, warm smile, the hat still on
```

### New Year

```
Using exactly the character in the picture, make one sprite sheet for a short animation: greeting the new year.

- Wide image, 2048 x 1024: 4 columns by 2 rows of equal cells. No lines, numbers or text.
- 7 frames, left to right, top to bottom. The 8th cell, bottom right, stays empty: only background.
- Same face, hair, outfit, colours and outlines in every frame. Whole body visible and always the same size, about 60% of the cell height, so there is room for props and jumps. The feet stay on the same spot unless the action jumps.
- Turned slightly to the RIGHT of the picture. Whatever the character holds, uses or fights is on that side.
- Nothing crosses into the next cell.
- Modern 2D cartoon, clean outlines, flat colours with one soft shadow tone, as in the picture. No pixel art, no 3D, no blur.
- Slashes, sparks, smoke and light are solid shapes with crisp edges, never see-through.
- Background: one flat pure green #00FF00, no ground shadow. Use that green nowhere else.

Frames:
1. holding a small golden party popper
2. pulling its string, eyes shut tight
3. streamers and confetti shoot up
4. looking up in delight, confetti all around
5. holding up a glass
6. raising the glass to the viewer, a wink
7. neutral, a paper streamer over one shoulder
```

### Makar Sankranti

```
Using exactly the character in the picture, make one sprite sheet for a short animation: flying a small red and yellow diamond kite, which always stays close by.

- Wide image, 2048 x 1024: 4 columns by 2 rows of equal cells. No lines, numbers or text.
- 7 frames, left to right, top to bottom. The 8th cell, bottom right, stays empty: only background.
- Same face, hair, outfit, colours and outlines in every frame. Whole body visible and always the same size, about 60% of the cell height, so there is room for props and jumps. The feet stay on the same spot unless the action jumps.
- Turned slightly to the RIGHT of the picture. Whatever the character holds, uses or fights is on that side.
- Nothing crosses into the next cell.
- Modern 2D cartoon, clean outlines, flat colours with one soft shadow tone, as in the picture. No pixel art, no 3D, no blur.
- Slashes, sparks, smoke and light are solid shapes with crisp edges, never see-through.
- Background: one flat pure green #00FF00, no ground shadow. Use that green nowhere else.

Frames:
1. holding the kite in one hand and a wooden spool of string in the other
2. throwing the kite up
3. leaning back, both hands on the string, the kite above
4. the kite swings to the left, pulling to the left
5. the kite swings to the right, pulling to the right
6. winding the string onto the spool, looking up
7. the kite back under the arm, happy
```

### Flag of India

```
Using exactly the character in the picture, make one sprite sheet for a short animation: honouring the flag of India. It is saffron on top, white with a small navy blue wheel in the middle and dark green #0B6623 at the bottom.

- Wide image, 2048 x 1024: 4 columns by 2 rows of equal cells. No lines, numbers or text.
- 7 frames, left to right, top to bottom. The 8th cell, bottom right, stays empty: only background.
- Same face, hair, outfit, colours and outlines in every frame. Whole body visible and always the same size, about 60% of the cell height, so there is room for props and jumps. The feet stay on the same spot unless the action jumps.
- Turned slightly to the RIGHT of the picture. Whatever the character holds, uses or fights is on that side.
- Nothing crosses into the next cell.
- Modern 2D cartoon, clean outlines, flat colours with one soft shadow tone, as in the picture. No pixel art, no 3D, no blur.
- Slashes, sparks, smoke and light are solid shapes with crisp edges, never see-through.
- Background: one flat pure green #00FF00, no ground shadow. Use that green nowhere else.

Frames:
1. standing straight with a short pole, the small flag is rolled up
2. the flag unrolls
3. the flag is open and waves to the left
4. the flag waves to the right, the free hand rises
5. a crisp salute next to the waving flag
6. still saluting, a proud smile
7. the hand is lowered, the flag hangs calmly
```

### Holi

```
Using exactly the character in the picture, make one sprite sheet for a short animation: playing with coloured powder.

- Wide image, 2048 x 1024: 4 columns by 2 rows of equal cells. No lines, numbers or text.
- 7 frames, left to right, top to bottom. The 8th cell, bottom right, stays empty: only background.
- Same face, hair, outfit, colours and outlines in every frame. Whole body visible and always the same size, about 60% of the cell height, so there is room for props and jumps. The feet stay on the same spot unless the action jumps.
- Turned slightly to the RIGHT of the picture. Whatever the character holds, uses or fights is on that side.
- Nothing crosses into the next cell.
- Modern 2D cartoon, clean outlines, flat colours with one soft shadow tone, as in the picture. No pixel art, no 3D, no blur.
- Slashes, sparks, smoke and light are solid shapes with crisp edges, never see-through.
- Background: one flat pure green #00FF00, no ground shadow. Use that green nowhere else.

Frames:
1. holding a small bowl of pink powder
2. taking a handful, a cheeky grin
3. throwing it up, a cloud of pink powder
4. clouds of pink, yellow and blue all around
5. a splash of yellow hits the shoulder, surprised
6. laughing, spots of colour on face and coat
7. arms open, still full of colour, happy
```

### Raksha Bandhan

```
Using exactly the character in the picture, make one sprite sheet for a short animation: being given a festive thread for the wrist.

- Wide image, 2048 x 1024: 4 columns by 2 rows of equal cells. No lines, numbers or text.
- 7 frames, left to right, top to bottom. The 8th cell, bottom right, stays empty: only background.
- Same face, hair, outfit, colours and outlines in every frame. Whole body visible and always the same size, about 60% of the cell height, so there is room for props and jumps. The feet stay on the same spot unless the action jumps.
- Turned slightly to the RIGHT of the picture. Whatever the character holds, uses or fights is on that side.
- Nothing crosses into the next cell.
- Modern 2D cartoon, clean outlines, flat colours with one soft shadow tone, as in the picture. No pixel art, no 3D, no blur.
- Slashes, sparks, smoke and light are solid shapes with crisp edges, never see-through.
- Background: one flat pure green #00FF00, no ground shadow. Use that green nowhere else.

Frames:
1. holding out one wrist
2. a red and gold thread wraps around it
3. the thread is tied in a bow
4. a golden flower on it shines
5. holding the wrist up proudly
6. offering a small box of sweets to the viewer
7. neutral, the thread still on, happy
```

### Ganesh Chaturthi

```
Using exactly the character in the picture, make one sprite sheet for a short animation: celebrating with marigolds and sweets. A garland of orange marigolds hangs around the neck in every frame.

- Wide image, 2048 x 1024: 4 columns by 2 rows of equal cells. No lines, numbers or text.
- 7 frames, left to right, top to bottom. The 8th cell, bottom right, stays empty: only background.
- Same face, hair, outfit, colours and outlines in every frame. Whole body visible and always the same size, about 60% of the cell height, so there is room for props and jumps. The feet stay on the same spot unless the action jumps.
- Turned slightly to the RIGHT of the picture. Whatever the character holds, uses or fights is on that side.
- Nothing crosses into the next cell.
- Modern 2D cartoon, clean outlines, flat colours with one soft shadow tone, as in the picture. No pixel art, no 3D, no blur.
- Slashes, sparks, smoke and light are solid shapes with crisp edges, never see-through.
- Background: one flat pure green #00FF00, no ground shadow. Use that green nowhere else.

Frames:
1. neutral, holding a brass plate of small white dumplings
2. taking a handful of petals
3. tossing the petals into the air
4. petals coming down all around, looking up
5. palms pressed together, the head bowed
6. taking a bite of a dumpling, eyes closed with joy
7. offering the plate to the viewer
```

### Dussehra

```
Using exactly the character in the picture, make one sprite sheet for a short animation: shooting a glowing arrow into the sky.

- Wide image, 2048 x 1024: 4 columns by 2 rows of equal cells. No lines, numbers or text.
- 7 frames, left to right, top to bottom. The 8th cell, bottom right, stays empty: only background.
- Same face, hair, outfit, colours and outlines in every frame. Whole body visible and always the same size, about 60% of the cell height, so there is room for props and jumps. The feet stay on the same spot unless the action jumps.
- Turned slightly to the RIGHT of the picture. Whatever the character holds, uses or fights is on that side.
- Nothing crosses into the next cell.
- Modern 2D cartoon, clean outlines, flat colours with one soft shadow tone, as in the picture. No pixel art, no 3D, no blur.
- Slashes, sparks, smoke and light are solid shapes with crisp edges, never see-through.
- Background: one flat pure green #00FF00, no ground shadow. Use that green nowhere else.

Frames:
1. a wooden bow in the left hand
2. laying an arrow on the string
3. the bow drawn, aiming up, the tip of the arrow glows
4. letting go, the arrow is gone, the string still shakes
5. looking up, a golden burst above
6. golden sparks rain down
7. the bow over the shoulder, a satisfied nod
```

### Diwali

```
Using exactly the character in the picture, make one sprite sheet for a short animation: lighting lamps for Diwali.

- Wide image, 2048 x 1024: 4 columns by 2 rows of equal cells. No lines, numbers or text.
- 7 frames, left to right, top to bottom. The 8th cell, bottom right, stays empty: only background.
- Same face, hair, outfit, colours and outlines in every frame. Whole body visible and always the same size, about 60% of the cell height, so there is room for props and jumps. The feet stay on the same spot unless the action jumps.
- Turned slightly to the RIGHT of the picture. Whatever the character holds, uses or fights is on that side.
- Nothing crosses into the next cell.
- Modern 2D cartoon, clean outlines, flat colours with one soft shadow tone, as in the picture. No pixel art, no 3D, no blur.
- Slashes, sparks, smoke and light are solid shapes with crisp edges, never see-through.
- Background: one flat pure green #00FF00, no ground shadow. Use that green nowhere else.

Frames:
1. a small clay lamp on the open palm
2. lighting its wick with a match
3. the flame is lit, warm light on the face
4. kneeling, setting the lamp down next to two others
5. standing, holding up a sparkler
6. swinging the sparkler, it draws a ring of golden stars
7. palms pressed together between the burning lamps
```

### Eid

```
Using exactly the character in the picture, make one sprite sheet for a short animation: wishing a blessed Eid.

- Wide image, 2048 x 1024: 4 columns by 2 rows of equal cells. No lines, numbers or text.
- 7 frames, left to right, top to bottom. The 8th cell, bottom right, stays empty: only background.
- Same face, hair, outfit, colours and outlines in every frame. Whole body visible and always the same size, about 60% of the cell height, so there is room for props and jumps. The feet stay on the same spot unless the action jumps.
- Turned slightly to the RIGHT of the picture. Whatever the character holds, uses or fights is on that side.
- Nothing crosses into the next cell.
- Modern 2D cartoon, clean outlines, flat colours with one soft shadow tone, as in the picture. No pixel art, no 3D, no blur.
- Slashes, sparks, smoke and light are solid shapes with crisp edges, never see-through.
- Background: one flat pure green #00FF00, no ground shadow. Use that green nowhere else.

Frames:
1. holding a small brass lantern, not lit
2. the lantern lights up with a warm glow
3. holding the lantern high, looking up
4. a golden crescent moon appears above
5. small golden stars around the crescent
6. a hand on the chest and a slight bow, the lantern in the other hand
7. neutral with the glowing lantern, warm smile
```
