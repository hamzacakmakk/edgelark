import SwiftUI

// MARK: - İzin isteği bölümü

/// Agent'lar panelinin en üstü: Claude Code'un sorduğu izinler. Yalnız bekleyen
/// istek varsa çizilir. İlk istek kart olarak açık durur, diğerleri sırada
/// bekler; karar verilince sıradaki öne gelir.
struct ApprovalSection: View {
    let center: ApprovalCenter
    let now: Date

    var body: some View {
        let pending = center.pending
        if let first = pending.first {
            VStack(alignment: .leading, spacing: Metrics.grid / 2) {
                // Büyük harfle yazıldı: Türkçe noktalı İ korunmalı.
                EdgelarkSectionHeader(String(localized: "NEEDS PERMISSION")) {
                    EdgelarkBadge("\(pending.count)", tint: .orange)
                }
                ApprovalCard(center: center, request: first, now: now)
                    .id(first.id)
                    .transition(.asymmetric(insertion: .move(edge: .top).combined(with: .opacity), removal: .opacity))
                if pending.count > 1 {
                    Text("\(pending.count - 1) more requests waiting")
                        .font(.edgelarkCaption)
                        .foregroundStyle(.secondary)
                }
            }
            .animation(Motion.panel, value: first.id)
            .accessibilityElement(children: .contain)
        }
    }
}

/// Tek izin isteği: ne istiyor, nerede, riskli mi; Onayla / Reddet / hep izin ver.
private struct ApprovalCard: View {
    let center: ApprovalCenter
    let request: ApprovalRequest
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.grid) {
            header
            Text(request.detail)
                .font(.system(.callout, design: .monospaced))
                .lineLimit(6)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Metrics.grid)
                .background(RoundedRectangle(cornerRadius: Metrics.cornerInner / 1.5, style: .continuous).fill(.quaternary.opacity(0.6)))
            if let note = request.note, !note.isEmpty {
                Text(note)
                    .font(.edgelarkCaption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            if let risk = request.risk {
                Label("Careful: \(risk)", systemImage: "exclamationmark.triangle.fill")
                    .font(.edgelarkCaption.weight(.semibold))
                    .foregroundStyle(.red)
            }
            actions
        }
        .padding(Metrics.grid * 1.25)
        .background(
            RoundedRectangle(cornerRadius: Metrics.cornerInner, style: .continuous)
                .fill((request.risk == nil ? Color.orange : Color.red).opacity(0.10))
        )
        .overlay(
            RoundedRectangle(cornerRadius: Metrics.cornerInner, style: .continuous)
                .strokeBorder((request.risk == nil ? Color.orange : Color.red).opacity(0.28), lineWidth: Metrics.hairline)
        )
    }

    private var header: some View {
        HStack(spacing: Metrics.grid) {
            Image(systemName: Self.symbol(for: request.payload.toolName))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(request.risk == nil ? Color.orange : Color.red)
                .frame(width: Metrics.symbolColumn)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text(request.title)
                    .font(.edgelarkRowTitle.weight(.semibold))
                Text(subtitle)
                    .font(.edgelarkCaption)
                    .foregroundStyle(.secondary)
            }
            .lineLimit(1)
            Spacer(minLength: Metrics.grid)
            Text(AgentHUDFormatting.duration(now.timeIntervalSince(request.receivedAt)))
                .font(.edgelarkCaption.monospacedDigit())
                .foregroundStyle(.secondary)
        }
    }

    private var subtitle: String {
        [request.projectName, "Claude Code"].compactMap { $0 }.joined(separator: " · ")
    }

    private var actions: some View {
        VStack(alignment: .leading, spacing: Metrics.grid / 2) {
            HStack(spacing: Metrics.grid) {
                Button("Deny", role: .cancel) { center.deny(request) }
                    .keyboardShortcut(.delete, modifiers: .command)
                    .help("Deny (⌘⌫)")
                Button("Answer in terminal") { center.passToTerminal(request) }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .help("Edgelark stays out of it; Claude Code asks in the terminal")
                Spacer(minLength: 0)
                Button("Approve") { center.allow(request) }
                    .keyboardShortcut(.return, modifiers: .command)
                    .buttonStyle(.borderedProminent)
                    .tint(request.risk == nil ? .accentColor : .red)
                    .help("Approve (⌘↩)")
            }
            .controlSize(.small)
            if let scope = request.scope {
                Button {
                    center.allowAlways(request)
                } label: {
                    Label("Always allow this session: \(scope.label)", systemImage: "checkmark.circle")
                        .lineLimit(1)
                }
                .buttonStyle(.borderless)
                .font(.edgelarkCaption)
                .foregroundStyle(.secondary)
                .help("Requests in the same scope are approved without asking until this Claude Code session ends")
            }
        }
    }

    private static func symbol(for tool: String) -> String {
        switch tool {
        case "Bash": "terminal"
        case "Edit", "MultiEdit", "Write", "NotebookEdit": "pencil.line"
        case "Read", "Glob", "Grep": "doc.text.magnifyingglass"
        case "WebFetch", "WebSearch": "globe"
        case "Task", "Agent": "person.2"
        case "ExitPlanMode": "list.bullet.clipboard"
        default: tool.hasPrefix("mcp__") ? "puzzlepiece.extension" : "hand.raised.fill"
        }
    }
}

// MARK: - Ayarlar

/// Ayarlar › Modüller › Agent'lar: kancayı kur/kaldır ve terminal tercihi.
struct ApprovalSettingsRows: View {
    @Bindable var preferences: AgentHUDPreferences
    /// İlk çizimde bellekteki son durum; disk `task` içinde, ana iş parçacığı
    /// dışında okunur.
    @State private var installed = ClaudeHookInstaller.shared.lastKnownInstalled ?? false
    @State private var error: String?

    var body: some View {
        // `set: setInstalled` (yöntem başvurusu) Swift 6 derleyicisini IRGen'de
        // çökertiyor; kapanışla sarılır.
        Toggle(isOn: Binding(get: { installed }, set: { value in setInstalled(value) })) {
            Text(String(localized: "Approve Claude Code Permissions from Edgelark"))
            Text(String(localized: "When Claude Code asks for permission, the question drops down from the notch. Adds a single hook to ~/.claude/settings.json and removes it when you turn this off. If Edgelark isn't running, Claude Code asks in the terminal."))
        }
        .task { installed = await ClaudeHookInstaller.shared.refreshInstalled() }
        if installed {
            Toggle(isOn: $preferences.approvalsStayInFrontmostTerminal) {
                Text(String(localized: "Ask in the Terminal When It's in Front"))
                Text(String(localized: "If you're already looking at the agent's terminal, the question appears there instead of the panel."))
            }
        }
        if let error {
            Text(error)
                .font(.edgelarkCaption)
                .foregroundStyle(.red)
        }
    }

    private func setInstalled(_ value: Bool) {
        do {
            if value {
                try ClaudeHookInstaller.shared.install()
            } else {
                try ClaudeHookInstaller.shared.uninstall()
            }
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
        installed = ClaudeHookInstaller.shared.isInstalled
    }
}
