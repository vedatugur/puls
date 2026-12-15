# Puls

Performans için bir Mac uygulaması: iki DJ deck'i, bir synth, canlı enstrüman girişi ve efektler.
Ekranın kendisi sahnedir: her düğme, tuş ve ses, arkadaki görsele ışık olarak yansır.

## Çalıştırma

```bash
./scripts/build-app.sh
```

```bash
open build/Puls.app
```

Müzik dosyası olmadan denemek için üst çubuktaki **▶ GÖSTERİ**'ye bas: uygulama bir dakikalık
bir melodic techno parçasını kendi deck'leri, synth'i ve efektleriyle çalar; düğmeler ekranda
kendiliğinden döner. Aynısını açılışta başlatmak için:

```bash
open build/Puls.app --args --show
```

Deck başlığındaki **DEMO PARÇA** ise deck'e kısa bir döngü yükler, gerisini sen çalarsın.

Gerekenler: macOS 15 ya da üstü, Xcode komut satırı araçları. Dışarıdan hiçbir kütüphane yok.

## Neler var

| Bölüm | İçinde |
| --- | --- |
| Deck A / B | Kayan dalga formu, BPM ve anahtar analizi, sync, tempo fader'ı (±8 / 16 / 50), key lock, 8 hot cue, loop (1/8–32 vuruş), beat jump, quantize, dalga formunu sürükleyerek scratch, vuruş ızgarası düzeltme |
| Mixer | 4 kanal (A, B, synth, giriş): gain, 3 bant EQ (tam kısınca bandı siler), filtre, fader, crossfader tarafı, kulaklık ön dinleme, master limiter, set kaydı (`~/Music/Puls`) |
| FX 1 / FX 2 | Her birinde 3 efekt: filter, delay, reverb, flanger, phaser, chorus, gater, crush, repeat, drive. Tempoya kilitli olanlar master deck'i izler |
| Synth | 8 sesli analog tarzı polysynth: 2 osilatör + sub + noise, unison, rezonanslı filtre, iki zarf, LFO, glide, arpej, hazır sesler |
| Enstrüman girişi | Gitar/bas, vokal ya da line: trim, gate, kompresör, amfi drive, ton, akort göstergesi |
| Sahne | Üç sahne (NEON, AKIŞ, GEO), 8 makro ve her makroya bağlanabilen iki sinyal (ses, vuruş ya da herhangi bir düğme) |
| MIDI | Klavye doğrudan synth'i çalar; düğme, fader, pad ve jog'lar **MIDI ÖĞREN** ile bağlanır |

## Ekran düzeni

- **Tek ekran:** arayüz ve sahne aynı pencerede. `Tab` arayüzü gizler, sahne tam pencere kalır.
- **İki ekran:** **2. EKRAN** sahneyi ayrı pencerede açar. İkinci bir ekran takılıysa onu tümüyle kaplar.

## Klavye

| Tuş | İş |
| --- | --- |
| `A S D F G H J K L` ve `W E T Y U O P` | Synth notaları |
| `Z` `X` | Oktav aşağı / yukarı |
| `1 2 3 4` | Deck A: çal, cue, sync, loop |
| `7 8 9 0` | Deck B: çal, cue, sync, loop |
| `←` `→` | Crossfader |
| `[` `]` | Önceki / sonraki sahne |
| `Tab` | Arayüzü gizle / göster |

Düğmelerde: sürükle, `Shift` ile ince ayar, çift tıkla varsayılana dön.

## Kendi sahneni yazmak

**SAHNE › SAHNE KLASÖRÜ** bir klasör açar ve içine `ornek.metal` koyar. Oradaki her `.metal`
dosyası bir sahnedir: tek bir `scene(...)` fonksiyonu yazarsın; ses, vuruş, makrolar, oynatılan
kontroller ve çalınan notalar hazır gelir. **YENİDEN YÜKLE** ile uygulamayı kapatmadan denersin.

## Doğrulama

```bash
.build/release/Puls --selftest
```

Ses çekirdeğini hoparlörsüz dener: tempo ve ızgara bulma, deck'in dosyayı bire bir çalması,
key lock'un perdeyi koruması, sync fazı, loop, synth, arpej, on efekt, giriş kanalı, işlemci yükü.

```bash
.build/release/Puls --shots build/shots
```

Üç sahneyi pencere açmadan PNG olarak çizer.

```bash
.build/release/Puls --render-show build/gosteri.wav
```

Gösteriyi hoparlörsüz çalıp dosyaya yazar; iki ölçüde bir ses seviyesini ve kanalların dengesini basar.

```bash
swift test
```

## Kod

```
Sources/Puls/DSP      filtreler, efektler, synth, giriş kanalı
Sources/Puls/Audio    parça yükleme ve analiz, deck, mixer, ses donanımı
Sources/Puls/Model    kontroller, deck mantığı, MIDI, kitaplık, oturum
Sources/Puls/Visual   sahne veri yolu, shader'lar, Metal çizici
Sources/Puls/UI       SwiftUI arayüzü
```

Her kontrol tek bir yoldan (`Param.set`, `Trigger.press`) geçer: fare, klavye ve MIDI aynı yere
düşer, ses de sahne de oradan haberdar olur.
