import Foundation
import XCTest
@testable import CodexRateLimitsCore

final class AccountQuotaCatalogTests: XCTestCase {
    private var home: URL!

    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("AccountQuotaCatalogTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: home)
    }

    private func makeProfile(_ name: String, accountID: String? = nil, sub: String? = nil, email: String? = nil, config: String = "") throws -> URL {
        let dir = home.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("sessions"), withIntermediateDirectories: true)
        try Data(config.utf8).write(to: dir.appendingPathComponent("config.toml"))
        if let accountID, let sub {
            var claims: [String: Any] = ["sub": sub]
            if let email { claims["email"] = email }
            let encoded = try JSONSerialization.data(withJSONObject: claims).base64EncodedString().replacingOccurrences(of: "=", with: "")
            let auth: [String: Any] = [
                "tokens": [
                    "account_id": accountID,
                    "id_token": "hdr.\(encoded).sig",
                    "access_token": "tok-\(name)",
                ]
            ]
            try JSONSerialization.data(withJSONObject: auth).write(to: dir.appendingPathComponent("auth.json"))
        }
        return dir
    }

    func testPlanTargetsDeduplicatesIdenticalAccountPreservesWorkspacesAndSkipsLogOnlyFolders() throws {
        let primary = try makeProfile(".codex", accountID: "acct-A", sub: "user-1", email: "alice@work.com")
        let duplicate = try makeProfile(".codex-cli", accountID: "acct-A", sub: "user-1", email: "alice@work.com")
        let otherWorkspace = try makeProfile(".codex-team", accountID: "acct-B", sub: "user-1", email: "alice@work.com")
        let otherUser = try makeProfile(".codex-2", accountID: "acct-C", sub: "user-2", email: "bob@gmail.com")
        let logOnly = try makeProfile(".codex-archive")

        let selection = CodexHomeSelection(activeHome: primary, localHomes: [primary, duplicate, otherWorkspace, otherUser, logOnly])
        let targets = AccountQuotaDeduplicator.planTargets(selection: selection, environment: [:], home: home)

        XCTAssertEqual(targets.count, 3)
        XCTAssertTrue(targets[0].isPrimary)
        XCTAssertEqual(targets[0].codexHome, CodexPaths.canonical(primary).path)
        XCTAssertEqual(Set(targets[0].sourceHomes), Set([CodexPaths.canonical(primary).path, CodexPaths.canonical(duplicate).path]))
        XCTAssertEqual(Set(targets.dropFirst().map(\.codexHome)), Set([CodexPaths.canonical(otherWorkspace).path, CodexPaths.canonical(otherUser).path]))
    }

    func testPostFetchDeduplicationMergesKeyringDuplicatesAndPrefersHealthySnapshot() {
        let primaryCtx = CodexAccountContext(codexHome: "/tmp/.codex", authenticationSource: "app-server managed credentials", accountKey: nil, accountLabel: "alice@work.com", limitID: "codex")
        let dupPrimaryCtx = CodexAccountContext(codexHome: "/tmp/.codex-cli", authenticationSource: "app-server managed credentials", accountKey: nil, accountLabel: "ALICE@work.com", limitID: "codex")
        let bobCtx = CodexAccountContext(codexHome: "/tmp/.codex-2", authenticationSource: "/tmp/.codex-2/auth.json", accountKey: "key-bob", accountLabel: "bob@gmail.com", limitID: "codex")
        let bobDupCtx = CodexAccountContext(codexHome: "/tmp/.codex-3", authenticationSource: "/tmp/.codex-3/auth.json", accountKey: "key-bob", accountLabel: "bob@gmail.com", limitID: "codex")
        let window = RateLimitWindow(usedPercent: 25, remainingPercent: 75, windowDurationMins: 10_080, resetsAt: 1_900_000_000, resetsAtIso: nil)

        let primary = AccountQuotaSnapshot(codexHome: "/tmp/.codex", sourceHomes: ["/tmp/.codex"], isPrimary: true, accountContext: primaryCtx, weeklyWindow: window, credits: nil, resetCredits: nil, quotaFreshness: nil, creditsFreshness: nil, resetCreditsFreshness: nil, error: nil)
        let dupOfPrimary = AccountQuotaSnapshot(codexHome: "/tmp/.codex-cli", sourceHomes: ["/tmp/.codex-cli"], isPrimary: false, accountContext: dupPrimaryCtx, weeklyWindow: window, credits: nil, resetCredits: nil, quotaFreshness: nil, creditsFreshness: nil, resetCreditsFreshness: nil, error: nil)
        let failedBob = AccountQuotaSnapshot(codexHome: "/tmp/.codex-2", sourceHomes: ["/tmp/.codex-2"], isPrimary: false, accountContext: bobCtx, weeklyWindow: nil, credits: nil, resetCredits: nil, quotaFreshness: nil, creditsFreshness: nil, resetCreditsFreshness: nil, error: "timeout")
        let okBob = AccountQuotaSnapshot(codexHome: "/tmp/.codex-3", sourceHomes: ["/tmp/.codex-3"], isPrimary: false, accountContext: bobDupCtx, weeklyWindow: window, credits: CreditsSnapshot(hasCredits: true, unlimited: false, balance: "50"), resetCredits: nil, quotaFreshness: nil, creditsFreshness: nil, resetCreditsFreshness: nil, error: nil)

        let result = AccountQuotaDeduplicator.deduplicateResults(primary: primary, secondaries: [dupOfPrimary, failedBob, okBob])
        XCTAssertEqual(result.primary.sourceHomes, ["/tmp/.codex", "/tmp/.codex-cli"])
        XCTAssertEqual(result.additional.count, 1)
        XCTAssertEqual(result.additional[0].weeklyRemaining, 75)
        XCTAssertEqual(Set(result.additional[0].sourceHomes), Set(["/tmp/.codex-2", "/tmp/.codex-3"]))
    }

    func testSelectedSessionFetchesDeduplicatedAccountsAndIsolatesSecondaryFailure() throws {
        let primary = try makeProfile(".codex", accountID: "acct-A", sub: "user-1", email: "alice@work.com")
        let dup = try makeProfile(".codex-dup", accountID: "acct-A", sub: "user-1", email: "alice@work.com")
        let bob = try makeProfile(".codex-bob", accountID: "acct-B", sub: "user-2", email: "bob@gmail.com")
        let broken = try makeProfile(".codex-broken", accountID: "acct-C", sub: "user-3", email: "broken@gmail.com")
        let selection = CodexHomeSelection(activeHome: primary, localHomes: [primary, dup, bob, broken])

        let primaryPath = CodexPaths.canonical(primary).path
        let bobPath = CodexPaths.canonical(bob).path
        let brokenPath = CodexPaths.canonical(broken).path
        final class QueriedBox: @unchecked Sendable {
            private let lock = NSLock()
            private var items: [String] = []
            func append(_ value: String) { lock.lock(); items.append(value); lock.unlock() }
            var values: [String] { lock.lock(); defer { lock.unlock() }; return items }
        }
        let queried = QueriedBox()

        let session = SelectedCodexSession(
            selection: selection,
            environment: [:],
            home: home,
            monitor: QuotaMonitor(fileURL: home.appendingPathComponent("history.json")),
            officialReader: { homePath in
                queried.append(homePath)
                if homePath == brokenPath {
                    throw RuntimeError("secondary offline")
                }
                let remaining = homePath == primaryPath ? 40 : 85
                let email = homePath == primaryPath ? "alice@work.com" : "bob@gmail.com"
                let key = homePath == primaryPath ? "key-A" : "key-B"
                let window = RateLimitWindow(usedPercent: 100 - remaining, remainingPercent: remaining, windowDurationMins: 10_080, resetsAt: 1_900_000_000, resetsAtIso: nil)
                let snap = RateLimitSnapshot(limitId: "codex", limitName: "Codex", planType: "pro", rateLimitReachedType: nil, primary: nil, secondary: window, credits: CreditsSnapshot(hasCredits: true, unlimited: false, balance: "10"), individualLimit: nil)
                let ctx = CodexAccountContext(codexHome: homePath, authenticationSource: "\(homePath)/auth.json", accountKey: key, accountLabel: email, limitID: "codex")
                let reset = ResetCreditsSnapshot(fetchedAtIso: "2026-11-24T09:00:00Z", availableCount: 2, credits: [], error: nil, display: nil, detailsAvailable: false, accountContext: ctx, freshness: nil)
                var payload = RateLimitPayload(fetchedAtIso: "2026-11-24T09:00:00Z", rateLimits: snap, rateLimitsByLimitId: ["codex": snap], display: nil, resetCredits: reset, localUsage: nil, rateLimitError: nil, localUsageError: nil, usage: nil, accountContext: ctx)
                payload.refresh = RefreshCoordinator.oneShot(RefreshOutcome.official(payload), attemptedAt: Date(), now: Date())
                return payload
            }
        )

        let update = try session.official(RefreshCancellation(deadline: .distantFuture))
        // Duplicate folder must not be queried at all.
        XCTAssertEqual(Set(queried.values), Set([primaryPath, bobPath, brokenPath]))
        XCTAssertEqual(update.weekly?.remainingPercent, 40)
        XCTAssertEqual(Set(update.primarySourceHomes), Set([primaryPath, CodexPaths.canonical(dup).path]))
        XCTAssertEqual(update.additionalAccounts.count, 2)

        let bobAccount = try XCTUnwrap(update.additionalAccounts.first { $0.codexHome == bobPath })
        XCTAssertEqual(bobAccount.weeklyRemaining, 85)
        XCTAssertEqual(bobAccount.resetAvailableCount, 2)
        XCTAssertNil(bobAccount.error)

        let brokenAccount = try XCTUnwrap(update.additionalAccounts.first { $0.codexHome == brokenPath })
        XCTAssertNil(brokenAccount.weeklyRemaining)
        XCTAssertEqual(brokenAccount.error, "secondary offline")

        // Changing a secondary folder's auth changes secondaryIdentity without changing primary identity.
        let primaryIDBefore = session.identity
        let secondaryIDBefore = session.secondaryIdentity
        _ = try makeProfile(".codex-bob", accountID: "acct-B2", sub: "user-2", email: "bob2@gmail.com")
        XCTAssertEqual(session.identity, primaryIDBefore)
        XCTAssertNotEqual(session.secondaryIdentity, secondaryIDBefore)
    }

    func testStatusBarTagsAreCompactDistinctAndHandleEmailCollisions() {
        func makeSnapshot(homePath: String, email: String?, primary: Bool = false) -> AccountQuotaSnapshot {
            let ctx = CodexAccountContext(codexHome: homePath, authenticationSource: "\(homePath)/auth.json", accountKey: homePath, accountLabel: email, limitID: "codex")
            return AccountQuotaSnapshot(codexHome: homePath, sourceHomes: [homePath], isPrimary: primary, accountContext: ctx, weeklyWindow: nil, credits: nil, resetCredits: nil, quotaFreshness: nil, creditsFreshness: nil, resetCreditsFreshness: nil, error: nil)
        }

        let distinctEmails = [
            makeSnapshot(homePath: "/Users/me/.codex", email: "alice@work.com", primary: true),
            makeSnapshot(homePath: "/Users/me/.codex-2", email: "bob@gmail.com"),
        ]
        XCTAssertEqual(AccountTagFormatter.statusBarTags(for: distinctEmails), ["ali", "bob"])

        // Same email local part across workspaces: disambiguated cleanly without duplicates.
        let colliding = [
            makeSnapshot(homePath: "/Users/me/.codex", email: "alice@work.com", primary: true),
            makeSnapshot(homePath: "/Users/me/.codex-team", email: "alice@work.com"),
            makeSnapshot(homePath: "/Users/me/.codex-3", email: nil),
        ]
        let tags = AccountTagFormatter.statusBarTags(for: colliding)
        XCTAssertEqual(tags.count, 3)
        XCTAssertEqual(Set(tags.map { $0.lowercased() }).count, 3)
        XCTAssertEqual(tags[1], "team")
        XCTAssertEqual(tags[2], "3")
    }

    func testCrossCredentialStoreSameEmailDeduplicatesAndDistinctWorkspacesGroupUnderOneEmail() {
        let fileCtx = CodexAccountContext(codexHome: "/tmp/.codex", authenticationSource: "/tmp/.codex/auth.json", accountKey: "key-pro", accountLabel: "alice@work.com", limitID: "codex")
        let keyringCtx = CodexAccountContext(codexHome: "/tmp/.codex-cli", authenticationSource: "app-server managed credentials", accountKey: nil, accountLabel: "ALICE@work.com", limitID: "codex")
        let samePoolMismatchKeyCtx = CodexAccountContext(codexHome: "/tmp/.codex-copy", authenticationSource: "/tmp/.codex-copy/auth.json", accountKey: "key-different-hash", accountLabel: "alice@work.com", limitID: "codex")
        let teamCtx = CodexAccountContext(codexHome: "/tmp/.codex-team", authenticationSource: "/tmp/.codex-team/auth.json", accountKey: "key-team", accountLabel: "alice@work.com", limitID: "codex")

        let proWindow = RateLimitWindow(usedPercent: 30, remainingPercent: 70, windowDurationMins: 10_080, resetsAt: 1_900_000_000, resetsAtIso: nil)
        let teamWindow = RateLimitWindow(usedPercent: 10, remainingPercent: 90, windowDurationMins: 10_080, resetsAt: 1_900_200_000, resetsAtIso: nil)
        let proCredits = CreditsSnapshot(hasCredits: true, unlimited: false, balance: "13981.53")
        let teamCredits = CreditsSnapshot(hasCredits: true, unlimited: false, balance: "12.5")

        let primary = AccountQuotaSnapshot(codexHome: "/tmp/.codex", sourceHomes: ["/tmp/.codex"], isPrimary: true, accountContext: fileCtx, planType: "pro", weeklyWindow: proWindow, credits: proCredits, resetCredits: nil, quotaFreshness: nil, creditsFreshness: nil, resetCreditsFreshness: nil, error: nil)
        let keyringDup = AccountQuotaSnapshot(codexHome: "/tmp/.codex-cli", sourceHomes: ["/tmp/.codex-cli"], isPrimary: false, accountContext: keyringCtx, planType: "pro", weeklyWindow: proWindow, credits: proCredits, resetCredits: nil, quotaFreshness: nil, creditsFreshness: nil, resetCreditsFreshness: nil, error: nil)
        let samePoolDup = AccountQuotaSnapshot(codexHome: "/tmp/.codex-copy", sourceHomes: ["/tmp/.codex-copy"], isPrimary: false, accountContext: samePoolMismatchKeyCtx, planType: "pro", weeklyWindow: proWindow, credits: proCredits, resetCredits: nil, quotaFreshness: nil, creditsFreshness: nil, resetCreditsFreshness: nil, error: nil)
        let teamWorkspace = AccountQuotaSnapshot(codexHome: "/tmp/.codex-team", sourceHomes: ["/tmp/.codex-team"], isPrimary: false, accountContext: teamCtx, planType: "team", weeklyWindow: teamWindow, credits: teamCredits, resetCredits: nil, quotaFreshness: nil, creditsFreshness: nil, resetCreditsFreshness: nil, error: nil)

        let deduped = AccountQuotaDeduplicator.deduplicateResults(primary: primary, secondaries: [keyringDup, samePoolDup, teamWorkspace])
        // Both keyringDup and samePoolDup merge into primary; only distinct Team workspace remains.
        XCTAssertEqual(Set(deduped.primary.sourceHomes), Set(["/tmp/.codex", "/tmp/.codex-cli", "/tmp/.codex-copy"]))
        XCTAssertEqual(deduped.additional.count, 1)
        XCTAssertEqual(deduped.additional[0].planType, "team")

        // Grouping by email combines primary Pro + secondary Team into one grouped card.
        let all = [deduped.primary] + deduped.additional
        let groups = AccountQuotaDeduplicator.groupByEmail(all)
        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(groups[0].title, "alice@work.com")
        XCTAssertEqual(groups[0].accounts.count, 2)

        // Status bar tags use plan names when email local-part collides across distinct plans.
        XCTAssertEqual(AccountTagFormatter.statusBarTags(for: all), ["Pro", "Team"])
    }
}
