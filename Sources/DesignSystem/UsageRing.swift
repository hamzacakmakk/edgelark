import SwiftUI

/// Agent HUD'ın ana göstergesi: tüketim oranını gösteren halka.
///
/// Variable color SF Symbol değil, çizilmiş bir yaydır — böylece oran kesirli
/// değerlerde de doğru okunur ve `Motion.value` ile yumuşak geçer.
///
/// Üç katman üst üste binebilir:
/// - **tüketim**: dış yayın doluluğu (`progress`).
/// - **active**: içeride sürekli dönen ince yay. Reduce Motion'da dönmez, sabit nokta olur.
/// - **waiting**: kehribar nabız — agent kullanıcı girdisi bekliyor.
public struct UsageRing: View {
    private let progress: Double
    private let diameter: CGFloat
    private let lineWidth: CGFloat
    private let active: Bool
    private let waiting: Bool
    private let tint: Color
    private let label: String?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// - Parameters:
    ///   - progress: 0...1 tüketim oranı. Aralık dışı değerler kırpılır.
    ///   - diameter: Halkanın dış çapı. Varsayılan `Metrics.ringDiameter`, yani
    ///     satır yüksekliği: halka taşıyan satır diğerlerinden uzun olmasın.
    ///   - lineWidth: Halka kalınlığı. İçteki dönen yay bunun yarısı kadardır.
    ///   - active: `true` ise içeride sürekli dönen ince yay çizilir.
    ///   - waiting: `true` ise kehribar nabız eklenir (girdi bekleniyor).
    ///   - tint: Tüketim yayının rengi. Varsayılan sistem accent color.
    ///   - label: Halkanın ortasında gösterilen kısa metin; aynı zamanda VoiceOver etiketi.
    public init(
        progress: Double,
        diameter: CGFloat = Metrics.ringDiameter,
        lineWidth: CGFloat = Metrics.ringLine,
        active: Bool = false,
        waiting: Bool = false,
        tint: Color = .accentColor,
        label: String? = nil
    ) {
        self.progress = progress
        self.diameter = diameter
        self.lineWidth = lineWidth
        self.active = active
        self.waiting = waiting
        self.tint = tint
        self.label = label
    }

    public var body: some View {
        // Çizgi yolu ortalar ve yarısı çerçevenin dışına taşar; kırpan kaplarda
        // (ScrollView, clipShape) kenar kesilir. Her şey `diameter` içinde çizilir.
        ZStack {
            Circle()
                .strokeBorder(Color(nsColor: .separatorColor), lineWidth: lineWidth)

            Circle()
                .trim(from: 0, to: clampedProgress)
                .stroke(tint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .padding(lineWidth / 2)
                .rotationEffect(.degrees(-90))

            if waiting {
                // Nabız 1.14× büyür; büyümüş hâli de çerçevede kalsın diye içeriden başlar.
                WaitingPulse(lineWidth: lineWidth, reduceMotion: reduceMotion)
                    .padding(lineWidth / 2 + diameter * 0.07)
            }

            if active {
                ActivityArc(diameter: diameter, lineWidth: lineWidth, tint: tint, reduceMotion: reduceMotion)
            }

            centerLabel
        }
        .frame(width: diameter, height: diameter)
        .animation(valueAnimation, value: clampedProgress)
        .animation(valueAnimation, value: active)
        .animation(valueAnimation, value: waiting)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label ?? String(localized: "Usage"))
        .accessibilityValue(percentText)
        .accessibilityHint(Text(stateHint))
        .accessibilityAddTraits(active ? .updatesFrequently : [])
    }

    @ViewBuilder private var centerLabel: some View {
        if let label {
            Text(label)
                .font(.edgelarkMono)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .padding(lineWidth * 2)
        }
    }

    private var clampedProgress: Double { min(max(progress, 0), 1) }

    private var valueAnimation: Animation {
        Motion.adaptive(Motion.value, reduceMotion: reduceMotion)
    }

    private var percentText: String {
        clampedProgress.formatted(.percent.precision(.fractionLength(0)))
    }

    /// Durum, yüzdenin yerini almaz; `accessibilityValue` her zaman orandır.
    private var stateHint: String {
        if waiting { String(localized: "Waiting for input") } else if active { String(localized: "Running") } else { "" }
    }
}

/// Girdi bekleyen agent'ın kehribar nabzı.
///
/// Kendi `@State`'ini taşır: `waiting` sonradan `true` olduğunda görünüm yeniden
/// eklenir ve nabız baştan başlar.
private struct WaitingPulse: View {
    let lineWidth: CGFloat
    let reduceMotion: Bool

    @State private var expanded = false

    var body: some View {
        Circle()
            .stroke(Color.orange, lineWidth: lineWidth)
            .scaleEffect(expanded ? 1.14 : 1)
            .opacity(expanded ? 0 : 0.85)
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.smooth(duration: 0.9).repeatForever(autoreverses: false)) {
                    expanded = true
                }
            }
    }
}

/// Koşan agent göstergesi: içeride dönen kısa yay.
/// Reduce Motion açıkken dönmez, 12 yönünde sabit bir nokta olur.
private struct ActivityArc: View {
    let diameter: CGFloat
    let lineWidth: CGFloat
    let tint: Color
    let reduceMotion: Bool

    @State private var turned = false

    var body: some View {
        if reduceMotion {
            Circle()
                .fill(tint)
                .frame(width: lineWidth * 1.5, height: lineWidth * 1.5)
                .offset(y: -(diameter / 2 - lineWidth * 2.5))
        } else {
            Circle()
                .trim(from: 0, to: 0.18)
                .stroke(
                    tint.opacity(0.9),
                    style: StrokeStyle(lineWidth: max(lineWidth / 2, 1), lineCap: .round)
                )
                .padding(lineWidth * 1.75)
                .rotationEffect(.degrees(turned ? 360 : 0))
                .onAppear {
                    withAnimation(.linear(duration: 1.1).repeatForever(autoreverses: false)) {
                        turned = true
                    }
                }
        }
    }
}
