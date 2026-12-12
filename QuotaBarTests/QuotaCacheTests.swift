import Foundation
import Testing

@Suite("Quota cache across launches")
struct QuotaCacheTests {
    private func makeDefaults() -> (UserDefaults, String) {
        let suiteName = "QuotaBar.QuotaCacheTests.\(UUID().uuidString)"
        return (UserDefaults(suiteName: suiteName)!, suiteName)
    }

    private let sample = ProviderQuota(
        shortWindow: QuotaWindow(remainingPercentage: 63, resetsAt: Date(timeIntervalSince1970: 1_797_098_400)),
        weeklyWindow: QuotaWindow(remainingPercentage: 87.5, resetsAt: nil),
        planWindow: nil,
        fetchedAt: Date(timeIntervalSince1970: 1_797_090_000)
    )

    @Test("a saved snapshot comes back unchanged, per provider")
    func roundTrip() {
        let (defaults, suiteName) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        #expect(QuotaCache.load(.claude, from: defaults) == nil)

        QuotaCache.save(sample, for: .claude, to: defaults)
        #expect(QuotaCache.load(.claude, from: defaults) == sample)
        #expect(QuotaCache.load(.codex, from: defaults) == nil)
    }

    @Test("saving nil clears the snapshot")
    func clear() {
        let (defaults, suiteName) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        QuotaCache.save(sample, for: .codex, to: defaults)
        QuotaCache.save(nil, for: .codex, to: defaults)
        #expect(QuotaCache.load(.codex, from: defaults) == nil)
    }

    @Test("an undecodable snapshot is dropped instead of crashing")
    func garbage() {
        let (defaults, suiteName) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        defaults.set(Data("not json".utf8), forKey: "cachedQuota.claude")
        #expect(QuotaCache.load(.claude, from: defaults) == nil)
        #expect(defaults.data(forKey: "cachedQuota.claude") == nil)
    }

    @Test("a restored snapshot is stale by its original age and doesn't keep a missing provider visible")
    func restoredState() {
        var state = ProviderState()
        state.quota = sample
        state.quotaIsRestored = true

        #expect(state.isStale(at: sample.fetchedAt.addingTimeInterval(6 * 60), refreshIntervalMinutes: 5))

        state.lastError = .notAuthenticated
        #expect(state.isMissing(for: .claude))

        state.quotaIsRestored = false
        #expect(!state.isMissing(for: .claude))
    }
}
