import AppKit

// Perch saf AppKit ile başlar.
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
let application = NSApplication.shared
let appDelegate = AppDelegate()
application.delegate = appDelegate
application.run()
