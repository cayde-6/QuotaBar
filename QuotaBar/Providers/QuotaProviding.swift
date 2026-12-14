/// One provider's quota source. The trigger is only meaningful for providers that may need
/// to prompt the user or run a CLI (Claude); providers that never do ignore it.
protocol QuotaProviding: Sendable {
    func fetch(trigger: RefreshTrigger) async throws -> ProviderQuota
}
