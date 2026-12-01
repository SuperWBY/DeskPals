import Foundation

/// Simple in-memory rate limit + short TTL cache for companion AI lines.
public final class PetSpeechCache: @unchecked Sendable {
    private struct Entry {
        let line: String
        let storedAt: Date
    }

    private var cache: [String: Entry] = [:]
    private var lastCallAt: Date = .distantPast
    private let minInterval: TimeInterval
    private let ttl: TimeInterval
    private let lock = NSLock()

    public init(minInterval: TimeInterval = 8.0, ttl: TimeInterval = 120.0) {
        self.minInterval = minInterval
        self.ttl = ttl
    }

    public func cachedLine(for key: String, now: Date = Date()) -> String? {
        lock.lock()
        defer { lock.unlock() }
        guard let entry = cache[key], now.timeIntervalSince(entry.storedAt) <= ttl else {
            cache.removeValue(forKey: key)
            return nil
        }
        return entry.line
    }

    public func store(_ line: String, for key: String, now: Date = Date()) {
        lock.lock()
        defer { lock.unlock() }
        cache[key] = Entry(line: line, storedAt: now)
        lastCallAt = now
        if cache.count > 48 {
            let sorted = cache.sorted { $0.value.storedAt < $1.value.storedAt }
            for (k, _) in sorted.prefix(cache.count - 40) {
                cache.removeValue(forKey: k)
            }
        }
    }

    public func shouldThrottle(now: Date = Date()) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return now.timeIntervalSince(lastCallAt) < minInterval
    }

    public func markAttempt(now: Date = Date()) {
        lock.lock()
        defer { lock.unlock() }
        lastCallAt = now
    }

    public static func cacheKey(
        moment: PetSpeechLibrary.Moment,
        personaId: String,
        openToday: Int,
        nextTitle: String?
    ) -> String {
        "\(moment.rawValue)|\(personaId)|\(openToday)|\(nextTitle ?? "-")"
    }
}
