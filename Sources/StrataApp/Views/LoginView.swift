import SwiftUI
import StrataCore

private enum LoginTab: String, CaseIterable {
    case signIn = "Sign In"
    case createAccount = "Create Account"
    case licenseKey = "License Key"
}

struct LoginView: View {
    @Bindable var store: AppStore

    @State private var activeTab: LoginTab = .signIn
    @State private var nameInput: String = ""
    @State private var emailInput: String = ""
    @State private var passwordInput: String = ""
    @State private var licenseKeyInput: String = ""
    @State private var validationMessage: String?

    var body: some View {
        HStack(spacing: 0) {
            // Left Editorial Brand Showcase
            VStack(alignment: .leading, spacing: 26) {
                HStack(spacing: 12) {
                    StrataLogoMark(size: 36)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Strata")
                            .font(.system(size: 20, weight: .semibold))
                        Text("Windows apps. Native Mac feel.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer()

                VStack(alignment: .leading, spacing: 14) {
                    Text("Your Mac.\nWithout the compromises.")
                        .font(.system(size: 34, weight: .bold))
                        .tracking(-0.8)
                        .lineSpacing(2)

                    Text("Install Steam, company ERP tools, or any Windows .exe — zero VMs, zero store APIs. Built for M-Series Macs, even with just 8GB RAM.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                VStack(alignment: .leading, spacing: 10) {
                    LoginHighlightRow(icon: "bolt.fill", text: "Built for M-Series. Even with just 8GB RAM (~34 MB native host)")
                    LoginHighlightRow(icon: "shippingbox.fill", text: "Clean isolated containers — zero pre-installed bloat")
                    LoginHighlightRow(icon: "checkmark.seal.fill", text: "\(store.pricing.formattedAnnualPrice)/year for 2 Macs · 14-day free trial")
                }

                Spacer()

                // Detected Mac Hardware Pill
                HStack(spacing: 10) {
                    Image(systemName: "desktopcomputer")
                        .foregroundStyle(Color(hex: "#3B82F6"))
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Detected \(store.hardware.chipName) · \(store.hardware.totalMemoryGB)GB Unified Memory")
                            .font(.caption.weight(.semibold))
                        Text("\(store.hardware.tier.displayName) will be calibrated automatically")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(StrataTheme.subtleBorder, lineWidth: 1)
                )
            }
            .padding(36)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(
                LinearGradient(
                    colors: [
                        Color(hex: "#3B82F6").opacity(0.10),
                        Color.clear
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )

            Divider()

            // Right Interactive Sign-In Form
            VStack(alignment: .leading, spacing: 20) {
                Spacer()

                VStack(alignment: .leading, spacing: 4) {
                    Text(headerTitle)
                        .font(.title2.weight(.semibold))
                    Text(headerSubtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Picker("", selection: $activeTab) {
                    ForEach(LoginTab.allCases, id: \.self) { tab in
                        Text(tab.rawValue).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .onChange(of: activeTab) { _, _ in validationMessage = nil }

                VStack(alignment: .leading, spacing: 12) {
                    if activeTab == .createAccount {
                        VStack(alignment: .leading, spacing: 5) {
                            Text("Your Name")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                            TextField("Alex", text: $nameInput)
                                .textFieldStyle(.roundedBorder)
                        }
                    }

                    VStack(alignment: .leading, spacing: 5) {
                        Text("Email")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                        TextField("you@example.com", text: $emailInput)
                            .textFieldStyle(.roundedBorder)
                    }

                    if activeTab == .licenseKey {
                        VStack(alignment: .leading, spacing: 5) {
                            Text("License Key, Dev Pass, or Coupon")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                            TextField("STRATA-DEVP-XXXX-XXXX or COUPON", text: $licenseKeyInput)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(.body, design: .monospaced))
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 5) {
                            Text("Password")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                            SecureField("••••••••", text: $passwordInput)
                                .textFieldStyle(.roundedBorder)
                        }
                    }
                }

                if let msg = validationMessage {
                    Text(msg)
                        .font(.caption)
                        .foregroundStyle(.orange)
                }

                Button(action: submitLogin) {
                    Text(primaryButtonTitle)
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)

                HStack {
                    Rectangle().fill(StrataTheme.subtleBorder).frame(height: 1)
                    Text("or")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Rectangle().fill(StrataTheme.subtleBorder).frame(height: 1)
                }

                Button {
                    store.signIn(email: "trial@strata.local", displayName: "Trial User", isTrialGuest: true)
                } label: {
                    HStack {
                        Image(systemName: "sparkles")
                        Text("Continue with 14-Day Free Trial")
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)

                Text("No credit card required · Full access for 14 days · \(store.pricing.formattedAnnualPrice)/year after.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)

                Spacer()
            }
            .padding(36)
            .frame(width: 410)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var headerTitle: String {
        switch activeTab {
        case .signIn: return "Welcome back"
        case .createAccount: return "Create your Strata ID"
        case .licenseKey: return "Activate Pass or Coupon"
        }
    }

    private var headerSubtitle: String {
        switch activeTab {
        case .signIn: return "Sign in to sync your 2-Mac Strata Pass seats."
        case .createAccount: return "Start your 14-day full free trial in seconds."
        case .licenseKey: return "Enter a Strata Pass key, Dev Pass, or coupon code."
        }
    }

    private var primaryButtonTitle: String {
        switch activeTab {
        case .signIn: return "Sign In"
        case .createAccount: return "Create Account & Continue"
        case .licenseKey: return "Activate & Enter Strata"
        }
    }

    private func submitLogin() {
        let email = emailInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !email.isEmpty, email.contains("@") else {
            validationMessage = "Enter a valid email address."
            return
        }

        if activeTab == .licenseKey {
            let code = licenseKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !code.isEmpty else {
                validationMessage = "Enter a Strata Pass key, Dev Pass, or coupon code."
                return
            }
            validationMessage = nil
            Task {
                let err = await store.redeemCode(code, email: email)
                if let err {
                    validationMessage = err
                } else {
                    store.signIn(
                        email: email,
                        displayName: nameInput.isEmpty ? nil : nameInput,
                        isTrialGuest: false
                    )
                }
            }
        } else {
            guard passwordInput.count >= 6 else {
                validationMessage = "Password must be at least 6 characters."
                return
            }
            validationMessage = nil
            store.signIn(
                email: email,
                displayName: nameInput.isEmpty ? nil : nameInput,
                isTrialGuest: false
            )
        }
    }
}

private struct LoginHighlightRow: View {
    let icon: String
    let text: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color(hex: "#3B82F6"))
                .frame(width: 18)
            Text(text)
                .font(.caption)
                .foregroundStyle(.primary.opacity(0.9))
        }
    }
}
