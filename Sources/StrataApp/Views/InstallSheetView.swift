import SwiftUI
import AppKit
import UniformTypeIdentifiers
import StrataCore

struct InstallSheetView: View {
    @Bindable var store: AppStore
    @Environment(\.dismiss) private var dismiss

    @State private var selectedFileURL: URL?
    @State private var appName: String = ""
    @State private var category: AppCategory = .productivity
    @State private var targetBottleID: UUID?

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Text("Install Windows Application")
                    .font(.title2.weight(.semibold))
                Spacer()
                Button("Close") { dismiss() }
                    .buttonStyle(.borderless)
            }

            // File Picker Row
            HStack {
                Image(systemName: "doc.badge.gearshape.fill")
                    .font(.title2)
                    .foregroundStyle(Color(hex: "#3B82F6"))
                VStack(alignment: .leading, spacing: 2) {
                    Text(selectedFileURL?.lastPathComponent ?? "No installer selected")
                        .font(.subheadline.weight(.medium))
                    Text(selectedFileURL?.path ?? "Choose any Windows .exe or .msi setup file")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Button("Choose File...") {
                    pickInstallerFile()
                }
                .buttonStyle(.bordered)
            }
            .strataCard(padding: 12)

            TextField("Application Name", text: $appName)
                .textFieldStyle(.roundedBorder)

            Picker("Category", selection: $category) {
                ForEach(AppCategory.allCases) { cat in
                    Text(cat.rawValue).tag(cat)
                }
            }

            if !store.bottles.isEmpty {
                Picker("Target Container", selection: $targetBottleID) {
                    ForEach(store.bottles) { bottle in
                        Text("\(bottle.name) (\(bottle.preset.displayName))").tag(Optional(bottle.id))
                    }
                }
            } else {
                Text("A new container optimized for your \(store.hardware.totalMemoryGB)GB Mac will be created automatically.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .buttonStyle(.bordered)
                Button("Run Installer") {
                    guard let fileURL = selectedFileURL else { return }
                    let displayName = appName.isEmpty ? fileURL.deletingPathExtension().lastPathComponent : appName
                    dismiss()
                    Task {
                        let bottle: Bottle
                        if let id = targetBottleID, let existing = store.bottles.first(where: { $0.id == id }) {
                            bottle = existing
                        } else {
                            let preset: BottlePreset = category == .gaming ? .gaming : .productivity
                            await store.createBottle(name: displayName, preset: preset)
                            guard let created = store.selectedBottle else { return }
                            bottle = created
                        }
                        await store.runCustomInstaller(
                            fileURL: fileURL,
                            bottle: bottle,
                            appDisplayName: displayName,
                            category: category
                        )
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(selectedFileURL == nil)
            }
        }
        .padding(24)
        .frame(width: 480)
        .onAppear {
            if let pending = store.pendingInstallerURL {
                selectedFileURL = pending
                appName = pending.deletingPathExtension().lastPathComponent
            }
            targetBottleID = store.selectedBottle?.id ?? store.bottles.first?.id
        }
    }

    private func pickInstallerFile() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [
            UTType(filenameExtension: "exe") ?? .data,
            UTType(filenameExtension: "msi") ?? .data
        ]
        if panel.runModal() == .OK, let url = panel.url {
            selectedFileURL = url
            if appName.isEmpty {
                appName = url.deletingPathExtension().lastPathComponent
            }
        }
    }
}

struct NewBottleSheetView: View {
    @Bindable var store: AppStore
    @Environment(\.dismiss) private var dismiss

    @State private var name: String = ""
    @State private var preset: BottlePreset = .productivity

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("New Windows Container")
                .font(.title2.weight(.semibold))

            TextField("Container name (e.g. Work Apps, Steam Gaming)", text: $name)
                .textFieldStyle(.roundedBorder)

            Picker("Template", selection: $preset) {
                ForEach(BottlePreset.allCases) { p in
                    Label(p.displayName, systemImage: p.iconSystemName).tag(p)
                }
            }
            .pickerStyle(.radioGroup)

            Text("Strata will automatically tune this container for your \(store.hardware.chipName) (\(store.hardware.totalMemoryGB)GB RAM).")
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .buttonStyle(.bordered)
                Button("Create Container") {
                    let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !cleanName.isEmpty else { return }
                    dismiss()
                    Task { await store.createBottle(name: cleanName, preset: preset) }
                }
                .buttonStyle(.borderedProminent)
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(24)
        .frame(width: 420)
    }
}
