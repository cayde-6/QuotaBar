import Foundation
import Observation

/// Central state holder: owns both providers, runs refreshes, and exposes the
/// latest known state for the status bar and popover to render.
@MainActor
@Observable
final class QuotaStore {
    var codex = ProviderState()
    var claude = ProviderState()

    /// Updated on fetch events, setting changes, wake, and the next freshness deadline.
    private(set) var currentDate = Date()

    var lastSuccessfulUpdate: Date? {
        [
            isEnabled(.codex) ? codex.quota?.fetchedAt : nil,
            isEnabled(.claude) ? claude.quota?.fetchedAt : nil,
        ].compactMap { $0 }.max()
    }

    private(set) var enabledProviders: Set<QuotaProvider> = AppSettings.enabledProviders {
        didSet {
            AppSettings.enabledProviders = enabledProviders
            updateFreshness()
        }
    }

    var visibleProviders: [QuotaProvider] {
        ProviderSelection.visibleProviders(enabled: enabledProviders, codex: codex, claude: claude)
    }

    func isEnabled(_ provider: QuotaProvider) -> Bool {
        enabledProviders.contains(provider)
    }

    func setEnabled(_ provider: QuotaProvider, to enabled: Bool) {
        guard isEnabled(provider) != enabled else { return }
        if enabled {
            enabledProviders.insert(provider)
            // The user explicitly asked to see this provider again, so fetch now
            // instead of waiting for the next periodic refresh.
            refresher(for: provider).refresh(trigger: .userAction)
        } else {
            enabledProviders.remove(provider)
        }
    }

    /// True while at least one provider has a fetch in flight. A stored flag, updated
    /// from ProviderRefresher's onEvent callbacks, rather than computed on read — plain
    /// computed access into the two ProviderRefresher instances wouldn't be tracked by
    /// @Observable, so SwiftUI would never see it change.
    private(set) var isRefreshing = false

    /// One of `validRefreshIntervalsMinutes`, persisted across launches. Changing this
    /// restarts the auto-refresh loop immediately at the new interval — it does not, by
    /// itself, trigger a refresh.
    var refreshIntervalMinutes: Int = AppSettings.refreshIntervalMinutes {
        didSet {
            AppSettings.refreshIntervalMinutes = refreshIntervalMinutes
            refreshScheduler.startAutoRefreshLoop(intervalMinutes: refreshIntervalMinutes)
            updateFreshness()
        }
    }

    static var validRefreshIntervalsMinutes: [Int] { AppSettings.validRefreshIntervalsMinutes }

    /// Which output surface(s) currently show the quota readout. Changing this persists
    /// immediately and notifies `onSurfaceModeChange` so AppDelegate can show/hide the
    /// menu bar item and rail panel to match.
    var surfaceMode: SurfaceMode = AppSettings.surfaceMode {
        didSet {
            AppSettings.surfaceMode = surfaceMode
            onSurfaceModeChange?(surfaceMode)
        }
    }
    var onSurfaceModeChange: ((SurfaceMode) -> Void)?

    /// Called on the main actor whenever state changes, so the status bar image can be redrawn.
    /// A plain closure is simpler here than observation-tracking machinery for a single observer.
    var onUpdate: (() -> Void)?

    /// Sparkle-backed updates: background checks plus the Settings button.
    let updater = AppUpdater()

    private let codexRefresher = ProviderRefresher(provider: CodexQuotaProvider())
    // Longer than the default: on a manual Refresh an expired token may first wait up to 23s
    // for `claude mcp list` (ClaudeCLITokenRefresher) before the 20s usage request, plus time
    // spent on a Keychain prompt.
    private let claudeRefresher = ProviderRefresher(provider: ClaudeQuotaProvider(), timeout: 60)
    private let refreshScheduler = RefreshScheduler()

    init() {
        codex = Self.restoredState(for: .codex)
        claude = Self.restoredState(for: .claude)
        codexRefresher.onEvent = { [weak self] event in self?.apply(event, for: .codex, to: \.codex) }
        claudeRefresher.onEvent = { [weak self] event in self?.apply(event, for: .claude, to: \.claude) }
        refreshScheduler.onTick = { [weak self] trigger in self?.refresh(trigger: trigger) }
        refreshScheduler.mostRecentAttempt = { [weak self] in self?.mostRecentAttempt }
        refreshScheduler.onFreshnessCheck = { [weak self] date in
            self?.updateFreshness(at: date)
        }
    }

    func start() {
        updateFreshness()
        refresh(trigger: .launch) // the one automatic refresh allowed to prompt for Keychain access (but never to run the CLI)
        refreshScheduler.startAutoRefreshLoop(intervalMinutes: refreshIntervalMinutes)
        refreshScheduler.observeSystemWake()
    }

    /// Refreshes both providers independently: each publishes its own result to state as
    /// soon as it's ready, rather than waiting for both, so one stuck provider can never
    /// hide the other's already-available data. Idempotent — safe to call repeatedly
    /// (e.g. from a manual Refresh click) since ProviderRefresher skips a provider that
    /// already has a request in flight or abandoned.
    ///
    /// `trigger` is passed straight through to the providers. `.userAction` (the Refresh
    /// button, re-enabling a provider) may show a Keychain prompt and run the Claude Code CLI
    /// to renew an expired token; `.launch` may show the prompt but never runs the CLI;
    /// `.background` (timer, wake) does neither, or a rewritten Keychain item could pop up a
    /// system dialog unprompted and `claude mcp list` would hit the network in the background.
    func refresh(trigger: RefreshTrigger) {
        for provider in QuotaProvider.allCases where isEnabled(provider) {
            refresher(for: provider).refresh(trigger: trigger)
        }
    }

    private func refresher(for provider: QuotaProvider) -> ProviderRefresher {
        provider == .codex ? codexRefresher : claudeRefresher
    }

    /// The last snapshot a previous launch saved, if any. It carries its original
    /// `fetchedAt`, so the freshness check marks it stale exactly as it would have been.
    private static func restoredState(for provider: QuotaProvider) -> ProviderState {
        var state = ProviderState()
        state.quota = QuotaCache.load(provider, from: .standard)
        state.quotaIsRestored = state.quota != nil
        return state
    }

    private func apply(
        _ event: ProviderRefreshEvent,
        for provider: QuotaProvider,
        to state: ReferenceWritableKeyPath<QuotaStore, ProviderState>
    ) {
        switch event {
        case .started:
            self[keyPath: state].lastAttempt = Date()
        case .finished(.success(let quota)):
            self[keyPath: state].quota = quota
            self[keyPath: state].quotaIsRestored = false
            self[keyPath: state].lastError = nil
            QuotaCache.save(quota, for: provider, to: .standard)
        case .finished(.failure(let error)):
            self[keyPath: state].lastError = error
            // A provider that has since been uninstalled or signed out for good must not
            // be kept alive on the next launch by an old snapshot.
            if self[keyPath: state].quotaIsRestored, provider.indicatesMissingSetup(error) {
                QuotaCache.save(nil, for: provider, to: .standard)
            }
        case .timedOut:
            self[keyPath: state].lastError = .timedOut
        }
        isRefreshing = codexRefresher.isRefreshing || claudeRefresher.isRefreshing
        updateFreshness()
    }

    private func updateFreshness(at date: Date = Date()) {
        currentDate = date
        let nextDeadline = QuotaProvider.allCases
            .filter { isEnabled($0) }
            .compactMap { provider in
                let state = provider == .codex ? codex : claude
                return state.freshnessDeadline(refreshIntervalMinutes: refreshIntervalMinutes)
            }
            .filter { $0 > date }
            .min()
        refreshScheduler.scheduleFreshnessCheck(at: nextDeadline)
        onUpdate?()
    }

    private var mostRecentAttempt: Date? {
        let codexAttempt = isEnabled(.codex) ? codex.lastAttempt : nil
        let claudeAttempt = isEnabled(.claude) ? claude.lastAttempt : nil
        switch (codexAttempt, claudeAttempt) {
        case let (a?, b?): return max(a, b)
        case let (a?, nil): return a
        case let (nil, b?): return b
        case (nil, nil): return nil
        }
    }
}
