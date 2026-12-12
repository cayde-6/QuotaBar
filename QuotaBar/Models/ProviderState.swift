import Foundation

/// Latest known state for one provider. Failures never discard the last valid quota.
struct ProviderState: Sendable {
    var quota: ProviderQuota?        // last VALID data, retained across errors
    var lastError: QuotaError?       // error from the most recent attempt, nil on success
    var lastAttempt: Date?
    /// True while `quota` is the snapshot saved by a previous launch rather than one this
    /// launch fetched. Cleared by the first successful fetch.
    var quotaIsRestored = false

    /// A snapshot stays fresh for the interval chosen in Settings.
    func freshnessDeadline(refreshIntervalMinutes: Int) -> Date? {
        quota?.fetchedAt.addingTimeInterval(TimeInterval(refreshIntervalMinutes) * 60)
    }

    func isStale(at date: Date, refreshIntervalMinutes: Int) -> Bool {
        guard let deadline = freshnessDeadline(refreshIntervalMinutes: refreshIntervalMinutes) else { return true }
        return date >= deadline
    }

    /// True when this provider has never produced valid data and the last error
    /// means it isn't set up on this machine at all (see `QuotaProvider.indicatesMissingSetup`).
    /// Once this launch has seen valid quota, the provider is never considered missing again —
    /// stale data is better shown than hidden. A snapshot restored from a previous launch
    /// doesn't count: if the CLI has since been uninstalled, the provider should still go.
    func isMissing(for provider: QuotaProvider) -> Bool {
        guard quota == nil || quotaIsRestored, let lastError else { return false }
        return provider.indicatesMissingSetup(lastError)
    }
}
