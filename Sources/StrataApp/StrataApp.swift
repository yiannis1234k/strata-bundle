import SwiftUI
import StrataCore

@main
struct StrataApp: App {
    @State private var store = AppStore()

    var body: some Scene {
        WindowGroup("Strata") {
            Group {
                if store.isAuthenticated {
                    RootContentView(store: store)
                        .transition(.opacity)
                } else {
                    LoginView(store: store)
                        .transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.25), value: store.isAuthenticated)
            .preferredColorScheme(resolvedColorScheme)
            .frame(minWidth: 960, minHeight: 640)
            .task {
                await store.bootstrap()
            }
            .onOpenURL { url in
                Task {
                    if url.isFileURL, ["exe", "msi"].contains(url.pathExtension.lowercased()) {
                        store.pendingInstallerURL = url
                        store.showInstallerSheet = true
                    } else {
                        await store.handleIncomingURL(url)
                    }
                }
            }
        }
        .windowStyle(.hiddenTitleBar)
        .windowToolbarStyle(.unified(showsTitle: false))

        Settings {
            SettingsView(store: store)
                .frame(minWidth: 620, minHeight: 520)
                .preferredColorScheme(resolvedColorScheme)
        }

        MenuBarExtra("Strata", systemImage: "square.3.layers.3d.down.right") {
            MenuBarView(store: store)
        }
        .menuBarExtraStyle(.window)
    }

    private var resolvedColorScheme: ColorScheme? {
        switch store.appearance {
        case .system: return nil
        case .dark: return .dark
        case .light: return .light
        }
    }
}

struct RootContentView: View {
    @Bindable var store: AppStore

    var body: some View {
        NavigationSplitView {
            SidebarView(store: store)
                .navigationSplitViewColumnWidth(min: 220, ideal: 240, max: 275)
        } detail: {
            ZStack(alignment: .bottom) {
                Group {
                    switch store.selectedDestination {
                    case .library:
                        LibraryView(store: store)
                    case .catalog:
                        CatalogView(store: store)
                    case .bottles:
                        BottlesView(store: store)
                    case .performance:
                        PerformanceView(store: store)
                    case .pass:
                        LicenseView(store: store)
                    case .devStudio:
                        DevStudioView(store: store)
                    case .settings:
                        SettingsView(store: store)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                if let task = store.activeTask {
                    ActiveProgressOverlay(task: task, consoleLog: store.consoleLog)
                        .padding(20)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.spring(duration: 0.28), value: store.activeTask != nil)
        }
        .sheet(isPresented: $store.showInstallerSheet) {
            InstallSheetView(store: store)
        }
        .sheet(isPresented: $store.showNewBottleSheet) {
            NewBottleSheetView(store: store)
        }
        .alert("Strata Notice", isPresented: Binding(
            get: { store.errorMessage != nil },
            set: { if !$0 { store.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) { store.errorMessage = nil }
        } message: {
            Text(store.errorMessage ?? "")
        }
    }
}

private struct ActiveProgressOverlay: View {
    let task: ActiveTaskState
    let consoleLog: String
    @State private var showLogs = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                ProgressView()
                    .controlSize(.small)
                VStack(alignment: .leading, spacing: 2) {
                    Text(task.title)
                        .font(.headline)
                    Text(task.stage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text("\(Int(task.progress * 100))%")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                Button(showLogs ? "Hide Logs" : "Logs") {
                    showLogs.toggle()
                }
                .buttonStyle(.borderless)
                .font(.caption)
            }

            ProgressView(value: task.progress)
                .progressViewStyle(.linear)

            if showLogs && !consoleLog.isEmpty {
                ScrollView {
                    Text(consoleLog)
                        .font(.system(.caption2, design: .monospaced))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }
                .frame(maxHeight: 130)
                .padding(8)
                .background(Color.black.opacity(0.25), in: RoundedRectangle(cornerRadius: 8))
            }
        }
        .strataCard(padding: 14)
        .shadow(color: .black.opacity(0.18), radius: 20, y: 8)
    }
}
