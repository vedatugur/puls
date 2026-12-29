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
        (psyName, psy),
        (tutorialName, tutorial),
        (blocksTourName, blocksTour),
        (nightDriveName, nightDrive),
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
    cap(153, "Every block can be moved by the six dots at its top left, and resized by the line between two blocks. The LAYOUT menu adds more.", 'mixer', 7);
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
      seq.show(true); seq.page('drums'); seq.pattern('A'); seq.bars(1); drums.clear(); seq.clearNotes();
      synth.allOff(); synth.patch(bassPatch, ['saw', 'sqr']);
      set('synth.cutoff', 0.36); set('mixer.synth.fader', 0.9);
    });
    cap(172, "The sequencer, on the DRUMS page: a row for every drum under the bar ruler.", 'seq.grid', 4);
    at(176, () => { drums.steps('kick', 'x...x...x...x...'); seq.run(true); });
    cap(176, "Click a cell to put a hit, click again to remove it. A kick on all four beats.", 'seq.drums', 8);
    at(184, () => drums.steps('hat', '..x...x...x...x.'));
    cap(184, "Hats in between.", 'seq.drums', 6);
    at(192, () => drums.steps('clap', '....x.......x...'));
    cap(192, "A clap on two and four.", 'seq.drums', 6);
    at(200, () => { seq.page('SYNTH'); seq.line('a1 _ ~ a1 ~ ~ a2 ~ a1 _ ~ g1 ~ c2 _ ~'); });
    cap(200, "SYNTH has a page of its own, a piano roll. I wrote a bass line; drag a note to the right to make it longer.", 'seq.roll', 6);
    at(206, () => seq.page('all'));
    cap(206, "ALL shows every track at once, each on its own pattern. The pads always play the page you open.", 'seq.pages', 6);
    at(212, () => {
      seq.pattern('B'); seq.bars(2); drums.clear();
      drums.steps('kick', 'x...x...x...x...x...x...x..x..x.');
      drums.steps('hat', '..x...x...x...x...x...x...x.x.xx');
      drums.steps('clap', '....x.......x.......x.......x..x');
      drums.steps('rim', '.......x.........x.....x........');
      seq.line('a1 _ ~ a1 ~ ~ a2 ~ a1 _ ~ g1 ~ c2 _ ~ a1 _ ~ a1 ~ ~ e2 ~ d2 _ ~ c2 ~ g1 _ ~');
    });
    cap(212, "I put every track on pattern B while A was playing: at the end of the bar they all moved to B together.", 'seq.scenes', 10);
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
    cap(424, "REC at the top right records everything you do, and the sound into Puls in your Music folder. ▶ plays it live again.", 'master.rec', 10);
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

    static let psyName = "show-psy-violin"

    /// The second built-in show: seven minutes at 145 BPM, a violin over a rolling bass and hand drums.
    static let psy = #"""
    // PSY VIOLIN: seven minutes at 145 BPM. A violin over a rolling bass, hand drums and an acid line.
    // @show
    //
    // The line above makes this file a show: it is listed in the menu beside the SHOW button.
    // Key: A minor, the plain scale A B C D E F G.
    // Everything is played by the app's own synths and drums; nothing is a recording.
    //
    // THE DESK, so you can reach in while it plays:
    //   outs   KICK    the kick alone                       KIT    hats, snare, cymbals   EPIC   the big orchestral drums
    //          BASS    the rolling bass and the sub under it   ACID   the acid line
    //          VIOLIN  the solo violin                      CHOIR  the two choirs and the held low note
    //          SYNTH   yours: the show never touches its sound or its fader, play along on it
    //   FX 1   space for the melody (VIOLIN, CHOIR): phaser · delay · reverb
    //   FX 2   the acid line (ACID): phaser · delay · flanger
    //   FX 3   the drums (KICK, KIT, EPIC), all three slots off and waiting for your hand: filter · gater · repeat
    //   FX 4   your SYNTH: delay · reverb, so what you play sits in the same room
    // The violin and the choir are real recordings when the saved sounds "Solo Violin", "Choir Aa" and
    // "Choir Oo" are on this Mac (Kontakt); otherwise the Mac's own violin and choir, or the synth.
    // Time is counted in beats; a bar is 4 beats. bar(n) below is the beat where bar n starts.

    bpm(145);
    const bar = n => n * 4;

    // The sections, in bars.
    const INTRO = 0, GROOVE = 16, BUILD1 = 48, DROP1 = 64, BREAK = 112, BUILD2 = 144, DROP2 = 160, OUTRO = 224, END = 256;

    // The first synth (SYNTH) is left alone on purpose: it stays yours, as you set it, to play along on.
    const violin = inst('VIOLIN'), bass = inst('BASS'), acid = inst('ACID'), drone = inst('DRONE');
    const choir = inst('CHOIR'), choirOo = inst('CHOIR OO');
    // The drums are instruments too, each with a channel of its own: the kick alone, the rest of the
    // kit (hats, snare, cymbals), and the big orchestral drums, low and high together.
    const kick = inst('KICK'), kit = inst('KIT'), epicLow = inst('EPIC LOW'), epicHigh = inst('EPIC HIGH'), sub = inst('SUB');
    violin.to('VIOLIN'); bass.to('BASS'); sub.to('BASS'); acid.to('ACID'); drone.to('CHOIR'); choir.to('CHOIR'); choirOo.to('CHOIR');
    kick.to('KICK'); kit.to('KIT'); epicLow.to('EPIC'); epicHigh.to('EPIC');
    const DRUMS = ['KICK', 'KIT', 'EPIC'];
    const outs = ['KICK', 'KIT', 'EPIC', 'VIOLIN', 'BASS', 'ACID', 'CHOIR'];
    const id = { violin: out('VIOLIN'), bass: out('BASS'), acid: out('ACID'), choir: out('CHOIR'), kick: out('KICK'), kit: out('KIT'), epic: out('EPIC') };
    // What the show does to "the drums" (a filter sweep, a fade) it does to all three drum channels.
    const drumSet = (knob, v) => { for (const o of DRUMS) out(o).set(knob, v); };
    const drumRamp = (knob, from, to, v0, v1) => { for (const o of DRUMS) ramp(out(o).id(knob), from, to, v0, v1); };
    const choirFader = id.choir.id('fader');
    const droneFader = drone.id('volume'), droneCut = drone.id('cutoff');
    const macros = ['hue', 'warp', 'zoom', 'density', 'glow', 'speed', 'trails', 'strobe'];

    // The sounds.
    // Violin: a saw (what a bowed string gives) through BODY, the resonances of the instrument's wood;
    // a slow bow attack, a glide between notes; the vibrato is brought in by hand on every long note.
    const violinPatch = { mix: 0, detune: 0, sub: 0, noise: 0.04, unison: 0, reso: 0.1, env: 0.15, key: 0.5,
      fa: 0.45, fd: 0.6, fs: 0.8, fr: 0.5, aa: 0.5, ad: 0.6, as: 0.9, ar: 0.45, glide: 0.25, lfoRate: 0.79, lfoPitch: 0, body: 0.9 };
    const bassPatch = { mix: 0, sub: 0, detune: 0, unison: 0, reso: 0.22, env: 0.55, key: 0.3,
      fa: 0, fd: 0.36, fs: 0.05, fr: 0.2, aa: 0, ad: 0.44, as: 0.2, ar: 0.16, glide: 0 };
    const acidPatch = { mix: 0.2, sub: 0, detune: 0.05, unison: 0, reso: 0.74, env: 0.55, key: 0.4,
      fa: 0, fd: 0.4, fs: 0.1, fr: 0.25, aa: 0, ad: 0.45, as: 0.5, ar: 0.2, glide: 0.2 };
    const dronePatch = { mix: 0.5, detune: 0.3, sub: 0.4, unison: 0.5, spread: 0.7, reso: 0.2, env: 0.1, key: 0.3,
      fa: 0.7, fd: 0.7, fs: 0.8, fr: 0.7, aa: 0.75, ad: 0.7, as: 0.9, ar: 0.72, glide: 0, lfoRate: 0.2, lfoCut: 0.18 };

    // Always the same small differences in how hard a drum is hit, so the piece is the same every time.
    let seed = 7;
    const rnd = () => { seed = (seed * 1103515245 + 12345) % 2147483648; return seed / 2147483648; };

    // Set the desk up.
    seq.run(false);
    for (const i of [drone, violin, bass, sub, acid, choir, choirOo, kick, kit, epicLow, epicHigh]) { i.arp(false); i.latch(false); i.allOff(); }
    for (const ch of outs) {
      for (const k of ['gain', 'hi', 'mid', 'lo', 'filter']) set(`mixer.${ch}.${k}`, 0.5);
      fx(1).assign(ch, ch === 'VIOLIN' || ch === 'CHOIR');
      fx(2).assign(ch, ch === 'ACID');
      fx(3).assign(ch, DRUMS.includes(ch)); fx(4).assign(ch, false);
    }
    for (const ch of ['a', 'b', 'input', 'synth', 'pad']) for (const u of [1, 2, 3]) fx(u).assign(ch, false);
    fx(4).assign('synth', true);
    id.violin.set('mid', 0.5); id.violin.set('lo', 0.42);
    id.bass.set('lo', 0.44);
    drone.set('volume', 0.5); drumSet('fader', 0.3);
    id.violin.set('fader', 0.8); id.bass.set('fader', 0.54); id.acid.set('fader', 0); id.choir.set('fader', 0.5);
    set('mixer.xfader', 0.5); set('master.volume', 0.86);
    fx(1).slot(1, { type: 'phaser', amount: 0.35, param: 0.25, on: false });
    fx(1).slot(2, { type: 'delay', amount: 0.18, param: 0.31, on: true });
    fx(1).slot(3, { type: 'reverb', amount: 0.3, param: 0.7, on: true });
    fx(2).slot(1, { type: 'phaser', amount: 0.5, param: 0.35, on: true });
    fx(2).slot(2, { type: 'delay', amount: 0.28, param: 0.31, on: true });
    fx(2).slot(3, { type: 'flanger', amount: 0.4, param: 0.2, on: false });
    // FX 3 waits on the drums with everything off: FILTER in the middle does nothing until you turn it,
    // GATER and REPEAT are one press away. FX 4 gives your own synth an echo and a room.
    fx(3).slot(1, { type: 'filter', amount: 0.5, param: 0.3, on: false });
    fx(3).slot(2, { type: 'gater', amount: 0.7, param: 0.375, on: false });
    fx(3).slot(3, { type: 'repeat', amount: 0.8, param: 0.375, on: false });
    fx(4).slot(1, { type: 'delay', amount: 0.25, param: 0.31, on: true });
    fx(4).slot(2, { type: 'reverb', amount: 0.3, param: 0.7, on: true });
    for (const u of [1, 2, 3, 4]) { fx(u).mix(1); fx(u).power(true); }
        violin.patch(violinPatch, ['saw', 'saw']); violin.set('cutoff', 0.82); violin.set('volume', 0.95);
    bass.patch(bassPatch, ['saw', 'saw']); bass.set('cutoff', 0.36); bass.set('volume', 0.8);
    acid.patch(acidPatch, ['sqr', 'saw']); acid.set('cutoff', 0.3); acid.set('volume', 0.8);
    drone.patch(dronePatch, ['saw', 'saw']); drone.set('cutoff', 0.34); drone.set('volume', 0.5);
    for (const c of [choir, choirOo]) { c.patch(dronePatch, ['saw', 'tri']); c.set('cutoff', 0.5); c.set('volume', 0.6); }
    // The real instruments, when they are on this Mac; each falls back to the next best thing.
    violin.sound('Solo Violin') || violin.sound('Violin');
    choir.sound('Choir Aa') || choir.sound('Choir Aahs');
    choirOo.sound('Choir Oo') || choirOo.sound('Voice Oohs');
    // Real drums: an acoustic kit (the kick on a channel of its own) and orchestral drums recorded in a hall.
    // Without them on this Mac the Mac's own drum set stands in.
    const realKit = kick.sound('Acoustic Kit') && kit.sound('Acoustic Kit');
    const realEpic = epicLow.sound('Epic Drums Low') && epicHigh.sound('Epic Drums High');
    // A sine an octave under the bass line, for the weight you feel more than hear.
    const realSub = sub.sound('Sub Bass');
    if (!realSub) { sub.patch({ mix: 0, sub: 0.9, reso: 0, env: 0, fs: 1, aa: 0, ad: 0.4, as: 0.6, ar: 0.15 }, ['sin', 'sin']); sub.set('cutoff', 0.3); sub.set('volume', 0.7); }
    for (const d of [kick, kit, epicLow, epicHigh]) { d.patch({ mix: 0, sub: 0.6, noise: 0.3, reso: 0.1, env: 0.6, fd: 0.3, fs: 0, aa: 0, ad: 0.3, as: 0, ar: 0.1 }, ['sin', 'sin']); d.set('cutoff', 0.5); d.set('volume', 0.7); }
    // A compressor on the master, when it is on this Mac and the master is free: it holds the loud drum
    // hits down so the whole piece can sit louder. It goes again when the show ends.
    const glued = mixer.insert('master', 'Master Compressor');
    for (const m of macros) reset('stage.' + m);
    scene('FLOW');

    // Tidy the desk when the show ends or is stopped. The show's instruments, their channels and the way
    // the effect units are shared out stay, so the desk is ready to play on afterwards.
    function tidy() {
      for (const i of [drone, violin, bass, sub, acid, choir, choirOo, kick, kit, epicLow, epicHigh]) i.allOff();
      for (const ch of outs) for (const k of ['hi', 'mid', 'lo', 'filter']) set(`mixer.${ch}.${k}`, 0.5);
            id.violin.set('fader', 0.8); id.bass.set('fader', 0.8); id.acid.set('fader', 0.8); id.choir.set('fader', 0.8);
      fx(1).on(1, false); fx(2).on(3, false);
      set('fx1.slot2.amount', 0.3); set('fx1.slot3.amount', 0.25);
      violin.set('lfoPitch', 0.12); acid.set('cutoff', 0.5); drone.set('cutoff', 0.55);
      for (const m of macros) reset('stage.' + m);
      set('master.volume', 0.9);
      // The instruments and outs the show added go with it: the mixer is the performer's again.
      desk.undo();
    }
    onStop(tidy);

    // ---- Drums --------------------------------------------------------------------------------------------
    // The notes of the acoustic kit and of the orchestral drums, as they sit on the keyboard.
    const K = { kick: 36, snare: 38, hat: 42, pedal: 44, open: 46, crash: 49, tomLo: 41, tomMid: 45, tomHi: 48 };
    const E = { boom: 84, field: 86, big: 88, deep: 89 };                      // EPIC LOW: bass drum, field drum, low toms
    const H = { T: 55, k: 52, n: 59, D: 57, F: 48 };                           // EPIC HIGH: congas, timbales, a high snare
    // Sixteen steps to the bar, played by hand on the high orchestral drums. T a high stroke, k a dry
    // one beside it, n a ringing one, D the low conga, F the snare; a dot is a rest.
    // HA is the pattern alone (low, high, ., high, low, ., high, .). Once the kick is in, the kick is the
    // low stroke: KA, KB and KC keep only the high strokes between the kicks, so the low end stays the
    // kick's and the bass's, and the hands answer instead of talking over everything.
    const HA = 'D.T...T.D...T...';
    const KA = '..T...T.....T.k.', KB = '..T..kT...k.T...', KC = '..T...T..n..T.nk';
    const SPARSE = 'F.......D...n...', SPARSE2 = 'F.....n.D.....k.', FILL = 'T.kT.kTn';
    function hand(t, row, level, from = 0) {
      for (let s = from; s < row.length + from && s < 16; s++) {
        const note = H[row[s - from]];
        if (note) epicHigh.note(note, { at: t + s * 0.25, length: 0.4, velocity: Math.min(1, level * (0.92 + 0.1 * rnd()) * (s % 4 === 2 ? 1.12 : 1)) });
      }
    }
    function kicks(t, level = 0.9) { for (let i = 0; i < 4; i++) kick.note(K.kick, { at: t + i, length: 0.3, velocity: level }); }
    function hats(t, level, open) {
      for (let s = 0; s < 16; s++) {
        // The hat is the off-beat, between the kicks, and nothing else; a quiet foot-hat on the
        // sixteenths either side of it rolls along with the bass. Nothing lands on the kick.
        const off = s % 4 === 2;
        if (off) kit.note(open ? K.open : K.hat, { at: t + s * 0.25, length: 0.2, velocity: (open ? 0.7 : 0.85) * level });
        else if (s % 2 === 1) kit.note(K.pedal, { at: t + s * 0.25, length: 0.1, velocity: (s % 4 === 3 ? 0.42 : 0.3) * level });
      }
    }
    // The backbeat: a real snare on two and four.
    function claps(t, level = 0.7) { kit.note(K.snare, { at: t + 1, length: 0.3, velocity: level }); kit.note(K.snare, { at: t + 3, length: 0.3, velocity: level }); }
    // A snare roll that gets faster and louder towards `to`, with the field drum under its second half.
    function roll(from, to) {
      const span = to - from;
      for (let b = from; b < to;) {
        const k = (b - from) / span, step = k < 0.5 ? 0.5 : (k < 0.875 ? 0.25 : 0.125);
        const beat = b, vel = 0.25 + 0.3 * k;
        at(beat - 0.3, () => { kit.note(K.snare, { at: beat, length: 0.1, velocity: vel }); if (k >= 0.5 && step >= 0.25) epicLow.note(E.field, { at: beat, length: 0.2, velocity: vel * 0.6 }); });
        b += step;
      }
    }
    // The big drums: one blow where a section begins, and a run down the low drums into it.
    function blow(b, level = 1) {
      const t = bar(b);
      at(Math.max(0, t - 0.3), () => { epicLow.note(E.big, { at: t, length: 1, velocity: level }); epicLow.note(E.boom, { at: t, length: 1, velocity: level }); kit.note(K.crash, { at: t, length: 2, velocity: 0.8 * level }); });
    }
    function runIn(b) {
      const t = bar(b) - 2;
      at(t - 0.3, () => [E.field, E.field, E.deep, E.deep, E.big, E.big, E.boom, E.boom].forEach((n, i) => epicLow.note(n, { at: t + i * 0.25, length: 0.3, velocity: 0.6 + 0.05 * i })));
    }

    // ---- Bass and acid ------------------------------------------------------------------------------------
    // The bass leaves the beat to the kick and plays the three sixteenths after it.
    // The harmony turns once every eight bars, a chord to the bar, and the melody is written over it:
    //   Am · F · G · Am · Am · F · Dm · Am   (plain A minor: no flat second, no raised third, so nothing
    //   of the Hicaz colour the first version had; the names in the tables below are the old ones)
    const HARMONY = ['A', 'Bb', 'Gm', 'A', 'A', 'Bb', 'Dm', 'A'];
    const ROOTS = { A: 33, Bb: 29, Gm: 31, Dm: 38 };   // 'Bb' is now F, a third below: the deepest note of the piece
    const CHORDS = { A: ['a3', 'c4', 'e4'], Bb: ['a3', 'c4', 'f4'], Gm: ['g3', 'b3', 'd4'], Dm: ['a3', 'd4', 'f4'] };
    // A choir sings the bar's chord; `still` keeps it on A.
    function sing(who, b, t, level, still) {
      for (const n of CHORDS[still ? 'A' : HARMONY[b % 8]]) who.note(n, { at: t, length: 3.9, velocity: level });
    }
    function bassBar(b, t, moving) {
      const root = moving ? ROOTS[HARMONY[b % 8]] : 33;
      for (let i = 0; i < 4; i++) for (let k = 1; k < 4; k++) {
        const up = moving && b % 4 === 3 && i === 3 && k === 3;
        bass.note(root + (up ? 12 : 0), { at: t + i + k * 0.25, length: 0.17, velocity: k === 2 ? 0.95 : 0.84 });
        if (!up) sub.note(root + 12, { at: t + i + k * 0.25, length: 0.17, velocity: 0.9 });
      }
    }
    const A1 = ['a2', 'a2', null, 'a3', 'a2', null, 'c3', 'a2', 'b2', null, 'a2', 'e3', null, 'a2', 'g2', 'b2'];
    const A2 = ['a2', 'a3', 'a2', 'c3', null, 'a2', 'd3', 'a2', 'e3', 'a2', null, 'f3', 'e3', 'c3', 'b2', 'a2'];
    function acidBar(b, t, octave = 0) {
      const row = b % 4 === 3 ? A2 : A1;
      for (let s = 0; s < 16; s++) if (row[s]) {
        acid.note(midi(row[s]) + 12 * octave, { at: t + s * 0.25, length: s % 4 === 3 ? 0.34 : 0.19, velocity: s % 4 === 0 ? 0.95 : 0.7 + 0.15 * rnd() });
      }
    }

    // ---- Violin -------------------------------------------------------------------------------------------
    // A phrase is a list of [beat, note, length]. Each note runs a little into the next, and the synth
    // slides between them. On a long note the vibrato starts late and grows, the way a player's does.
    const vib = violin.id('lfoPitch');
    function phrase(start, notes, level = 0.86, octave = 0) {
      for (const [o, n, len] of notes) {
        const beat = start + o;
        at(beat - 0.3, () => violin.note(midi(n) + 12 * octave, { at: beat, length: len + 0.08, velocity: level }));
        at(beat, () => set(vib, len >= 1.5 ? 0.03 : 0.07));
        if (len >= 1.5) ramp(vib, beat + 0.7, beat + Math.min(len - 0.1, 3), 0.03, 0.3);
      }
    }
    // The tune: a two-bar figure, answered a third higher, said again, and closed. Eight bars.
    const THEME = [
      [0, 'e5', 0.75], [0.75, 'f5', 0.25], [1, 'e5', 0.5], [1.5, 'c5', 0.5], [2, 'd5', 0.5], [2.5, 'e5', 0.5], [3, 'f5', 0.5], [3.5, 'e5', 0.5],
      [4, 'd5', 0.75], [4.75, 'c5', 0.25], [5, 'b4', 0.5], [5.5, 'c5', 0.5], [6, 'a4', 2],
      [8, 'g5', 0.75], [8.75, 'a5', 0.25], [9, 'g5', 0.5], [9.5, 'f5', 0.5], [10, 'e5', 0.5], [10.5, 'f5', 0.5], [11, 'g5', 0.5], [11.5, 'f5', 0.5],
      [12, 'e5', 0.75], [12.75, 'd5', 0.25], [13, 'c5', 0.5], [13.5, 'd5', 0.5], [14, 'e5', 2],
      [16, 'e5', 0.75], [16.75, 'f5', 0.25], [17, 'e5', 0.5], [17.5, 'c5', 0.5], [18, 'd5', 0.5], [18.5, 'e5', 0.5], [19, 'f5', 0.5], [19.5, 'e5', 0.5],
      [20, 'd5', 0.75], [20.75, 'c5', 0.25], [21, 'b4', 0.5], [21.5, 'c5', 0.5], [22, 'a4', 1], [23, 'c5', 0.5], [23.5, 'e5', 0.5],
      [24, 'a5', 1.5], [25.5, 'g5', 0.5], [26, 'f5', 0.5], [26.5, 'e5', 0.5], [27, 'd5', 0.5], [27.5, 'c5', 0.5],
      [28, 'b4', 0.5], [28.5, 'c5', 0.5], [29, 'a4', 2.8],
    ];
    // The same tune with its second half lifted: for the second time round.
    const THEME2 = THEME.filter(n => n[0] < 16).concat([
      [16, 'a5', 0.75], [16.75, 'b5', 0.25], [17, 'a5', 0.5], [17.5, 'g5', 0.5], [18, 'f5', 0.5], [18.5, 'g5', 0.5], [19, 'a5', 0.5], [19.5, 'g5', 0.5],
      [20, 'f5', 0.75], [20.75, 'e5', 0.25], [21, 'd5', 0.5], [21.5, 'e5', 0.5], [22, 'f5', 1], [23, 'e5', 0.5], [23.5, 'c5', 0.5],
      [24, 'd5', 0.5], [24.5, 'e5', 0.5], [25, 'f5', 0.5], [25.5, 'g5', 0.5], [26, 'a5', 1], [27, 'g5', 0.5], [27.5, 'f5', 0.5],
      [28, 'e5', 0.5], [28.5, 'c5', 0.5], [29, 'a4', 2.8],
    ]);
    // The slow tune for the quiet parts, and its answer. Eight bars each.
    const SLOW = [
      [0, 'a4', 3], [3, 'b4', 0.5], [3.5, 'c5', 0.5], [4, 'd5', 2.5], [6.5, 'c5', 0.5], [7, 'b4', 1], [8, 'c5', 3], [11, 'd5', 0.5], [11.5, 'e5', 0.5],
      [12, 'f5', 2], [14, 'e5', 2], [16, 'a5', 3], [19, 'g5', 0.5], [19.5, 'f5', 0.5], [20, 'e5', 2], [22, 'f5', 1], [23, 'e5', 1],
      [24, 'd5', 1], [25, 'c5', 1], [26, 'b4', 1], [27, 'c5', 1], [28, 'a4', 3.8],
    ];
    const SLOW2 = [
      [0, 'e5', 3], [3, 'f5', 0.5], [3.5, 'g5', 0.5], [4, 'a5', 2.5], [6.5, 'g5', 0.5], [7, 'f5', 1], [8, 'e5', 3], [11, 'd5', 0.5], [11.5, 'c5', 0.5],
      [12, 'd5', 2], [14, 'e5', 2], [16, 'f5', 3], [19, 'e5', 0.5], [19.5, 'd5', 0.5], [20, 'c5', 2], [22, 'd5', 1], [23, 'c5', 1],
      [24, 'b4', 1], [25, 'c5', 1], [26, 'd5', 1], [27, 'c5', 1], [28, 'a4', 3.8],
    ];
    // The breakdown: the slow tune and its answer, sixteen bars.
    const SOLO = SLOW.concat(SLOW2.map(([o, n, len]) => [o + 32, n, len]));
    // The first two bars of the tune, and the next two: said before the tune itself arrives.
    const CALL = THEME.filter(n => n[0] < 8);
    const ANSWER = THEME.filter(n => n[0] >= 8 && n[0] < 16).map(([o, n, len]) => [o - 8, n, len]);

    // The drone: an A with its fifth, held under the quiet parts.
    function hold(from, to) {
      const a = bar(from), len = bar(to) - a - 0.5;
      at(Math.max(0, a - 0.2), () => { for (const n of ['a2', 'e3', 'a3']) drone.note(n, { at: a, length: len, velocity: 0.7 }); });
    }

    // ---- The arrangement: what plays in each bar ----------------------------------------------------------
    for (let b = 0; b < END; b++) {
      const t = bar(b);
      at(Math.max(0, t - 0.3), () => {
        const fill = b % 8 === 7;
        if (b < 8) {                                   // the drone, the frame drum, jingles
          hand(t, b % 2 ? SPARSE2 : SPARSE, 0.75);
          if (b >= 4) sing(choirOo, b, t, 0.6, true);
        } else if (b < GROOVE) {                       // the hand drums find the rhythm; a kick far away
          hand(t, b >= 12 ? KA : HA, 0.75); if (b >= 12) kicks(t, 0.74);
          if (b >= 12) hats(t, 0.6, false);
          sing(choirOo, b, t, 0.65, true);
        } else if (b < BUILD1) {                       // kick and bass; the acid line from bar 32
          kicks(t); bassBar(b, t, b >= 32); hats(t, 0.85, false);
          hand(t, fill ? KA.slice(0, 8) : (b >= 32 && b % 2 ? KB : KA), 0.62);
          if (fill) hand(t, FILL, 0.7, 8);
          if (b >= 32) { acidBar(b, t); claps(t, 0.5); }
        } else if (b < DROP1) {                        // the first build
          if (b < 62) kicks(t, 0.84);
          if (b < 56) { bassBar(b, t, false); hats(t, 0.8, false); hand(t, KA, 0.62); }
          if (b < 60) acidBar(b, t);
          if (b >= 56) sing(choir, b, t, 0.6 + 0.04 * (b - 56), true);
        } else if (b < BREAK) {                        // the first drop
          kicks(t); bassBar(b, t, true); hats(t, 1, b >= 80); claps(t);
          hand(t, fill ? KA.slice(0, 8) : (b % 4 === 3 ? KC : (b % 2 ? KB : KA)), 0.66);
          if (fill) hand(t, FILL, 0.75, 8);
          if ((b >= 72 && b < 80) || b >= 88) acidBar(b, t, b >= 104 ? 1 : 0);
          if (b >= 80) sing(choir, b, t, 0.8);
        } else if (b < BUILD2) {                       // the breakdown: the violin alone over the drone
          if (b >= 120) sing(choirOo, b, t, 0.75);
          if (b >= 128) hand(t, b % 2 ? SPARSE2 : SPARSE, 0.8);
          if (b >= 136) { hand(t, 'D.......D.......', 0.6); if (fill) hand(t, FILL, 0.8, 8); }
        } else if (b < DROP2) {                        // the second build
          if (b < 158) kicks(t, 0.74);
          hand(t, KA, 0.62);
          if (b >= 148 && b < 158) acidBar(b, t, b >= 156 ? 1 : 0);
          if (b >= 152) sing(choir, b, t, 0.6 + 0.04 * (b - 152), true);
        } else if (b < OUTRO) {                        // the second drop: everything
          kicks(t); bassBar(b, t, true); hats(t, 1, true); claps(t, 0.65);
          hand(t, fill ? KA.slice(0, 8) : (b % 4 === 3 ? KC : (b % 2 ? KB : KA)), 0.7);
          if (fill) hand(t, FILL, 0.8, 8);
          if ((b >= 168 && b < 176) || (b >= 184 && b < 192) || b >= 200) acidBar(b, t, (b >= 208 || (b >= 184 && b < 192)) ? 1 : 0);
          sing(choir, b, t, 0.85);
        } else {                                       // the way out: things leave one by one
          if (b < 248) kicks(t, b < 240 ? 0.88 : 0.8);
          if (b < 240) { bassBar(b, t, false); hats(t, 0.8, false); }
          hand(t, b < 248 ? KA : (b % 2 ? SPARSE2 : SPARSE), b < 248 ? 0.62 : 0.75);
          if (b >= 232) sing(choirOo, b, t, 0.7, b >= 248);
        }
      });
    }
    for (const b of [GROOVE, 32, DROP1, 80, 96, DROP2, 176, 192, 208, OUTRO]) blow(b, b === DROP1 || b === DROP2 ? 1 : 0.75);
    for (const b of [DROP1, 96, DROP2, 192, 208]) runIn(b);
    for (const b of [72, 88, 104, 168, 184, 200, 216]) blow(b, 0.6);
    roll(bar(60), bar(64)); roll(bar(156), bar(160));   // four bars each: long enough to lift, short enough not to nag

    // Intro (bars 1-16): the drone, hand drums; the kick comes in muffled.
    hold(INTRO, GROOVE + 0.5);
    ramp(droneFader, 0, 16, 0.3, 0.62);
    ramp(droneCut, 0, 64, 0.3, 0.46);
    drumRamp('fader', 0, 16, 0.45, 0.8);
    drumRamp('filter', 32, 64, 0.3, 0.5);
    at(0, () => drumSet('filter', 0.3));
    phrase(bar(8), SLOW, 0.7);
    at(0, () => id.violin.set('fader', 0.7));
    ramp(choirFader, 0, bar(16), 0.35, 0.6);
    ramp('stage.trails', 0, 64, 0.5, 0.8);
    ramp('stage.warp', 0, 64, 0.2, 0.5);

    // Groove (bars 17-48): kick and bass, then the acid line under a closed filter.
    at(bar(GROOVE), () => { scene('GEO'); drumSet('filter', 0.5); drumSet('fader', 0.8); set(droneFader, 0.3); set(choirFader, 0.6); });
    ramp(id.acid.id('fader'), bar(32), bar(40), 0.25, 0.68);
    ramp(acid.id('cutoff'), bar(32), bar(48), 0.26, 0.42);
    ramp(bass.id('cutoff'), bar(16), bar(48), 0.32, 0.4);
    phrase(bar(40), CALL, 0.7); phrase(bar(44), ANSWER, 0.7);
    at(bar(40), () => id.violin.set('fader', 0.76));
    ramp('stage.hue', bar(16), bar(48), 0, 0.3);
    ramp('stage.density', bar(32), bar(48), 0.5, 0.75);

    // The first build (bars 49-64): the violin calls, the roll climbs, the filters open.
    at(bar(BUILD1), () => { scene('FLOW'); fx(1).on(1, true); });
    phrase(bar(48), CALL, 0.8); phrase(bar(52), ANSWER, 0.8, 0);
    phrase(bar(56), [[0, 'e5', 4], [4, 'f5', 4], [8, 'g5', 4], [12, 'a5', 8], [20, 'b5', 4], [24, 'a5', 7.5]], 0.85);
    ramp(acid.id('cutoff'), bar(48), bar(60), 0.42, 0.72);
    ramp(acid.id('reso'), bar(48), bar(60), 0.74, 0.84);
    drumRamp('filter', bar(56), bar(63.9), 0.5, 0.74);
    ramp('fx1.slot2.amount', bar(56), bar(64), 0.18, 0.34);
    ramp('stage.strobe', bar(56), bar(63.9), 0, 0.7);
    ramp('stage.zoom', bar(56), bar(63.9), 0.5, 0.88);

    // What every drop puts back.
    function land(strobe) {
      drumSet('filter', 0.5); drumSet('fader', 0.8);
      set('fx1.slot2.amount', 0.2); set('fx1.slot3.amount', 0.3);
      acid.set('reso', 0.74); bass.set('cutoff', 0.4);
      set('stage.strobe', strobe); set('stage.zoom', 0.5); set('stage.warp', 0.4); set('stage.trails', 0.6);
    }

    // The first drop (bars 65-112): the theme twice, the acid line between and after.
    at(bar(DROP1), () => { scene('NEON'); land(0.12); fx(1).on(1, false); id.violin.set('fader', 0.84); id.acid.set('fader', 0.76); acid.set('cutoff', 0.5); });
    phrase(bar(64), THEME); phrase(bar(72), THEME2);   // then the violin rests until bar 96
    phrase(bar(96), THEME2, 0.88);
    ramp(acid.id('cutoff'), bar(72), bar(80), 0.46, 0.62);
    ramp(acid.id('cutoff'), bar(88), bar(112), 0.5, 0.76);
    ramp(bass.id('cutoff'), bar(96), bar(112), 0.4, 0.46);
    at(bar(96), () => { scene('GEO'); fx(1).on(1, true); set('stage.strobe', 0.2); });
    ramp('stage.hue', bar(64), bar(112), 0.3, 0.7);
    drumRamp('filter', bar(110), bar(111.9), 0.5, 0.8);

    // The breakdown (bars 113-144): no kick, no bass. The violin alone over the drone, wide echoes.
    hold(BREAK, BUILD2 + 0.5);
    at(bar(BREAK), () => {
      scene('FLOW'); land(0); fx(1).on(1, false);
      set('fx1.slot2.amount', 0.34); set('fx1.slot3.amount', 0.45);
      id.violin.set('fader', 0.84); set(droneFader, 0.62); set(droneCut, 0.36);
    });
    phrase(bar(112), SOLO, 0.84);
    phrase(bar(128), SLOW, 0.88); phrase(bar(136), THEME.map(([o, n, len]) => [o * 2, n, len * 2]).filter(n => n[0] < 32), 0.86);
    ramp(droneCut, bar(112), bar(144), 0.36, 0.52);
    ramp('stage.warp', bar(112), bar(144), 0.3, 0.85);
    ramp('stage.trails', bar(112), bar(128), 0.6, 0.92);
    ramp('stage.hue', bar(112), bar(144), 0.7, 0.45);

    // The second build (bars 145-160).
    at(bar(BUILD2), () => { drumSet('filter', 0.38); id.acid.set('fader', 0.68); fx(1).on(1, true); });
    drumRamp('filter', bar(144), bar(152), 0.38, 0.5);
    drumRamp('filter', bar(152), bar(159.9), 0.5, 0.76);
    ramp(droneFader, bar(144), bar(160), 0.62, 0.3);
    phrase(bar(144), [[0, 'a4', 8], [8, 'c5', 8], [16, 'e5', 8], [24, 'a5', 8], [32, 'b5', 8], [40, 'a5', 8], [48, 'c6', 8], [56, 'c6', 7.5]], 0.86);
    ramp(acid.id('cutoff'), bar(148), bar(158), 0.3, 0.8);
    ramp(acid.id('reso'), bar(148), bar(158), 0.74, 0.86);
    ramp('fx1.slot2.amount', bar(152), bar(160), 0.2, 0.36);
    ramp('stage.strobe', bar(150), bar(159.9), 0, 0.85);
    ramp('stage.zoom', bar(150), bar(159.9), 0.5, 0.9);

    // The second drop (bars 161-224): everything, the second theme up high, the acid line wide open.
    at(bar(DROP2), () => {
      scene('NEON'); land(0.2); fx(1).on(1, false); fx(2).on(3, true);
      id.violin.set('fader', 0.86); id.acid.set('fader', 0.78); acid.set('cutoff', 0.56); bass.set('cutoff', 0.44);
    });
    phrase(bar(160), THEME, 0.9); phrase(bar(176), THEME2, 0.9);
    phrase(bar(208), THEME2, 0.92);                    // sixteen bars without it before the last time
    ramp(acid.id('cutoff'), bar(168), bar(176), 0.5, 0.7);
    ramp(acid.id('cutoff'), bar(184), bar(192), 0.55, 0.78);
    ramp(acid.id('cutoff'), bar(200), bar(224), 0.56, 0.82);
    at(bar(192), () => { scene('GEO'); fx(1).on(1, true); set('stage.strobe', 0.3); });
    at(bar(208), () => scene('NEON'));
    ramp('stage.hue', bar(160), bar(224), 0.45, 1);
    ramp('stage.density', bar(160), bar(224), 0.6, 0.9);
    drumRamp('filter', bar(222), bar(223.9), 0.5, 0.8);

    // The way out (bars 225-256): things leave one by one; the violin says goodbye over the drone.
    hold(OUTRO + 8, END + 1);
    at(bar(OUTRO), () => { scene('FLOW'); land(0); fx(2).on(3, false); id.acid.set('fader', 0); set(droneFader, 0.3); set('fx1.slot2.amount', 0.3); });
    ramp(droneFader, bar(232), bar(244), 0.3, 0.6);
    ramp(bass.id('cutoff'), bar(224), bar(240), 0.44, 0.28);
    phrase(bar(232), SLOW, 0.8);
    phrase(bar(244), [[0, 'e5', 6], [6, 'f5', 2], [8, 'e5', 4], [12, 'c5', 4], [16, 'a4', 16]], 0.8);
    drumRamp('filter', bar(240), bar(256), 0.5, 0.3);
    drumRamp('fader', bar(248), bar(256), 0.8, 0.3);
    ramp(droneFader, bar(250), bar(257), 0.6, 0);
    ramp(id.violin.id('fader'), bar(251), bar(257), 0.88, 0.2);
    ramp('stage.trails', bar(224), bar(256), 0.6, 0.9);
    ramp('stage.warp', bar(240), bar(258), 0.4, 0.15);
    at(bar(257.5), () => { tidy(); done(); });

    // Start: the clock counts from zero.
    clock.reset();
    """#

    static let blocksTourName = "tutorial-blocks"
    static let nightDriveName = "tutorial-synthwave"

    /// A synthwave piece on what the pads keep: rhythms, chords, presets and kits.
    static let nightDrive = #"""
    // NIGHT DRIVE: a synthwave piece that teaches the pads as it plays. Three minutes, 100 BPM, A minor.
    // @tutorial
    //
    // What it shows: several rhythms of one part kept on pads, a song played chord by chord from pads, presets,
    // and changing only the kick or only the snare while the beat goes on.
    // It borrows the desk: your pads, loops, patterns, kit, knobs and tempo all come back when it ends.

    desk.borrow();
    deck('A').pause(); deck('B').pause();
    bpm(100);
    const loops = seq.loops, bar = n => n * 4;
    const chapter = (b, name) => at(bar(b), () => title(name));
    const cap = (b, text, on, bars = 3) => at(bar(b), () => say(text, on ? { on, for: bars * 4 } : { for: bars * 4 }));
    // What has to be in place on the first beat of a bar is done just before it.
    const before = (b, fn) => at(Math.max(0, bar(b) - 0.45), fn);
    const soon = (b, fn) => at(Math.max(0, bar(b) - 0.1), fn);

    // THE SOUNDS: four instruments of the piece's own, each on a channel with its effects.
    const keys = inst('KEYS NIGHT'), bass = inst('BASS NIGHT'), arp = inst('ARP NIGHT'), lead = inst('LEAD NIGHT');
    keys.to('WIDE NIGHT'); arp.to('WIDE NIGHT'); bass.to('LOW NIGHT'); lead.to('TOP NIGHT');
    const wide = out('WIDE NIGHT'), low = out('LOW NIGHT'), top = out('TOP NIGHT');
    for (const i of [keys, bass, arp, lead]) { i.arp(false); i.latch(false); }
    // Two saws a little apart, slow to open: the brass and string machines of the eighties.
    keys.patch({ mix: 0.5, detune: 0.24, sub: 0.15, unison: 0.5, spread: 0.8, reso: 0.12, env: 0.22, key: 0.4,
      fa: 0.35, fd: 0.6, fs: 0.6, fr: 0.5, aa: 0.28, ad: 0.6, as: 0.85, ar: 0.5, lfoRate: 0.35, lfoCut: 0.06 }, ['saw', 'saw']);
    bass.patch({ mix: 0.35, detune: 0.12, sub: 0.55, reso: 0.3, env: 0.42, key: 0.3,
      fa: 0, fd: 0.38, fs: 0.12, fr: 0.2, aa: 0, ad: 0.45, as: 0.6, ar: 0.16 }, ['saw', 'sqr']);
    arp.patch({ mix: 0.3, detune: 0.1, sub: 0, reso: 0.35, env: 0.5, key: 0.5,
      fa: 0, fd: 0.36, fs: 0.05, fr: 0.25, aa: 0, ad: 0.4, as: 0.15, ar: 0.3 }, ['sqr', 'saw']);
    lead.patch({ mix: 0.45, detune: 0.18, sub: 0.1, reso: 0.2, env: 0.3, key: 0.5, glide: 0.22,
      fa: 0.08, fd: 0.55, fs: 0.55, fr: 0.4, aa: 0.08, ad: 0.5, as: 0.8, ar: 0.4, lfoRate: 0.76, lfoPitch: 0.05 }, ['saw', 'sqr']);
    keys.set('cutoff', 0.38); keys.set('volume', 1.15);
    bass.set('cutoff', 0.45); bass.set('volume', 1.3);
    arp.set('cutoff', 0.46); arp.set('volume', 0.7);
    lead.set('cutoff', 0.6); lead.set('volume', 1.9);

    for (const ch of ['a', 'b', 'synth', 'input', 'pad', 'WIDE NIGHT', 'LOW NIGHT', 'TOP NIGHT']) for (const u of [1, 2, 3, 4]) fx(u).assign(ch, false);
    fx(1).assign('WIDE NIGHT', true); fx(2).assign('LOW NIGHT', true); fx(3).assign('TOP NIGHT', true); fx(4).assign('pad', true);
    fx(1).slot(1, { type: 'chorus', amount: 0.45, param: 0.3, on: true });
    fx(1).slot(2, { type: 'reverb', amount: 0.32, param: 0.75, on: true });
    fx(1).slot(3, { type: 'duck', amount: 0.4, param: 0.4, on: true });
    fx(2).slot(1, { type: 'drive', amount: 0.15, param: 0.4, on: true });
    fx(2).slot(2, { type: 'duck', amount: 0.35, param: 0.25, on: true });
    fx(2).slot(3, { type: 'filter', amount: 0.5, param: 0.3, on: false });
    fx(3).slot(1, { type: 'chorus', amount: 0.3, param: 0.3, on: true });
    fx(3).slot(2, { type: 'delay', amount: 0.34, param: 0.44, on: true });
    fx(3).slot(3, { type: 'reverb', amount: 0.35, param: 0.8, on: true });
    fx(4).slot(1, { type: 'comp', amount: 0.35, param: 0.5, on: true });
    fx(4).slot(2, { type: 'reverb', amount: 0.16, param: 0.45, on: true });
    fx(4).slot(3, { type: 'filter', amount: 0.5, param: 0.3, on: false });
    for (const u of [1, 2, 3, 4]) { fx(u).mix(1); fx(u).power(true); }
    for (const k of ['gain', 'hi', 'mid', 'lo', 'filter']) set('mixer.pad.' + k, 0.5);
    set('mixer.pad.hi', 0.62);
    const FADERS = { wide: 0.8, low: 0.72, top: 0.62, drums: 0.6 };
    wide.set('fader', FADERS.wide); low.set('fader', 0); top.set('fader', FADERS.top); set('mixer.pad.fader', FADERS.drums);
    arp.set('volume', 0);
    set('mixer.xfader', 0.5);

    // THE NOTES. One entry is a sixteenth: "_" holds the note before it, "~" is silence.
    const held = chord => chord + ' _'.repeat(15);
    const CHORDS = ['a2,e3,a3,c4,e4', 'f2,f3,a3,c4,e4', 'c3,g3,c4,e4,g4', 'g2,g3,b3,d4,g4'];      // Am  Fmaj7  C  G
    const ROOTS = ['a1', 'f1', 'c2', 'g1'];
    const up = note => note[0] + (Number(note[1]) + 1);
    const SONG = CHORDS.map(held).join(' ');
    // Two ways to play the same bass: straight eighths, and sixteenths that jump the octave.
    const EIGHTHS = ROOTS.map(r => (r + ' ~ ').repeat(8)).join('');
    const ROLLING = ROOTS.map(r => `${r} ~ ${r} ${r} ${up(r)} ~ ${r} ${r} `.repeat(2)).join('');
    const ARPS = [['a3', 'c4', 'e4', 'a4'], ['a3', 'c4', 'f4', 'a4'], ['g3', 'c4', 'e4', 'g4'], ['g3', 'b3', 'd4', 'g4']]
      .map(c => [0, 1, 2, 3, 2, 1, 2, 3, 0, 1, 2, 3, 2, 3, 2, 1].map(i => c[i]).join(' ')).join(' ');
    const MELODY = 'e5 _ _ _ _ _ d5 _ c5 _ _ _ a4 _ _ _  c5 _ _ _ _ _ a4 _ f4 _ _ _ a4 _ c5 _  '
      + 'g4 _ _ _ _ _ c5 _ e5 _ _ _ d5 _ c5 _  d5 _ _ _ _ _ _ _ b4 _ _ _ g4 _ b4 _';
    const ANSWER = 'a5 _ _ _ g5 _ e5 _ _ _ d5 _ e5 _ _ _  f5 _ _ _ e5 _ c5 _ _ _ a4 _ c5 _ _ _  '
      + 'e5 _ _ _ g5 _ e5 _ _ _ d5 _ c5 _ _ _  d5 _ _ _ _ _ _ _ _ _ _ _ _ _ ~ ~';
    // Four rhythms of one drum part.
    const RHYTHM = {
      steady: { kick: 'x...x...x...x...', snare: '....X.......X...', hat: '..x...x...x...x.' },
      half: { kick: 'X.....x...x.....', snare: '........X.......', hat: 'x.x.x.x.x.x.x.x.', shaker: '...x...x...x...x' },
      racing: { kick: 'x...x...x...x...', snare: '....X.......X..x', clap: '....x.......x...', hat: 'xxx.xxx.xxx.xxx.', oh: '..x...x...x...x.' },
      fill: { kick: 'x.......x.......', snare: 'X.x.X.x.........', tom1: '........X.xx....', tom2: '............X.xx' },
    };
    const play = r => { drums.clear(); for (const sound in r) drums.steps(sound, r[sound]); };
    const face = mode => { seq.show(false); drums.mode(mode); };

    keys.line(SONG); bass.line(EIGHTHS); arp.line(ARPS);
    drums.clear();
    for (const m of ['hue', 'warp', 'zoom', 'density', 'glow', 'speed', 'trails', 'strobe']) reset('stage.' + m);
    scene('NEON');
    face('loops');
    seq.run(true);

    function tidy() {
      for (const i of [keys, bass, arp, lead]) i.allOff();
      snapshot.delete('night-soft'); snapshot.delete('night-bright');
      desk.undo();
      title('');
    }
    onStop(tidy);

    // INTRO, bars 1 to 4: the chords, opening slowly.
    chapter(0, 'Night Drive');
    cap(0.1, "A synthwave piece that shows what the pads can keep. Your own pads, loops, kit and knobs come back when it ends.", null, 3.6);
    ramp(keys.id('cutoff'), 0, bar(4), 0.28, 0.52);

    // 1 · RHYTHMS, bars 5 to 20: one drum part, four rhythms, a pad for each.
    chapter(4, '1 · One part, many rhythms');
    before(4, () => { play(RHYTHM.steady); seq.page('drums'); seq.show(true); });
    cap(4, "A first rhythm for the drums, written in the sequencer: kick on every beat, snare on two and four.", 'seq.drums', 2.4);
    before(6.5, () => face('loops'));
    at(bar(7), () => loops.keep(1, 'DRUMS'));
    cap(7, "The LOOPS face. A press on an empty pad keeps what the drums play now. The first rhythm is on this pad.", 'pad.1', 2.9);
    ramp(low.id('fader'), bar(7), bar(8), 0, FADERS.low);
    before(10, () => play(RHYTHM.half));
    at(bar(11), () => loops.keep(2, 'DRUMS'));
    cap(10, "Change the rhythm and keep it on the next pad: the same drums at half pace.", 'pad.2', 1.9);
    before(12, () => play(RHYTHM.racing));
    at(bar(12.5), () => loops.keep(3, 'DRUMS'));
    cap(12, "A third one, racing.", 'pad.3', 1.3);
    before(13.5, () => play(RHYTHM.fill));
    at(bar(13.9), () => loops.keep(4, 'DRUMS'));
    cap(13.4, "And a fill, for the end of a line.", 'pad.4', 1.2);
    soon(14, () => { loops.latch(true); loops.hold(1); });
    cap(14.6, "With LATCH on, a tap changes the rhythm and it stays. One tap each: steady, half, racing.", 'pads.latch', 3.2);
    soon(16, () => { loops.release(1); loops.hold(2); });
    soon(18, () => { loops.release(2); loops.hold(3); loops.release(3); loops.latch(false); });
    cap(18, "With LATCH off, a pad plays only while you hold it. I hold the fill, let go, and the rhythm comes back.", 'pad.4', 2.8);
    soon(19, () => loops.hold(4));
    soon(20, () => loops.release(4));

    // 2 · CHORDS, bars 21 to 34.
    chapter(20, '2 · Chord by chord');
    CHORDS.forEach((chord, i) => {
      before(20 + i, () => keys.line(held(chord)));
      at(bar(20 + i) + 2, () => loops.keep(5 + i, 'KEYS NIGHT'));
    });
    cap(21, "Now a synth. I play one chord at a time and keep each on a pad of its own: A minor, F, C, G.", 'pad.6', 2.9);
    before(24, () => keys.line(''));
    const chordPads = (from, order) => order.forEach((pad, i) => soon(from + i, () => {
      loops.hold(pad);
      for (let p = 5; p <= 8; p++) if (p !== pad) loops.release(p);
    }));
    chordPads(24, [5, 6, 7, 8]);
    cap(24, "The synth's own track is empty now. I hold the chord pads one after another: the pads are the song.", 'pads', 3.8);
    ramp(low.id('fader'), bar(27.5), bar(28), FADERS.low, 0);
    soon(28, () => { loops.hold(3); loops.hold(2); });
    chordPads(28, [6, 8, 5, 7]);
    cap(28, "Another order is another song: F, G, A minor, C. The bass rests here, it knows only the first order.", 'pads', 3.8);
    ramp(low.id('fader'), bar(31.5), bar(32), 0, FADERS.low);
    before(32, () => { keys.line(SONG); play(RHYTHM.steady); });
    soon(32, () => { for (let p = 5; p <= 8; p++) loops.release(p); loops.release(2); });
    at(bar(33), () => loops.keep(9, 'KEYS NIGHT'));
    cap(32, "Four bars fit on one pad too: this one keeps the whole progression.", 'pad.9', 2.2);

    // 3 · PRESETS, bars 35 to 42.
    chapter(34.5, '3 · Presets');
    at(bar(34.5), () => { snapshot.save('night-soft'); drums.mode('stage'); });
    cap(34.5, "The STAGE face keeps snapshots: every knob, fader and effect. This is the soft one.", 'pads', 2.4);
    at(bar(35.5), () => {
      // The bright one is made without being heard: set, kept, and the soft one put back at once.
      keys.set('cutoff', 0.66); arp.set('volume', 1.1); wide.set('hi', 0.56); set('stage.glow', 0.75);
      snapshot.save('night-bright');
      recall('night-soft', { over: 0 });
    });
    at(bar(37), () => recall('night-bright', { over: 8 }));
    cap(37, "A press on another one, and every knob travels there in time with the music.", 'pads', 2.6);
    at(bar(39.8), () => seq.page('KEYS NIGHT'));
    cap(39.9, "On an instrument, 1 2 3 4 keep moments: the notes you hold and how they are played. Press an empty one to keep, a full one to go back.", 'pads.snaps', 3.6);

    // 4 · THE KIT, bars 45 to 56: one sound at a time, then whole kits.
    chapter(44, '4 · Only the kick, only the snare');
    at(bar(43.8), () => seq.page('drums'));
    soon(44, () => drums.sound('kick', 'Hard'));
    cap(44, "The beat goes on and only the kick changes. Right-click its pad and pick another character.", 'pad.1', 2.4);
    soon(46.5, () => drums.sound('snare', 'Metallic'));
    cap(46.5, "Only the snare. A sound file of your own can be dropped on a pad the same way.", 'pad.5', 2.3);
    soon(49, () => { drums.sound('hat', 'Bright'); drums.sound('tom1', 'Deep'); drums.sound('tom2', 'Deep'); drums.keepKit('Night 1'); });
    cap(49, "I like this mix, so I keep it: KIT, then Keep this kit as… It is called Night 1.", 'drums.kit', 2.4);
    soon(51.5, () => {
      drums.sound('kick', 'Short'); drums.sound('snare', 'Hand'); drums.sound('hat', 'Metallic'); drums.sound('clap', 'Short');
      drums.keepKit('Night 2');
    });
    cap(51.5, "A second kit, Night 2: drier, smaller. Kits change in the middle of a beat, the rhythm does not notice.", 'drums.kit', 2.6);
    soon(54, () => drums.kit('Night 1'));
    soon(55, () => drums.kit('Night 2'));
    soon(56, () => drums.kit('Night 1'));

    // 5 · ALL TOGETHER, bars 57 to 76.
    chapter(56, '5 · Night drive');
    at(bar(56), () => face('loops'));
    before(56, () => lead.line(MELODY));
    at(bar(56.5), () => loops.keep(10, 'BASS NIGHT'));
    cap(56.2, "Everything together. The lead joins, and the bass gets a second rhythm of its own.", 'pads', 3);
    before(60, () => { lead.line(ANSWER); bass.line(ROLLING); play(RHYTHM.racing); });
    at(bar(61), () => { loops.keep(11, 'BASS NIGHT'); loops.keep(13, 'LEAD NIGHT'); });
    ramp(bass.id('cutoff'), bar(56), bar(64), 0.45, 0.54);
    ramp('stage.speed', bar(56), bar(64), get('stage.speed'), 0.7);
    soon(63, () => loops.hold(4));
    soon(64, () => { loops.release(4); drums.hit('crash', { at: bar(64) }); drums.kit('Night 2'); });
    before(64, () => lead.line(MELODY));
    cap(64, "Rhythms, chords, bass lines and melodies: sixteen pads, and any of them can be the next bar.", 'pads', 3.4);
    soon(67, () => loops.hold(4));
    soon(68, () => { loops.release(4); drums.kit('Night 1'); drums.hit('crash', { at: bar(68) }); });
    before(68, () => lead.line(ANSWER));
    soon(71, () => loops.hold(4));

    // OUT, bars 73 to 77: the drums stop, the chords fade.
    before(72, () => { lead.line(''); bass.line(''); drums.clear(); });
    soon(72, () => { loops.release(4); drums.hit('crash', { at: bar(72) }); });
    ramp(arp.id('volume'), bar(72), bar(75), 1.1, 0);
    ramp(keys.id('cutoff'), bar(72), bar(76), 0.66, 0.25);
    ramp(wide.id('fader'), bar(73.5), bar(76), FADERS.wide, 0);
    cap(72.2, "That was all pads. Yours come back now: keep a rhythm on one and start.", 'pads', 3.6);
    at(bar(76.5), () => { tidy(); done(); });

    clock.reset();
    """#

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
      seq.show(false); drums.mode('drum'); seq.page('drums');
      desk.undo();
      title('');
    }
    onStop(tidy);

    // A quiet beat under the talk.
    drums.seq('kick ~ kick ~, ~ ~ ~ hat ~ ~ hat ~', { name: 'tour-beat', velocity: 0.6 });

    // 1 · BLOCKS
    chapter(0, '1 · Blocks');
    cap(0.5, "Everything on screen is a block: the decks, the mixer, the pads, the synth. Arrange the blocks, in the LAYOUT menu, lets you move them.", 'top.arrange', 9);
    at(4, () => desk.arrange(true));
    cap(10, "While arranging is on, take a block anywhere on it and drop it on the edge of another block to put it there, or on its middle to make the two change places.", 'mixer', 11);
    cap(22, "The line between two blocks can be dragged: one gets bigger, the other smaller. Click DONE when you are finished.", 'top.arrange', 9);
    at(31, () => desk.arrange(false));

    // 2 · INSTRUMENTS
    chapter(32, '2 · Instruments');
    cap(32.5, "The LAYOUT menu puts more blocks on the surface: one you closed, a new instrument, an input, a keypad.", 'top.addBlock', 10);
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
    at(88, () => { seq.show(true); seq.page('all'); });
    cap(89, "The sequencer has a page for the drums and one for every instrument, TOUR LEAD too. ALL shows them all at once.", 'seq.pages', 10);
    cap(100, "Each track has its own patterns A to D: the drums can stay on A while TOUR LEAD goes to C.", 'seq.all', 9);

    // 5 · PADS AND KEYPADS
    chapter(110, '5 · Pads and keypads');
    at(110, () => { seq.show(false); drums.mode('notes'); });
    cap(111, "The pads' NOTES face turns them into a keyboard for any instrument. Every pad is a note of the scale, so nothing sounds wrong.", 'pads', 10);
    at(122, () => { drums.mode('drum'); desk.keypad(); });
    cap(123, "A keypad is one more set of sixteen pads with an instrument of its own. The LAYOUT menu adds up to four of them.", 'keypad0', 10);
    cap(134, "That is the tour. What I added is taken away again now; add your own from the LAYOUT menu and with + OUT.", null, 9);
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
