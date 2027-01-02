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

                // Strata Turbo Performance Mode & Live FPS HUD Card
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 14) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill((store.performanceModeEnabled ? Color.green : Color(hex: "#3B82F6")).opacity(0.15))
                                .frame(width: 44, height: 44)
                            Image(systemName: store.performanceModeEnabled ? "bolt.fill" : "bolt")
                                .font(.title2.weight(.semibold))
                                .foregroundStyle(store.performanceModeEnabled ? .green : Color(hex: "#3B82F6"))
                        }
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 8) {
                                Text("Strata Turbo Optimization")
                                    .font(.headline)
                                Text(store.performanceModeEnabled ? "8GB BOOST ON" : "BALANCED")
                                    .font(.caption2.weight(.bold))
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background((store.performanceModeEnabled ? Color.green : Color.secondary).opacity(0.16), in: Capsule())
                                    .foregroundStyle(store.performanceModeEnabled ? .green : .secondary)
                            }
                            Text(store.activePerformanceProfile.summary)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button {
                            Task { await store.toggleGlobalMetalHUD() }
                        } label: {
                            Label(
                                store.defaultMetalHUD ? "FPS HUD: ON" : "FPS HUD",
                                systemImage: "speedometer"
                            )
                        }
                        .buttonStyle(.bordered)
                        .tint(store.defaultMetalHUD ? .green : .secondary)
                        .controlSize(.small)
                    }

                    Picker(
                        "Performance Preset",
                        selection: Binding(
                            get: { store.activePerformanceProfile },
                            set: { newProfile in
                                Task { await store.setGlobalPerformanceProfile(newProfile) }
                            }
                        )
                    ) {
                        Text("Ultra-Light 8GB (45 FPS)").tag(PerformanceProfile.ultra8GB)
                        Text("8GB Smooth (60 FPS)").tag(PerformanceProfile.cool8GB)
                        Text("Balanced").tag(PerformanceProfile.balanced)
                        Text("Max FPS").tag(PerformanceProfile.maxFPS)
                    }
                    .pickerStyle(.segmented)
                }
                .strataCard()

                // Game Boost RAM Guard — Free Memory from Heavy Background Mac Apps in 1 Click
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Label("Game Boost RAM Guard", systemImage: "flame.fill")
                            .font(.headline)
                            .foregroundStyle(.orange)
                        Spacer()
                        Button("Scan Apps") {
                            store.refreshHeavyMacApps()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        if !store.heavyMacApps.isEmpty {
                            let totalMB = store.heavyMacApps.reduce(0) { $0 + $1.memoryMB }
                            Button("Free All (~\(totalMB) MB)") {
                                store.quitAllHeavyMacApps()
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(.orange)
                            .controlSize(.small)
                        }
                    }

                    if store.heavyMacApps.isEmpty {
                        Text("No heavy background Mac apps detected — your Unified Memory is clear for gaming.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("Closing browsers, Discord, or other heavy apps frees Unified Memory so Unity & 3D games don't crash on 8GB Macs.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        ForEach(store.heavyMacApps.prefix(5)) { app in
                            HStack {
                                Text(app.name)
                                    .font(.subheadline.weight(.medium))
                                Spacer()
                                Text("\(app.memoryMB) MB")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                Button("Quit") {
                                    store.quitHeavyMacApp(app)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                            }
                        }
                    }
                }
                .strataCard()
                .onAppear {
                    store.refreshHeavyMacApps()
                }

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
                                ? "Optimized for 8GB M-Series Macs: Steam Lean Mode, 1x scaling, and RAM Guard keep games smooth."
                                : "Your \(store.hardware.totalMemoryGB)GB M-Series Mac has generous headroom for Steam + DXMT v0.81 and business containers simultaneously."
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
                        Button("Copy Crash Log") {
                            Task { await store.copyLatestCrashReport() }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .help("Copies the latest Unity Player.log and Wine launch log to your clipboard")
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
                        name: "DXMT v0.81 (DirectX 10/11 → Metal Native)",
                        detail: store.runtimeStatus?.isDXMTInstalled == true ? "Active — 400+ fixes for Unity 6, shaders & lowest RAM overhead on 8GB Macs" : "Installed automatically with Strata Engine",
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
