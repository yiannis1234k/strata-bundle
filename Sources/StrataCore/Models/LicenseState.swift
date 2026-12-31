import Foundation

/// Subscription & license state for Strata Pass (€15/year or equivalent local currency).
public enum LicenseStatus: Equatable, Sendable {
    case trial(daysRemaining: Int, expiresAt: Date)
    case active(license: StrataLicense)
    case expired(expiredAt: Date)

    public var isUnlocked: Bool {
        switch self {
        case .trial(let days, _): return days > 0
        case .active: return true
        case .expired: return false
        }
    }

    public var badgeText: String {
        switch self {
        case .trial(let days, _): return "Free Trial · \(days)d left"
        case .active: return "Strata Pass Active"
        case .expired: return "Trial Ended"
        }
    }
}

/// Offline-verifiable Ed25519-signed license payload stored locally.
public struct StrataLicense: Codable, Equatable, Sendable {
    public let licenseKey: String
    public let holderEmail: String
    public let planName: String
    public let annualPriceDisplay: String
    public let issuedAt: Date
    public let expiresAt: Date
    public let seatsAllowed: Int
    public let signatureBase64: String

    public init(
        licenseKey: String,
        holderEmail: String,
        planName: String = "Strata Pass Annual",
        annualPriceDisplay: String = "€15 / year",
        issuedAt: Date,
        expiresAt: Date,
        seatsAllowed: Int = 2,
        signatureBase64: String
    ) {
        self.licenseKey = licenseKey
        self.holderEmail = holderEmail
        self.planName = planName
        self.annualPriceDisplay = annualPriceDisplay
        self.issuedAt = issuedAt
        self.expiresAt = expiresAt
        self.seatsAllowed = seatsAllowed
        self.signatureBase64 = signatureBase64
    }

    /// Canonical payload string signed by the Strata license server's Ed25519 private key.
    public var canonicalSigningPayload: String {
        let iso = ISO8601DateFormatter()
        return "\(licenseKey)|\(holderEmail.lowercased())|\(iso.string(from: expiresAt))|\(seatsAllowed)"
    }
}

/// Localized transparent pricing equivalent to €15/year.
public struct LocalizedPricing: Equatable, Sendable {
    public let currencyCode: String
    public let formattedAnnualPrice: String
    public let formattedMonthlyEquivalent: String

    public static func forCurrentLocale(_ locale: Locale = .current) -> LocalizedPricing {
        let code = locale.currency?.identifier ?? "EUR"
        switch code {
        case "USD":
            return LocalizedPricing(currencyCode: "USD", formattedAnnualPrice: "$15", formattedMonthlyEquivalent: "$1.25/mo")
        case "GBP":
            return LocalizedPricing(currencyCode: "GBP", formattedAnnualPrice: "£13", formattedMonthlyEquivalent: "£1.08/mo")
        case "CAD":
            return LocalizedPricing(currencyCode: "CAD", formattedAnnualPrice: "CA$21", formattedMonthlyEquivalent: "CA$1.75/mo")
        case "AUD":
            return LocalizedPricing(currencyCode: "AUD", formattedAnnualPrice: "A$24", formattedMonthlyEquivalent: "A$2.00/mo")
        case "JPY":
            return LocalizedPricing(currencyCode: "JPY", formattedAnnualPrice: "¥2,400", formattedMonthlyEquivalent: "¥200/mo")
        case "CHF":
            return LocalizedPricing(currencyCode: "CHF", formattedAnnualPrice: "CHF 14", formattedMonthlyEquivalent: "CHF 1.17/mo")
        default:
            return LocalizedPricing(currencyCode: "EUR", formattedAnnualPrice: "€15", formattedMonthlyEquivalent: "€1.25/mo")
        }
    }
}
