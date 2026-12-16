# Plan: bölmeli yerleşim, çoklu enstrüman, out'lar

2026-12-16. Kararlar (Vedat): yerleşim bölmeli olacak; "out" bir mikser kanalıdır; davul da klavye gibi bir
enstrüman olur, pad'ler ondan ayrılıp enstrümanlara nota gönderen bir "keypad" olur; önce yerleşim yapılır.

## Bugün ne var, neden yetmiyor

Yerleşim:
- Ekranda 9 sabit yer var. Bloklar yalnızca yer değiştirebiliyor ve takas ancak iki blok birbirinin yerine
  sığarsa kabul ediliyor; çoğu takas (deck ile pad, mikser ile synth) reddediliyor.
- Boyutlandırma hiç yok.
- Tutamak görünmüyor: bloğun sol üst köşesinde 150 piksellik görünmez bir alan.
- Sürükleme SwiftUI'ın sürükle-bırak'ıyla yazıldı ve gerçek fareyle hiç doğrulanamadı; düğmelerin üstünde
  duran ada katmanı bırakma hedeflerini kapatıyor olabilir. Yeni yerleşimde sürükleme, düğmelerde olduğu
  gibi AppKit fare olaylarıyla yazılacak; o yol testte sahte fare olaylarıyla denenebiliyor.

Ses:
- Mikserde 5 sabit kanal var (A, B, SYNTH, GİRİŞ, PAD).
- Tek synth var; ayarları tek. İkinci bir synth ya da ikinci bir ayar seti kurulamıyor.
- Tek enstrüman eklentisi yuvası var ve synth'in yerine geçiyor (ikisi birlikte çalamıyor).
- Dizinin nota şeridi yalnızca o tek synth'e gidiyor.
- Pad'ler yalnızca kendi davul seslerini çalıyor; davul ile pad aynı şey.

## Hedef model

Dört kavram, birbirinden ayrı:

| Kavram | Ne | Örnek | Eklenir / silinir |
|---|---|---|---|
| Enstrüman | Notadan ses üretir | Puls synth (her kopya kendi ayarıyla), Davul kiti, VST3 / Audio Unit | evet |
| Giriş | Dışarıdan ses alır | Vokal mikrofonu, gitar, hat girişi | evet |
| Out | Mikser kanalı: GAIN, EQ, FILTER, FX gönderimleri, fader, efekt eklentisi | LEAD, BAS, DAVUL | evet |
| Kontrolcü | Nota gönderir, hedef enstrümanını seçer | Klavye bloğu, Keypad (pad'ler), dizi şeridi, bilgisayar klavyesi, MIDI girişi | evet |
| Blok | Ekrandaki kutu: bir enstrümanın paneli, bir kontrolcü, deck, mikser, FX, sekmeler | SYNTH 2 paneli, KLAVYE 2 | evet |

Zincir: **Kontrolcü → Enstrüman → Out → MASTER**, girişler için **Giriş → Out → MASTER.** Her kontrolcü bloğunun başlığında "hedef enstrüman",
her enstrüman bloğunun başlığında "out" seçimi durur. Deck'ler ve enstrüman girişi de out seçer.

Sınırlar (ses kesilmesin diye yer baştan ayrılır): en çok 8 enstrüman, 12 out.

## Aşamalar

Her aşama tek başına biter, kaydedilir, uygulama arada hep çalışır. Her aşamanın sonunda öz test ve ekran
testi geçer; A1-A3 boyunca gösterinin sesi bir öncekiyle bit bit aynı kalır (ses yolunun bozulmadığının
kanıtı).

### A1. Bölmeli yerleşim (bugünkü 9 blokla)

Durum (2026-12-16): yapıldı (606f713). Gerçek fareyle deneme bekliyor.

- Ekran satır ve sütunlara bölünen bir ağaç olur. İki blok arasındaki çizgi sürüklenince iki yan birlikte
  boyut değiştirir.
- Her blok her yere gidebilir: bloğu başlığındaki görünür tutamaktan tutup bir hedefin soluna, sağına,
  üstüne ya da altına bırakınca oraya yerleşir; ortasına bırakınca ikisi yer değiştirir. Sürüklerken
  bırakılacak yer sarı gösterilir.
- "Sığmıyor" reddi kalkar. Dar yere konan blok önce içeriğini sıkıştırır, yetmezse küçülerek çizilir;
  çizgiler bir bloğu kullanılamayacak kadar daraltmaz.
- Her bloğun başlığında küçük bir menü: kapat, büyüt (tam ekran / geri), varsayılan boyut. Üst çubukta
  "+ BLOK" kapatılan bloğu geri getirir.
- GÖRÜNÜM menüsü ağacı (yerler ve boyutlar) saklar; eski kayıtlı görünümler yeni biçime çevrilir.
- Dizi ekranı da bir blok olur (bugün alt satırın tamamını zorla kaplıyor).
- Bitti sayılır: ekran testi sahte fareyle çizgi sürükler, bloğu dört kenara ve ortaya bırakır, her
  yerleşimde hiçbir düğmenin başka bir düğmeyle üst üste binmediğini ve her düğmenin hâlâ tutulabildiğini
  ölçer. Gerçek fareyle de denerim (ekran kontrolüyle).

### A2. Ses çekirdeği: enstrüman ve out listeleri

Durum (2026-12-16): yapıldı, bir eksikle. Out'lar ve enstrümanlar listedir, her kaynak out'unu seçer,
eski oturumlar açılır, gösterinin sesi öncekiyle bit bit aynıdır. Eksik: girişler hâlâ tektir (aşağıdaki
"girişler de kaynaktır" maddesi); o, ses kartı girişlerinin ayrı ayrı okunmasını gerektiriyor ve A3'ün
başında yapılacak.

- Mikser kanalları sabit 5 yerine bir liste olur; kanal eklenir, silinir, adlandırılır. Mikser bloğu
  kanalları yan yana gösterir, sığmazsa kaydırır.
- Enstrümanlar bir liste olur: Puls synth kopyaları ve eklentiler (VST3 / Audio Unit) yan yana çalar;
  eklenti artık synth'in yerine geçmez. Her enstrüman bir out seçer.
- Girişler de kaynaktır (2026-12-16 isteği): ENSTRÜMAN GİRİŞİ tek değil, eklenip silinen bir listedir.
  Her giriş ses kartının bir girişini, bir türü (gitar / bas, vokal, hat) ve bir out'u seçer; böylece
  vokal bir kanala, gitar başka bir kanala gider, her biri kendi EQ ve efektleriyle. A3'te her giriş
  kendi bloğunu alır.
- İlk synth bugünkü adlarını korur (`synth.cutoff` gibi): eski oturumlar, MIDI eşlemeleri ve kod dosyaları
  olduğu gibi çalışır. Sonrakiler `synth2.*`, `synth3.*` olur.
- Bu aşamada ekranda yeni bir şey azdır (mikserde kanal ekle/sil, EKLENTİ sekmesinde enstrüman listesi);
  iş çoğunlukla motorda.
- Risk: her ek synth işlemci yükü getirir; yük ölçülüp yazılır.

### A3. Çoklu bloklar ve hedef seçimi

- "+ BLOK" ile istediğin kadar SYNTH paneli, KLAVYE ve eklenti bloğu eklenir; her biri başlığından hangi
  enstrümana bağlı olduğunu (ya da hangisini gösterdiğini) seçer.
- Bilgisayar klavyesi ve MIDI girişi, o anda seçili (son tıklanan) klavye bloğunun enstrümanına gider;
  hangisinin seçili olduğu belli görünür.
- Enstrüman bloğunun başlığında out seçimi. Arpej her klavyeye ayrı.

### A4. Davul bir enstrüman, pad'ler bir keypad

- Davul kiti (16 ses, kit ve ses karakteri seçimi) enstrüman listesine girer, kendi out'unu seçer.
- Pad'ler nota gönderen bir kontrolcü olur: hedefi varsayılan olarak davul kitidir, ama herhangi bir
  enstrüman seçilebilir; o zaman 16 pad o enstrümanın notalarını çalar (gam ve başlangıç notası seçilir).
- Birden fazla keypad bloğu eklenebilir (biri davulda, biri bas synth'inde).
- FX ve SAHNE pad yüzleri bugünkü gibi kalır (nota göndermezler).

### A5. Dizi: şerit başına enstrüman

- Dizide her nota şeridi bir enstrüman seçer; şerit eklenir, silinir. Davul şeritleri davul enstrümanına
  bağlıdır. Böylece dizi bir synth'i çalarken sen başka bir synth'i ya da eklentiyi elle çalabilirsin.
- Canlı kayıt, seçili kontrolcünün çaldığını o kontrolcünün enstrümanının şeridine yazar.

### A6. Kod dosyaları, öğretici, oturum, belgeler

- Kod dosyalarına enstrüman ve out adları gelir (`inst("bas").set(...)`, `out("davul").fader(...)`);
  eski `synth.*`, `drums.*` çağrıları ilk synth'e ve davul kitine gider.
- Claude'un ÖNER ve YAZDIR yönergeleri yeni adları öğrenir.
- Öğretici ve gösteri yeni yapıyı anlatacak şekilde güncellenir.
- Eski oturum dosyası açılınca yeni yapıya çevrilir (bir yedeği saklanır).
- README.

## Sıra ve neden

A1 önce: bugün en çok rahatsız eden şey bu, ve A3'te eklenecek ikinci klavye ile eklenti bloklarının
oturacağı zemin bu. A2 ondan sonra, çünkü A3-A5'in hepsi enstrüman ve out listelerine dayanıyor. A4 ile A5
birbirinden bağımsız; hangisi önce istenirse o yapılır.

## Doğrulayamayacaklarım

Seslerin kulağa nasıl geldiği, gerçek bir MIDI klavyeyle iki enstrümanı ayrı ayrı çalmak ve üçüncü taraf
eklentiler (bu Mac'te kurulu VST3 yok). Bunlar için senin denemen gerekir.

## Gece çalışması (2026-12-16, Vedat uyurken)

İstek: "A3'e geç, eksikleri de hallet, cam dışında başka temalar da yaz, sabaha kadar her şeyi hallet."
Soru soramadığım için aldığım kararlar burada; sabah değiştirilebilir.

- Girişler: ses kartının ilk 8 girişi okunur; en çok 4 giriş şeridi eklenir, her biri bir giriş kanalı,
  bir tür (gitar / bas, vokal, hat) ve bir out seçer. INPUT'u açmak hepsini birlikte açar.
- Bloklar: SYNTH paneli, KEYS (yalnız klavye) ve INPUT blokları enstrüman ve giriş başına eklenebilir;
  "+ BLOCK" menüsünden gelir. Bir SYNTH ya da KEYS bloğuna tıklamak bilgisayar klavyesini ve MIDI'yi ona verir.
- Pad'ler: tek keypad bloğu kalır, hedefini seçer (davul kiti ya da bir enstrüman; enstrümanda gam ve kök).
  Birden fazla keypad bloğu bu gece yapılmadıysa aşağıda yazar.
- Dizi: nota şeritleri birden fazladır, her şerit bir enstrüman seçer.
- Temalar: GLASS'a ek görünümler SETTINGS sekmesinden seçilir.

### Sabah durumu (2026-12-16)

Yapılan: A3 (çoklu giriş; her enstrüman ve giriş için blok; ana bloklarda sayfa), A4 (pad'lerin NOTES yüzü),
A5 (dizide dört şerit, her biri bir enstrüman), A6 (kod dosyalarında `inst()` ve `out()`, Claude'a bildirim,
öğreticide ROUTING), beş görünüm (GLASS, FLAT, NEON, WARM, MONO), eklentili enstrümanda boşa giden yükün
kaldırılması. Gösterinin ve öğreticinin sesi baştan sona bit bit aynı kaldı.

Yolda bulunup düzeltilen hatalar: yüzey yeniden çizilince kontrollerin ekrandaki yer bilgisinin silinmesi;
büyük bir çizimin (dizi ızgarası) küçük gösterildiğinde sağının ve altının kırpılması (küçük pencerede de
oluyordu); ekran klavyesinin test edilemeyen bir yoldan fare alması.

Yapılmayan: birden fazla keypad bloğu (tek pad bloğu var, yüzü ve hedefi seçilir); ana blokların hangi
sayfada olduğunun oturumla saklanması; öğreticide yeni özelliklerin tek tek gösterilmesi (yalnız ROUTING
sekmesi anılıyor); gerçek fareyle ve kulakla deneme.

Ölçüm notu: deneme penceresi bayrak sırasına göre öne gelir ya da arkada kalır; arkadaki pencere daha az
çizer ve yükü yarıya yakın düşük görünür. Karşılaştırmalar aynı bayrak sırasıyla yapılmalı.

### Ek (2026-12-16, sabah): kalan eksikler

Kapatıldı: ayrı keypad blokları (en çok 4, her biri kendi enstrümanı, kökü ve gamıyla); ana SYNTH ve INPUT
bloklarının sayfası oturumla saklanıyor; davul aileleri, synth ekranı, dalga formu, LINK ve Claude düğmeleri
görünümün renklerini izliyor (MONO'da tek renk, parlaklıkla ayrılır); öğretici blok taşımayı, NOTES yüzünü ve
dizi şeritlerini altyazıyla anıyor (sesi değişmedi).

Hâlâ açık: gerçek bir üçüncü taraf VST3 ile deneme (bu Mac'te kurulu yok), gerçek fare ve kulakla deneme,
depo yedeği (uzak sunucu yok).
