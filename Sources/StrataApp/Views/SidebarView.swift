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
                    Text("Windows. Native Mac feel.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 12)

            List(visibleDestinations, selection: $store.selectedDestination) { dest in
                HStack {
                    Label(dest.rawValue, systemImage: dest.icon)
                    Spacer()
                    if dest == .library && !store.allInstalledApps.isEmpty {
                        Text("\(store.allInstalledApps.count)")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    } else if dest == .devStudio {
                        Text("DEV")
                            .font(.system(size: 9, weight: .bold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color(hex: "#7C3AED").opacity(0.22), in: Capsule())
                            .foregroundStyle(Color(hex: "#8B5CF6"))
                    }
                }
                .tag(dest)
            }
            .listStyle(.sidebar)

            Divider()

            // Hardware, Memory & Signed-In Account Footer
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Image(systemName: "cpu")
                        .foregroundStyle(.secondary)
                        .font(.caption)
                    Text("\(store.hardware.totalMemoryGB)GB · \(tierShortLabel)")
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

                // Signed-In Account Pill
                if let user = store.currentUser {
                    Button {
                        store.selectedDestination = .settings
                    } label: {
                        HStack(spacing: 8) {
                            ZStack {
                                Circle()
                                    .fill(StrataTheme.primaryGradient)
                                    .frame(width: 24, height: 24)
                                Text(user.initials)
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(.white)
                            }
                            VStack(alignment: .leading, spacing: 0) {
                                Text(user.displayName)
                                    .font(.caption.weight(.semibold))
                                    .lineLimit(1)
                                Text(store.licenseStatus.badgeText)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 9))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(14)
        }
    }

    private var visibleDestinations: [SidebarDestination] {
        SidebarDestination.allCases.filter { dest in
            if dest == .devStudio {
                return store.licenseStatus.isDevPass
            }
            return true
        }
    }

    private var tierShortLabel: String {
        switch store.hardware.tier {
        case .compact8GB: return "Compact"
        case .balanced16GB: return "Balanced"
        case .workstation24GBPlus: return "Workstation"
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
