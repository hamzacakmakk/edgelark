#if DEBUG
import SwiftUI

/// Panel iskeleti. Kenar `\.edgelarkScreenEdge` ile verilir; alt kenarda başlık ve
/// eylem çubuğu yer değiştirir, yan kenarlarda eylemler kenara doğru hizalanır.
private struct PanelChromeSample: View {
    let edge: ScreenEdge

    var body: some View {
        PanelChrome(title: "Agent HUD", symbol: "bird", subtitle: "edgelark · main") {
            VStack(spacing: Metrics.grid) {
                EdgelarkRow("Claude Code", symbol: "sparkles") {
                    UsageRing(progress: 0.42, diameter: 20, lineWidth: 2.5, active: true)
                }
                EdgelarkRow("Codex", symbol: "chevron.left.forwardslash.chevron.right") {
                    UsageRing(progress: 0.78, diameter: 20, lineWidth: 2.5, waiting: true)
                }
            }
        } actions: {
            Button("Refresh") {}
            Button("Settings…") {}
        }
        .buttonStyle(.accessoryBar)
        .edgelarkScreenEdge(edge)
        .frame(width: PanelSize.compact.width)
        .padding(Metrics.gutter * 2)
    }
}

#Preview("PanelChrome — top edge") {
    PanelChromeSample(edge: .top)
}

#Preview("PanelChrome — bottom edge") {
    PanelChromeSample(edge: .bottom)
}

#Preview("PanelChrome — left edge") {
    PanelChromeSample(edge: .leading)
}

#Preview("PanelChrome — no actions") {
    PanelChrome(title: String(localized: "Notes"), symbol: "note.text", subtitle: "matchcut") {
        Text("Escape saves and closes.")
            .font(.edgelarkCaption)
            .foregroundStyle(.secondary)
    }
    .frame(width: PanelSize.compact.width)
    .padding(Metrics.gutter * 2)
}
#endif
