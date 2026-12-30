//
//  RecognitionStatus.swift
//  LaTeXOCR
//
//  识别流程的状态与界面提示：一行显示当前进行到哪一步、说明和耗时。
//

import SwiftUI

/// 识别流程的步骤。
enum RecognitionStep: Int, CaseIterable {
    case capture
    case prepare
    case model
    case copy

    var title: String {
        switch self {
        case .capture: return "截图"
        case .prepare: return "准备请求"
        case .model: return "模型识别"
        case .copy: return "复制结果"
        }
    }
}

/// 一次识别的当前状态。
struct RecognitionStatus: Equatable {
    enum Phase: Equatable {
        case idle
        case running(RecognitionStep)
        case succeeded
        case cancelled
        case failed(RecognitionStep)
    }

    var phase: Phase = .idle
    /// 当前说明，例如“上传 17 KB 到 glm-4.6v，等待识别结果…”。
    var detail: String = "按 ⌘⇧A 截图识别公式"
    /// 截图完成、开始识别的时间，用于实时显示耗时。
    var startedAt: Date?
    /// 识别结束时的总耗时。
    var elapsed: TimeInterval?

    var isRunning: Bool {
        if case .running = phase { return true }
        return false
    }

    /// 界面上显示的文字：进行中时带上当前步骤，例如“模型识别（3/4）：…”。
    var summary: String {
        switch phase {
        case .running(let step):
            return "\(step.title)（\(step.rawValue + 1)/\(RecognitionStep.allCases.count)）：\(detail)"
        case .failed(let step):
            return "\(step.title)失败：\(detail)"
        case .idle, .succeeded, .cancelled:
            return detail
        }
    }

    /// 开始等待用户框选截图（此时还不计时）。
    mutating func startCapture() {
        self = RecognitionStatus(phase: .running(.capture), detail: "请框选公式区域，按 Esc 取消")
    }

    /// 截图完成：从这里开始计时。
    mutating func begin(step: RecognitionStep, detail: String, at date: Date = Date()) {
        self = RecognitionStatus(phase: .running(step), detail: detail, startedAt: date)
    }

    mutating func advance(to step: RecognitionStep, detail: String) {
        phase = .running(step)
        self.detail = detail
    }

    /// 结束本次识别（成功、失败或取消），并记录总耗时。
    mutating func finish(_ phase: Phase, detail: String, at date: Date = Date()) {
        self.phase = phase
        self.detail = detail
        elapsed = startedAt.map { date.timeIntervalSince($0) }
    }
}

/// 识别失败的原因；message 直接显示在界面上。
enum RecognitionError: Error, Equatable {
    /// 设置中缺少 API 地址、Key 或模型，或地址无效
    case missingConfig
    case network(String)
    case http(statusCode: Int, message: String, thinkingHint: Bool)
    /// 接口返回成功，但没有可用的公式文本
    case emptyResult
    case invalidResponse(String)

    /// 出错的步骤。
    var step: RecognitionStep {
        self == .missingConfig ? .prepare : .model
    }

    var message: String {
        switch self {
        case .missingConfig:
            return "API 设置不完整或地址无效，请在设置中检查 API 地址、Key 和模型"
        case .network(let reason):
            return "网络错误：\(reason)"
        case .http(let statusCode, let message, let thinkingHint):
            var text = "接口返回错误 \(statusCode)：\(Self.shorten(message))"
            if thinkingHint {
                text += "\n若该模型不支持 thinking 参数，请在设置中取消勾选「关闭深度思考」后重试。"
            }
            return text
        case .emptyResult:
            return "模型没有返回公式内容，请重试或更换模型"
        case .invalidResponse(let reason):
            return "无法解析接口返回：\(reason)"
        }
    }

    /// 错误原文可能是整页 HTML：压成一行并截断。
    private static func shorten(_ text: String, limit: Int = 300) -> String {
        let oneLine = text.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        return oneLine.count > limit ? String(oneLine.prefix(limit)) + "…" : oneLine
    }
}

/// 识别进度提示：图标 + 当前步骤说明 + 耗时，在窗口底部居中显示。
struct RecognitionStatusView: View {
    let status: RecognitionStatus

    var body: some View {
        HStack(spacing: 6) {
            icon
                .frame(width: 16, height: 16)
            Text(status.summary)
                .foregroundStyle(textColor)
                // 失败原因可能较长：允许换行，并可选中复制
                .lineLimit(isFailure ? 4 : 1)
                .truncationMode(.tail)
                .multilineTextAlignment(.center)
                .textSelection(.enabled)
                .help(status.summary)
            elapsedView
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .font(.callout)
        .frame(maxWidth: .infinity)
    }

    private var isFailure: Bool {
        if case .failed = status.phase { return true }
        return false
    }

    private var textColor: Color {
        switch status.phase {
        case .failed: return .red
        case .running: return .primary
        case .idle, .succeeded, .cancelled: return .secondary
        }
    }

    @ViewBuilder
    private var icon: some View {
        switch status.phase {
        case .running:
            ProgressView().controlSize(.small)
        case .succeeded:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .failed:
            Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
        case .idle, .cancelled:
            Image(systemName: "camera.viewfinder").foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var elapsedView: some View {
        if let elapsed = status.elapsed {
            Text(Self.format(elapsed))
        } else if status.isRunning, let start = status.startedAt {
            // 识别进行中：每 0.1 秒刷新一次已用时间
            TimelineView(.periodic(from: start, by: 0.1)) { context in
                Text(Self.format(context.date.timeIntervalSince(start)))
            }
        }
    }

    private static func format(_ seconds: TimeInterval) -> String {
        String(format: "%.1f s", max(0, seconds))
    }
}
