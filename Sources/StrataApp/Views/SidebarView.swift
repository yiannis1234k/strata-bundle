import SwiftUI
import StrataCore

struct SidebarView: View {
    @Bindable var store: AppStore

    var body: some View {
        VStack(spacing: 0) {
            // Brand Header
            HStack(spacing: 10) {
                StrataLogoMark(size: 28)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Strata")
                        .font(.system(size: 16, weight: .semibold, design: .default))
                    Text("Windows on Mac")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 12)

            List(SidebarDestination.allCases, selection: $store.selectedDestination) { dest in
                Label(dest.rawValue, systemImage: dest.icon)
                    .tag(dest)
            }
            .listStyle(.sidebar)

            Divider()

            // Hardware & Memory Mini-Pill
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Image(systemName: "cpu")
                        .foregroundStyle(.secondary)
                        .font(.caption)
                    Text("\(store.hardware.totalMemoryGB)GB · \(store.hardware.tier == .compact8GB ? "Compact" : "Balanced")")
                        .font(.caption.weight(.medium))
                    Spacer()
                    Circle()
                        .fill(pressureColor)
                        .frame(width: 7, height: 7)
                }

                ProgressView(value: store.memory.usedFraction)
                    .tint(pressureColor)

                HStack {
                    Text(String(format: "%.1f / %.0f GB RAM", store.memory.usedGB, store.memory.totalGB))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Free RAM") {
                        Task { await store.reclaimAllMemory() }
                    }
                    .buttonStyle(.borderless)
                    .font(.caption2.weight(.medium))
                }

                Button {
                    store.selectedDestination = .pass
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.seal.fill")
                            .foregroundStyle(Color(hex: "#3B82F6"))
                        Text(store.licenseStatus.badgeText)
                            .font(.caption.weight(.medium))
                        Spacer()
                        Text(store.pricing.formattedAnnualPrice + "/yr")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
            }
            .padding(14)
        }
    }

    private var pressureColor: Color {
        switch store.memory.pressureLevel {
        case .nominal: return .green
        case .elevated: return .orange
        case .critical: return .red
        }
    }
}
