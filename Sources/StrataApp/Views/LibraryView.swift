import SwiftUI
import UniformTypeIdentifiers
import StrataCore

struct LibraryView: View {
    @Bindable var store: AppStore
    @State private var isDropTargeted = false

    private let columns = [
        GridItem(.adaptive(minimum: 220, maximum: 280), spacing: 16)
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                // Header Row
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Library")
                            .font(.largeTitle.weight(.semibold))
                        Text("Launch your Windows work tools and Steam games like native Mac apps.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()

                    Button {
                        store.pendingInstallerURL = nil
                        store.showInstallerSheet = true
                    } label: {
                        Label("Add / Install .exe", systemImage: "plus")
                    }
                    .buttonStyle(.borderedProminent)
                }

                // Automatic In-App Engine Setup Banner (zero Terminal needed)
                if let status = store.runtimeStatus, !status.isFullyReady {
                    HStack(spacing: 14) {
                        Image(systemName: "arrow.down.circle.fill")
                            .font(.title2)
                            .foregroundStyle(Color(hex: "#3B82F6"))
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Set Up Strata Engine")
                                .font(.headline)
                            Text("Needed on this Mac: \(status.missingComponents.joined(separator: ", ")). Strata downloads and configures everything automatically.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Install Automatically") {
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

                // Search & Category Filter Pills
                HStack(spacing: 10) {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .foregroundStyle(.secondary)
                        TextField("Search apps & games...", text: $store.searchText)
                            .textFieldStyle(.plain)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 9))
                    .frame(maxWidth: 260)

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
                }

                // App Grid or Empty State
                if store.filteredInstalledApps.isEmpty {
                    EmptyLibraryCard(
                        onInstallSteam: {
                            if let steam = CatalogService.builtInRecipes.first(where: { $0.id == "steam" }) {
                                Task { await store.installRecipe(steam) }
                            }
                        },
                        onBrowseCatalog: { store.selectedDestination = .catalog },
                        onDropInstaller: { store.showInstallerSheet = true }
                    )
                } else {
                    LazyVGrid(columns: columns, spacing: 16) {
                        ForEach(store.filteredInstalledApps) { entry in
                            AppTileCard(
                                entry: entry,
                                onLaunch: { Task { await store.launch(entry) } },
                                onToggleDock: { Task { await store.toggleDockShortcut(for: entry) } }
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
                        Text("Drop any Windows .exe or .msi installer here")
                            .font(.subheadline.weight(.medium))
                        Text("Works for Steam setups, company ERP installers, finance software, and personal Windows utilities.")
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
    let onLaunch: () -> Void
    let onToggleDock: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color(hex: entry.app.accentHex).gradient)
                        .frame(width: 44, height: 44)
                    Image(systemName: entry.app.iconSymbol)
                        .font(.title3)
                        .foregroundStyle(.white)
                }
                Spacer()
                Menu {
                    Button(entry.app.hasDockShortcut ? "Remove Dock Shortcut" : "Add to Mac Dock / Spotlight") {
                        onToggleDock()
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .foregroundStyle(.secondary)
                }
                .menuStyle(.borderlessButton)
                .frame(width: 24)
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(entry.app.name)
                    .font(.headline)
                    .lineLimit(1)
                Text("\(entry.bottle.name) · \(entry.bottle.settings.graphicsBackend.displayName)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            HStack {
                if let sizeMB = entry.app.sizeOnDiskMB, sizeMB > 0 {
                    Text(String(format: "%.1f GB", Double(sizeMB) / 1024.0))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                } else {
                    Text(entry.app.category.rawValue)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Launch", action: onLaunch)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }
        }
        .strataCard(padding: 16)
    }
}

private struct EmptyLibraryCard: View {
    let onInstallSteam: () -> Void
    let onBrowseCatalog: () -> Void
    let onDropInstaller: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            StrataLogoMark(size: 48)
            VStack(spacing: 6) {
                Text("Welcome to Strata")
                    .font(.title2.weight(.semibold))
                Text("Install Steam in one click, browse work & productivity apps, or drop any Windows .exe/.msi installer.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 460)
            }
            HStack(spacing: 12) {
                Button(action: onInstallSteam) {
                    Label("Install Steam (1-Click)", systemImage: "gamecontroller.fill")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)

                Button("Browse Work & Apps", action: onBrowseCatalog)
                    .buttonStyle(.bordered)
                    .controlSize(.large)

                Button("Import .exe / .msi", action: onDropInstaller)
                    .buttonStyle(.bordered)
                    .controlSize(.large)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 36)
        .strataCard()
    }
}
