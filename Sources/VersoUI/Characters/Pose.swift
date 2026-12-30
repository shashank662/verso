import VersoCore
import Foundation

/// The occasions that can have an animation of their own. All but the first are optional: without one, the icon makes a
/// small hop instead.
enum Pose: String, CaseIterable, Identifiable, Sendable {
    case idle, speaking, paint, listening, idea, task, story, noted, reminder, done, leaving, send, paste, hello, held, doze
    case strike, finisher, bug, squash, guarding, cleared
    case news, good, trouble
    case price, site, page, json, feed, mail, gitlab, meeting, command, file, hook
    case christmas, newyear, sankranti, flag, holi, eid, rakhi, ganesh, dussehra, diwali

    var id: Self { self }
    /// A rising line must still rise.
    var isOneWay: Bool { self == .price }

    static let everyday: [Pose] = [.speaking, .paint, .listening, .idea, .task, .story, .noted, .reminder, .done, .leaving, .send, .paste, .hello, .held, .doze]
    /// The moments that deserve more than a nod.
    static let moves: [Pose] = [.strike, .finisher, .bug, .squash, .guarding, .cleared]
    static let alerts: [Pose] = [.news, .good, .trouble]
    static let watches: [Pose] = [.price, .site, .page, .json, .feed, .mail, .gitlab, .meeting, .command, .file, .hook]
    /// Everything that has a place under Animations in Settings.
    static let slots = everyday + moves + alerts + watches
    static let festive: [Pose] = [.christmas, .newyear, .sankranti, .flag, .holi, .rakhi, .ganesh, .dussehra, .diwali, .eid]

    var restKey: String { rawValue + ".rest" }

    /// The name makes room for two files in one folder. The pictures themselves tell us which one it is.
    static func sheet(_ name: String) -> (pose: Pose, resting: Bool)? {
        let word = name.lowercased().trimmingCharacters(in: .whitespaces)
        if let pose = Pose(rawValue: word) { return (pose, false) }
        guard word.hasSuffix("rest"), let separator = word.dropLast(4).last, "- ._".contains(separator),
              let pose = Pose(rawValue: String(word.dropLast(5))), festive.contains(pose) else { return nil }
        return (pose, true)
    }

    var title: String {
        switch self {
        case .idle: "Just floating"
        case .speaking: "Speaking"
        case .paint: "Painting his words"
        case .listening: "Recording"
        case .idea: "Idea saved"
        case .task: "Task added"
        case .story: "Story added"
        case .noted: "Reminder set"
        case .reminder: "Reminder rings"
        case .done: "Ticked off"
        case .leaving: "Logging out?"
        case .send: "Sent to iPhone"
        case .paste: "Pasted"
        case .hello: "You’re back"
        case .held: "Being carried"
        case .doze: "Nobody around"
        case .strike: "Big task added"
        case .finisher: "Big task done"
        case .bug: "Bug added"
        case .squash: "Bug fixed"
        case .guarding: "Watch added"
        case .cleared: "Day cleared"
        case .news: "Any alert"
        case .good: "Good news"
        case .trouble: "Trouble"
        case .price: "Price"
        case .site: "Site"
        case .page: "Web page"
        case .json: "JSON value"
        case .feed: "Feed"
        case .mail: "Mail"
        case .gitlab: "GitLab"
        case .meeting: "Meeting notes"
        case .command: "Command"
        case .file: "File"
        case .hook: "Your scripts"
        case .flag: "Flag of India"
        case .christmas: Festival.christmas.title
        case .newyear: Festival.newyear.title
        case .sankranti: Festival.sankranti.title
        case .holi: Festival.holi.title
        case .eid: Festival.eid.title
        case .rakhi: Festival.rakhi.title
        case .ganesh: Festival.ganesh.title
        case .dussehra: Festival.dussehra.title
        case .diwali: Festival.diwali.title
        }
    }

    var symbol: String {
        switch self {
        case .idle: "wind"
        case .speaking: "text.bubble"
        case .paint: "paintbrush.pointed"
        case .listening: "mic"
        case .idea: "lightbulb"
        case .task: "checkmark.square"
        case .story: "book"
        case .noted: "bell.badge"
        case .reminder: "bell"
        case .done: "party.popper"
        case .leaving: "figure.walk"
        case .send: "paperplane"
        case .paste: "doc.on.clipboard"
        case .hello: "hand.wave"
        case .held: "hand.draw"
        case .doze: "moon.zzz"
        case .strike: "bolt"
        case .finisher: "trophy"
        case .bug: "ant"
        case .squash: "checkmark.shield"
        case .guarding: "eye"
        case .cleared: "sparkles"
        case .news: "envelope"
        case .good: "hand.thumbsup"
        case .trouble: "exclamationmark.triangle"
        case .price: WatchDraft.Kind.price.symbol
        case .site: WatchDraft.Kind.site.symbol
        case .page: WatchDraft.Kind.page.symbol
        case .json: WatchDraft.Kind.json.symbol
        case .feed: WatchDraft.Kind.feed.symbol
        case .mail: WatchDraft.Kind.mail.symbol
        case .gitlab: WatchDraft.Kind.gitlab.symbol
        case .meeting: WatchDraft.Kind.wispr.symbol
        case .command: WatchDraft.Kind.command.symbol
        case .file: WatchDraft.Kind.file.symbol
        case .hook: WatchDraft.Kind.hook.symbol
        case .christmas: "snowflake"
        case .newyear: "party.popper"
        case .sankranti: "wind"
        case .flag: "flag"
        case .holi: "paintpalette"
        case .eid: "moon.stars"
        case .rakhi: "gift"
        case .ganesh: "leaf"
        case .dussehra: "flame"
        case .diwali: "light.max"
        }
    }

    /// Nobody wants to be kept from working. However long an animation is, it is over after this many seconds.
    static let longest = 3.4

    /// How often it plays. nil keeps going until something else happens.
    var rounds: Int? {
        switch self {
        case .idle, .speaking, .listening, .held, .doze: nil
        // One is enough for everything that tells a little story. Nobody goes home twice.
        default: 1
        }
    }

    /// Seconds for each of the seven frames. Empty when they can simply follow each other.
    var beats: [Double] {
        switch self {
        case .strike: [0.20, 0.26, 0.08, 0.08, 0.24, 0.40, 0.30]
        case .finisher: [0.20, 0.28, 0.26, 0.34, 0.40, 0.45, 0.30]
        case .bug: [0.18, 0.45, 0.26, 0.26, 0.26, 0.34, 0.55]
        case .squash: [0.16, 0.34, 0.10, 0.36, 0.24, 0.30, 0.35]
        case .guarding: [0.18, 0.24, 0.30, 0.45, 0.55, 0.55, 0.35]
        case .cleared: [0.22, 0.14, 0.18, 0.34, 0.34, 0.75, 0.50]
        case .trouble: [0.14, 0.60, 0.22, 0.16, 0.24, 0.32, 0.40]
        case .reminder: [0.18, 0.26, 0.48, 0.62, 0.62, 0.44, 0.30]
        // As long as it takes for the paint to appear.
        case .paint: [0.12, 0.16, 0.10, 0.14, 0.14, 0.24, 0.60]
        // Time to see the watch, the wave and the way out.
        case .leaving: [0.40, 0.35, 0.55, 0.40, 0.40, 0.35, 0.45]
        case .send: [0.18, 0.26, 0.34, 0.34, 0.10, 0.40, 0.45]
        // Somebody is in the middle of typing.
        case .paste: [0.10, 0.14, 0.12, 0.12, 0.18, 0.20, 0.24]
        case .held: [0.16, 0.13, 0.16, 0.13, 0.13, 0.16, 0.13]
        case .doze: [0.60, 0.40, 0.70, 0.80, 0.40, 0.35, 0.45]
        case .christmas, .newyear, .sankranti, .flag, .holi, .eid, .rakhi, .ganesh, .dussehra, .diwali: [0.34, 0.42, 0.46, 0.48, 0.48, 0.50, 0.62]
        case .idle, .speaking, .listening, .idea, .task, .story, .noted, .done, .hello, .news, .good, .price, .site, .page, .json, .feed, .mail, .gitlab, .meeting, .command, .file, .hook: []
        }
    }

    /// Which animations fit a new card, the most particular first.
    static func candidates(adding kind: IssueKind, _ priority: Priority) -> [Pose] {
        let own: Pose? = switch kind { case .bug: .bug; case .story: .story; case .task: nil }
        return [priority >= .high ? .strike : nil, own, .task].compactMap { $0 }
    }

    /// Which fit a finished one. Finishing the last thing that was due beats everything else.
    static func candidates(finishing kind: IssueKind, _ priority: Priority, clearsDay: Bool) -> [Pose] {
        [clearsDay ? .cleared : nil, priority >= .high ? .finisher : nil, kind == .bug ? .squash : nil, .done].compactMap { $0 }
    }

    /// Which animations fit an alert, the most particular first: its kind of watch, then its mood, then any alert. When something
    /// is wrong, that comes before everything else: nobody wants to see a rocket take off because a pipeline has failed.
    static func candidates(for alert: Alert, source: WatchSource?) -> [Pose] {
        let kind: Pose? = source.map {
            switch $0 {
            case .price: .price
            case .site: .site
            case .page: .page
            case .json: .json
            case .feed: .feed
            case .mail: .mail
            case .gitlab, .github, .notion: .gitlab
            case .wispr: .meeting
            case .command: .command
            case .file: .file
            case .hook: .hook
            }
        }
        let mood: Pose? = switch alert.level { case .good: .good; case .warning: .trouble; case .info: nil }
        return (alert.level == .warning ? [mood, kind, .news] : [kind, mood, .news]).compactMap { $0 }
    }

    // MARK: Prompts for image generators

    /// What happens, and frame by frame.
    private var script: (action: String, frames: [String]) {
        switch self {
        case .idle:
            ("a calm idle loop", ["neutral", "breathing in, chest filling, head almost still", "chest full, shoulders slightly up", "breathing out slowly, shoulders settling", "neutral again", "eyes half closed", "eyes closed"])
        case .speaking:
            ("talking to the viewer, as a seamless loop. One hand gestures along at chest height in every frame", ["mouth closed, friendly look", "mouth half open, eyebrows slightly up", "mouth wide open as in “ah”, hand opens towards the viewer", "mouth small and round as in “oh”", "mouth half open, a small nod down", "mouth wide open in a smile, hand turns", "mouth almost closed, back to frame 1"])
        case .paint:
            ("painting a broad stroke into the air above", ["neutral, a wide flat paintbrush appears in the right hand", "leaning to the left, the brush raised above the left shoulder, wet with dark blue paint", "sweeping the brush over the head to the right, a short dark blue stroke follows it", "the arm stretched far to the right, the stroke above the head at its longest", "sweeping back to the left, a few drops of dark blue paint fly off", "a last flick, the brush points up, eyes on the work", "the brush lowered, the free hand invites the viewer to look up, no paint left in the air"])
        case .send:
            ("sending off a paper plane", ["neutral, holding a sheet of paper", "folding it in half", "holding up a small white paper plane", "the arm drawn back, one eye closed, aiming up to the right", "throwing it, the arm stretched out", "the plane high up on the right with a short dotted trail, eyes following it", "one hand shading the eyes, smiling after it, the plane is gone"])
        case .paste:
            ("putting a small sheet of paper where it belongs, quickly and with this character's own signature power or tool", ["neutral, a small white sheet of paper appears at one side", "getting ready, the signature power or tool gathers", "it takes hold of the sheet", "the sheet races to the right", "the sheet is in place on the right with a small burst in this character's own style", "the burst is fading, a satisfied look", "neutral, nothing left in the air"])
        case .hello:
            ("greeting somebody who has come back", ["looking to the side, lost in thought", "noticing the viewer, eyes widen", "a bright smile, standing up straight", "one arm raised and waving, the hand to the left", "waving, the hand to the right", "a small bow, a hand on the chest", "neutral, friendly look"])
        case .held:
            ("travelling to the right of the picture in the way this character would, as a seamless loop: flying, leaping, gliding, or swinging on a line held in the raised hand. The whole body turned to the right, the pose the same in every frame, the head always the same size, the feet touch nothing. Only the weight moves: both legs and the clothes swing together, a little later than the body, and nobody pedals", ["legs and clothes trailing a little behind, to the left", "the body rises, legs and clothes swing back", "legs and clothes farthest back", "the body at its highest, the legs come forward", "legs and clothes hang straight down", "the legs a little ahead, to the right", "almost back to frame 1"])
        case .doze:
            ("dozing off on both feet, as a seamless loop. Both hands rest on a walking cane in front in every frame", ["eyes closed, head upright, peaceful", "the head begins to sink", "the chin almost on the chest, a tiny round bubble at the nose", "the head at its lowest, the bubble at its largest", "the head comes up a little, the bubble shrinks", "one eye opens a crack, the bubble is gone", "eyes closed again, almost back to frame 1"])
        case .listening:
            ("listening closely, as a seamless loop. One hand is cupped behind the ear in every frame", ["leaning in a little, attentive", "nodding down slightly", "lowest point of the nod", "coming back up", "eyes a little wider, very interested", "eyes half closed", "almost back to frame 1"])
        case .idea:
            ("having a bright idea", ["neutral, thinking", "looking up", "eyes widen, one finger starts to rise", "finger up, a small glowing light bulb appears above the head", "the bulb shines brightly, big smile", "the bulb fades", "neutral, pleased"])
        case .task:
            ("writing something down", ["taking out a small notebook and a pencil", "opening the notebook", "writing, pencil on the left of the page", "writing, pencil on the right of the page", "a last firm stroke", "closing the notebook with a nod", "neutral"])
        case .story:
            ("planning something bigger with a map", ["neutral", "taking out a rolled map", "unrolling it with both hands", "studying the map, eyes moving over it", "pointing to one spot on the map", "rolling it up again", "neutral, determined"])
        case .noted:
            ("tying a ribbon around a finger so as not to forget", ["neutral", "pulling out a short red ribbon", "winding it around one raised finger", "tying a small bow", "holding the finger with the bow up to the viewer", "tapping the side of the head with that finger, a wink", "neutral"])
        case .reminder:
            ("holding up a ringing alarm clock", ["neutral", "remembering something, eyebrows up", "holding up a small round alarm clock", "the clock shakes to the left, short motion lines around it", "the clock shakes to the right, short motion lines around it", "pointing at the clock with the other hand", "lowering the clock"])
        case .done:
            ("celebrating something finished", ["crouching slightly, about to jump", "jumping, arms going up", "highest point, one fist in the air, a few pieces of confetti", "coming down, confetti falling", "landing softly", "thumbs up and a wide smile", "neutral, happy"])
        case .leaving:
            ("going home after work, wearing a small backpack in every frame", ["checking a wristwatch", "eyebrows raised, it is late", "a friendly wave", "turning to the right, ready to go", "setting off to the right in the way this character travels, or stepping into its own kind of portal", "well on the way, clothes and backpack trailing behind", "looking back over the shoulder, one last wave"])
        case .news:
            ("bringing a message", ["neutral", "perking up", "holding up a small sealed envelope", "waving the envelope to the left", "waving the envelope to the right", "holding it out towards the viewer", "neutral, waiting for a reaction"])
        case .good:
            ("sharing good news", ["neutral", "a smile begins", "hands come together in delight", "arms open, small golden sparkles around", "thumbs up, sparkles at their brightest", "sparkles fade", "neutral, satisfied"])
        case .trouble:
            ("blocking a sudden attack from the side", ["neutral, then startled, eyes wide, a red exclamation mark above the head", "the weapons appear, turning towards the danger", "both blades crossed in front of the body, braced", "a blow hits the crossed blades, big sparks", "pushed back a little, knees bent, holding firm", "pushing forward, throwing the blow off", "on guard, sword pointing towards the danger"])
        case .strike:
            ("two fast crossing slashes", ["neutral", "the weapons appear, body turned away and coiled, about to strike", "a wide slash from top left to bottom right, a white arc follows the blade", "a slash from top right to bottom left, a white X hangs in the air", "holding the end of the slash, low and wide, the X breaks into sparks", "standing up, sword pointing forward", "neutral, confident smile"])
        case .finisher:
            ("a leaping finishing strike", ["crouching low, the sword drawn back", "leaping, sword raised overhead with both hands", "highest point of the leap, sword held high, a glint on the blade", "coming straight down, blade first, a white arc behind it", "landing on one knee, the blade hits the ground in a burst of golden light", "still on one knee, golden sparks rising", "standing proudly, sword resting on the shoulder"])
        case .bug:
            ("facing a small round cartoon beetle", ["neutral, looking down at a small beetle at the edge of the cell", "one eyebrow up, the weapons appear", "dropping into a low guard", "the beetle rears up, the sword is levelled at it", "circling the tip of the sword, eyes narrowed", "the beetle shrinks back", "on guard, a small challenging smile"])
        case .squash:
            ("slicing a small round cartoon beetle, which pops into smoke", ["on guard, the beetle in front", "drawing the sword back", "lunging forward, a white arc cuts across the beetle", "the beetle pops into a puff of grey smoke", "holding the lunge, the smoke drifts apart", "standing up, flicking the blade clean", "neutral, pleased"])
        case .guarding:
            ("taking up watch", ["neutral", "the sword appears, held upright in front of the face as a salute", "a bright glint runs up the blade", "sweeping the sword down to the side", "on guard, looking left", "on guard, looking right", "standing watch, both hands resting on the pommel of the sword"])
        case .cleared:
            ("putting the weapons away after a day well spent", ["standing with both blades in hand", "twirling the sword, a white circle traces its tip", "the twirl continues on the other side", "sliding the blades back into place", "one hand on the chest, a bow begins", "bowing deeply", "standing up again, warm smile, golden sparkles around"])
        case .price:
            ("watching a price move", ["holding a small blank chart board", "a line starts to climb on the board", "the line climbs higher", "the line reaches the top, eyes widen", "a gold coin pops up", "catching the coin", "holding the coin up, pleased"])
        case .site:
            ("dealing with an unplugged cable", ["holding two ends of a loose cable", "looking at one end, puzzled", "looking at the other end", "bringing the two ends together", "plugging them together, a small spark", "a soft glow runs along the cable", "nodding, all good"])
        case .page:
            ("spotting a change on a page", ["holding a sheet of paper", "raising a magnifying glass", "moving the glass across the paper to the left", "moving it to the right", "stopping, eyes wide, one spot on the paper glows", "pointing at the glowing spot", "holding the paper towards the viewer"])
        case .json:
            ("examining a small glowing number tile", ["a blank glowing tile floats above the open hand", "the tile turns slowly to the side", "the tile seen from its edge", "the tile turns back, now in a different colour", "eyebrows go up", "tapping the tile with one finger", "the tile settles, a nod"])
        case .feed:
            ("catching a newspaper", ["looking up", "a rolled newspaper flies in from the side", "reaching for it", "catching it", "unfolding it", "reading, eyebrows up", "holding it up towards the viewer"])
        case .mail:
            ("receiving a letter", ["looking up, one hand ready", "a sealed envelope flutters down from above", "catching it between two fingers", "breaking the seal with the thumb", "unfolding the letter", "reading the first line, eyebrows up", "holding the letter out towards the viewer"])
        case .gitlab:
            ("launching a tiny rocket from the open palm", ["neutral, a tiny toy rocket stands on the open palm", "leaning in, a small spark at the rocket's end", "smoke puffs out around the hand", "the rocket lifts off, eyes follow it", "the rocket high above, a thin trail of smoke", "shielding the eyes with one hand, looking up, a grin", "neutral, proud"])
        case .meeting:
            ("handing over the minutes of a meeting", ["neutral, holding a small closed notebook and a quill", "opening the notebook", "writing quickly, the quill on the left of the page", "writing, the quill on the right of the page", "a last firm full stop, a nod", "tearing out the page with a flourish", "holding the page out towards the viewer, friendly look"])
        case .command:
            ("finishing work on a small laptop", ["sitting with a small laptop, typing with the left hand", "typing with the right hand", "typing with the left hand, focused", "one last key pressed firmly", "the screen glows", "looking up from the laptop", "turning the laptop towards the viewer"])
        case .file:
            ("a folder springing open", ["holding a closed folder", "the folder bulges a little", "the folder springs open, startled look", "a few sheets of paper fly out", "catching one sheet", "looking at the sheet", "showing the sheet to the viewer"])
        case .hook:
            ("receiving a parcel", ["looking up, hands ready", "a small parcel drops in from above", "catching it, knees bend a little", "shaking it gently next to the ear", "opening the lid, warm light shines out", "looking inside, delighted", "holding the open parcel towards the viewer"])
        case .christmas:
            ("celebrating Christmas", ["putting on a red hat with a white bobble", "the hat on the head, holding up a small present with a golden ribbon", "shaking the present next to the ear, curious", "the lid flies off, golden stars burst out", "arms wide open, golden stars all around", "a hand on the chest, bowing, the hat still on", "standing up again, warm smile, the hat still on"])
        case .newyear:
            ("greeting the new year", ["holding a small golden party popper", "pulling its string, eyes shut tight", "streamers and confetti shoot up", "looking up in delight, confetti all around", "holding up a glass", "raising the glass to the viewer, a wink", "neutral, a paper streamer over one shoulder"])
        case .sankranti:
            ("flying a small red and yellow diamond kite, which always stays close by", ["holding the kite in one hand and a wooden spool of string in the other", "throwing the kite up", "leaning back, both hands on the string, the kite above", "the kite swings to the left, pulling to the left", "the kite swings to the right, pulling to the right", "winding the string onto the spool, looking up", "the kite back under the arm, happy"])
        case .flag:
            ("honouring the flag of India. It is saffron on top, white with a small navy blue wheel in the middle and dark green #0B6623 at the bottom", ["standing straight with a short pole, the small flag is rolled up", "the flag unrolls", "the flag is open and waves to the left", "the flag waves to the right, the free hand rises", "a crisp salute next to the waving flag", "still saluting, a proud smile", "the hand is lowered, the flag hangs calmly"])
        case .holi:
            ("playing with coloured powder", ["holding a small bowl of pink powder", "taking a handful, a cheeky grin", "throwing it up, a cloud of pink powder", "clouds of pink, yellow and blue all around", "a splash of yellow hits the shoulder, surprised", "laughing, spots of colour on face and coat", "arms open, still full of colour, happy"])
        case .eid:
            ("wishing a blessed Eid", ["holding a small brass lantern, not lit", "the lantern lights up with a warm glow", "holding the lantern high, looking up", "a golden crescent moon appears above", "small golden stars around the crescent", "a hand on the chest and a slight bow, the lantern in the other hand", "neutral with the glowing lantern, warm smile"])
        case .rakhi:
            ("being given a festive thread for the wrist", ["holding out one wrist", "a red and gold thread wraps around it", "the thread is tied in a bow", "a golden flower on it shines", "holding the wrist up proudly", "offering a small box of sweets to the viewer", "neutral, the thread still on, happy"])
        case .ganesh:
            ("celebrating with marigolds and sweets. A garland of orange marigolds hangs around the neck in every frame", ["neutral, holding a brass plate of small white dumplings", "taking a handful of petals", "tossing the petals into the air", "petals coming down all around, looking up", "palms pressed together, the head bowed", "taking a bite of a dumpling, eyes closed with joy", "offering the plate to the viewer"])
        case .dussehra:
            ("shooting a glowing arrow into the sky", ["a wooden bow in the left hand", "laying an arrow on the string", "the bow drawn, aiming up, the tip of the arrow glows", "letting go, the arrow is gone, the string still shakes", "looking up, a golden burst above", "golden sparks rain down", "the bow over the shoulder, a satisfied nod"])
        case .diwali:
            ("lighting lamps for Diwali", ["a small clay lamp on the open palm", "lighting its wick with a match", "the flame is lit, warm light on the face", "kneeling, setting the lamp down next to two others", "standing, holding up a sparkler", "swinging the sparkler, it draws a ring of golden stars", "palms pressed together between the burning lamps"])
        }
    }

    /// The poses with weapons in hand.
    private var isFight: Bool { Self.moves.contains(self) || self == .trouble }

    /// The rules that make a sheet easy to cut up: they are the same for a single sheet and for a whole set.
    private static let look = """
        - Same face, hair, outfit, colours and outlines in every frame. Whole body visible and always the same size, about 60% of the cell height, so there is room for props and jumps. The feet stay on the same spot unless the action jumps.
        - Turned slightly to the RIGHT of the picture. Whatever the character holds, uses or fights is on that side.
        - Nothing crosses into the next cell.
        - Modern 2D cartoon, clean outlines, flat colours with one soft shadow tone, as in the picture. No pixel art, no 3D, no blur.
        - Slashes, sparks, smoke and light are solid shapes with crisp edges, never see-through.
        - Background: one flat pure green #00FF00, no ground shadow. Use that green nowhere else.
        """
    private static let layout = """
        - Wide image, 2048 x 1024: 4 columns by 2 rows of equal cells. No lines, numbers or text.
        - 7 frames, left to right, top to bottom. The 8th cell, bottom right, stays empty: only background.
        """
    private static let weapons = "this character's own signature weapon or power, used instead wherever it says sword or blades"

    /// One sheet. Says nothing about who the character is, so it works with anyone's.
    ///
    /// Asks for seven frames and an empty last cell, because some generators stamp their mark there.
    var prompt: String {
        let script = script
        return """
        Using exactly the character in the picture, make one sprite sheet for a short animation: \(script.action).

        \(Self.layout)
        \(Self.look)\(isFight ? "\n- Weapons: \(Self.weapons). No blood." : "")

        Frames:
        \(script.frames.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n"))
        """
    }

    // MARK: At rest on special days

    private var gesture: String {
        switch self {
        case .christmas: "Christmas: a red hat with white trim and a white bobble, a small present with a golden ribbon held in both hands. Gesture: 4 lifts the present to one ear, curious. 5 shakes it, present and bobble swing left. 6 present and bobble swing right, a grin. 7 lowers it again."
        case .newyear: "New Year: a small shiny golden party hat, a paper streamer over one shoulder, a slim glass with a golden sparkling drink in one hand. Gesture: 4 raises the glass to the viewer. 5 the glass tips left, a few golden bubbles rise, a smile. 6 the glass tips right, a wide smile. 7 lowers it again."
        case .sankranti: "Makar Sankranti: a yellow scarf with red ends, a small red and yellow diamond kite on a short string. The kite floats right next to the head and is smaller than the head. Gesture: 4 tugs at the string. 5 the kite tips left, the eyes follow it. 6 the kite tips right, the eyes follow it. 7 the kite is calm again."
        case .flag: "Flag of India: a small flag on a short pole, held upright close to the shoulder. It is saffron on top, white with a small navy blue wheel in the middle and dark green #0B6623 at the bottom. A ribbon in the same three colours on the chest. Gesture: 4 the free hand goes to the heart. 5 the cloth waves up, a proud look. 6 the cloth waves down. 7 the hand is lowered again."
        case .holi: "Holi: pink, yellow and blue powder on hair, cheeks and clothes, a small bowl of pink powder in one hand. Gesture: 4 takes a pinch of powder. 5 a small pink puff hops from the fingers, delighted. 6 the puff is a little higher and rounder, laughing. 7 the hand is back at the bowl."
        case .rakhi: "Rakhi: a red and gold scarf, a red thread with a large golden flower around one wrist, held at chest height. Gesture: 4 raises the wrist and looks at it. 5 turns it left, a golden glint on the flower. 6 turns it right, a glint on its other side, a warm smile. 7 lowers it again."
        case .ganesh: "Ganesh Chaturthi: a garland of orange marigolds around the neck, a small brass plate of white modak dumplings in one hand. Gesture: 4 lifts one dumpling to the mouth. 5 chews with the left cheek full, eyes shut with joy. 6 chews with the right cheek full. 7 the hand is back at the plate, content."
        case .dussehra: "Dussehra: a red headband with a golden edge, a quiver of arrows on the back, a wooden bow held upright close to the body. Gesture: 4 takes an arrow from the quiver. 5 twirls it in the fingers, its golden tip points left. 6 the tip points right. 7 the arrow is back in the quiver."
        case .diwali: "Diwali: a red and gold scarf, a small burning clay lamp on the open palm at chest height, warm light on the face. Gesture: 4 the other hand comes up to shield the flame. 5 the flame leans left. 6 the flame leans right and is brighter, a warm smile. 7 the hand is lowered again."
        case .eid: "Eid: an embroidered white cap, a small brass lantern with a warm glow in one hand. Gesture: 4 lifts the lantern and looks at it. 5 the lantern swings left, its light glints. 6 it swings right, a warm smile. 7 lowers it again."
        default: ""
        }
    }

    private static let restingRules = """
        RULES FOR EVERY SHEET
        \(layout)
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
        """

    var restingPrompt: String {
        """
        The attached picture shows my character. Make one sprite sheet of exactly this character AT REST on a special day: standing calmly in a festive outfit, with one small gesture.

        \(Self.restingRules)

        \(gesture)
        """
    }

    static var allResting: String {
        """
        The attached picture shows my character. Make sprite sheets of exactly this character AT REST on special days: standing calmly in a festive outfit, with one small gesture. ONE sheet per message: make number 1 now, and each time I write a number, make that one. Never combine two.

        \(restingRules)

        SHEETS
        \(festive.enumerated().map { "\($0.offset + 1) \($0.element.gesture)" }.joined(separator: "\n"))
        """
    }

    // MARK: For an agent

    /// Those seen most often come first, so that it is fine to stop early.
    private static let bySight: [Pose] = [.speaking, .paint, .done, .task, .idea, .news, .good, .mail, .meeting, .gitlab, .leaving, .held, .listening, .noted, .send, .paste, .hello, .doze, .strike, .story]

    /// Everything somebody needs who makes the sheets with an image generator and can work with files on their own.
    static func brief(for poses: [Pose]) -> String {
        let ordered = bySight.filter(poses.contains) + poses.filter { !bySight.contains($0) }
        return """
        # Sprite sheets for a small animated character

        Make the \(ordered.count) sprite sheets below. Each one is a single picture with the seven frames of a short animation.

        ## The character

        The pictures in `reference` show it. Attach them every time you generate a picture, so that face, hair, outfit, colours and outlines stay exactly the same. The two examples also show what a finished sheet looks like. Only the thin lines between their cells should not be there.

        ## Every sheet

        - One wide PNG: 16:9 at the highest resolution you can get, at least 1600 pixels wide. 2:1 and 21:9 are fine too.
        - Exactly 4 columns and 2 rows of equal cells. Frames 1 to 4 on top, 5 to 7 below. The 8th cell, bottom right, stays empty: only background. No lines, numbers or text anywhere.
        \(look)
        - Seven clearly different poses that follow the steps one by one.

        ## How to go about it

        1. Make `speaking` first, save it as `sheets/speaking.png` and run `./check.sh`. It says OK, or what is wrong and how to fix it. What passes is also written into `preview` as an animated PNG, which any browser plays.
        2. Compare the preview with the reference. If it is not clearly the same character, make it again, even if the check says OK.
        3. Then make the others in this order. Run `./check.sh` after every few, and redo what it asks for.
        4. You are done when `./check.sh` says that all sheets work. Don't change anything outside this folder.

        ## The sheets
        \(ordered.enumerated().map { number, pose in
            "\n### \(number + 1). sheets/\(pose.rawValue).png\n\nThe character is \(pose.script.action).\(pose.isFight ? " Weapons: \(weapons). No blood." : "")\n\n"
                + pose.script.frames.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")
        }.joined(separator: "\n"))
        """
    }

    // MARK: One prompt for everything

    /// All but the idle loop, which comes first anyway. The ones seen most often lead, so that it is fine to stop early.
    static let set: [Pose] = [.strike, .finisher, .bug, .squash, .guarding, .trouble, .cleared, .reminder, .done, .news, .leaving, .listening, .idea, .task, .story, .noted, .good] + watches.filter { ![.gitlab, .meeting].contains($0) } + [.speaking, .gitlab, .meeting, .paint, .send, .paste, .hello, .held, .doze] + festive

    /// The action in one line.
    private var brief: String {
        switch self {
        case .idle: "breathes calmly and blinks once"
        case .speaking: "talks to the viewer, the mouth opens and closes in clearly different shapes, one hand gestures along, loops smoothly from frame 7 back to 1"
        case .paint: "sweeps a wide paintbrush over the head to the right and back, a dark blue stroke follows it, then lowers the brush and points up"
        case .send: "folds a sheet of paper into a small plane, aims and throws it up to the right, looks after it"
        case .paste: "sends a small sheet of paper to the right in one quick move with its own signature power or tool, a small burst where it lands"
        case .hello: "looks up from a daydream, smiles, waves and bows a little"
        case .held: "travels to the right in its own way (flies, leaps, glides or swings on a line), the same pose throughout, both legs and the clothes swing together a little late, nobody pedals, loops smoothly from frame 7 back to 1"
        case .doze: "both hands on a walking cane, dozes off standing up, the head sinks and comes back up, a small bubble at the nose grows and shrinks, loops smoothly from frame 7 back to 1"
        case .listening: "a hand cupped behind the ear in every frame, nods slowly, loops smoothly from frame 7 back to 1"
        case .idea: "looks up, raises a finger, a light bulb lights up above the head"
        case .task: "takes out a notebook, writes a line, snaps it shut"
        case .story: "unrolls a map, studies it, points to a spot on it"
        case .noted: "ties a red ribbon around one finger and holds it up"
        case .reminder: "holds up a small round alarm clock that shakes left and right, points at it"
        case .done: "jumps with a fist in the air, confetti, lands with a thumbs up"
        case .leaving: "backpack on, checks a watch, waves, then sets off to the right the way it travels or through its own portal, one last wave over the shoulder, always the same size"
        case .strike: "two fast crossing slashes leave a white X in the air, then points the sword forward"
        case .finisher: "leaps with the sword overhead, crashes down on one knee in a burst of golden light, rises proudly"
        case .bug: "a small round cartoon beetle crawls in, drops into a low guard and aims the sword at it"
        case .squash: "lunges and slices the cartoon beetle, it pops into grey smoke, flicks the blade clean"
        case .guarding: "salutes with the sword upright before the face, a glint runs up the blade, then stands guard looking left and right"
        case .cleared: "twirls the sword, puts both blades away, bows with a hand on the chest"
        case .news: "holds up a sealed envelope, waves it, offers it to the viewer"
        case .good: "delighted, opens the arms wide, golden sparkles all around"
        case .trouble: "startled, a red exclamation mark above the head, crosses both blades to block a blow, sparks fly"
        case .price: "holds a small chart board, its line climbs, catches a gold coin that pops out"
        case .site: "plugs the two ends of a loose cable together, a spark, a nod"
        case .page: "moves a magnifying glass over a sheet of paper, finds a bright spot"
        case .json: "a small blank glass tile turns above the open hand and changes colour"
        case .feed: "catches a rolled newspaper, unfolds it, reads with raised eyebrows"
        case .mail: "catches a letter that flutters down, opens it, reads the first line with raised eyebrows"
        case .gitlab: "holds a tiny toy rocket on the open palm, it lifts off in a puff of smoke, looks up after it with a grin"
        case .meeting: "writes quickly into a small notebook with a quill, tears out the page and hands it to the viewer"
        case .command: "sits typing on a small laptop, presses one last key, turns the screen to the viewer"
        case .file: "a closed folder springs open, papers fly out, catches one"
        case .hook: "catches a small parcel from above, opens it, warm light on the face"
        case .christmas: "puts on a red hat with a white bobble, holds up a small present with a golden ribbon, shakes it next to the ear, the lid flies off and golden stars burst out, bows with the hat still on"
        case .newyear: "pulls the string of a golden party popper with eyes shut tight, streamers and confetti shoot up, looks up in delight, raises a glass to the viewer"
        case .sankranti: "throws up a small red and yellow diamond kite, leans back with both hands on the string, the kite swings left, then right, winds the string onto a wooden spool"
        case .flag: "unrolls a small flag of India on a short pole, saffron on top, white with a small navy blue wheel, dark green #0B6623 at the bottom, it waves, a crisp salute, a proud smile"
        case .holi: "throws a handful of pink powder into the air, clouds of pink, yellow and blue, a splash hits the shoulder, laughs with spots of colour on face and coat"
        case .eid: "lights a small brass lantern, holds it high, a golden crescent moon and stars appear above, a hand on the chest and a slight bow"
        case .rakhi: "a red and gold thread is tied around the wrist, its golden flower shines, holds the wrist up proudly, offers a small box of sweets"
        case .ganesh: "a garland of orange marigolds around the neck, tosses petals into the air, palms pressed together with the head bowed, offers a brass plate of small white dumplings"
        case .dussehra: "lays an arrow on a wooden bow, its tip glows, shoots it up out of sight, golden sparks rain down, a satisfied nod"
        case .diwali: "lights a small clay lamp on the open palm, sets it down next to two others, swings a sparkler that draws a ring of golden stars, palms pressed together between the lamps"
        }
    }

    /// One message to start with. After that a number is enough for each sheet, since picture generators make one at a time.
    static var promptForAll: String {
        """
        The attached picture shows my character. Make animations of exactly this character, as sprite sheets. ONE sheet per message: make number 1 now, and each time I write a number, make that one. Never combine two.

        RULES FOR EVERY SHEET
        \(layout)
        - Frame 1 is a neutral stance, 2 winds up, 3 to 5 are the action in clearly different poses, 6 recovers, 7 is neutral again.
        \(look)
        - Sheets marked [FIGHT]: \(weapons). It appears in frame 2. No blood. In all other sheets there are no weapons in the hands.

        SHEETS
        \(set.enumerated().map { "\($0.offset + 1) \($0.element.isFight ? "[FIGHT] " : "")\($0.element.title): \($0.element.brief)" }.joined(separator: "\n"))
        """
    }
}

extension Festival {
    var pose: Pose { switch self { case .republic, .independence: .flag; default: Pose(rawValue: rawValue) ?? .good } }

    /// The colour of its greeting.
    var tint: UInt32 {
        switch self {
        case .newyear: 0xFFD166
        case .sankranti: 0xFFC53A
        case .republic, .independence: 0xFF9933
        case .holi: 0xFF2E93
        case .eid: 0xF7CE68
        case .rakhi: 0xE8364F
        case .ganesh: 0xFF9A1F
        case .dussehra: 0xFFB347
        case .diwali: 0xFFB03A
        case .christmas: 0xE8364F
        }
    }
}
