import AppKit
import SwiftUI

// MARK: - Panel

/// Çalan panelinin tamamı: kapak, parça, ilerleme, kontroller, ses.
///
/// Üç durum:
/// - **Parça var**: kapak + başlık/sanatçı + ilerleme (sürüklenerek seek) + ⏮ ⏯ ⏭;
///   alt çubukta ses kaydırıcısı.
/// - **İzin reddedilmiş**: "Perch'in Spotify'ı kontrol etmesine izin ver" + Sistem
///   Ayarları düğmesi.
/// - **Oynatıcı yok**: "Spotify veya Müzik çalmıyor" + iki açma düğmesi.
///
/// Klavye (panel açıkken): Space = oynat/duraklat, ← / → = önceki/sonraki.
/// Kısayollar düğmelerin `keyboardShortcut`'ıdır; panel penceresi key olduğu için
/// odak gerekmez.
public struct NowPlayingPanel: View {
    private let module: NowPlayingModule

    /// Sürükleme sırasındaki yerel konum; bırakınca `nil`.
    @State private var draggingPosition: Double?

    public init(module: NowPlayingModule) {
        self.module = module
    }

    public var body: some View {
        PanelChrome(
            title: module.title,
            symbol: module.symbolName,
            icon: { headerIcon },
            subtitleView: { subtitleView }
        ) {
            VStack(alignment: .leading, spacing: Metrics.grid) {
                if let snapshot = module.coordinator.snapshot {
                    TrackSection(module: module, snapshot: snapshot, draggingPosition: $draggingPosition)
                } else if let denied = module.deniedPlayer {
                    PermissionSection(player: denied)
                } else {
                    EmptySection(module: module)
                }

                if let preset = module.projectPreset {
                    PresetRow(preset: preset) { module.playProjectPreset() }
                        .transition(.opacity)
                }
            }
            .animation(Motion.value, value: module.projectPreset)
            .animation(Motion.value, value: module.coordinator.snapshot?.trackID)
        } actions: {
            if module.coordinator.snapshot != nil {
                VolumeRow(module: module)
            } else {
                OpenPlayerButtons(module: module)
            }
        }
    }

    /// Alt başlık: aktif oynatıcının simgesi + adı ("ne çalıyorsa oraya"); oynatıcı
    /// yoksa aktif proje. Simge sistemden gelir, ad metin olarak kalır (VoiceOver).
    /// Başlık simgesi: oynatıcı varsa onun gerçek uygulama simgesi, yoksa nota.
    @ViewBuilder private var headerIcon: some View {
        if let player = module.coordinator.activePlayerID {
            PlayerIconView(player: player, size: 20)
        } else {
            Image(systemName: module.symbolName)
                .symbolRenderingMode(.hierarchical)
                .font(.perchPanelTitle)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var subtitleView: some View {
        if let player = module.coordinator.activePlayerID {
            Text(player.displayName)
        } else if let name = module.context.project?.name {
            Text(name)
        }
    }
}

// MARK: - Parça

/// Kapak + parça bilgisi + ilerleme + kontroller.
private struct TrackSection: View {
    let module: NowPlayingModule
    let snapshot: NowPlayingSnapshot
    @Binding var draggingPosition: Double?

    /// Müzik uygulamasının mini oynatıcısı gibi: kapak + iki satır, altında tam
    /// genişlik ilerleme, en altta ortalanmış üç kontrol.
    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.grid) {
            HStack(alignment: .center, spacing: Metrics.grid * 1.5) {
                ArtworkView(image: module.coordinator.artworkImage, size: Metrics.grid * 7)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: Metrics.grid / 4) {
                    Text(snapshot.title)
                        .font(.perchRowTitle.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Text(snapshot.artist.isEmpty ? snapshot.album : snapshot.artist)
                        .font(.perchCaption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            progress
            controls
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(snapshot.title), \(snapshot.artist)")
    }

    // MARK: İlerleme

    private var currentPosition: Double {
        draggingPosition ?? snapshot.position
    }

    private var progress: some View {
        HStack(spacing: Metrics.grid / 2) {
            Text(NowPlayingFormatting.time(currentPosition))
                .font(.perchMono)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .accessibilityHidden(true)

            Slider(
                value: positionBinding,
                in: 0 ... max(snapshot.duration, 1),
                onEditingChanged: { editing in
                    if editing {
                        module.coordinator.beginSeeking()
                    } else {
                        let target = draggingPosition ?? snapshot.position
                        draggingPosition = nil
                        module.coordinator.seek(to: target)
                    }
                }
            )
            .controlSize(.mini)
            .accessibilityLabel("İlerleme")
            .accessibilityValue(
                NowPlayingFormatting.progressAccessibilityValue(position: currentPosition, duration: snapshot.duration)
            )

            Text(NowPlayingFormatting.time(snapshot.duration))
                .font(.perchMono)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .accessibilityHidden(true)
        }
        .animation(Motion.value, value: snapshot.position)
    }

    private var positionBinding: Binding<Double> {
        Binding(
            get: { currentPosition },
            set: { value in
                draggingPosition = value
                module.coordinator.updateSeekPosition(value)
            }
        )
    }

    // MARK: Kontroller

    private var controls: some View {
        HStack(spacing: Metrics.grid * 3) {
            Button {
                module.coordinator.previous()
            } label: {
                Image(systemName: "backward.fill")
                    .font(.title3)
            }
            .keyboardShortcut(.leftArrow, modifiers: [])
            .help("Önceki parça (←)")
            .accessibilityLabel("Önceki parça")

            Button {
                module.coordinator.playPause()
            } label: {
                Image(systemName: snapshot.isPlaying ? "pause.fill" : "play.fill")
                    .font(.title)
                    .contentTransition(.symbolEffect(.replace))
            }
            .keyboardShortcut(.space, modifiers: [])
            .help(snapshot.isPlaying ? "Duraklat (Boşluk)" : "Oynat (Boşluk)")
            .accessibilityLabel(snapshot.isPlaying ? "Duraklat" : "Oynat")

            Button {
                module.coordinator.next()
            } label: {
                Image(systemName: "forward.fill")
                    .font(.title3)
            }
            .keyboardShortcut(.rightArrow, modifiers: [])
            .help("Sonraki parça (→)")
            .accessibilityLabel("Sonraki parça")
        }
        .buttonStyle(.borderless)
        .symbolRenderingMode(.hierarchical)
        .foregroundStyle(.primary)
        .frame(maxWidth: .infinity)
        .frame(minHeight: Metrics.actionBar)
        .animation(Motion.value, value: snapshot.isPlaying)
    }
}

// MARK: - Ses

/// Alt çubuktaki ses kaydırıcısı. Sürükleme sırasında AppleEvent'ler birleştirilir
/// (`MediaCoordinator.setVolume`).
private struct VolumeRow: View {
    let module: NowPlayingModule

    var body: some View {
        let volume = module.coordinator.snapshot?.volume ?? 0
        HStack(spacing: Metrics.grid / 2) {
            Image(systemName: volumeSymbol(volume))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.secondary)
                .frame(width: Metrics.grid * 2)
                .accessibilityHidden(true)
            Slider(value: volumeBinding, in: 0 ... 100)
                .controlSize(.small)
                .accessibilityLabel("Ses")
                .accessibilityValue("Yüzde \(volume)")
        }
        .frame(maxWidth: .infinity)
    }

    private var volumeBinding: Binding<Double> {
        Binding(
            get: { Double(module.coordinator.snapshot?.volume ?? 0) },
            set: { module.coordinator.setVolume(Int($0.rounded())) }
        )
    }

    private func volumeSymbol(_ volume: Int) -> String {
        switch volume {
        case ...0: "speaker.slash.fill"
        case ..<34: "speaker.wave.1.fill"
        case ..<67: "speaker.wave.2.fill"
        default: "speaker.wave.3.fill"
        }
    }
}

// MARK: - İzin

/// Automation izni reddedilmiş: neden gerektiği ve Sistem Ayarları düğmesi.
private struct PermissionSection: View {
    let player: MediaPlayerID

    var body: some View {
        PerchEmptyState(
            "\(player.displayName) için izin gerekiyor",
            symbol: "lock.shield",
            description: "Sistem Ayarları › Gizlilik ve Güvenlik › Otomasyon altında Perch için \(player.displayName) seçeneğini aç."
        ) {
            Button("Sistem Ayarları'nı aç") {
                MediaCoordinator.openAutomationSettings()
            }
            .accessibilityLabel("Sistem Ayarları'nda Otomasyon iznini aç")
        }
    }
}

// MARK: - Boş durum

/// Oynatıcı yok ya da parça yüklü değil.
private struct EmptySection: View {
    let module: NowPlayingModule

    var body: some View {
        PerchEmptyState(message, symbol: "music.note", description: detail)
    }

    private var detail: String? {
        if let error = module.coordinator.lastError, error == .timeout { return "Oynatıcı yanıt vermiyor" }
        return nil
    }

    private var message: String {
        module.coordinator.runningPlayers.isEmpty
            ? "Spotify veya Müzik çalmıyor"
            : "Parça yüklü değil"
    }
}

/// Alt çubuk: kurulu oynatıcıları açan düğmeler — her biri kendi uygulama simgesiyle.
private struct OpenPlayerButtons: View {
    let module: NowPlayingModule

    var body: some View {
        ForEach(module.installedPlayers, id: \.self) { player in
            Button {
                MediaCoordinator.openPlayer(player)
            } label: {
                Label {
                    Text("\(player.displayName) aç")
                } icon: {
                    PlayerIconView(player: player, size: Metrics.grid * 2)
                }
            }
            .accessibilityLabel("\(player.displayName) uygulamasını aç")
        }
    }
}

// MARK: - Preset satırı

/// "Bu projede: <parça>" satırı ve ▶. Otomatik oynatma yok — kullanıcı basar.
private struct PresetRow: View {
    let preset: FocusPreset
    let play: () -> Void

    var body: some View {
        PerchRow("Bu projede", symbol: "pin", subtitle: preset.displayLine) {
            Button(action: play) {
                Image(systemName: "play.fill")
                    .symbolRenderingMode(.hierarchical)
            }
            .buttonStyle(.borderless)
            .help("Bu projenin parçasını \(preset.playerID.displayName) ile çal")
            .accessibilityLabel("Bu projenin parçasını çal: \(preset.displayLine)")
        }
    }
}
