import Foundation
import XCTest
@testable import CodexRateLimitsCore

final class AccountContextTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("AccountContextTests-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: directory) }

    private func login(_ home: URL, account: String = "workspace-a", user: String = "user-a",
                       accessToken: String = "test-access") throws {
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        let claims = try JSONSerialization.data(withJSONObject: ["sub": user, "email": "test@example.invalid"])
        let encoded = claims.base64EncodedString().replacingOccurrences(of: "=", with: "")
        let object: [String: Any] = ["tokens": ["account_id": account, "id_token": "header.\(encoded).signature",
                                                 "access_token": accessToken]]
        try JSONSerialization.data(withJSONObject: object).write(to: home.appendingPathComponent("auth.json"))
    }

    private func source(_ home: URL) -> CodexAccountSource {
        CodexAccountSource(environment: ["CODEX_HOME": home.path], home: directory)
    }

    private var serverAccount: [String: Any] { ["type": "chatgpt", "email": "test@example.invalid", "planType": "pro"] }

    private func context(_ key: String, limitID: String = "codex", home: String = "/tmp/home") -> CodexAccountContext {
        CodexAccountContext(codexHome: home, authenticationSource: home + "/auth.json", accountKey: key,
                            accountLabel: nil, limitID: limitID)
    }

    func testMissingRootsKeepTheirIdentityAfterCreationThroughAnAlias() throws {
        let actual = directory.appendingPathComponent("actual")
        try FileManager.default.createDirectory(at: actual.appendingPathComponent("sessions"), withIntermediateDirectories: true)
        let alias = directory.appendingPathComponent("alias")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: actual)
        let environment = ["CODEX_HOME": alias.path]
        let before = LocalUsagePaths.weeklyUsageRootURLs(environment: environment, home: directory)
        let sourceBefore = CodexAccountSource(environment: environment, home: directory)
        try FileManager.default.createDirectory(at: actual.appendingPathComponent("archived_sessions"), withIntermediateDirectories: true)
        XCTAssertEqual(LocalUsagePaths.weeklyUsageRootURLs(environment: environment, home: directory).map(\.path), before.map(\.path))
        XCTAssertEqual(CodexAccountSource(environment: environment, home: directory).refreshIdentity, sourceBefore.refreshIdentity)
        XCTAssertEqual(CodexPaths.canonical(alias.appendingPathComponent("new/deep/path")),
                       CodexPaths.canonical(actual).appendingPathComponent("new/deep/path"))
    }

    func testSourceUsesActiveHomeAndDoesNotRedirectOnlyResetAuthentication() throws {
        let desktop = directory.appendingPathComponent(".codex")
        let cli = directory.appendingPathComponent(".codex-cli")
        try login(desktop)
        try login(cli, account: "workspace-b")
        let selected = CodexAccountSource(environment: ["CODEX_HOME": cli.path,
                                                        "CODEX_AUTH_FILE": desktop.appendingPathComponent("auth.json").path], home: directory)
        XCTAssertEqual(selected.authFile, cli.appendingPathComponent("auth.json").resolvingSymlinksInPath())
        XCTAssertNotEqual(selected.identityKey, source(desktop).identityKey)
        let fallback = CodexAccountSource(environment: [:], home: directory)
        XCTAssertEqual(fallback.identityKey, source(desktop).identityKey)
    }

    func testIdentityDistinguishesUsersAndWorkspacesButSurvivesTokenRefresh() throws {
        try login(directory)
        let original = source(directory).identityKey
        XCTAssertNotNil(original)
        try login(directory, accessToken: "refreshed-token")
        XCTAssertEqual(original, source(directory).identityKey)
        try login(directory, user: "user-b")
        XCTAssertNotEqual(original, source(directory).identityKey)
        try login(directory, account: "workspace-b")
        XCTAssertNotEqual(original, source(directory).identityKey)
        let context = source(directory).context(account: serverAccount)
        let encoded = String(decoding: try JSONEncoder().encode(context), as: UTF8.self)
        XCTAssertFalse(encoded.contains("test-access"))
        XCTAssertFalse(encoded.contains("header."))
    }

    func testRefreshIdentityTracksUnknownCredentialsWithoutExposingThem() throws {
        let before = source(directory)
        let auth = directory.appendingPathComponent("auth.json")
        try Data(#"{"OPENAI_API_KEY":"fixture-key-a"}"#.utf8).write(to: auth)
        let first = source(directory)
        XCTAssertNil(first.identityKey)
        XCTAssertFalse(first.matches(before))
        XCTAssertFalse(first.refreshIdentity.contains("fixture-key-a"))
        try Data(#"{"OPENAI_API_KEY":"fixture-key-b"}"#.utf8).write(to: auth)
        XCTAssertFalse(first.matches(source(directory)))
        try login(directory)
        let known = source(directory)
        try login(directory, accessToken: "rotated-token")
        XCTAssertTrue(known.matches(source(directory)))
    }

    func testMissingOrUnverifiedCredentialsNeverAcquirePersistentIdentity() throws {
        XCTAssertNil(source(directory).context(account: serverAccount).scopeKey)
        try login(directory)
        XCTAssertNil(source(directory).context(account: ["type": "chatgpt", "email": "different@example.invalid"]).scopeKey)
        XCTAssertNil(source(directory).context(account: nil).scopeKey)
        try Data("cli_auth_credentials_store = \"keyring\"\n".utf8).write(to: directory.appendingPathComponent("config.toml"))
        XCTAssertNil(source(directory).context(account: serverAccount).scopeKey)
    }

    func testOfficialResetCountIsAuthoritativeAndNullDetailsAreNotZero() throws {
        let onlyCount = OfficialResponseNormalizer.normalizeResetCreditsResponse(["availableCount": 3, "credits": NSNull()])
        XCTAssertEqual(onlyCount.availableCount, 3)
        XCTAssertEqual(onlyCount.detailsAvailable, false)
        XCTAssertTrue(onlyCount.credits.isEmpty)
        XCTAssertEqual(onlyCount.display?.detailLabels, [AppText.resetCreditDetailsUnavailable])
        let empty = OfficialResponseNormalizer.normalizeResetCreditsResponse(["availableCount": 0, "credits": []])
        XCTAssertEqual(empty.availableCount, 0)
        XCTAssertEqual(empty.detailsAvailable, true)
        let capped = OfficialResponseNormalizer.normalizeResetCreditsResponse(["availableCount": 5, "credits": [
            ["id": "credit-perm", "resetType": "codexRateLimits", "status": "available", "grantedAt": 1_800_000_000, "expiresAt": NSNull(), "title": "Full reset", "description": "Permanent bonus"],
            ["id": "credit-a", "resetType": "codexRateLimits", "status": "available", "grantedAt": 1_800_000_000, "expiresAt": 1_800_086_400, "title": "Full reset", "description": "30-day grant"]
        ]])
        XCTAssertEqual(capped.availableCount, 5)
        XCTAssertEqual(capped.credits.count, 2)
        // Soonest-expiring credit sorts before non-expiring permanent credit.
        XCTAssertEqual(capped.credits[0].id, "credit-a")
        XCTAssertEqual(capped.credits[0].resetType, "codexRateLimits")
        XCTAssertEqual(capped.credits[0].typeLabel, AppText.resetCreditsCategory)
        XCTAssertEqual(capped.credits[0].title, "Full reset")
        XCTAssertEqual(capped.credits[0].description, "30-day grant")
        XCTAssertNil(capped.credits[0].neverExpires)
        XCTAssertNotNil(capped.credits[0].createdAtIso)
        XCTAssertNotNil(capped.credits[0].expiresAtIso)
        XCTAssertEqual(capped.credits[1].id, "credit-perm")
        XCTAssertEqual(capped.credits[1].neverExpires, true)
        XCTAssertNil(capped.credits[1].expiresAtIso)
        XCTAssertEqual(capped.credits[1].description, "Permanent bonus")
        XCTAssertEqual(capped.display?.detailLabels?[1], AppText.resetCreditDetail(index: 2, status: capped.credits[1].statusLabel, expiresAt: nil, neverExpires: true))
        XCTAssertNil(OfficialResponseNormalizer.normalizeResetCreditsResponse([:]).availableCount)
    }

    func testOfficialResetDataAvoidsPrivateRequestAndFallbackUsesSameAccount() throws {
        try login(directory)
        let source = source(directory)
        let context = source.context(account: serverAccount)
        var calls = 0
        let official = OfficialUsageClient.resolveResetCredits(response: ["rateLimitResetCredits": ["availableCount": 2, "credits": NSNull()]],
                                                        source: source, context: context) { _ in
            calls += 1
            return Data()
        }
        XCTAssertEqual(calls, 0)
        XCTAssertEqual(official.availableCount, 2)
        let fallback = OfficialUsageClient.resolveResetCredits(response: [:], source: source, context: context) { request in
            calls += 1
            XCTAssertEqual(request.value(forHTTPHeaderField: "ChatGPT-Account-ID"), "workspace-a")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer test-access")
            return Data(#"{"available_count":4,"credits":[]}"#.utf8)
        }
        XCTAssertEqual(calls, 1)
        XCTAssertEqual(fallback.availableCount, 4)
        XCTAssertEqual(fallback.accountContext?.scopeKey, context.scopeKey)
        let rejected = OfficialUsageClient.resolveResetCredits(response: [:], source: source, context: self.context("other")) { _ in
            XCTFail("Must not send credentials for a different account")
            return Data()
        }
        XCTAssertNotNil(rejected.error)
    }

    func testAccountRequestPinsHomeSelectsCodexBucketAndRejectsSwitchDuringRefresh() throws {
        try login(directory)
        let response: [String: Any] = [
            "account/read": ["account": serverAccount],
            "account/rateLimits/read": ["rateLimits": ["limitId": "other"],
                                        "rateLimitsByLimitId": ["codex": ["limitId": "codex", "secondary": ["usedPercent": 25, "windowDurationMins": 10080]]],
                                        "rateLimitResetCredits": ["availableCount": 0, "credits": []]]
        ]
        let payload = try OfficialUsageClient(sourceProvider: { self.source(self.directory) }, call: { methods, home in
            XCTAssertEqual(methods, ["account/read", "account/rateLimits/read"])
            XCTAssertEqual(home, self.directory.resolvingSymlinksInPath().path)
            return response
        }, fetchReset: { _ in XCTFail("Official reset data should be reused"); return Data() }).readAccountPayload(includeUsage: false)
        XCTAssertEqual(payload.selectedRateLimit?.weeklyWindow?.remainingPercent, 75)
        XCTAssertEqual(payload.accountContext?.limitID, "codex")
        XCTAssertNotNil(payload.accountContext?.scopeKey)
        XCTAssertThrowsError(try OfficialUsageClient(sourceProvider: { self.source(self.directory) }, call: { _, _ in
            try self.login(self.directory, account: "workspace-b")
            return response
        }).readAccountPayload(includeUsage: false))
    }

    func testQuotaHistoryAndNotificationsAreIsolatedAndRestoredByScope() throws {
        let base = directory.appendingPathComponent("history.json")
        let monitor = QuotaMonitor(fileURL: base)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func window(_ remaining: Int, shift: TimeInterval = 0) -> RateLimitWindow {
            RateLimitWindow(usedPercent: 100 - remaining, remainingPercent: remaining, windowDurationMins: 10080,
                            resetsAt: Int(now.addingTimeInterval(3 * 86400 + shift).timeIntervalSince1970), resetsAtIso: nil)
        }
        let a = context("a"), b = context("b")
        _ = monitor.update(window: window(95), at: now.addingTimeInterval(-7200), alertsEnabled: false, accountContext: a)
        let first = monitor.update(window: window(20), at: now, alertsEnabled: true, accountContext: a)
        XCTAssertEqual(first.sampleCount, 2)
        XCTAssertEqual(first.alerts.map(\.kind), [.warning])
        XCTAssertNil(monitor.acknowledge(try XCTUnwrap(first.alerts.first)))
        let second = monitor.update(window: window(20, shift: -2 * 86400), at: now, alertsEnabled: true, accountContext: b)
        XCTAssertEqual(second.sampleCount, 1)
        XCTAssertEqual(second.forecast?.basis, .windowAverage)
        XCTAssertEqual(second.alerts.map(\.kind), [.warning])
        XCTAssertNotEqual(first.alerts.first?.identifier, second.alerts.first?.identifier)
        let restored = monitor.update(window: window(20, shift: 600), at: now, alertsEnabled: true, accountContext: a)
        XCTAssertEqual(restored.sampleCount, 2)
        XCTAssertEqual(restored.forecast?.basis, .recentTrend)
        XCTAssertTrue(restored.alerts.isEmpty)
        for scope in [context("a", limitID: "spark"), context("a", home: "/tmp/other-home")] {
            let separate = monitor.update(window: window(20), at: now, alertsEnabled: true, accountContext: scope)
            XCTAssertEqual(separate.sampleCount, 1)
            XCTAssertEqual(separate.alerts.map(\.kind), [.warning])
        }
        let restarted = QuotaMonitor(fileURL: base).update(window: window(20, shift: 600), at: now, alertsEnabled: true, accountContext: a)
        XCTAssertEqual(restarted.sampleCount, 2)
        XCTAssertTrue(restarted.alerts.isEmpty)
    }

    func testLegacyQuotaHistoryIsPreservedButNotAssignedToAnAccount() throws {
        let file = directory.appendingPathComponent("history.json")
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let window = RateLimitWindow(usedPercent: 80, remainingPercent: 20, windowDurationMins: 10080,
                                     resetsAt: Int(now.timeIntervalSince1970) + 86400, resetsAtIso: nil)
        _ = QuotaMonitor(fileURL: file).update(window: window, at: now, alertsEnabled: true)
        let legacy = try Data(contentsOf: file)
        let current = QuotaMonitor(fileURL: file).update(window: window, at: now, alertsEnabled: true, accountContext: context("new"))
        XCTAssertEqual(current.alerts.map(\.kind), [.warning])
        XCTAssertEqual(try Data(contentsOf: file), legacy)
        let unknown = CodexAccountContext(codexHome: "/tmp", authenticationSource: "/tmp/auth.json", accountKey: nil,
                                          accountLabel: nil, limitID: "codex")
        let result = QuotaMonitor(fileURL: file).update(window: window, at: now, alertsEnabled: true, accountContext: unknown)
        XCTAssertEqual(result.sampleCount, 0)
        XCTAssertTrue(result.alerts.isEmpty)
    }

    func testCachedRefreshIdentityTracksCredentialAndConfigFileChanges() throws {
        let env = ["CODEX_HOME": directory.path]
        let missing = CodexAccountSource.cachedRefreshIdentity(environment: env)
        XCTAssertEqual(missing, CodexAccountSource(environment: env).refreshIdentity)
        XCTAssertEqual(CodexAccountSource.cachedRefreshIdentity(environment: env), missing)

        try login(directory, account: "workspace-a")
        let loggedIn = CodexAccountSource.cachedRefreshIdentity(environment: env)
        XCTAssertNotEqual(loggedIn, missing)
        XCTAssertEqual(loggedIn, CodexAccountSource(environment: env).refreshIdentity)

        try login(directory, account: "workspace-b")
        let switched = CodexAccountSource.cachedRefreshIdentity(environment: env)
        XCTAssertNotEqual(switched, loggedIn)
        XCTAssertEqual(switched, CodexAccountSource(environment: env).refreshIdentity)

        try Data("cli_auth_credentials_store = \"keyring\"\n".utf8)
            .write(to: directory.appendingPathComponent("config.toml"))
        let keyring = CodexAccountSource.cachedRefreshIdentity(environment: env)
        XCTAssertNotEqual(keyring, switched)
        XCTAssertEqual(keyring, CodexAccountSource(environment: env).refreshIdentity)

        try FileManager.default.removeItem(at: directory.appendingPathComponent("config.toml"))
        try FileManager.default.removeItem(at: directory.appendingPathComponent("auth.json"))
        XCTAssertEqual(CodexAccountSource.cachedRefreshIdentity(environment: env), missing)
    }
}
