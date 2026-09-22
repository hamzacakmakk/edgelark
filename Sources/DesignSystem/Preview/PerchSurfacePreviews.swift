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

            PerchSurface(cornerRadius: Metrics.cornerInner, elevation: .chip) {
                Text("İç yarıçap · çip yükseltisi")
                    .font(.perchCaption)
                    .padding(Metrics.grid)
            }
        }
        .perchGlassGroup()
        .padding(Metrics.gutter * 2)
        .frame(width: 320)
    }
}

/// Gölge ekranın içine düşer; yön yaslanılan kenardan gelir. Dördü yan yana
/// olunca yönün doğru döndüğü tek bakışta görülür.
private struct PerchSurfaceEdgeGallery: View {
    var body: some View {
        HStack(spacing: Metrics.gutter * 2) {
            ForEach(ScreenEdge.allCases, id: \.self) { edge in
                PerchSurface {
                    Text(edge.rawValue)
                        .font(.perchCaption)
                        .padding(Metrics.gutter)
                }
                .perchScreenEdge(edge)
            }
        }
        .padding(Metrics.gutter * 2)
    }
}

#Preview("Surface — varsayılan") {
    PerchSurfaceGallery()
}

#Preview("Surface — kenarlara göre gölge") {
    PerchSurfaceEdgeGallery()
}

#Preview("Surface — Reduce Transparency") {
    PerchSurfaceGallery()
        .environment(\._accessibilityReduceTransparency, true)
}

#Preview("Surface — Increase Contrast") {
    PerchSurfaceGallery()
        .environment(\._colorSchemeContrast, .increased)
}
#endif
