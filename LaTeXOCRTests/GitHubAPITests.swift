//
//  GitHubAPITests.swift
//  LaTeXOCRTests
//

import XCTest
@testable import LaTeXOCR

final class GitHubAPITests: XCTestCase {

    private let since = ISO8601DateFormatter().date(from: "2025-12-30T00:00:00Z")!

    private func api(_ server: StubServer) -> GitHubAPI {
        GitHubAPI(token: "TOKEN", transport: server.transport, timeZone: TimeZone(identifier: "Asia/Shanghai")!)
    }

    private func repositories(_ nodes: String) -> StubServer.Reply {
        .json(#"{"data":{"viewer":{"repositories":{"nodes":[\#(nodes)]}}}}"#)
    }

    private func branch(_ name: String, _ oid: String, _ date: String = "2026-12-18T07:34:59Z") -> String {
        #"{"name":"\#(name)","target":{"oid":"\#(oid)","committedDate":"\#(date)"}}"#
    }

    private func repository(id: String = "R1", branches: [String]) -> String {
        """
        {"id":"\(id)","defaultBranchRef":{"name":"main","target":{"oid":"m"}},\
        "refs":{"nodes":[\(branches.joined(separator: ","))]}}
        """
    }

    private func commit(_ oid: String, by login: String?) -> String {
        let user = login.map { #"{"login":"\#($0)"}"# } ?? "null"
        return #"{"oid":"\#(oid)","authoredDate":"2026-12-18T07:34:59Z","author":{"user":\#(user)}}"#
    }

    private func comparison(_ alias: String, _ commits: [String]) -> String {
        #""\#(alias)":{"defaultBranchRef":{"compare":{"commits":{"nodes":[\#(commits.joined(separator: ","))]}}}}"#
    }

    // MARK: 贡献日历

    func testCalendarIsParsedAndRequestedInTheLocalTimeZone() async throws {
        let server = StubServer([.json("""
        {"data":{"viewer":{"login":"octocat","contributionsCollection":{"contributionCalendar":{"weeks":[\
        {"contributionDays":[{"date":"2026-12-26","contributionCount":2}]},\
        {"contributionDays":[{"date":"2026-12-27","contributionCount":0}]}]}}}}}
        """)])

        let calendar = try await api(server).fetchCalendar()

        XCTAssertEqual(calendar.login, "octocat")
        XCTAssertEqual(calendar.countsByDay, ["2026-12-26": 2, "2026-12-27": 0])
        let requests = await server.requests
        let request = try XCTUnwrap(requests.first)
        XCTAssertEqual(request.url?.absoluteString, "https://api.github.com/graphql")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer TOKEN")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Time-Zone"), "Asia/Shanghai")
    }

    // MARK: 未合并分支

    func testOnlyMyCommitsOnUnmergedBranchesAreReturned() async throws {
        let server = StubServer([
            repositories(repository(branches: [branch("main", "m"), branch("v1.3", "a")])),
            .json("{\"data\":{\(comparison("b0", [commit("a", by: "octocat"), commit("b", by: "other"), commit("c", by: nil)]))}}"),
        ])

        let result = try await api(server).fetchUnmergedCommits(login: "octocat", since: since)

        XCTAssertEqual(result.commits.map(\.oid), ["a"])
        XCTAssertEqual(result.commits.first?.authoredAt, ISO8601DateFormatter().date(from: "2026-12-18T07:34:59Z"))
        XCTAssertTrue(result.isComplete)
        let requests = await server.requests
        let query = String(decoding: try XCTUnwrap(requests.first?.httpBody), as: UTF8.self)
        XCTAssertFalse(query.contains("privacy"), "私有仓库也要查询")
    }

    func testBranchesThatCannotAddCommitsAreSkipped() async throws {
        let server = StubServer([
            repositories([
                repository(branches: [
                    branch("main", "m"),
                    branch("same-as-main", "m"),
                    branch("gh-pages", "p"),
                    branch("stale", "s", "2024-01-01T00:00:00Z"),
                ]),
                #"{"id":"EMPTY","defaultBranchRef":null,"refs":{"nodes":[]}}"#,
            ].joined(separator: ",")),
        ])

        let result = try await api(server).fetchUnmergedCommits(login: "octocat", since: since)

        XCTAssertEqual(result, UnmergedCommits(commits: [], isComplete: true))
        let count = await server.requests.count
        XCTAssertEqual(count, 1, "没有需要比较的分支时不再发请求")
    }

    func testBranchNamesAreSentAsVariablesNotInsertedIntoTheQuery() async throws {
        let server = StubServer([
            repositories(repository(branches: [branch(#"x\"){evil}"#, "a")])),
            .json("{\"data\":{\(comparison("b0", []))}}"),
        ])
        _ = try await api(server).fetchUnmergedCommits(login: "octocat", since: since)

        let requests = await server.requests
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: requests[1].httpBody ?? Data()) as? [String: Any])
        let query = try XCTUnwrap(body["query"] as? String)
        XCTAssertFalse(query.contains("evil"))
        XCTAssertEqual((body["variables"] as? [String: String])?["h0"], #"refs/heads/x"){evil}"#)
    }

    func testOneFailingBranchKeepsTheOthersAndIsMarkedIncomplete() async throws {
        let server = StubServer([
            repositories(repository(branches: [branch("one", "a"), branch("two", "b")])),
            .json("""
            {"data":{"b0":null,\(comparison("b1", [commit("b", by: "octocat")]))},"errors":[{"message":"boom"}]}
            """),
        ])

        let result = try await api(server).fetchUnmergedCommits(login: "octocat", since: since)

        XCTAssertEqual(result.commits.map(\.oid), ["b"])
        XCTAssertFalse(result.isComplete)
    }

    func testManyBranchesAreComparedInBatches() async throws {
        let branches = (0..<20).map { branch("b\($0)", "o\($0)") }
        let server = StubServer([
            repositories([repository(id: "R1", branches: branches), repository(id: "R2", branches: [branch("x", "x")])]
                .joined(separator: ",")),
            .json("{\"data\":{\(comparison("b0", [commit("first", by: "octocat")]))}}"),
            .json("{\"data\":{\(comparison("b0", [commit("second", by: "octocat")]))}}"),
        ])
        let result = try await api(server).fetchUnmergedCommits(login: "octocat", since: since)
        XCTAssertEqual(result.commits.map(\.oid), ["first", "second"])
    }

    func testOnlyTheMostRecentlyUpdatedBranchesOfARepositoryAreCompared() async throws {
        // GitHub 按名称返回分支，最新的可能排在最后
        let branches = (1...25).map { branch("b\($0)", "o\($0)", String(format: "2026-12-%02dT00:00:00Z", $0)) }
        let server = StubServer([
            repositories(repository(branches: branches)),
            .json("{\"data\":{\(comparison("b0", []))}}"),
        ])
        _ = try await api(server).fetchUnmergedCommits(login: "octocat", since: since)

        let requests = await server.requests
        XCTAssertEqual(requests.count, 2)
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: requests[1].httpBody ?? Data()) as? [String: Any])
        let variables = try XCTUnwrap(body["variables"] as? [String: String])
        let compared = Set(variables.values.filter { $0.hasPrefix("refs/heads/") })
        XCTAssertEqual(compared, Set((6...25).map { "refs/heads/b\($0)" }))
    }

    func testAFailedBatchKeepsTheOtherBatches() async throws {
        let branches = (0..<20).map { branch("b\($0)", "o\($0)") }
        let server = StubServer([
            repositories([repository(id: "R1", branches: branches), repository(id: "R2", branches: [branch("x", "x")])]
                .joined(separator: ",")),
            .json("", status: 502),
            .json("{\"data\":{\(comparison("b0", [commit("second", by: "octocat")]))}}"),
        ])
        let result = try await api(server).fetchUnmergedCommits(login: "octocat", since: since)
        XCTAssertEqual(result.commits.map(\.oid), ["second"])
        XCTAssertFalse(result.isComplete)
    }

    // MARK: 错误

    private func calendarError(_ reply: StubServer.Reply) async -> GitHubError? {
        do {
            _ = try await api(StubServer([reply])).fetchCalendar()
            return nil
        } catch {
            return error as? GitHubError
        }
    }

    func testErrorsAreDistinguished() async {
        let unauthorized = await calendarError(.json(#"{"message":"Bad credentials"}"#, status: 401))
        XCTAssertEqual(unauthorized, .unauthorized)
        let server = await calendarError(.json("<html>", status: 502))
        XCTAssertEqual(server, .http(502))
        let garbage = await calendarError(.json("not json"))
        XCTAssertEqual(garbage, .invalidResponse)
        let graphQL = await calendarError(.json(#"{"data":null,"errors":[{"message":"API rate limit exceeded"}]}"#))
        XCTAssertEqual(graphQL, .server("API rate limit exceeded"))
        guard case .network = await calendarError(.offline) else {
            return XCTFail("断网应报告为网络错误")
        }
    }
}
