import Foundation

/// Subscription & license tier for Strata Pass.
public enum LicenseTier: String, Codable, CaseIterable, Sendable {
    case annual = "Strata Pass Annual"
    case lifetime = "Strata Lifetime"
    case vip = "Strata VIP"
    case devPass = "Strata Dev Pass"
}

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

    public var isDevPass: Bool {
        if case .active(let license) = self {
            return license.isDevPass || license.tier == .devPass
        }
        return false
    }

    public var canIssueDevPasses: Bool {
        if case .active(let license) = self {
            return (license.isDevPass || license.tier == .devPass) && license.canIssueDevPasses
        }
        return false
    }

    public var badgeText: String {
        switch self {
        case .trial(let days, _): return "Free Trial · \(days)d left"
        case .active(let license):
            if license.isDevPass || license.tier == .devPass {
                return license.canIssueDevPasses ? "Dev Pass · Issuer" : "Dev Pass"
            }
            return license.planName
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
    public let tier: LicenseTier
    public let isDevPass: Bool
    public let canIssueDevPasses: Bool
    public let issuedByEmail: String?
    public let redeemedCouponCode: String?

    public init(
        licenseKey: String,
        holderEmail: String,
        planName: String = "Strata Pass Annual",
        annualPriceDisplay: String = "€15 / year",
        issuedAt: Date,
        expiresAt: Date,
        seatsAllowed: Int = 2,
        signatureBase64: String,
        tier: LicenseTier = .annual,
        isDevPass: Bool = false,
        canIssueDevPasses: Bool = false,
        issuedByEmail: String? = nil,
        redeemedCouponCode: String? = nil
    ) {
        self.licenseKey = licenseKey
        self.holderEmail = holderEmail
        self.planName = planName
        self.annualPriceDisplay = annualPriceDisplay
        self.issuedAt = issuedAt
        self.expiresAt = expiresAt
        self.seatsAllowed = seatsAllowed
        self.signatureBase64 = signatureBase64
        self.tier = tier
        self.isDevPass = isDevPass
        self.canIssueDevPasses = canIssueDevPasses
        self.issuedByEmail = issuedByEmail
        self.redeemedCouponCode = redeemedCouponCode
    }

    enum CodingKeys: String, CodingKey {
        case licenseKey, holderEmail, planName, annualPriceDisplay, issuedAt, expiresAt
        case seatsAllowed, signatureBase64, tier, isDevPass, canIssueDevPasses, issuedByEmail, redeemedCouponCode
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.licenseKey = try c.decode(String.self, forKey: .licenseKey)
        self.holderEmail = try c.decode(String.self, forKey: .holderEmail)
        self.planName = try c.decode(String.self, forKey: .planName)
        self.annualPriceDisplay = try c.decode(String.self, forKey: .annualPriceDisplay)
        self.issuedAt = try c.decode(Date.self, forKey: .issuedAt)
        self.expiresAt = try c.decode(Date.self, forKey: .expiresAt)
        self.seatsAllowed = try c.decode(Int.self, forKey: .seatsAllowed)
        self.signatureBase64 = try c.decode(String.self, forKey: .signatureBase64)
        self.tier = try c.decodeIfPresent(LicenseTier.self, forKey: .tier) ?? .annual
        self.isDevPass = try c.decodeIfPresent(Bool.self, forKey: .isDevPass) ?? false
        self.canIssueDevPasses = try c.decodeIfPresent(Bool.self, forKey: .canIssueDevPasses) ?? false
        self.issuedByEmail = try c.decodeIfPresent(String.self, forKey: .issuedByEmail)
        self.redeemedCouponCode = try c.decodeIfPresent(String.self, forKey: .redeemedCouponCode)
    }

    /// Canonical payload string signed by the Strata license server's Ed25519 private key.
    public var canonicalSigningPayload: String {
        let iso = ISO8601DateFormatter()
        return "\(licenseKey)|\(holderEmail.lowercased())|\(iso.string(from: expiresAt))|\(seatsAllowed)"
    }
}

/// All coupon types supported by Strata Dev Studio & Checkout.
public enum CouponKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case percentOff = "percent"
    case fixedEuroOff = "fixed"
    case freeVIP = "free"
    case lifetime = "lifetime"
    case extendedTrialDays = "trial"
    case bonusMacSeats = "seats"
    case devPassGrant = "devpass"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .percentOff: return "% Off Discount"
        case .fixedEuroOff: return "Fixed € Off"
        case .freeVIP: return "100% Free VIP (1 Year)"
        case .lifetime: return "Lifetime Access"
        case .extendedTrialDays: return "Extended Free Trial"
        case .bonusMacSeats: return "Bonus Mac Seats"
        case .devPassGrant: return "Dev Pass Grant"
        }
    }
}

/// Coupon created by a Dev Pass holder.
public struct StrataCoupon: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public var code: String
    public var kind: CouponKind
    public var value: Double
    public var maxUses: Int
    public var usedCount: Int
    public var expiresAt: Date?
    public var isActive: Bool
    public var grantsDevPassDelegation: Bool
    public var note: String
    public var createdByEmail: String
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        code: String,
        kind: CouponKind,
        value: Double = 0,
        maxUses: Int = 100,
        usedCount: Int = 0,
        expiresAt: Date? = nil,
        isActive: Bool = true,
        grantsDevPassDelegation: Bool = true,
        note: String = "",
        createdByEmail: String = "founder@strata.app",
        createdAt: Date = Date()
    ) {
        self.id = id
        self.code = code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        self.kind = kind
        self.value = value
        self.maxUses = max(1, maxUses)
        self.usedCount = usedCount
        self.expiresAt = expiresAt
        self.isActive = isActive
        self.grantsDevPassDelegation = grantsDevPassDelegation
        self.note = note
        self.createdByEmail = createdByEmail
        self.createdAt = createdAt
    }

    public var rewardSummary: String {
        switch kind {
        case .percentOff: return "\(Int(value))% off €15/yr"
        case .fixedEuroOff: return "€\(String(format: "%.0f", value)) off €15/yr"
        case .freeVIP: return "100% Free VIP (1 Year)"
        case .lifetime: return "Lifetime Strata Pass"
        case .extendedTrialDays: return "+\(Int(value)) Trial Days"
        case .bonusMacSeats: return "+\(Int(value)) Bonus Mac Seats"
        case .devPassGrant: return grantsDevPassDelegation ? "Dev Pass + Can Issue Passes" : "Dev Pass (Standard)"
        }
    }
}

/// Dev Pass issued by an authorized Dev Pass holder.
public struct IssuedDevPass: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let passKey: String
    public let recipientEmail: String
    public let recipientName: String
    public var canIssueDevPasses: Bool
    public var seatsAllowed: Int
    public var note: String
    public let issuedByEmail: String
    public let issuedAt: Date
    public var isRevoked: Bool

    public init(
        id: UUID = UUID(),
        passKey: String,
        recipientEmail: String,
        recipientName: String,
        canIssueDevPasses: Bool = true,
        seatsAllowed: Int = 5,
        note: String = "",
        issuedByEmail: String,
        issuedAt: Date = Date(),
        isRevoked: Bool = false
    ) {
        self.id = id
        self.passKey = passKey
        self.recipientEmail = recipientEmail
        self.recipientName = recipientName
        self.canIssueDevPasses = canIssueDevPasses
        self.seatsAllowed = max(1, seatsAllowed)
        self.note = note
        self.issuedByEmail = issuedByEmail
        self.issuedAt = issuedAt
        self.isRevoked = isRevoked
    }
}

/// Result of redeeming a license key, Dev Pass, or coupon code.
public struct RedemptionResult: Equatable, Sendable {
    public let status: LicenseStatus
    public let message: String

    public init(status: LicenseStatus, message: String) {
        self.status = status
        self.message = message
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
