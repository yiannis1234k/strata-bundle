import SwiftUI
import StrataCore

struct PerformanceView: View {
    @Bindable var store: AppStore

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Performance & Runtime")
                            .font(.largeTitle.weight(.semibold))
                        Text("Calibrated automatically for \(store.hardware.chipName) (\(store.hardware.totalMemoryGB)GB Unified Memory).")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        Task { await store.reclaimAllMemory() }
                    } label: {
                        Label("Reclaim Idle RAM", systemImage: "memorychip")
                    }
                    .buttonStyle(.borderedProminent)
                }

                // Dedicated 1-Click 8GB Performance Mode Card
                HStack(spacing: 16) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill((store.performanceModeEnabled ? Color.green : Color(hex: "#3B82F6")).opacity(0.15))
                            .frame(width: 44, height: 44)
                        Image(systemName: store.performanceModeEnabled ? "bolt.fill" : "bolt")
                            .font(.title2.weight(.semibold))
                            .foregroundStyle(store.performanceModeEnabled ? .green : Color(hex: "#3B82F6"))
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            Text("8GB Performance Mode")
                                .font(.headline)
                            Text(store.performanceModeEnabled ? "ACTIVE" : "OFF")
                                .font(.caption2.weight(.bold))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background((store.performanceModeEnabled ? Color.green : Color.secondary).opacity(0.16), in: Capsule())
                                .foregroundStyle(store.performanceModeEnabled ? .green : .secondary)
                        }
                        Text("Built for 8GB Macs: renders at 1x scaling (4x fewer pixels), caps FPS at 60 to prevent heat/stutter, enables MetalFX upscaling for games, trims Steam helpers, and frees other idle containers before launch.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Toggle(
                        "",
                        isOn: Binding(
                            get: { store.performanceModeEnabled },
                            set: { newValue in
                                Task { await store.setPerformanceMode(newValue) }
                            }
                        )
                    )
                    .toggleStyle(.switch)
                    .labelsHidden()
                }
                .strataCard()

                // Hardware & Memory Telemetry Cards
                HStack(spacing: 16) {
                    VStack(alignment: .leading, spacing: 10) {
                        Label("Apple Silicon Profile", systemImage: "cpu.fill")
                            .font(.headline)
                        Text(store.hardware.tier.displayName)
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(Color(hex: "#3B82F6"))
                        Text(store.hardware.tier.summary)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Divider()
                        HStack {
                            StatPill(label: "Chip", value: store.hardware.chipName)
                            StatPill(label: "Cores", value: "\(store.hardware.totalCoreCount) (\(store.hardware.performanceCoreCount)P)")
                            StatPill(label: "App Budget", value: "\(store.hardware.tier.recommendedAppMemoryBudgetMB / 1024) GB")
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .strataCard()

                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Label("Unified Memory", systemImage: "memorychip.fill")
                                .font(.headline)
                            Spacer()
                            Text(store.memory.pressureLevel.label)
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(pressureColor.opacity(0.16), in: Capsule())
                                .foregroundStyle(pressureColor)
                        }

                        Text(String(format: "%.1f GB used of %.0f GB", store.memory.usedGB, store.memory.totalGB))
                            .font(.title3.weight(.semibold).monospacedDigit())

                        ProgressView(value: store.memory.usedFraction)
                            .tint(pressureColor)

                        Text(
                            store.hardware.tier == .compact8GB
                                ? "Optimized for 8GB M-Series Macs: Steam Lean Mode and auto RAM reclaim keep your Mac smooth without swap lag."
                                : "Your \(store.hardware.totalMemoryGB)GB M-Series Mac has generous headroom for Steam + DXMT and business containers simultaneously."
                        )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .strataCard()
                }

                // Translation Runtime Checklist
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Text("Translation Stack Health")
                            .font(.headline)
                        Spacer()
                        if store.runtimeStatus?.isFullyReady != true {
                            Button("Install Missing Automatically") {
                                Task { await store.setupRuntimeEngine() }
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                            .disabled(store.activeTask != nil)
                        }
                        Button("Open Launch Logs") {
                            store.openLaunchLogs()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        Button("Re-check") {
                            Task { await store.refreshAll(forceRuntimeCheck: true) }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }

                    RuntimeRow(
                        name: "Rosetta 2 (x86-64 Translation)",
                        detail: store.runtimeStatus?.isRosettaReady == true ? "Installed and ready" : "Required to translate Windows x64 binaries",
                        isReady: store.runtimeStatus?.isRosettaReady == true,
                        actionTitle: store.runtimeStatus?.isRosettaReady == true ? nil : "Install Rosetta",
                        action: { Task { await store.installRosetta() } }
                    )

                    Divider()

                    RuntimeRow(
                        name: "Strata Self-Contained Wine 11 Engine",
                        detail: {
                            if let ver = store.runtimeStatus?.wineVersion, store.runtimeStatus?.isCrossOverEngine == true {
                                let syncTag = store.runtimeStatus?.supportsMSync == true ? "MSync + CrossOver macOS patches" : "Universal macOS 14+ self-contained"
                                return "\(ver) · \(syncTag)"
                            }
                            return "Click \"Install Missing Automatically\" above — self-contained with FreeType, GnuTLS & MoltenVK"
                        }(),
                        isReady: store.runtimeStatus?.isCrossOverEngine == true,
                        actionTitle: nil,
                        action: {}
                    )

                    Divider()

                    RuntimeRow(
                        name: "DXMT (DirectX 11 → Metal Native)",
                        detail: store.runtimeStatus?.isDXMTInstalled == true ? "Active — lowest memory overhead for M-Series Macs (even 8GB RAM)" : "Installed automatically with Strata Engine",
                        isReady: store.runtimeStatus?.isDXMTInstalled == true,
                        actionTitle: nil,
                        action: {}
                    )

                    Divider()

                    RuntimeRow(
                        name: "DXVK + MoltenVK (DirectX 9/10/11)",
                        detail: store.runtimeStatus?.isDXVKInstalled == true ? "Active — classic games & Windows CAD tools" : "Installed automatically with Strata Engine",
                        isReady: store.runtimeStatus?.isDXVKInstalled == true,
                        actionTitle: nil,
                        action: {}
                    )

                    Divider()

                    RuntimeRow(
                        name: "D3DMetal (Optional User-Supplied DX12)",
                        detail: store.runtimeStatus?.isUserD3DMetalInstalled == true
                            ? "Custom user runtime linked"
                            : "Optional: import your own local Apple GPTK library for DirectX 12 titles",
                        isReady: store.runtimeStatus?.isUserD3DMetalInstalled == true,
                        actionTitle: nil,
                        action: {}
                    )
                }
                .strataCard()
            }
            .padding(28)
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

private struct StatPill: View {
    let label: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct RuntimeRow: View {
    let name: String
    let detail: String
    let isReady: Bool
    let actionTitle: String?
    let action: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: isReady ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .foregroundStyle(isReady ? .green : .orange)
                .font(.title3)
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                    .font(.subheadline.weight(.medium))
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if let actionTitle {
                Button(actionTitle, action: action)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }
        }
    }
}
