#if DEBUG
import SwiftUI

/// Halkanın tüm durumları yan yana: boş, yarı, dolu, koşuyor, bekliyor, etiketli.
private struct UsageRingGallery: View {
    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.gutter) {
            HStack(spacing: Metrics.gutter) {
                UsageRing(progress: 0)
                UsageRing(progress: 0.42)
                UsageRing(progress: 0.87, tint: .orange)
                UsageRing(progress: 1)
            }

            HStack(spacing: Metrics.gutter) {
                UsageRing(progress: 0.35, active: true)
                UsageRing(progress: 0.35, waiting: true)
                UsageRing(progress: 0.62, active: true, waiting: true)
            }

            HStack(spacing: Metrics.gutter) {
                UsageRing(progress: 0.68, diameter: 56, lineWidth: 5, label: "68%")
                UsageRing(progress: 0.2, diameter: 56, lineWidth: 5, active: true, label: "2h")
            }
        }
        .padding(Metrics.gutter * 2)
    }
}

#Preview("UsageRing — durumlar") {
    UsageRingGallery()
}

#Preview("UsageRing — Reduce Motion") {
    UsageRingGallery()
        .environment(\._accessibilityReduceMotion, true)
}
#endif
