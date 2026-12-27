// Uçtan uca kenar testi: fareyi sentetik olaylarla sürer, her zone'un panelinin
// açılıp kapandığını pencere sunucusundan (CGWindowList) doğrular.
//
// Doğrudan çalıştırılmaz: sentetik fare olayı Erişilebilirlik izni ister ve
// terminalin bu izni çoğu zaman yoktur. Edgelark Debug derlemesi bu aracı kendi alt
// süreci olarak başlatır, izin ondan miras kalır (bkz. Sources/App/DebugHarness.swift).
//
//   make edge-test
//
// Koşarken fareye dokunma. Varsayılan modül yerleşimini (Oturum, Agent'lar,
// Takvim, Notlar, Raf, Çalan, Pano) ve Dock'un altta olduğunu varsayar.
import AppKit
import CoreGraphics

// Ekran: AppKit (y yukarı). CGEvent: y aşağı.
let H: CGFloat = NSScreen.screens[0].frame.height
let W: CGFloat = NSScreen.screens[0].frame.width
let pid = pid_t(CommandLine.arguments[1])!

func now() -> Double { ProcessInfo.processInfo.systemUptime }
var cur = CGPoint(x: W/2, y: H/2) // AppKit
func post(_ p: CGPoint) {
    let q = CGPoint(x: p.x, y: H - p.y)
    CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: q, mouseButton: .left)?.post(tap: .cghidEventTap)
    cur = p
}
func glide(to p: CGPoint, steps: Int = 12, dt: Double = 0.012) {
    let a = cur
    for i in 1...steps {
        let t = CGFloat(i)/CGFloat(steps)
        post(CGPoint(x: a.x + (p.x-a.x)*t, y: a.y + (p.y-a.y)*t))
        usleep(useconds_t(dt*1_000_000))
    }
}
struct Win { let num: Int; let bounds: CGRect; let alpha: Double; let layer: Int }
func edgelarkWindows() -> [Win] {
    let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as! [[String: Any]]
    return list.compactMap { d in
        guard (d[kCGWindowOwnerPID as String] as? Int32) == pid else { return nil }
        let b = d[kCGWindowBounds as String] as! [String: CGFloat]
        let r = CGRect(x: b["X"]!, y: b["Y"]!, width: b["Width"]!, height: b["Height"]!)
        let a = d[kCGWindowAlpha as String] as? Double ?? 1
        let l = d[kCGWindowLayer as String] as? Int ?? 0
        guard r.width > 2, r.height > 2, a > 0.05 else { return nil }
        return Win(num: d[kCGWindowNumber as String] as! Int, bounds: r, alpha: a, layer: l)
    }
}
// "Panel" = geniş/yüksek pencere (şerit değil, menü çubuğu öğesi değil)
func panels() -> [Win] { edgelarkWindows().filter { $0.bounds.width >= 150 && $0.bounds.height >= 80 } }

func waitFor(_ timeout: Double, _ cond: () -> Bool) -> Double? {
    let s = now()
    while now() - s < timeout {
        if cond() { return now() - s }
        usleep(10_000)
    }
    return nil
}


let topY = H - 1
let center = CGPoint(x: W/2, y: H/2)
func click(_ p: CGPoint) {
    let q = CGPoint(x: p.x, y: H - p.y)
    CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: q, mouseButton: .left)?.post(tap: .cghidEventTap)
    usleep(40_000)
    CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: q, mouseButton: .left)?.post(tap: .cghidEventTap)
}
var fails: [String] = []
func check(_ label: String, _ ok: Bool, _ detail: String = "") {
    print((ok ? "  ok   " : "  FAIL ") + label + (detail.isEmpty ? "" : " — " + detail)); fflush(stdout)
    if !ok { fails.append(label + " " + detail) }
}
func reset() { glide(to: center, steps: 6); _ = waitFor(3) { panels().isEmpty }; usleep(250_000) }
let targets: [(String, CGPoint)] = [
    ("Oturum", CGPoint(x: 90, y: topY)), ("Agent", CGPoint(x: W/2, y: topY)), ("Takvim", CGPoint(x: W-90, y: topY)),
    ("Notlar", CGPoint(x: 0, y: H/2)), ("Raf", CGPoint(x: W-1, y: H/2)),
    ("Çalan", CGPoint(x: 90, y: 0)), ("Pano", CGPoint(x: W-90, y: 0)),
]
post(center); usleep(500_000)

print("1) Fırlatma: merkezden kenara 3 adımda, kenarda dur")
for (n, t) in targets {
    reset(); glide(to: t, steps: 3, dt: 0.008)
    let o = waitFor(2.5) { !panels().isEmpty }
    check("fırlat \(n)", o != nil, o.map { String(format: "%.0fms", $0*1000) } ?? "açılmadı")
}

print("2) Sıyırma: kenara değ ve hemen dön (açılMAMALI)")
for (n, t) in targets.prefix(5) {
    reset(); let from = cur
    glide(to: t, steps: 3, dt: 0.008); glide(to: from, steps: 3, dt: 0.008)
    let o = waitFor(0.8) { !panels().isEmpty }
    check("sıyır \(n)", o == nil, o == nil ? "" : "istemeden açıldı")
}

print("3) Panelin içinde gezin, 3 sn kal, sonra çık")
for (n, t) in targets {
    reset(); glide(to: t, steps: 8)
    guard waitFor(2.5, { !panels().isEmpty }) != nil else { check("içinde \(n)", false, "açılmadı"); continue }
    usleep(400_000)
    let p = panels()[0].bounds  // CG koordinatı (y aşağı)
    let mid = CGPoint(x: p.midX, y: H - p.midY)
    glide(to: mid, steps: 10)
    var stayed = true
    for i in 0..<15 { post(CGPoint(x: mid.x + CGFloat(i % 5) * 6, y: mid.y + CGFloat(i % 3) * 6)); usleep(200_000); if panels().isEmpty { stayed = false; break } }
    check("içinde kal \(n)", stayed, stayed ? "" : "imleç içindeyken kapandı")
    glide(to: center, steps: 8)
    let c = waitFor(3) { panels().isEmpty }
    check("içinden çık \(n)", c != nil, c.map { String(format: "%.0fms", $0*1000) } ?? "kapanmadı")
}

print("4) Panelin boş yerine tıkla, çık; sonra dışarı tıkla")
for (n, t) in targets {
    reset(); glide(to: t, steps: 8)
    guard waitFor(2.5, { !panels().isEmpty }) != nil else { check("tık \(n)", false, "açılmadı"); continue }
    usleep(400_000)
    let p = panels()[0].bounds
    // başlığa yakın boş bölge: üstten 14pt
    let spot = CGPoint(x: p.minX + 12, y: H - (p.minY + 10))
    glide(to: spot, steps: 8); click(spot); usleep(300_000)
    glide(to: center, steps: 8)
    let c1 = waitFor(2.0) { panels().isEmpty }
    if c1 == nil {
        click(center)
        let c2 = waitFor(2.0) { panels().isEmpty }
        check("tık-sonra-kapan \(n)", c2 != nil, c2 == nil ? "dışarı tıklamada da kapanmadı" : "gövde tıklaması pinledi, dışarı tıklayınca kapandı")
    } else { check("tık-sonra-kapan \(n)", true) }
}

print("5) Kenar boyunca kay: üst-sol → notch → üst-sağ")
reset(); glide(to: targets[0].1, steps: 8)
_ = waitFor(2.5) { !panels().isEmpty }
usleep(500_000)
let w1 = panels().first?.bounds
glide(to: CGPoint(x: W/2, y: topY), steps: 25, dt: 0.02)
usleep(1_200_000)
let w2 = panels()
check("kay → Agent", w2.count == 1 && w2.first?.bounds != w1, "\(w2.map { "\(Int($0.bounds.minX)),\(Int($0.bounds.width))x\(Int($0.bounds.height))" })")
glide(to: CGPoint(x: W-90, y: topY), steps: 25, dt: 0.02)
usleep(1_200_000)
let w3 = panels()
check("kay → Takvim", w3.count == 1, "\(w3.map { "\(Int($0.bounds.minX)),\(Int($0.bounds.width))x\(Int($0.bounds.height))" })")

print("6) Hızlı tekrar: aynı kenar 15 kez gir-çık")
var ok6 = 0
for _ in 0..<15 {
    glide(to: CGPoint(x: 200, y: H/2), steps: 4, dt: 0.008)
    _ = waitFor(1.5) { panels().isEmpty }
    glide(to: CGPoint(x: 0, y: H/2), steps: 4, dt: 0.008)
    if waitFor(2.0, { !panels().isEmpty }) != nil { ok6 += 1 }
}
check("tekrar Notlar 15/15", ok6 == 15, "\(ok6)/15")

print("7) Dolaşma: 40 rastgele kenar ziyareti")
var ok7 = 0, total7 = 0
srand48(7)
for _ in 0..<40 {
    let (n, t) = targets[Int(drand48() * Double(targets.count))]
    glide(to: CGPoint(x: W*0.3 + drand48()*W*0.4, y: H*0.3 + drand48()*H*0.4), steps: 5, dt: 0.008)
    _ = waitFor(2.0) { panels().isEmpty }
    glide(to: t, steps: 6, dt: 0.01); total7 += 1
    if waitFor(2.0, { !panels().isEmpty }) != nil { ok7 += 1 } else { print("    kaçırıldı: \(n)") }
}
check("rastgele 40", ok7 == total7, "\(ok7)/\(total7)")
reset()

func key(_ code: CGKeyCode) {
    CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true)?.post(tap: .cghidEventTap)
    usleep(30_000)
    CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: false)?.post(tap: .cghidEventTap)
}
print("8) Escape: paneli içeriden kapat, fareyi oynatma (geri açılMAMALI)")
for (n, t) in targets {
    reset(); glide(to: t, steps: 8)
    guard waitFor(2.5, { !panels().isEmpty }) != nil else { check("esc \(n)", false, "açılmadı"); continue }
    usleep(400_000)
    let p = panels()[0].bounds
    // kenara yakın, içeriğin kesin olduğu yer: kenardan 20pt içeri, ortada
    var inside = CGPoint(x: p.midX, y: H - p.midY)
    if t.x <= 1 { inside = CGPoint(x: p.minX + 20, y: H - p.midY) }
    else if t.x >= W - 2 { inside = CGPoint(x: p.maxX - 20, y: H - p.midY) }
    else if t.y >= topY { inside = CGPoint(x: p.midX, y: H - (p.minY + 20)) }
    else { inside = CGPoint(x: p.midX, y: H - (p.maxY - 20)) }
    glide(to: inside, steps: 8); usleep(300_000)
    key(53)
    let closed = waitFor(1.5) { panels().isEmpty }
    guard closed != nil else { check("esc kapat \(n)", false, "Escape kapatmadı"); continue }
    usleep(2_000_000)
    check("esc geri açılmadı \(n)", panels().isEmpty, panels().isEmpty ? "" : "kendi kendine geri açıldı")
}

print("9) Kenar şeridinde Escape (imleç kenarda kalır)")
for (n, t) in targets.prefix(5) {
    reset(); glide(to: t, steps: 8)
    guard waitFor(2.5, { !panels().isEmpty }) != nil else { check("esc-kenar \(n)", false, "açılmadı"); continue }
    usleep(500_000)
    // odak yoksa Escape panele gitmez; önce panele tıklayıp geri kenara dön
    key(53)
    usleep(2_000_000)
    print("    \(n): Escape sonrası panel \(panels().isEmpty ? "kapalı" : "açık (odak panelde değil — beklenen)")")
}

print("10) Menü çubuğu tıklaması paneli sabitlememeli")
reset()
glide(to: CGPoint(x: 18, y: topY), steps: 8); usleep(80_000)
click(CGPoint(x: 18, y: topY)); usleep(500_000)
key(53); usleep(300_000)
glide(to: center, steps: 8)
let c10 = waitFor(2.0) { panels().isEmpty }
check("menü tıklaması pinlemedi", c10 != nil, c10 == nil ? "panel sabitlendi" : "")

print("11) Saydam bölge: panel penceresinin kenardan en uzak ucunda bekle")
for (n, t) in targets {
    reset(); glide(to: t, steps: 8)
    guard waitFor(2.5, { !panels().isEmpty }) != nil else { continue }
    usleep(400_000)
    let p = panels()[0].bounds
    var far = CGPoint.zero
    if t.x <= 1 { far = CGPoint(x: p.maxX - 6, y: H - p.midY) }
    else if t.x >= W - 2 { far = CGPoint(x: p.minX + 6, y: H - p.midY) }
    else if t.y >= topY { far = CGPoint(x: p.midX, y: H - (p.maxY - 6)) }
    else { far = CGPoint(x: p.midX, y: H - (p.minY + 6)) }
    glide(to: far, steps: 8)
    let c = waitFor(1.5) { panels().isEmpty }
    print("    \(n) pencere \(Int(p.width))x\(Int(p.height)): uzak uçta \(c == nil ? "açık kaldı (içerik orada)" : "kapandı (saydam bölge)")")
}
reset()
print("ÖZET: \(fails.count) hata"); fails.forEach { print(" - " + $0) }
