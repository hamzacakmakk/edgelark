import SwiftUI

/// Ayarlar > Hakkında içindeki lisans bölümü: durum, anahtar giriş alanı,
/// Etkinleştir / Kaldır düğmeleri. System Settings dili: `Form` + `LabeledContent`.
///
/// Lisans sistemi devre dışıysa (`EdgelarkPolarOrganizationID` boş) yalnız kısa bir
/// bilgi satırı gösterir — geliştirme sürümünde boş bir form görünmesin.
public struct LicenseEntryView: View {
    private let manager: LicenseManager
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
                LabeledContent("License") {
                    Text("Every feature is unlocked in this build.")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .confirmationDialog(
            String(localized: "Remove the license key from this Mac?"),
            isPresented: $showsRemoveConfirmation,
            titleVisibility: .visible
        ) {
            Button("Remove", role: .destructive) {
                Task { await manager.deactivate() }
            }
        } message: {
            Text("Pro features will turn off. You can enter the key again later.")
        }
    }

    // MARK: Bölümler

    private var statusSection: some View {
        Section {
            LabeledContent("Status") {
                HStack(spacing: 6) {
                    Image(systemName: statusSymbol)
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(statusTint)
                    Text(statusText)
                }
                .accessibilityElement(children: .combine)
            }
            if let displayKey = manager.displayKey, manager.hasStoredKey {
                LabeledContent("Key", value: displayKey)
                    .font(.body.monospaced())
            }
            if let lastValidatedAt = manager.lastValidatedAt {
                LabeledContent("Last verified") {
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
                    Button("Verify Again") {
                        Task { await manager.refresh() }
                    }
                    .disabled(manager.isValidating)
                    Spacer()
                    Button("Remove Key…", role: .destructive) {
                        showsRemoveConfirmation = true
                    }
                    .disabled(manager.isValidating)
                }
            } else {
                TextField("License key", text: $keyInput, prompt: Text("EDGELARK-XXXX-XXXX-XXXX"))
                    .textFieldStyle(.roundedBorder)
                    .font(.body.monospaced())
                    .autocorrectionDisabled()
                    .onSubmit(activate)
                    .accessibilityLabel("License key")
                HStack {
                    if manager.isValidating {
                        ProgressView()
                            .controlSize(.small)
                        Text("Verifying…")
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Activate", action: activate)
                        .keyboardShortcut(.defaultAction)
                        .disabled(keyInput.trimmingCharacters(in: .whitespaces).isEmpty || manager.isValidating)
                }
            }
        } footer: {
            Text("The key is stored only in this Mac's keychain and verified with Polar once a day.")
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
            String(localized: "Free — Agent HUD and Notes")
        case .pro(let expires):
            if let expires {
                String(localized: "Pro · until \(expires.formatted(date: .abbreviated, time: .omitted))")
            } else {
                String(localized: "Pro · Lifetime")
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

#Preview("Disabled") {
    LicenseEntryView(manager: LicenseManager(organizationID: ""))
        .frame(width: 460)
}
