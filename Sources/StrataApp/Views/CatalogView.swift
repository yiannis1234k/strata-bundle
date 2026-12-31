import SwiftUI
import StrataCore

struct CatalogView: View {
    @Bindable var store: AppStore
    @State private var selectedFilter: AppCategory? = nil

    private var recipes: [CatalogRecipe] {
        CatalogService.builtInRecipes.filter { recipe in
            selectedFilter == nil || recipe.category == selectedFilter
        }
    }

    private var steamRecipe: CatalogRecipe? {
        CatalogService.builtInRecipes.first(where: { $0.id == "steam" })
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Discover")
                        .font(.largeTitle.weight(.semibold))
                    Text("One-click recipes for Steam gaming and everyday Windows business software.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                // Featured Steam Hero Banner
                if let steam = steamRecipe {
                    HStack(spacing: 20) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .fill(StrataTheme.primaryGradient)
                                .frame(width: 72, height: 72)
                            Image(systemName: "gamecontroller.fill")
                                .font(.system(size: 32))
                                .foregroundStyle(.white)
                        }

                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 8) {
                                Text("FEATURED")
                                    .font(.caption2.weight(.bold))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(Color(hex: "#3B82F6").opacity(0.18), in: Capsule())
                                    .foregroundStyle(Color(hex: "#3B82F6"))

                                Label(
                                    store.hardware.tier == .compact8GB ? "Optimized for 8GB M-Series Macs" : "M-Series Metal Accelerated",
                                    systemImage: "bolt.fill"
                                )
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.secondary)
                            }

                            Text("Steam for Windows")
                                .font(.title2.weight(.semibold))

                            Text("Download the official Windows Steam installer directly—no APIs needed. Open Steam, sign in, and download & play your games just like on Windows.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        Spacer()

                        if let installedSteam = store.installedEntry(for: steam) {
                            VStack(alignment: .trailing, spacing: 6) {
                                Label("Installed", systemImage: "checkmark.circle.fill")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.green)
                                Button {
                                    Task { await store.launch(installedSteam) }
                                } label: {
                                    Text("Launch Steam")
                                        .font(.headline)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 6)
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(.green)
                                .controlSize(.large)
                            }
                        } else {
                            Button {
                                Task { await store.installRecipe(steam) }
                            } label: {
                                Text("Install Steam")
                                    .font(.headline)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.large)
                            .disabled(store.activeTask != nil)
                        }
                    }
                    .strataCard(padding: 22)
                }

                // Category Filter Bar
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        FilterButton(title: "All Apps", isSelected: selectedFilter == nil) {
                            selectedFilter = nil
                        }
                        ForEach(AppCategory.allCases) { cat in
                            FilterButton(title: cat.rawValue, isSelected: selectedFilter == cat) {
                                selectedFilter = cat
                            }
                        }
                    }
                }

                // Catalog Cards
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 290), spacing: 16)], spacing: 16) {
                    ForEach(recipes) { recipe in
                        let installed = store.installedEntry(for: recipe)
                        RecipeCard(
                            recipe: recipe,
                            isInstalled: installed != nil,
                            isBusy: store.activeTask != nil,
                            onAction: {
                                if let installed {
                                    Task { await store.launch(installed) }
                                } else {
                                    Task { await store.installRecipe(recipe) }
                                }
                            }
                        )
                    }
                }
            }
            .padding(28)
        }
    }
}

private struct FilterButton: View {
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

private struct RecipeCard: View {
    let recipe: CatalogRecipe
    let isInstalled: Bool
    let isBusy: Bool
    let onAction: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color(hex: recipe.accentHex).gradient)
                        .frame(width: 42, height: 42)
                    Image(systemName: recipe.iconSymbol)
                        .font(.title3)
                        .foregroundStyle(.white)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(recipe.name)
                        .font(.headline)
                    Text(recipe.tagline)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                if isInstalled {
                    Label("Installed", systemImage: "checkmark.circle.fill")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.green)
                }
            }

            Text(recipe.description)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(3)

            Spacer(minLength: 0)

            HStack {
                HStack(spacing: 6) {
                    Text(recipe.recommendedBackend.displayName)
                        .font(.caption2)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Color.primary.opacity(0.06), in: Capsule())

                    if recipe.worksGreatOnM18GB {
                        Label("8GB Friendly", systemImage: "checkmark.circle.fill")
                            .font(.caption2)
                            .foregroundStyle(.green)
                    }
                }

                Spacer()

                if isInstalled {
                    Button("Launch", action: onAction)
                        .buttonStyle(.borderedProminent)
                        .tint(.green)
                        .controlSize(.small)
                } else {
                    Button(recipe.installerURL == nil ? "Import .exe" : "Install", action: onAction)
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(isBusy)
                }
            }
        }
        .strataCard(padding: 16)
    }
}
