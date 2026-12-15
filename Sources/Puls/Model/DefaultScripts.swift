import Foundation

/// The scripts that come with the app. They are copied into the user's Performanslar folder
/// the first time, and from then on the copies there are what runs: edit them freely.
enum DefaultScripts {
    static let showName = "gosteri"

    static let all: [(name: String, source: String)] = [
        (showName, show),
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
