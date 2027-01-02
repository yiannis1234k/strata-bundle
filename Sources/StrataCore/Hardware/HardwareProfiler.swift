import Foundation
#if canImport(Darwin)
import Darwin
#endif

/// Memory and performance tier automatically calibrated for Apple Silicon Macs.
public enum HardwareTier: String, Codable, CaseIterable, Sendable {
    /// 8GB Unified Memory (M-Series Macs with 8GB RAM).
    /// Applies aggressive memory savings: lightweight Steam flags, DXMT default,
    /// automatic idle wineserver cleanup, and conservative shader caches.
    case compact8GB

    /// 16GB Unified Memory (M-Series Macs with 16GB RAM).
    /// Full DXMT + MSync + Retina support with generous VRAM allocation.
    case balanced16GB

    /// 24GB+ Unified Memory (M-Series Pro / Max / Ultra Macs).
    /// Unrestricted multi-bottle concurrency and high-resolution scaling.
    case workstation24GBPlus

    public var displayName: String {
        switch self {
        case .compact8GB: return "Compact 8GB Profile"
        case .balanced16GB: return "Balanced 16GB Profile"
        case .workstation24GBPlus: return "Workstation 24GB+ Profile"
        }
    }

    public var summary: String {
        switch self {
        case .compact8GB:
            return "Built for M-Series with just 8GB RAM: trims Steam background helpers, favors low-footprint DXMT, and reclaims idle Wine RAM automatically."
        case .balanced16GB:
            return "Tuned for 16GB M-Series Macs: full Steam UI, DXMT Metal acceleration, MSync, and crisp Retina scaling."
        case .workstation24GBPlus:
            return "Full throughput for 24GB+ M-Series Macs: parallel bottles, high-DPI rendering, and expanded Metal shader caches."
        }
    }

    /// Recommended maximum GPU / Wine memory budget in megabytes before warning the user.
    public var recommendedAppMemoryBudgetMB: Int {
        switch self {
        case .compact8GB: return 4600
        case .balanced16GB: return 11200
        case .workstation24GBPlus: return 18400
        }
    }
}

/// Snapshot of the host Mac's hardware capabilities.
public struct MacHardwareProfile: Codable, Equatable, Sendable {
    public let chipName: String
    public let isAppleSilicon: Bool
    public let totalMemoryGB: Int
    public let performanceCoreCount: Int
    public let totalCoreCount: Int
    public let isRosettaInstalled: Bool
    public let macOSVersionString: String
    public let tier: HardwareTier

    public init(
        chipName: String,
        isAppleSilicon: Bool,
        totalMemoryGB: Int,
        performanceCoreCount: Int,
        totalCoreCount: Int,
        isRosettaInstalled: Bool,
        macOSVersionString: String
    ) {
        self.chipName = chipName
        self.isAppleSilicon = isAppleSilicon
        self.totalMemoryGB = totalMemoryGB
        self.performanceCoreCount = performanceCoreCount
        self.totalCoreCount = totalCoreCount
        self.isRosettaInstalled = isRosettaInstalled
        self.macOSVersionString = macOSVersionString
        self.tier = Self.classifyTier(memoryGB: totalMemoryGB)
    }

    public static func classifyTier(memoryGB: Int) -> HardwareTier {
        if memoryGB <= 10 {
            return .compact8GB
        } else if memoryGB <= 20 {
            return .balanced16GB
        } else {
            return .workstation24GBPlus
        }
    }

    /// Default environment variables recommended for fast Wine loading and smooth execution on M-Series Macs.
    /// IMPORTANT: Graphics DLL overrides for Steam/Epic vs games are applied per-launch so Steam/Epic UI uses
    /// app-local DXVK-macOS while games get native DXMT Metal translation.
    public func recommendedWineEnvironment(
        backend: GraphicsBackend,
        syncMode: SyncMode,
        metalHUD: Bool,
        lowMemoryMode: Bool,
        performanceProfile: PerformanceProfile = .balanced,
        enableGameMetalFX: Bool = false
    ) -> [String: String] {
        var env: [String: String] = [
            "LANG": "en_US.UTF-8",
            "LC_ALL": "en_US.UTF-8",
            "WINEARCH": "win64",
            "WINEDEBUG": "err+all,fixme-all",
            "WINE_DISABLE_FAST_SYNC": "0",
            "STAGING_SHARED_MEMORY": "1",
            "ROSETTA_ADVERTISE_AVX": "1",
            "WINE_LARGE_ADDRESS_AWARE": "1",
            "SSL_CERT_FILE": "/etc/ssl/cert.pem",
            "CURL_CA_BUNDLE": "/etc/ssl/cert.pem",
            "MTL_SHADER_VALIDATION": "0",
            "MVK_CONFIG_LOG_LEVEL": "1",
            "MVK_CONFIG_RESUME_LOST_DEVICE": "1",
            "DXVK_LOG_LEVEL": "none",
            "DXVK_ASYNC": "1",
            "DXVK_STATE_CACHE": "1",
            "DXVK_STATE_CACHE_PATH": StrataPaths.shaderCacheDirectory.path,
            "DXMT_LOG_LEVEL": "error",
            "DXMT_SHADER_CACHE_PATH": StrataPaths.shaderCacheDirectory.path,
            "WINEDLLOVERRIDES": "winemenubuilder.exe,gameoverlayrenderer64,gameoverlayrenderer,nvapi64,nvngx=d"
        ]

        switch syncMode {
        case .msync:
            env["WINEMSYNC"] = "1"
            env["WINEESYNC"] = "0"
        case .esync:
            env["WINEESYNC"] = "1"
            env["WINEMSYNC"] = "0"
        case .none:
            env["WINEMSYNC"] = "0"
            env["WINEESYNC"] = "0"
        }

        let isUltra = performanceProfile == .ultra8GB
        let usePerfMode = lowMemoryMode || performanceProfile == .cool8GB || isUltra
        let targetFPS = isUltra ? "45" : "60"
        if usePerfMode {
            env["DXVK_FRAME_RATE"] = targetFPS
            env["MVK_CONFIG_PREFILL_METAL_COMMAND_BUFFERS"] = "0"
            env["MVK_CONFIG_SYNCHRONOUS_QUEUE_SUBMITS"] = "0"
        }

        switch backend {
        case .dxmt:
            // Keep DXMT_METALFX_SPATIAL_SWAPCHAIN off by default: experimental swapchain scaling crashes Unity/Unreal
            // games on scene transitions. 8GB Performance Mode instead uses 1x scaling + FPS cap + RAM Guard.
            env["DXMT_METALFX_SPATIAL_SWAPCHAIN"] = "0"
            if usePerfMode {
                env["DXMT_CONFIG"] = "d3d11.preferredMaxFrameRate=\(targetFPS)"
            }
        case .dxvk:
            env["DXMT_METALFX_SPATIAL_SWAPCHAIN"] = "0"
        case .d3dMetalUserSupplied:
            env["D3DM_ENABLE_METALFX"] = "0"
        case .wineD3D:
            env["WINE_D3D_CONFIG"] = "renderer=gl"
            env["WINEDLLOVERRIDES"] = "d3d11,d3d10core,dxgi=b;winemenubuilder.exe=d"
        }

        if metalHUD {
            env["MTL_HUD_ENABLED"] = "1"
        }

        return env
    }
}

/// Live system memory pressure snapshot for the Performance dashboard.
public struct MemoryTelemetry: Equatable, Sendable {
    public let totalGB: Double
    public let usedGB: Double
    public let availableGB: Double
    public let pressureLevel: MemoryPressureLevel

    public var usedFraction: Double {
        guard totalGB > 0 else { return 0 }
        return min(max(usedGB / totalGB, 0), 1)
    }

    public init(totalGB: Double, usedGB: Double, availableGB: Double, pressureLevel: MemoryPressureLevel) {
        self.totalGB = totalGB
        self.usedGB = usedGB
        self.availableGB = availableGB
        self.pressureLevel = pressureLevel
    }
}

public enum MemoryPressureLevel: String, Sendable {
    case nominal
    case elevated
    case critical

    public var label: String {
        switch self {
        case .nominal: return "Smooth"
        case .elevated: return "Elevated"
        case .critical: return "Tight — Free RAM"
        }
    }
}

/// Inspects the current Mac using Darwin `sysctl` and `mach` APIs.
public enum HardwareProfiler {
    public static func detectCurrentMac() -> MacHardwareProfile {
        let totalBytes = ProcessInfo.processInfo.physicalMemory
        let totalGB = max(1, Int((Double(totalBytes) / 1_073_741_824.0).rounded()))
        let totalCores = ProcessInfo.processInfo.processorCount

        let chip = sysctlString("machdep.cpu.brand_string") ?? "Apple Silicon"
        let isArm = sysctlInt("hw.optional.arm64") == 1 || chip.localizedCaseInsensitiveContains("Apple")
        let pCores = sysctlInt("hw.perflevel0.physicalcpu") ?? max(4, totalCores / 2)
        let rosettaInstalled = Self.checkRosettaInstalled()

        let os = ProcessInfo.processInfo.operatingSystemVersion
        let versionString = "macOS \(os.majorVersion).\(os.minorVersion).\(os.patchVersion)"

        return MacHardwareProfile(
            chipName: chip,
            isAppleSilicon: isArm,
            totalMemoryGB: totalGB,
            performanceCoreCount: pCores,
            totalCoreCount: totalCores,
            isRosettaInstalled: rosettaInstalled,
            macOSVersionString: versionString
        )
    }

    private static func checkRosettaInstalled() -> Bool {
        let fm = FileManager.default
        let knownPaths = [
            "/Library/Apple/usr/share/rosetta/rosetta",
            "/Library/Apple/usr/libexec/oah/libRosettaRuntime",
            "/usr/libexec/rosetta/runtime",
            "/Library/Apple/System/Library/LaunchDaemons/com.apple.oahd.plist"
        ]
        if knownPaths.contains(where: { fm.fileExists(atPath: $0) }) {
            return true
        }
        // Definitive fallback: test running /usr/bin/true under x86_64 via Rosetta 2
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/arch")
        proc.arguments = ["-x86_64", "/usr/bin/true"]
        proc.standardOutput = Pipe()
        proc.standardError = Pipe()
        do {
            try proc.run()
            proc.waitUntilExit()
            return proc.terminationStatus == 0
        } catch {
            return false
        }
    }

    public static func currentMemoryTelemetry() -> MemoryTelemetry {
        let totalBytes = Double(ProcessInfo.processInfo.physicalMemory)
        let totalGB = totalBytes / 1_073_741_824.0

        #if canImport(Darwin)
        var pageSize: vm_size_t = 0
        host_page_size(mach_host_self(), &pageSize)

        var vmStats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &vmStats) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                host_statistics64(mach_host_self(), HOST_VM_INFO64, intPtr, &count)
            }
        }

        if result == KERN_SUCCESS {
            let active = Double(vmStats.active_count) * Double(pageSize)
            let wired = Double(vmStats.wire_count) * Double(pageSize)
            let compressed = Double(vmStats.compressor_page_count) * Double(pageSize)
            let usedBytes = active + wired + compressed
            let usedGB = min(totalGB, usedBytes / 1_073_741_824.0)
            let availableGB = max(0, totalGB - usedGB)
            let fraction = usedGB / max(totalGB, 1)

            let pressure: MemoryPressureLevel
            if fraction >= 0.85 {
                pressure = .critical
            } else if fraction >= 0.70 {
                pressure = .elevated
            } else {
                pressure = .nominal
            }

            return MemoryTelemetry(
                totalGB: totalGB,
                usedGB: usedGB,
                availableGB: availableGB,
                pressureLevel: pressure
            )
        }
        #endif

        return MemoryTelemetry(
            totalGB: totalGB,
            usedGB: totalGB * 0.45,
            availableGB: totalGB * 0.55,
            pressureLevel: .nominal
        )
    }

    private static func sysctlString(_ name: String) -> String? {
        #if canImport(Darwin)
        var size: size_t = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }
        return String(cString: buffer)
        #else
        return nil
        #endif
    }

    private static func sysctlInt(_ name: String) -> Int? {
        #if canImport(Darwin)
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname(name, &value, &size, nil, 0) == 0 else { return nil }
        return Int(value)
        #else
        return nil
        #endif
    }
}
