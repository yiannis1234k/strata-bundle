import SwiftUI
import StrataCore

struct LicenseView: View {
    @Bindable var store: AppStore
    @State private var keyInput: String = ""
    @State private var emailInput: String = ""
    @State private var validationNote: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Strata Pass")
                        .font(.largeTitle.weight(.semibold))
                    Text("Simple, fair pricing—run Windows work apps and Steam games on Mac without a €74/year bill.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                // Pricing Card
                HStack(alignment: .top, spacing: 24) {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(store.pricing.formattedAnnualPrice)
                                .font(.system(size: 42, weight: .bold))
                            Text("/ year")
                                .font(.title3)
                                .foregroundStyle(.secondary)
                        }

                        Text("Just \(store.pricing.formattedMonthlyEquivalent) · Equivalent to €15/year in your local currency · 14-day full free trial")
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        Divider()

                        VStack(alignment: .leading, spacing: 8) {
                            FeatureBullet(text: "Includes 2 personal M-Series Macs per pass")
                            FeatureBullet(text: "Install Steam or any Windows .exe / .msi directly — no APIs needed")
                            FeatureBullet(text: "Unlimited Work, ERP, Finance & Gaming containers")
                            FeatureBullet(text: "Built for M-Series — smooth even with just 8GB RAM")
                            FeatureBullet(text: "Offline license verification — works without internet")
                            FeatureBullet(text: "All updates & DXMT/Wine runtime upgrades included")
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    // Status & Activation Column
                    VStack(alignment: .leading, spacing: 14) {
                        Text("Current Status")
                            .font(.headline)

                        HStack {
                            Image(systemName: store.licenseStatus.isUnlocked ? "checkmark.seal.fill" : "clock.badge.exclamationmark")
                                .foregroundStyle(store.licenseStatus.isUnlocked ? Color(hex: "#3B82F6") : .orange)
                                .font(.title2)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(store.licenseStatus.badgeText)
                                    .font(.headline)
                                Text("Full access enabled on this Mac")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }

                        Divider()

                        Text("Activate Key, Dev Pass, or Coupon")
                            .font(.subheadline.weight(.medium))

                        TextField("Email address", text: $emailInput)
                            .textFieldStyle(.roundedBorder)

                        TextField("STRATA-DEVP-XXXX-XXXX or COUPON", text: $keyInput)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(.body, design: .monospaced))

                        if let note = validationNote {
                            Text(note)
                                .font(.caption)
                                .foregroundStyle(note.contains("activated") || note.contains("redeemed") ? .green : .orange)
                        }

                        HStack {
                            Button("Activate Code") {
                                Task {
                                    let emailToUse = emailInput.isEmpty ? (store.currentUser?.email ?? "user@strata.app") : emailInput
                                    if let err = await store.redeemCode(keyInput, email: emailToUse) {
                                        validationNote = err
                                    } else {
                                        validationNote = store.statusBanner ?? "Code activated!"
                                        keyInput = ""
                                    }
                                }
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(keyInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                            if store.licenseStatus.isDevPass {
                                Button("Open Dev Studio") {
                                    store.selectedDestination = .devStudio
                                }
                                .buttonStyle(.bordered)
                            }
                        }
                    }
                    .frame(width: 320)
                    .padding(18)
                    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12))
                }
                .strataCard(padding: 22)
            }
            .padding(28)
        }
    }
}

private struct FeatureBullet: View {
    let text: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
                .font(.caption)
            Text(text)
                .font(.subheadline)
        }
    }
}
