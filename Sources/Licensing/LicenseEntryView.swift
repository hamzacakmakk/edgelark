import SwiftUI

/// Ayarlar > Hakkında içindeki lisans bölümü: durum, anahtar giriş alanı,
/// Etkinleştir / Kaldır düğmeleri. System Settings dili: `Form` + `LabeledContent`.
///
/// Lisans sistemi devre dışıysa (`PerchPolarOrganizationID` boş) yalnız kısa bir
/// bilgi satırı gösterir — geliştirme sürümünde boş bir form görünmesin.
public struct LicenseEntryView: View {
    @Bindable private var manager: LicenseManager
    @State private var keyInput = ""
    @State private var showsRemoveConfirmation = false

    public init(manager: LicenseManager = .shared) {
        self.manager = manager
    }

    public var body: some View {
        Form {
            if manager.isEnabled {
                statusSection
                entrySection
            } else {
                LabeledContent("Lisans") {
                    Text("Bu derlemede tüm özellikler açık.")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .confirmationDialog(
            "Lisans anahtarı bu Mac'ten kaldırılsın mı?",
            isPresented: $showsRemoveConfirmation,
            titleVisibility: .visible
        ) {
            Button("Kaldır", role: .destructive) {
                Task { await manager.deactivate() }
            }
        } message: {
            Text("Pro özellikleri kapanır. Anahtarı daha sonra yeniden girebilirsiniz.")
        }
    }

    // MARK: Bölümler

    private var statusSection: some View {
        Section {
            LabeledContent("Durum") {
                HStack(spacing: 6) {
                    Image(systemName: statusSymbol)
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(statusTint)
                    Text(statusText)
                }
                .accessibilityElement(children: .combine)
            }
            if let displayKey = manager.displayKey, manager.hasStoredKey {
                LabeledContent("Anahtar", value: displayKey)
                    .font(.body.monospaced())
            }
            if let lastValidatedAt = manager.lastValidatedAt {
                LabeledContent("Son doğrulama") {
                    Text(lastValidatedAt, format: .relative(presentation: .named))
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var entrySection: some View {
        Section {
            if manager.hasStoredKey {
                HStack {
                    Button("Yeniden Doğrula") {
                        Task { await manager.refresh() }
                    }
                    .disabled(manager.isValidating)
                    Spacer()
                    Button("Anahtarı Kaldır…", role: .destructive) {
                        showsRemoveConfirmation = true
                    }
                    .disabled(manager.isValidating)
                }
            } else {
                TextField("Lisans anahtarı", text: $keyInput, prompt: Text("PERCH-XXXX-XXXX-XXXX"))
                    .textFieldStyle(.roundedBorder)
                    .font(.body.monospaced())
                    .autocorrectionDisabled()
                    .onSubmit(activate)
                    .accessibilityLabel("Lisans anahtarı")
                HStack {
                    if manager.isValidating {
                        ProgressView()
                            .controlSize(.small)
                        Text("Doğrulanıyor…")
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Etkinleştir", action: activate)
                        .keyboardShortcut(.defaultAction)
                        .disabled(keyInput.trimmingCharacters(in: .whitespaces).isEmpty || manager.isValidating)
                }
            }
        } footer: {
            Text("Anahtar yalnız bu Mac'in anahtar zincirinde saklanır ve günde bir kez Polar ile doğrulanır.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: Yardımcılar

    private func activate() {
        let key = keyInput
        Task {
            if await manager.activate(key: key) {
                keyInput = ""
            }
        }
    }

    private var statusText: String {
        switch manager.state {
        case .free:
            "Ücretsiz — Agent HUD ve Notlar"
        case .pro(let expires):
            if let expires {
                "Pro · \(expires.formatted(date: .abbreviated, time: .omitted)) tarihine kadar"
            } else {
                "Pro · Ömür boyu"
            }
        case .invalid(let reason):
            reason
        }
    }

    private var statusSymbol: String {
        switch manager.state {
        case .free: "person"
        case .pro: "checkmark.seal.fill"
        case .invalid: "exclamationmark.triangle.fill"
        }
    }

    private var statusTint: Color {
        switch manager.state {
        case .free: .secondary
        case .pro: .green
        case .invalid: .orange
        }
    }
}

#Preview("Devre dışı") {
    LicenseEntryView(manager: LicenseManager(organizationID: ""))
        .frame(width: 460)
}
