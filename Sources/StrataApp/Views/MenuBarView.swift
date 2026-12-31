import SwiftUI
import AppKit
import StrataCore

struct MenuBarView: View {
    @Bindable var store: AppStore

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                StrataLogoMark(size: 20)
                Text("Strata")
                    .font(.headline)
                Spacer()
                Text(String(format: "%.1f / %.0f GB", store.memory.usedGB, store.memory.totalGB))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            Divider()

            if store.allInstalledApps.isEmpty {
                Text("No Windows apps installed yet.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text("Quick Launch")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)

                ForEach(store.allInstalledApps.prefix(5)) { entry in
                    Button {
                        Task { await store.launch(entry) }
                    } label: {
                        HStack {
                            Image(systemName: entry.app.iconSymbol)
                                .foregroundStyle(Color(hex: entry.app.accentHex))
                            Text(entry.app.name)
                                .lineLimit(1)
                            Spacer()
                            Image(systemName: "play.fill")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                    .padding(.vertical, 3)
                }
            }

            Divider()

            HStack {
                Button("Reclaim RAM") {
                    Task { await store.reclaimAllMemory() }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Spacer()

                Button("Quit Strata") {
                    NSApplication.shared.terminate(nil)
                }
                .buttonStyle(.borderless)
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .frame(width: 260)
    }
}
