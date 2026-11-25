import Foundation

struct LimitWindow: Decodable, Equatable {
    let id: String
    let label: String
    let kind: String?
    let usedPercent: Double?
    let resetsAt: String?

    var resetDate: Date? { resetsAt.flatMap(parseDate) }
    var percent: Int { Int((usedPercent ?? 0).rounded()) }
    var shortLabel: String {
        let trimmed = label
            .replacingOccurrences(of: "Weekly · ", with: "")
            .replacingOccurrences(of: " · Weekly", with: "")
        return trimmed.isEmpty ? label : trimmed
    }
}

struct ResetCredits: Decodable {
    let availableCount: Int?
    let nextExpiresAt: String?

    var expiryDate: Date? { nextExpiresAt.flatMap(parseDate) }
}

struct ProviderUsage: Identifiable, Equatable {
    let id: String
    let name: String
    let icon: String?
    let weekly: LimitWindow
    let others: [LimitWindow]
    let resetCredits: Int
    let resetCreditsExpire: Date?
    let checkedAt: Date?

    var percent: Int { weekly.percent }
}

private struct CacheFile: Decodable {
    struct Limits: Decodable {
        let checkedAt: String?
        let windows: [LimitWindow]?
        let resetCredits: ResetCredits?
    }
    let displayName: String?
    let enabled: Bool?
    let usageLimits: Limits?
}

private let providerOrder: [String: (rank: Int, icon: String)] = [
    "claudeAgent": (0, "claude"),
    "codex": (1, "openai"),
    "grok": (2, "grok"),
    "antigravity": (3, "gemini"),
]

let cacheDirectory = ProcessInfo.processInfo.environment["T3_USAGE_CACHE_DIR"].map { URL(fileURLWithPath: $0) }
    ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".t3/caches")

final class UsageLoader {
    private struct Stamp: Equatable { let modified: Date?; let size: Int? }
    private var cache: [URL: (stamp: Stamp, provider: ProviderUsage?)] = [:]
    let directory: URL

    init(directory: URL = cacheDirectory) { self.directory = directory }

    func load() -> [ProviderUsage] {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey]
        let files = ((try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys)) ?? [])
            .filter { $0.pathExtension == "json" }
        var next: [URL: (stamp: Stamp, provider: ProviderUsage?)] = [:]
        for url in files {
            let values = try? url.resourceValues(forKeys: Set(keys))
            let stamp = Stamp(modified: values?.contentModificationDate, size: values?.fileSize)
            if let hit = cache[url], hit.stamp == stamp {
                next[url] = hit
            } else {
                next[url] = (stamp, parseProvider(at: url))
            }
        }
        cache = next
        return next.values.compactMap(\.provider).sorted {
            let a = providerOrder[$0.id]?.rank ?? Int.max, b = providerOrder[$1.id]?.rank ?? Int.max
            return a == b ? $0.name < $1.name : a < b
        }
    }
}

func loadProviders(in directory: URL = cacheDirectory) -> [ProviderUsage] {
    UsageLoader(directory: directory).load()
}

private func parseProvider(at url: URL) -> ProviderUsage? {
    guard let data = try? Data(contentsOf: url),
          let file = try? JSONDecoder().decode(CacheFile.self, from: data),
          file.enabled != false,
          let limits = file.usageLimits
    else { return nil }
    let measured = (limits.windows ?? []).filter { ($0.usedPercent.map { $0.isFinite && abs($0) < 100_000 }) == true }
    guard let weekly = measured.filter({ $0.kind == "weekly" }).max(by: { $0.usedPercent! < $1.usedPercent! }) else { return nil }
    let id = url.deletingPathExtension().lastPathComponent
    return ProviderUsage(
        id: id,
        name: file.displayName ?? id,
        icon: providerOrder[id]?.icon,
        weekly: weekly,
        others: measured.filter { $0.id != weekly.id && $0.percent > 0 }.sorted { $0.usedPercent! > $1.usedPercent! },
        resetCredits: limits.resetCredits?.availableCount ?? 0,
        resetCreditsExpire: limits.resetCredits?.expiryDate,
        checkedAt: limits.checkedAt.flatMap(parseDate)
    )
}

private let isoFractional: ISO8601DateFormatter = {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return formatter
}()
private let isoPlain = ISO8601DateFormatter()
private let resetFormatter: DateFormatter = {
    let formatter = DateFormatter()
    formatter.setLocalizedDateFormatFromTemplate("EEEjmm")
    return formatter
}()

func parseDate(_ string: String) -> Date? {
    isoFractional.date(from: string) ?? isoPlain.date(from: string)
}

func formatReset(_ date: Date) -> String {
    resetFormatter.string(from: date)
}

func subtitle(for provider: ProviderUsage) -> String {
    var parts: [String] = []
    if let reset = provider.weekly.resetDate { parts.append("Resets \(formatReset(reset))") }
    parts += provider.others.map { "\($0.shortLabel) \($0.percent)%" }
    return parts.joined(separator: " · ")
}

func resetCreditsLine(for provider: ProviderUsage) -> String? {
    guard provider.resetCredits > 0 else { return nil }
    let count = provider.resetCredits == 1 ? "1 reset" : "\(provider.resetCredits) resets"
    guard let expiry = provider.resetCreditsExpire else { return count }
    return "\(count) · expires \(formatReset(expiry))"
}
