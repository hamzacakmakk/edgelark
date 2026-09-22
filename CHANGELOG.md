# Changelog

Perch'in dikkate değer tüm değişiklikleri burada tutulur.

Biçim [Keep a Changelog](https://keepachangelog.com/tr/1.1.0/), sürümleme
[Semantic Versioning](https://semver.org/lang/tr/). `Scripts/release.sh` yeni sürümü
çıkarırken `[Unreleased]` altındakileri `[<sürüm>] - <tarih>` başlığına taşır ve
bu bölüm Sparkle appcast'ine sürüm notu olarak gömülür — kullanıcıya görünen metindir.

## [Unreleased]

### Added
- Kenar sistemi: 8 zone, hover durum makinesi, pin, çoklu monitör, notch geometrisi.
- Context Engine: ön plandaki editörden proje çözümleme, git durumu.
- Scratch Notes: proje-scoped markdown notlar, `~/Documents/Perch/Notes/`.
- Agent HUD: Claude Code, Codex, Copilot, Cursor limitleri ve oturum durumu.
- Sparkle ile otomatik güncelleme (kullanıcı onaylı, günde bir denetim).
- Polar lisans anahtarı doğrulama iskeleti (Free: Agent HUD + Notlar; Pro: gerisi).

### Fixed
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
- Üst kenar panelleri (Oturum, Agent'lar, Takvim) imleci yukarı dayayınca
  açılmıyordu. İmleç ekranın en üst piksel sırasındayken `NSEvent.mouseLocation.y`
  tam olarak `frame.maxY` döner, `CGRect.contains` ise `maxY`'yi dışarıda bırakır:
  ne ekran ne de tetikleme şeridi noktayı tutuyordu. Üstelik aynı anda kenar
  yakınlığı yoklaması da kapanıyordu — menü çubuğunda `mouseMoved` gelmediği için
  Perch tamamen kör kalıyordu. Hit-test üst kenarda artık kapalı aralık kullanıyor.
- - Ayarlar penceresi renkli çarka dönüyordu. Otomasyon izni
  `AEDeterminePermissionToAutomateTarget` ile ana iş parçacığında okunuyordu; bu
  çağrı bloke eder ve hedef uygulama (Spotify/Müzik) kapalıyken saniyelerce
  dönmüyor. Yoklama artık ayrı bir kuyrukta koşuyor, hedef kapalıysa hiç
  çağrılmıyor ve sonuçlar geldikçe tek tek yayımlanıyor.
