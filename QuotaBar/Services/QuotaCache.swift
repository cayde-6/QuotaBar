import Foundation

/// Keeps the last successful snapshot per provider across launches, so a restart shows
/// the last known numbers (marked stale by their age) instead of nothing until the next
/// fetch succeeds. Only percentages and reset dates are stored — never credentials.
enum QuotaCache {
    private static func key(for provider: QuotaProvider) -> String {
        "cachedQuota.\(provider.rawValue)"
    }

    static func load(_ provider: QuotaProvider, from defaults: UserDefaults) -> ProviderQuota? {
        guard let data = defaults.data(forKey: key(for: provider)) else { return nil }
        // A snapshot written by a different version that no longer decodes is simply dropped.
        guard let quota = try? JSONDecoder().decode(ProviderQuota.self, from: data) else {
            defaults.removeObject(forKey: key(for: provider))
            return nil
        }
        return quota
    }

    static func save(_ quota: ProviderQuota?, for provider: QuotaProvider, to defaults: UserDefaults) {
        guard let quota, let data = try? JSONEncoder().encode(quota) else {
            defaults.removeObject(forKey: key(for: provider))
            return
        }
        defaults.set(data, forKey: key(for: provider))
    }
}
