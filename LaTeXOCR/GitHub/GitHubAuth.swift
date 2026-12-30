//
//  GitHubAuth.swift
//  LaTeXOCR
//
//  用 Device Flow 登录 GitHub App：显示验证码，用户在浏览器里确认，本应用不接触密码。
//  可读取的范围由 GitHub App 的权限（Contents: Read-only）和安装时选择的仓库决定。
//

import Foundation

/// 发送请求的方式；测试时替换为预设响应。
typealias GitHubTransport = (URLRequest) async throws -> (Data, HTTPURLResponse)
typealias GitHubSleep = (TimeInterval) async throws -> Void

enum GitHubError: Error, Equatable {
    case unauthorized
    case loginDenied
    case loginExpired
    case network(String)
    case http(Int)
    /// GitHub 返回的错误说明
    case server(String)
    case invalidResponse

    /// 直接显示在界面上的说明。
    var message: String {
        switch self {
        case .unauthorized: return "登录已失效，请重新登录"
        case .loginDenied: return "你在 GitHub 上取消了授权"
        case .loginExpired: return "验证码已过期，请重新登录"
        case .network(let reason): return "网络错误：\(reason)"
        case .http(let status): return "GitHub 返回错误 \(status)"
        case .server(let reason): return "GitHub 返回错误：\(reason)"
        case .invalidResponse: return "无法解析 GitHub 的返回内容"
        }
    }
}

enum GitHubHTTP {
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        // Mac 刚唤醒时网络还没连上，稍等一会儿再判定失败
        configuration.waitsForConnectivity = true
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 30
        return URLSession(configuration: configuration)
    }()

    static let live: GitHubTransport = { request in
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw GitHubError.invalidResponse }
        return (data, http)
    }

    /// 发送 JSON 请求，并把失败统一转换为 GitHubError；任务被取消时抛出 CancellationError。
    static func post(
        _ url: URL, json: [String: Any], headers: [String: String] = [:], transport: GitHubTransport
    ) async throws -> Data {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("LaTeXOCR", forHTTPHeaderField: "User-Agent")
        headers.forEach { request.setValue($0.value, forHTTPHeaderField: $0.key) }
        request.httpBody = try JSONSerialization.data(withJSONObject: json)

        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await transport(request)
        } catch let error as URLError {
            if error.code == .cancelled { throw CancellationError() }
            throw GitHubError.network(error.localizedDescription)
        }
        switch response.statusCode {
        case 200..<300: return data
        case 401: throw GitHubError.unauthorized
        default: throw GitHubError.http(response.statusCode)
        }
    }
}

/// 一次登录用的验证码。
struct DeviceCode: Decodable, Equatable {
    /// 用户输入验证码的页面。
    static let verificationURL = URL(string: "https://github.com/login/device")!

    let deviceCode: String
    let userCode: String
    let expiresIn: TimeInterval
    let interval: TimeInterval
}

struct GitHubAuth {
    private static let codeURL = URL(string: "https://github.com/login/device/code")!
    private static let tokenURL = URL(string: "https://github.com/login/oauth/access_token")!

    let clientID: String
    var transport: GitHubTransport = GitHubHTTP.live
    var sleep: GitHubSleep = { try await Task.sleep(nanoseconds: UInt64($0 * 1_000_000_000)) }

    private struct ServerError: Decodable {
        let error: String
        let errorDescription: String?
        let interval: TimeInterval?
    }

    private struct Token: Decodable {
        let accessToken: String
    }

    func requestDeviceCode() async throws -> DeviceCode {
        let data = try await GitHubHTTP.post(
            Self.codeURL, json: ["client_id": clientID], transport: transport
        )
        if let code: DeviceCode = decode(data) { return code }
        if let failure: ServerError = decode(data) {
            throw GitHubError.server(failure.errorDescription ?? failure.error)
        }
        throw GitHubError.invalidResponse
    }

    /// 等待用户在浏览器中确认，返回 access token。
    func waitForToken(_ code: DeviceCode) async throws -> String {
        var interval = code.interval
        var elapsed: TimeInterval = 0
        while elapsed + interval <= code.expiresIn {
            try await sleep(interval)
            elapsed += interval

            guard let data = try await poll(code) else { continue }
            if let token: Token = decode(data) { return token.accessToken }
            guard let failure: ServerError = decode(data) else { throw GitHubError.invalidResponse }
            switch failure.error {
            case "authorization_pending": continue
            case "slow_down": interval = failure.interval ?? interval + 5
            case "access_denied": throw GitHubError.loginDenied
            case "expired_token": throw GitHubError.loginExpired
            default: throw GitHubError.server(failure.errorDescription ?? failure.error)
            }
        }
        throw GitHubError.loginExpired
    }

    /// 查询一次授权结果；临时的网络或服务器故障返回 nil，下一轮再试。
    private func poll(_ code: DeviceCode) async throws -> Data? {
        do {
            return try await GitHubHTTP.post(Self.tokenURL, json: [
                "client_id": clientID,
                "device_code": code.deviceCode,
                "grant_type": "urn:ietf:params:oauth:grant-type:device_code",
            ], transport: transport)
        } catch is GitHubError {
            return nil
        }
    }

    private func decode<T: Decodable>(_ data: Data) -> T? {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try? decoder.decode(T.self, from: data)
    }
}
