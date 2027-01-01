import SwiftUI
import StrataCore

struct BottlesView: View {
    @Bindable var store: AppStore

    var body: some View {
        HSplitView {
            // Left column: Bottle List
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Containers")
                        .font(.title2.weight(.semibold))
                    Spacer()
                    Button {
                        store.showNewBottleSheet = true
                    } label: {
                        Image(systemName: "plus")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
                .padding(.horizontal, 16)
                .padding(.top, 20)

                if store.bottles.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "shippingbox")
                            .font(.largeTitle)
                            .foregroundStyle(.secondary)
                        Text("No containers yet")
                            .font(.headline)
                        Text("Create a Gaming or Work container, or install an app from Discover.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                        Button("New Container") {
                            store.showNewBottleSheet = true
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .padding(24)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List(store.bottles, selection: $store.selectedBottleID) { bottle in
                        HStack(spacing: 10) {
                            Image(systemName: bottle.preset.iconSystemName)
                                .foregroundStyle(Color(hex: "#3B82F6"))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(bottle.name)
                                    .font(.subheadline.weight(.medium))
                                Text("\(bottle.settings.windowsVersion.rawValue.uppercased()) · \(bottle.pinnedApps.count) app(s)")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 4)
                        .tag(bottle.id)
                    }
                    .listStyle(.inset)
                }
            }
            .frame(minWidth: 230, idealWidth: 260, maxWidth: 320)

            // Right column: Bottle Inspector
            if let bottle = store.selectedBottle {
                BottleDetailInspector(
                    bottle: bottle,
                    hardware: store.hardware,
                    onSave: { updated in Task { await store.updateBottle(updated) } },
                    onOpenDriveC: { store.openDriveC(for: bottle) },
                    onReclaim: { Task { try? await store.bottleManager.reclaimMemory(for: bottle) } },
                    onRepairDisplay: { Task { await store.repairDisplay(for: bottle) } },
                    onDelete: { Task { await store.deleteBottle(bottle) } }
                )
                .id(bottle.id)
            } else {
                VStack(spacing: 8) {
                    Text("Select a Container")
                        .font(.title3.weight(.medium))
                        .foregroundStyle(.secondary)
                    Text("Configure graphics backends, Windows version, Retina DPI, and 8GB memory savings per container.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}

private struct BottleDetailInspector: View {
    @State private var draft: Bottle
    let hardware: MacHardwareProfile
    let onSave: (Bottle) -> Void
    let onOpenDriveC: () -> Void
    let onReclaim: () -> Void
    let onRepairDisplay: () -> Void
    let onDelete: () -> Void

    init(
        bottle: Bottle,
        hardware: MacHardwareProfile,
        onSave: @escaping (Bottle) -> Void,
        onOpenDriveC: @escaping () -> Void,
        onReclaim: @escaping () -> Void,
        onRepairDisplay: @escaping () -> Void,
        onDelete: @escaping () -> Void
    ) {
        self._draft = State(initialValue: bottle)
        self.hardware = hardware
        self.onSave = onSave
        self.onOpenDriveC = onOpenDriveC
        self.onReclaim = onReclaim
        self.onRepairDisplay = onRepairDisplay
        self.onDelete = onDelete
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(draft.name)
                            .font(.title.weight(.semibold))
                        Text("\(draft.preset.displayName) · Isolated Windows Environment")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()

                    Button("Fix Black Screen & Boost Downloads", action: onRepairDisplay)
                        .buttonStyle(.bordered)
                    Button("Open C: Drive", action: onOpenDriveC)
                        .buttonStyle(.bordered)
                    Button("Free RAM", action: onReclaim)
                        .buttonStyle(.bordered)
                    Button("Save Changes") { onSave(draft) }
                        .buttonStyle(.borderedProminent)
                }

                // Core Compatibility Settings
                VStack(alignment: .leading, spacing: 14) {
                    Text("Compatibility & Graphics")
                        .font(.headline)

                    Picker("Windows Version", selection: $draft.settings.windowsVersion) {
                        ForEach(WindowsVersion.allCases) { ver in
                            Text(ver.displayName).tag(ver)
                        }
                    }

                    Picker("Graphics Layer", selection: $draft.settings.graphicsBackend) {
                        ForEach(GraphicsBackend.allCases) { backend in
                            Text(backend.displayName).tag(backend)
                        }
                    }

                    Text(draft.settings.graphicsBackend.subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Picker("Thread Sync", selection: $draft.settings.syncMode) {
                        ForEach(SyncMode.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                }
                .strataCard()

                // Display & Apple Silicon Memory Tuning
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Text("Apple Silicon & Memory Tuning")
                            .font(.headline)
                        Spacer()
                        if hardware.tier == .compact8GB {
                            Text("8GB M-Series Tuned")
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Color.orange.opacity(0.16), in: Capsule())
                                .foregroundStyle(.orange)
                        }
                    }

                    Picker("Performance Profile", selection: $draft.settings.performanceProfile) {
                        ForEach(PerformanceProfile.allCases) { profile in
                            Text(profile.displayName).tag(profile)
                        }
                    }

                    Text(draft.settings.performanceProfile.summary)
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Toggle("8GB Compact Memory Mode (60 FPS Pacing + MetalFX for Games)", isOn: $draft.settings.lowMemoryMode)
                    Toggle("Steam Lean Mode (Skips heavy friends UI to save RAM)", isOn: $draft.settings.steamLeanMode)
                    Toggle("Auto-Reclaim RAM when apps close", isOn: $draft.settings.autoReclaimRAM)
                    Toggle("Retina High-DPI Scaling (Best for Work & Business Apps)", isOn: $draft.settings.retinaMode)
                    Toggle("Virtual Desktop Window (Optional fallback for stubborn window sizing)", isOn: $draft.settings.useVirtualDesktop)
                    Toggle("Show Metal Performance HUD (FPS & RAM overlay)", isOn: $draft.settings.metalHUD)
                }
                .strataCard()

                // Danger Zone
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Delete Container")
                            .font(.subheadline.weight(.medium))
                        Text("Removes the isolated C: drive and all apps installed inside \"\(draft.name)\".")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Delete Container", role: .destructive, action: onDelete)
                        .buttonStyle(.bordered)
                }
                .strataCard()
            }
            .padding(24)
        }
        .onChange(of: draft.id) { _, _ in }
    }
}
