import SwiftUI

// MARK: - Biçimlendirme

/// Agent HUD'ın metin biçimlendiricileri. Tümü Türkçe ve kısa.
nonisolated public enum AgentHUDFormatting {

    /// Süreyi "42 sn" / "12 dk" / "2 sa 5 dk" biçiminde yazar.
    public static func duration(_ interval: TimeInterval) -> String {
        let seconds = Int(max(0, interval))
        if seconds < 60 { return "\(seconds) sn" }
        let minutes = seconds / 60
        if minutes < 60 { return "\(minutes) dk" }
        let hours = minutes / 60
        let rest = minutes % 60
        return rest == 0 ? "\(hours) sa" : "\(hours) sa \(rest) dk"
    }

    /// Kalan yüzde metni; ölçüm yoksa "—".
    public static func remainingPercent(_ consumption: Consumption?) -> String {
        guard let consumption else { return "—" }
        return "%\(consumption.remainingPercent)"
    }

    /// VoiceOver için halka değeri: yüzde + sıfırlanmaya kalan.
    public static func accessibilityValue(for limit: UsageLimit?, now: Date = .now) -> String {
        guard let limit else { return "ölçüm yok" }
        var parts: [String] = []
        if limit.isUnlimited {
            parts.append("sınırsız")
        } else if let consumption = limit.consumption {
            parts.append("yüzde \(consumption.remainingPercent) kaldı")
        } else {
            parts.append("ölçüm yok")
        }
        if let remaining = limit.window.timeRemaining(at: now) {
            parts.append("sıfırlanmaya \(duration(remaining))")
        }
        return parts.joined(separator: ", ")
    }

    /// Bir oturumun VoiceOver etiketi.
    public static func accessibilityLabel(for session: AgentSession, now: Date = .now) -> String {
        var parts = [session.title]
        if let project = session.projectName, project != session.title { parts.append(project) }
        parts.append(session.state.localizedName)
        parts.append(duration(session.duration(at: now)))
        return parts.joined(separator: ", ")
    }
}

// MARK: - Gösterge

/// Sağlayıcı halkası.
///
/// `UsageRing` sözleşmesi `progress: Double` ister; oran **ölçülemediğinde**
/// 0 geçmek "hiç tüketilmemiş" gibi okunurdu. Bu yüzden ölçüm yoksa halka
/// yerine kesikli bir çember çizilir — koşan/bekleyen oturum işareti korunur.
/// `PLAN.md` bölüm 7: uydurma sayı asla, hata görünür olsun.
struct ProviderGauge: View {
    let ratio: Double?
    var diameter: CGFloat = 28
    var lineWidth: CGFloat = 3
    var active: Bool = false
    var waiting: Bool = false
    var tint: Color = .accentColor

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var spin = false

    var body: some View {
        if let ratio {
            UsageRing(
                progress: ratio,
                diameter: diameter,
                lineWidth: lineWidth,
                active: active,
                waiting: waiting,
                tint: tint
            )
        } else {
            ZStack {
                Circle()
                    .strokeBorder(
                        Color.secondary.opacity(0.4),
                        style: StrokeStyle(lineWidth: lineWidth, dash: [2, 3])
                    )
                if active {
                    Circle()
                        .trim(from: 0, to: 0.18)
                        .stroke(tint, style: StrokeStyle(lineWidth: lineWidth / 2, lineCap: .round))
                        .rotationEffect(.degrees(spin ? 360 : 0))
                        .padding(lineWidth * 1.6)
                }
                if waiting {
                    Circle()
                        .fill(.orange)
                        .frame(width: lineWidth * 1.4, height: lineWidth * 1.4)
                }
            }
            .frame(width: diameter, height: diameter)
            .onAppear {
                guard active, !reduceMotion else { return }
                withAnimation(.linear(duration: 1.6).repeatForever(autoreverses: false)) { spin = true }
            }
        }
    }
}

// MARK: - Peek

/// Kapalı hâlde kenarda görünen şerit: sağlayıcı başına küçük halka.
/// Koşan oturum varsa halkada dönen yay, girdi bekleyen varsa kehribar nabız.
struct AgentHUDPeekView: View {
    let module: AgentHUDModule

    var body: some View {
        let snapshots = module.visibleSnapshots
        Group {
            if snapshots.isEmpty {
                PeekStrip(edge: .top, symbol: module.symbolName)
            } else {
                HStack(spacing: Metrics.grid / 2) {
                    ForEach(snapshots, id: \.providerID) { snapshot in
                        ProviderGauge(
                            ratio: snapshot.consumptionRatio,
                            diameter: 14,
                            lineWidth: 2,
                            active: snapshot.hasRunningSession,
                            waiting: snapshot.hasWaitingSession,
                            tint: tint(for: snapshot)
                        )
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(module.store.displayName(for: snapshot.providerID))
                        .accessibilityValue(AgentHUDFormatting.accessibilityValue(for: snapshot.primaryLimit))
                    }
                }
                .padding(.horizontal, Metrics.grid / 2)
                .frame(minHeight: Metrics.peekThickness * 3)
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Agent limitleri")
            }
        }
        .allowsHitTesting(false)
    }

    private func tint(for snapshot: ProviderSnapshot) -> Color {
        snapshot.status.needsAttention ? .secondary : .accentColor
    }
}

// MARK: - Expanded

/// Panel açıkken görünen tam arayüz.
struct AgentHUDPanelView: View {
    let module: AgentHUDModule

    var body: some View {
        PanelChrome(
            title: module.title,
            symbol: module.symbolName,
            subtitle: module.context.project?.name
        ) {
            let visible = module.visibleSnapshots
            if visible.isEmpty {
                ContentUnavailableView {
                    Label("Sağlayıcı yok", systemImage: "circle.hexagongrid")
                } description: {
                    Text("Claude Code, Codex veya Copilot kullanıyorsan aşağıdaki + ile ekle.")
                }
            } else {
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: Metrics.grid * 1.5) {
                        ForEach(visible, id: \.providerID) { snapshot in
                            ProviderSection(module: module, snapshot: snapshot)
                        }
                    }
                    .padding(.vertical, Metrics.grid / 2)
                    .padding(.horizontal, 2)
                }
                .scrollIndicators(.automatic)
            }
        } actions: {
            ProviderVisibilityMenu(module: module)
            if let message = module.transientMessage {
                Text(message)
                    .font(.perchCaption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            Button {
                Task { await module.handle(.refresh) }
            } label: {
                Label("Tümünü yenile", systemImage: "arrow.clockwise")
            }
            .buttonStyle(.borderless)
            .help("Tüm sağlayıcıları yeniden yokla")
        }
    }
}

/// Alt çubuktaki "+" menüsü: sağlayıcıları göster/gizle. Kurulu olmayanlar
/// varsayılan gizlidir; kullanıcı istediğini ekler, istemediğini çıkarır.
private struct ProviderVisibilityMenu: View {
    let module: AgentHUDModule

    var body: some View {
        Menu {
            Section("Gösterilen") {
                ForEach(module.visibleSnapshots, id: \.providerID) { snapshot in
                    Button {
                        module.setProvider(snapshot.providerID, visible: false)
                    } label: {
                        Label(module.store.displayName(for: snapshot.providerID), systemImage: "checkmark")
                    }
                }
            }
            if !module.hiddenSnapshots.isEmpty {
                Section("Ekle") {
                    ForEach(module.hiddenSnapshots, id: \.providerID) { snapshot in
                        Button {
                            module.setProvider(snapshot.providerID, visible: true)
                        } label: {
                            Text(hiddenTitle(for: snapshot))
                        }
                    }
                }
            }
        } label: {
            Label("Sağlayıcılar", systemImage: "plus.circle")
                .labelStyle(.iconOnly)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Sağlayıcı ekle veya gizle")
        .accessibilityLabel("Sağlayıcı ekle veya gizle")
    }

    private func hiddenTitle(for snapshot: ProviderSnapshot) -> String {
        let name = module.store.displayName(for: snapshot.providerID)
        if case .needsAuth = snapshot.status { return "\(name) — bağlantı gerekiyor" }
        return name
    }
}

/// Tek bir sağlayıcının bölümü: halka + ad + kalan + geri sayım + oturumlar.
private struct ProviderSection: View {
    let module: AgentHUDModule
    let snapshot: ProviderSnapshot

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.grid / 2) {
            header
            if case .needsAuth = snapshot.status { authAction }
            if let note = snapshot.note, !note.isEmpty {
                Text(note)
                    .font(.perchCaption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            sessions
        }
    }

    // MARK: Başlık satırı

    private var header: some View {
        Button {
            module.refresh(snapshot.providerID)
        } label: {
            HStack(spacing: Metrics.grid) {
                ProviderGauge(
                    ratio: snapshot.consumptionRatio,
                    active: snapshot.hasRunningSession,
                    waiting: snapshot.hasWaitingSession
                )
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(module.store.displayName(for: snapshot.providerID))
                .accessibilityValue(AgentHUDFormatting.accessibilityValue(for: snapshot.primaryLimit))

                PerchRow(
                    module.store.displayName(for: snapshot.providerID),
                    symbol: nil,
                    subtitle: subtitle
                ) {
                    trailing
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(module.store.refreshing.contains(snapshot.providerID))
        .help("Yeniden yokla")
        .accessibilityHint("Bu sağlayıcıyı yeniden yoklar")
    }

    /// Alt satır: sadakat rozeti + durum özeti.
    private var subtitle: String {
        var parts = [snapshot.fidelity.badge]
        if let summary = snapshot.status.localizedSummary { parts.append(summary) }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private var trailing: some View {
        VStack(alignment: .trailing, spacing: 0) {
            Text(AgentHUDFormatting.remainingPercent(snapshot.primaryLimit?.consumption))
                .font(.perchRowTitle)
                .monospacedDigit()
                .contentTransition(.numericText())
                .animation(
                    Motion.adaptive(Motion.value, reduceMotion: reduceMotion),
                    value: snapshot.consumptionRatio
                )
            countdown
        }
        .accessibilityHidden(true)
    }

    /// Reset geri sayımı — canlı, saniye saniye.
    @ViewBuilder
    private var countdown: some View {
        if let resetsAt = snapshot.resetsAt, resetsAt > .now {
            Text(timerInterval: Date.now...resetsAt, countsDown: true)
                .font(.perchMono)
                .foregroundStyle(.secondary)
        } else if let label = snapshot.primaryLimit?.label {
            Text(label)
                .font(.perchCaption)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: needsAuth eylemi

    private var authAction: some View {
        HStack(spacing: Metrics.grid) {
            if let hint = snapshot.authHint {
                Text(hint)
                    .font(.perchCaption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Button(module.authActionTitle(for: snapshot)) {
                module.performAuthAction(for: snapshot)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(.leading, Metrics.grid * 4.5)
    }

    // MARK: Oturumlar

    @ViewBuilder
    private var sessions: some View {
        let ordered = module.orderedSessions(in: snapshot)
        if !ordered.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(ordered) { session in
                    SessionRow(session: session, highlighted: module.isHighlighted(session))
                }
            }
            .padding(.leading, Metrics.grid * 4.5)
            .animation(Motion.adaptive(Motion.value, reduceMotion: reduceMotion), value: ordered)
        }
    }
}

/// Tek bir agent oturumu: proje adı + süre + durum.
private struct SessionRow: View {
    let session: AgentSession
    let highlighted: Bool

    var body: some View {
        HStack(spacing: Metrics.grid / 2) {
            Image(systemName: session.state.symbolName)
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(color)
                .imageScale(.small)
            Text(session.projectName ?? session.title)
                .font(.perchCaption)
                .fontWeight(highlighted ? .semibold : .regular)
                .lineLimit(1)
            Spacer(minLength: Metrics.grid / 2)
            Text(AgentHUDFormatting.duration(session.duration()))
                .font(.perchMono)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .padding(.horizontal, Metrics.grid / 2)
        .padding(.vertical, 2)
        .background {
            if highlighted {
                RoundedRectangle(cornerRadius: Metrics.cornerInner, style: .continuous)
                    .fill(Color.accentColor.opacity(0.12))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(AgentHUDFormatting.accessibilityLabel(for: session))
        .accessibilityAddTraits(highlighted ? [.isSelected] : [])
    }

    private var color: Color {
        switch session.state {
        case .running: .accentColor
        case .waitingForInput: .orange
        case .finished: .secondary
        }
    }
}
