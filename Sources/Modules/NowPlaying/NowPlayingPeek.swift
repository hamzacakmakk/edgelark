import SwiftUI

/// Çalan modülünün kapalıyken kenarda görünen ipucu şeridi.
///
/// Çipte "ne çalıyor"un yanında "nerede çalıyor" da okunur: kapak varsa küçük bir
/// küp ve sağ altında oynatıcının uygulama simgesi (Müzik'in "şu an çalıyor" dili);
/// kapak yoksa doğrudan oynatıcı simgesi; oynatıcı yoksa `music.note`. Parça
/// çalıyorsa yanında üç çubuklu ses dalgası. Geometri `PeekStripLayout`'tan gelir.
/// Etkileşimli değildir, ekran okuyucudan gizlidir — içerik panel açıldığında okunur.
public struct NowPlayingPeek: View {
    private let module: NowPlayingModule

    public init(module: NowPlayingModule) {
        self.module = module
    }

    public var body: some View {
        let playing = module.isPlaying
        PeekStripLayout(edge: module.hostEdge, tint: playing ? .accentColor : .secondary) {
            chipArtwork
            if playing {
                SoundWaveView(isAnimating: true)
                    .transition(.opacity)
            }
        }
        .animation(Motion.value, value: playing)
    }

    /// Çipin sol öğesi: kapak + oynatıcı rozeti / yalnız oynatıcı simgesi / nota.
    @ViewBuilder private var chipArtwork: some View {
        if let player = module.coordinator.activePlayerID {
            if let artwork = module.coordinator.artworkImage {
                ArtworkView(image: artwork, size: Metrics.grid * 2, cornerRadius: 3)
                    .overlay(alignment: .bottomTrailing) {
                        PlayerIconView(player: player, size: Metrics.grid)
                            .offset(x: Metrics.grid / 4, y: Metrics.grid / 4)
                    }
            } else {
                PlayerIconView(player: player, size: Self.playerIconSize)
            }
        } else {
            ArtworkView(image: nil, size: Metrics.grid * 2, cornerRadius: 3)
        }
    }

    /// Kapaksız çipte oynatıcı simgesi; Agent HUD'ın 14 pt halkalarıyla aynı ölçek.
    private static let playerIconSize: CGFloat = 14
}

// MARK: - Oynatıcı simgesi

/// Oynatıcının **gerçek** uygulama simgesi (`MediaPlayerID.appIcon`); uygulama kurulu
/// değilse `music.note`. Marka görseli gömülü değildir, sistemden okunur.
///
/// Erişilebilirlikten gizlidir: oynatıcının adı her zaman yanındaki metinde
/// (alt başlık, düğme etiketi) okunur; simge yalnız görsel ipucudur.
struct PlayerIconView: View {
    let player: MediaPlayerID
    let size: CGFloat

    var body: some View {
        Group {
            if let icon = player.appIcon {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
            } else {
                Image(systemName: "music.note")
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.secondary)
                    .font(size >= Metrics.grid * 2 ? .caption : .caption2)
                    .imageScale(size < Metrics.grid * 1.5 ? .small : .medium)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

// MARK: - Kapak

/// Kapak görseli; yoksa nötr bir kutu içinde `music.note`.
///
/// Artwork'ten renk çıkarılmaz: kutu `quaternary`, sembol `secondary`.
struct ArtworkView: View {
    let image: NSImage?
    let size: CGFloat
    var cornerRadius: CGFloat = Metrics.cornerInner

    var body: some View {
        ZStack {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
            } else {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(.quaternary)
                Image(systemName: "music.note")
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.secondary)
                    .font(size >= Metrics.grid * 4 ? .title3 : .caption2)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .accessibilityHidden(true)
    }
}

// MARK: - Ses dalgası

/// Üç çubuklu minik ses dalgası. Çalarken sürekli döner; Reduce Motion açıkken
/// çubuklar sabit yükseklikte durur — hareket yerine yalnız "çalıyor" işareti.
///
/// Zamanlama `TimelineView` ile: kendi zamanlayıcısı yoktur, görünüm ekrandan
/// kalkınca durur.
struct SoundWaveView: View {
    let isAnimating: Bool
    var tint: Color = .accentColor

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let barCount = 3
    private static let barWidth: CGFloat = 2
    private static let minHeight: CGFloat = 4
    private static let maxHeight: CGFloat = 12
    private static let restingHeights: [CGFloat] = [6, 10, 7]

    var body: some View {
        let live = isAnimating && !reduceMotion
        TimelineView(.animation(minimumInterval: 1 / 24, paused: !live)) { timeline in
            let time = timeline.date.timeIntervalSinceReferenceDate
            HStack(alignment: .bottom, spacing: Self.barWidth / 2) {
                ForEach(0 ..< Self.barCount, id: \.self) { index in
                    Capsule(style: .continuous)
                        .fill(tint)
                        .frame(width: Self.barWidth, height: height(for: index, at: time, live: live))
                }
            }
            .frame(height: Self.maxHeight, alignment: .bottom)
        }
        .accessibilityHidden(true)
    }

    /// Sinüs tabanlı, çubuk başına faz kaydırmalı yükseklik. Sabit hâlde
    /// `restingHeights` kullanılır.
    private func height(for index: Int, at time: TimeInterval, live: Bool) -> CGFloat {
        guard live else { return Self.restingHeights[index % Self.restingHeights.count] }
        let phase = time * 2.4 + Double(index) * 0.9
        let unit = 0.5 + 0.5 * sin(phase)
        return Self.minHeight + (Self.maxHeight - Self.minHeight) * CGFloat(unit)
    }
}
