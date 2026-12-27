import AppKit

// Edgelark saf AppKit ile başlar.
//
// Daha önce giriş noktası SwiftUI'nin `App` protokolüydü ve Ayarlar penceresi
// `Settings` sahnesiydi. Accessory (LSUIElement) bir uygulamada o sahneyi açmanın
// tek yolu `NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, ...)`
// çağrısıdır: özel bir seçici, üstelik yanıtlayıcı zincirinden geçer. Anahtar
// pencere yokken zincir boştur ve `@NSApplicationDelegateAdaptor` kullanıldığında
// SwiftUI'nin bu seçiciyi uygulayan iç delegesi zincire hiç girmez — çağrı sessizce
// `false` döner, menüdeki "Ayarlar…" hiçbir şey açmaz.
//
// Artık Ayarlar penceresinin sahibi biziz (`SettingsWindowController`), ana menüyü
// de kendimiz kuruyoruz (`MainMenu`). SwiftUI görünüm katmanında kalır; uygulama
// yaşam döngüsünde yeri yoktur.
//
// Birim testleri uygulamayı test sunucusu olarak başlatır. Orada AppDelegate
// kurulmaz: yoksa testler gerçek izin soketini (`agent.sock`) silip yeniden açıyor,
// fare monitörleri ve kısayollar kuruyordu — açık olan Edgelark'ı bozuyordu.
let application = NSApplication.shared
let isTestHost = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
let appDelegate = isTestHost ? nil : AppDelegate()
application.delegate = appDelegate
application.run()
