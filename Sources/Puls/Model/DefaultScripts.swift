import Foundation

/// The scripts that come with the app. They are copied into the user's Performanslar folder
/// the first time, and from then on the copies there are what runs: edit them freely.
enum DefaultScripts {
    static let showName = "gosteri"
    static let tutorialName = "ogretici"
    /// The two pieces that set their own clock: they start at once instead of waiting for a bar line.
    static func setsItsOwnClock(_ name: String) -> Bool { name == showName || name == tutorialName }

    static let all: [(name: String, source: String)] = [
        (showName, show),
        (tutorialName, tutorial),
        ("ornek-desen", patternExample),
        ("ornek-gecis", snapshotExample),
    ]

    /// The built-in two-minute piece, the same one that used to be compiled into the app.
    static let show = #"""
    // PULS GÖSTERİSİ: iki dakikalık melodic techno, 124 BPM, La minör.
    //
    // Kayıt değil: uygulamanın kendi deck'lerini, synth'ini ve efektlerini çalar.
    // Zaman vuruşla sayılır (bir ölçü = 4 vuruş). Dosyayı değiştirip ⌘S'e basarsan
    // bir sonraki ölçüde yeni hâli devreye girer.

    bpm(124);
    const A = deck('A'), B = deck('B');

    // Armoni: iki ölçüde bir akor. Ortadaki bölüm Fa, Sol, La minör, Mi minöre döner.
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

    // Gösteri bitince ya da durdurulunca masayı topla.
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

    // Arpej, çalıştığı sürece akorları izler.
    for (let seg = 0; seg < 32; seg++) {
      at(Math.max(0, seg * 8 - 0.08), () => { if (arpRunning) synth.chord(ARP[chordAt(seg * 2)]); });
    }

    // Lead: her nota bir sonrakinin üstüne biraz taşar, synth aralarında kayar.
    const lead = (note, beat, length) => synth.note(note, { at: beat, length: length + 0.06, velocity: 0.9 });

    // Sekiz vuruşluk davul roll'u: loop yarılanır, yarılanır; sonra davul yarım vuruş susar,
    // melodi deck'iyle hizalanır ve drop'u bekler.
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

    // Melodi deck'inde iki vuruşluk kekeme; istenirse ikinci vuruşta davul kesilir.
    function stutter(s, cut) {
      at(s, () => { set('fx2.slot3.param', 0.375); set('fx2.slot3.amount', 0.9); });
      at(s + 1, () => { set('fx2.slot3.param', 0.625); if (cut) set('mixer.xfader', 1); });
      at(s + 1.95, () => { set('fx2.slot3.amount', 0); if (cut) set('mixer.xfader', 0.5); });
    }

    // Her drop'un yerine koydukları.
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

    // Ölçü 1-4: davul kapalı filtrenin altından gelir, arpej uzakta.
    ramp('mixer.a.filter', 0, 16, 0.24, 0.5);
    ramp('mixer.synth.fader', 0, 16, 0.55, 0.88);
    ramp('synth.cutoff', 0, 16, 0.22, 0.42);

    // Ölçü 5-8: pad ve motif içeri girer.
    ramp('mixer.b.fader', 16, 30, 0, 0.8);
    ramp('synth.cutoff', 16, 32, 0.42, 0.56);
    ramp('fx1.slot2.amount', 24, 32, 0.3, 0.42);
    ramp('mixer.a.filter', 30, 31.6, 0.5, 0.78);
    at(31.9, () => set('mixer.a.filter', 0.5));

    // Ölçü 9-16: hepsi birlikte.
    at(32, () => scene('NEON'));
    ramp('synth.cutoff', 32, 48, 0.56, 0.66);
    ramp('synth.reso', 32, 48, 0.4, 0.5);
    ramp('mixer.xfader', 44, 46, 0.5, 0.3);
    ramp('mixer.xfader', 46, 48, 0.3, 0.5);
    ramp('stage.hue', 32, 64, 0, 0.25);
    ramp('mixer.a.filter', 60, 63.9, 0.5, 0.84);

    // Ölçü 17-20: ilk break. Davul hi-hat'e iner, pad açılır, lead çalar.
    at(64, () => { scene('AKIŞ'); arp(false); synth.patch(leadPatch, ['saw', 'saw']); fx(2).on(1, true); });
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

    // Ölçü 21-24: ilk yükseliş. Filtreler tırmanır, melodi kekeler, davul gitgide kısa döner.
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

    // Ölçü 25-32: ilk drop.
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

    // Ölçü 33-40: orta bölüm. Armoni döner, bas off-beat'e geçer, arpej sekizliğe iner ve phaser'dan geçer.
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

    // Ölçü 41-44: ikinci break. Davulun yalnız tizleri kalır; ikinci, daha tiz bir lead.
    at(160, () => {
      scene('AKIŞ'); arp(false); synth.patch(leadPatch, ['saw', 'saw']);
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

    // Ölçü 45-48: ikinci yükseliş.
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

    // Ölçü 49-60: son drop. İlk armoni geri gelir; ride, tepede pırıltı, üç oktavlık çift sesli arpej.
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

    // Ölçü 61-64 ve sonrası: filtreler kapanır, delay'ler söner.
    at(240, () => { scene('NEON'); fx(2).slot(3, { type: 'delay', amount: 0.6, param: 0.44, on: false }); });
    ramp('synth.cutoff', 240, 256, 0.84, 0.3);
    ramp('mixer.a.filter', 246, 256, 0.5, 0.2);
    ramp('mixer.b.fader', 248, 256, 0.9, 0.5);
    ramp('stage.strobe', 240, 248, 0.2, 0);
    at(252, () => { fx(2).on(3, true); set('fx1.slot2.amount', 0.65); });
    at(256.2, () => { arp(false); scene('GEO'); });
    at(264, () => { tidy(); done(); });

    // Başla: melodi deck'i zamanı tutar, davul deck'i onu izler; saat sıfırdan sayar.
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
        let arrangement = slice("// Arpej, çalıştığı sürece akorları izler.", "at(264, () => { tidy(); done(); });")
        return tutorialHead + shared + tutorialBody
            + "\n// İkinci yarı: GÖSTERİ'nin 17. ölçüsünden sonrası, O vuruş ileride.\n(function (at, ramp, synth) {\n" + arrangement + "})(\n"
            + "  (b, f) => { if (b >= 63.9) at(b + O, f); },\n"
            + "  (id, a, b, v0, v1) => { if (a >= 64) ramp(id, a + O, b + O, v0, v1); },\n"
            + "  { ...synth, note: (n, o = {}) => { if ((o.at ?? 0) >= 63.9) synth.note(n, { ...o, at: o.at + O }); } }\n);\n"
            + tutorialTail
    }()

    private static let tutorialHead = #"""
    // PULS ÖĞRETİCİ: dört dakikada bütün masa. 124 BPM, La minör.
    //
    // Uygulama kendi kendine çalar ve ne yaptığını ekranda yazar; sarı çerçeve o anda
    // oynayan kontrolü gösterir. KOD'daki ANLAT kapalıysa yalnızca çalar.
    // İlk yarı masayı parça parça tanıtır, ikinci yarı GÖSTERİ'nin düzenlemesini çalar.

    bpm(124);
    const A = deck('A'), B = deck('B');
    const O = 216;   // ikinci yarıda GÖSTERİ'nin vuruşları bu kadar ileride çalar

    """#

    private static let tutorialBody = #"""
    const bassPatch = { mix: 0.35, sub: 0.6, detune: 0.1, unison: 0, reso: 0.3, env: 0.5, key: 0.3,
      fa: 0.02, fd: 0.45, fs: 0.1, fr: 0.3, aa: 0.02, ad: 0.5, as: 0.9, ar: 0.25, glide: 0, lfoPitch: 0, noise: 0 };
    const strips = [...channels, 'pad'];

    // Ekranda yazı: bölüm başlığı ve altyazı. `on` verilirse o kontrol sarı çerçeveyle gösterilir.
    const chapter = (beat, name) => at(beat, () => title(name));
    const cap = (beat, text, on, len = 8) => at(beat, () => say(text, on ? { on, for: len } : { for: len }));

    // Masayı kur.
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

    // Bitince ya da durdurulunca masayı topla.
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
      snapshot.delete('ogretici-parlak'); snapshot.delete('ogretici-karanlik');
      title('');
    }
    onStop(() => { A.pause(); B.pause(); tidy(); });

    // 1 · DECK (ölçü 1-8): davul kapalı filtrenin altından gelir.
    chapter(0, '1 · Deck');
    cap(0.5, "Deck A çalıyor. PLAY başlatır, bir daha basınca durdurur.", 'deckA.play', 7);
    cap(8, "Renkli şerit parçanın kendisi: ortadaki çizgi şu an duyduğun yer.", 'deckA.wave', 7);
    cap(16, "FILTER kapalıyken ses boğuk gelir. Açıyorum: davul parlıyor.", 'mixer.a.filter', 12);
    ramp('mixer.a.filter', 16, 30, 0.24, 0.5);

    // 2 · MIXER (ölçü 9-16): ikinci deck girer.
    chapter(32, '2 · Mixer');
    cap(32, "Deck A'da SYNC açık: tempoyu ve vuruşu Deck B'den alır, ikisi hep hizalı kalır.", 'deckA.sync', 8);
    cap(40, "Deck B zaten çalıyordu ama sesi kapalıydı. Kanal fader'ıyla açıyorum.", 'mixer.b.fader', 11);
    ramp('mixer.b.fader', 40, 54, 0, 0.8);
    cap(52, "Crossfader iki deck arasında kayar: sola A, sağa B.", 'mixer.xfader', 10);
    ramp('mixer.xfader', 54, 57, 0.5, 0.24);
    ramp('mixer.xfader', 57, 60, 0.24, 0.5);

    // 3 · SYNTH (ölçü 17-28): arpej akorları izler.
    chapter(64, '3 · Synth ve klavye');
    at(64, () => { arp(true); synth.chord(ARP[chordAt(16)]); });
    for (let seg = 9; seg < 20; seg++) {
      at(seg * 8 - 0.08, () => { if (arpRunning) synth.chord(ARP[chordAt(seg * 2)]); });
    }
    ramp('mixer.synth.fader', 64, 72, 0, 0.85);
    ramp('synth.cutoff', 64, 100, 0.25, 0.6);
    cap(64, "ARP açık: basılı akoru kendi kendine, sırayla çalar.", 'synth.arp', 9);
    cap(75, "CUTOFF synth'in filtresi. Açtıkça arpej öne çıkıyor.", 'synth.cutoff', 10);
    cap(87, "Bu synth'i sen de çalarsın: A S D F G H J K beyaz tuşlar, W E T Y U siyahlar, Z ve X oktav.", 'keyboard', 12);
    cap(101, "Akor iki ölçüde bir değişiyor: La minör, Fa, Do, Sol. LATCH akoru basılı tutar.", 'synth.latch', 10);

    // 4 · EFEKT (ölçü 29-40).
    chapter(112, '4 · Efekt');
    cap(112, "FX 1 synth'e bağlı. DELAY sesi yankılatır: miktarını artırıyorum.", 'fx1.slot2.amount', 11);
    ramp('fx1.slot2.amount', 112, 124, 0.3, 0.55);
    cap(124, "REVERB sese mekân verir.", 'fx1.slot3.amount', 8);
    ramp('fx1.slot3.amount', 124, 132, 0.25, 0.5);
    at(132, () => fx(2).on(2, true));
    ramp('fx2.slot2.amount', 132, 148, 0, 0.8);
    cap(133, "FX 2 Deck B'de. GATER sesi vuruşla kesip açar.", 'fx2.slot2.amount', 10);
    cap(145, "Her kanalın altındaki FX1-FX4 düğmeleri o kanalı o efekte bağlar.", 'mixer.b.fx2', 9);
    ramp('mixer.a.filter', 152, 159.6, 0.5, 0.74);
    ramp('mixer.a.fader', 152, 159.6, 0.86, 0.7);
    ramp('synth.cutoff', 152, 159.6, 0.6, 0.82);

    // 5 · PAD ve DİZİ (ölçü 41-58): deck'ler susar, davulu ve bası uygulamanın kendi dizisi çalar.
    chapter(160, '5 · Pad ve dizi');
    at(160, () => {
      arp(false); scene('NEON');
      fx(2).on(2, false); set('fx2.slot2.amount', 0);
      set('mixer.a.filter', 0.5); set('fx1.slot2.amount', 0.2); set('fx1.slot3.amount', 0.3);
    });
    ramp('mixer.a.fader', 160, 162, 0.7, 0);
    ramp('mixer.b.fader', 160, 165, 0.8, 0);
    drums.hit('crash', { at: 160 });
    cap(160.5, "Pad'ler davul çalar: her pad bir ses. Tıkla, dokun ya da MIDI pad'ine vur.", 'pads', 8);
    for (let b = 164; b < 172; b++) {
      drums.hit('kick', { at: b }); drums.hit('hat', { at: b + 0.5 });
      if ((b - 164) % 2 === 1) drums.hit('clap', { at: b });
    }
    at(171.5, () => {
      seq.show(true); seq.pattern('A'); seq.bars(1); drums.clear(); seq.clearNotes();
      synth.allOff(); synth.patch(bassPatch, ['saw', 'sqr']);
      set('synth.cutoff', 0.36); set('mixer.synth.fader', 0.9);
    });
    cap(172, "DİZİ ekranı: üstte davul satırları, altta synth notaları, en üstte ölçü cetveli.", 'seq.grid', 4);
    at(176, () => { drums.steps('kick', 'x...x...x...x...'); seq.run(true); });
    cap(176, "Bir hücreye tıkla: vuruş koyar, yine tıkla: kaldırır. Kick dört vuruşa.", 'seq.drums', 8);
    at(184, () => drums.steps('hat', '..x...x...x...x.'));
    cap(184, "Hat aralara.", 'seq.drums', 6);
    at(192, () => drums.steps('clap', '....x.......x...'));
    cap(192, "Clap iki ve dörde.", 'seq.drums', 6);
    at(200, () => seq.line('a1 _ ~ a1 ~ ~ a2 ~ a1 _ ~ g1 ~ c2 _ ~'));
    cap(200, "Alttaki ızgara synth'in. Bir bas cümlesi yazdım; notayı sağa çekince uzar.", 'seq.roll', 11);
    at(212, () => {
      seq.pattern('B'); seq.bars(2); drums.clear();
      drums.steps('kick', 'x...x...x...x...x...x...x..x..x.');
      drums.steps('hat', '..x...x...x...x...x...x...x.x.xx');
      drums.steps('clap', '....x.......x.......x.......x..x');
      drums.steps('rim', '.......x.........x.....x........');
      seq.line('a1 _ ~ a1 ~ ~ a2 ~ a1 _ ~ g1 ~ c2 _ ~ a1 _ ~ a1 ~ ~ e2 ~ d2 _ ~ c2 ~ g1 _ ~');
    });
    cap(212, "Desen B'yi A çalarken hazırladım: ölçü bitince kendiliğinden B'ye geçti.", 'seq.patterns', 10);
    // Deck'ler sessizken geri sarılır; ikinci yarıda GÖSTERİ'nin 17. ölçüsünden girerler.
    at(220.3, () => B.seek(B.beat() - O));
    at(222.3, () => A.alignTo(B));
    cap(222, "KAYIT açıkken pad'lerden ve klavyeden çaldığın, dönen desene yazılır.", 'seq.rec', 9);

    // 6 · AN ve SAHNE (ölçü 59-70): dizi çalmaya devam eder.
    chapter(232, '6 · An ve sahne');
    at(232, () => { seq.show(false); tab('kod'); snapshot.save('ogretici-parlak'); scene('AKIŞ'); });
    cap(232, "Masanın şu anki hâlini bir AN olarak sakladım: KOD sekmesinin altındaki ANLAR.", 'code.snapshots', 8);
    ramp('synth.cutoff', 240, 248, 0.36, 0.2);
    ramp('mixer.pad.filter', 240, 248, 0.5, 0.3);
    ramp('fx1.slot3.amount', 240, 248, 0.3, 0.62);
    cap(240, "Sesi karartıyorum: filtreler kapanıyor, reverb büyüyor.", 'mixer.pad.filter', 8);
    at(248.3, () => snapshot.save('ogretici-karanlik'));
    at(252, () => recall('ogretici-parlak', { over: 8 }));
    cap(252, "İlk AN'ı geri çağırdım: bütün masa iki ölçüde eski hâline kayıyor.", 'code.snapshots', 9);
    at(262, () => { tab('sahne'); scene('GEO'); });
    cap(262, "SAHNE sekmesi görseli yönetir: üç sahne, sekiz makro.", 'stage.scene3', 7);
    ramp('stage.warp', 264, 278, 0.3, 0.8);
    ramp('stage.hue', 264, 278, 0, 0.4);
    cap(270, "WARP görüntüyü büker, HUE boyar. Her kontrol hareketi sahnede iz bırakır.", 'stage.warp', 9);
    ramp('mixer.pad.filter', 272, 279.6, 0.5, 0.84);
    drums.hit('crash', { at: 280 });
    at(279.9, () => {
      // Dizi susar, deck'ler ve arpej için masa GÖSTERİ'nin 17. ölçüdeki hâline gelir.
      seq.run(false); synth.allOff();
      set('mixer.pad.filter', 0.5);
      set('mixer.a.fader', 0.86); set('mixer.b.fader', 0.8); set('mixer.synth.fader', 0.88);
      set('fx1.slot2.amount', 0.42); set('fx1.slot3.amount', 0.25);
      for (const m of macros) reset('stage.' + m);
    });

    // 7 · HEPSİ BİRLİKTE (ölçü 71-86): break, yükseliş, ilk drop.
    chapter(280, '7 · Hepsi birlikte');
    cap(280.5, "Deck'ler geri geldi. Davul kısık, pad açık; synth bir melodi çalıyor.", 'mixer.a.fader', 8);
    cap(296, "Yükseliş: filtreler tırmanıyor, GATER melodiyi kesiyor.", 'mixer.a.filter', 8);
    cap(304, "LOOP davulu gittikçe kısa döndürüyor: bir vuruş, yarım, çeyrek.", 'deckA.loop', 7);
    cap(312, "Drop. Hepsi birlikte: iki deck, arpej, efektler.", 'mixer', 8);
    cap(321, "Crossfader bir an Deck B'yi öne alıyor.", 'mixer.xfader', 6);

    // 8 · KOD ve CLAUDE (ölçü 87-102): orta bölüm, ikinci break, son yükseliş.
    chapter(344, '8 · Kod ve Claude');
    at(344.5, () => tab('kod'));
    cap(345, "Bu performansın tamamı bir dosya: KOD sekmesinde açık. Değiştir, ⌘S'e bas: bir sonraki ölçüde yeni hâli çalar.", 'code.editor', 12);
    cap(359, "✨ kutusuna ne istediğini yaz. YAZDIR bir dosya yazar; ÖNER üç seçenek sunar: 🎧 dinletir, ▶ çalar.", 'code.ask', 14);
    cap(376, "Listedeki ▶ bir dosyayı katman olarak ekler: birkaç dosya aynı anda çalabilir.", 'code.files', 10);
    cap(392, "Son yükseliş: filtre, gürültü ve strobe birlikte tırmanıyor.", 'synth.cutoff', 10);

    // 9 · FİNAL (ölçü 103-118) ve kapanış.
    chapter(408, '9 · Final');
    cap(408.5, "Final: ride, tepede pırıltı, üç oktavlık arpej.", 'deckB.wave', 8);
    cap(424, "Sağ üstteki REC çıkan sesi kaydeder: Müzik klasöründe Puls'un içine.", 'master.rec', 10);
    cap(440, "GİZLE (Tab) arayüzü kaldırır, sahne tam ekran kalır. 2. EKRAN sahneyi projektöre verir.", 'stage.hideUI', 12);
    cap(456, "Filtreler kapanıyor, delay'ler sönüyor.", 'mixer.a.filter', 8);
    chapter(472, 'Senin sıran');
    // Deck'ler bitti: kapanışı dizinin A deseni ve bas çalar, sonra söner.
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
    cap(472.6, "Bitti. KİTAPLIK'a kendi parçalarını sürükle, bir deck'e yükle ve PLAY'e bas.", 'tabs', 12);
    cap(486, "Takıldığında bir kontrolün üstünde bekle: ne yaptığını yazar.", null, 9);

    """#

    private static let tutorialTail = #"""

    at(496, () => { tidy(); done(); });

    // Başla: melodi deck'i zamanı tutar, davul deck'i onu izler; saat sıfırdan sayar.
    A.sync(true);
    B.play(); A.play();
    clock.reset();
    """#

    static let patternExample = #"""
    // CANLI KOD ÖRNEĞİ: synth'e dönen bir cümle yazdır.
    //
    // ⌘S ya da ÇALIŞTIR: kod bir sonraki ölçüde devreye girer, müzik durmaz.
    // Desen yazımı:  boşlukla ayrılan adımlar ölçüyü eşit paylaşır
    //   ~        sus
    //   a3*2     aynı adımda iki kez
    //   [c4 e4]  iki notayı tek adıma sıkıştır
    //   <a3 f3>  her turda sıradakini çal

    bpm(124);                       // deck çalmıyorsa tempo buradan gelir
    synth.arp(false);
    synth.patch({ sub: 0.3, reso: 0.4, env: 0.55, fd: 0.44, fs: 0.08, ad: 0.5, as: 0.25 }, ['sqr', 'saw']);
    set('synth.cutoff', 0.5);
    set('mixer.synth.fader', 0.85);

    // Dört vuruşta bir dönen bas cümlesi ve üstünde sekiz vuruşluk bir melodi.
    synth.seq('<a2 f2 c3 g2> ~ a2*2 [~ a3]', { cycle: 4, name: 'bas', gate: 0.6 });
    synth.seq('e5 ~ c5 [b4 a4] ~ e5 d5 ~', { cycle: 8, name: 'melodi', velocity: 0.7 });

    // Her dört ölçüde filtreyi açıp kapat.
    every(16, i => {
      const t = now();
      ramp('synth.cutoff', t, t + 8, 0.4, 0.75);
      ramp('synth.cutoff', t + 8, t + 16, 0.75, 0.4);
      log('tur', i);
    });

    onStop(() => synth.allOff());
    """#

    static let snapshotExample = #"""
    // AYAR ANLARI ÖRNEĞİ: iki an arasında sekiz vuruşta bir gidip gel.
    //
    // Önce masayı istediğin gibi kur ve KOD sekmesindeki "+ AN" ile "sakin" adıyla kaydet;
    // sonra düğmeleri değiştirip "dolu" adıyla bir an daha kaydet. Bu dosya ikisi arasında geçiş yapar.

    every(16, i => {
      recall(i % 2 === 0 ? 'dolu' : 'sakin', { over: 8 });
      log(i % 2 === 0 ? 'dolu' : 'sakin');
    });
    """#
}
