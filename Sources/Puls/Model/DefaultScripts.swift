import Foundation

/// The scripts that come with the app. They are copied into the user's Performanslar folder
/// the first time, and from then on the copies there are what runs: edit them freely.
enum DefaultScripts {
    static let showName = "show"
    static let tutorialName = "tutorial"

    /// The names the built-in files had while the app was in Turkish, and what each is called now.
    static let renamed = ["gosteri": "show", "ogretici": "tutorial", "ornek-desen": "example-pattern", "ornek-gecis": "example-snapshots"]

    static let all: [(name: String, source: String)] = [
        (showName, show),
        (tutorialName, tutorial),
        (blocksTourName, blocksTour),
        ("example-pattern", patternExample),
        ("example-snapshots", snapshotExample),
    ]

    /// The built-in two-minute piece, the same one that used to be compiled into the app.
    static let show = #"""
    // THE PULS SHOW: two minutes of melodic techno, 124 BPM, A minor.
    //
    // Not a recording: it plays the app's own decks, synth and effects.
    // Time is counted in beats (a bar = 4 beats). Change the file and press ⌘S and
    // the new version takes over on the next bar.

    bpm(124);
    const A = deck('A'), B = deck('B');

    // Harmony: a chord every two bars. The middle part turns to F, G, A minor, E minor.
    const ARP = { Am: [57, 60, 64], F: [57, 60, 65], C: [55, 60, 64], G: [55, 59, 62], Em: [55, 59, 64] };
    const chordAt = bar => (bar >= 32 && bar < 48)
      ? ['F', 'G', 'Am', 'Em'][((bar - 32) >> 1) % 4]
      : ['Am', 'F', 'C', 'G'][((bar % 32) >> 1) % 4];

    const arpPatch = { mix: 0.5, detune: 0.2, sub: 0.25, unison: 0, reso: 0.4, env: 0.55, key: 0.4,
      fa: 0.05, fd: 0.44, fs: 0.08, fr: 0.4, aa: 0.03, ad: 0.5, as: 0.25, ar: 0.42, glide: 0 };
    const leadPatch = { mix: 0.5, detune: 0.3, sub: 0.2, unison: 0.5, spread: 0.55, reso: 0.15, env: 0.25, key: 0.5,
      fa: 0.3, fd: 0.6, fs: 0.6, fr: 0.6, aa: 0.35, ad: 0.6, as: 0.85, ar: 0.62, glide: 0.35, lfoPitch: 0.06, lfoRate: 0.72 };

    let arpRunning = false;
    function arp(on) { synth.latch(on); synth.arp(on); arpRunning = on; if (!on) synth.allOff(); }
    const macros = ['hue', 'warp', 'zoom', 'density', 'glow', 'speed', 'trails', 'strobe'];
    const channels = ['a', 'b', 'synth', 'input'];

    // Sahneyi kur.
    synth.allOff();
    A.loadStem('drums'); B.loadStem('melody');
    A.quantize(true); A.sync(false); B.sync(false);
    A.tempo(0.5); B.tempo(0.5);
    for (const ch of channels) {
      for (const k of ['gain', 'hi', 'mid', 'lo', 'filter']) set(`mixer.${ch}.${k}`, 0.5);
      fx(1).assign(ch, ch === 'synth');
      fx(2).assign(ch, ch === 'b');
    }
    set('mixer.a.fader', 0.86); set('mixer.a.filter', 0.24);
    set('mixer.b.fader', 0); set('mixer.synth.fader', 0.5);
    set('mixer.xfader', 0.5); set('master.volume', 0.9);
    fx(1).slot(1, { type: 'filter', amount: 0.5, param: 0.3, on: false });
    fx(1).slot(2, { type: 'delay', amount: 0.3, param: 0.31, on: true });
    fx(1).slot(3, { type: 'reverb', amount: 0.25, param: 0.6, on: true });
    fx(2).slot(1, { type: 'reverb', amount: 0.45, param: 0.8, on: false });
    fx(2).slot(2, { type: 'gater', amount: 0, param: 0.375, on: false });
    fx(2).slot(3, { type: 'delay', amount: 0.6, param: 0.44, on: false });
    for (const u of [1, 2]) { fx(u).mix(1); fx(u).power(true); }
    synth.patch(arpPatch, ['sqr', 'saw']);
    set('synth.cutoff', 0.22); set('synth.volume', 0.95);
    synth.arpSet({ mode: 'updown', rate: '1/16', octaves: 2 });
    arp(true);
    for (const m of macros) reset('stage.' + m);
    scene('GEO');

    // Tidy the desk when the show ends or is stopped.
    function tidy() {
      arp(false);
      A.loop(false); A.sync(false);
      for (const ch of channels) { set(`mixer.${ch}.filter`, 0.5); set(`mixer.${ch}.lo`, 0.5); }
      set('mixer.a.fader', 1); set('mixer.b.fader', 1); set('mixer.synth.fader', 0.8);
      fx(1).on(1, false);
      for (const n of [1, 2, 3]) fx(2).on(n, false);
      set('fx2.slot3.amount', 0.35); set('fx1.slot2.amount', 0.3); set('fx1.slot3.amount', 0.25);
      set('synth.noise', 0); set('synth.unison', 0); set('synth.cutoff', 0.55);
      for (const m of macros) reset('stage.' + m);
      set('mixer.xfader', 0.5);
    }
    onStop(() => { A.pause(); B.pause(); tidy(); });

    // The arpeggio follows the chords for as long as it runs.
    for (let seg = 0; seg < 32; seg++) {
      at(Math.max(0, seg * 8 - 0.08), () => { if (arpRunning) synth.chord(ARP[chordAt(seg * 2)]); });
    }

    // Lead: each note runs a little into the next, and the synth glides between them.
    const lead = (note, beat, length) => synth.note(note, { at: beat, length: length + 0.06, velocity: 0.9 });

    // An eight-beat drum roll: the loop halves and halves again; then the drums rest half a beat,
    // line up with the melody deck and wait for the drop.
    function roll(s) {
      at(s + 0.02, () => { A.sync(false); A.loopBeats(1); A.loop(true); });
      at(s + 4, () => { set('fx2.slot2.param', 0.625); synth.arpSet({ rate: '1/32' }); });
      at(s + 4.02, () => A.halve());
      at(s + 6.02, () => A.halve());
      at(s + 7.02, () => A.halve());
      at(s + 7.5, () => { set('mixer.a.fader', 0); A.loop(false); A.alignTo(B); });
      at(s + 7.7, () => set('mixer.a.filter', 0.5));
      at(s + 7.94, () => set('mixer.a.fader', 0.86));
    }

    // A two-beat stutter on the melody deck; if asked, the drums cut out on the second beat.
    function stutter(s, cut) {
      at(s, () => { set('fx2.slot3.param', 0.375); set('fx2.slot3.amount', 0.9); });
      at(s + 1, () => { set('fx2.slot3.param', 0.625); if (cut) set('mixer.xfader', 1); });
      at(s + 1.95, () => { set('fx2.slot3.amount', 0); if (cut) set('mixer.xfader', 0.5); });
    }

    // What every drop puts back.
    function land(strobe) {
      fx(2).on(2, false);
      set('fx2.slot2.amount', 0); set('fx2.slot2.param', 0.375);
      set('fx2.slot1.amount', 0.25);
      set('synth.reso', 0.45); set('synth.noise', 0);
      set('fx1.slot2.amount', 0.4); set('fx1.slot3.amount', 0.3);
      set('mixer.synth.fader', 0.9);
      set('stage.strobe', strobe); set('stage.zoom', 0.5); set('stage.warp', 0.35); set('stage.trails', 0.6);
      A.loopBeats(4);
    }

    // Bars 1-4: the drums come in under a closed filter, the arpeggio far away.
    ramp('mixer.a.filter', 0, 16, 0.24, 0.5);
    ramp('mixer.synth.fader', 0, 16, 0.55, 0.88);
    ramp('synth.cutoff', 0, 16, 0.22, 0.42);

    // Bars 5-8: the pad and the motif come in.
    ramp('mixer.b.fader', 16, 30, 0, 0.8);
    ramp('synth.cutoff', 16, 32, 0.42, 0.56);
    ramp('fx1.slot2.amount', 24, 32, 0.3, 0.42);
    ramp('mixer.a.filter', 30, 31.6, 0.5, 0.78);
    at(31.9, () => set('mixer.a.filter', 0.5));

    // Bars 9-16: everything together.
    at(32, () => scene('NEON'));
    ramp('synth.cutoff', 32, 48, 0.56, 0.66);
    ramp('synth.reso', 32, 48, 0.4, 0.5);
    ramp('mixer.xfader', 44, 46, 0.5, 0.3);
    ramp('mixer.xfader', 46, 48, 0.3, 0.5);
    ramp('stage.hue', 32, 64, 0, 0.25);
    ramp('mixer.a.filter', 60, 63.9, 0.5, 0.84);

    // Bars 17-20: the first break. The drums drop to the hi-hat, the pad opens, the lead plays.
    at(64, () => { scene('FLOW'); arp(false); synth.patch(leadPatch, ['saw', 'saw']); fx(2).on(1, true); });
    ramp('mixer.a.fader', 64, 66, 0.86, 0.38);
    ramp('mixer.b.fader', 64, 68, 0.8, 0.95);
    ramp('mixer.synth.fader', 64, 66, 0.88, 0.92);
    ramp('fx1.slot3.amount', 64, 66, 0.25, 0.5);
    ramp('fx1.slot2.amount', 64, 66, 0.42, 0.48);
    ramp('synth.cutoff', 64, 80, 0.5, 0.72);
    ramp('stage.warp', 64, 80, 0.3, 0.7);
    ramp('stage.trails', 64, 72, 0.6, 0.85);
    lead('e5', 64.02, 2); lead('d5', 66, 2); lead('c5', 68, 3); lead('b4', 71, 1);
    lead('a4', 72, 2); lead('c5', 74, 2); lead('e5', 76, 2); lead('f5', 78, 1); lead('g5', 79, 0.8);

    // Bars 21-24: the first build. The filters climb, the melody stutters, the drums loop shorter and shorter.
    at(80, () => { synth.patch(arpPatch, ['sqr', 'saw']); arp(true); synth.chord(ARP.C); fx(2).on(2, true); });
    ramp('synth.cutoff', 80.1, 95.5, 0.3, 0.8);
    ramp('synth.reso', 80.1, 95.5, 0.4, 0.62);
    ramp('mixer.a.fader', 80, 82, 0.38, 0.88);
    ramp('mixer.a.filter', 80, 95.4, 0.62, 0.79);
    ramp('synth.noise', 80.1, 95.5, 0, 0.5);
    ramp('fx2.slot2.amount', 80, 94, 0, 0.85);
    ramp('fx1.slot2.amount', 88, 95, 0.48, 0.6);
    ramp('stage.strobe', 88, 95.5, 0, 0.7);
    ramp('stage.zoom', 88, 95.5, 0.5, 0.85);
    roll(88);

    // Bars 25-32: the first drop.
    at(96, () => { scene('NEON'); synth.arpSet({ rate: '1/16' }); set('mixer.b.fader', 0.85); land(0.12); });
    ramp('synth.cutoff', 96.1, 112, 0.7, 0.8);
    ramp('mixer.xfader', 104, 106, 0.5, 0.68);
    ramp('mixer.xfader', 106, 108, 0.68, 0.5);
    ramp('mixer.a.filter', 110, 111.6, 0.5, 0.8);
    at(111.94, () => set('mixer.a.filter', 0.5));
    at(112, () => synth.arpSet({ octaves: 3 }));
    ramp('synth.cutoff', 120, 127.5, 0.8, 0.5);
    at(124, () => fx(2).slot(3, { type: 'repeat', amount: 0, param: 0.375, on: true }));
    stutter(126, false);

    // Bars 33-40: the middle part. The harmony turns, the bass moves to the off-beat, the arpeggio drops to eighths and goes through the phaser.
    at(128, () => {
      scene('GEO');
      synth.arpSet({ rate: '1/8', octaves: 2 });
      fx(1).slot(1, { type: 'phaser', amount: 0.45, param: 0.3, on: true });
      set('fx1.slot2.amount', 0.5);
      set('stage.warp', 0.5); set('stage.strobe', 0);
    });
    ramp('synth.cutoff', 128, 152, 0.5, 0.64);
    ramp('stage.hue', 128, 160, 0.25, 0.6);
    ramp('stage.density', 128, 160, 0.5, 0.8);
    stutter(142, true);
    ramp('mixer.a.lo', 156, 159.5, 0.5, 0);
    stutter(158, false);

    // Bars 41-44: the second break. Only the top of the drums stays; a second, higher lead.
    at(160, () => {
      scene('FLOW'); arp(false); synth.patch(leadPatch, ['saw', 'saw']);
      fx(1).on(1, false); fx(2).on(1, true); set('fx2.slot1.amount', 0.5);
    });
    ramp('mixer.a.fader', 160, 162, 0.86, 0.5);
    ramp('mixer.b.fader', 160, 164, 0.85, 0.95);
    ramp('fx1.slot3.amount', 160, 162, 0.3, 0.55);
    ramp('synth.cutoff', 160, 176, 0.52, 0.76);
    ramp('stage.warp', 160, 176, 0.5, 0.85);
    ramp('stage.trails', 160, 168, 0.6, 0.9);
    lead('a5', 160.02, 2); lead('g5', 162, 1); lead('f5', 163, 1); lead('e5', 164, 2); lead('c5', 166, 2);
    lead('d5', 168, 2); lead('b4', 170, 1); lead('d5', 171, 1); lead('g5', 172, 3); lead('a5', 175, 0.8);

    // Bars 45-48: the second build.
    at(176, () => {
      synth.patch(arpPatch, ['sqr', 'saw']); arp(true);
      synth.arpSet({ rate: '1/16', octaves: 2 });
      synth.chord(ARP.Am); fx(2).on(2, true); set('mixer.a.lo', 0.5);
    });
    ramp('synth.cutoff', 176.1, 191.5, 0.3, 0.84);
    ramp('synth.reso', 176.1, 191.5, 0.4, 0.66);
    ramp('mixer.a.fader', 176, 178, 0.5, 0.88);
    ramp('mixer.a.filter', 176, 191.4, 0.62, 0.8);
    ramp('synth.noise', 176.1, 191.5, 0, 0.55);
    ramp('fx2.slot2.amount', 176, 190, 0, 0.9);
    ramp('fx1.slot2.amount', 184, 191, 0.5, 0.62);
    ramp('stage.strobe', 180, 191.5, 0, 0.85);
    ramp('stage.zoom', 180, 191.5, 0.5, 0.9);
    roll(184);

    // Bars 49-60: the last drop. The first harmony returns; a ride, a shimmer on top, a three-octave arpeggio in two voices.
    at(192, () => {
      scene('NEON'); synth.arpSet({ rate: '1/16', octaves: 3 });
      set('synth.unison', 0.25); set('synth.spread', 0.5); set('mixer.b.fader', 0.9); land(0.2);
    });
    ramp('synth.cutoff', 192.1, 224, 0.72, 0.84);
    ramp('stage.hue', 192, 240, 0.6, 1);
    ramp('mixer.a.filter', 206, 207.6, 0.5, 0.8);
    at(207.94, () => set('mixer.a.filter', 0.5));
    stutter(222, true);
    at(224, () => { scene('GEO'); fx(1).on(1, true); set('fx1.slot1.amount', 0.4); });
    ramp('mixer.xfader', 232, 234, 0.5, 0.32);
    ramp('mixer.xfader', 234, 236, 0.32, 0.5);
    ramp('mixer.a.filter', 238, 239.6, 0.5, 0.78);
    at(239.94, () => set('mixer.a.filter', 0.5));

    // Bars 61-64 and after: the filters close, the delays die away.
    at(240, () => { scene('NEON'); fx(2).slot(3, { type: 'delay', amount: 0.6, param: 0.44, on: false }); });
    ramp('synth.cutoff', 240, 256, 0.84, 0.3);
    ramp('mixer.a.filter', 246, 256, 0.5, 0.2);
    ramp('mixer.b.fader', 248, 256, 0.9, 0.5);
    ramp('stage.strobe', 240, 248, 0.2, 0);
    at(252, () => { fx(2).on(3, true); set('fx1.slot2.amount', 0.65); });
    at(256.2, () => { arp(false); scene('GEO'); });
    at(264, () => { tidy(); done(); });

    // Start: the melody deck keeps time, the drum deck follows it; the clock counts from zero.
    A.sync(true);
    B.play(); A.play();
    clock.reset();
    """#

    /// The four-minute tutorial. Its second half plays the show's own arrangement, taken from
    /// the show's source and moved later in time, so the two can never drift apart.
    static let tutorial: String = {
        func slice(_ from: String, _ to: String) -> String {
            guard let a = show.range(of: from), let b = show.range(of: to, range: a.upperBound..<show.endIndex) else { return "" }
            return String(show[a.lowerBound..<b.lowerBound])
        }
        let shared = slice("const ARP", "// Sahneyi kur.")
        let arrangement = slice("// The arpeggio follows the chords for as long as it runs.", "at(264, () => { tidy(); done(); });")
        return tutorialHead + shared + tutorialBody
            + "\n// Second half: the SHOW from its bar 17 on, O beats later.\n(function (at, ramp, synth) {\n" + arrangement + "})(\n"
            + "  (b, f) => { if (b >= 63.9) at(b + O, f); },\n"
            + "  (id, a, b, v0, v1) => { if (a >= 64) ramp(id, a + O, b + O, v0, v1); },\n"
            + "  { ...synth, note: (n, o = {}) => { if ((o.at ?? 0) >= 63.9) synth.note(n, { ...o, at: o.at + O }); } }\n);\n"
            + tutorialTail
    }()

    private static let tutorialHead = #"""
    // THE PULS TUTORIAL: the whole desk in four minutes. 124 BPM, A minor.
    //
    // The app plays by itself and writes on screen what it is doing; the yellow frame shows the control
    // it is moving at that moment. With EXPLAIN off in CODE it only plays.
    // The first half introduces the desk piece by piece, the second half plays the SHOW's arrangement.

    bpm(124);
    const A = deck('A'), B = deck('B');
    const O = 216;   // in the second half the SHOW's beats play this much later

    """#

    private static let tutorialBody = #"""
    const bassPatch = { mix: 0.35, sub: 0.6, detune: 0.1, unison: 0, reso: 0.3, env: 0.5, key: 0.3,
      fa: 0.02, fd: 0.45, fs: 0.1, fr: 0.3, aa: 0.02, ad: 0.5, as: 0.9, ar: 0.25, glide: 0, lfoPitch: 0, noise: 0 };
    const strips = [...channels, 'pad'];

    // Words on screen: the part's heading and a caption. With `on`, that control gets the yellow frame.
    const chapter = (beat, name) => at(beat, () => title(name));
    const cap = (beat, text, on, len = 8) => at(beat, () => say(text, on ? { on, for: len } : { for: len }));

    // Set the desk up.
    synth.allOff();
    seq.run(false); seq.show(false);
    A.loadStem('drums'); B.loadStem('melody');
    A.quantize(true); A.sync(false); B.sync(false);
    A.tempo(0.5); B.tempo(0.5);
    for (const ch of strips) {
      for (const k of ['gain', 'hi', 'mid', 'lo', 'filter']) set(`mixer.${ch}.${k}`, 0.5);
      fx(1).assign(ch, ch === 'synth');
      fx(2).assign(ch, ch === 'b');
      fx(3).assign(ch, false); fx(4).assign(ch, false);
    }
    set('mixer.a.fader', 0.86); set('mixer.a.filter', 0.24);
    set('mixer.b.fader', 0); set('mixer.synth.fader', 0); set('mixer.pad.fader', 0.85);
    set('mixer.xfader', 0.5); set('master.volume', 0.9);
    fx(1).slot(1, { type: 'filter', amount: 0.5, param: 0.3, on: false });
    fx(1).slot(2, { type: 'delay', amount: 0.3, param: 0.31, on: true });
    fx(1).slot(3, { type: 'reverb', amount: 0.25, param: 0.6, on: true });
    fx(2).slot(1, { type: 'reverb', amount: 0.45, param: 0.8, on: false });
    fx(2).slot(2, { type: 'gater', amount: 0, param: 0.375, on: false });
    fx(2).slot(3, { type: 'delay', amount: 0.6, param: 0.44, on: false });
    for (const u of [1, 2]) { fx(u).mix(1); fx(u).power(true); }
    synth.patch(arpPatch, ['sqr', 'saw']);
    set('synth.cutoff', 0.25); set('synth.volume', 0.95);
    synth.arpSet({ mode: 'updown', rate: '1/16', octaves: 2 });
    for (const m of macros) reset('stage.' + m);
    scene('GEO'); drums.mode('drum');

    // Tidy the desk when it ends or is stopped.
    function tidy() {
      arp(false);
      seq.run(false); seq.show(false);
      A.loop(false); A.sync(false);
      for (const ch of strips) { set(`mixer.${ch}.filter`, 0.5); set(`mixer.${ch}.lo`, 0.5); }
      set('mixer.a.fader', 1); set('mixer.b.fader', 1); set('mixer.synth.fader', 0.8); set('mixer.pad.fader', 0.85);
      fx(1).on(1, false);
      for (const n of [1, 2, 3]) fx(2).on(n, false);
      set('fx2.slot3.amount', 0.35); set('fx1.slot2.amount', 0.3); set('fx1.slot3.amount', 0.25);
      set('synth.noise', 0); set('synth.unison', 0); set('synth.cutoff', 0.55);
      for (const m of macros) reset('stage.' + m);
      set('mixer.xfader', 0.5);
      snapshot.delete('tutorial-bright'); snapshot.delete('tutorial-dark');
      title('');
    }
    onStop(() => { A.pause(); B.pause(); tidy(); });

    // 1 · DECK (bars 1-8): the drums come in under a closed filter.
    chapter(0, '1 · Deck');
    cap(0.5, "Deck A is playing. PLAY starts it; press again to stop.", 'deckA.play', 7);
    cap(8, "The coloured strip is the track itself: the line in the middle is what you hear right now.", 'deckA.wave', 7);
    cap(16, "With FILTER closed the sound is muffled. I open it: the drums brighten.", 'mixer.a.filter', 12);
    ramp('mixer.a.filter', 16, 30, 0.24, 0.5);

    // 2 · MIXER (bars 9-16): the second deck comes in.
    chapter(32, '2 · Mixer');
    cap(32, "SYNC is on for Deck A: it takes its tempo and beat from Deck B, so the two stay lined up.", 'deckA.sync', 8);
    cap(40, "Deck B was already playing, but silent. I bring it up with the channel fader.", 'mixer.b.fader', 11);
    ramp('mixer.b.fader', 40, 54, 0, 0.8);
    cap(52, "The crossfader slides between the two decks: left is A, right is B.", 'mixer.xfader', 10);
    ramp('mixer.xfader', 54, 57, 0.5, 0.24);
    ramp('mixer.xfader', 57, 60, 0.24, 0.5);

    // 3 · SYNTH (bars 17-28): the arpeggio follows the chords.
    chapter(64, '3 · Synth and keyboard');
    at(64, () => { arp(true); synth.chord(ARP[chordAt(16)]); });
    for (let seg = 9; seg < 20; seg++) {
      at(seg * 8 - 0.08, () => { if (arpRunning) synth.chord(ARP[chordAt(seg * 2)]); });
    }
    ramp('mixer.synth.fader', 64, 72, 0, 0.85);
    ramp('synth.cutoff', 64, 100, 0.25, 0.6);
    cap(64, "ARP is on: it plays the held chord by itself, one note after another.", 'synth.arp', 9);
    cap(75, "CUTOFF is the synth's filter. As I open it the arpeggio comes forward.", 'synth.cutoff', 10);
    cap(87, "You can play this synth too: A S D F G H J K are the white keys, W E T Y U the black ones, Z and X the octave.", 'keyboard', 12);
    cap(101, "The chord changes every two bars: A minor, F, C, G. LATCH keeps the chord held.", 'synth.latch', 10);

    // 4 · EFFECTS (bars 29-40).
    chapter(112, '4 · Effects');
    cap(112, "FX 1 is on the synth. DELAY echoes the sound: I turn it up.", 'fx1.slot2.amount', 11);
    ramp('fx1.slot2.amount', 112, 124, 0.3, 0.55);
    cap(124, "REVERB puts the sound in a room.", 'fx1.slot3.amount', 8);
    ramp('fx1.slot3.amount', 124, 132, 0.25, 0.5);
    at(132, () => fx(2).on(2, true));
    ramp('fx2.slot2.amount', 132, 148, 0, 0.8);
    cap(133, "FX 2 is on Deck B. GATER chops the sound in time with the beat.", 'fx2.slot2.amount', 10);
    cap(145, "The FX1-FX4 buttons under each channel send that channel to that effect unit.", 'mixer.b.fx2', 8);
    cap(153, "Every block can be moved by the six dots at its top left, and resized by the line between two blocks. + BLOCK adds more.", 'mixer', 7);
    ramp('mixer.a.filter', 152, 159.6, 0.5, 0.74);
    ramp('mixer.a.fader', 152, 159.6, 0.86, 0.7);
    ramp('synth.cutoff', 152, 159.6, 0.6, 0.82);

    // 5 · PADS and SEQUENCER (bars 41-58): the decks fall silent, and the app's own sequencer plays the drums and the bass.
    chapter(160, '5 · Pads and sequencer');
    at(160, () => {
      arp(false); scene('NEON');
      fx(2).on(2, false); set('fx2.slot2.amount', 0);
      set('mixer.a.filter', 0.5); set('fx1.slot2.amount', 0.2); set('fx1.slot3.amount', 0.3);
    });
    ramp('mixer.a.fader', 160, 162, 0.7, 0);
    ramp('mixer.b.fader', 160, 165, 0.8, 0);
    drums.hit('crash', { at: 160 });
    cap(160.5, "The pads play drums: each pad is a sound. Click, tap, or hit a MIDI pad.", 'pads', 6);
    cap(166.5, "Their NOTES face turns them into a keyboard for any instrument, always in key.", 'pads', 5.5);
    for (let b = 164; b < 172; b++) {
      drums.hit('kick', { at: b }); drums.hit('hat', { at: b + 0.5 });
      if ((b - 164) % 2 === 1) drums.hit('clap', { at: b });
    }
    at(171.5, () => {
      seq.show(true); seq.pattern('A'); seq.bars(1); drums.clear(); seq.clearNotes();
      synth.allOff(); synth.patch(bassPatch, ['saw', 'sqr']);
      set('synth.cutoff', 0.36); set('mixer.synth.fader', 0.9);
    });
    cap(172, "The sequencer: drum lanes on top, synth notes below, the bar ruler above them.", 'seq.grid', 4);
    at(176, () => { drums.steps('kick', 'x...x...x...x...'); seq.run(true); });
    cap(176, "Click a cell to put a hit, click again to remove it. A kick on all four beats.", 'seq.drums', 8);
    at(184, () => drums.steps('hat', '..x...x...x...x.'));
    cap(184, "Hats in between.", 'seq.drums', 6);
    at(192, () => drums.steps('clap', '....x.......x...'));
    cap(192, "A clap on two and four.", 'seq.drums', 6);
    at(200, () => seq.line('a1 _ ~ a1 ~ ~ a2 ~ a1 _ ~ g1 ~ c2 _ ~'));
    cap(200, "The grid below is the synth's. I wrote a bass line; drag a note to the right to make it longer.", 'seq.roll', 6);
    cap(206, "LANE: up to four lanes of notes, each playing an instrument of its own, so the sequencer holds a bass while you play another.", 'seq.lanes', 6);
    at(212, () => {
      seq.pattern('B'); seq.bars(2); drums.clear();
      drums.steps('kick', 'x...x...x...x...x...x...x..x..x.');
      drums.steps('hat', '..x...x...x...x...x...x...x.x.xx');
      drums.steps('clap', '....x.......x.......x.......x..x');
      drums.steps('rim', '.......x.........x.....x........');
      seq.line('a1 _ ~ a1 ~ ~ a2 ~ a1 _ ~ g1 ~ c2 _ ~ a1 _ ~ a1 ~ ~ e2 ~ d2 _ ~ c2 ~ g1 _ ~');
    });
    cap(212, "I prepared pattern B while A was playing: at the end of the bar it moved to B by itself.", 'seq.patterns', 10);
    // The decks are rewound while silent; in the second half they come in at the SHOW's bar 17.
    at(220.3, () => B.seek(B.beat() - O));
    at(222.3, () => A.alignTo(B));
    cap(222, "With REC on, what you play on the pads and the keyboard is written into the looping pattern.", 'seq.rec', 9);

    // 6 · SNAPSHOTS and STAGE (bars 59-70): the sequencer keeps playing.
    chapter(232, '6 · Snapshots and stage');
    at(232, () => { seq.show(false); tab('code'); snapshot.save('tutorial-bright'); scene('FLOW'); });
    cap(232, "I saved the desk as it is now as a snapshot: SNAPSHOTS at the bottom of the CODE tab.", 'code.snapshots', 8);
    ramp('synth.cutoff', 240, 248, 0.36, 0.2);
    ramp('mixer.pad.filter', 240, 248, 0.5, 0.3);
    ramp('fx1.slot3.amount', 240, 248, 0.3, 0.62);
    cap(240, "I darken the sound: the filters close, the reverb grows.", 'mixer.pad.filter', 8);
    at(248.3, () => snapshot.save('tutorial-dark'));
    at(252, () => recall('tutorial-bright', { over: 8 }));
    cap(252, "I recalled the first snapshot: the whole desk glides back over two bars.", 'code.snapshots', 9);
    at(262, () => { tab('sahne'); scene('GEO'); });
    cap(262, "The STAGE tab runs the visuals: three scenes, eight macros.", 'stage.scene3', 7);
    ramp('stage.warp', 264, 278, 0.3, 0.8);
    ramp('stage.hue', 264, 278, 0, 0.4);
    cap(270, "WARP bends the picture, HUE colours it. Every move of a control leaves a mark on the stage.", 'stage.warp', 9);
    ramp('mixer.pad.filter', 272, 279.6, 0.5, 0.84);
    drums.hit('crash', { at: 280 });
    at(279.9, () => {
      // The sequencer falls silent, and the desk takes the state of the SHOW's bar 17 for the decks and the arpeggio.
      seq.run(false); synth.allOff();
      set('mixer.pad.filter', 0.5);
      set('mixer.a.fader', 0.86); set('mixer.b.fader', 0.8); set('mixer.synth.fader', 0.88);
      set('fx1.slot2.amount', 0.42); set('fx1.slot3.amount', 0.25);
      for (const m of macros) reset('stage.' + m);
    });

    // 7 · ALL TOGETHER (bars 71-86): break, build, the first drop.
    chapter(280, '7 · All together');
    cap(280.5, "The decks are back. The drums are low, the pad open; the synth plays a melody.", 'mixer.a.fader', 8);
    cap(296, "The build: the filters climb, GATER chops the melody.", 'mixer.a.filter', 8);
    cap(304, "LOOP makes the drums repeat shorter and shorter: a beat, a half, a quarter.", 'deckA.loop', 7);
    cap(312, "The drop. Everything together: two decks, the arpeggio, the effects.", 'mixer', 8);
    cap(321, "The crossfader brings Deck B forward for a moment.", 'mixer.xfader', 6);

    // 8 · CODE and CLAUDE (bars 87-102): the middle part, the second break, the last build.
    chapter(344, '8 · Code and Claude');
    at(344.5, () => tab('code'));
    cap(345, "This whole performance is one file, open in the CODE tab. Change it and press ⌘S: the new version plays from the next bar.", 'code.editor', 12);
    cap(359, "Type what you want in the ✨ box. WRITE has a file written; SUGGEST offers three options: 🎧 to listen, ▶ to play.", 'code.ask', 14);
    cap(376, "The ▶ in the list adds a file as a layer: several files can play at once.", 'code.files', 10);
    cap(392, "The last build: the filter, the noise and the strobe climb together.", 'synth.cutoff', 10);

    // 9 · FINALE (bars 103-118) and the close.
    chapter(408, '9 · Finale');
    cap(408.5, "Finale: a ride, a shimmer on top, a three-octave arpeggio.", 'deckB.wave', 8);
    cap(424, "REC at the top right records what comes out: into Puls in your Music folder.", 'master.rec', 10);
    at(434, () => tab('routing'));
    cap(434, "ROUTING adds instruments (more synths, plug-ins), inputs and outs, and sends each to a mixer channel of its own.", 'tabs', 6);
    cap(440, "HIDE (Tab) takes the controls away and leaves the stage full screen. 2ND SCREEN sends the stage to a projector.", 'stage.hideUI', 12);
    cap(456, "The filters close, the delays die away.", 'mixer.a.filter', 8);
    chapter(472, 'Your turn');
    at(472, () => tab('library'));
    // The decks are done: the sequencer's pattern A and the bass play the close, then fade.
    at(472.4, () => {
      synth.allOff(); synth.patch(bassPatch, ['saw', 'sqr']);
      set('synth.cutoff', 0.34); set('mixer.synth.fader', 0.85); set('mixer.pad.fader', 0.8);
      set('fx1.slot2.amount', 0.3); set('fx1.slot3.amount', 0.4);
      seq.pattern('A'); seq.run(true);
    });
    ramp('mixer.pad.filter', 480, 495, 0.5, 0.2);
    ramp('synth.cutoff', 480, 495, 0.34, 0.16);
    ramp('mixer.pad.fader', 488, 495.5, 0.8, 0);
    ramp('mixer.synth.fader', 488, 495.5, 0.85, 0);
    at(472.5, () => tab('kitaplik'));
    cap(472.6, "That's it. Drag your own tracks into the LIBRARY, load one on a deck and press PLAY.", 'tabs', 12);
    cap(486, "When you are stuck, rest the pointer on a control: it says what it does.", null, 9);

    """#

    private static let tutorialTail = #"""

    at(496, () => { tidy(); done(); });

    // Start: the melody deck keeps time, the drum deck follows it; the clock counts from zero.
    A.sync(true);
    B.play(); A.play();
    clock.reset();
    """#

    static let blocksTourName = "tutorial-blocks"

    /// A short second tutorial: the blocks on the surface, instruments and outs.
    static let blocksTour = #"""
    // THE BLOCKS TOUR: blocks, instruments and outs in a minute and a half. 112 BPM.
    // @tutorial
    //
    // The line above makes this file a tutorial: it is listed in the menu beside the TUTORIAL button.
    // (A file with "// @show" on a line of its own is listed beside SHOW the same way.)
    // It adds an instrument, an out, a keyboard block and a keypad to show them, and takes them away at the end.

    bpm(112);
    const chapter = (beat, name) => at(beat, () => title(name));
    const cap = (beat, text, on, len = 8) => at(beat, () => say(text, on ? { on, for: len } : { for: len }));

    synth.allOff();
    seq.run(false); seq.show(false);
    drums.mode('drum');
    let lead = null;

    function tidy() {
      drums.stop('tour-beat');
      if (lead) { lead.stop('tour-line'); lead.allOff(); }
      seq.show(false); drums.mode('drum');
      desk.undo();
      title('');
    }
    onStop(tidy);

    // A quiet beat under the talk.
    drums.seq('kick ~ kick ~, ~ ~ ~ hat ~ ~ hat ~', { name: 'tour-beat', velocity: 0.6 });

    // 1 · BLOCKS
    chapter(0, '1 · Blocks');
    cap(0.5, "Everything on screen is a block: the decks, the mixer, the pads, the synth. ARRANGE lets you move them.", 'top.arrange', 9);
    at(4, () => desk.arrange(true));
    cap(10, "While ARRANGE is on, take a block anywhere on it and drop it on the edge of another block to put it there, or on its middle to make the two change places.", 'mixer', 11);
    cap(22, "The line between two blocks can be dragged: one gets bigger, the other smaller. Click DONE when you are finished.", 'top.arrange', 9);
    at(31, () => desk.arrange(false));

    // 2 · INSTRUMENTS
    chapter(32, '2 · Instruments');
    cap(32.5, "+ BLOCK puts more blocks on the surface: one you closed, a new instrument, an input, a keypad.", 'top.addBlock', 10);
    at(43.5, () => {
      lead = inst('TOUR LEAD');
      lead.patch({ mix: 0.4, detune: 0.15, sub: 0.2, reso: 0.3, env: 0.5, key: 0.4, fa: 0.02, fd: 0.4, fs: 0.2, fr: 0.3, aa: 0.02, ad: 0.45, as: 0.5, ar: 0.3 }, ['saw', 'sqr']);
      lead.set('cutoff', 0.5); lead.set('volume', 0.8);
      lead.to('TOUR OUT');
      out('TOUR OUT').set('fader', 0.75);
      desk.keys(lead);
      lead.seq('a3 ~ c4 e4 ~ a4 ~ e4, a2 ~ ~ ~', { cycle: 4, name: 'tour-line', gate: 0.6, velocity: 0.7 });
    });
    at(44, () => say("I added an instrument, TOUR LEAD, with a keyboard block of its own. It is playing now; you could play it too.", { on: 'keys.' + lead.index, for: 11 }));

    // 3 · OUTS
    chapter(56, '3 · Outs');
    at(56.5, () => say("The top of a block says where its sound goes: the arrow and a name. Click it to pick another mixer channel, or a new one.", { on: 'keys.' + lead.index + '.out', for: 11 }));
    at(68, () => say("TOUR LEAD goes to an out of its own, TOUR OUT: a channel in the mixer with its own fader, EQ, filter and effects.", { on: out('TOUR OUT').id('fader'), for: 10 }));
    at(70, () => { const f = out('TOUR OUT').id('fader'); ramp(f, 70, 73, 0.75, 0.3); ramp(f, 73, 77, 0.3, 0.75); });
    cap(79, "+ OUT in the mixer adds an empty channel. Then send a block to it from the top of that block.", 'mixer.addOut', 9);

    // 4 · SEQUENCER LANES
    chapter(88, '4 · Sequencer lanes');
    at(88, () => seq.show(true));
    cap(89, "The sequencer holds up to four lanes of notes. LANE picks the lane, and which instrument that lane plays.", 'seq.lanes', 10);
    cap(100, "So one lane can keep a bass going on one instrument while another lane plays TOUR LEAD.", 'seq.roll', 9);

    // 5 · PADS AND KEYPADS
    chapter(110, '5 · Pads and keypads');
    at(110, () => { seq.show(false); drums.mode('notes'); });
    cap(111, "The pads' NOTES face turns them into a keyboard for any instrument. Every pad is a note of the scale, so nothing sounds wrong.", 'pads', 10);
    at(122, () => { drums.mode('drum'); desk.keypad(); });
    cap(123, "A keypad is one more set of sixteen pads with an instrument of its own. + BLOCK adds up to four of them.", 'keypad0', 10);
    cap(134, "That is the tour. What I added is taken away again now; add your own with + BLOCK and + OUT.", null, 9);
    at(144, () => { tidy(); done(); });

    clock.reset();
    """#

    static let patternExample = #"""
    // A LIVE CODE EXAMPLE: have the synth play a looping phrase.
    //
    // ⌘S or RUN: the code takes over on the next bar, the music does not stop.
    // Pattern writing:  steps separated by spaces share the bar equally
    //   ~        sus
    //   a3*2     twice in the same step
    //   [c4 e4]  squeeze two notes into one step
    //   <a3 f3>  play the next one each time round

    bpm(124);                       // with no deck playing, the tempo comes from here
    synth.arp(false);
    synth.patch({ sub: 0.3, reso: 0.4, env: 0.55, fd: 0.44, fs: 0.08, ad: 0.5, as: 0.25 }, ['sqr', 'saw']);
    set('synth.cutoff', 0.5);
    set('mixer.synth.fader', 0.85);

    // A bass phrase that loops every four beats, and an eight-beat melody over it.
    synth.seq('<a2 f2 c3 g2> ~ a2*2 [~ a3]', { cycle: 4, name: 'bass', gate: 0.6 });
    synth.seq('e5 ~ c5 [b4 a4] ~ e5 d5 ~', { cycle: 8, name: 'melody', velocity: 0.7 });

    // Open and close the filter every four bars.
    every(16, i => {
      const t = now();
      ramp('synth.cutoff', t, t + 8, 0.4, 0.75);
      ramp('synth.cutoff', t + 8, t + 16, 0.75, 0.4);
      log('round', i);
    });

    onStop(() => synth.allOff());
    """#

    static let snapshotExample = #"""
    // A SNAPSHOT EXAMPLE: go back and forth between two snapshots every eight beats.
    //
    // First set the desk up the way you like and save it as "calm" with "+ SNAP" in the CODE tab;
    // then change some knobs and save another snapshot as "full". This file moves between the two.

    every(16, i => {
      recall(i % 2 === 0 ? 'full' : 'calm', { over: 8 });
      log(i % 2 === 0 ? 'full' : 'calm');
    });
    """#
}
