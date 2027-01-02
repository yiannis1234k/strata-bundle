import SwiftUI
import UniformTypeIdentifiers
import StrataCore

struct LibraryView: View {
    @Bindable var store: AppStore
    @State private var isDropTargeted = false

    private let columns = [
        GridItem(.adaptive(minimum: 225, maximum: 290), spacing: 16)
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                // Header Row
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Library")
                            .font(.largeTitle.weight(.semibold))
                        Text("Zero VMs. Zero bloat. Just your Windows apps on Apple Silicon.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()

                    Button {
                        Task { await store.setPerformanceMode(!store.performanceModeEnabled) }
                    } label: {
                        Label(
                            store.performanceModeEnabled ? "Performance Mode: ON" : "Performance Mode",
                            systemImage: store.performanceModeEnabled ? "bolt.fill" : "bolt"
                        )
                    }
                    .buttonStyle(.bordered)
                    .tint(store.performanceModeEnabled ? .green : .secondary)
                    .controlSize(.large)
                    .help("8GB Performance Mode: 1x scaling (4x fewer pixels), 60 FPS cap, MetalFX upscaling, and auto-frees idle containers before launch")

                    if store.hasSteamInstalled {
                        Button {
                            Task { await store.syncSteamGames() }
                        } label: {
                            Label("Sync Steam Games", systemImage: "arrow.triangle.2.circlepath")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.large)
                        .help("Import downloaded Steam games straight into Strata for 1-click Direct DXMT launch")
                    }

                    Button {
                        store.pendingInstallerURL = nil
                        store.showInstallerSheet = true
                    } label: {
                        Label("Add / Install .exe", systemImage: "plus")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                }

                // Automatic In-App Self-Contained Wine 11 + DXVK-macOS Engine Setup / Upgrade Banner
                if let status = store.runtimeStatus, !status.isFullyReady {
                    HStack(spacing: 14) {
                        Image(systemName: "bolt.shield.fill")
                            .font(.title2)
                            .foregroundStyle(Color(hex: "#3B82F6"))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(status.isCoreReady && !status.isCrossOverEngine ? "Upgrade to Verified Wine 11 + DXVK-macOS Engine (Fixes Launch & Black Screen)" : "Set Up Strata Engine")
                                .font(.headline)
                            Text("Needed on this Mac: \(status.missingComponents.joined(separator: ", ")). Verified multi-stream download — zero Terminal.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(status.isCoreReady && !status.isCrossOverEngine ? "Upgrade Now" : "Install Automatically") {
                            Task { await store.setupRuntimeEngine() }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(store.activeTask != nil)
                    }
                    .strataCard()
                }

                if let banner = store.statusBanner {
                    HStack {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                        Text(banner)
                            .font(.subheadline)
                        Spacer()
                        Button { store.statusBanner = nil } label: {
                            Image(systemName: "xmark")
                                .font(.caption)
                        }
                        .buttonStyle(.borderless)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(Color.green.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
                }

                // Search, Favorites, Category Pills & Grid/List Toggle
                if !store.allInstalledApps.isEmpty {
                    HStack(spacing: 10) {
                        HStack(spacing: 6) {
                            Image(systemName: "magnifyingglass")
                                .foregroundStyle(.secondary)
                            TextField("Search installed apps...", text: $store.searchText)
                                .textFieldStyle(.plain)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 9))
                        .frame(maxWidth: 230)

                        Button {
                            store.favoritesOnly.toggle()
                        } label: {
                            Label("Pinned", systemImage: store.favoritesOnly ? "star.fill" : "star")
                                .font(.caption.weight(.medium))
                        }
                        .buttonStyle(.bordered)
                        .tint(store.favoritesOnly ? .yellow : .secondary)

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                CategoryChip(title: "All", isSelected: store.selectedCategory == nil) {
                                    store.selectedCategory = nil
                                }
                                ForEach(AppCategory.allCases) { category in
                                    CategoryChip(title: category.rawValue, isSelected: store.selectedCategory == category) {
                                        store.selectedCategory = category
                                    }
                                }
                            }
                        }

                        Picker("", selection: $store.libraryLayout) {
                            Image(systemName: "square.grid.2x2").tag(LibraryLayoutMode.grid)
                            Image(systemName: "list.bullet").tag(LibraryLayoutMode.list)
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 74)
                    }
                }

                // App Grid / List or Clean Empty State
                if store.filteredInstalledApps.isEmpty {
                    EmptyLibraryCard(
                        hasAnyApps: !store.allInstalledApps.isEmpty,
                        onInstallSteam: {
                            if let steam = CatalogService.builtInRecipes.first(where: { $0.id == "steam" }) {
                                Task { await store.installRecipe(steam) }
                            }
                        },
                        onBrowseCatalog: { store.selectedDestination = .catalog },
                        onDropInstaller: { store.showInstallerSheet = true },
                        onResetFilters: {
                            store.searchText = ""
                            store.selectedCategory = nil
                            store.favoritesOnly = false
                        }
                    )
                } else if store.libraryLayout == .grid {
                    LazyVGrid(columns: columns, spacing: 16) {
                        ForEach(store.filteredInstalledApps) { entry in
                            AppTileCard(
                                entry: entry,
                                isRunning: store.runningAppIDs.contains(entry.app.id),
                                onLaunch: { Task { await store.launch(entry) } },
                                onQuit: { Task { await store.quit(entry) } },
                                onToggleFavorite: { Task { await store.toggleFavorite(for: entry) } },
                                onToggleDock: { Task { await store.toggleDockShortcut(for: entry) } },
                                onRepairDisplay: { Task { await store.repairDisplay(for: entry.bottle) } },
                                onOpenLog: { store.openLaunchLogs() },
                                onOpenDriveC: { store.openDriveC(for: entry.bottle) },
                                onRemove: { Task { await store.removeApp(entry) } }
                            )
                        }
                    }
                } else {
                    VStack(spacing: 10) {
                        ForEach(store.filteredInstalledApps) { entry in
                            AppListRow(
                                entry: entry,
                                isRunning: store.runningAppIDs.contains(entry.app.id),
                                onLaunch: { Task { await store.launch(entry) } },
                                onQuit: { Task { await store.quit(entry) } },
                                onToggleFavorite: { Task { await store.toggleFavorite(for: entry) } },
                                onToggleDock: { Task { await store.toggleDockShortcut(for: entry) } },
                                onRemove: { Task { await store.removeApp(entry) } }
                            )
                        }
                    }
                }

                // Drag & Drop Footer Zone
                HStack(spacing: 12) {
                    Image(systemName: "arrow.down.doc.fill")
                        .font(.title3)
                        .foregroundStyle(isDropTargeted ? Color(hex: "#3B82F6") : .secondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Drop any Windows .exe or .msi installer anywhere here")
                            .font(.subheadline.weight(.medium))
                        Text("Strata runs the installer in an isolated container and pins your app straight to this Library.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .padding(16)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(
                            isDropTargeted ? Color(hex: "#3B82F6") : Color.primary.opacity(0.14),
                            style: StrokeStyle(lineWidth: 1.5, dash: [6, 5])
                        )
                        .background(
                            (isDropTargeted ? Color(hex: "#3B82F6").opacity(0.08) : Color.clear)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        )
                )
            }
            .padding(28)
        }
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            guard let provider = providers.first else { return false }
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url, ["exe", "msi"].contains(url.pathExtension.lowercased()) else { return }
                Task { @MainActor in
                    store.pendingInstallerURL = url
                    store.showInstallerSheet = true
                }
            }
            return true
        }
    }
}

private struct CategoryChip: View {
    let title: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.caption.weight(.medium))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(
                    isSelected ? AnyShapeStyle(StrataTheme.primaryGradient) : AnyShapeStyle(Color.primary.opacity(0.06)),
                    in: Capsule()
                )
                .foregroundStyle(isSelected ? .white : .primary)
        }
        .buttonStyle(.plain)
    }
}

private struct AppTileCard: View {
    let entry: InstalledAppEntry
    let isRunning: Bool
    let onLaunch: () -> Void
    let onQuit: () -> Void
    let onToggleFavorite: () -> Void
    let onToggleDock: () -> Void
    let onRepairDisplay: () -> Void
    let onOpenLog: () -> Void
    let onOpenDriveC: () -> Void
    let onRemove: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                InstalledAppIconView(app: entry.app, bottle: entry.bottle, size: 46, cornerRadius: 12)
                Spacer()
                HStack(spacing: 6) {
                    Button(action: onToggleFavorite) {
                        Image(systemName: entry.app.isFavorite ? "star.fill" : "star")
                            .foregroundStyle(entry.app.isFavorite ? .yellow : .secondary)
                    }
                    .buttonStyle(.borderless)

                    Menu {
                        Button(entry.app.hasDockShortcut ? "Remove Mac Dock Shortcut" : "Add to Mac Dock / Spotlight", action: onToggleDock)
                        Button("Fix Black Screen & Boost Downloads", action: onRepairDisplay)
                        Button("Open Launch Log", action: onOpenLog)
                        Button("Reveal C: Drive in Finder", action: onOpenDriveC)
                        Divider()
                        Button("Remove from Library", role: .destructive, action: onRemove)
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .foregroundStyle(.secondary)
                    }
                    .menuStyle(.borderlessButton)
                    .frame(width: 24)
                }
            }

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(entry.app.name)
                        .font(.headline)
                        .lineLimit(1)
                    if isRunning {
                        Circle()
                            .fill(.green)
                            .frame(width: 7, height: 7)
                    }
                }
                Text("\(entry.bottle.name) · \(entry.bottle.settings.graphicsBackend.displayName)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            HStack {
                if entry.app.hasDockShortcut {
                    Label("In Dock", systemImage: "macwindow")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                } else {
                    Text(entry.app.category.rawValue)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if isRunning {
                    Button("Quit", role: .destructive, action: onQuit)
                        .buttonStyle(.borderedProminent)
                        .tint(.red)
                        .controlSize(.small)
                } else {
                    Button("Launch", action: onLaunch)
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                }
            }
        }
        .strataCard(padding: 16)
    }
}

private struct AppListRow: View {
    let entry: InstalledAppEntry
    let isRunning: Bool
    let onLaunch: () -> Void
    let onQuit: () -> Void
    let onToggleFavorite: () -> Void
    let onToggleDock: () -> Void
    let onRemove: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            InstalledAppIconView(app: entry.app, bottle: entry.bottle, size: 38, cornerRadius: 10)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(entry.app.name)
                        .font(.headline)
                    if isRunning {
                        Text("Running")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.green.opacity(0.16), in: Capsule())
                            .foregroundStyle(.green)
                    }
                }
                Text("\(entry.bottle.name) · \(entry.bottle.settings.graphicsBackend.displayName) · \(entry.app.category.rawValue)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button(action: onToggleFavorite) {
                Image(systemName: entry.app.isFavorite ? "star.fill" : "star")
                    .foregroundStyle(entry.app.isFavorite ? .yellow : .secondary)
            }
            .buttonStyle(.borderless)

            Button(entry.app.hasDockShortcut ? "In Dock" : "+ Dock", action: onToggleDock)
                .buttonStyle(.bordered)
                .controlSize(.small)

            if isRunning {
                Button("Quit", role: .destructive, action: onQuit)
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                    .controlSize(.small)
            } else {
                Button("Launch", action: onLaunch)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }

            Button(role: .destructive, action: onRemove) {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
        }
        .strataCard(padding: 12)
    }
}

private struct EmptyLibraryCard: View {
    let hasAnyApps: Bool
    let onInstallSteam: () -> Void
    let onBrowseCatalog: () -> Void
    let onDropInstaller: () -> Void
    let onResetFilters: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            StrataLogoMark(size: 50)
            VStack(spacing: 6) {
                Text(hasAnyApps ? "No matching apps" : "Your Mac, without the compromises.")
                    .font(.title2.weight(.semibold))
                Text(
                    hasAnyApps
                        ? "Try clearing your search or category filter."
                        : "Strata starts clean with zero pre-installed bloat and no store APIs. Drop any Windows .exe/.msi or install Steam directly."
                )
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 480)
            }

            if hasAnyApps {
                Button("Reset Filters", action: onResetFilters)
                    .buttonStyle(.borderedProminent)
            } else {
                HStack(spacing: 12) {
                    Button(action: onDropInstaller) {
                        Label("Add .exe / .msi", systemImage: "plus")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)

                    Button(action: onInstallSteam) {
                        Label("Download & Install Steam", systemImage: "gamecontroller.fill")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)

                    Button("Quick Installers", action: onBrowseCatalog)
                        .buttonStyle(.bordered)
                        .controlSize(.large)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 36)
        .strataCard()
    }
}
