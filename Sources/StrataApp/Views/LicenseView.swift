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
                            FeatureBullet(text: "Includes 2 personal Macs (perfect for your M4 + another Mac)")
                            FeatureBullet(text: "Install Steam or any Windows .exe / .msi directly — no APIs needed")
                            FeatureBullet(text: "Unlimited Work, ERP, Finance & Gaming containers")
                            FeatureBullet(text: "M1 8GB Compact Mode & native Mac Dock shortcuts")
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

                        Text("Activate License Key")
                            .font(.subheadline.weight(.medium))

                        TextField("Email address", text: $emailInput)
                            .textFieldStyle(.roundedBorder)

                        TextField("STRATA-XXXX-XXXX-XXXX", text: $keyInput)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(.body, design: .monospaced))

                        if let note = validationNote {
                            Text(note)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        HStack {
                            Button("Verify Key Format") {
                                if LicenseManager.isValidKeyFormat(keyInput) {
                                    validationNote = "Valid key format. Connect your LemonSqueezy/Stripe activation server in LicenseManager to exchange for a signed offline token."
                                } else {
                                    validationNote = "Expected format: STRATA-XXXX-XXXX-XXXX."
                                }
                            }
                            .buttonStyle(.borderedProminent)
                        }
                    }
                    .frame(width: 310)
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
