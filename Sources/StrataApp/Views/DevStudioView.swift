import SwiftUI
import StrataCore
import AppKit

/// Native in-app Strata Dev Studio — unlocked exclusively for accounts holding a Strata Dev Pass.
/// Lets Dev Pass holders issue new Dev Passes to others and create/manage any type of coupon.
struct DevStudioView: View {
    @Bindable var store: AppStore

    // Issue Dev Pass form
    @State private var recipientName: String = ""
    @State private var recipientEmail: String = ""
    @State private var passSeats: Int = 5
    @State private var allowDelegation: Bool = true
    @State private var passNote: String = ""
    @State private var lastMintedPassKey: String?

    // Create Coupon form
    @State private var couponCode: String = ""
    @State private var couponKind: CouponKind = .percentOff
    @State private var couponValue: Double = 50
    @State private var couponMaxUses: Int = 100
    @State private var couponGrantDelegation: Bool = true
    @State private var couponNote: String = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                // Header
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 10) {
                            Text("Strata Dev Studio")
                                .font(.largeTitle.weight(.semibold))
                            Text(store.licenseStatus.canIssueDevPasses ? "ISSUER ENABLED" : "DEV PASS")
                                .font(.caption2.weight(.bold))
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(Color(hex: "#7C3AED").opacity(0.18), in: Capsule())
                                .foregroundStyle(Color(hex: "#8B5CF6"))
                        }
                        Text("Issue Dev Passes to teammates or testers, and create any coupon type for Strata Pass.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }

                if !store.licenseStatus.canIssueDevPasses {
                    HStack(spacing: 12) {
                        Image(systemName: "lock.shield.fill")
                            .font(.title2)
                            .foregroundStyle(.orange)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Standard Dev Pass (Read-Only Studio)")
                                .font(.headline)
                            Text("Your Dev Pass has full Strata access, but Issuer permission is required to give Dev Passes or create coupons.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .strataCard()
                } else {
                    // Section 1: Issue Dev Passes
                    VStack(alignment: .leading, spacing: 16) {
                        HStack {
                            Label("Give a Dev Pass", systemImage: "person.badge.key.fill")
                                .font(.headline)
                            Spacer()
                            Text("\(store.issuedDevPasses.filter { !$0.isRevoked }.count) active issued")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Recipient Name").font(.caption).foregroundStyle(.secondary)
                                TextField("e.g. Alex", text: $recipientName)
                                    .textFieldStyle(.roundedBorder)
                            }
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Recipient Email").font(.caption).foregroundStyle(.secondary)
                                TextField("alex@example.com", text: $recipientEmail)
                                    .textFieldStyle(.roundedBorder)
                            }
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Mac Seats").font(.caption).foregroundStyle(.secondary)
                                Stepper("\(passSeats) Macs", value: $passSeats, in: 1...25)
                            }
                            .frame(width: 130)
                        }

                        HStack(spacing: 14) {
                            TextField("Optional note (e.g. Beta tester, Co-founder)", text: $passNote)
                                .textFieldStyle(.roundedBorder)

                            Toggle("Can also give Dev Passes & Coupons", isOn: $allowDelegation)
                                .toggleStyle(.switch)
                        }

                        HStack {
                            Button {
                                Task {
                                    if let minted = await store.issueDevPass(
                                        toEmail: recipientEmail,
                                        recipientName: recipientName,
                                        canIssueDevPasses: allowDelegation,
                                        seats: passSeats,
                                        note: passNote
                                    ) {
                                        lastMintedPassKey = minted.passKey
                                        copyToClipboard(minted.passKey)
                                        recipientName = ""
                                        recipientEmail = ""
                                        passNote = ""
                                    }
                                }
                            } label: {
                                Label("Mint & Give Dev Pass", systemImage: "key.fill")
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(Color(hex: "#7C3AED"))
                            .disabled(recipientEmail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                            if let key = lastMintedPassKey {
                                HStack(spacing: 8) {
                                    Text(key)
                                        .font(.system(.caption, design: .monospaced).weight(.semibold))
                                        .foregroundStyle(.green)
                                    Button("Copy") { copyToClipboard(key) }
                                        .buttonStyle(.bordered)
                                        .controlSize(.small)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(Color.green.opacity(0.12), in: Capsule())
                            }
                        }

                        if !store.issuedDevPasses.isEmpty {
                            Divider()
                            VStack(spacing: 8) {
                                ForEach(store.issuedDevPasses) { pass in
                                    HStack(spacing: 12) {
                                        VStack(alignment: .leading, spacing: 2) {
                                            HStack(spacing: 8) {
                                                Text(pass.passKey)
                                                    .font(.system(.subheadline, design: .monospaced).weight(.semibold))
                                                    .strikethrough(pass.isRevoked)
                                                Text(pass.canIssueDevPasses ? "Issuer" : "Standard")
                                                    .font(.caption2.weight(.semibold))
                                                    .padding(.horizontal, 6)
                                                    .padding(.vertical, 2)
                                                    .background(Color(hex: "#7C3AED").opacity(0.15), in: Capsule())
                                                    .foregroundStyle(Color(hex: "#8B5CF6"))
                                                if pass.isRevoked {
                                                    Text("REVOKED")
                                                        .font(.caption2.weight(.bold))
                                                        .foregroundStyle(.red)
                                                }
                                            }
                                            Text("\(pass.recipientName) · \(pass.recipientEmail) · \(pass.seatsAllowed) Macs\(pass.note.isEmpty ? "" : " · \(pass.note)")")
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        Button("Copy") { copyToClipboard(pass.passKey) }
                                            .buttonStyle(.bordered)
                                            .controlSize(.small)
                                        Button(pass.isRevoked ? "Restore" : "Revoke") {
                                            Task { await store.revokeDevPass(pass.id) }
                                        }
                                        .buttonStyle(.bordered)
                                        .controlSize(.small)
                                        .tint(pass.isRevoked ? .green : .red)
                                    }
                                    .padding(10)
                                    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
                                }
                            }
                        }
                    }
                    .strataCard()

                    // Section 2: Coupon Studio
                    VStack(alignment: .leading, spacing: 16) {
                        HStack {
                            Label("Create Any Coupon", systemImage: "ticket.fill")
                                .font(.headline)
                            Spacer()
                            Text("\(store.coupons.count) coupons")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Coupon Code").font(.caption).foregroundStyle(.secondary)
                                HStack(spacing: 6) {
                                    TextField("e.g. FRIENDS50", text: $couponCode)
                                        .textFieldStyle(.roundedBorder)
                                        .font(.system(.body, design: .monospaced))
                                    Button("Random") {
                                        couponCode = "STRATA-\(Int.random(in: 1000...9999))"
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                }
                            }

                            VStack(alignment: .leading, spacing: 4) {
                                Text("Coupon Type").font(.caption).foregroundStyle(.secondary)
                                Picker("", selection: $couponKind) {
                                    ForEach(CouponKind.allCases) { kind in
                                        Text(kind.displayName).tag(kind)
                                    }
                                }
                                .labelsHidden()
                            }
                            .frame(width: 200)
                        }

                        HStack(spacing: 12) {
                            if [.percentOff, .fixedEuroOff, .extendedTrialDays, .bonusMacSeats].contains(couponKind) {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(valueLabel).font(.caption).foregroundStyle(.secondary)
                                    TextField("Value", value: $couponValue, format: .number)
                                        .textFieldStyle(.roundedBorder)
                                        .frame(width: 110)
                                }
                            }

                            VStack(alignment: .leading, spacing: 4) {
                                Text("Max Uses").font(.caption).foregroundStyle(.secondary)
                                TextField("100", value: $couponMaxUses, format: .number)
                                    .textFieldStyle(.roundedBorder)
                                    .frame(width: 90)
                            }

                            VStack(alignment: .leading, spacing: 4) {
                                Text("Note").font(.caption).foregroundStyle(.secondary)
                                TextField("Promo campaign or recipient note", text: $couponNote)
                                    .textFieldStyle(.roundedBorder)
                            }
                        }

                        if couponKind == .devPassGrant {
                            Toggle("Allow accounts who redeem this coupon to also give Dev Passes & Coupons", isOn: $couponGrantDelegation)
                        }

                        Button {
                            let cleanCode = couponCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
                            guard !cleanCode.isEmpty else { return }
                            let coupon = StrataCoupon(
                                code: cleanCode,
                                kind: couponKind,
                                value: couponValue,
                                maxUses: max(1, couponMaxUses),
                                grantsDevPassDelegation: couponGrantDelegation,
                                note: couponNote,
                                createdByEmail: store.currentUser?.email ?? "dev@strata.app"
                            )
                            Task {
                                await store.createCoupon(coupon)
                                copyToClipboard(coupon.code)
                                couponCode = ""
                                couponNote = ""
                            }
                        } label: {
                            Label("Create & Copy Coupon", systemImage: "plus.circle.fill")
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(couponCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                        Divider()

                        VStack(spacing: 8) {
                            ForEach(store.coupons) { coupon in
                                HStack(spacing: 12) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack(spacing: 8) {
                                            Text(coupon.code)
                                                .font(.system(.subheadline, design: .monospaced).weight(.semibold))
                                            Text(coupon.rewardSummary)
                                                .font(.caption2.weight(.semibold))
                                                .padding(.horizontal, 7)
                                                .padding(.vertical, 2)
                                                .background(Color(hex: "#3B82F6").opacity(0.15), in: Capsule())
                                                .foregroundStyle(Color(hex: "#3B82F6"))
                                            Text(coupon.isActive ? "Active" : "Paused")
                                                .font(.caption2.weight(.semibold))
                                                .foregroundStyle(coupon.isActive ? .green : .orange)
                                        }
                                        Text("Used \(coupon.usedCount)/\(coupon.maxUses)\(coupon.note.isEmpty ? "" : " · \(coupon.note)")")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Button("Copy") { copyToClipboard(coupon.code) }
                                        .buttonStyle(.bordered)
                                        .controlSize(.small)
                                    Button(coupon.isActive ? "Pause" : "Resume") {
                                        Task { await store.toggleCoupon(coupon.id) }
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                    Button(role: .destructive) {
                                        Task { await store.deleteCoupon(coupon.id) }
                                    } label: {
                                        Image(systemName: "trash")
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                }
                                .padding(10)
                                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
                            }
                        }
                    }
                    .strataCard()
                }
            }
            .padding(28)
        }
    }

    private var valueLabel: String {
        switch couponKind {
        case .percentOff: return "Discount (%)"
        case .fixedEuroOff: return "Amount (€)"
        case .extendedTrialDays: return "Extra Days"
        case .bonusMacSeats: return "Bonus Seats"
        default: return "Value"
        }
    }

    private func copyToClipboard(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
