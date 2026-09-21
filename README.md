# Perch

Ekranının kenarına tüneyen çalışma ortamı. macOS için.

Perch bir widget koleksiyonu değil — **bağlam motoru**. Hangi projede çalıştığını bilir
ve ekranın tüm kenarları ona göre yeniden şekillenir: notların, koşan agent'ların,
dosyaların, müziğin. Hiçbir pencere açmadan.

Hedef kitle: AI ile kod yazanlar, solo proje yürütenler, startup kuranlar.

## Durum

Faz 0 — kurulum. Detaylı yol haritası: [PLAN.md](PLAN.md) · Günlük ilerleme: [DURUM.md](DURUM.md)

## Gereksinimler

- macOS 15 (Sequoia) veya üzeri — macOS 26 (Tahoe) üzerinde tam Liquid Glass
- Xcode 26+, Swift 6.2+
- [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`)

## Geliştirme

```sh
make gen     # project.yml -> Perch.xcodeproj üretir
make build   # derler
make run     # çalıştırır
```

`.xcodeproj` repoda tutulmaz; `project.yml` tek doğruluk kaynağıdır.

## Dağıtım

Developer ID + notarization ile doğrudan dağıtım. Mac App Store değil —
Accessibility ve Automation izinleri MAS sandbox'ında çalışmıyor.
