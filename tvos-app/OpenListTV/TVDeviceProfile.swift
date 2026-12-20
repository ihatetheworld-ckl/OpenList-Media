import Darwin
import Foundation

enum TVHardwareTier: String {
    case hdLegacy = "低内存 · 1080P 优先"
    case tv4kMid = "4K 均衡硬解"
    case tv4kHigh = "4K 原盘 · 高性能"
}

struct TVDeviceProfile {
    static let current = TVDeviceProfile.detect()

    let machineId: String
    let modelDisplayName: String
    let physicalMemoryBytes: UInt64
    let cpuCores: Int
    let tier: TVHardwareTier

    // OpenList embedded Go core tuning
    let openListMemoryLimitMB: Int
    let openListMaxConcurrency: Int

    // libmpv playback & cache tuning
    let demuxerMaxBytes: String
    let demuxerMaxBackBytes: String
    let streamBufferSize: String
    let cacheSecs: String
    let vdLavcThreads: String
    let enableHDRColorspaceHint: Bool

    // UI & poster cache tuning
    let prefer4KQuality: Bool
    let posterMemoryLimit: Int

    var memoryGBFormatted: String {
        let gb = Double(physicalMemoryBytes) / 1_073_741_824.0
        return String(format: "%.1f GB", gb)
    }

    var summaryLine: String {
        "\(modelDisplayName) (\(machineId)) · \(memoryGBFormatted) RAM · \(cpuCores) 核"
    }

    var tuningDetails: String {
        "OpenList 内存上限 \(openListMemoryLimitMB)MB · MPV 缓冲 \(demuxerMaxBytes) · 优先 \(prefer4KQuality ? "4K 原盘" : "1080P")"
    }

    static func detect() -> TVDeviceProfile {
        let machine = readMachineIdentifier()
        let mem = ProcessInfo.processInfo.physicalMemory
        let cores = max(2, ProcessInfo.processInfo.activeProcessorCount)
        let modelName = displayName(for: machine)

        // Tier classification: supports current Apple TV HD / 4K 1st-3rd gen and future newer models cleanly.
        let tier: TVHardwareTier
        if machine == "AppleTV5,3" || mem <= 2_600_000_000 {
            tier = .hdLegacy
        } else if machine == "AppleTV6,2" || machine == "AppleTV11,1" || mem <= 3_700_000_000 {
            tier = .tv4kMid
        } else {
            tier = .tv4kHigh
        }

        switch tier {
        case .hdLegacy:
            return TVDeviceProfile(
                machineId: machine,
                modelDisplayName: modelName,
                physicalMemoryBytes: mem,
                cpuCores: cores,
                tier: tier,
                openListMemoryLimitMB: 24,
                openListMaxConcurrency: 32,
                demuxerMaxBytes: "48MiB",
                demuxerMaxBackBytes: "12MiB",
                streamBufferSize: "2MiB",
                cacheSecs: "15",
                vdLavcThreads: "2",
                enableHDRColorspaceHint: false,
                prefer4KQuality: false,
                posterMemoryLimit: 80
            )
        case .tv4kMid:
            return TVDeviceProfile(
                machineId: machine,
                modelDisplayName: modelName,
                physicalMemoryBytes: mem,
                cpuCores: cores,
                tier: tier,
                openListMemoryLimitMB: 48,
                openListMaxConcurrency: 64,
                demuxerMaxBytes: "128MiB",
                demuxerMaxBackBytes: "32MiB",
                streamBufferSize: "4MiB",
                cacheSecs: "35",
                vdLavcThreads: String(min(4, cores)),
                enableHDRColorspaceHint: true,
                prefer4KQuality: true,
                posterMemoryLimit: 180
            )
        case .tv4kHigh:
            return TVDeviceProfile(
                machineId: machine,
                modelDisplayName: modelName,
                physicalMemoryBytes: mem,
                cpuCores: cores,
                tier: tier,
                openListMemoryLimitMB: 96,
                openListMaxConcurrency: 96,
                demuxerMaxBytes: "256MiB",
                demuxerMaxBackBytes: "64MiB",
                streamBufferSize: "4MiB",
                cacheSecs: "45",
                vdLavcThreads: String(min(6, cores)),
                enableHDRColorspaceHint: true,
                prefer4KQuality: true,
                posterMemoryLimit: 300
            )
        }
    }

    private static func readMachineIdentifier() -> String {
        var systemInfo = utsname()
        uname(&systemInfo)
        let mirror = Mirror(reflecting: systemInfo.machine)
        let id = mirror.children.reduce(into: "") { acc, el in
            guard let v = el.value as? Int8, v != 0 else { return }
            acc.append(Character(UnicodeScalar(UInt8(v))))
        }
        return id.isEmpty ? "AppleTV" : id
    }

    private static func displayName(for machine: String) -> String {
        switch machine {
        case "AppleTV5,3": return "Apple TV HD (A8)"
        case "AppleTV6,2": return "Apple TV 4K (第 1 代 · A10X)"
        case "AppleTV11,1": return "Apple TV 4K (第 2 代 · A12)"
        case "AppleTV14,1": return "Apple TV 4K (第 3 代 · A15)"
        case "arm64", "x86_64": return "Apple TV Simulator"
        default: return "Apple TV (\(machine))"
        }
    }
}
