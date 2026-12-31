import XCTest
#if canImport(CryptoKit)
import CryptoKit
#endif
@testable import StrataCore

final class StrataCoreTests: XCTestCase {

    func testHardwareTierClassificationForM18GBAndM416GB() {
        XCTAssertEqual(MacHardwareProfile.classifyTier(memoryGB: 8), .compact8GB)
        XCTAssertEqual(MacHardwareProfile.classifyTier(memoryGB: 16), .balanced16GB)
        XCTAssertEqual(MacHardwareProfile.classifyTier(memoryGB: 24), .workstation24GBPlus)
        XCTAssertEqual(MacHardwareProfile.classifyTier(memoryGB: 36), .workstation24GBPlus)
    }

    func testM18GBGamingBottleEnablesLeanModeAndLowMemory() {
        let m1Air8GB = MacHardwareProfile(
            chipName: "Apple M1",
            isAppleSilicon: true,
            totalMemoryGB: 8,
            performanceCoreCount: 4,
            totalCoreCount: 8,
            isRosettaInstalled: true,
            macOSVersionString: "macOS 15.2.0"
        )

        let settings = BottleSettings.recommended(for: .gaming, hardware: m1Air8GB)
        XCTAssertTrue(settings.lowMemoryMode)
        XCTAssertTrue(settings.steamLeanMode)
        XCTAssertTrue(settings.autoReclaimRAM)
        XCTAssertEqual(settings.graphicsBackend, .dxmt)
        XCTAssertEqual(settings.syncMode, .msync)

        let env = m1Air8GB.recommendedWineEnvironment(
            backend: settings.graphicsBackend,
            syncMode: settings.syncMode,
            metalHUD: false,
            lowMemoryMode: settings.lowMemoryMode
        )
        XCTAssertEqual(env["WINEMSYNC"], "1")
        XCTAssertEqual(env["DXMT_METALFX_SPATIAL_SWAPCHAIN"], "0")
        XCTAssertEqual(env["WINE_LARGE_ADDRESS_AWARE"], "1")
    }

    func testM416GBGamingBottleUnlocksFullRetinaAndStandardSteam() {
        let m4Air16GB = MacHardwareProfile(
            chipName: "Apple M4",
            isAppleSilicon: true,
            totalMemoryGB: 16,
            performanceCoreCount: 4,
            totalCoreCount: 10,
            isRosettaInstalled: true,
            macOSVersionString: "macOS 15.3.0"
        )

        let settings = BottleSettings.recommended(for: .gaming, hardware: m4Air16GB)
        XCTAssertFalse(settings.lowMemoryMode)
        XCTAssertFalse(settings.steamLeanMode)
        XCTAssertTrue(settings.retinaMode)
        XCTAssertEqual(settings.graphicsBackend, .dxmt)
    }

    func testLicenseKeyFormatValidation() {
        XCTAssertTrue(LicenseManager.isValidKeyFormat("STRATA-A1B2-C3D4-E5F6"))
        XCTAssertTrue(LicenseManager.isValidKeyFormat("  strata-9999-abcd-1234 "))
        XCTAssertFalse(LicenseManager.isValidKeyFormat("INVALID-KEY"))
        XCTAssertFalse(LicenseManager.isValidKeyFormat("STRATA-123-4567-8901"))
    }

    #if canImport(CryptoKit)
    func testOfflineEd25519LicenseSignatureVerificationAndTamperDetection() throws {
        let privateKey = Curve25519.Signing.PrivateKey()
        let publicKeyData = privateKey.publicKey.rawRepresentation
        let manager = LicenseManager(publicKeyBase64: publicKeyData.base64EncodedString())

        let expires = Date().addingTimeInterval(365 * 86400)
        let unsigned = StrataLicense(
            licenseKey: "STRATA-2026-MAC4-M18G",
            holderEmail: "founder@strata.app",
            issuedAt: Date(),
            expiresAt: expires,
            seatsAllowed: 2,
            signatureBase64: ""
        )

        let signature = try privateKey.signature(for: Data(unsigned.canonicalSigningPayload.utf8))
        let signed = StrataLicense(
            licenseKey: unsigned.licenseKey,
            holderEmail: unsigned.holderEmail,
            issuedAt: unsigned.issuedAt,
            expiresAt: unsigned.expiresAt,
            seatsAllowed: unsigned.seatsAllowed,
            signatureBase64: signature.base64EncodedString()
        )

        XCTAssertTrue(manager.verifySignature(for: signed, publicKeyData: publicKeyData))

        // Tamper with seat count and ensure signature fails
        let tampered = StrataLicense(
            licenseKey: signed.licenseKey,
            holderEmail: signed.holderEmail,
            issuedAt: signed.issuedAt,
            expiresAt: signed.expiresAt,
            seatsAllowed: 99,
            signatureBase64: signed.signatureBase64
        )
        XCTAssertFalse(manager.verifySignature(for: tampered, publicKeyData: publicKeyData))
    }
    #endif

    func testLocalizedPricingEquivalents() {
        XCTAssertEqual(LocalizedPricing.forCurrentLocale(Locale(identifier: "de_DE")).formattedAnnualPrice, "€15")
        XCTAssertEqual(LocalizedPricing.forCurrentLocale(Locale(identifier: "en_US")).formattedAnnualPrice, "$15")
        XCTAssertEqual(LocalizedPricing.forCurrentLocale(Locale(identifier: "en_GB")).formattedAnnualPrice, "£13")
    }
}
