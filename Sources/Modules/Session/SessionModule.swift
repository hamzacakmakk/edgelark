import Observation
import SwiftUI

// MARK: - Modül

/// Oturum (Deep Work) modülü.
///
/// Tek tıkla: Rahatsız Etmeyin kısayolu, Notlar paneli, sayaç; oturum boyunca
/// biten agent'lar, commit'ler ve proje geçişleri olay olarak yazılır. Bitince
/// kısa özet kartı çıkar ve "Notlara ekle" ile o projenin notuna işlenir.
///
/// Shell'in bilmesi gerekenler:
/// - `start()` uygulama açılışında çağrılır (bildirim dinleme + `active.json` kurtarma).
/// - `stop()` kapanışta; süren oturum diskte kalır, sonraki açılışta sorulur.
/// - Panel içeriği kadar yer kaplar; `intrinsicSize` sayaç + beş olay satırı için üst sınırdır.
@MainActor
@Observable
public final class SessionModule: WorkspaceModule {

    // MARK: WorkspaceModule

    public static let id = ModuleID.session
    public let title = String(localized: "Session")
    public let symbolName = "timer"
    public let preferredZones: [Zone] = [Zone(.top, .start)]
    public let intrinsicSize = PanelSize(width: PanelSize.compact.width, height: 320)

    public var peekView: AnyView { AnyView(SessionPeekView(module: self)) }
    public var expandedView: AnyView { AnyView(SessionPanelView(module: self)) }

    // MARK: Durum

    /// Durum makinesi; görünümler bunu okur.
    public let engine: SessionEngine

    /// Panelin yaslandığı kenar — peek şeridinin yönü için. Shell `panelWillAppear` ile verir.
    public var hostEdge: ScreenEdge = .top

    public init(engine: SessionEngine = SessionEngine()) {
        self.engine = engine
    }

    /// Bkz. `SessionPreferences.deinit` — izole deinit zincirinden kaçınılır.
    nonisolated deinit {}

    /// Modülü çalıştırır: bildirimler dinlenir, yarım oturum varsa kurtarma sorulur.
    public func start() {
        engine.start()
    }

    /// Modülü durdurur.
    public func stop() {
        engine.stop()
    }

    public func contextDidChange(_ context: WorkContext) {
        engine.contextDidChange(context)
    }

    /// Komut paleti / kısayol:
    /// - `.primary`: oturum yoksa son seçilen süreyle başlat; varsa duraklat ↔ devam.
    /// - `.named("start")`, `"pause"`, `"resume"`, `"end"`, `"note-edited"`.
    public func handle(_ intent: ModuleIntent) async {
        switch intent {
        case .primary:
            if engine.session == nil {
                engine.begin(plannedDuration: lastPlannedDuration)
            } else {
                engine.togglePause()
            }
        case .named("start"):
            engine.begin(plannedDuration: lastPlannedDuration)
        case .named("pause"):
            engine.pause()
        case .named("resume"):
            engine.resume()
        case .named("end"):
            engine.end()
        case .named("note-edited"):
            engine.record(.noteEdited)
        case .named, .text, .refresh:
            break
        }
    }

    public func panelWillAppear(on edge: ScreenEdge) {
        hostEdge = edge
    }

    /// Tercihlerde hatırlanan planlanan süre.
    private var lastPlannedDuration: TimeInterval? {
        engine.preferences.lastPlannedMinutes.map { TimeInterval($0 * 60) }
    }
}

// MARK: - Peek

/// Kapalıyken kenardaki ipucu: oturum yoksa sade şerit; varsa geçen süre `mm:ss`
/// ve nabız noktası. Planlanan süre dolunca şerit `Motion.confirm` ile bir kez atar.
struct SessionPeekView: View {
    let module: SessionModule

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var bump = false

    var body: some View {
        let engine = module.engine
        Group {
            if let session = engine.session {
                PeekStrip(
                    edge: module.hostEdge,
                    symbol: module.symbolName,
                    tint: session.isPaused ? .secondary : .accentColor,
                    badge: SessionFormatting.clock(engine.elapsed)
                )
                .overlay(alignment: dotAlignment) {
                    PulseDot(active: session.isRunning)
                        .offset(x: dotOffset.width, y: dotOffset.height)
                }
            } else if engine.recovered != nil {
                PeekStrip(edge: module.hostEdge, symbol: module.symbolName, tint: .orange, badge: String(localized: "interrupted"))
            } else {
                PeekStrip(edge: module.hostEdge, symbol: module.symbolName)
            }
        }
        .scaleEffect(bump ? 1.08 : 1)
        .onChange(of: engine.plannedReachedToken) { _, _ in pulseOnce() }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Nabız noktası bilgi baloncuğunun ekran içine bakan köşesinde durur.
    private var dotAlignment: Alignment {
        switch module.hostEdge {
        case .top: .bottomTrailing
        case .bottom: .topTrailing
        case .leading: .bottomTrailing
        case .trailing: .bottomLeading
        }
    }

    private var dotOffset: CGSize {
        switch module.hostEdge {
        case .top, .leading: CGSize(width: 2, height: 2)
        case .bottom: CGSize(width: 2, height: -2)
        case .trailing: CGSize(width: -2, height: 2)
        }
    }

    private func pulseOnce() {
        withAnimation(Motion.adaptive(Motion.confirm, reduceMotion: reduceMotion)) { bump = true }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            withAnimation(Motion.adaptive(Motion.value, reduceMotion: reduceMotion)) { bump = false }
        }
    }
}

/// Süren oturumun nabzı: accent renkli nokta, yavaşça soluyup parlar.
/// Duraklatıldığında sabit ve ikincil renkte; Reduce Motion'da hiç atmaz.
private struct PulseDot: View {
    let active: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dim = false

    var body: some View {
        Circle()
            .fill(active ? Color.accentColor : Color.secondary)
            .frame(width: Metrics.peekThickness, height: Metrics.peekThickness)
            .opacity(dim ? 0.35 : 1)
            .onAppear(perform: restart)
            .onChange(of: active) { _, _ in restart() }
    }

    private func restart() {
        guard active, !reduceMotion else {
            withAnimation(nil) { dim = false }
            return
        }
        dim = false
        withAnimation(.smooth(duration: 1.0).repeatForever(autoreverses: true)) { dim = true }
    }
}

// MARK: - Panel

/// Panel açıkken görünen tam arayüz. Dört hâl: kurtarma, süren oturum, özet, boşta.
struct SessionPanelView: View {
    let module: SessionModule

    var body: some View {
        let engine = module.engine
        PanelChrome(
            title: module.title,
            symbol: module.symbolName,
            subtitle: engine.displayProjectName
        ) {
            Group {
                if let recovered = engine.recovered {
                    RecoveryCard(session: recovered)
                } else if let session = engine.session {
                    ActiveSessionContent(engine: engine, session: session)
                } else if let ended = engine.lastEnded {
                    SummaryCard(session: ended)
                } else {
                    IdleContent(engine: engine)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } actions: {
            SessionActions(engine: engine)
        }
    }
}

// MARK: Boşta

/// Oturum panelinin boşta metinleri.
///
/// Boşta panel "burada ne oluyor" sorusunu bir tık bekliyordu: sayaç durduğunda
/// hiçbir şey yazılmadığını ve başlat deyince ne olacağını söylemek, sessiz bir
/// proje satırından daha çok işe yarıyor.
nonisolated public enum SessionEmptyState {
    /// Süren ya da yeni bitmiş oturum yok.
    /// - Parameters:
    ///   - projectName: Aktif projenin adı; çözümlenmediyse `nil`.
    ///   - hasFocusShortcut: Rahatsız Etmeyin kısayolu kurulu mu?
    ///     (``SessionPreferences/isFocusShortcutConfigured``)
    public static func idle(projectName: String?, hasFocusShortcut: Bool) -> EdgelarkEmptyStateContent {
        EdgelarkEmptyStateContent(
            title: String(localized: "No session"),
            symbol: "timer",
            description: projectName.map {
                String(localized: "Once you start, your commits and finished agents are logged to the \($0) session.")
            } ?? String(localized: "No project detected; the session is saved as general."),
            // Sayaç dönmüyorken hiçbir olay kaydedilmiyor: nokta sönük kalır.
            status: EdgelarkEmptyStateStatus(String(localized: "Timer stopped"), isLive: false),
            hint: hasFocusShortcut
                ? EdgelarkEmptyStateHint(String(localized: "start: Do Not Disturb turns on, the timer runs"), keys: "↩")
                : EdgelarkEmptyStateHint(String(localized: "start the timer"), keys: "↩")
        )
    }
}

/// Oturum yokken: durum, süre seçici ve (gerekirse) hata.
private struct IdleContent: View {
    let engine: SessionEngine

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.grid) {
            EdgelarkEmptyState(SessionEmptyState.idle(
                projectName: engine.context.project?.name,
                hasFocusShortcut: engine.preferences.isFocusShortcutConfigured
            )) {
                PlannedDurationPicker(engine: engine)
            }

            if let message = engine.errorMessage {
                Label(message, systemImage: "exclamationmark.triangle")
                    .font(.edgelarkCaption)
                    .foregroundStyle(.red)
                    .accessibilityLabel("Error: \(message)")
            }
        }
    }
}

/// 25 / 50 / 90 / açık uçlu — segmented. Seçim tercihlere yazılır.
private struct PlannedDurationPicker: View {
    let engine: SessionEngine

    var body: some View {
        Picker("Planned time", selection: selection) {
            ForEach(SessionPreferences.plannedMinuteChoices, id: \.self) { choice in
                Text(SessionFormatting.plannedLabel(choice))
                    .accessibilityLabel(choice.map { String(localized: "\($0) minutes") } ?? String(localized: "Open-ended"))
                    .tag(choice)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
        // Boş durum ortalı; seçici sola yaslıyken panel yamuk duruyordu.
        .frame(maxWidth: .infinity, alignment: .center)
        .accessibilityLabel("Planned time")
    }

    private var selection: Binding<Int?> {
        Binding(
            get: { engine.preferences.lastPlannedMinutes },
            set: { engine.preferences.lastPlannedMinutes = $0 }
        )
    }
}

// MARK: Süren oturum

/// Büyük sayaç, planlanan süre halkası ve son olaylar.
private struct ActiveSessionContent: View {
    let engine: SessionEngine
    let session: WorkSession

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.grid) {
            HStack(alignment: .center, spacing: Metrics.grid) {
                counter
                if session.isPaused {
                    Text("Paused")
                        .font(.edgelarkCaption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                ring
            }
            EventFeed(events: session.recentEvents(limit: 5))
        }
    }

    private var counter: some View {
        Text(SessionFormatting.clock(engine.elapsed))
            .font(.system(.largeTitle, design: .rounded).monospacedDigit())
            .foregroundStyle(session.isPaused ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
            .contentTransition(.numericText())
            .animation(Motion.adaptive(Motion.value, reduceMotion: reduceMotion), value: engine.elapsed)
            .lineLimit(1)
            .accessibilityLabel("Elapsed time")
            .accessibilityValue(SessionFormatting.spokenDuration(engine.elapsed))
            .accessibilityAddTraits(.updatesFrequently)
    }

    @ViewBuilder
    private var ring: some View {
        if let progress = engine.progress, let remaining = engine.remaining {
            UsageRing(
                progress: progress,
                diameter: Metrics.grid * 5,
                lineWidth: 4,
                active: session.isRunning && !session.hasReachedPlannedDuration,
                waiting: session.hasReachedPlannedDuration,
                label: ringLabel(remaining: remaining)
            )
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Planned time")
            .accessibilityValue(ringAccessibilityValue(progress: progress, remaining: remaining))
        }
    }

    /// Halkanın ortasında kalan dakika; dolduysa onay işareti.
    private func ringLabel(remaining: TimeInterval) -> String {
        guard remaining > 0 else { return "✓" }
        return "\(Int((remaining / 60).rounded(.up)))"
    }

    private func ringAccessibilityValue(progress: Double, remaining: TimeInterval) -> String {
        let percent = progress.formatted(.percent.precision(.fractionLength(0)))
        guard remaining > 0 else { return String(localized: "\(percent), planned time is up") }
        return String(localized: "\(percent), \(SessionFormatting.duration(remaining)) left")
    }
}

/// Son olaylar, en yeniden eskiye; zamanlar göreli ve kendiliğinden güncellenir.
private struct EventFeed: View {
    let events: [SessionEvent]

    var body: some View {
        HuggingScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(events) { event in
                    EdgelarkRow(event.kind.localizedDescription, symbol: event.kind.symbolName) {
                        Text(event.at, style: .relative)
                            .font(.edgelarkMono)
                            .lineLimit(1)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Events")
    }
}

// MARK: Özet

/// Oturum bitince: süre, commit sayısı, biten agent sayısı.
private struct SummaryCard: View {
    let session: WorkSession

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.grid / 2) {
            HStack(spacing: Metrics.grid * 2) {
                Stat(value: SessionFormatting.duration(session.elapsed()), label: String(localized: "focus"), symbol: "timer")
                Stat(value: "\(session.commitCount)", label: String(localized: "commits"), symbol: "arrow.triangle.branch")
                Stat(value: "\(session.finishedAgentCount)", label: String(localized: "agents"), symbol: "checkmark.circle")
            }
            Text(subtitle)
                .font(.edgelarkCaption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Session summary")
    }

    private var subtitle: String {
        var parts: [String] = []
        if let project = session.currentProjectName, !project.isEmpty { parts.append(project) }
        if let reason = session.endReason { parts.append(reason.localizedName) }
        return parts.joined(separator: " · ")
    }
}

/// Özet kartındaki tek istatistik: değer üstte, etiket altta.
private struct Stat: View {
    let value: String
    let label: String
    let symbol: String

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.grid / 4) {
            Text(value)
                .font(.system(.title3, design: .rounded).monospacedDigit())
                .lineLimit(1)
            Label(label, systemImage: symbol)
                .font(.edgelarkCaption)
                .foregroundStyle(.secondary)
                .labelStyle(.titleAndIcon)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(value)
    }
}

// MARK: Kurtarma

/// Açılışta `active.json` bulunduysa: "Devam et / Bitir" sorusu.
private struct RecoveryCard: View {
    let session: WorkSession

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.grid / 2) {
            Label("Interrupted session", systemImage: "exclamationmark.triangle")
                .font(.edgelarkRowTitle)
                .symbolRenderingMode(.hierarchical)
            Text(detail)
                .font(.edgelarkCaption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Text("This session was running when Edgelark quit. Pick up where you left off?")
                .font(.edgelarkCaption)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private var detail: String {
        var parts: [String] = []
        if let project = session.currentProjectName, !project.isEmpty { parts.append(project) }
        parts.append(session.startedAt.formatted(date: .abbreviated, time: .shortened))
        parts.append(SessionFormatting.duration(session.elapsed(at: session.lastActivityAt)))
        return parts.joined(separator: " · ")
    }
}

// MARK: Eylem çubuğu

/// Alt eylem çubuğu: hâle göre Başla / Duraklat–Devam / Bitir / Notlara ekle.
private struct SessionActions: View {
    let engine: SessionEngine

    @State private var showsShortcutHint = false

    var body: some View {
        if engine.recovered != nil {
            Spacer(minLength: 0)
            Button("End") { engine.discardRecovered() }
                .accessibilityLabel("End the interrupted session")
            Button("Pick Up") { engine.resumeRecovered() }
                .edgelarkPrimaryAction()
                .accessibilityLabel("Pick up the interrupted session")
        } else if let session = engine.session {
            statusLabel
            Spacer(minLength: 0)
            Button(session.isPaused ? String(localized: "Resume") : String(localized: "Pause")) { engine.togglePause() }
                .accessibilityLabel(session.isPaused ? String(localized: "Resume the session") : String(localized: "Pause the session"))
            Button("End") { engine.end() }
                .edgelarkPrimaryAction(session.hasReachedPlannedDuration)
                .accessibilityLabel("End the session")
        } else if engine.lastEnded != nil {
            statusLabel
            Spacer(minLength: 0)
            Button("OK") { engine.dismissSummary() }
                .accessibilityLabel("Close summary")
            Button {
                engine.appendLastSessionToNotes()
            } label: {
                Label("Add to Notes", systemImage: "note.text.badge.plus")
            }
            .edgelarkPrimaryAction()
            .accessibilityLabel("Add the summary to Notes")
        } else {
            if engine.needsFocusShortcutHint {
                Button {
                    showsShortcutHint.toggle()
                } label: {
                    Label("Connect a Shortcut for Focus", systemImage: "moon")
                }
                .font(.edgelarkCaption)
                .accessibilityLabel("Connect a Shortcut for Focus")
                .accessibilityHint("Shows how to set up the Do Not Disturb shortcut")
                .popover(isPresented: $showsShortcutHint, arrowEdge: .bottom) {
                    FocusShortcutPopover(engine: engine)
                }
            }
            Spacer(minLength: 0)
            Button("Start") {
                let minutes = engine.preferences.lastPlannedMinutes
                engine.begin(plannedDuration: minutes.map { TimeInterval($0 * 60) })
            }
            .edgelarkPrimaryAction()
            .keyboardShortcut(.defaultAction)
            .accessibilityLabel("Start the session")
        }
    }

    @ViewBuilder
    private var statusLabel: some View {
        if let message = engine.errorMessage {
            Label(message, systemImage: "exclamationmark.triangle")
                .font(.edgelarkCaption)
                .foregroundStyle(.red)
                .lineLimit(1)
                .accessibilityLabel("Error: \(message)")
        } else if let message = engine.statusMessage {
            Text(message)
                .font(.edgelarkCaption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }
}

// MARK: Kısayol ipucu

/// "Focus için bir Kısayol bağla" popover'ı: üç satır tarif + `shortcuts list` seçici.
private struct FocusShortcutPopover: View {
    let engine: SessionEngine

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.grid) {
            Text("Shortcut for Do Not Disturb")
                .font(.edgelarkPanelTitle)
                .accessibilityAddTraits(.isHeader)

            VStack(alignment: .leading, spacing: Metrics.grid / 2) {
                ForEach(Array(FocusShortcuts.setupInstructions.enumerated()), id: \.offset) { index, line in
                    Text("\(index + 1). \(line)")
                        .font(.edgelarkCaption)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Divider()

            if !engine.isShortcutsToolAvailable {
                Label("The `shortcuts` tool wasn't found", systemImage: "exclamationmark.triangle")
                    .font(.edgelarkCaption)
                    .foregroundStyle(.secondary)
            } else if engine.availableShortcuts.isEmpty {
                Text(engine.isLoadingShortcuts
                    ? String(localized: "Listing shortcuts…")
                    : String(localized: "There are no shortcuts yet; set one up with the steps above."))
                    .font(.edgelarkCaption)
                    .foregroundStyle(.secondary)
            } else {
                Picker("Shortcut", selection: nameBinding) {
                    Text("None selected").tag("")
                    ForEach(engine.availableShortcuts, id: \.self) { name in
                        Text(name).tag(name)
                    }
                }
                .pickerStyle(.menu)
                .accessibilityLabel("Choose a shortcut")
            }

            TextField("Shortcut name", text: nameBinding)
                .textFieldStyle(.roundedBorder)
                .font(.edgelarkRowTitle)
                .accessibilityLabel("Shortcut name")

            HStack {
                Spacer(minLength: 0)
                Button {
                    Task { await engine.refreshShortcuts() }
                } label: {
                    Label("Refresh list", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                .font(.edgelarkCaption)
                .disabled(engine.isLoadingShortcuts || !engine.isShortcutsToolAvailable)
            }
        }
        .padding(Metrics.gutter)
        .frame(width: 320)
        .task { await engine.refreshShortcuts() }
    }

    private var nameBinding: Binding<String> {
        Binding(
            get: { engine.preferences.focusShortcutName },
            set: { engine.preferences.focusShortcutName = $0 }
        )
    }
}
