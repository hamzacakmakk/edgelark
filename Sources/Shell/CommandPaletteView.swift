import AppKit
import SwiftUI

/// Komut paletinin görünümü: arama alanı, süzülmüş liste, ipucu çubuğu.
///
/// Spotlight/Raycast dili ama Perch'in kendi cam yüzeyiyle. Klavye: yazmak arar,
/// ↑/↓ seçer, ↩ çalıştırır, ⎋ kapatır.
struct CommandPaletteView: View {
    @Bindable var model: CommandPaletteModel
    @FocusState private var isFieldFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Listede aynı anda görünen en fazla satır; fazlası kaydırılır.
    private static let visibleRowCount = 7

    var body: some View {
        PerchSurface {
            VStack(alignment: .leading, spacing: 0) {
                field
                if !model.results.isEmpty {
                    Divider().opacity(0.5)
                    list
                } else {
                    empty
                }
                Divider().opacity(0.5)
                hints
            }
        }
        .frame(width: CommandPaletteController.size.width)
        .environment(\.locale, Locale(identifier: "tr_TR"))
        .onAppear { isFieldFocused = true }
        .onExitCommand { model.onDismiss?() }
    }

    // MARK: Arama

    private var field: some View {
        HStack(spacing: Metrics.grid) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField(String(localized: "Perch'te ara"), text: $model.query)
                .textFieldStyle(.plain)
                .font(.title3)
                .focused($isFieldFocused)
                .onSubmit { model.runSelected() }
                .onKeyPress(.downArrow) { model.moveSelection(by: 1); return .handled }
                .onKeyPress(.upArrow) { model.moveSelection(by: -1); return .handled }
        }
        .padding(.horizontal, Metrics.gutter)
        .padding(.vertical, Metrics.grid * 1.5)
    }

    // MARK: Liste

    private var list: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(Array(model.results.enumerated()), id: \.element.id) { index, command in
                        row(command, isSelected: index == model.selection)
                            .id(command.id)
                            .onTapGesture { model.run(command) }
                    }
                }
                .padding(Metrics.grid / 2)
            }
            .frame(height: listHeight)
            .onChange(of: model.selection) {
                guard model.results.indices.contains(model.selection) else { return }
                withAnimation(Motion.adaptive(Motion.value, reduceMotion: reduceMotion)) {
                    proxy.scrollTo(model.results[model.selection].id, anchor: .center)
                }
            }
        }
    }

    private var listHeight: CGFloat {
        let rows = min(model.results.count, Self.visibleRowCount)
        return CGFloat(rows) * (Metrics.rowHeight + 6) + Metrics.grid
    }

    private func row(_ command: PerchCommand, isSelected: Bool) -> some View {
        HStack(spacing: Metrics.grid) {
            Image(systemName: command.symbolName)
                .symbolRenderingMode(.hierarchical)
                .frame(width: Metrics.grid * 2.5)
                .foregroundStyle(isSelected ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
            Text(command.title)
                .font(.perchRowTitle)
                .foregroundStyle(isSelected ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
            if let subtitle = command.subtitle {
                Text(subtitle)
                    .font(.perchCaption)
                    .foregroundStyle(isSelected ? AnyShapeStyle(.white.opacity(0.75)) : AnyShapeStyle(.secondary))
            }
            Spacer(minLength: Metrics.grid)
            if let shortcut = command.shortcut {
                Text(shortcut.displayString)
                    .font(.perchMono)
                    .foregroundStyle(isSelected ? AnyShapeStyle(.white.opacity(0.85)) : AnyShapeStyle(.secondary))
            }
        }
        .padding(.horizontal, Metrics.grid * 1.5)
        .frame(height: Metrics.rowHeight + 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: Metrics.cornerInner, style: .continuous)
                .fill(isSelected ? Color.accentColor : .clear)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    // MARK: Boş ve ipuçları

    private var empty: some View {
        Text(String(localized: "“\(model.query)” ile eşleşen komut yok"))
            .font(.perchCaption)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Metrics.gutter)
            .padding(.vertical, Metrics.grid * 1.5)
    }

    private var hints: some View {
        HStack(spacing: Metrics.grid * 1.5) {
            hint("↑↓", String(localized: "seç"))
            hint("↩", String(localized: "aç"))
            hint("⎋", String(localized: "kapat"))
            Spacer()
            Text("Perch")
                .font(.perchCaption)
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, Metrics.gutter)
        .padding(.vertical, Metrics.grid)
    }

    private func hint(_ key: String, _ label: String) -> some View {
        HStack(spacing: 4) {
            Text(key).font(.perchMono)
            Text(label).font(.perchCaption)
        }
        .foregroundStyle(.secondary)
        .accessibilityElement(children: .combine)
    }
}
