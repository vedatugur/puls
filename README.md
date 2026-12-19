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

Müzik dosyası olmadan denemek için üst çubuktaki **PLAY** menüsünden **▶ Show**'u seç: uygulama iki dakikalık
bir melodic techno parçasını kendi deck'leri, synth'i ve efektleriyle çalar; düğmeler ekranda
kendiliğinden döner. Aynısını açılışta başlatmak için:

```bash
open build/Puls.app --args --show
```

PLAY menüsündeki **Which show** hangi gösterinin çalacağını seçtirir; seçtiğin hatırlanır ve **▶ Show**
satırı (ya da LEARN ile bağladığın MIDI kontrolü / tuş) hep onu başlatır. Hazır gelen gösteriler:

| Dosya | Ne |
| --- | --- |
| `show` | İki dakikalık melodic techno, 124 BPM, La minör: iki deck, arpej, efektler |
| `show-psy-violin` | Yedi dakika, 145 BPM, La minör: gerçek davullar (akustik kit, orkestra davulları), yuvarlanan bas ve altında sub, solo keman, iki koro, acid hattı. Sekiz ölçülük tek bir ezgi ve sekiz ölçülük bir akor döngüsü (Am · F · G · Am · Am · F · Dm · Am) üstüne kurulu. Sesler, şu kayıtlı sesler bu Mac'teyse gerçek kayıttır (Kontakt): `Solo Violin`, `Choir Aa`, `Choir Oo`, `Acoustic Kit`, `Epic Drums Low`, `Epic Drums High`, `Sub Bass`; master boşsa `Master Compressor` (Supercharger) master'a takılır ve show bitince kalkar; olmayanın yerine Mac'in kendi sesi ya da synth geçer. Masayı da kurar: out'lar KICK (yalnız kick), KIT (ziller, trampet), EPIC (büyük davullar), BASS, ACID, VIOLIN, CHOIR; FX 1 melodide (keman, koro), FX 2 acid'de, FX 3 davul kanallarında üç efekti kapalı hâlde elini bekler (filter, gater, repeat), FX 4 senin SYNTH'inde (delay, reverb). İlk SYNTH'in sesine ve fader'ına dokunmaz: show çalarken klavyeden eşlik edersin. Show'un eklediği enstrümanlar ve out'lar show bitince gider |
| `tutorial` | Dört dakikalık tam tur (aşağıda) |
| `tutorial-blocks` | Bir buçuk dakikalık kısa tur: bloklar, enstrümanlar ve out'lar |

Aynı menüde iki anahtar var (SETTINGS sekmesinde de **SHOWS** satırında): **Captions** gösterinin ekrana
yazdığı yazıları, **Pointers** bir kontrolü gösteren sarı çerçeveyi açıp kapatır. İkisi de kapalıyken
gösteri seyirci için temiz çalar. Bu anahtarlar yalnızca çizimi değiştirir; ses ve zamanlama aynı kalır.
Uygulamayı kapatıp açınca da hatırlanırlar.

Deck başlığındaki **DEMO TRACK** ise deck'e kısa bir döngü yükler, gerisini sen çalarsın.

Gerekenler: macOS 15 ya da üstü, Xcode komut satırı araçları. Dışarıdan hiçbir kütüphane yok.

## Neler var

| Bölüm | İçinde |
| --- | --- |
| Deck A / B | Kayan dalga formu, BPM ve anahtar analizi, sync, tempo fader'ı (±8 / 16 / 50), key lock, 8 hot cue, loop (1/8–32 vuruş), beat jump, quantize, dalga formunu sürükleyerek ya da üstünde iki parmakla kaydırarak scratch (sürüklerken imleç ortadaki iğnede durur, parçanın sonuna kadar gidilir; bırakınca **QNT** açıksa en yakın vuruşa oturur, QNT kapalıyken ya da ⌥ basılıyken bırakılan yerde kalır; alttaki genel görünüm şeridinde seçilen yer için de aynı kural geçerlidir), vuruş ızgarası düzeltme |
| Mixer | 4 kanal (A, B, synth, giriş): gain, 3 bant EQ (tam kısınca bandı siler), filtre, fader, crossfader tarafı, kulaklık ön dinleme, master limiter, set kaydı (`~/Music/Puls`) |
| FX 1 / FX 2 | Her birinde 3 efekt: filter, delay, reverb, flanger, phaser, chorus, gater, crush, repeat, drive, pitch (sesi hızını değiştirmeden bir oktava kadar inceltir ya da kalınlaştırır), EQ (bir bandı yükseltir ya da kısar: AMOUNT ortada düz, solda −24 dB'ye kadar keser, sağda +12 dB'ye kadar yükseltir; FREQ bandın yeri, 40 Hz – 16 kHz; bir ünitedeki üç EQ üç bantlı bir ekolayzer olur), COMP (kompresör: AMOUNT ne kadar sıktığı, kaybettiği seviyeyi geri verir; SPEED yavaştan hızlıya yakalama ve bırakma), LIMIT (limiter: GAIN girişte +18 dB'ye kadar yükseltir, CEILING −12 dB ile 0 dB arası tavan; tepeler tavanı hiç geçmez). Tempoya kilitli olanlar master deck'i izler |
| Synth | 8 sesli analog tarzı polysynth: 2 osilatör + sub + noise, unison, rezonanslı filtre, iki zarf, LFO, glide, arpej, hazır sesler. LFO başlığının yanındaki **SYNC** açıkken LFO tempoya kilitlenir: RATE hertz yerine ölçünün bir uzunluğu olur (4 BARS … 1/32, noktalı ve üçleme dahil) ve her devir ölçü çizgisinde başlar. **BODY** düğmesi sesi bir keman gövdesinin rezonanslarından geçirir (0'da kapalı): testere dalgasını yaylı çalgıya yaklaştırır. Düğmelerin altındaki ekran sesin nasıl oluştuğunu soldan sağa çizer: osilatörlerin dalgası, filtrenin geçirdiği (nota çalarken zarfla birlikte oynar), iki zarf ve üstlerinde notanın o anki yerini gösteren nokta, en sağda çıkan ses |
| Enstrüman girişi | Gitar/bas, vokal ya da line: trim, gate, kompresör, amfi drive, ton, akort göstergesi |
| Sahne | Üç sahne (NEON, FLOW, GEO), 8 makro ve her makroya bağlanabilen iki sinyal (ses, vuruş ya da herhangi bir düğme) |
| MIDI | Klavye doğrudan synth'i çalar; düğme, fader, pad ve jog'lar **MIDI LEARN** ile bağlanır |

## Arayüzün dili ve görünümü

Arayüz İngilizcedir: bütün düğmeler, ipuçları, menüler, öğreticinin altyazıları ve hazır performans
dosyaları. (Bu belge Türkçe kalır.) Eski Türkçe adlarla yazılmış kod dosyaları çalışmaya devam eder:
`drums.kit('Sert')`, `scene('AKIŞ')`, `tab('kod')` yeni adlarla aynı işi görür.

Bloklar yukarıdan aydınlatılmış koyu cam levhalar gibi çizilir: arkadaki sahne bulanık görünür, üst
kenarda parlak bir çizgi durur, levha arkasına gölge düşer. Düğmeler, pad'ler ve fader başlıkları da
aynı ışıkla çizilir. Sahne kapalıyken (V) arkada düz siyah yerine loş, renkli bir zemin durur.
`PULS_NOBLUR=1` bulanıklığı kapatır (yük ölçmek için).

## Ekran düzeni

- **Tek ekran:** arayüz ve sahne aynı pencerede. `Tab` arayüzü gizler, sahne tam pencere kalır.
- **İki ekran:** **2ND SCREEN** sahneyi ayrı pencerede açar. İkinci bir ekran takılıysa onu tümüyle kaplar.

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

## Öğretici

Üst çubuktaki **PLAY** menüsünden **▶ Tutorial** dört dakikalık bir parçayı kendi kendine çalar ve ne yaptığını
ekranda yazar; o anda oynayan kontrol sarı çerçeveyle gösterilir. Uygulamayı ilk kez gören
biri için en hızlı yol budur. CODE'daki **EXPLAIN** kapalıyken dosyalar yalnızca çalar.

PLAY menüsündeki **Which tutorial** öğreticiyi seçtirir: `tutorial` tam turdur; `tutorial-blocks` kısa bir
turdur ve şunları gösterir: LAYOUT menüsündeki düzenleme ile blokları taşımak ve boyutlandırmak, aynı menüden blok eklemek, kendi klavye
bloğuyla yeni bir enstrüman, blok başlığındaki out seçici, mixer'daki + OUT, dizideki LANE menüsü,
pad'lerin NOTES yüzü ve keypad blokları. Gösterirken eklediği enstrümanı, out'u ve blokları sonunda
geri alır.

### Kendi dosyanı gösteri ya da öğretici yapmak

Dosyanın ilk on iki satırından birine, tek başına bir yorum satırı olarak `// @show` ya da
`// @tutorial` yaz. Dosya PLAY menüsündeki **Which show** ya da **Which tutorial** listesinde görünür ve oradan seçilip başlatılır.
(`show` ve `tutorial` adlı iki dosya, bu satır olmadan da adlarından tanınır.) Böyle bir dosya
ölçü başını beklemeden hemen başlar ve aynı anda yalnızca biri çalar.

## Dizi (sequencer)

Üst çubuktaki **SEQ**, alt panellerin yerine sequencer'ı açar. Her şey **iz** (track) olarak durur: davulun bir
izi, her enstrümanın bir izi. Her izin kendi dört deseni (A, B, C, D), kendi boyu (1, 2 ya da 4 ölçü) ve
kendi anahtarı vardır: davul A'da kalırken bas C'ye geçebilir.

- **Sayfalar.** Üst satırda **ALL**, **DRUMS** ve her enstrümanın adı. Bir enstrümanın sayfası yalnız onu
  gösterir (tam boy piyano rulosu), DRUMS sayfası yalnız davulu (her ses bir satır).
  **ALL** bütün izleri birer satırda, aynı ölçü cetvelinde gösterir: solda izin anahtarı, desenleri ve boyu,
  sağda ne çaldığı. Kısa iz uzun olanın yanında soluk olarak tekrar eder; çalan izlerin üstünde çalma çizgisi
  yürür. Bir satıra tıklamak o izin sayfasını açar.
- **Pad'lerle aynı şey.** Sayfa ile pad'ler birlikte gider. Sequencer'da bir sayfa açınca pad'ler oraya
  geçer, pad'leri başka bir hedefe geçirince sayfa da döner. ALL açıkken sayfa yerinde kalır. Pad
  bloğundaki **▶ SEQ** sequencer'ın **▶ PLAY**'i ile aynı düğmedir; pad'deki GROOVE menüsü DRUMS sayfasında
  da durur.
- Bir hücreye tıkla: vuruş ya da nota koyar; yine tıkla: kaldırır. Notayı sağa sürükle: uzar.
- **Desen.** Bir izin sayfasındaki **PATTERN A B C D** yalnız o izi değiştirir. Çalarken basarsan iz kendi
  çalan deseninin sonunda geçer, ötekiler yerinde kalır (▶ çalanı, … sırada bekleyeni gösterir).
  ALL'daki **EVERY TRACK A B C D** sahne gibidir: bütün izleri aynı harfe geçirir; çalarken hepsi birlikte,
  en uzun çalan desenin sonunda geçer. Girişlerin döngüleri davulun desenini izler.
- Her izin anahtarı (**▶ ON / ■ OFF**) ve boyu (**BARS 1 2 4**) kendi sayfasında, ALL'da da kendi satırındadır.
- **REC** açıkken çaldığın, çaldığın ize en yakın 1/16'ya yazılır: davul DRUMS'a, notalar pad'in ya da
  klavyenin o an çaldığı enstrümana, o izin çalan desenine. REC düğmesi kaydın nereye gideceğini yazar
  ("● REC → BASS").

### Giriş döngüsü (looper)

Gitar ya da vokal için: girişin kartındaki ve sequencer'daki kanalındaki **● LOOP**.

- Basınca bir sonraki ölçü çizgisini bekler ("● IN 3"), seçili ölçü kadar (1, 2, 4) kaydeder ("● REC 5"),
  sonra döngüye alır. Dizi duruyorsa kendisi başlatır: döngü dizinin ölçülerine göre kaydedilir.
- Döngü çalarken aynı düğme **+ OVERDUB** olur: yeniden basana kadar çaldığın üstüne eklenir.
- **NEW** döngüyü bir sonraki ölçü çizgisinden baştan kaydeder, **✕** boşaltır, baştaki anahtar susturur.
- Her desenin kendi döngüsü vardır: A'da kıta, B'de nakarat. Desen değişince döngü de değişir.
- Tempo değişirse döngü onunla hızlanır ya da yavaşlar ve ölçüde kalır (perdesi de değişir).
- Kaydedilen, girişin kendi işlemlerinden (gate, kompresör, drive, ton) sonraki sestir. Döngüler oturumla
  saklanır (`Donguler` klasöründe WAV).
- Girişin `input.loop` düğmesi MIDI'ye öğretilebilir (pedal için).
- **GERİ AL** son değişikliği ya da son kayıt turunu geri alır (⌘Z).
- **ÇİZ** aracında bir notayı gövdesinden tutup taşır, sağ ucundan tutup uzatır ya da kısaltırsın.
- **QUANTIZE** başlangıçları daha kaba bir ızgaraya çeker (en yakın 1/8, 1/4, 1/2). Seçim varsa yalnızca
  seçilenleri, yoksa sayfadaki izin tamamını.
- **SOFTER / HARDER** seçilenlerin (seçim yoksa sayfadaki izin) şiddetini değiştirir; sert nota daha dolu çizilir.
- **ACROSS LANES** (bir enstrümanın sayfasında) öteki enstrümanların notalarını arkada soluk çizer; çerçeve
  ve ⌘A onları da alır: birkaç enstrümanın partisi birlikte taşınır, uzar, hizalanır, silinir.
- **COPY** sayfadaki izin desenini aynı izin başka bir harfine kopyalar; bir enstrümanın sayfasında aynı
  notaları başka bir enstrümana da koyar. ALL'daki COPY bütün izleri birden kopyalar.
- **CLEAR** sayfadaki izi ya da bütün izleri boşaltır (GERİ AL geri getirir).
- **SEÇ** aracında sürükleyerek çerçeve içine alır ya da tek tek tıklarsın (Shift ekler; ⌘A hepsi).
  Seçilenler birlikte taşınır (sürükle ya da ok tuşları; Shift ile bir vuruş, yukarı ve aşağı notaları
  inceltir ve kalınlaştırır), **UZAT / KISALT** ile boyları değişir, **ÇOĞALT** (⌘D) hemen ardına bir kez
  daha koyar, ⌘C kopyalar, ⌘V son tıkladığın adıma yapıştırır, Delete siler.

## Kod ve Claude

**CODE** sekmesindeki her dosya bir performanstır (JavaScript). Listedeki ▶ dosyayı bir sonraki
ölçüde katman olarak başlatır; birkaç dosya aynı anda çalabilir. **?** yazılabileceklerin listesidir.

Araç çubuğundaki **↗** kodu kendi penceresinde açar (yazmak için geniş alan; ikinci ekrana da taşınır).

✨ kutusu bu Mac'te kurulu Claude Code'u kullanır (uygulama anahtar tutmaz, Claude'a araç verilmez):

- **WRITE**: yazdığın isteği yapan bir dosya yazar; dosya editörde açılır, sen başlatana kadar çalmaz.
- **SUGGEST**: masanın o anki hâline bakıp üç farklı seçenek sunar (ses ayarı, pad ve davul, klavye).
  Her birini 🎧 ile yayına vermeden dinler, ▶ ile çalar, FILE ile saklarsın.

## Ableton Link

Tempo göstergesinin yanındaki **LINK**, aynı ağdaki Link uygulamalarıyla (Ableton Live, Traktor,
başka bir Puls) tempo ve ölçü paylaşır. Deck çalarken tempoyu Puls verir; deck çalmıyorken
(synth, pad, dizi) Puls ortak tempoyu ve ölçüyü izler. Kaynak `Vendor/link` altındadır (GPL v2+).

## Kontroller

Düğme ve fader'ları sürükle ya da üstlerinde iki parmakla kaydır (Shift: ince ayar, çift tık:
varsayılan). Elinle tuttuğun bir kontrolü çalan dosya geri çekmez. Bir yazı alanındayken **Esc**
ya da dışarıya tık, klavyeyi synth'e geri verir. **REC** çıkan sesi `Müzik/Puls` altına kaydeder.

## Kendi sahneni yazmak

**STAGE › STAGE KLASÖRÜ** bir klasör açar ve içine `ornek.metal` koyar. Oradaki her `.metal`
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
Sonuna `--tutorial` eklenirse öğreticiyi, `--file=show-psy-violin` gibi bir adla hazır dosyalardan
herhangi birini çizer. `--render-file parca.js cikti.wav` ise diskteki herhangi bir performans dosyasını çizer.

```bash
.build/release/Puls --mute --uitest
```

Test penceresinin ekranda görünmesi gerekir: üstünü tümüyle kapatan bir pencere ya da tam ekran bir uygulama
varsa macOS onu çizmez, tıklamalar yere düşer; test bunu tek satırda söyleyip durur. Öne gelerek çalışması için
(birkaç dakika ekranı kaplar):

```bash
open -n --stdout /tmp/puls-uitest.log --stderr /tmp/puls-uitest.log build/Puls.app --args --mute --uitest --front
```

Kendi veri klasörünü kullanır (`Puls-Deneme`), senin oturumuna dokunmaz; ekran görüntüsü için açılan
kopyalara da `--sandbox` verilir. Gerçek kontrolleri fare olaylarıyla oynatır (düğme, fader, PLAY, kaydırma, dizi ızgarası) ve her
birinin cevap verdiğini denetler. Pencere açar ama öne gelmez.

```bash
.build/release/Puls --link-probe 131
```

Başka bir Link uygulaması gibi ağa katılır, gördüğü tempoyu yazar ve tempoyu 131 yapar; `--link`
ile açılmış bir Puls'un bunu izlediğini görmek içindir.

```bash
swift test
```

## Pad'ler

Dört yüz: **SEQ** (seçili sesin 16 adımı; her adımın altındaki noktalar o adımda çalan diğer sesleri
gösterir, **BIG ↗** sequencer ekranını açar), **DRUMS** (her pad bir ses), **FX** (efekt üniteleri),
**STAGE** (sahneler ve kayıtlı anlar). Hot cue'lar pad'lerde değil, her deck'in kendi 1-8 düğmelerindedir: boş numara bulunduğun yeri
kaydeder, dolu numara oraya atlar ve deck duruyorsa oradan çalmaya başlar.

**Bar yerinde kalır.** STEPS yüzünde bir barı aşan pattern'de pad'ler seçtiğin barı gösterir ve dizi
çalarken oradan ayrılmaz; **BAR 1 2 …** düğmeleri barı değiştirir, çalan barın yanında nokta durur.
**FOLLOW** açıkken pad'ler çalan barı izler.

**SPLIT** yüzü pad'i ikiye böler: alt iki sıra davul, üst iki sıra seçtiğin enstrümanın notaları (ya da
FX 1 ve FX 2). **LATCH** açıkken nota ya da efekt bırakınca sürer, pad'e yeniden basınca biter.
**REPEAT** basılı tutulan davulu ve notayı tempoyla tekrarlar. Pad'in altına yakın basmak sert, üstüne
yakın basmak yumuşak çalar. Bir enstrümanın notalarını çalarken pad'in üstünde o synth'in **ARP**'ı (yönü ve hızıyla)
ve **CUT** (filtre cutoff) kaydırıcısı durur; **GATE** tekrarlanan notanın uzunluğudur. LATCH ile REPEAT
birlikte açıkken nota bıraktıktan sonra da tempoyla vurur. FX pad'i basılıyken açıktır; parmağı yukarı kaydırmak efekti artırır,
bırakınca eski hâline döner. Sağ tık: davulda karakter, seviye ve renk; notada pad'in kendi notası,
akoru (beşli, majör, minör, oktav) ve seviyesi.

**DRUMS bloğu** davulun tamamıdır ve pad'in yanında durur: kit, on altı sesin her biri, kendi örneğin,
davulun gittiği out, **▶ SEQ** (sequencer'ın PLAY'i), **● REC** (dizi çalarken pad'den çaldığın yazılır ve dönmeye devam eder) ve seçili sesin on altı adımı (tıkla ya da sürükleyerek boya; bar düğmeleri
burada da var). PAD üç bölümdür. **Hedef sırası** neyi çalacağını tek basışta seçer (DRUMS, her enstrüman, SPLIT, FX,
STAGE), her hedef kendi rengini taşır ve bırakıldığı ayarı (LATCH, REPEAT, hız, GATE, kök nota, gam)
hatırlar; sondaki dişli seyrek değişenleri tutar (gam, kök nota, arp yönü). **Çalma düğmeleri** büyük
ve değerini yazar: LATCH, REPEAT, GATE, ARP; basınca açılır kapanır, basıp yukarı aşağı kaydırınca değeri
değişir. **Pad'lerin** solunda oktav düğmeleri, sağında hedefe göre anlam değiştiren bir şerit durur:
synth'te CUT (cutoff), eklentili enstrümanda VEL, davulda HIT (vuruş gücü), efektte AMT (halkalı efektin
miktarı). Efekt yüzünde her satırın ünitesi solda adıyla durur (ünitenin aç/kapa düğmesidir), her pad
"ON/off" ve miktar çubuğu gösterir. Düğmelerin altındaki tek satır o yüzde bir basışın ne yaptığını söyler. **◀ ▶** bir sonrakine geçer ve MIDI LEARN ile bir düğmeye bağlanır. Pad'in
çaldığı bloğun çerçevesi turuncu olur ve üstünde **PADS PLAY THIS** yazar. Desende kayıtlı enstrüman notası
varsa DRUMS bloğu bunu söyler ve **CLEAR NOTES** ile yalnızca onları siler. Hücreleri pad hangi yüzde olursa olsun
davulu çalar ve MIDI LEARN ile bir kontrol cihazı pad'ine bağlanır.

**Enstrüman blokları.** Eklenen her enstrüman kendi küçük bloğunda açılır: sesi, out'u, dört düğmesi,
**TAKE KEYS**, **TAKE PADS** ve büyük synth panelini ona çeviren **⤢ OPEN**.

**Üst çubuk.** Solda ad ve tempo; sağda üç menü ve üç düğme. **PLAY**: gösteri ve tutorial (hangisinin
çalacağı, yazılar ve sarı çerçeve); biri çalarken yanında **■ STOP** düğmesi çıkar. **STAGE**: sahnenin
görünüşü (NEON, FLOW, GEO), kontrolleri gizleme (Tab) ve ikinci ekran. **LAYOUT**: blokları düzenleme
(Arrange the blocks), yüzeye blok ekleme, kayıtlı düzenler, MIDI learn ve Ableton Link. Düğme olarak kalanlar hep
basılanlardır: **SEQ**, **☰** (çekmece) ve **REC**. Açık kalan bir şey (düzenleme, MIDI learn, ikinci ekran)
kapatılabilsin diye menünün yanında düğme olarak görünür.
Synth panelindeki **PIANO** düğmesi piyano klavyesini kaldırır ya da geri getirir.

**Bara kaç vuruş.** Pad'de **REPEAT**'in değeri vuruş sayısıdır: 1/bar, 2/bar, 4/bar, 8/bar, 16/bar, 32/bar.
Bir enstrümanın notalarında aynı listede hazır diziler de vardır (Offbeat, Gallop, Rolling bass, Octaves,
Octave run, Fifth and octave, Bass line, Minor climb): pad'in notasından on altı adımlık bir kalıp çalar.
DRUMS bloğunda seçili sesin adına (**KICK ▾**) tıklamak o davula hazır ritim yazar: bara 1, 2, 4, 8, 16
vuruş, offbeat, 2 ve 4. LATCH ile kilitlenen nota, pad başka hedefe geçince çalmaya devam eder; hedefin
üstünde bir nokta durur ve dişlideki "Stop every latched note" hepsini susturur.

**DRUMS'ta sesler.** Bloktaki on altı hücre çalmaz; davulu pad'ler çalar. Bir hücreye tıklamak o sesi seçer
(adımları gösterilir), yanındaki nokta sesi kapatır ya da açar: kapalı ses desende durur ama duyulmaz, pad'den
basınca da çıkmaz. Kayıt (REC) yalnızca büyük sequencer'dadır.

**Hazır yürüyüşler ve kayıtlı anlar.** Pad'in davul yüzündeki **GROOVE** düğmesi, ekrandaki desene bütün bir davul
yürüyüşü yazar: hazır olanlar (House, Techno, Psy, Breakbeat, Boom bap, Half time, Dembow, Hand drums, Four on
the floor) ya da senin "Keep this pattern as a groove of mine…" ile kaydettiklerin. Aynı menü sequencer'ın
DRUMS sayfasında da durur. **PATTERN A B C D** davulun dört deseni arasında geçer (sequencer'ın DRUMS sayfası). GROOVE düğmesi seçili yürüyüşün
adını yazar; adımlar elle değişince adın sonuna yıldız gelir, "×2" ve "÷2" iki kat hızlı ya da yavaş çaldığını söyler.
Pad bir enstrümanı çalarken **1 2 3 4** o enstrümanın kayıtlı anlarıdır: tutulan notalar, REPEAT, dizi, GATE,
kök nota ve gam. Boş yere basmak o anı kaydeder, dolu yere basmak ona geçer; **KEEP** menüsü üstüne yazar ya da
boşaltır.

**Yürüyüş klasörleri.** GROOVE menüsü türlere göre klasörlüdür: House, Techno, Psy, Breaks, Hip hop, Latin,
Hand drums (Ethnic kit), Basics; her klasörde üç dört çeşit vardır. Açıklama satırının sağındaki **◀ 2/4 ▶**,
desendeki yürüyüşün geldiği klasörde bir öncekine ve sonrakine geçer: aynı türün içinde yürürsün. "Keep this
pattern in a folder of mine…" klasör ve ad sorar; yeni bir klasör adı yeni klasör açar. Kendi klasörlerin
menüde "(yours)" diye durur, ◀ ▶ onlarda da çalışır; içinden tek yürüyüş ya da bütün klasör silinebilir.

**Tek enstrüman bloğu.** Soldaki enstrüman bloğu pad'i izler: pad bir synth'e geçince blok o synth'i gösterir,
davula geçince aynı yerde davulu (kit, sesler, adımlar) gösterir. Ayrı bir DRUMS bloğu açıksa pad davula
geçtiğinde kapanır; **LAYOUT** menüsünden yine açılabilir. Davul görünümündeki **SYNTH ▸** synth paneline döner.

**Kit dengesi.** Bir kitin sesleri tepe değerine göre değil, kulağın tarttığı yüksekliğe göre (K ağırlıklı, en
yüksek 0,1 saniye) dengelenir: bir sesin karakteri değişince yeri oynamaz, sürülmüş bir snare temizinden yüksek
çıkmaz. Kick ve baslar önde, snare'ler onların altında, clap ve tomlar ardından, hi-hat ve shaker en geride durur;
hiçbir ses tam ölçeği aşmaz. `Puls --drum-levels` her kitin on altı sesini ölçüp yazar. Arpejörün hızlarına 1/2
ve 1/1 eklendi.

**Gerçek kit.** DRUMS'taki **KIT** menüsünün altında kayıtlı seslerden davul kiti olanlar (adı "kit" ya da
"drum" içerenler) listelenir. Biri seçilince davul makinesinin vuruşları o kite nota olarak gider: pad'ler, adımlar,
yürüyüşler, REPEAT ve ses aç/kapat aynı kalır, ses eklentideki örneklerden gelir. Kit için "DRUM KIT" adında
bir enstrüman açılır ve davulun gittiği out'a bağlanır; yerleşik bir kit seçince o enstrüman kalkar. Çoğu kit
standart davul notalarına dizilidir; fabrika kütüphanesinin Epic Drums kitleri için ayrı harita vardır.
Eklentiyle çalan her enstrümanın panelinde **LEVEL − +** vardır; eklenti çalarken synth'in kendi ses düğmeleri
soluk ve kapalıdır (arpejör, LATCH ve OCTAVE çalışır). Pad'de **KEY** ve **SCALE** kendi düğmeleridir.

## Testler

Tek komut hepsini çalıştırır; hiçbiri performansçının verisine dokunmaz (hepsi `Puls-Deneme` klasörünü kullanır)
ve dışarı ses vermez:

```bash
scripts/test.sh
```

```bash
scripts/test.sh quick
```

| Takım | Ne dener | Nasıl çalışır |
|---|---|---|
| Kendi testi | Ses motoru, analiz, senkron, synth, efektler, betikler; sequencer kanalları (kendi boyu, kendi anahtarı, çalınan enstrümanın şeridine kayıt), giriş döngüsü (örneği örneğine geri çalma, tempo, bindirme); yürüyüş kütüphanesi ve tablolar, kit dengesi, her sesin adına benzemesi (parlaklık ve uzunluk), her yürüyüşün ölçülen sesi, oturum dosyası uyumu, anahtar çarkı, Claude yanıtlarının okunması, farenin aritmetiği, örnekleyicilerin birlikte açılması | `Puls --selftest` |
| Duman testi | Uygulamanın tamamı açılır, bir setin ilk hareketleri yapılır (ses yükle, pad'i çevir, yürüyüş seç, çekmece, sequencer) ve hâlâ ayakta mı diye bakılır | `Puls --smoke --mute` |
| Kayıtlar | Yerleşik gösteri ve öğretici çevrimdışı çalınır; ses, son kabul edilenle örnek örnek aynı olmalıdır (`Tests/renders.sha256`) | `Puls --render-show` |
| Sahne | Üç sahne ekran dışında çizilir; her biri çıkmalı ve birbirinden farklı olmalıdır | `Puls --shots` |
| Araçlar | Komut satırı araçlarının her biri küçük bir işte bir kez: demo parça yazma ve analiz, atak bulma, kit ölçümü, eklenti paketi okuma, kod dosyası çalma, Link, ve Claude'a sahte bir programla sorma | `Puls --analyze` vb. |
| Ekran testi | Gerçek pencere: yerleşim, taşma, düğme ve faderler, deck (cue, loop, ızgara), pad'ler ve pad'de farenin anlamı, davul, kayıt, hedef geçişleri, MIDI öğrenme, altı sekme, kod dosyaları, oturumun gidiş dönüşü, enstrümandaki sesin ömrü, ön dinleme, Claude'a sorma (sahte programla), gerçek fare tıklamaları | `Puls --mute --uitest` |
| swift test | Kendi testinin XCTest içinde, hata ayıklama derlemesiyle çalışması | `swift test` |

Sesi bilerek değiştiren bir işten sonra kayıtların parmak izi şu komutla yenilenir:

```bash
scripts/test.sh accept
```

Testlerin kodun ne kadarını çalıştırdığını şu komut ölçer (birkaç dakika sürer, dosya dosya döker):

```bash
scripts/coverage.sh
```

2026-12-17 ölçümü: satırların %79,3'ü, fonksiyonların %72,7'si. Ses motoru %93–100; en az kapsananlar Claude
bağlantısı (ağ ister), komut satırı araçları ve ön dinleme yardımcı süreci.

`quick` ekran testini ve `swift test`i atlar (yaklaşık bir dakika). Ekran testinin adımları sabit süre yerine
beklenen şey olana kadar bekler; bu yüzden yavaş bir derlemede ya da meşgul bir makinede de geçer.

Sesin kendisi de ölçülür: kendi testi kütüphanedeki her yürüyüşü mikserin tamamından iki bar çevrimdışı çalar ve
çıkan sesin tepesine, kulağın tarttığı yüksekliğe (LKFS) ve enerjinin bas, orta ve tiz arasındaki paylaşımına
bakar: hiçbiri kırpılmamalı, yürüyüşler birbirinden 6,5 dB'den fazla ayrılmamalı, zillerin payı duyulur olmalı.
`PULS_GROOVES=1 Puls --selftest` tabloyu yazar; `Puls --drum-levels` her kitin on altı sesini ölçer.

Ekran testinin her adımı, ses motorunun bir önceki adımdan beri ilerlemiş olmasını bekler ve sonunda kaç adımda
ne kadar beklediğini yazar. Çalma düğmeleri, hedef sırası ve oktav gerçek fare olayıyla tıklanır; pad ve şerit
SwiftUI hareketiyle çalıştığı için süreç içinden üretilen fare olayına yanıt vermez, onlar tetikleyicileri
üzerinden basılır ve sonuç ayrı bir satırda bildirilir.

**Çekmece.** Üst çubuktaki **☰** sekmeleri (LIBRARY, STAGE, CODE, ROUTING, MIDI, SETTINGS) yüzeyden alıp
sağ kenarda bir çekmeceye koyar. Kapalıyken bütün yüzey deck'lere, enstrümanlara ve pad'lere kalır;
açıkken bloklar soluna sığar. Bir sekme istendiğinde (ör. LEARN) kendiliğinden açılır; **DOCK** sekmeleri
yeniden blok yapar.

### Davul kitleri

DRUMS yüzündeki **KIT** menüsü on altı sesi birden değiştirir: Classic, Deep, Hard, Minimal, Bright,
Metallic, Ethnic. **Ethnic** SNARE'i ve ortadaki altı pad'i el davullarına çevirir (hepsi uygulamanın kendi
ürettiği seslerdir, kayıt değildir): SNARE yumuşak bir bendir vuruşu, SNARE 2 çerçeve davulu, PERC darbukanın "tek"i, TOM 1 "düm"ü, TOM 2
el davulunun açık tonu, RIM kuru "ka", SHAKER zil; kick ve ziller olduğu gibi kalır.
Tek pad için karakter adı **Hand**'dir. Tek bir sesi değiştirmek için pad'e sağ tıkla (ya da SEQ yüzünde ses adına bas) ve
karakterini seç: Classic, Deep, Bright, Hard, Short, Metallic, Hand. Her karakter pad'in düz sesiyle aynı
düzeye getirilir, yani kit değiştirmek dengeyi bozmaz. Kendi yüklediğin sesler yerinde kalır.
Script'ten: `drums.kit('Hard')`, `drums.sound('hat', 'Metallic')`.

## Kitaplık

**KLASÖR EKLE** ile müzik klasörünü ekle. Parçaların temposu ve key'i arka planda bulunur (bir deck
çalarken bekler) ve bir kez bulunduktan sonra saklanır. Bir satıra çift tık boş deck'e yükler; A ve B
düğmeleri deck'i seçer; satırı deck'in üstüne de sürükleyebilirsin.

Her satırda tonun rengi ve adı (8A = Am; aynı ve komşu renkler uyumlu karışır), parçanın hot cue'ları
kendi renkleriyle ve ızgarası elle düzeltildiyse sarı bir çizgi görünür. Bir deck çalarken uyumlu
tondaki parçaların başında yeşil nokta olur, yakın tempolu parçaların BPM'i yeşil yazar.

## Vuruş ızgarasını düzeltmek

Analiz vuruşları yanlış yere koyduysa deck'teki **FIX GRID**'e bas. Dalga formunu sürüklemek
artık parçayı değil çizgileri kaydırır ve her vuruş numarasını gösterir (sarı 1 ölçü başı).
**1 HERE** iğnenin durduğu yeri ölçü başı yapar, **◀1 / 1▶** ölçü başını bir vuruş kaydırır,
**BPM − / +** tempoyu 0,01 adımla düzeltir (iğnenin altındaki vuruş yerinde kalır), **RESET** analize
döner. Düzeltme parçayla birlikte saklanır.

## Blokları taşımak, boyutlandırmak ve görünümler

Ekran, satır ve sütunlara bölünmüş bloklardan oluşur (deck'ler, mixer, iki efekt paneli, synth, pad'ler,
enstrüman girişi, sekmeler, dizi). Her blok her yere gidebilir ve boyutu değişebilir:

- **Boyut:** iki blok arasındaki çizgiyi (ortasında küçük bir çubuk durur) sürükle; iki yan birlikte büyür
  ve küçülür. Çizgi, bir bloğu kullanılamayacak kadar küçültmeden durur. Dar yere düşen blok küçülerek çizilir.
- **Taşıma:** bloğun sol üst köşesindeki altı noktadan tutup sürükle. Başka bir bloğun soluna, sağına,
  üstüne ya da altına bırakınca oraya yerleşir; ortasına bırakınca ikisi yer değiştirir; ekranın en
  kenarına bırakınca boydan boya bir satır ya da sütun olur. Sürüklerken bloğun düşeceği yer sarı görünür.
- **Menü:** aynı noktalara tıklayınca bloğun menüsü açılır: **Büyüt** (blok tüm alanı kaplar; üst çubuktaki
  **↙ ALL BLOCKS** geri getirir), **Kapat**, **Varsayılan düzene dön**.
- **LAYOUT menüsü:** kapatılan bloklar burada adlarıyla durur; birini seçmek onu geri getirir.
- **Dizi:** SEQ'ye basınca alt satırın yerine açılır, kapatınca alt satır geri gelir. Diziyi başka bir yere
  taşırsan alt satır kendiliğinden yerine döner ve ikisi birlikte durur.
- **VIEW:** kurduğun düzeni (yerler ve boyutlar) bir adla saklar, sonra tek tıkla geri getirir. Eski
  sürümde kaydedilmiş görünümler de açılır.

Düzen uygulama kapanıp açılınca korunur. Plan: `docs/plan-bloklar-enstrumanlar-outlar.md` (bu, A1 aşamasıdır).

## Out'lar, enstrümanlar, girişler ve yönlendirme

Ses üç adımda akar: **kaynak → out → MASTER.** Nota çalan şeyler için başta bir adım daha var:
**kontrolcü → enstrüman → out → MASTER.**

- **Out** bir mikser kanalıdır: GAIN, EQ, FILTER, FX gönderimleri, kulaklık, **S** (solo), fader ve crossfader
  tarafı. **S** basılı out'lar varken master'a yalnız onlar gider (efektleriyle); kulaklıkta ön dinleme sürer.
  Birden çok out solo olabilir; solo oturumla saklanmaz.
  İlk beşi hep vardır (A, B, SYNTH, PAD, INPUT). Mikserin başlığındaki **+ OUT** yenisini ekler (en çok 12).
  Eklenen bir out'un adına tıklayınca ona neyin çaldığı görünür; oradan yeniden adlandırılır ya da silinir.
  Yedi kanala kadar yan yana sığar; fazlası ▲ ▼ ile sayfa sayfa gösterilir.
- **Enstrüman** notayla çalınan şeydir: kendi ayarlarıyla bir Puls synth, ya da onun yerine çalan bir eklenti
  (o zaman synth'in kendisi ses üretmez, yük de getirmez). İlki hep vardır (SYNTH); **+ INSTRUMENT** yenisini
  ekler (en çok 8). İkinci synth'in düğmeleri `synth2.*`, üçüncününki `synth3.*` adını alır. Dört nota tutan
  bir synth gerçek zamanın yaklaşık %0,4'ü kadar işlemci harcar.
- **Giriş** dışarıdan ses alır: ses kartının ilk sekiz girişi okunur. İlk giriş hep vardır (INPUT);
  **+ INPUT** yenisini ekler (en çok 4): bir kanalda mikrofon, öbüründe gitar. Her giriş hangi kart girişini
  dinlediğini (IN 1, IN 2…), türünü (gitar / bas, vokal, hat) ve out'unu seçer. OPEN INPUT hepsini birlikte açar.
- **Davul kiti** de bir kaynaktır (DRUMS) ve out'unu seçer.
- **ROUTING** sekmesi hepsini tek listede gösterir: enstrümanlar (ne ile çaldığı, hangi out'a gittiği, **KEYS**),
  girişler, öbür kaynaklar (DECK A, DECK B, DRUMS) ve out'lar (her birinin efekt eklentisi, MASTER dahil).
  Aynı out'a gönderilen kaynaklar orada toplanır. Silinen bir out'a gidenler varsayılan yerine döner.

### Bloklar

Ana SYNTH bloğu ve ana INPUT bloğu başlığındaki "1 / 2 ▾" menüsüyle herhangi bir enstrümana ya da girişe
döner; yeni bir enstrüman eklemek yer istemez. İkisini aynı anda görmek için üst çubuktaki **LAYOUT** menüsü her
enstrüman için ayrı bir synth paneli ya da yalnız klavyeden oluşan bir **Keyboard** bloğu, her giriş için ayrı
bir panel açar. Yeni blok kendi türünden bir bloğun yanına, boyutuna uygun bir payla yerleşir.

**KEYS HERE / TAKE KEYS**: bilgisayar klavyesi ve MIDI notaları tek bir enstrümanı çalar. Bir enstrümanın
ekran klavyesine basmak ya da başlığındaki TAKE KEYS'e tıklamak tuşları ona verir.

**Out'u bloktan seçmek:** her synth, klavye ve giriş bloğunun başlığında, pad'lerin DRUMS yüzünde de
**→ OUT ▾** düğmesi var: sesi başka bir mikser kanalına gönderir ya da yeni bir out açıp oraya bağlar.
ROUTING sekmesi aynı şeyi tek listede gösterir.

**İki klavye yan yana:** **LAYOUT → New instrument with its own keyboard block** yeni bir enstrümanı
klavyesiyle açar; klavye blokları birbirinin yanına dizilir.

**Düzenleme:** **LAYOUT → Arrange the blocks** açıkken (üst çubukta **✓ DONE** görünür) her blok her yerinden tutulur: başka bir bloğun kenarına
bırakınca oraya yerleşir, ortasına bırakınca ikisi yer değiştirir, pencerenin kenarına bırakınca boydan
boya olur. Bloğa tıklamak menüsünü açar (büyüt, kapat). Bitince DONE.

### Pad'ler bir kontrolcü

Pad'lerin **NOTES** yüzü onları seçtiğin enstrümanın klavyesi yapar: sol alttaki pad kök notadır, on altı pad
seçtiğin gamı tırmanır (Chromatic, Major, Minor, iki pentatonik, Dorian, Harmonic minor), yani her pad
tondadır; kök notalar beyazdır. LEARN ile bağlanmış donanım pad'leri de aynı notaları çalar. DRUMS yüzü davul
kitini çalar.

**LAYOUT → New keypad** ana pad'lerin yanına ayrı bir keypad bloğu ekler (en çok 4): on altı pad, kendi
enstrümanı, kökü ve gamıyla. Biri basta, biri akorlarda durabilir. Pad'e basılı tutunca nota sürer,
kaydırınca öbür pad'e geçer.

### Dizide izler

Dizide her enstrümanın kendi izi vardır ve hepsi birlikte duyulur. Bir enstrümanın sayfası açıldığında izi
yoksa açılır. Elle çaldığın, o an çaldığın enstrümanın izine kaydedilir; böylece dizi bir synth'te bas
çalarken sen başka birini elle çalarsın. Bir enstrüman silinince izi de gider.

### Kod dosyalarında

`inst('BASS')` o adda bir enstrüman verir (yoksa ekler); `bass.note`, `bass.seq`, `bass.patch`,
`bass.set('cutoff', 0.4)`, `bass.to('LOW')` (o adda out yoksa ekler ve oraya gönderir).
`out('LOW').set('fader', 0.8)`, `out('LOW').take('drums')`. `synth` hâlâ ilk enstrümandır; eski dosyalar
olduğu gibi çalışır. Claude'a enstrümanlar, out'lar ve dizinin izleri de bildirilir.

Öğreticiler için: `desk.keys(inst('LEAD'))` o enstrümanın klavye bloğunu yüzeye koyar, `desk.keypad()` bir
keypad ekler, `desk.arrange(true)` blok düzenlemeyi açar (bunlar EXPLAIN açıkken çalışır); `desk.undo()` dosyanın o
çalışmada eklediği enstrümanları, out'ları ve blokları geri alır. `seq.page('all')`, `seq.page('drums')` ya da
`seq.page('BASS')` sequencer'ı o sayfaya çevirir (pad'ler de oraya geçer); `seq.pattern('B')` bütün izleri B'ye geçirir.

## Görünümler

**SETTINGS → LOOK** yüzeyin görünümünü değiştirir; seçim hatırlanır. Kontrollerin yeri hepsinde aynıdır.

| Görünüm | Ne |
|---|---|
| GLASS | Yukarıdan aydınlatılmış koyu cam; sahne arkadan bulanık görünür |
| FLAT | Mat ve sade: bulanıklık, parlama ve gölge yok |
| NEON | Siyah üstünde ışıklı çizgiler; düğmeler açılana kadar yalnızca çerçeve |
| WARM | Donanım masası gibi: sıcak gri metal, krem yazı, yumuşak renkler |
| MONO | Tek renk: kehribar bir terminal |

Pencere öndeyken, gösteri çalarken beşinde de işlemci yükü aynı aralıkta ölçüldü (%27-33).

## LEARN: MIDI ve klavye tuşları

Üst çubuktaki **LEARN** (MIDI sekmesinde de var) bir kontrolü bir MIDI düğmesine ya da bilgisayar klavyesinin
bir tuşuna bağlar: LEARN'e bas, ekranda kontrole tıkla, sonra MIDI kontrolünü oynat ya da bir tuşa bas. Esc
öğrenmeden çıkar. Bağlanan tuş bir düğmeye basar; bir knob ya da fader'a bağlıysa basılıyken onu sonuna
kadar açar, bırakınca eski yerine döndürür. Bağlı tuş, o tuşun önceki işinin (nota, kısayol) yerine geçer.
Bağlı tuşlar MIDI sekmesinde görünür; üstüne tıklayınca bağlantı kalkar.

## Eklentiler (Audio Unit ve VST3)

### Mac'te hazır duran örneklenmiş sesler (keman, piyano, yaylılar...)

Hiçbir şey indirmeden: her enstrümanın blok başlığındaki **♪ … ▾** menüsü (ve ROUTING'deki eklenti menüsü)
**Sampled sounds on this Mac** başlığı altında macOS ile gelen ses bankasının 128 çalgısını sunar: Violin,
Cello, String Ensemble, Grand Piano, Flute, Sitar ve ötekiler; en çok aranılanlar üstte, tamamı
**All 128 sounds** altında aileler hâlinde. GarageBand kuruluysa onun çalgılarından Apple'ın örnekleyicisinin
çalabildikleri de **GarageBand instruments** altında görünür (yaylı grubu, nefesliler, baslar; piyanoları
bu yolla açılmıyor). Seçtiğin ses o enstrümanın synth'inin yerine çalar: klavye, pad'ler, arpej, dizi ve
dosyalar notalarını ona gönderir. **Puls synth** seçeneği synth'i geri getirir. Seçim oturumla saklanır.
Kod dosyasından: `inst('VIOLIN').sound('violin')`, `sound('strings')`, `sound('piano')`, `sound('synth')`.
Bunlar gerçek kayıtlardır ama stüdyo kütüphanesi kalitesinde değildir; daha iyisi için bir enstrüman
eklentisi (VST3 / Audio Unit) kurup ROUTING'den seçersin.

### Kayıtlı sesler (bir eklenti ve içinde kurduğun her şey, bir ad altında)

Kontakt gibi bir eklentide çalgıyı kendi penceresinden (ROUTING'deki **WIN**) yüklersin. Sonra aynı
**♪ … ▾** menüsünde **Save this sound…** ile o hâli bir adla saklarsın: eklenti, içine yüklenen çalgı ve
ayarları. Kayıtlı ses menünün en üstünde **Your saved sounds** altında görünür; tek tıkla herhangi bir
enstrümana gelir, kod dosyasından da adıyla çağrılır: `inst('VIOLIN').sound('Solo Violin')`. Dosyaları
uygulamanın veri klasöründeki `Sounds` klasöründedir. Bir efekt eklentisi de aynı yolla saklanır ve bir out'a ya da
master'a takılır; kod dosyasından: `mixer.insert('master', 'Master Compressor')`.

Bu Mac'te kurulu olan: **Kontakt 8 Player** (Native Instruments, ücretsiz) ve içinde **Spitfire Symphony
Orchestra: Discover** (ücretsiz; solo keman, yaylı grupları, nefesliler, piyano, arp, vurmalılar).
`Solo Violin` adıyla kayıtlı ses bunun solo kemanıdır. Komplete Start paketinden (ücretsiz) **Jacob Collier Audience Choir** de kurulu: `Choir Aa`, `Choir Ee`,
`Choir Oo` ve `Choir Mm` adlarıyla dört kayıtlı ses, aynı koronun dört hecesidir (Kontakt penceresindeki
hece alanında noktayı sürükleyerek aralarında kayılır). Örneklenmiş bir eklenti yüklüyken
`--render-show` / `--render-file` parçayı gerçek zamanında çalar (örnekler diskten okunarak çalındığı için).

**ROUTING** sekmesi bu Mac'te kurulu Audio Unit'leri (macOS'in kendi efekt ve enstrümanları dahil) ve
VST3 eklentilerini listeler. En üstteki **INSTRUMENT** satırına bir eklenti seçersen klavye, arpej ve dizi
Puls'un kendi synth'i yerine onu çalar. Altındaki satırlar her kanalın ve master'ın sesinin geçeceği efekt
eklentisidir (kanalın EQ'sundan ve FX ünitelerinden önce). **WINDOW** eklentinin kendi ayar ekranını açar;
kendi ekranı olmayan bir VST3 için düğmeleri sade kaydırıcılar olarak gösterilir. Seçimler ve eklentilerin
ayarları oturumla birlikte saklanır.

VST3 eklentileri `/Library/Audio/Plug-Ins/VST3` ve `~/Library/Audio/Plug-Ins/VST3` klasörlerinde aranır
(`PULS_VST3` ortam değişkeni bir klasör daha ekler). Her eklenti paketine ayrı bir yardımcı süreçte
bakılır; bakılırken çöken ya da 20 saniyede yanıt vermeyen bir eklenti Puls'u kapatamaz, yalnızca
"Açılamayan" diye adı yazılır. Bulunanlar paket değişene kadar hatırlanır; **RESCAN** hepsine
yeniden bakar. Seçilen eklentinin kendisi Puls'un içinde çalışır.

VST3 tarafı Steinberg'in VST3 SDK'sıyla (3.8.1, MIT lisansı, `Vendor/vst3`) yazıldı; köprü
`Sources/CVST3` altındadır. Testler `Tests/vst3` altındaki üç küçük eklentiyi kullanır:

```bash
/Users/vedataydinugur/Developer/puls/scripts/build-vst3-fixture.sh
```

Bu betik onları `build/vst3` altına kurar; kurulu değillerse VST3 testleri atlanır.

## SYNC ve KEY

**SYNC** bir deck'in temposunu ve vuruşunu diğer deck'e uydurur. Hangi deck'te açık olduğu ve hangisinin
önce çaldırıldığı fark etmez: ikinci parça PLAY'e basıldığı anda öbürünün vuruşuna oturur (henüz
duyulmamış olan deck adım atar, çalmakta olan parça yerinden oynamaz). İki deck farklı tempoda çalarken
hiçbirinde SYNC açık değilse vuruşlar birbirinin üstünden kayar; o zaman iki deck'in başlığında turuncu
bir uyarı çıkar ve SYNC düğmeleri turuncu çerçeve alır. İki demo parça bilerek farklı tempodadır
(124 ve 126 BPM), SYNC'i denemek için.

**KEY** (key lock) tempo değişirken perdeyi korur. Bunu parçayı kısa dilimler hâlinde yeniden dizerek
yapar; dilimlerin yeri 12 ms'ye kadar oynayabildiği için kick'ler eskiden öbür deck'in kick'inden hafif
ayrı düşüyordu. Artık parçadaki vuruş başlangıçları (kick, snare, hi-hat) ve ızgaranın vuruşları
bulunur, vuruşu taşıyan dilim tam deck'in saydığı yerden başlar: sapma 0,1 ms'nin altındadır ve her
vuruş tam bir kez duyulur.

## Dalga formunun renkleri

Dalga formu üst üste üç şekilden oluşur: kırmızı bas, yeşil orta frekanslar, mavi tizler. Her şeklin
yüksekliği o bandın o andaki miktarıdır (parçanın kendi olağan düzeyine göre), yani bir break kırmızının
çekildiği, bir yükseliş mavinin büyüdüğü yerdir. Alttaki genel bakış şeridi aynı üç şekli ve aynı renkleri
kullanır; parçanın neresinde bas olduğu bir bakışta görülür. Çalınmış kısım kararır.

## Kısa notlar

- **V** tuşu ve STAGE sekmesindeki düğme, kontrollerin arkasındaki görseli açıp kapatır.
- **REPEAT** efekti: açtığın anda son çalınan dilimi yakalar ve kapatana kadar tekrar eder; TIME dilimin
  uzunluğu, AMOUNT ne kadar duyulacağı. Her efektin ne yaptığı, adının üstünde bekleyince yazar.

## Hareketli parçalar nasıl çizilir

Dalga formu, metre, düğme yüzü gibi sık yenilenen her parça bir "ada"dır: arayüzdeki yeri yalnızca bir
yer tutucudur, kendi SwiftUI dünyası pencerenin ayrı bir katmanında (`IslandLayer`) durur. Böylece
saniyede 60 kez yenilenen bir dalga formu arayüzün geri kalanına yerleşim hesabı yaptırmaz. Sürekli
çizilen parçalar (dalga formu, metre, klavye, pad'ler) ayrıca üç ortak yüzeyde toplanır (`Drawn`,
`DrawingBoard`: saniyede 60, 30 ve 10 kare); her birinin kendi SwiftUI dünyası olması, çizimin kendisinden
çok daha pahalıydı. `PULS_FPS=1` saniyedeki dalga formu çizimini ve yerinden oynatılan ada sayısını yazar. Zamanla
yenilenen her `Canvas`, çizim kapanışının içinde `timeline.date`'i okumak zorundadır; okumazsa sistem
çizimi değişmemiş sayar ve görüntü donar. `--uitest` bunu "dalga formu akıyor" satırıyla denetler.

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
