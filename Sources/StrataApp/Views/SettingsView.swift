import SwiftUI
import StrataCore

struct SettingsView: View {
    @Bindable var store: AppStore

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Settings")
                        .font(.largeTitle.weight(.semibold))
                    Text("Fine-tune Strata for your Mac, account, and storage.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                // Account & Strata Pass Card
                VStack(alignment: .leading, spacing: 14) {
                    Text("Account & Strata Pass")
                        .font(.headline)

                    HStack(spacing: 14) {
                        ZStack {
                            Circle()
                                .fill(StrataTheme.primaryGradient)
                                .frame(width: 44, height: 44)
                            Text(store.currentUser?.initials ?? "ST")
                                .font(.headline)
                                .foregroundStyle(.white)
                        }

                        VStack(alignment: .leading, spacing: 2) {
                            Text(store.currentUser?.displayName ?? "Strata User")
                                .font(.headline)
                            Text("\(store.currentUser?.email ?? "Not signed in") · \(store.licenseStatus.badgeText)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        Spacer()

                        Button("Manage Pass") {
                            store.selectedDestination = .pass
                        }
                        .buttonStyle(.bordered)

                        Button("Sign Out", role: .destructive) {
                            store.signOut()
                        }
                        .buttonStyle(.bordered)
                    }
                }
                .strataCard()

                // Appearance & Interface
                VStack(alignment: .leading, spacing: 14) {
                    Text("Appearance & Library")
                        .font(.headline)

                    Picker("Theme", selection: $store.appearance) {
                        ForEach(AppearancePreference.allCases) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 320)

                    Picker("Default Library View", selection: $store.libraryLayout) {
                        ForEach(LibraryLayoutMode.allCases) { layout in
                            Text(layout.rawValue).tag(layout)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 240)
                }
                .strataCard()

                // Apple Silicon Performance Defaults
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Text("Apple Silicon & Memory Defaults")
                            .font(.headline)
                        Spacer()
                        Text("\(store.hardware.chipName) · \(store.hardware.totalMemoryGB)GB")
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                    }

                    Toggle("Auto-reclaim idle Wine RAM when quitting apps (Recommended on 8GB Macs)", isOn: $store.autoReclaimOnQuit)
                    Toggle("Enable Metal Performance HUD (FPS & GPU RAM) by default in new containers", isOn: $store.defaultMetalHUD)
                    Toggle("Keep Strata Menu Bar quick-launcher active", isOn: $store.launchAtLogin)

                    HStack {
                        Button("Reclaim Idle RAM Now") {
                            Task { await store.reclaimAllMemory() }
                        }
                        .buttonStyle(.bordered)

                        Button("Clear Installer Cache") {
                            store.clearDownloadCache()
                        }
                        .buttonStyle(.bordered)

                        Button("Clear Shader Cache") {
                            store.clearShaderCache()
                        }
                        .buttonStyle(.bordered)
                    }
                    .padding(.top, 4)
                }
                .strataCard()

                // Files & Storage Shortcuts
                VStack(alignment: .leading, spacing: 14) {
                    Text("Folders & Diagnostics")
                        .font(.headline)

                    HStack(spacing: 10) {
                        Button {
                            store.openFolder(StrataPaths.bottlesDirectory)
                        } label: {
                            Label("Containers", systemImage: "folder")
                        }
                        .buttonStyle(.bordered)

                        Button {
                            store.openFolder(StrataPaths.shortcutsDirectory)
                        } label: {
                            Label("Dock Shortcuts", systemImage: "app.badge")
                        }
                        .buttonStyle(.bordered)

                        Button {
                            store.openFolder(StrataPaths.runtimeDirectory)
                        } label: {
                            Label("Runtime", systemImage: "cpu")
                        }
                        .buttonStyle(.bordered)

                        Button {
                            store.openLaunchLogs()
                        } label: {
                            Label("Launch Logs", systemImage: "doc.text.magnifyingglass")
                        }
                        .buttonStyle(.bordered)
                    }

                    Text("Containers live in ~/Library/Application Support/Strata/Bottles. Dock shortcuts live in ~/Applications/Strata Apps.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .strataCard()
            }
            .padding(28)
        }
    }
}
