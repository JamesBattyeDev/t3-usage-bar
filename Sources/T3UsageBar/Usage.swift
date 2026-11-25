import Foundation

struct LimitWindow: Decodable, Equatable {
    let id: String
    let label: String
    let kind: String?
    let usedPercent: Double?
    let resetsAt: String?

    private enum CodingKeys: String, CodingKey { case id, label, kind, usedPercent, resetsAt }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        label = (try? container.decode(String.self, forKey: .label)) ?? id
        kind = try? container.decode(String.self, forKey: .kind)
        usedPercent = try? container.decode(Double.self, forKey: .usedPercent)
        resetsAt = try? container.decode(String.self, forKey: .resetsAt)
    }

    var resetDate: Date? { resetsAt.flatMap(parseDate) }
    var percent: Int { max(0, Int((usedPercent ?? 0).rounded())) }
    var left: Int { Int((100 - min(max(usedPercent ?? 0, 0), 100)).rounded()) }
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

    private enum CodingKeys: String, CodingKey { case availableCount, nextExpiresAt }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        availableCount = try? container.decode(Int.self, forKey: .availableCount)
        nextExpiresAt = try? container.decode(String.self, forKey: .nextExpiresAt)
    }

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

    var left: Int { weekly.left }

    func resetPassed(at now: Date = Date()) -> Bool {
        weekly.resetDate.map { $0 <= now } ?? false
    }

    func staleAge(at now: Date = Date()) -> TimeInterval? {
        guard let checkedAt else { return nil }
        let age = now.timeIntervalSince(checkedAt)
        return age > staleAfter ? age : nil
    }
}

let staleAfter: TimeInterval = 30 * 60

private struct Lossy<Value: Decodable>: Decodable {
    let value: Value?
    init(from decoder: Decoder) throws { value = try? Value(from: decoder) }
}

private struct CacheFile: Decodable {
    struct Limits: Decodable {
        let checkedAt: Lossy<String>?
        let windows: Lossy<[Lossy<LimitWindow>]>?
        let resetCredits: Lossy<ResetCredits>?
    }
    let displayName: Lossy<String>?
    let enabled: Lossy<Bool>?
    let usageLimits: Lossy<Limits>?
}

let providerOrder: [String: (rank: Int, icon: String)] = [
    "claudeAgent": (0, "claude"),
    "codex": (1, "openai"),
    "grok": (2, "grok"),
    "antigravity": (3, "gemini"),
]

let cacheDirectory = ProcessInfo.processInfo.environment["T3_USAGE_CACHE_DIR"].map { URL(fileURLWithPath: $0) }
    ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".t3/caches")

final class UsageLoader {
    private struct Stamp: Equatable { let identity: AnyHashable?; let modified: Date?; let size: Int? }
    private var cache: [URL: (stamp: Stamp, provider: ProviderUsage?)] = [:]
    let directory: URL

    init(directory: URL = cacheDirectory) { self.directory = directory }

    func load() -> [ProviderUsage] {
        let keys: [URLResourceKey] = [.fileResourceIdentifierKey, .contentModificationDateKey, .fileSizeKey]
        let files = ((try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys)) ?? [])
            .filter { $0.pathExtension == "json" }
        var next: [URL: (stamp: Stamp, provider: ProviderUsage?)] = [:]
        for url in files {
            let values = try? url.resourceValues(forKeys: Set(keys))
            let stamp = Stamp(
                identity: (values?.fileResourceIdentifier as? NSObject).map(AnyHashable.init),
                modified: values?.contentModificationDate,
                size: values?.fileSize
            )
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
          file.enabled?.value != false,
          let limits = file.usageLimits?.value
    else { return nil }
    let measured = (limits.windows?.value ?? [])
        .compactMap(\.value)
        .filter { ($0.usedPercent.map { $0.isFinite && abs($0) < 100_000 }) == true }
    guard let weekly = measured.filter({ $0.kind == "weekly" }).max(by: { $0.usedPercent! < $1.usedPercent! }) else { return nil }
    let id = url.deletingPathExtension().lastPathComponent
    let credits = limits.resetCredits?.value
    return ProviderUsage(
        id: id,
        name: file.displayName?.value ?? id,
        icon: providerOrder[id]?.icon,
        weekly: weekly,
        others: measured.filter { $0.id != weekly.id && $0.percent > 0 }.sorted { $0.usedPercent! > $1.usedPercent! },
        resetCredits: max(0, credits?.availableCount ?? 0),
        resetCreditsExpire: credits?.expiryDate,
        checkedAt: limits.checkedAt?.value.flatMap(parseDate)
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

func formatAge(_ age: TimeInterval) -> String {
    let minutes = Int(age / 60)
    return minutes < 60 ? "\(minutes)m ago" : minutes < 1440 ? "\(minutes / 60)h ago" : "\(minutes / 1440)d ago"
}

func subtitle(for provider: ProviderUsage, at now: Date = Date()) -> String {
    var parts: [String] = []
    if let reset = provider.weekly.resetDate {
        parts.append(provider.resetPassed(at: now) ? "Reset \(formatReset(reset))" : "Resets \(formatReset(reset))")
    }
    return parts.joined(separator: " · ")
}

func othersLine(for provider: ProviderUsage) -> String? {
    provider.others.isEmpty ? nil : provider.others.map { "\($0.shortLabel) \($0.left)% left" }.joined(separator: " · ")
}

func staleLine(for provider: ProviderUsage, at now: Date = Date()) -> String? {
    let age = provider.staleAge(at: now).map { "T3 last checked \(formatAge($0))" }
    guard provider.resetPassed(at: now) else { return age }
    return ["Open T3 Code to refresh", age].compactMap { $0 }.joined(separator: " · ")
}

func resetCreditsLine(for provider: ProviderUsage) -> String? {
    guard provider.resetCredits > 0 else { return nil }
    let count = provider.resetCredits == 1 ? "1 reset" : "\(provider.resetCredits) resets"
    guard let expiry = provider.resetCreditsExpire else { return count }
    return "\(count) · expires \(formatReset(expiry))"
}
