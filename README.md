# Puls

A Mac app to perform with: two DJ decks, synths, drum pads with a pattern sequencer, live instrument
input and effects. The screen itself is the stage: every knob, key and sound turns into light in the
visuals behind the controls.

![The sequencer's ALL page: every track on one ruler](docs/images/sequencer-all.png)

## Contents

- [Running it](#running-it)
- [What is in it](#what-is-in-it)
- [Where things are in this repository](#where-things-are-in-this-repository)
- [Projects](#projects)
- [The sequencer](#the-sequencer)
- [Pads](#pads)
- [Outs, instruments, inputs and routing](#outs-instruments-inputs-and-routing)
- [Moving and sizing blocks](#moving-and-sizing-blocks)
- [Code files and Claude](#code-files-and-claude)
- [Plug-ins (Audio Unit and VST3)](#plug-ins-audio-unit-and-vst3)
- [Tests](#tests)
- [Making a release](#making-a-release)
- [How moving parts are drawn](#how-moving-parts-are-drawn)
- [License](#license)

## Running it

**Ready to open:** take the newest zip from [Releases](https://github.com/vedatugur/puls/releases). It runs on Macs with
Apple Silicon or Intel, with macOS 15 or later. Puls is not signed with a paid Apple developer account, so the
first time macOS refuses to open it: go to **System Settings → Privacy & Security** and press **Open Anyway**.

**From the source:**

Needs macOS 15 or later and the Xcode command-line tools. No outside libraries are fetched: what the app
uses from others is in `Vendor/`.

```bash
./scripts/build-app.sh
```

```bash
open build/Puls.app
```

To try it without any music files, pick **▶ Show** in the **PLAY** menu of the top bar: the app plays a
two-minute melodic techno piece on its own decks, synth and effects, and the controls move on screen by
themselves. To start it when the app opens:

```bash
open build/Puls.app --args --show
```

**Which show** in the PLAY menu picks the show; the choice is remembered and **▶ Show** (or a MIDI control
or key bound to it with LEARN) always starts it. The built-in ones:

| File | What |
| --- | --- |
| `show` | Two minutes of melodic techno, 124 BPM, A minor: two decks, arpeggio, effects |
| `show-psy-violin` | Seven minutes, 145 BPM, A minor: real drums (acoustic kit, orchestral drums), a rolling bass with a sub under it, solo violin, two choirs, an acid line, all on one eight-bar melody and an eight-bar chord loop (Am · F · G · Am · Am · F · Dm · Am). The sounds are real recordings (Kontakt) when these saved sounds are on the Mac: `Solo Violin`, `Choir Aa`, `Choir Oo`, `Acoustic Kit`, `Epic Drums Low`, `Epic Drums High`, `Sub Bass`; with the master empty, `Master Compressor` (Supercharger) goes on the master and comes off when the show ends; anything missing is replaced by the Mac's own sound or the synth. It also sets up the desk: outs KICK, KIT, EPIC, BASS, ACID, VIOLIN, CHOIR; FX 1 on the melody, FX 2 on the acid, FX 3 on the drums with three effects waiting switched off (filter, gater, repeat), FX 4 on your SYNTH (delay, reverb). It leaves the first SYNTH alone, so you can play along on the keyboard. What the show adds is gone when it ends |
| `tutorial` | The full four-minute tour (see below) |
| `tutorial-blocks` | A short tour of a minute and a half: blocks, instruments and outs |
| `tutorial-synthwave` | A three-minute synthwave piece, 100 BPM, A minor, that shows what the pads can keep: rhythms, chords, presets, kits |

Two switches in the same menu (also under **SHOWS** in the SETTINGS tab): **Captions** turns the text a
show writes on screen on and off, **Pointers** the yellow frame around a control. With both off a show
plays clean for an audience. They change only what is drawn, never the sound or the timing, and are
remembered.

**DEMO TRACK** on a deck loads a short loop into it; you play the rest.

### The tutorial

**▶ Tutorial** in the PLAY menu plays a four-minute piece by itself and writes on screen what it is doing;
the control it is moving wears a yellow frame. It is the quickest way in for someone new. With **EXPLAIN**
off (CODE tab) files only play.

**Which tutorial** picks it: `tutorial` is the full tour; `tutorial-blocks` shows arranging and adding
blocks from the LAYOUT menu, a new instrument with a keyboard block of its own, the out picker on a block,
**+ OUT** in the mixer, the sequencer's pages, the pads' notes and keypad blocks, and takes away what it
added when it ends. `tutorial-synthwave` plays a piece from the LOOPS pads and shows how it is done: four
rhythms of one drum part on four pads, a progression chord by chord, snapshots and moments, and changing only
the kick or only the snare while the beat goes on. It borrows the desk: your pads, loops, patterns, kit, knobs
and tempo come back when it ends or is stopped (changes you make while it plays do not stay).

To make a file of your own a show or a tutorial, put `// @show` or `// @tutorial` on a line of its own
among its first twelve lines. It then appears under **Which show** or **Which tutorial**, starts at once
without waiting for the bar, and only one plays at a time. (Files named `show` and `tutorial` are known by
their names.)

## What is in it

| Part | What it has |
| --- | --- |
| Deck A / B | Scrolling waveform, BPM and key analysis, sync, tempo fader (±8 / 16 / 50), key lock, 8 hot cues, loop (1/8 to 32 beats), beat jump, quantize, scratching by dragging the waveform or with two fingers on it (the pointer stays on the needle in the middle; let go with **QNT** on and it lands on the nearest beat, with QNT off or ⌥ held it stays where it was let go; the overview strip below follows the same rule), beat grid fixing |
| Mixer | Five outs that are always there (A, B, SYNTH, PAD, INPUT) and up to 16 in all: gain, three-band EQ (fully down removes the band), filter, four effect sends, headphone cue, **S** (solo), fader, crossfader side; master limiter; recording the set to `~/Music/Puls` |
| FX 1 to FX 4 | Three effects each: filter, delay, reverb, flanger, phaser, chorus, gater, crush, repeat, drive, pitch (moves the sound up or down by up to an octave without changing its speed), EQ (lifts or cuts one band: AMOUNT is flat in the middle, cuts down to −24 dB to the left and lifts up to +12 dB to the right; FREQ is where the band is, 40 Hz to 16 kHz; three EQs in one unit make a three-band equalizer), COMP (compressor: AMOUNT is how hard it squeezes, and it gives back the level it took; SPEED goes from slow to fast grab and release), LIMIT (limiter: GAIN lifts the sound going in by up to +18 dB, CEILING is the top, −12 dB to 0 dB, and no peak passes it), DUCK (sidechain: dips the channel on every kick of the drum machine, so a bass or a pad makes room for the kick, or pumps with it; AMOUNT is the depth, down to −24 dB, RELEASE how long it takes to come back, 40 to 600 ms). Twelve more are described under [Effects that surprise](#effects-that-surprise). The ones that keep time follow the master deck. Hover an effect's name to read what it does |
| Synth | Sixteen-voice synth: two oscillators (analog waves or wavetables) plus sub and noise, FM, unison, a ladder filter, two envelopes, two LFOs, six modulations, chorus, glide, arpeggiator, presets (see **The synth's engine**). With **SYNC** beside the LFO's title on, the LFO keeps time with the tempo: RATE becomes a length of the bar (4 BARS to 1/32, dotted and triplets too) and each cycle starts on the bar line. **BODY** passes the sound through the resonances of a violin body (off at 0). The display under the knobs draws how the sound is made, left to right: the oscillators' wave, what the filter lets through (moving with its envelope while a note plays), both envelopes with a dot where the note is, and the sound that comes out. **PIANO** shows or hides the on-screen keyboard. Since 2026-12-20 the synth comes out 9.5 dB louder than before (a plain chord sat about 22 dB under the drums at the desk's own levels); performance files keep the old scale for VOLUME, so they sound as written |
| Instrument input | Guitar/bass, vocal or line: trim, gate, compressor, amp drive, tone, tuner, and a loop recorder |
| Stage | Three scenes (NEON, FLOW, GEO), 8 macros, each macro driven by up to two signals (the sound, the beat or any control) |
| MIDI | A keyboard plays the synth directly; knobs, faders, pads and jog wheels are bound with **LEARN** |

**Keyboard.** `A S D F G H J K L` and `W E T Y U O P` play notes, `Z` `X` move the octave, `1 2 3 4` are
deck A's play, cue, sync and loop, `7 8 9 0` deck B's, `←` `→` move the crossfader, `[` `]` change the
scene, `Tab` hides the controls (the stage fills the window), `V` switches the visuals behind the controls
off and on. On a knob: drag, `Shift` for fine steps, double-click for its default. While typing in a text
field, **Esc** or a click outside gives the keyboard back to the synth.

**The top bar.** On the left the name and the tempo; on the right three menus and three keys. **PLAY**: the
show and the tutorial (which one, captions, pointers); while one plays a **■ STOP** key appears beside it.
**STAGE**: the look of the stage (NEON, FLOW, GEO), hiding the controls (Tab), and the stage on a second
display. **LAYOUT**: arranging the blocks, putting blocks on the surface, saved arrangements, MIDI learn and
Ableton Link. What is pressed all the time stays a key: **SEQ**, **☰** (the drawer) and **REC**. Something
that stays on (arranging, MIDI learn, a second screen) shows as a key of its own while it is on.

**The drawer.** **☰** takes the tabs (LIBRARY, STAGE, CODE, ROUTING, MIDI, SETTINGS) off the surface into a
drawer at the right edge, so the whole surface is for decks, instruments and pads. It opens by itself when a
tab is needed (LEARN, for example); **DOCK** puts the tabs back as a block.

**Looks.** **SETTINGS → LOOK** changes how the surface is drawn, and is remembered: GLASS (dark glass lit from
above, the stage blurred behind it), FLAT (no blur, glow or shadow), NEON (lit lines on black), WARM (warm
grey metal like a hardware desk), MONO (one amber colour). The controls are in the same place in all of them.
`PULS_NOBLUR=1` switches the blur off, for measuring load.

**Screens.** One screen: the controls and the stage share the window. **2nd screen** (STAGE menu) opens the
stage in a window of its own, filling a second display when one is attached.

**Ableton Link.** **Ableton Link** in the LAYOUT menu shares tempo and bar position with Link apps on the same
network (Ableton Live, Traktor, another Puls). While a deck plays Puls sets the tempo; with no deck playing it
follows the shared tempo. The source is in `Vendor/link` (GPL v2 or later).

**Writing your own scene.** **SCENES FOLDER** (STAGE tab) opens a folder with `ornek.metal` in it. Every
`.metal` file there is a scene: you write one `scene(...)` function and get the sound, the beat, the macros,
the controls being moved and the notes being played. **RELOAD** tries it without restarting the app.

**Library.** **ADD FOLDER** adds a music folder. Tempo and key are found in the background (waiting while a
deck plays) and kept once found. Double-click a row to load it into a free deck; A and B pick the deck; a row
can also be dragged onto a deck. Each row shows the key's colour and name (8A = Am; the same and neighbouring
colours mix well), the track's hot cues in their colours, and a yellow line when its grid was fixed by hand.
While a deck plays, tracks in a matching key get a green dot and tracks of a close tempo a green BPM.

**Fixing the beat grid.** If the analysis put the beats in the wrong place, press **FIX GRID** on the deck.
Dragging the waveform then moves the lines instead of the track and shows every beat's number (yellow 1 is
the bar's start). **1 HERE** makes the needle's place the start of a bar, **◀1 / 1▶** move the bar's start
by a beat, **BPM − / +** fix the tempo in steps of 0.01 (the beat under the needle stays put), **RESET** goes
back to the analysis. The fix is kept with the track.

**SYNC and KEY.** **SYNC** matches a deck's tempo and beat to the other deck. It does not matter which deck it
is on or which started first: the second track lands on the other's beat the moment PLAY is pressed (the deck
not heard yet moves, the playing one does not). Two decks at different tempos with SYNC off drift apart: both
deck headers then show an orange warning and the SYNC keys an orange frame. The two demo tracks are at 124 and
126 BPM on purpose, to try it. **KEY** (key lock) keeps the pitch while the tempo changes; it lines the slices
it plays up with the track's own hits, so kicks stay within 0.1 ms of where the deck counts them.

**Waveform colours.** Three shapes on top of each other: red bass, green mids, blue highs. Each one's height is
how much of that band there is at that moment, so a break is where the red pulls back and a build where the
blue grows. The overview strip below uses the same shapes; what has played is darkened.

## Where things are in this repository

```
Package.swift              the Swift package: the app and its three C bridges
Sources/Puls/              the app
  App/                     where it starts: the window, the command-line flags
  Audio/                   the audio device, the mixer, decks, loading and analysing tracks, plug-in hosting
  DSP/                     the sound itself: synth, drums, effects, input strip, loop recorder, filters
  Model/                   the state of the desk: every control, decks, pads, sequencer, layout, MIDI, Link, sessions
  Scripting/               performance files (the JavaScript engine, the built-in shows and tutorials),
                           the tutor that points at controls, pre-listening, and Claude
  UI/                      the SwiftUI interface, block by block
  Visual/                  the stage: Metal shaders and renderer, and the bus that carries the controls to it
  Testing/                 the self-test and the screen test (they run inside the app: see Tests)
Sources/CLink/             a plain C face for Ableton Link
Sources/CVST3/             a plain C face for hosting VST3 plug-ins
Sources/CSupport/          a few Objective-C helpers
Tests/                     swift test, the small VST3 plug-ins the tests load, and the renders' fingerprint
Resources/                 what goes into the app bundle: Info.plist and the icon
.github/workflows/         build and try the app on every push, publish a release for a version tag
scripts/                   build the app, package a release, run the tests, measure coverage, build the test plug-ins, make the icon
Vendor/                    others' code, kept as it came: Ableton Link, asio, Steinberg's VST3 SDK
docs/                      pictures, the logo and its drafts, and the plans
```

Every control goes through one path (`Param.set`, `Trigger.press`): the mouse, the keyboard, MIDI and
performance files all land in the same place, and the sound and the stage both hear about it there.

## Projects

Puls opens with a clean desk every time. What you made is kept as a **project**: the patterns, the LOOPS pads, the
instruments and their sounds, the mixer, the effects, the tempo, the input's loops and the blocks' places.

- **PROJECT** at the top saves (`Save`, `Save as…`), opens one, or starts a new clean desk. Opening starts Puls again with it.
- Closing Puls with something unsaved asks **Save**, **Don't Save** or **Cancel**. With nothing changed it just closes.
  Looking around (a page, a face of the pads) and giving keys to a device are not changes to a project.
- If Puls did not close properly, the next start asks whether to bring your last work back.
- Your settings belong to no project and stay as they are: what a device's keys do, the sound card, the music folders,
  your own kits and grooves. A clean desk also keeps the blocks where you have them; opening a project puts them where
  they were in it.
- The first start of a version with projects keeps the desk as it was until then as the project "My desk until <day>".

A project is a folder in `~/Library/Application Support/Puls/Projects`; to delete or copy one, use the Finder.
Tracks loaded on the decks are not part of a project.

## The sequencer

**SEQ** in the top bar opens the sequencer in place of the bottom row. Everything in it is a **track**: one
for the drums and one for every instrument. Every track has its own four patterns (A, B, C, D), its own length
(1, 2 or 4 bars) and its own switch: the drums can stay on A while the bass goes to C.

![An instrument's page: its notes alone, in a piano roll](docs/images/sequencer-synth.png)

- **Pages.** The top row has **ALL**, **DRUMS** and every instrument's name. An instrument's page shows that
  instrument alone in a full piano roll; the DRUMS page shows the drums alone, a row for every sound. **ALL**
  shows every track as a row on one bar ruler: on the left the track's switch, patterns and length, on the
  right what it plays. A shorter track repeats faintly beside a longer one, and the playhead runs over the
  tracks that are playing. A click on a row opens that track's page.
- **The pads go with it.** The page and the pads move together: opening a page sends the pads there, and moving
  the pads to another target turns the page. On ALL the page stays where it is. **▶ SEQ** on the pads is the
  same key as the sequencer's **▶ PLAY**, and the pads' GROOVE menu is on the DRUMS page too.
- **What the pads hold shows here.** Notes or drums held on the pads with LATCH go on playing from the pads
  (their octave, REPEAT and ARP answer at once), and after a whole loop of the track the track shows them as
  outlined LIVE notes, on its page and in ALL. Turning the pad off silences them and clears them from the track.
  **⤓ KEEP** (on the page, and at the right end of the row in ALL) writes them into the track: the pads let go
  and the sequencer plays them from there, starting if it stood still. What plays from elsewhere (the keyboard,
  a file) shows as LIVE in ALL with **⤓ TO SEQ**, which writes the last loop of it into the track.
- Click a cell to put a hit or a note there; click again to take it away. Drag a note to the right to lengthen it.
- **Patterns.** **PATTERN A B C D** on a track's page changes that track alone. Pressed while playing, the track
  changes at the end of its own playing pattern and the others stay where they are (▶ marks the one playing,
  … the one waiting). **EVERY TRACK A B C D** on ALL is like a scene: every track goes to the same letter, all
  together at the end of the longest playing pattern. The inputs' loops follow the drums' pattern.
- Each track's switch (**▶ ON / ■ OFF**) and length (**BARS 1 2 4**) are on its page and on its row in ALL.
- **REC** writes what you play to the nearest sixteenth of the track you play: drums to DRUMS, notes to the
  instrument the pads or the keyboard are playing, in the pattern that track is playing. The key says where it goes
  ("● REC → BASS").
  - Standing still, one bar is counted in. Running, the recording waits for the next bar. The sign beside the tempo in the
    top bar blinks red with the beat and counts down ("REC IN 4"), stays lit while it records, and goes when it ends.
  - An empty pattern is recorded once round (its **BARS**) and then plays by itself; rounds in which nothing is played
    do not count, so it waits for you. On a pattern that has something
    you play on top, round after round, until you press REC again.
  - **CLICK** (off by default) sounds while counting in, and while recording when no drums play. With spare outputs it goes to the
    headphones only; it is never in the recording of the performance.
  - **▶ PLAY** starts at the top of the patterns. While a deck, others on Link or a running file set the beat, a start
    is the next bar line of theirs.
- **DRAW** carries a note by its body and lengthens or shortens it by its right end. **SELECT** picks things by
  dragging a frame or clicking them one by one (Shift adds, ⌘A takes everything on the page). What is picked
  moves together (drag, or the arrow keys; Shift moves a beat, or an octave up and down), **LONGER / SHORTER**
  change the notes' length, **DUPLICATE** (⌘D) puts it once more right after itself, ⌘C copies, ⌘V pastes at
  the step you last clicked, Delete removes.
- **QUANTIZE** pulls starts onto a coarser grid (the nearest 1/8, 1/4 or 1/2): what is picked, or with nothing
  picked the whole track on the page. **SOFTER / HARDER** change the velocity the same way; a harder note is
  drawn fuller.
- **ACROSS LANES** (on an instrument's page) draws the other instruments' notes pale behind this one, and a
  frame and ⌘A take them too, so the parts of several instruments move, stretch and snap together.
- **COPY** copies the track's pattern to another letter of the same track, or on an instrument's page the same
  notes to another instrument; COPY on ALL copies every track at once. **CLEAR** empties the track or every
  track; **UNDO** (⌘Z) takes back the last change or the last recording pass.
- A track for an instrument is made when its page is first opened, and goes when the instrument is removed.

### The input's loop recorder

For guitar or vocals: **● LOOP** on the input's card, and on its row in the sequencer.

- Pressed, it waits for the next bar line ("● IN 3"), records the chosen number of bars (1, 2, 4) ("● REC 5"),
  then loops it. If the sequencer is stopped it starts it: the loop is recorded against its bars.
- While the loop plays the same key is **+ OVERDUB**: what you play is laid on top until you press it again.
- **NEW** records the loop again from the next bar line, **✕** empties it, the switch in front mutes it.
- Every pattern has its own loop: a verse on A, a chorus on B. When the drums' pattern changes, the loop changes.
- If the tempo changes the loop follows it and stays on the bar (its pitch changes too).
- What is recorded is the sound after the input's own processing (gate, compressor, drive, tone). Loops are kept
  with the session (WAV files in the `Donguler` folder). The input's `input.loop` key can be learned by MIDI,
  for a foot pedal.

**From a pad controller.** The inputs stand in the **◀ ▶** row of what the pads play, after the instruments. On an
input the pads go on playing the drums, and the device's keys are the input's: **●** counts a bar in beside the
tempo and records (the first press opens the input), again lays more on top, again ends that; held, it empties the
loop, and **▶** held brings the last state back. Knob 1 is the length (1, 2, 4 bars), knobs 2, 4, 5 and 6 the input's COMP,
DRIVE, TONE and TRIM, knob 3 its channel's FILTER, and knobs 1 and 2 of the second bank its fader and GATE.

The input is recorded whether or not MONITOR is on, and earlier by what the sound card says its way out and in
takes, so a guitar played to the beat comes back on the beat.

## Pads

**The target row** chooses what the pads play with one press: DRUMS, every instrument, SPLIT, FX, STAGE. Each
target wears its own colour and remembers how it was left (LATCH, REPEAT, speed, GATE, root note, scale); the
gear at the end holds what is set once (scale, root note, arpeggiator direction). **◀ ▶** step to the next
target and can be bound to a button with MIDI LEARN. The block the pads are playing wears an orange frame with
**PADS PLAY THIS** on it.

**LOOPS.** On the LOOPS face every pad keeps one track's loop, whatever the instrument: the drums' or any
instrument's, wearing that instrument's colour and its name ("BASS 2").

- **Keeping:** a press on an empty pad keeps what the **KEEPS FROM** track plays now: its pattern, what the pads
  hold on it, or, when neither has anything, the last loop heard from it (a riff played on the pads or the
  keyboard). A track that plays nothing is not kept, and the line under the keys says so. KEEPS FROM is the
  sequencer's page unless another track is picked there; right-click a pad to keep any track's loop on it.
- **Playing:** holding a full pad plays its loop in that track's place from the next sixteenth, in its place in
  the bar; letting go puts the track back. A long note that began earlier in the bar is heard too, so a chord
  sounds whenever its pad is pressed. With **LATCH** on, one press starts it and the next press stops it; a press
  on another loop of the same track goes straight to that one. With LATCH off again, a loop held over one that
  stays on gives way to it when let go: a fill over a rhythm.
  Two pads held together change two tracks. Nothing is written into a pattern by playing a pad.
- **The sequencer:** if it stood still, a held loop plays alone (the drums and the other tracks stay silent) and
  the sequencer stops again when the last loop ends. If it was running, the loop plays in its track's place
  and the rest goes on.
- **For good:** right-click a pad and "Write it into …'s pattern for good" puts the loop into the track's pattern
  (UNDO takes it back); "Empty this pad" clears it. Loops are kept with the session.

**The play keys** are large and show their value: LATCH, REPEAT, GATE, ARP. A press switches one; pressing and
sliding up or down changes its value. **LATCH** keeps a note or an effect going after the pad is let go; press
the pad again to end it. **REPEAT** strikes a held drum or note again and again in time: its value is hits per
bar (1/bar to 32/bar), and on an instrument the same list has ready sequences (Offbeat, Gallop, Rolling bass,
Octaves, Octave run, Fifth and octave, Bass line, Minor climb), sixteen steps played from the pad's note. LATCH
and REPEAT together keep striking after the pad is let go. **GATE** is how long a repeated note lasts. A note
latched on one target goes on playing when the pads move to another; that target wears a dot, and "Stop every
latched note" in the gear silences them all.

Lower on a pad plays harder, higher softer. On an instrument the octave keys are on the left of the pads, and
the strip on the right changes with the target: CUT (filter cutoff) on a synth, VEL on a plug-in instrument,
HIT on the drums, AMT on the effects. **KEY** and **SCALE** pick the instrument's key: every pad is a note of
the scale (Chromatic, Major, Minor, two pentatonics, Dorian, Harmonic minor, Lydian), so nothing sounds wrong, and the
root notes are white. **1 2 3 4** beside them are the instrument's kept moments (the held notes, REPEAT, GATE,
key and scale): a press on an empty one keeps what is playing, on a full one goes back to it; **KEEP** writes
over or empties one. In a narrow block this line is drawn short.

**SPLIT** divides the pads: the bottom two rows are drums, the top two the chosen instrument's notes (or FX 1
and FX 2). An FX pad is on while held; sliding the finger up raises the effect, letting go puts it back.
Right-click: on a drum its character, level and colour; on a note the pad's own note, a chord (fifth, major,
minor, octave) and its level.

**Grooves.** **GROOVE** on the pads' drum face (and on the sequencer's DRUMS page) writes a whole drum groove
into the drums' pattern on screen: the ready ones in folders by style (House, Techno, Psy, Breaks, Hip hop,
Latin, Hand drums, Basics) or the ones you kept with "Keep this pattern as a groove of mine…". The key shows the
groove's name; a star means its steps were changed by hand, "×2" and "÷2" that it plays twice as fast or slow.
**◀ 2/4 ▶** beside the description line walk through the grooves of the same folder. Your own folders show as
"(yours)"; a groove or a whole folder of yours can be deleted.

**The DRUMS block** is the whole drum machine: the kit, each of the sixteen sounds, your own samples, the out
the drums go to, **▶ SEQ** (the sequencer's play key), **● REC**, and the selected sound's sixteen steps (click
or paint by dragging). Its sixteen cells do not play; the pads do. A click on a cell selects that sound and shows
its steps; the dot beside it switches the sound off (it stays in the pattern but is not heard). A click on the
selected sound's name (**KICK ▾**) writes a ready rhythm for it: 1, 2, 4, 8 or 16 to the bar, offbeat, two and
four. **BIG ↗** opens the sequencer. The instrument block on the left follows the pads: on a synth it shows that
synth, on the drums it shows the drums in the same place (**SYNTH ▸** goes back to the synth panel).

**Kits.** **KIT** changes all sixteen sounds at once: Classic, Deep, Hard, Minimal, Bright, Metallic, Ethnic.
**Ethnic** turns the snare and the six middle pads into hand drums (all made by the app, not recordings). A single
sound's character is picked by right-clicking its pad: Classic, Deep, Bright, Hard, Short, Metallic, Hand. Every
character is brought to the same level as the plain sound, and the sounds of a kit are balanced by how loud they
sound to the ear (K-weighted), not by their peaks, so changing one does not upset the balance; `Puls
--drum-levels` measures every kit. From a script: `drums.kit('Hard')`, `drums.sound('hat', 'Metallic')`.

**A second drum machine.** **+ DRUMS** (ROUTING tab), or **LAYOUT › New drum machine**, adds another one beside the
drums: DRUMS 2, with its own kit, grooves, level, out and track in the sequencer, where every drum has a row. The pads go to
it and the instrument block on the left shows it, as it does the drums; to see two kits side by side, open its own
block from **LAYOUT**.
The pads reach it like any instrument (**◀ ▶** or **TAKE PADS**): the sixteen pads are its sixteen drums and **●**
records them on its own track. In its block a click plays a drum, the dot switches it off, and a right-click changes
its character and level. It takes one of the instrument places, so there can be several. From a script:
`const two = drums.more('DRUMS 2')`, then `two.kit('Ethnic')`, `two.steps('rim', '..x...x.')`, `two.to('PERC')`.

**Your own kits.** **KIT › Keep this kit as…** keeps the sixteen sounds as they are now under a name: each drum's
character, your own sound files (by where they are on this Mac) and the real kit, if one plays. Your kits stand
at the top of the KIT menu; picking one changes only the drums that differ, so it can be done while the beat
plays. The same name again is written over, and "Delete a kit of yours" takes one away. They are kept with the
session. From a script: `drums.keepKit('Kit 1')`, `drums.kit('Kit 1')`.

**A real kit.** Under **KIT** the saved sounds that are drum kits (their name holds "kit" or "drum") are listed.
Choosing one sends the drum machine's hits to that kit as notes: pads, steps, grooves, REPEAT and the sound
switches stay the same, the sound comes from the plug-in's samples. A "DRUM KIT" instrument is made for it on the
drums' out, and goes again when a built-in kit is chosen.

**LISTEN** (the ear beside the pads' KEY and SCALE) finds the key of a sound: something played or sung from outside, a
deck, an instrument, or everything that plays. It hears which note the music rests on and which scale it moves in, and
offers up to three keys in the place of the key, the likeliest first, better the longer it hears (it looks every two seconds). An input that is not open is heard beside the mix, so the music goes on without a gap. Press one and the pads
are set to it; the sound goes on, so it can be tried and another one pressed. It ends by itself when the music does. The
scales it knows are the pads' own, Hicaz, Kürdi and Nikriz among them; on the pads a note between two keys, as in Uşşak,
becomes the nearer key. A few bars that end on the resting note are best.

**CATCH and METRO** stand beside the tempo in the top bar. Press **CATCH**, play a rhythm on the drum pads as you hear
it, with no click, twice round or more, and stop: a little over two seconds of silence (or the key again) ends it. Puls
finds the tempo, the first beat and the loop's length (1, 2 or 4 bars), puts every strike on its step, leaves out a slip
that came only once, writes it over the drums' pattern (a second kit's when the pads play one) and starts it. Heard
wrong, **÷2** and **×2** hear it at half or double the tempo, **◀ ▶** move it a step in the bar, **UNDO** brings back the
pattern and the tempo, **✓** keeps it. It hears straight sixteenths, not triplets, and it needs no deck to be playing.
**METRO** is a quiet click on every beat; right-click it for how loud (Quiet, Medium, Loud). Both can be given to a MIDI key with LEARN.

**Your own presets.** The preset menu at the top right of the synth has **Save this sound as…**: the waves, every
knob and the arpeggiator are kept (VOLUME stays with the instrument). The **PRESET** menu on an effect unit does the
same for its three effects, their knobs and switches and D/W, and a kept unit can be put on any of the four; the
unit's own ON is left as it is. Presets belong to the app, not to a project. From a script: `synth.preset('Pluck')`,
`fx(1).preset('My Room')`.

**Instrument blocks.** Every instrument added opens in a small block of its own: its sound, its out, four knobs,
**TAKE KEYS**, **TAKE PADS**, and **⤢ OPEN**, which turns the big synth panel to it.

**Keypads.** **LAYOUT → New keypad** adds a keypad block beside the main pads (up to four): sixteen pads with an
instrument, root and scale of their own, one on a bass and one on chords, say. A held pad sustains the note;
sliding moves to the next pad.

### The synth's engine

**ANALOG** is how far the parts of each voice stray, as they do in an analog instrument: the tuning wanders by a few cents,
every voice has a slightly different filter and envelope, and the filter leans to one side. At 0 every note is the same.
The envelopes rise as a capacitor charges. The saw, square and triangle hold no tone that is not in the note, high up too.

**MORE**, at the top right of the knobs, turns to the second page:

- **WT** as an oscillator's wave reads a table of sixteen shapes that flow into each other; **POS** is where. The tables are
  MORPH (sine to pulse), SYNC (a hard-synced saw), VOICE (vowels), BELL, ORGAN, GLASS, PULSE and GROWL.
- **FM**: oscillator 2 pushes the phase of oscillator 1. SEMI sets the colour; two sines make electric pianos, bells, basses.
- **LFO SHAPES**: SINE, TRI, SAW, SQR or S&H (a new random level each cycle) for both LFOs, and the second one's rate. SYNC
  holds for both.
- **CHORUS**: two slow, opposite delays, as in old string machines.
- **MOD 1 to 6**: what moves it (LFO 1, LFO 2, F ENV, A ENV, VELO, KEY, WHEEL, RANDOM), what is moved (PITCH, OSC 2, POS 1,
  POS 2, FM, PW, MIX, NOISE, CUTOFF, RESO, DRIVE, LEVEL, PAN) and how far, either way.

Sixteen ready sounds show it: Analog, FM and Wavetable in the preset menu. From a script: `synth.wave(1, 'wt')`,
`synth.set('pos1', 0.4)`, `synth.preset('E-Piano')`.

### The synth's filter

A four-pole ladder like the classic analog ones, in tune up to the top and saturating as they do. The key beside **FILTER**
picks what it lets through: **LP 24** (steep and round, for basses), **LP 12** (softer, brighter), **BAND** (nasal, for wah)
and **HIGH**. **RESO** sings by itself at the top, at the pitch CUTOFF says; **DRIVE** pushes the sound into the filter, which
makes it thicker and rougher. A knob of a device comes in steps; the filter glides over them.

### Effects that surprise

Pick them from an effect's name in FX 1 to FX 4, like the others.

| Effect | What it does | Second knob |
|---|---|---|
| STRINGS | Five strings beside the sound, like a sitar's, ring along when it hits their notes. It starts in the pads' key | NOTE they are tuned to |
| SHIMMER | A room whose echo rises by an octave again and again, like a choir far above | SIZE |
| CLIMB | Echoes that walk up or down a stair, each a step from the last | STEP: −12, −7, −5, +5, +7, +12 semitones |
| FREEZE | **HOLD** hangs the moment that just played in the air until you let go | SIZE of its grains |
| BRAKE | **HOLD** stops the record: it slows down and sinks to a halt; let go and the music is back on the beat | TIME to a halt: 1/4, 1/2, 1, 2, 4, 8 or 16 bars |
| REVERSE | Each slice plays backwards, on the beat | TIME of a slice |
| SCATTER | Throws the beat about: steps come back early, backwards, at half or double speed, or stutter. AMOUNT is how many. The pattern comes round every four bars | TIME of a step |
| TALK | The sound says a new vowel on each step of the beat | TIME |
| VOWEL | The sound says the vowel you choose: turn the knob to slide from A through E, I and O to U, or press **A E I O U** under it | VOWEL |
| WAH | Every note says wah, the louder the wider | SENS |
| WOBBLE | A filter opens and closes with the beat | TIME of a swing |
| ORBIT | The sound walks round your head (best on headphones) | TIME of a round |
| TAPE | An old cassette: it wavers, dulls, hisses and crackles | AGE |

From a script they go by the same names: `fx(1).slot(1, { type: 'strings', amount: 0.7, on: true })`.

### REC: the whole performance

**REC** in the top bar (the mixer has the same key) records everything at once:

- **Your moves**: every knob and fader, pad strike, note, key, pattern, effect and deck key, each with its beat.
- **What the inputs play**: a guitar or a voice you hear through Puls (MONITOR on, or a loop), as sound of its own.
- **Plug-in settings** you turn in a plug-in's window, as far as the plug-in lets its host turn them. A sound loaded inside it is not among them.
- **The sound file**: what came out, as a WAV in Music › Puls, to share or to keep.

Press it again to finish. **▶** beside it then plays the performance live, like a show: Puls puts the desk as it stood when you
began and does it all again, so the knobs turn on screen and the stage goes along.

- A knob you hold stays yours until you let go, and what you play meanwhile sounds on top.
- At the end, or with ■ or ❚❚, the desk is back as it was before you pressed ▶.
- Performances are kept with the project, the inputs' sound included. The PLAY menu lists them: play, rename, delete, or show the sound file.
- REC while a performance or a show plays records the sound alone.
- What an input played keeps its own speed: change the tempo during ▶ and it no longer fits.

● on the pads is something else: it writes what you play into the pattern. While a performance plays it writes nothing.

### WAVES: how a synth's sound is made

**WAVES**, on the synth's graph, opens a window with the synth's wave functions and their sums, worked out for the note you
play: both oscillators, the sub, the sum before the filter, the cutoff factor by factor, the envelopes, the LFO, the wave that
comes out and its harmonics in dB. With a plug-in in the synth's place only the last two can be shown.

## Outs, instruments, inputs and routing

Sound flows in three steps: **source → out → MASTER.** Things that play notes have one step before it:
**controller → instrument → out → MASTER.**

- An **out** is a mixer channel: GAIN, EQ, FILTER, effect sends, headphone cue, **S** (solo), fader and
  crossfader side. While any out is soloed only the soloed ones reach the master (with their effects); the
  headphone cue goes on. Several can be soloed at once, and solo is not kept with the session. The first five
  are always there (A, B, SYNTH, PAD, INPUT); **+ OUT** in the mixer's header adds another (up to 16). A click
  on an added out's name shows what plays into it, and renames or removes it. Seven fit side by side; more are
  paged with ▲ ▼.
- An **instrument** is what notes play: a Puls synth with settings of its own, or a plug-in in its place (the
  synth then makes no sound and costs nothing). The first is always there (SYNTH); **+ INSTRUMENT** adds more
  (up to 16). The second synth's controls are `synth2.*`, the third's `synth3.*`.
- An **input** takes sound from outside: the first eight inputs of the sound card are read. The first is always
  there (INPUT); **+ INPUT** adds more (up to four): a microphone on one, a guitar on another. Each picks the card
  input it listens to (IN 1, IN 2…), its kind (guitar/bass, vocal, line) and its out. OPEN INPUT opens them all.
- The **drum kit** is a source too (DRUMS) and picks its out.
- The **ROUTING** tab shows them all in one list: instruments (what plays them, which out, **KEYS**), inputs, the
  other sources (DECK A, DECK B, DRUMS) and the outs (each one's effect plug-in, MASTER included). Sources sent
  to one out are added up there; whatever went to an out that is removed goes back to its usual place.

The main SYNTH and INPUT blocks turn to any instrument or input with the "1 / 2 ▾" menu in their header, so a new
instrument needs no room. To see two at once, the **LAYOUT** menu opens a synth panel or a keyboard-only
**Keyboard** block for any instrument, and a panel for any input; **LAYOUT → New instrument with its own
keyboard block** opens a new instrument with its keyboard beside the others.

**KEYS HERE / TAKE KEYS**: the computer keyboard and MIDI notes play one instrument; a press on an instrument's
on-screen keyboard, or TAKE KEYS in its header, hands them to it. **→ OUT ▾** in the header of every synth,
keyboard and input block (and on the pads' DRUMS face) sends the sound to another mixer channel, or opens a new
out and sends it there.

**LEARN** (top bar's LAYOUT menu, and the MIDI tab) binds a control to a MIDI control or a computer key: press
LEARN, click the control on screen, then move the MIDI control or press a key (Esc leaves). A key bound to a knob
or fader turns it fully up while held and lets it back when released. Bound keys are listed in the MIDI tab; a
click there removes one.

**What LEARN reaches on the pads:** ◀ ▶, every target by itself (a second press goes back to the one before),
LATCH, REPEAT, ▶ SEQ and the sequencer's REC. The MIDI tab also has four **KNOBS** that go with the hand: on a
synth they turn its cutoff, resonance, envelope and release, on the drums their channel's filter, low, mid and
high, on FX how much of each unit is heard. They never jump: a control goes on from where it is.

**M-VAVE SMC-PAD.** While one is connected, the MIDI tab shows **SET UP SMC-PAD**, which connects all of it:

| On the device | In Puls |
|---|---|
| Pads, first bank | The sixteen pads, whatever they play |
| Pads, second bank | Always the drums |
| **▶** | The sequencer starts from the top; held while it plays: takes back the last recording |
| **❚❚** | Everything stops: the sequencer, its recording, loops and latched notes |
| **●** | Recording what you play (see REC above): counted in, or from the next bar; held (with the light script below): a pad struck meanwhile loses its own sound from the pattern (only the snare, only one note); let go without a pad, the whole pattern of the track the pads play is emptied (**▶** held brings it back) |
| **<** **>** | What the pads play: the previous, the next |
| **CALIBRATE** (MIDI tab, PAD FEEL) | Fits the pads to your hand: eight soft blows, eight hard ones, and that range becomes the whole range. LIGHT, EVEN and FIRM bend what lies between; HIT and VEL go to full |
| **<** held | LOOPS, and back again |
| **>** held | LATCH |
| Knob 1 | REPEAT: hits per bar, then the ready sequences; while the ARP runs, its speed |
| Knob 3 | FILTER of the mixer channel that what the pads play goes to: drums, synth, guitar or voice, each its own. It stops in the middle, where the filter is off |
| Knobs 5, 6 | Side by side: cutoff and resonance of the synth in hand |
| Knobs 2, 4 | Envelope and release of the synth in hand |
| Knobs 2, 4, 6 on the drums | The right column, from the bottom up: low, mid, high. Knob 5 is the level. A second drum machine has the same on its own channel |
| Knobs 7, 8 | Walk the screen: 8 from block to block, 7 through the controls of the block (on both banks) |
| Knobs 1-6, second bank | Level of what the pads play, LFO rate, attack, LFO to cutoff, ARP direction, GATE |
| **NOTE REPEAT** (with the light script below) | REPEAT; held: the ARP. While the walk's frame is up it is the mouse on what is in it: the left button, held the right one (a knob goes back to its default) |

**PAD MAP** (MIDI tab, or the LAYOUT menu) opens a window with the device drawn as it is connected now: what every knob, pad
and key does for what the pads play at the moment, and where each knob stands. What is touched on the device lights up in it,
and **HOW DO I** lights up what to press, one step after another, and goes on by itself as you do it.

**Walking the screen.** Knob 8 goes from block to block (top bar, decks, each strip of the mixer, pads…), one at a time; knob 7 goes
through the controls of that block in the order they are read. A thin frame shows the block, a thick one the control, and
the label names both. Every block remembers the control you left it at. The first notch only shows where you are. NOTE
REPEAT presses a button or opens a menu, whose rows the same knobs then walk; knob 7 to the left comes back out of a
submenu. On a knob or a fader the press takes it in hand (green): knob 7 then turns it finely, knob 8 coarsely, and
another press lets it go. Held, NOTE REPEAT puts a knob or a fader back to its default, is the right mouse button on
anything else, and closes an open menu. The frame goes by itself after some seconds.
The sequencer's grid is drawn as one piece, so its single steps are not on the way.

SHIFT stays inside the device and sends nothing by itself, and so does NOTE REPEAT without the light script.

**LOG** in the MIDI tab shows `log.txt`, where Puls writes down which keys and pads a device sent, what they did, and when
the sequencer and a recording started and ended. It stays on this Mac.

**Lights.** The device's own program does not light anything Puls tells it to. `devices/smc-pad-puls.py` is a script for
the device (firmware V100 or later) that does: every pad in its colour in Puls and bright while it sounds, ● blinking
while a recording waits and lit while it records, ▶ lit while the sequencer runs, and NOTE REPEAT as the pads' REPEAT.
Compile it in the workbench of [M-VAVE's MIDI community](https://community.m-vave.com/midi/#/editor) (it needs an account there), put the
file in a PY slot with MidiSuite, and choose the slot with SHIFT and a key (PY1 is SHIFT and <). SHIFT and ● goes back to the factory
program.

## Moving and sizing blocks

The screen is made of blocks in rows and columns (decks, mixer, two effect panels, synth, pads, input, tabs,
sequencer). Every block can go anywhere and be any size:

- **Size:** drag the line between two blocks (a small bar sits in its middle); both sides grow and shrink together.
  The line stops before a block gets too small to use. A block in a small place is drawn smaller.
- **Moving:** take a block by the six dots at its top left and drag it. Dropped on another block's left, right,
  top or bottom it goes there; dropped on its middle the two swap places; dropped on the very edge of the window
  it becomes a full row or column. Where it will land shows in yellow while dragging.
- **The block's menu:** a click on the same dots opens it: **Zoom (fill the whole surface)** (↙ ALL BLOCKS in the
  top bar puts it back), **Close**, **Back to the standard arrangement**.
- **LAYOUT → Arrange the blocks**: while it is on (✓ DONE shows in the top bar) every block can be taken from
  anywhere. Closed blocks are listed by name in the LAYOUT menu; choosing one brings it back.
- **The sequencer** opens in place of the bottom row and gives it back when closed; moved elsewhere, the bottom row
  returns and the two stay side by side.
- **LAYOUT → Arrangements** keeps the current arrangement under a name and brings it back with one click.

The arrangement is kept when the app is closed and opened again. The plan behind it is in
`docs/plans/blocks-instruments-outs.md` (in Turkish).

## Code files and Claude

Every file in the **CODE** tab is a performance (JavaScript). ▶ in the list starts a file as a layer at the next
bar; several can play at once. **?** lists what can be written. **↗** opens the code in a window of its own (room
to write, and it can go to a second display).

`inst('BASS')` gives an instrument of that name (adding it if there is none); `bass.note`, `bass.seq`,
`bass.patch`, `bass.set('cutoff', 0.4)`, `bass.to('LOW')` (adding that out if needed). `out('LOW').set('fader',
0.8)`, `out('LOW').take('drums')`. `synth` is still the first instrument, so old files play as they did. Files
written with the old Turkish names still work: `drums.kit('Sert')`, `scene('AKIŞ')`, `tab('kod')`.

`deck('A').load('~/Music/guitar.wav')` puts a file on a deck; `deck('A').grid(117, 0)` gives its true tempo and first
beat when they are known. The desk follows the grid of the deck that plays, so a recording cut to the bar stays on it.

For tutorials: `desk.keys(inst('LEAD'))` puts that instrument's keyboard block on the surface, `desk.keypad()` adds
a keypad, `desk.arrange(true)` turns block arranging on (these work while EXPLAIN is on), and `desk.undo()` takes
away the instruments, outs and blocks the file added. `seq.page('all')`, `seq.page('drums')` or `seq.page('BASS')`
turns the sequencer to that page (the pads go there too); `seq.pattern('B')` puts every track on B.

The ✨ box uses the Claude Code installed on this Mac (the app holds no key, and Claude gets no tools):

- **WRITE** writes a file that does what you asked; it opens in the editor and does not play until you start it.
- **SUGGEST** looks at the desk as it is and offers three different options (a sound, the pads and drums, the
  keyboard). Each can be heard first with 🎧 without going to the speakers, played with ▶, or kept with FILE.
  Claude is also told about the instruments, the outs and the sequencer's tracks.

## Plug-ins (Audio Unit and VST3)

**Sampled sounds on this Mac.** With nothing to download, the **♪ … ▾** menu in every instrument block's header
(and the plug-in menu in ROUTING) offers the 128 instruments of the sound bank that comes with macOS under
**Sampled sounds on this Mac**: Violin, Cello, String Ensemble, Grand Piano, Flute, Sitar and the others. With
GarageBand installed, those of its instruments Apple's sampler can play show under **GarageBand instruments**. The
sound chosen plays in the place of that instrument's synth: the keyboard, pads, arpeggiator, sequencer and files
send their notes to it. **Puls synth** brings the synth back. From a file: `inst('VIOLIN').sound('violin')`.

**Saved sounds.** In a plug-in such as Kontakt, load an instrument in its own window (**WINDOW** in ROUTING), then
keep that state under a name with **Save this sound…** in the same ♪ menu: the plug-in, what is loaded in it and its
settings. Saved sounds are at the top of the menu under **Your saved sounds**, come to any instrument with one
click, and are called by name from files: `inst('VIOLIN').sound('Solo Violin')`. Their files are in the `Sounds`
folder of the app's data folder. An effect plug-in is kept the same way and goes on an out or the master:
`mixer.insert('master', 'Master Compressor')`. On this Mac: **Kontakt 8 Player** with **Spitfire Symphony
Orchestra: Discover** (`Solo Violin`) and **Jacob Collier Audience Choir** (`Choir Aa`, `Choir Ee`, `Choir Oo`,
`Choir Mm`). With a sampled plug-in loaded, `--render-show` and `--render-file` play in real time (the samples are
read from disk).

A string can slide: `inst('GUITAR').bend(-1, { at: 6.5 })` moves everything that instrument sounds by that many
semitones (-2 to 2) at a beat, and `bend(0)` puts it back. It reaches plug-in sounds too, as their pitch wheel; how
far they go is theirs to say, two semitones as a rule.

**ROUTING** lists the Audio Units on this Mac (macOS's own included) and the VST3 plug-ins. A plug-in chosen on the
**INSTRUMENT** row plays in the place of the synth; the rows under it are the effect plug-ins each channel and the
master pass through (before the channel's EQ and the effect units). **WINDOW** opens a plug-in's own panel; a VST3
without one gets plain sliders. Choices and plug-in settings are kept with the session.

VST3 plug-ins are looked for in `/Library/Audio/Plug-Ins/VST3` and `~/Library/Audio/Plug-Ins/VST3` (`PULS_VST3`
adds a folder). Each bundle is looked at in a separate helper process, so a plug-in that crashes or does not answer
in 20 seconds cannot take Puls down; it is listed as one that could not be opened. What is found is remembered until
the bundle changes; **RESCAN** looks again. The VST3 side uses Steinberg's VST3 SDK (3.8.1, MIT, `Vendor/vst3`);
the bridge is `Sources/CVST3`.

## Tests

One command runs them all. None of them touches the performer's data (they use the `Puls-Deneme` folder) or sends
sound out:

```bash
scripts/test.sh
```

```bash
scripts/test.sh quick
```

`quick` leaves out the screen test and `swift test` (about a minute).

**Where the tests are.** Most of them live inside the app, in `Sources/Puls/Testing`, because they need what only
the running app has: the real audio engine, the real window and its controls. `SelfTest.swift` runs with `Puls
--selftest`, `UITest.swift` with `Puls --mute --uitest`. `Tests/PulsTests` holds the small `swift test` wrapper that
runs the self-test inside XCTest. On GitHub every push to
main builds the app and runs all but the screen test and `swift test` on it, on an Apple Silicon and on an
Intel Mac with macOS 15 (`.github/workflows/build.yml`). GitHub's Intel Mac is a virtual one that cannot
draw a SwiftUI window, so there the sound, the renders, the stage and the tools are tried but the window is not.

| Suite | What it tries | How it runs |
|---|---|---|
| Self-test | The audio engine, analysis, sync, synth (LFO sync included), effects (EQ, compressor, limiter), scripts; the sequencer's tracks (own length, own switch, own pattern, the scene switch, the page and the pads together, recording to the played instrument), the loop recorder, solo; the groove library, kit balance, session files, Claude's answers, the mouse arithmetic | `Puls --selftest` |
| Smoke test | The whole app opens, goes through a set's first moves (load a sound, turn the pads, pick a groove, the drawer, the sequencer) and must still be standing | `Puls --smoke --mute` |
| Renders | The built-in show and tutorial are played offline; the sound must be sample for sample what was last accepted (`Tests/renders.sha256`) | `Puls --render-show` |
| Stage | The three scenes are drawn off screen; each must come out and differ from the others | `Puls --shots` |
| Tools | Each command-line tool once on something small: writing and analysing a demo track, finding hits, measuring kits, reading a plug-in bundle, playing a code file, Link, asking a stand-in Claude | `Puls --analyze` etc. |
| Screen test | The real window: layout, overflow, knobs and faders, decks, pads, drums, recording, targets, MIDI learn, the six tabs, code files, sessions, pre-listening, the menus and the sequencer's pages by real clicks | `Puls --mute --uitest` |
| swift test | The self-test inside XCTest, in a debug build | `swift test` |

The screen test needs its window to be visible: a window or a full-screen app covering it whole means macOS does
not draw it and clicks land nowhere; the test says so in one line and stops. To run it in front (it takes the
screen for a few minutes):

```bash
open -n --stdout /tmp/puls-uitest.log --stderr /tmp/puls-uitest.log build/Puls.app --args --mute --uitest --front
```

After a change meant to alter the sound, the renders' fingerprint is renewed with:

```bash
scripts/test.sh accept
```

How much of the code the tests run (takes a few minutes, file by file):

```bash
scripts/coverage.sh
```

On 2026-12-17 it was 79.3% of lines and 72.7% of functions; the audio engine 93–100%.

Other checks:

```bash
.build/release/Puls --shots build/shots
```

draws the three scenes to PNG files without opening a window.

```bash
.build/release/Puls --render-show build/show.wav
```

plays the show without speakers into a file and prints the level and the balance every two bars; `--tutorial`
renders the tutorial, `--file=show-psy-violin` any built-in file, and `--render-file piece.js out.wav` any
performance file on disk.

`--plugin-window <a .vst3 bundle> <Sounds folder>/Name.json` opens one VST3 instrument's own window by itself and keeps
what is set up in it as the saved sound of that name.

```bash
.build/release/Puls --link-probe 131
```

joins the network like another Link app, prints the tempo it sees and sets it to 131, to see a Puls opened with
`--link` follow it.

The VST3 tests load three small plug-ins built from `Tests/VST3Fixtures`; without them the VST3 checks are skipped:

```bash
./scripts/build-vst3-fixture.sh
```

## Making a release

Push a version tag on main:

```bash
git tag v0.1.0 && git push origin v0.1.0
```

GitHub then builds one app for both processors with that version in it, tries that same zip on an Apple Silicon and
an Intel Mac, and only if both pass puts it on the Releases page with its checksum and the changes since the
release before (from the `feat`, `fix` and `perf` commits). A tag such as `v0.2.0-beta.1` becomes a pre-release.
The same zip can be made here, without publishing anything:

```bash
scripts/package.sh 0.1.0
```

## How moving parts are drawn

Everything that redraws often (waveforms, meters, knob faces) is an "island": its place in the interface is only a
placeholder, and its own SwiftUI world lives in a separate layer of the window (`IslandLayer`). A waveform redrawn
60 times a second then costs the rest of the interface no layout. Continuously drawn parts (waveforms, meters,
keyboard, pads) are also gathered onto three shared surfaces (`Drawn`, `DrawingBoard`: 60, 30 and 10 frames a
second), because one SwiftUI world each cost more than the drawing. `PULS_FPS=1` prints waveform draws and island
moves per second. Every timed `Canvas` must read `timeline.date` inside its drawing closure, or the system takes the
drawing for unchanged and the picture freezes; `--uitest` checks this with its "waveform is moving" line.

## License

Puls is free software: you can redistribute it and/or modify it under the terms of the GNU General Public
License as published by the Free Software Foundation, either version 3 of the License, or (at your option) any
later version. See [LICENSE](LICENSE).

What is in `Vendor/` keeps its own license: Ableton Link is GPL v2 or later (`Vendor/link`), asio is under the
Boost Software License (in its source files), Steinberg's VST3 SDK is MIT (`Vendor/vst3/LICENSE.txt`).
