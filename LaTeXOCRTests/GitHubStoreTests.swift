//
//  GitHubStoreTests.swift
//  LaTeXOCRTests
//

import XCTest
@testable import LaTeXOCR

@MainActor
final class GitHubStoreTests: XCTestCase {

    /// 内存中的 token 存储，不碰真实钥匙串。
    private final class MemoryTokenStore: TokenStore {
        var token: String?
        var canSave = true
        init(_ token: String? = nil) { self.token = token }
        func load() -> String? { token }
        func save(_ token: String) -> Bool {
            if canSave { self.token = token }
            return canSave
        }
        func delete() { token = nil }
    }

    private final class TestClock {
        var now = ISO8601DateFormatter().date(from: "2026-12-30T04:00:00Z")!
    }

    private let tokens = MemoryTokenStore("SAVED")
    private let clock = TestClock()

    private func calendar(today count: Int) -> StubServer.Reply {
        .json("""
        {"data":{"viewer":{"login":"octocat","contributionsCollection":{"contributionCalendar":{"weeks":[\
        {"contributionDays":[{"date":"2026-12-29","contributionCount":1},\
        {"date":"2026-12-30","contributionCount":\(count)}]}]}}}}}
        """)
    }

    private let noBranches = StubServer.Reply.json(#"{"data":{"viewer":{"repositories":{"nodes":[]}}}}"#)
    private let oneBranch = StubServer.Reply.json("""
    {"data":{"viewer":{"repositories":{"nodes":[{"id":"R","defaultBranchRef":{"name":"main","target":{"oid":"m"}},\
    "refs":{"nodes":[{"name":"dev","target":{"oid":"d","committedDate":"2026-12-30T03:00:00Z"}}]}}]}}}}
    """)
    private let oneCommitToday = StubServer.Reply.json("""
    {"data":{"b0":{"defaultBranchRef":{"compare":{"commits":{"nodes":[\
    {"oid":"d","authoredDate":"2026-12-30T03:00:00Z","author":{"user":{"login":"octocat"}}}]}}}}}}
    """)
    private let deviceCode = StubServer.Reply.json("""
    {"device_code":"DEV","user_code":"WDJB-MJHT","verification_uri":"https://github.com/login/device",\
    "expires_in":900,"interval":5}
    """)
    private let granted = StubServer.Reply.json(#"{"access_token":"NEW"}"#)

    private func makeStore(
        _ transport: @escaping GitHubTransport, sleep: @escaping GitHubSleep = { _ in }
    ) -> GitHubStore {
        GitHubStore(
            clientID: "CLIENT", tokenStore: tokens, transport: transport, sleep: sleep,
            now: { [clock] in clock.now }, timeZone: { TimeZone(identifier: "Asia/Shanghai")! }
        )
    }

    private func makeStore(_ replies: [StubServer.Reply]) -> GitHubStore {
        makeStore(StubServer(replies).transport)
    }

    // MARK: 登录状态

    func testWithoutSavedTokenOnlyTheIconIsShown() async {
        tokens.token = nil
        let server = StubServer([])
        let store = makeStore(server.transport)
        await store.restoreSession()
        XCTAssertEqual(store.session, .signedOut)
        XCTAssertNil(store.menuBarTitle)
        let requestCount = await server.requests.count
        XCTAssertEqual(requestCount, 0)
    }

    func testSavedTokenRestoresSessionAndCountsUnmergedCommits() async {
        let store = makeStore([calendar(today: 2), oneBranch, oneCommitToday])
        await store.restoreSession()
        XCTAssertEqual(store.session, .signedIn)
        XCTAssertEqual(store.login, "octocat")
        XCTAssertEqual(store.menuBarTitle, "3")
        XCTAssertEqual(store.streak, 2)
        XCTAssertNil(store.notice)
    }

    func testSigningInSavesTheTokenAndLoadsNumbers() async {
        tokens.token = nil
        let store = makeStore([deviceCode, granted, calendar(today: 0), noBranches])
        await store.signIn().value
        XCTAssertEqual(store.session, .signedIn)
        XCTAssertEqual(tokens.token, "NEW")
        XCTAssertEqual(store.menuBarTitle, "0")
    }

    func testCancelledSignInIsNotCompletedByALateApproval() async {
        tokens.token = nil
        var store: GitHubStore!
        store = makeStore(StubServer([deviceCode, granted]).transport, sleep: { _ in store.cancelSignIn() })
        await store.signIn().value
        XCTAssertEqual(store.session, .signedOut)
        XCTAssertNil(tokens.token)
        XCTAssertNil(store.notice)
    }

    func testDeniedSignInExplainsWhy() async {
        tokens.token = nil
        let store = makeStore([deviceCode, .json(#"{"error":"access_denied"}"#)])
        await store.signIn().value
        XCTAssertEqual(store.session, .signedOut)
        XCTAssertEqual(store.notice, GitHubError.loginDenied.message)
    }

    func testSigningOutDuringARefreshDiscardsItsResult() async {
        let server = StubServer([calendar(today: 5), noBranches])
        var store: GitHubStore!
        store = makeStore { request in
            store.signOut()
            return try await server.transport(request)
        }
        await store.restoreSession()
        XCTAssertEqual(store.session, .signedOut)
        XCTAssertNil(store.history)
        XCTAssertNil(store.login)
        XCTAssertNil(tokens.token)
        XCTAssertFalse(store.isRefreshing)
    }

    func testRevokedTokenReturnsToSignedOut() async {
        let store = makeStore([.json("{}", status: 401)])
        await store.restoreSession()
        XCTAssertEqual(store.session, .signedOut)
        XCTAssertNil(tokens.token)
        XCTAssertEqual(store.notice, GitHubError.unauthorized.message)
    }

    // MARK: 刷新

    func testNetworkFailureKeepsTheLastNumbersAndSaysWhy() async throws {
        let store = makeStore([calendar(today: 2), noBranches, .offline])
        await store.restoreSession()
        await store.refresh()
        XCTAssertEqual(store.menuBarTitle, "2")
        XCTAssertTrue(try XCTUnwrap(store.notice).hasPrefix("网络错误"))
    }

    func testFailedBranchLookupStillShowsTheCalendar() async {
        let store = makeStore([calendar(today: 2), .json("", status: 502)])
        await store.restoreSession()
        XCTAssertEqual(store.menuBarTitle, "2")
        XCTAssertEqual(store.notice, "部分未合并的分支读取失败，数字可能不准确")
    }

    func testFailedBranchLookupKeepsPreviouslyFoundCommits() async {
        let store = makeStore([
            calendar(today: 0), oneBranch, oneCommitToday,
            calendar(today: 0), .json("", status: 502),
        ])
        await store.restoreSession()
        await store.refresh()
        XCTAssertEqual(store.menuBarTitle, "1")
        XCTAssertNotNil(store.notice)
    }

    func testMergedBranchIsNotCountedTwiceAfterACompleteRefresh() async {
        let store = makeStore([
            calendar(today: 0), oneBranch, oneCommitToday,
            calendar(today: 1), noBranches,
        ])
        await store.restoreSession()
        await store.refresh()
        XCTAssertEqual(store.menuBarTitle, "1")
        XCTAssertNil(store.notice)
    }

    func testKeychainWarningSurvivesLaterRefreshes() async {
        tokens.token = nil
        tokens.canSave = false
        let store = makeStore([deviceCode, granted, calendar(today: 1), noBranches, calendar(today: 1), noBranches])
        await store.signIn().value
        await store.refresh()
        XCTAssertEqual(store.notice, "无法保存到钥匙串，重启后需要重新登录")
        store.signOut()
        XCTAssertNil(store.notice)
    }

    func testYesterdaysNumberIsNotShownAfterMidnight() async {
        let store = makeStore([calendar(today: 2), noBranches])
        await store.restoreSession()
        clock.now += 24 * 3600
        XCTAssertEqual(store.menuBarTitle, "–")
        XCTAssertEqual(store.streak, 2)
    }

    func testOpeningThePanelRefreshesOnlyStaleData() async {
        let store = makeStore([calendar(today: 1), noBranches, calendar(today: 4), noBranches])
        await store.restoreSession()
        clock.now += 4 * 60
        await store.refreshIfStale()
        XCTAssertEqual(store.menuBarTitle, "1")
        clock.now += 2 * 60
        await store.refreshIfStale()
        XCTAssertEqual(store.menuBarTitle, "4")
    }
}
