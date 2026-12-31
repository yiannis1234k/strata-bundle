import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif

public enum LicenseError: LocalizedError, Sendable {
    case invalidFormat
    case invalidSignature
    case expired

    public var errorDescription: String? {
        switch self {
        case .invalidFormat:
            return "That license key doesn't look right. Keys follow the format STRATA-XXXX-XXXX-XXXX."
        case .invalidSignature:
            return "Unable to verify this Strata Pass license signature."
        case .expired:
            return "This Strata Pass subscription has expired. Renew for €15/year to continue."
        }
    }
}

private struct TrialRecord: Codable {
    let startedAt: Date
    let trialDays: Int
}

/// Manages Strata's €15/year (or local currency) Strata Pass licensing, 14-day full-featured free trial,
/// and offline-verifiable Ed25519 cryptographic license validation.
public actor LicenseManager {
    public static let trialLengthDays = 14

    /// Public Ed25519 verification key (replace with your production signing public key before release).
    /// Private key stays exclusively on your LemonSqueezy/Stripe webhook backend.
    private let publicKeyBytes: Data

    public init(publicKeyBase64: String? = nil) {
        if let publicKeyBase64, let data = Data(base64Encoded: publicKeyBase64) {
            self.publicKeyBytes = data
        } else {
            // Deterministic 32-byte placeholder key for local development / unit tests
            self.publicKeyBytes = Data(repeating: 0x42, count: 32)
        }
    }

    public func currentStatus(now: Date = Date()) -> LicenseStatus {
        // 1. Check active signed license on disk
        if let data = try? Data(contentsOf: StrataPaths.licenseFileURL),
           let license = try? makeDecoder().decode(StrataLicense.self, from: data) {
            if license.expiresAt > now {
                return .active(license: license)
            } else {
                return .expired(expiredAt: license.expiresAt)
            }
        }

        // 2. Otherwise evaluate or initialize the 14-day full-featured trial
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

    /// Activates a signed license payload (received from your payment webhook / activation server)
    /// and saves it locally for offline use.
    public func activate(license: StrataLicense, now: Date = Date()) throws -> LicenseStatus {
        guard license.expiresAt > now else {
            throw LicenseError.expired
        }
        guard verifySignature(for: license, publicKeyData: publicKeyBytes) else {
            throw LicenseError.invalidSignature
        }

        try StrataPaths.ensureBaseDirectoriesExist()
        let data = try makeEncoder().encode(license)
        try data.write(to: StrataPaths.licenseFileURL, options: .atomic)
        return .active(license: license)
    }

    /// Convenience key format validator for the Strata Pass UI (`STRATA-XXXX-XXXX-XXXX`).
    public nonisolated static func isValidKeyFormat(_ key: String) -> Bool {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let pattern = #"^STRATA-[A-Z0-9]{4}-[A-Z0-9]{4}-[A-Z0-9]{4}$"#
        return trimmed.range(of: pattern, options: .regularExpression) != nil
    }

    public func deactivateLicense() throws {
        if FileManager.default.fileExists(atPath: StrataPaths.licenseFileURL.path) {
            try FileManager.default.removeItem(at: StrataPaths.licenseFileURL)
        }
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
