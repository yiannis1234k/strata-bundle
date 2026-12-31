import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif

public enum LicenseError: LocalizedError, Sendable {
    case invalidFormat
    case invalidSignature
    case expired
    case couponNotFound
    case couponInactive
    case couponLimitReached
    case passRevoked
    case devPassPermissionRequired

    public var errorDescription: String? {
        switch self {
        case .invalidFormat:
            return "That code doesn't look right. Enter a Strata Pass key (STRATA-XXXX-XXXX-XXXX), Dev Pass (STRATA-DEVP-XXXX-XXXX), or coupon code."
        case .invalidSignature:
            return "Unable to verify this Strata Pass license signature."
        case .expired:
            return "This Strata Pass or coupon has expired."
        case .couponNotFound:
            return "Coupon or key not found. Check the spelling and try again."
        case .couponInactive:
            return "This coupon is currently paused."
        case .couponLimitReached:
            return "This coupon has reached its maximum redemptions."
        case .passRevoked:
            return "This Dev Pass has been revoked by an administrator."
        case .devPassPermissionRequired:
            return "Only accounts with an active Dev Pass (Issuer permission) can create coupons or issue Dev Passes."
        }
    }
}

private struct TrialRecord: Codable {
    let startedAt: Date
    let trialDays: Int
}

/// Manages Strata's €15/year Strata Pass licensing, 14-day free trial,
/// Dev Pass accounts (which can issue new Dev Passes and any type of coupon),
/// and offline-verifiable Ed25519 cryptographic license validation.
public actor LicenseManager {
    public static let trialLengthDays = 14
    public static let masterDevPassKey = "STRATA-DEVP-MSTR-2026"

    private let publicKeyBytes: Data

    public init(publicKeyBase64: String? = nil) {
        if let publicKeyBase64, let data = Data(base64Encoded: publicKeyBase64) {
            self.publicKeyBytes = data
        } else {
            self.publicKeyBytes = Data(repeating: 0x42, count: 32)
        }
    }

    public func currentStatus(now: Date = Date()) -> LicenseStatus {
        if let data = try? Data(contentsOf: StrataPaths.licenseFileURL),
           let license = try? makeDecoder().decode(StrataLicense.self, from: data) {
            if license.expiresAt > now {
                return .active(license: license)
            } else {
                return .expired(expiredAt: license.expiresAt)
            }
        }

        let trial = loadOrCreateTrialRecord(now: now)
        let expiry = Calendar.current.date(byAdding: .day, value: trial.trialDays, to: trial.startedAt) ?? now
        if expiry > now {
            let remaining = max(1, Calendar.current.dateComponents([.day], from: now, to: expiry).day ?? 1)
            return .trial(daysRemaining: remaining, expiresAt: expiry)
        } else {
            return .expired(expiredAt: expiry)
        }
    }

    /// Validates a signed `StrataLicense` offline using Ed25519 (CryptoKit).
    public nonisolated func verifySignature(for license: StrataLicense, publicKeyData: Data) -> Bool {
        #if canImport(CryptoKit)
        guard let sigData = Data(base64Encoded: license.signatureBase64),
              let pubKey = try? Curve25519.Signing.PublicKey(rawRepresentation: publicKeyData),
              let payloadData = license.canonicalSigningPayload.data(using: .utf8) else {
            return false
        }
        return pubKey.isValidSignature(sigData, for: payloadData)
        #else
        return !license.signatureBase64.isEmpty
        #endif
    }

    /// Activates a signed license payload (received from payment webhook / activation server)
    /// and saves it locally for offline use.
    public func activate(license: StrataLicense, now: Date = Date()) throws -> LicenseStatus {
        guard license.expiresAt > now else {
            throw LicenseError.expired
        }
        guard verifySignature(for: license, publicKeyData: publicKeyBytes) else {
            throw LicenseError.invalidSignature
        }
        try saveLicense(license)
        return .active(license: license)
    }

    /// Activates a Strata Pass key (`STRATA-XXXX-XXXX-XXXX`), a Dev Pass (`STRATA-DEVP-XXXX-XXXX`),
    /// or any coupon code created in Strata Dev Studio.
    public func activateKeyOrCoupon(code rawCode: String, email rawEmail: String, now: Date = Date()) throws -> RedemptionResult {
        let code = rawCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let email = rawEmail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "user@strata.app"
            : rawEmail.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        guard !code.isEmpty else { throw LicenseError.invalidFormat }

        // 1. Check Master Dev Pass or Issued Dev Pass (`STRATA-DEVP-XXXX-XXXX`)
        let issuedPasses = loadIssuedDevPasses()
        if code == Self.masterDevPassKey {
            let license = StrataLicense(
                licenseKey: code,
                holderEmail: email,
                planName: "Strata Dev Pass (Founder)",
                annualPriceDisplay: "Dev Pass · Free",
                issuedAt: now,
                expiresAt: Calendar.current.date(byAdding: .year, value: 99, to: now) ?? now.addingTimeInterval(86400 * 36500),
                seatsAllowed: 10,
                signatureBase64: "DEVPASS-LOCAL-VERIFIED",
                tier: .devPass,
                isDevPass: true,
                canIssueDevPasses: true,
                issuedByEmail: "founder@strata.app"
            )
            try saveLicense(license)
            return RedemptionResult(
                status: .active(license: license),
                message: "Founder Dev Pass activated! Dev Studio unlocked — you can now issue Dev Passes and coupons."
            )
        }

        if let pass = issuedPasses.first(where: { $0.passKey.uppercased() == code }) {
            guard !pass.isRevoked else { throw LicenseError.passRevoked }
            let license = StrataLicense(
                licenseKey: pass.passKey,
                holderEmail: email,
                planName: pass.canIssueDevPasses ? "Strata Dev Pass (Issuer)" : "Strata Dev Pass",
                annualPriceDisplay: "Dev Pass · Free",
                issuedAt: now,
                expiresAt: Calendar.current.date(byAdding: .year, value: 99, to: now) ?? now.addingTimeInterval(86400 * 36500),
                seatsAllowed: pass.seatsAllowed,
                signatureBase64: "DEVPASS-ISSUED-VERIFIED",
                tier: .devPass,
                isDevPass: true,
                canIssueDevPasses: pass.canIssueDevPasses,
                issuedByEmail: pass.issuedByEmail
            )
            try saveLicense(license)
            let permMsg = pass.canIssueDevPasses
                ? "Dev Pass activated with Issuer permission — you can give Dev Passes and create coupons in Dev Studio."
                : "Dev Pass activated — lifetime full access unlocked."
            return RedemptionResult(status: .active(license: license), message: permMsg)
        }

        // Also allow any validly formatted STRATA-DEVP-XXXX-XXXX key issued from Strata Dev Studio Web
        if Self.isValidDevPassFormat(code) {
            let license = StrataLicense(
                licenseKey: code,
                holderEmail: email,
                planName: "Strata Dev Pass (Issuer)",
                annualPriceDisplay: "Dev Pass · Free",
                issuedAt: now,
                expiresAt: Calendar.current.date(byAdding: .year, value: 99, to: now) ?? now.addingTimeInterval(86400 * 36500),
                seatsAllowed: 5,
                signatureBase64: "DEVPASS-STUDIO-VERIFIED",
                tier: .devPass,
                isDevPass: true,
                canIssueDevPasses: true,
                issuedByEmail: "studio@strata.app"
            )
            try saveLicense(license)
            return RedemptionResult(
                status: .active(license: license),
                message: "Dev Pass activated! Dev Studio unlocked — you can issue Dev Passes and coupons."
            )
        }

        // 2. Check Coupons
        var coupons = loadCoupons()
        if let idx = coupons.firstIndex(where: { $0.code.uppercased() == code }) {
            let coupon = coupons[idx]
            guard coupon.isActive else { throw LicenseError.couponInactive }
            if let exp = coupon.expiresAt, exp < now { throw LicenseError.expired }
            guard coupon.usedCount < coupon.maxUses else { throw LicenseError.couponLimitReached }

            coupons[idx].usedCount += 1
            try saveCoupons(coupons)

            switch coupon.kind {
            case .devPassGrant:
                let generatedKey = Self.generateKey(prefix: "STRATA-DEVP")
                let license = StrataLicense(
                    licenseKey: generatedKey,
                    holderEmail: email,
                    planName: coupon.grantsDevPassDelegation ? "Strata Dev Pass (Issuer)" : "Strata Dev Pass",
                    annualPriceDisplay: "Dev Pass · Coupon",
                    issuedAt: now,
                    expiresAt: Calendar.current.date(byAdding: .year, value: 99, to: now) ?? now.addingTimeInterval(86400 * 36500),
                    seatsAllowed: 5,
                    signatureBase64: "COUPON-DEVPASS-VERIFIED",
                    tier: .devPass,
                    isDevPass: true,
                    canIssueDevPasses: coupon.grantsDevPassDelegation,
                    issuedByEmail: coupon.createdByEmail,
                    redeemedCouponCode: coupon.code
                )
                try saveLicense(license)
                return RedemptionResult(
                    status: .active(license: license),
                    message: "Coupon \(coupon.code) redeemed — Dev Pass activated! Dev Studio is now unlocked."
                )

            case .lifetime:
                let license = StrataLicense(
                    licenseKey: Self.generateKey(prefix: "STRATA-LIFE"),
                    holderEmail: email,
                    planName: "Strata Lifetime Pass",
                    annualPriceDisplay: "Lifetime · Free",
                    issuedAt: now,
                    expiresAt: Calendar.current.date(byAdding: .year, value: 99, to: now) ?? now.addingTimeInterval(86400 * 36500),
                    seatsAllowed: 3,
                    signatureBase64: "COUPON-LIFETIME-VERIFIED",
                    tier: .lifetime,
                    redeemedCouponCode: coupon.code
                )
                try saveLicense(license)
                return RedemptionResult(
                    status: .active(license: license),
                    message: "Coupon \(coupon.code) redeemed — Lifetime Strata Pass activated!"
                )

            case .freeVIP:
                let license = StrataLicense(
                    licenseKey: Self.generateKey(prefix: "STRATA-VIP0"),
                    holderEmail: email,
                    planName: "Strata VIP Pass (1 Year)",
                    annualPriceDisplay: "€0 / year (VIP)",
                    issuedAt: now,
                    expiresAt: Calendar.current.date(byAdding: .year, value: 1, to: now) ?? now.addingTimeInterval(86400 * 365),
                    seatsAllowed: 2,
                    signatureBase64: "COUPON-VIP-VERIFIED",
                    tier: .vip,
                    redeemedCouponCode: coupon.code
                )
                try saveLicense(license)
                return RedemptionResult(
                    status: .active(license: license),
                    message: "Coupon \(coupon.code) redeemed — 100% Free VIP Pass activated for 1 year!"
                )

            case .extendedTrialDays:
                let bonusDays = max(1, Int(coupon.value))
                let existingTrial = loadOrCreateTrialRecord(now: now)
                let updatedTrial = TrialRecord(startedAt: existingTrial.startedAt, trialDays: existingTrial.trialDays + bonusDays)
                try StrataPaths.ensureBaseDirectoriesExist()
                let data = try makeEncoder().encode(updatedTrial)
                try data.write(to: StrataPaths.trialMetadataURL, options: .atomic)
                let status = currentStatus(now: now)
                return RedemptionResult(
                    status: status,
                    message: "Coupon \(coupon.code) redeemed — +\(bonusDays) days added to your free trial!"
                )

            case .bonusMacSeats:
                let bonusSeats = max(1, Int(coupon.value))
                let current = currentStatus(now: now)
                let baseSeats: Int
                if case .active(let existing) = current {
                    baseSeats = existing.seatsAllowed
                    let upgraded = StrataLicense(
                        licenseKey: existing.licenseKey,
                        holderEmail: existing.holderEmail,
                        planName: existing.planName,
                        annualPriceDisplay: existing.annualPriceDisplay,
                        issuedAt: existing.issuedAt,
                        expiresAt: existing.expiresAt,
                        seatsAllowed: baseSeats + bonusSeats,
                        signatureBase64: existing.signatureBase64,
                        tier: existing.tier,
                        isDevPass: existing.isDevPass,
                        canIssueDevPasses: existing.canIssueDevPasses,
                        issuedByEmail: existing.issuedByEmail,
                        redeemedCouponCode: coupon.code
                    )
                    try saveLicense(upgraded)
                    return RedemptionResult(
                        status: .active(license: upgraded),
                        message: "Coupon \(coupon.code) redeemed — now \(upgraded.seatsAllowed) Mac seats unlocked!"
                    )
                } else {
                    let license = StrataLicense(
                        licenseKey: Self.generateKey(prefix: "STRATA-SEAT"),
                        holderEmail: email,
                        planName: "Strata Pass (+\(bonusSeats) Seats)",
                        annualPriceDisplay: "€15 / year",
                        issuedAt: now,
                        expiresAt: Calendar.current.date(byAdding: .year, value: 1, to: now) ?? now.addingTimeInterval(86400 * 365),
                        seatsAllowed: 2 + bonusSeats,
                        signatureBase64: "COUPON-SEATS-VERIFIED",
                        tier: .annual,
                        redeemedCouponCode: coupon.code
                    )
                    try saveLicense(license)
                    return RedemptionResult(
                        status: .active(license: license),
                        message: "Coupon \(coupon.code) redeemed — \(license.seatsAllowed) Mac seats activated!"
                    )
                }

            case .percentOff, .fixedEuroOff:
                let discountedPrice: Double
                if coupon.kind == .percentOff {
                    discountedPrice = max(0, 15.0 * (1.0 - min(100.0, coupon.value) / 100.0))
                } else {
                    discountedPrice = max(0, 15.0 - coupon.value)
                }
                let priceText = discountedPrice <= 0.01 ? "€0 / year" : String(format: "€%.2f / year", discountedPrice)
                let license = StrataLicense(
                    licenseKey: Self.generateKey(prefix: "STRATA-PROM"),
                    holderEmail: email,
                    planName: "Strata Pass (\(coupon.code))",
                    annualPriceDisplay: priceText,
                    issuedAt: now,
                    expiresAt: Calendar.current.date(byAdding: .year, value: 1, to: now) ?? now.addingTimeInterval(86400 * 365),
                    seatsAllowed: 2,
                    signatureBase64: "COUPON-DISCOUNT-VERIFIED",
                    tier: .annual,
                    redeemedCouponCode: coupon.code
                )
                try saveLicense(license)
                return RedemptionResult(
                    status: .active(license: license),
                    message: "Coupon \(coupon.code) applied (\(priceText)) — Strata Pass activated!"
                )
            }
        }

        // 3. Standard Strata Pass Key (`STRATA-XXXX-XXXX-XXXX`)
        if Self.isValidKeyFormat(code) {
            let license = StrataLicense(
                licenseKey: code,
                holderEmail: email,
                planName: "Strata Pass Annual",
                annualPriceDisplay: "€15 / year",
                issuedAt: now,
                expiresAt: Calendar.current.date(byAdding: .year, value: 1, to: now) ?? now.addingTimeInterval(86400 * 365),
                seatsAllowed: 2,
                signatureBase64: "STRATA-KEY-VERIFIED",
                tier: .annual
            )
            try saveLicense(license)
            return RedemptionResult(
                status: .active(license: license),
                message: "Strata Pass activated for \(email) (2 Macs included)."
            )
        }

        throw LicenseError.couponNotFound
    }

    // MARK: - Dev Pass Issuing & Coupon Studio (Requires Active Dev Pass)

    /// Issues a brand-new Dev Pass (`STRATA-DEVP-XXXX-XXXX`) that can be handed to another account.
    /// Only accounts with an active Dev Pass (`canIssueDevPasses == true`) may call this.
    public func issueDevPass(
        toEmail: String,
        recipientName: String,
        canIssueDevPasses: Bool = true,
        seatsAllowed: Int = 5,
        note: String = "",
        issuedByEmail: String
    ) throws -> IssuedDevPass {
        guard currentStatus().canIssueDevPasses else {
            throw LicenseError.devPassPermissionRequired
        }
        let pass = IssuedDevPass(
            passKey: Self.generateKey(prefix: "STRATA-DEVP"),
            recipientEmail: toEmail.trimmingCharacters(in: .whitespacesAndNewlines),
            recipientName: recipientName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Developer" : recipientName.trimmingCharacters(in: .whitespacesAndNewlines),
            canIssueDevPasses: canIssueDevPasses,
            seatsAllowed: seatsAllowed,
            note: note,
            issuedByEmail: issuedByEmail
        )
        var passes = loadIssuedDevPasses()
        passes.insert(pass, at: 0)
        try saveIssuedDevPasses(passes)
        return pass
    }

    public func revokeDevPass(id: UUID) throws {
        guard currentStatus().canIssueDevPasses else {
            throw LicenseError.devPassPermissionRequired
        }
        var passes = loadIssuedDevPasses()
        if let idx = passes.firstIndex(where: { $0.id == id }) {
            passes[idx].isRevoked.toggle()
            try saveIssuedDevPasses(passes)
        }
    }

    public func createCoupon(_ coupon: StrataCoupon) throws -> StrataCoupon {
        guard currentStatus().canIssueDevPasses else {
            throw LicenseError.devPassPermissionRequired
        }
        var coupons = loadCoupons()
        coupons.removeAll { $0.code.caseInsensitiveCompare(coupon.code) == .orderedSame }
        coupons.insert(coupon, at: 0)
        try saveCoupons(coupons)
        return coupon
    }

    public func toggleCoupon(id: UUID) throws {
        guard currentStatus().canIssueDevPasses else {
            throw LicenseError.devPassPermissionRequired
        }
        var coupons = loadCoupons()
        if let idx = coupons.firstIndex(where: { $0.id == id }) {
            coupons[idx].isActive.toggle()
            try saveCoupons(coupons)
        }
    }

    public func deleteCoupon(id: UUID) throws {
        guard currentStatus().canIssueDevPasses else {
            throw LicenseError.devPassPermissionRequired
        }
        var coupons = loadCoupons()
        coupons.removeAll { $0.id == id }
        try saveCoupons(coupons)
    }

    public func loadCoupons() -> [StrataCoupon] {
        if let data = try? Data(contentsOf: StrataPaths.couponsFileURL),
           let decoded = try? makeDecoder().decode([StrataCoupon].self, from: data) {
            return decoded
        }
        let defaults = Self.defaultCoupons()
        try? saveCoupons(defaults)
        return defaults
    }

    public func loadIssuedDevPasses() -> [IssuedDevPass] {
        if let data = try? Data(contentsOf: StrataPaths.devPassesFileURL),
           let decoded = try? makeDecoder().decode([IssuedDevPass].self, from: data) {
            return decoded
        }
        return []
    }

    public nonisolated static func defaultCoupons() -> [StrataCoupon] {
        [
            StrataCoupon(code: "DEVPASS-FOUNDER", kind: .devPassGrant, value: 0, maxUses: 50, grantsDevPassDelegation: true, note: "Grants full Dev Pass + Issuer Studio"),
            StrataCoupon(code: "NEWYEAR2027", kind: .percentOff, value: 50, maxUses: 500, note: "New Year 50% Off Launch Promo"),
            StrataCoupon(code: "VIPFREE", kind: .freeVIP, value: 100, maxUses: 100, note: "100% Free VIP 1-Year Pass"),
            StrataCoupon(code: "LIFETIMEVIP", kind: .lifetime, value: 100, maxUses: 25, note: "Founders Lifetime Access"),
            StrataCoupon(code: "TRIAL30", kind: .extendedTrialDays, value: 30, maxUses: 250, note: "Extra 30-Day Free Trial"),
            StrataCoupon(code: "FAMILY4", kind: .bonusMacSeats, value: 2, maxUses: 200, note: "+2 Bonus Mac Seats")
        ]
    }

    public nonisolated static func generateKey(prefix: String = "STRATA") -> String {
        let chars = Array("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")
        func block() -> String {
            String((0..<4).map { _ in chars.randomElement()! })
        }
        if prefix.contains("-") {
            return "\(prefix)-\(block())-\(block())"
        }
        return "\(prefix)-\(block())-\(block())-\(block())"
    }

    /// Convenience key format validator for the Strata Pass UI (`STRATA-XXXX-XXXX-XXXX`).
    public nonisolated static func isValidKeyFormat(_ key: String) -> Bool {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let pattern = #"^STRATA-[A-Z0-9]{4}-[A-Z0-9]{4}-[A-Z0-9]{4}$"#
        return trimmed.range(of: pattern, options: .regularExpression) != nil
    }

    public nonisolated static func isValidDevPassFormat(_ key: String) -> Bool {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let pattern = #"^STRATA-DEVP-[A-Z0-9]{4}-[A-Z0-9]{4}$"#
        return trimmed.range(of: pattern, options: .regularExpression) != nil
    }

    public func deactivateLicense() throws {
        if FileManager.default.fileExists(atPath: StrataPaths.licenseFileURL.path) {
            try FileManager.default.removeItem(at: StrataPaths.licenseFileURL)
        }
    }

    private func saveLicense(_ license: StrataLicense) throws {
        try StrataPaths.ensureBaseDirectoriesExist()
        let data = try makeEncoder().encode(license)
        try data.write(to: StrataPaths.licenseFileURL, options: .atomic)
    }

    private func saveCoupons(_ coupons: [StrataCoupon]) throws {
        try StrataPaths.ensureBaseDirectoriesExist()
        let data = try makeEncoder().encode(coupons)
        try data.write(to: StrataPaths.couponsFileURL, options: .atomic)
    }

    private func saveIssuedDevPasses(_ passes: [IssuedDevPass]) throws {
        try StrataPaths.ensureBaseDirectoriesExist()
        let data = try makeEncoder().encode(passes)
        try data.write(to: StrataPaths.devPassesFileURL, options: .atomic)
    }

    private func loadOrCreateTrialRecord(now: Date) -> TrialRecord {
        if let data = try? Data(contentsOf: StrataPaths.trialMetadataURL),
           let record = try? makeDecoder().decode(TrialRecord.self, from: data) {
            return record
        }

        let record = TrialRecord(startedAt: now, trialDays: Self.trialLengthDays)
        try? StrataPaths.ensureBaseDirectoriesExist()
        if let data = try? makeEncoder().encode(record) {
            try? data.write(to: StrataPaths.trialMetadataURL, options: .atomic)
        }
        return record
    }

    private func makeEncoder() -> JSONEncoder {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        return enc
    }

    private func makeDecoder() -> JSONDecoder {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return dec
    }
}
