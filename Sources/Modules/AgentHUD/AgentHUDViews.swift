import SwiftUI

// MARK: - Biçimlendirme

/// Agent HUD'ın metin biçimlendiricileri. Tümü Türkçe ve kısa.
nonisolated public enum AgentHUDFormatting {

    /// Süreyi "42 sn" / "12 dk" / "2 sa 5 dk" biçiminde yazar.
    public static func duration(_ interval: TimeInterval) -> String {
        let seconds = Int(max(0, interval))
        if seconds < 60 { return String(localized: "\(seconds) s") }
        let minutes = seconds / 60
        if minutes < 60 { return String(localized: "\(minutes) min") }
        let hours = minutes / 60
        let rest = minutes % 60
        return rest == 0 ? String(localized: "\(hours) h") : String(localized: "\(hours) h \(rest) min")
    }

    /// Kalan yüzde metni; ölçüm yoksa "—".
    public static func remainingPercent(_ consumption: Consumption?) -> String {
        guard let consumption else { return "—" }
        return String(localized: "\(consumption.remainingPercent)%")
    }

    /// VoiceOver için halka değeri: yüzde + sıfırlanmaya kalan.
    public static func accessibilityValue(for limit: UsageLimit?, now: Date = .now) -> String {
        guard let limit else { return String(localized: "not measured") }
        var parts: [String] = []
        if limit.isUnlimited {
            parts.append(String(localized: "unlimited"))
        } else if let consumption = limit.consumption {
            parts.append(String(localized: "\(consumption.remainingPercent) percent left"))
        } else {
            parts.append(String(localized: "not measured"))
        }
        if let remaining = limit.window.timeRemaining(at: now) {
            parts.append(String(localized: "resets in \(duration(remaining))"))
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

    /// Son yoklamanın ne kadar önce olduğu: "az önce" / "24 sn önce" / "3 dk önce".
    /// Tarih yoksa `nil` — uydurma "az önce" yazılmaz.
    public static func freshness(since date: Date?, now: Date = .now) -> String? {
        guard let date else { return nil }
        let elapsed = max(0, now.timeIntervalSince(date))
        if elapsed < 5 { return String(localized: "just now") }
        return String(localized: "\(duration(elapsed)) ago")
    }

    /// Sıfırlanmaya kalan süre, saat:dakika:saniye ("2:13:00"); bir günü aşarsa
    /// önüne gün gelir ("3 g 2:13:00"). Saniye saniye azalır — hareket değil, metin.
    public static func countdown(_ remaining: TimeInterval) -> String {
        let total = Int(max(0, remaining))
        let days = total / 86400
        let hours = (total % 86400) / 3600
        let minutes = (total % 3600) / 60
        let seconds = total % 60
        let clock = String(format: "%d:%02d:%02d", hours, minutes, seconds)
        return days > 0 ? String(localized: "\(days) d \(clock)") : clock
    }

    /// Bekleyen oturum alt yazısı: "proje · 4 dk bekliyor". Bekleme süresi son
    /// etkinlikten (`updatedAt`) sayılır. Proje adı başlıkla aynıysa yinelenmez.
    public static func waitingSubtitle(for session: AgentSession, now: Date = .now) -> String {
        let waited = duration(max(0, now.timeIntervalSince(session.updatedAt)))
        if let project = session.projectName, project != session.title {
            return String(localized: "\(project) · waiting \(waited)")
        }
        return String(localized: "waiting \(waited)")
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

/// Kapalı hâlde kenarda görünen şerit: çipin içinde sağlayıcı başına 14 pt halka.
/// Koşan oturum varsa halkada dönen yay, girdi bekleyen varsa kehribar nabız.
/// Yanıt bekleyen oturum varsa şerit **turuncu** olur ve çipe bekleyen adedi
/// eklenir — kullanıcı panele bakmadan "biri seni bekliyor"u görsün.
/// Geometri diğer modüllerle aynı (`PeekStripLayout`).
struct AgentHUDPeekView: View {
    let module: AgentHUDModule

    var body: some View {
        let snapshots = module.visibleSnapshots
        let waiting = module.waitingSessions.count
        let approvals = module.approvals.pending.count
        Group {
            if approvals > 0 {
                PeekStripLayout(edge: module.hostEdge, tint: .orange, activity: .idle) {
                    Image(systemName: "hand.raised.fill")
                        .foregroundStyle(.orange)
                    EdgelarkBadge("\(approvals)", tint: .orange)
                }
            } else if snapshots.isEmpty {
                PeekStrip(edge: module.hostEdge, symbol: module.symbolName)
            } else {
                PeekStripLayout(
                    edge: module.hostEdge,
                    tint: tint(for: snapshots, waiting: waiting),
                    activity: AgentHUDPeekActivity.resolve(
                        hasRunningSession: snapshots.contains { $0.hasRunningSession },
                        livePeekEnabled: module.showsLivePeek
                    )
                ) {
                    ForEach(snapshots, id: \.providerID) { snapshot in
                        ProviderGauge(
                            ratio: snapshot.consumptionRatio,
                            diameter: 14,
                            lineWidth: 2,
                            active: snapshot.hasRunningSession,
                            waiting: snapshot.hasWaitingSession,
                            tint: snapshot.status.needsAttention ? .secondary : .accentColor
                        )
                    }
                    if waiting > 0 {
                        EdgelarkBadge("\(waiting)", tint: .orange)
                    }
                }
            }
        }
    }

    /// Bekleyen varsa turuncu (bekleme semantiği); koşan varsa accent; yoksa ikincil.
    private func tint(for snapshots: [ProviderSnapshot], waiting: Int) -> Color {
        if waiting > 0 { return .orange }
        return snapshots.contains { $0.hasRunningSession } ? .accentColor : .secondary
    }
}

// MARK: - Şerit canlılığı

/// Kenar şeridinin ne zaman canlanacağına karar verir.
///
/// Kural tek cümle: **en az bir agent koşuyorsa** şerit canlanır. Bekleme durumu
/// bunu bastırmaz — ikisi ayrı sinyaldir ve ayrı kanaldan konuşur: *renk* dikkat
/// ister ("seni bekliyor", turuncu), *hareket* iş sürdüğünü söyler. Aynı anda ikisi
/// birden doğru olabilir.
///
/// Saf tutuluyor ki testlenebilsin; görünüm yalnız çiziyor.
nonisolated public enum AgentHUDPeekActivity {
    /// - Parameters:
    ///   - hasRunningSession: Görünen sağlayıcılardan birinde koşan oturum var mı?
    ///   - livePeekEnabled: Kullanıcı tercihi (Ayarlar › Modüller).
    public static func resolve(hasRunningSession: Bool, livePeekEnabled: Bool) -> PeekActivity {
        guard livePeekEnabled, hasRunningSession else { return .idle }
        return .running
    }
}

// MARK: - Boş durum

/// Agent HUD'ın boş panel metinleri.
///
/// "Sağlayıcı yok" iki ayrı durumu tek cümleye sıkıştırıyordu: hiç agent
/// çalışmamış olabilir ya da kullanıcı hepsini kendi gizlemiş olabilir. İkincisinde
/// yapılacak şey bellidir ve söylenmeli.
nonisolated public enum AgentHUDEmptyState {
    /// - Parameters:
    ///   - explicitlyHiddenCount: Kullanıcının elle gizlediği sağlayıcı sayısı.
    ///   - isWatching: ``AgentHUDModule/isWatching`` — yoklama ve dosya izleme ayakta mı?
    public static func content(explicitlyHiddenCount: Int, isWatching: Bool) -> EdgelarkEmptyStateContent {
        let status = isWatching
            ? EdgelarkEmptyStateStatus(String(localized: "Checking providers"), isLive: true)
            : EdgelarkEmptyStateStatus(String(localized: "Checks stopped"), isLive: false)

        guard explicitlyHiddenCount == 0 else {
            return EdgelarkEmptyStateContent(
                title: String(localized: "All providers are hidden"),
                symbol: "eye.slash",
                description: String(localized: "You've hidden \(explicitlyHiddenCount) providers."),
                status: status,
                // Yön bildiren söz yok: eylem çubuğu panelin durduğu kenara göre
                // yer değiştiriyor, "alttaki menü" her yerleşimde doğru değil.
                hint: EdgelarkEmptyStateHint(String(localized: "bring them back from the + menu"))
            )
        }
        return EdgelarkEmptyStateContent(
            title: String(localized: "No agents running"),
            symbol: "circle.hexagongrid",
            description: String(localized: "Run Claude Code, Codex or Copilot and your quota and live sessions show up here."),
            status: status,
            hint: EdgelarkEmptyStateHint(String(localized: "pin a provider from the + menu"))
        )
    }
}

// MARK: - Expanded

/// Panel açıkken görünen tam arayüz.
///
/// Sıra: en üstte (varsa) **yanıt bekleyen oturumlar**, altında kaydırılabilir
/// sağlayıcı bölümleri. Süre metinleri (geri sayım, oturum süresi, bekleme süresi)
/// tek bir `TimelineView` ile saniyede bir yenilenir; panel kapanınca durur.
/// Reduce Motion'dan bağımsızdır — hareket değil, metin.
struct AgentHUDPanelView: View {
    let module: AgentHUDModule

    var body: some View {
        PanelChrome(
            title: module.title,
            symbol: module.symbolName,
            subtitle: module.context.project?.name
        ) {
            let visible = module.visibleSnapshots
            if !module.approvals.pending.isEmpty {
                TimelineView(.periodic(from: .now, by: 1)) { timeline in
                    ApprovalSection(center: module.approvals, now: timeline.date)
                }
            }
            if visible.isEmpty {
                EdgelarkEmptyState(AgentHUDEmptyState.content(
                    explicitlyHiddenCount: module.explicitlyHiddenSnapshots.count,
                    isWatching: module.isWatching
                ))
            } else {
                TimelineView(.periodic(from: .now, by: 1)) { timeline in
                    let now = timeline.date
                    let waiting = module.waitingSessions
                    VStack(alignment: .leading, spacing: Metrics.grid * 1.5) {
                        if !waiting.isEmpty {
                            WaitingSection(module: module, sessions: waiting, now: now)
                        }
                        HuggingScrollView {
                            VStack(alignment: .leading, spacing: Metrics.grid * 1.5) {
                                ForEach(visible, id: \.providerID) { snapshot in
                                    ProviderSection(module: module, snapshot: snapshot, now: now)
                                }
                            }
                        }
                    }
                }
            }
        } actions: {
            ProviderVisibilityMenu(module: module)
            if let message = module.transientMessage {
                Text(message)
                    .font(.edgelarkCaption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            FreshnessCaption(module: module)
            Button {
                Task { await module.handle(.refresh) }
            } label: {
                Label("Refresh all", systemImage: "arrow.clockwise")
            }
            .help("Check every provider again")
        }
    }
}

/// "Tümünü yenile"nin yanındaki tazelik yazısı: "az önce" / "24 sn önce". Panel
/// açıkken saniyede bir yenilenir; yoklama sürerken String(localized: "refreshing…"). Hiç okuma
/// yoksa hiçbir şey yazmaz — uydurma "az önce" olmaz.
private struct FreshnessCaption: View {
    let module: AgentHUDModule

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { timeline in
            if let text = caption(at: timeline.date) {
                Text(text)
                    .font(.edgelarkCaption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .accessibilityLabel("Last refreshed: \(text)")
            }
        }
    }

    private func caption(at now: Date) -> String? {
        if !module.store.refreshing.isEmpty { return String(localized: "refreshing…") }
        return AgentHUDFormatting.freshness(since: module.lastRefreshedAt, now: now)
    }
}

// MARK: - Yanıt bekleyenler

/// Panelin en üstü: kullanıcıdan yanıt bekleyen oturumlar. Yalnız bekleyen varsa
/// çizilir. Turuncu, bekleme semantiğidir — `UsageRing`'in nabzıyla aynı renk.
/// VoiceOver'da bölüm başlığı + satırlar; satıra tıklamak oturumun uygulamasını
/// öne alır.
private struct WaitingSection: View {
    let module: AgentHUDModule
    let sessions: [AgentSession]
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Başlık büyük harfle yazıldı: `textCase(.uppercase)` yerel ayara göre
            // "İ"yi "I" yapabilir; Türkçe noktalı İ korunmalı.
            EdgelarkSectionHeader(String(localized: "WAITING FOR YOU")) {
                EdgelarkBadge("\(sessions.count)", tint: .orange)
            }
            ForEach(sessions) { session in
                WaitingRow(module: module, session: session, now: now)
            }
        }
        .accessibilityElement(children: .contain)
    }
}

/// Bekleyen tek oturum: turuncu el, oturum adı, "proje · ne kadardır bekliyor",
/// sağda sağlayıcı adı. Tıklama → barındıran uygulama (yoksa Terminal) öne gelir.
private struct WaitingRow: View {
    let module: AgentHUDModule
    let session: AgentSession
    let now: Date

    var body: some View {
        let provider = module.store.displayName(for: session.providerID)
        let subtitle = AgentHUDFormatting.waitingSubtitle(for: session, now: now)
        Button {
            module.activateHost(of: session)
        } label: {
            EdgelarkRow(session.title, symbol: "hand.raised.fill", symbolTint: .orange, subtitle: subtitle) {
                Text(provider)
                    .font(.edgelarkCaption)
            }
        }
        .buttonStyle(.plain)
        .help("Bring the \(provider) session forward")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(session.title), \(subtitle), \(provider)")
        .accessibilityHint("Brings the session's app forward")
        .accessibilityAddTraits(.isButton)
    }
}

/// Alt çubuktaki "+" menüsü: sağlayıcıları göster/gizle. Kurulu olmayanlar
/// varsayılan gizlidir; kullanıcı istediğini ekler, istemediğini çıkarır.
private struct ProviderVisibilityMenu: View {
    let module: AgentHUDModule

    var body: some View {
        Menu {
            Section("Shown") {
                ForEach(module.visibleSnapshots, id: \.providerID) { snapshot in
                    Button {
                        module.setProvider(snapshot.providerID, visible: false)
                    } label: {
                        Label(module.store.displayName(for: snapshot.providerID), systemImage: "checkmark")
                    }
                }
            }
            if !module.hiddenSnapshots.isEmpty {
                Section("Add") {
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
            Label("Providers", systemImage: "plus.circle")
                .labelStyle(.iconOnly)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Add or hide providers")
        .accessibilityLabel("Add or hide providers")
    }

    private func hiddenTitle(for snapshot: ProviderSnapshot) -> String {
        let name = module.store.displayName(for: snapshot.providerID)
        if case .needsAuth = snapshot.status { return String(localized: "\(name) — sign-in needed") }
        return name
    }
}

/// Tek bir sağlayıcının bölümü: halka + ad + kalan + geri sayım + oturumlar.
/// `now` üstteki `TimelineView`'dan gelir; geri sayım ve süreler ona göre yazılır.
private struct ProviderSection: View {
    let module: AgentHUDModule
    let snapshot: ProviderSnapshot
    let now: Date

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.grid / 2) {
            header
            if case .needsAuth = snapshot.status { authAction }
            if let note = snapshot.note, !note.isEmpty {
                Text(note)
                    .font(.edgelarkCaption)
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

                EdgelarkRow(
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
        .help("Check again")
        .accessibilityHint("Checks this provider again")
    }

    /// Alt satır: verinin kaynağı + durum özeti. Resmî (satıcı API'si) veride kaynak
    /// yazılmaz; yerel loglardan tahmin ediliyorsa "tahmini", elle girildiyse "elle".
    private var subtitle: String {
        var parts: [String] = []
        switch snapshot.fidelity {
        case .official: break
        case .derived: parts.append(String(localized: "estimated"))
        case .manual: parts.append(String(localized: "manual"))
        }
        if let summary = snapshot.status.localizedSummary { parts.append(summary) }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private var trailing: some View {
        VStack(alignment: .trailing, spacing: 0) {
            Text(AgentHUDFormatting.remainingPercent(snapshot.primaryLimit?.consumption))
                .font(.edgelarkRowTitle)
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

    /// Reset geri sayımı — canlı, saniye saniye (`now` TimelineView'dan).
    @ViewBuilder
    private var countdown: some View {
        if let resetsAt = snapshot.resetsAt, resetsAt > now {
            Text(AgentHUDFormatting.countdown(resetsAt.timeIntervalSince(now)))
                .font(.edgelarkMono)
                .foregroundStyle(.secondary)
        } else if let label = snapshot.primaryLimit?.label {
            Text(label)
                .font(.edgelarkCaption)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: needsAuth eylemi

    private var authAction: some View {
        HStack(spacing: Metrics.grid) {
            if let hint = snapshot.authHint {
                Text(hint)
                    .font(.edgelarkCaption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Button(module.authActionTitle(for: snapshot)) {
                module.performAuthAction(for: snapshot)
            }
            .buttonStyle(.borderless)
            .tint(.accentColor)
            .font(.edgelarkCaption)
        }
        .padding(.leading, Self.sessionIndent)
    }

    // MARK: Oturumlar

    @ViewBuilder
    private var sessions: some View {
        let ordered = module.orderedSessions(in: snapshot)
        if !ordered.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(ordered) { session in
                    SessionRow(session: session, highlighted: module.isHighlighted(session), now: now)
                }
            }
            .padding(.leading, Self.sessionIndent)
            .animation(Motion.adaptive(Motion.value, reduceMotion: reduceMotion), value: ordered)
        }
    }

    /// Oturum satırları sağlayıcı adının sütununa hizalanır: halka (28) + aralık (8),
    /// satırın kendi 4 pt vurgu payı düşülür.
    private static let sessionIndent: CGFloat = 28 + Metrics.grid - Metrics.grid / 2
}

/// Tek bir agent oturumu: durum simgesi + proje adı + süre. `EdgelarkRow` dili;
/// yanıt bekleyen satır turuncu, aktif projeye ait satır accent vurgusuyla ayrılır
/// (aynı desen: soluk dolgu). Bekleme öncelikli — daha acil.
private struct SessionRow: View {
    let session: AgentSession
    let highlighted: Bool
    let now: Date

    var body: some View {
        EdgelarkRow(
            session.projectName ?? session.title,
            symbol: session.state.symbolName,
            symbolTint: color
        ) {
            Text(AgentHUDFormatting.duration(session.duration(at: now)))
                .font(.edgelarkMono)
        }
        .fontWeight(highlighted ? .semibold : .regular)
        .padding(.horizontal, Metrics.grid / 2)
        .background {
            if let emphasis {
                RoundedRectangle(cornerRadius: Metrics.cornerInner, style: .continuous)
                    .fill(emphasis.opacity(0.12))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(AgentHUDFormatting.accessibilityLabel(for: session, now: now))
        .accessibilityAddTraits(highlighted ? [.isSelected] : [])
    }

    /// Satır zemini: bekliyorsa turuncu, aktif projeyse accent, yoksa yok.
    private var emphasis: Color? {
        if session.state == .waitingForInput { return .orange }
        return highlighted ? .accentColor : nil
    }

    private var color: Color {
        switch session.state {
        case .running: .accentColor
        case .waitingForInput: .orange
        case .finished: .secondary
        }
    }
}
