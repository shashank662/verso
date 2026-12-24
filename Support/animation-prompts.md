# Animation prompts

For an image generator such as Gemini. Attach a picture of your character, so it can see who it is. Then drop each finished sheet on its slot in Verso: Settings, Animations. Verso cuts it into frames and removes the green.

Every slot is optional. Without one, the icon makes a small hop.

Verso plays the first of these that you have:

- A new task: "Big task added" (high or urgent), then "Bug added" or "Story added", then "Task added".
- A finished task: "Day cleared" (it was the last thing due), then "Big task done", then "Bug fixed", then "Ticked off".
- An alert: the animation for its kind of watch, then "Good news" or "Trouble", then "Any alert".

## Everything with one prompt

Paste this once. It makes sheet 1. After that, type 2, 3, 4 and so on.

```
The attached picture shows my character. Make animations of exactly this character, as sprite sheets. ONE sheet per message: make number 1 now, and each time I write a number, make that one. Never combine two.

RULES FOR EVERY SHEET
- Wide image, 2048 x 1024: 4 columns by 2 rows of equal cells. No lines, numbers or text.
- 7 frames, left to right, top to bottom. The 8th cell, bottom right, stays empty: only background.
- Frame 1 is a neutral stance, 2 winds up, 3 to 5 are the action in clearly different poses, 6 recovers, 7 is neutral again.
- Same face, hair, outfit, colours and outlines in every frame. Whole body visible and always the same size, about 60% of the cell height, so there is room for props and jumps. The feet stay on the same spot unless the action jumps.
- Nothing crosses into the next cell.
- Modern 2D cartoon, clean outlines, flat colours with one soft shadow tone, as in the picture. No pixel art, no 3D, no blur.
- Slashes, sparks, smoke and light are solid shapes with crisp edges, never see-through.
- Background: one flat pure green #00FF00, no ground shadow. Use that green nowhere else.
- Sheets marked [FIGHT]: in frame 2 a slim silver sword appears in the right hand and the dagger from the belt goes into the left. No blood. In all other sheets there are no weapons in the hands.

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
11 Logging out?: checks a pocket watch, raises an eyebrow, shoulders a small bag, waves goodbye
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
23 Command: sits typing on a small laptop, presses one last key, turns the screen to the viewer
24 File: a closed folder springs open, papers fly out, catches one
25 Your scripts: catches a small parcel from above, opens it, warm light on the face
26 Speaking: talks to the viewer, the mouth opens and closes in clearly different shapes, one hand gestures along, loops smoothly from frame 7 back to 1
27 GitLab: holds a tiny toy rocket on the open palm, it lifts off in a puff of smoke, looks up after it with a grin
28 Meeting notes: writes quickly into a small notebook with a quill, tears out the page and hands it to the viewer
```

If one frame is off, say so: "3 again, frame 5 has a third arm".

# One at a time

In more detail, frame by frame. The copy button on each slot gives you the same text.

## Everyday

### Just floating

```
Using exactly the character in the picture, make one sprite sheet for a short animation: a calm idle loop.

- Wide image, 2048 x 1024: 4 columns by 2 rows of equal cells. No lines, numbers or text.
- 7 frames, left to right, top to bottom. The 8th cell, bottom right, stays empty: only background.
- Same face, hair, outfit, colours and outlines in every frame. Whole body visible and always the same size, about 60% of the cell height, so there is room for props and jumps. The feet stay on the same spot unless the action jumps.
- Nothing crosses into the next cell.
- Modern 2D cartoon, clean outlines, flat colours with one soft shadow tone, as in the picture. No pixel art, no 3D, no blur.
- Slashes, sparks, smoke and light are solid shapes with crisp edges, never see-through.
- Background: one flat pure green #00FF00, no ground shadow. Use that green nowhere else.

Frames:
1. neutral
2. breathing in, head and shoulders slightly up
3. highest point of the breath
4. breathing out, hair and clothes drift slightly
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

### Recording

```
Using exactly the character in the picture, make one sprite sheet for a short animation: listening closely, as a seamless loop. One hand is cupped behind the ear in every frame.

- Wide image, 2048 x 1024: 4 columns by 2 rows of equal cells. No lines, numbers or text.
- 7 frames, left to right, top to bottom. The 8th cell, bottom right, stays empty: only background.
- Same face, hair, outfit, colours and outlines in every frame. Whole body visible and always the same size, about 60% of the cell height, so there is room for props and jumps. The feet stay on the same spot unless the action jumps.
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
Using exactly the character in the picture, make one sprite sheet for a short animation: noticing it is time to go home.

- Wide image, 2048 x 1024: 4 columns by 2 rows of equal cells. No lines, numbers or text.
- 7 frames, left to right, top to bottom. The 8th cell, bottom right, stays empty: only background.
- Same face, hair, outfit, colours and outlines in every frame. Whole body visible and always the same size, about 60% of the cell height, so there is room for props and jumps. The feet stay on the same spot unless the action jumps.
- Nothing crosses into the next cell.
- Modern 2D cartoon, clean outlines, flat colours with one soft shadow tone, as in the picture. No pixel art, no 3D, no blur.
- Slashes, sparks, smoke and light are solid shapes with crisp edges, never see-through.
- Background: one flat pure green #00FF00, no ground shadow. Use that green nowhere else.

Frames:
1. neutral
2. looking at a pocket watch
3. one eyebrow raised at the viewer, still holding the watch
4. putting on a small shoulder bag
5. waving, hand to the left
6. waving, hand to the right
7. waving, warm smile
```

## Big moments

### Big task added

```
Using exactly the character in the picture, make one sprite sheet for a short animation: two fast crossing slashes.

- Wide image, 2048 x 1024: 4 columns by 2 rows of equal cells. No lines, numbers or text.
- 7 frames, left to right, top to bottom. The 8th cell, bottom right, stays empty: only background.
- Same face, hair, outfit, colours and outlines in every frame. Whole body visible and always the same size, about 60% of the cell height, so there is room for props and jumps. The feet stay on the same spot unless the action jumps.
- Nothing crosses into the next cell.
- Modern 2D cartoon, clean outlines, flat colours with one soft shadow tone, as in the picture. No pixel art, no 3D, no blur.
- Slashes, sparks, smoke and light are solid shapes with crisp edges, never see-through.
- Background: one flat pure green #00FF00, no ground shadow. Use that green nowhere else.
- Weapons: a slim silver sword appears in the right hand and the dagger from the belt goes into the left. No blood.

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
- Nothing crosses into the next cell.
- Modern 2D cartoon, clean outlines, flat colours with one soft shadow tone, as in the picture. No pixel art, no 3D, no blur.
- Slashes, sparks, smoke and light are solid shapes with crisp edges, never see-through.
- Background: one flat pure green #00FF00, no ground shadow. Use that green nowhere else.
- Weapons: a slim silver sword appears in the right hand and the dagger from the belt goes into the left. No blood.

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
- Nothing crosses into the next cell.
- Modern 2D cartoon, clean outlines, flat colours with one soft shadow tone, as in the picture. No pixel art, no 3D, no blur.
- Slashes, sparks, smoke and light are solid shapes with crisp edges, never see-through.
- Background: one flat pure green #00FF00, no ground shadow. Use that green nowhere else.
- Weapons: a slim silver sword appears in the right hand and the dagger from the belt goes into the left. No blood.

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
- Nothing crosses into the next cell.
- Modern 2D cartoon, clean outlines, flat colours with one soft shadow tone, as in the picture. No pixel art, no 3D, no blur.
- Slashes, sparks, smoke and light are solid shapes with crisp edges, never see-through.
- Background: one flat pure green #00FF00, no ground shadow. Use that green nowhere else.
- Weapons: a slim silver sword appears in the right hand and the dagger from the belt goes into the left. No blood.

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
- Nothing crosses into the next cell.
- Modern 2D cartoon, clean outlines, flat colours with one soft shadow tone, as in the picture. No pixel art, no 3D, no blur.
- Slashes, sparks, smoke and light are solid shapes with crisp edges, never see-through.
- Background: one flat pure green #00FF00, no ground shadow. Use that green nowhere else.
- Weapons: a slim silver sword appears in the right hand and the dagger from the belt goes into the left. No blood.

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
- Nothing crosses into the next cell.
- Modern 2D cartoon, clean outlines, flat colours with one soft shadow tone, as in the picture. No pixel art, no 3D, no blur.
- Slashes, sparks, smoke and light are solid shapes with crisp edges, never see-through.
- Background: one flat pure green #00FF00, no ground shadow. Use that green nowhere else.
- Weapons: a slim silver sword appears in the right hand and the dagger from the belt goes into the left. No blood.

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
- Nothing crosses into the next cell.
- Modern 2D cartoon, clean outlines, flat colours with one soft shadow tone, as in the picture. No pixel art, no 3D, no blur.
- Slashes, sparks, smoke and light are solid shapes with crisp edges, never see-through.
- Background: one flat pure green #00FF00, no ground shadow. Use that green nowhere else.
- Weapons: a slim silver sword appears in the right hand and the dagger from the belt goes into the left. No blood.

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

### GitLab

```
Using exactly the character in the picture, make one sprite sheet for a short animation: launching a tiny rocket from the open palm.

- Wide image, 2048 x 1024: 4 columns by 2 rows of equal cells. No lines, numbers or text.
- 7 frames, left to right, top to bottom. The 8th cell, bottom right, stays empty: only background.
- Same face, hair, outfit, colours and outlines in every frame. Whole body visible and always the same size, about 60% of the cell height, so there is room for props and jumps. The feet stay on the same spot unless the action jumps.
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
