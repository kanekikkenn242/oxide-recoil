import SwiftUI

/// Main screen for Oxide: Survival Island. Two cards: Start Pairing (the iOS
/// 27 remote-pairing host) and the No Recoil toggle that patches the weapon
/// config bundle through the same pairing tunnel / container route.
struct DopeMainView: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var patches: PatchController
    @EnvironmentObject private var pairing: PairingController

    private var product: PatchProduct? {
        FreeFireCatalog.product(id: OxideRecoilPatch.productID)
    }

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()

            ScrollView(showsIndicators: false) {
                VStack(spacing: 16) {
                    header
                    pairingCard
                    if let product {
                        patchCard(product)
                    }
                    LogConsole()
                    Text("Oxide Toolkit v\(state.version) · iOS \(state.deviceOS)")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(Theme.textSecondary.opacity(0.7))
                        .padding(.bottom, 16)
                }
                .padding(.horizontal, Theme.pageInset)
                .padding(.top, 10)
            }
        }
        .sheet(isPresented: $state.showSettings) { SettingsView() }
        .onAppear {
            state.refreshPatches()
            pairing.refresh()
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 12) {
            AppTile(size: 52)
            VStack(alignment: .leading, spacing: 3) {
                Text("Oxide: Survival Island")
                    .font(.system(size: 18, weight: .bold))
                Text("No Recoil")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)
            }
            Spacer(minLength: 4)
            Button {
                MTHaptics.tap()
                state.showSettings = true
            } label: {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 18))
                    .foregroundStyle(Theme.textSecondary)
            }
            .buttonStyle(.plain)
        }
        .appCard(padding: 14)
    }

    // MARK: - Pairing

    private var pairingCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "point.3.connected.trianglepath.dotted")
                    .foregroundStyle(Theme.orange)
                Text("Pairing")
                    .font(.system(size: 15, weight: .bold))
                Spacer()
                StatusPill(
                    text: pairing.hasPairingFile ? "Paired" : "Not paired",
                    color: pairing.hasPairingFile ? Theme.green : Theme.orange
                )
            }

            Text(pairing.statusText)
                .font(.system(size: 11))
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            if let pin = pairing.currentPin {
                HStack(spacing: 8) {
                    Image(systemName: "number")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.orange)
                    Text(pin)
                        .font(.system(size: 26, weight: .bold, design: .monospaced))
                        .foregroundStyle(Theme.orange)
                        .tracking(6)
                    Spacer()
                }
                .padding(12)
                .background(
                    Theme.orange.opacity(0.10),
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                )
            }

            Text("Tap Start Pairing, then enter the PIN in Settings › Privacy & Security › Developer Mode on this iPhone.")
                .font(.system(size: 10))
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                Button {
                    MTHaptics.tap()
                    if pairing.status.isBusy {
                        pairing.cancelPairing()
                    } else {
                        pairing.startPairing()
                    }
                } label: {
                    Text(pairing.status.isBusy ? "Stop Pairing" : "Start Pairing")
                }
                .buttonStyle(PrimaryButtonStyle(enabled: !pairing.status.isBusy))

                Button {
                    MTHaptics.tap()
                    pairing.connect()
                } label: {
                    Text("Connect")
                }
                .buttonStyle(SecondaryButtonStyle())
                .disabled(!pairing.hasPairingFile || pairing.status == .connected)
            }

            Text("Backend: \(patches.backend)")
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(Theme.textSecondary)
        }
        .appCard(padding: 14)
    }

    // MARK: - No Recoil

    private func patchCard(_ product: PatchProduct) -> some View {
        let status = patches.status(for: product)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("No Recoil")
                        .font(.system(size: 16, weight: .bold))
                    Text("Sets weapon recoil values to zero in Oxide: Survival Island.")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                if patches.busyProductID == product.id {
                    ProgressView()
                        .tint(Theme.orange)
                } else {
                    Toggle("", isOn: Binding(
                        get: { status.isLoaded },
                        set: { state.setPatch(product, enabled: $0) }
                    ))
                    .labelsHidden()
                    .tint(Theme.orange)
                    .disabled(status == .packageMissing)
                }
            }

            HStack(spacing: 6) {
                Circle()
                    .fill(statusColor(status))
                    .frame(width: 7, height: 7)
                Text(statusText(status))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(statusColor(status))
                Spacer()
            }

            if let error = patches.lastError {
                Text(error)
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let note = patches.exportNote {
                Text("Documents/export — \(note)")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)
            }
        }
        .appCard(padding: 14)
    }

    private func statusColor(_ status: PatchProductStatus) -> Color {
        switch status {
        case .loaded: return Theme.green
        case .notLoaded: return Theme.textSecondary
        case .partial: return Theme.orange
        case .packageMissing, .unavailable: return Theme.red
        }
    }

    private func statusText(_ status: PatchProductStatus) -> String {
        switch status {
        case .loaded: return "Loaded — recoil is off"
        case .notLoaded: return "Not loaded"
        case .partial: return "Partial"
        case .packageMissing: return "Package missing"
        case .unavailable(let detail): return detail
        }
    }
}
