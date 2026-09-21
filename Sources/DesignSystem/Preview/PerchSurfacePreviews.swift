#if DEBUG
import SwiftUI

/// Cam yüzeyin üç yolu: normal, tint'li ve Reduce Transparency ile opak.
/// Karşılaştırmanın anlamlı olması için üçü aynı köşe yarıçapı ve gölgeyle çizilir.
private struct PerchSurfaceGallery: View {
    var body: some View {
        VStack(spacing: Metrics.gutter) {
            PerchSurface {
                Text("Nötr cam")
                    .font(.perchPanelTitle)
                    .padding(Metrics.gutter)
            }

            PerchSurface(tint: .accentColor) {
                Text("Accent tint")
                    .font(.perchPanelTitle)
                    .padding(Metrics.gutter)
            }

            PerchSurface(cornerRadius: Metrics.cornerInner) {
                Text("İç yarıçap")
                    .font(.perchCaption)
                    .padding(Metrics.grid)
            }
        }
        .perchGlassGroup()
        .padding(Metrics.gutter * 2)
        .frame(width: 320)
    }
}

#Preview("Surface — varsayılan") {
    PerchSurfaceGallery()
}

#Preview("Surface — Reduce Transparency") {
    PerchSurfaceGallery()
        .environment(\._accessibilityReduceTransparency, true)
}
#endif
