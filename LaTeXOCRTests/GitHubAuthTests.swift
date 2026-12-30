//
//  GitHubAuthTests.swift
//  LaTeXOCRTests
//

import XCTest
@testable import LaTeXOCR

/// 按顺序返回预设响应，并记录收到的请求；不访问网络。
actor StubServer {
    enum Reply {
        case json(String, status: Int = 200)
        case offline
    }

    private var replies: [Reply]
    private(set) var requests: [URLRequest] = []

    init(_ replies: [Reply]) {
        self.replies = replies
    }

    func handle(_ request: URLRequest) throws -> (Data, HTTPURLResponse) {
        requests.append(request)
        guard !replies.isEmpty else { throw URLError(.resourceUnavailable) }
        switch replies.removeFirst() {
        case .offline:
            throw URLError(.notConnectedToInternet)
        case .json(let body, let status):
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
            return (Data(body.utf8), response)
        }
    }

    nonisolated var transport: GitHubTransport {
        { try await self.handle($0) }
    }
}

/// 假时钟：sleep 立即返回，只把时间往前拨。
actor FakeClock {
    private(set) var sleeps: [TimeInterval] = []

    func sleep(_ seconds: TimeInterval) {
        sleeps.append(seconds)
    }

    nonisolated var sleeper: GitHubSleep {
        { await self.sleep($0) }
    }
}

final class GitHubAuthTests: XCTestCase {

    private let code = DeviceCode(deviceCode: "DEV", userCode: "WDJB-MJHT", expiresIn: 900, interval: 5)
    private let pending = StubServer.Reply.json(#"{"error":"authorization_pending"}"#)
    private let granted = StubServer.Reply.json(#"{"access_token":"TOKEN","token_type":"bearer","scope":""}"#)

    private func waitForToken(
        _ replies: [StubServer.Reply], code: DeviceCode? = nil
    ) async -> (result: Result<String, GitHubError>, sleeps: [TimeInterval]) {
        let clock = FakeClock()
        let auth = GitHubAuth(clientID: "CLIENT", transport: StubServer(replies).transport, sleep: clock.sleeper)
        do {
            let token = try await auth.waitForToken(code ?? self.code)
            return (.success(token), await clock.sleeps)
        } catch let error as GitHubError {
            return (.failure(error), await clock.sleeps)
        } catch {
            XCTFail("意外的错误：\(error)")
            return (.failure(.invalidResponse), await clock.sleeps)
        }
    }

    func testRequestsDeviceCodeWithoutAskingForExtraScopes() async throws {
        let server = StubServer([.json("""
        {"device_code":"DEV","user_code":"WDJB-MJHT","verification_uri":"https://github.com/login/device",\
        "expires_in":900,"interval":5}
        """)])
        let auth = GitHubAuth(clientID: "CLIENT", transport: server.transport)

        let received = try await auth.requestDeviceCode()

        XCTAssertEqual(received, code)
        let requests = await server.requests
        let request = try XCTUnwrap(requests.first)
        XCTAssertEqual(request.url?.absoluteString, "https://github.com/login/device/code")
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Accept"), "application/json")
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: String])
        XCTAssertEqual(body, ["client_id": "CLIENT"])
    }

    func testKeepsPollingWhileAuthorizationIsPending() async {
        let outcome = await waitForToken([pending, pending, granted])
        XCTAssertEqual(outcome.result, .success("TOKEN"))
        XCTAssertEqual(outcome.sleeps, [5, 5, 5])
    }

    func testSlowDownIncreasesTheInterval() async {
        let outcome = await waitForToken([.json(#"{"error":"slow_down","interval":10}"#), pending, granted])
        XCTAssertEqual(outcome.result, .success("TOKEN"))
        XCTAssertEqual(outcome.sleeps, [5, 10, 10])
    }

    func testTemporaryNetworkFailureDoesNotEndTheLogin() async {
        let outcome = await waitForToken([.offline, .json("oops", status: 502), granted])
        XCTAssertEqual(outcome.result, .success("TOKEN"))
    }

    func testDeniedAndExpiredEndTheLogin() async {
        let denied = await waitForToken([.json(#"{"error":"access_denied"}"#)])
        XCTAssertEqual(denied.result, .failure(.loginDenied))
        let expired = await waitForToken([.json(#"{"error":"expired_token"}"#)])
        XCTAssertEqual(expired.result, .failure(.loginExpired))
    }

    func testStopsPollingOnceTheCodeHasExpired() async {
        let shortLived = DeviceCode(deviceCode: "DEV", userCode: "X", expiresIn: 12, interval: 5)
        let outcome = await waitForToken([pending, pending, pending, pending], code: shortLived)
        XCTAssertEqual(outcome.result, .failure(.loginExpired))
        XCTAssertEqual(outcome.sleeps, [5, 5])
    }

    func testUnexpectedServerErrorIsReported() async {
        let outcome = await waitForToken([.json(
            #"{"error":"device_flow_disabled","error_description":"Device Flow must be enabled"}"#
        )])
        XCTAssertEqual(outcome.result, .failure(.server("Device Flow must be enabled")))
    }
}
