#if DEBUG
import SwiftUI

/// Cam yüzeyin üç yolu: normal, tint'li ve Reduce Transparency ile opak.
/// Karşılaştırmanın anlamlı olması için üçü aynı köşe yarıçapı ve gölgeyle çizilir.
private struct EdgelarkSurfaceGallery: View {
    var body: some View {
        VStack(spacing: Metrics.gutter) {
            EdgelarkSurface {
                Text("Neutral glass")
                    .font(.edgelarkPanelTitle)
                    .padding(Metrics.gutter)
            }

            EdgelarkSurface(tint: .accentColor) {
                Text("Accent tint")
                    .font(.edgelarkPanelTitle)
                    .padding(Metrics.gutter)
            }

            EdgelarkSurface(cornerRadius: Metrics.cornerInner, elevation: .chip) {
                Text("Inner radius · chip elevation")
                    .font(.edgelarkCaption)
                    .padding(Metrics.grid)
            }
        }
        .edgelarkGlassGroup()
        .padding(Metrics.gutter * 2)
        .frame(width: 320)
    }
}

/// Gölge ekranın içine düşer; yön yaslanılan kenardan gelir. Dördü yan yana
/// olunca yönün doğru döndüğü tek bakışta görülür.
private struct EdgelarkSurfaceEdgeGallery: View {
    var body: some View {
        HStack(spacing: Metrics.gutter * 2) {
            ForEach(ScreenEdge.allCases, id: \.self) { edge in
                EdgelarkSurface {
                    Text(edge.rawValue)
                        .font(.edgelarkCaption)
                        .padding(Metrics.gutter)
                }
                .edgelarkScreenEdge(edge)
            }
        }
        .padding(Metrics.gutter * 2)
    }
}

#Preview("Surface — default") {
    EdgelarkSurfaceGallery()
}

#Preview("Surface — shadow per edge") {
    EdgelarkSurfaceEdgeGallery()
}

#Preview("Surface — Reduce Transparency") {
    EdgelarkSurfaceGallery()
        .environment(\._accessibilityReduceTransparency, true)
}

#Preview("Surface — Increase Contrast") {
    EdgelarkSurfaceGallery()
        .environment(\._colorSchemeContrast, .increased)
}
#endif
