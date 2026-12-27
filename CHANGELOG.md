# Changelog

Edgelark'ın dikkate değer tüm değişiklikleri burada tutulur.

Biçim [Keep a Changelog](https://keepachangelog.com/tr/1.1.0/), sürümleme
[Semantic Versioning](https://semver.org/lang/tr/). `Scripts/release.sh` yeni sürümü
çıkarırken `[Unreleased]` altındakileri `[<sürüm>] - <tarih>` başlığına taşır ve
bu bölüm Sparkle appcast'ine sürüm notu olarak gömülür — kullanıcıya görünen metindir.

## [Unreleased]

### Changed
- Uygulamanın adı Perch'ten Edgelark'a değişti.
- Kaynak kod MIT lisansıyla açıldı.
- Arayüzün varsayılan dili İngilizce oldu; macOS Türkçeyse Türkçe açılır.

### Added
- Kenar sistemi: 8 zone, hover durum makinesi, pin, çoklu monitör, notch geometrisi.
- Context Engine: ön plandaki editörden proje çözümleme, git durumu.
- Scratch Notes: proje-scoped markdown notlar, `~/Documents/Edgelark/Notes/`.
- Agent HUD: Claude Code, Codex, Copilot, Cursor limitleri ve oturum durumu.
- Sparkle ile otomatik güncelleme (kullanıcı onaylı, günde bir denetim).
- Polar lisans anahtarı doğrulama iskeleti (Free: Agent HUD + Notlar; Pro: gerisi).
- Global kısayollar (Carbon): ⌥Boşluk komut paleti, ⌃⌥+harf ile modüller.
  Kısayola ikinci kez basmak paneli kapatır. Ayarlar › Kısayollar'dan
  değiştirilir; sistem bir bileşimi vermezse çakışma olarak gösterilir.
- Komut paleti: yazarak ara (harf atlayabilirsin, "pno" → Pano), ↑↓ seç,
  ↩ aç. Modüller zone'ları ve kısayollarıyla, artı uygulama eylemleri.
- Menü çubuğu simgesi canlı: süren oturumun kalan süresi işaretin yanında,
  agent kotası kritikse işaret uyarı rengine döner, menünün başında tek
  satırlık özet. Genel sekmesinden kapatılabilir.
- Bir agent koşarken kenar şeridi canlanıyor: şerit boyunca yavaş bir parlaklık
  gezinir, iş bitince durur. Yüzde göstermez — agent'ın ne kadar süreceği
  bilinmiyor, çubuk uydurma olurdu. Ayarlar › Modüller › Agent'lar altından
  kapatılabilir; Reduce Motion ve Increase Contrast açıkken kendiliğinden düşer.
- Boş paneller ne beklediklerini söylüyor: modül gerçekten izliyorsa canlı
  bir işaret, ne yapılacağını söyleyen tek cümle ve tuş ipucu. "İzliyor"
  iddiası izleyicinin gerçek durumuna bağlı — testlerle kilitli.

### Fixed
- Edgelark sürekli ~%20 CPU yiyordu ve arayüz kasıyordu. Beş ayrı sebep vardı,
  hepsi ölçümle bulundu:
  - Sağlayıcı yoklaması (Claude Code, Codex, Copilot, Cursor) **ana iş
    parçacığında** koşuyordu. İmza `nonisolated async`'ti ama Swift 6.2'de
    nonisolated async fonksiyon çağıranın yürütücüsünde koşuyor; `@concurrent`
    ile global havuza alındı.
  - Bir panel bir kez açıldıktan sonra içeriği görünmez pencerede çizilmeye
    devam ediyordu; içindeki sonsuz animasyonlar (kota halkası, canlılık
    noktası, şerit parlaklığı) hiç durmuyordu. Kapanma animasyonu bitince panel
    artık hiçbir şey çizmiyor.
  - `tailLines` 1 MB'lık kuyruğu `String.split` ile satırlara ayırıyordu; bu
    grafem kümesi sınırı çözer ve sağlayıcı süresinin neredeyse tamamını
    yiyordu. Bölme artık bayt üzerinden.
  - Transcript satırları genel amaçlı bir JSON ağacına (`JSONValue`)
    çevriliyordu — mesaj içeriği ve araç çıktıları dâhil her değer. Yalnız
    gereken alanları alan dar bir yapı kullanılıyor; bilinmeyen şemalı hız
    sınırı satırında hâlâ tam ağaca düşülüyor.
  - Her yoklamada 12 Claude transcript'i ve 8 Codex rollout'u baştan
    ayrıştırılıyordu (bu makinede 580 MB + 1,7 GB). Dosya boyutu ve tarihi
    aynıysa özet artık yeniden hesaplanmıyor.
- Kapağı açtıktan sonra ilk birkaç saniye hiçbir panel gelmiyor, sonra
  kendiliğinden düzeliyordu: uyanış bildirimi pencere sunucusu hazır olmadan
  geliyor ve o anda kurulan monitör doğmadan ölüyor. Artık kısa bir gecikmeyle
  bir kez daha kuruluyor ve uyanışın ardındaki 10 saniye boyunca nabız sıkı
  davranıyor (5 sn yerine 1,5 sn).
- Android emülatörü, iOS Simulator ve üçüncü parti araçlarla alınan ekran
  görüntüleri Raf'a düşmüyordu. Raf yalnız `kMDItemIsScreenCapture` özniteliğine
  bakıyordu; o özniteliği macOS'un kendi `screencapture`'ı yazar, başka bir araç
  PNG'yi kendi yazdığında hiç oluşmaz (dosya Spotlight'a bile girmeyebilir).
  Öznitelik hiç oluşmadığında artık ad ve tür kalıbına düşülüyor. Öznitelik
  açıkça `false` ise ad kalıbına bakılmıyor — macOS dosyaya bakmış ve "değil"
  demiştir.
- Menü çubuğundaki "Ayarlar…" hiçbir şey açmıyordu. Ayarlar penceresi artık
  uygulamanın kendi penceresi; SwiftUI'nin `Settings` sahnesine ve özel
  `showSettingsWindow:` seçicisine güvenilmiyor (accessory uygulamada yanıtlayıcı
  zinciri boş olduğu için çağrı sessizce düşüyordu).
- Dizüstünün kapağını kapatıp açtıktan (ya da uykudan döndükten) sonra hiçbir
  kenar paneli açılmıyordu: uyanışta global fare monitörleri sessizce ölüyordu.
  Uyanış, ekran uyanması ve kilit açılması artık monitörleri yeniden kuruyor;
  ayrıca bir nabız, imleç kıpırdadığı hâlde susan monitörü yakalayıp tazeliyor.
  Menü çubuğuna elle kurtarma için "Kenar Panellerini Yenile" eklendi.
- Pinli bir panel ekrandayken kenar yakınlığı yoklaması 30 Hz'de sonsuza dek
  dönüyor ve boşuna CPU yakıyordu.
- Menü çubuğu menüsü her açılışta bir ayraç uzuyordu: izin satırı siliniyor
  ama ayracı bırakılıyordu.
- Panel gölgesi pratikte görünmüyordu: pencere tam panel boyunda olduğu için
  dışarı düşen gölge pencere sınırında kırpılıyordu. Gölge artık ekranın
  içine, panelin yaslandığı kenarın tersine doğru düşüyor.
- Üst kenar panelleri (Oturum, Agent'lar, Takvim) imleci yukarı dayayınca
  açılmıyordu. İmleç ekranın en üst piksel sırasındayken `NSEvent.mouseLocation.y`
  tam olarak `frame.maxY` döner, `CGRect.contains` ise `maxY`'yi dışarıda bırakır:
  ne ekran ne de tetikleme şeridi noktayı tutuyordu. Üstelik aynı anda kenar
  yakınlığı yoklaması da kapanıyordu — menü çubuğunda `mouseMoved` gelmediği için
  Edgelark tamamen kör kalıyordu. Hit-test üst kenarda artık kapalı aralık kullanıyor.
- - Ayarlar penceresi renkli çarka dönüyordu. Otomasyon izni
  `AEDeterminePermissionToAutomateTarget` ile ana iş parçacığında okunuyordu; bu
  çağrı bloke eder ve hedef uygulama (Spotify/Müzik) kapalıyken saniyelerce
  dönmüyor. Yoklama artık ayrı bir kuyrukta koşuyor, hedef kapalıysa hiç
  çağrılmıyor ve sonuçlar geldikçe tek tek yayımlanıyor.
