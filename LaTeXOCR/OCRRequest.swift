//
//  OCRRequest.swift
//  LaTeXOCR
//
//  识别请求的请求体构建与耗时日志。与 UI 状态解耦，便于单元测试。
//

import Foundation
import os

/// OCR 识别请求的构建工具（无状态命名空间）。
enum OCRRequest {
    /// 发给模型的转写指令（与旧版本保持一致，避免影响识别结果）。
    static let prompt = "Please transcribe it into LaTeX format. please only return LaTeX formula without any other unuseful symbol, so I can patse it to my doc directly."

    /// 在「控制台」App 中搜索 subsystem:com.yan.LaTeXOCR 即可查看识别耗时。
    static let logger = Logger(subsystem: "com.yan.LaTeXOCR", category: "OCR")

    /// 构建识别请求体。
    /// - Parameters:
    ///   - model: 模型名称，例如 `glm-4.6v`、`gpt-5.2`。
    ///   - format: 接口格式：`chat`（Chat Completions）或 `responses`（Responses API）。
    ///   - imageBase64: PNG 图片的 Base64 字符串（不含 data URL 前缀）。
    ///   - disableThinking: 是否为默认开启思考的已知模型关闭深度思考。
    /// - Returns: 可直接交给 `JSONSerialization` 的请求体。
    static func makeBody(model: String, format: String, imageBase64: String, disableThinking: Bool) -> [String: Any] {
        let imageURL = "data:image/png;base64,\(imageBase64)"
        var body: [String: Any]
        if format == "chat" {
            body = [
                "model": model,
                "messages": [[
                    "role": "user",
                    "content": [
                        ["type": "text", "text": prompt],
                        ["type": "image_url", "image_url": ["url": imageURL]]
                    ]
                ]]
            ]
        } else {
            body = [
                "model": model,
                "input": [[
                    "role": "user",
                    "content": [
                        ["type": "input_text", "text": prompt],
                        ["type": "input_image", "image_url": imageURL]
                    ]
                ]]
            ]
        }
        if disableThinking {
            body.merge(thinkingOffParameters(model: model, format: format)) { _, new in new }
        }
        return body
    }

    /// 关闭深度思考所需的额外参数；对未确认的模型返回空字典，请求保持原样。
    ///
    /// - 智谱 GLM（如 glm-4.6v）默认开启动态思考，公式转写用不到推理，
    ///   传 `thinking.type = disabled` 可省掉思考时间。
    /// - OpenAI gpt-5.2 / gpt-5.4 默认推理强度已是 none，不需要额外参数。
    /// - OpenAI 等接口会拒绝不认识的参数，所以只对已确认的模型族添加。
    static func thinkingOffParameters(model: String, format: String) -> [String: Any] {
        guard format == "chat" else { return [:] }
        // 兼容大小写和网关的 "provider/model" 写法，例如 "zhipu/GLM-4.6V"
        let name = model.lowercased().split(separator: "/").last.map(String.init) ?? ""
        if name.hasPrefix("glm") {
            return ["thinking": ["type": "disabled"]]
        }
        return [:]
    }

    /// 记录一次请求的耗时和推理用量，用于判断慢在网络还是模型推理。
    /// - Parameters:
    ///   - statusCode: HTTP 状态码；网络错误时传 -1。
    ///   - json: 解析后的响应；无法解析时传 nil。
    static func logMetrics(model: String, thinkingOff: Bool, payloadBytes: Int,
                           elapsed: TimeInterval, statusCode: Int, json: [String: Any]?) {
        let usage = json?["usage"] as? [String: Any]
        let outputTokens = (usage?["completion_tokens"] ?? usage?["output_tokens"]) as? Int ?? -1
        let details = (usage?["completion_tokens_details"] ?? usage?["output_tokens_details"]) as? [String: Any]
        let reasoningTokens = details?["reasoning_tokens"] as? Int ?? -1
        let message = ((json?["choices"] as? [[String: Any]])?.first?["message"]) as? [String: Any]
        let reasoningChars = (message?["reasoning_content"] as? String)?.count ?? 0
        logger.notice("""
            OCR model=\(model, privacy: .public) status=\(statusCode) elapsed=\(Int(elapsed * 1000))ms \
            payload=\(payloadBytes / 1024)KB thinkingOff=\(thinkingOff) outputTokens=\(outputTokens) \
            reasoningTokens=\(reasoningTokens) reasoningChars=\(reasoningChars)
            """)
    }

    // MARK: - 接口配置

    /// 设置界面里填写的接口配置。
    struct Config {
        let url: URL
        let apiKey: String
        let model: String
        /// 接口格式：`chat` 或 `responses`
        let format: String
        let disableThinking: Bool
    }

    /// 读取设置中的接口配置；API 地址、Key 或模型缺失，或地址无效时返回 nil。
    static func loadConfig(from defaults: UserDefaults = .standard) -> Config? {
        func setting(_ key: String) -> String? {
            defaults.string(forKey: key)?.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let urlString = setting("apiBaseURL") ?? ""
        let apiKey = setting("apiKey") ?? ""
        let selectedModel = setting("apiModel") ?? "gpt-5.2"
        let model = selectedModel == "其他" ? (setting("apiModelCustom") ?? "") : selectedModel
        let format = setting("apiFormat") ?? ""
        let apiFormat = format.isEmpty ? "responses" : format
        // 未设置时默认关闭深度思考（与 SettingsView 中的默认值一致）
        let disableThinking = defaults.object(forKey: "disableThinking") as? Bool ?? true

        guard !urlString.isEmpty, !apiKey.isEmpty, !model.isEmpty else {
            logger.error("Missing API URL, key or model in Settings.")
            return nil
        }
        guard let baseURL = URL(string: normalizeBaseURL(urlString)) else {
            logger.error("Invalid API URL in Settings.")
            return nil
        }
        let path = apiFormat == "chat" ? "chat/completions" : "responses"
        return Config(url: baseURL.appendingPathComponent(path), apiKey: apiKey, model: model,
                      format: apiFormat, disableThinking: disableThinking)
    }

    /// 去掉末尾的 / 和误填的 /responses、/chat/completions，只保留到 /v1。
    static func normalizeBaseURL(_ urlString: String) -> String {
        var normalized = urlString
        while normalized.hasSuffix("/") {
            normalized.removeLast()
        }
        for suffix in ["/responses", "/chat/completions"] where normalized.hasSuffix(suffix) {
            normalized = String(normalized.dropLast(suffix.count))
            break
        }
        return normalized
    }

    // MARK: - 解析返回

    /// 解析接口返回，得到清理后的 LaTeX 或失败原因。不涉及网络和界面，便于单元测试。
    /// - Parameters:
    ///   - statusCode: HTTP 状态码；没有 HTTP 响应时传 nil。
    ///   - thinkingOff: 请求是否带了关闭思考的参数，用于 400/422 时提示用户。
    /// - Returns: 识别结果，以及解析出的 JSON（供耗时日志读取用量）。
    static func parseResponse(data: Data?, statusCode: Int?, error: Error?, format: String,
                              thinkingOff: Bool) -> (result: Result<String, RecognitionError>, json: [String: Any]?) {
        if let error {
            return (.failure(.network(error.localizedDescription)), nil)
        }
        // 先看状态码：401、502 等错误的响应体可能为空，也要保留状态码
        if let statusCode, !(200...299).contains(statusCode) {
            let body = (data.map(errorMessage(in:)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let message = body.isEmpty ? HTTPURLResponse.localizedString(forStatusCode: statusCode) : body
            let hint = thinkingOff && [400, 422].contains(statusCode)
            return (.failure(.http(statusCode: statusCode, message: message, thinkingHint: hint)), nil)
        }
        guard let data, !data.isEmpty else {
            return (.failure(.invalidResponse("没有收到数据")), nil)
        }
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return (.failure(.invalidResponse("返回内容不是 JSON")), nil)
        }
        let latex = LatexFormatter.cleanModelOutput(extractText(from: json, format: format))
        return (latex.isEmpty ? .failure(.emptyResult) : .success(latex), json)
    }

    /// 取出模型输出的文本。Chat 格式读 choices[0].message.content（字符串或分段数组）；
    /// Responses 格式拼接 output[].content[] 里的 output_text。
    static func extractText(from json: [String: Any], format: String) -> String {
        if format == "chat" {
            let message = ((json["choices"] as? [[String: Any]])?.first?["message"]) as? [String: Any]
            if let content = message?["content"] as? String {
                return content
            }
            let parts = (message?["content"] as? [[String: Any]])?.compactMap { $0["text"] as? String }
            return parts?.joined(separator: "\n") ?? ""
        }
        let output = json["output"] as? [[String: Any]] ?? []
        let texts = output
            .compactMap { $0["content"] as? [[String: Any]] }
            .joined()
            .filter { ($0["type"] as? String) == "output_text" }
            .compactMap { $0["text"] as? String }
        return texts.joined(separator: "\n")
    }

    /// OpenAI 兼容接口的错误体通常是 {"error": {"message": "..."}}：取出 message，否则返回原文。
    private static func errorMessage(in data: Data) -> String {
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        if let error = json?["error"] as? [String: Any],
           let message = error["message"] as? String, !message.isEmpty {
            return message
        }
        if let message = (json?["error"] as? String) ?? (json?["message"] as? String), !message.isEmpty {
            return message
        }
        return String(decoding: data, as: UTF8.self)
    }
}
