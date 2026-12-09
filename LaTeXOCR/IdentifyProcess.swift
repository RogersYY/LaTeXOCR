//
//  IdentifyProcess.swift
//  LaTeXOCR
//
//  Created by 颜家俊 on 2025/4/14.
//

import Foundation
import SwiftUI

// 主识别处理类
class IdentifyProcess: ObservableObject {
    // 可观察属性
    @Published var latexFormula: String = "" {
        // 公式变了，旧的 MathML 随之作废；KaTeX 渲染新公式后会回调新的 MathML
        didSet {
            if latexFormula != oldValue { mathmlFormula = "" }
        }
    }
    @Published var mathmlFormula: String = ""
    @Published private(set) var image: NSImage? = nil
    /// 识别进行到哪一步，显示在主界面上
    @Published private(set) var status = RecognitionStatus()
    @Published var pendingMathMLCopy: Bool = false
    @Published var pendingCopyFeedback: Bool = false
    @Published var copyFeedbackMessage: String = ""
    private var copyFeedbackWorkItem: DispatchWorkItem?
    /// 自动复制 MathML 的超时检查：KaTeX 加载不出来时不会回调，避免一直停在“生成 MathML”
    private var mathMLTimeoutWorkItem: DispatchWorkItem?
    /// 每次识别加 1；旧请求比新请求晚返回时丢弃旧结果
    private var recognitionID = 0

    private var savedImageURL: URL? // New state to store the URL of the saved image
    private var image_base64String: String = "" // 新增状态变量存储Base64编码字符串

    /// 复制按钮：按指定格式（latex / ppt / mathml）复制，并在按钮下方提示结果
    func copyWithFeedback(format: String) {
        if latexFormula.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            showCopyFeedback("暂无公式可复制")
            return
        }
        let success = copyFormulaCode(copyFormula: format)
        showCopyFeedback(success ? "已复制 \(copyLabel(for: format))" : "复制失败")
    }

    /// 「复制MathML(word)」按钮。返回 true 表示 MathML 还没生成好，需要视图通知 KaTeX 生成。
    func copyMathMLWithFeedback() -> Bool {
        if latexFormula.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            showCopyFeedback("暂无公式可复制")
            return false
        }
        guard mathmlFormula.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            copyWithFeedback(format: "mathml")
            return false
        }
        pendingMathMLCopy = true
        pendingCopyFeedback = true
        showCopyFeedback("生成 MathML...")
        scheduleMathMLTimeout()
        return true
    }

    func copyFormulaCode(copyFormula: String) -> Bool {
        let format = copyFormula.isEmpty ? preferredCopyFormat() : copyFormula
        return copyStringToPasteboard(formattedText(for: format), isMathML: format == "mathml")
    }

    /// 生成要复制的文本：LaTeX 按设置包裹定界符，PPT 转为单行 $...$，MathML 原样返回
    func formattedText(for format: String) -> String {
        switch format {
        case "mathml": return mathmlFormula
        case "ppt": return LatexFormatter.powerPoint(latexFormula)
        default: return LatexFormatter.wrap(latexFormula, style: preferredWrapStyle())
        }
    }

    /// 调用识别接口，返回清理后的 LaTeX 或失败原因。会阻塞当前线程，需在后台队列调用。
    /// - Parameter onSending: 请求体生成后、发出前调用，参数是显示在界面上的说明。
    func ocrFormulaToLatex(imageBase64: String,
                           onSending: (String) -> Void = { _ in }) -> Result<String, RecognitionError> {
        guard let config = OCRRequest.loadConfig() else {
            return .failure(.missingConfig)
        }

        var request = URLRequest(url: config.url)
        request.httpMethod = "POST"
        request.addValue("Bearer \(config.apiKey)", forHTTPHeaderField: "Authorization")
        request.addValue("application/json", forHTTPHeaderField: "Content-Type")

        let requestBody = OCRRequest.makeBody(
            model: config.model,
            format: config.format,
            imageBase64: imageBase64,
            disableThinking: config.disableThinking
        )
        let thinkingOff = config.disableThinking
            && !OCRRequest.thinkingOffParameters(model: config.model, format: config.format).isEmpty
        request.httpBody = try? JSONSerialization.data(withJSONObject: requestBody)
        let payloadBytes = request.httpBody?.count ?? 0
        onSending("上传 \(max(1, payloadBytes / 1024)) KB 到 \(config.model)，等待识别结果…")

        let semaphore = DispatchSemaphore(value: 0)
        var result: Result<String, RecognitionError> = .failure(.emptyResult)
        let startTime = Date()

        let task = URLSession.shared.dataTask(with: request) { data, response, error in
            let statusCode = (response as? HTTPURLResponse)?.statusCode
            let parsed = OCRRequest.parseResponse(data: data, statusCode: statusCode, error: error,
                                                  format: config.format, thinkingOff: thinkingOff)
            result = parsed.result
            // 每次请求输出一行耗时日志，便于对比开关深度思考前后的速度
            OCRRequest.logMetrics(
                model: config.model,
                thinkingOff: thinkingOff,
                payloadBytes: payloadBytes,
                elapsed: Date().timeIntervalSince(startTime),
                statusCode: statusCode ?? -1,
                json: parsed.json
            )
            semaphore.signal()
        }

        task.resume()
        semaphore.wait()
        if case .failure(let error) = result {
            OCRRequest.logger.error("OCR failed: \(error.message)")
        }
        return result
    }

    func startScreenshotProcess() {
        // 上一次识别还没结束时保留它的进度显示，新截图完成后再切换
        if !isRecognizing {
            status.startCapture()
        }
        // 获取应用程序支持目录
        guard let appSupportDir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            status.finish(.failed(.capture), detail: "无法访问 Application Support 目录")
            return
        }

        // 创建应用专用文件夹
        let appDir = appSupportDir.appendingPathComponent(Bundle.main.bundleIdentifier ?? "LaTeXOCR")

        do {
            try FileManager.default.createDirectory(at: appDir, withIntermediateDirectories: true, attributes: nil)
        } catch {
            status.finish(.failed(.capture), detail: "无法创建截图目录：\(error.localizedDescription)")
            return
        }
        // 设置截图路径：每次截图用独立文件名。按 Esc 取消时不会生成文件，据此跳过识别；
        // 同时运行的多个截图进程也不会读到彼此的文件，避免重复发送图片
        let screenshotURL = appDir.appendingPathComponent("ocrPicture-\(UUID().uuidString).png")
        let task = Process()
        task.launchPath = "/usr/sbin/screencapture"
        // 显式指定 PNG，保证文件字节与请求中的 data:image/png 一致
        task.arguments = ["-i", "-t", "png", screenshotURL.path]
        // 在 run() 之前设置回调，避免进程结束过快时错过回调
        task.terminationHandler = { _ in
            DispatchQueue.main.async {
                // 图片读入内存后即删除截图文件
                defer { try? FileManager.default.removeItem(at: screenshotURL) }
                guard self.loadImage(from: screenshotURL.path) else {
                    // 期间若有上一次识别结束并更新了状态，不覆盖它
                    if self.status.phase == .running(.capture) {
                        self.status.finish(.cancelled, detail: "已取消截图")
                    }
                    return
                }
                self.convertImageToLatex()
            }
        }
        do {
            try task.run()
        } catch {
            status.finish(.failed(.capture), detail: "无法启动截图：\(error.localizedDescription)")
        }
    }

    /// 加载截图用于预览，并直接把 PNG 原始字节转成 Base64。
    /// 截图文件本身就是 PNG，不再经 NSImage → TIFF → PNG 重新编码（全屏截图主线程耗时约 62 ms → 7 ms）。
    /// - Returns: 截图文件存在且可解码时返回 true；用户取消截图时返回 false。
    @discardableResult
    func loadImage(from path: String) -> Bool {
        guard let pngData = FileManager.default.contents(atPath: path),
              let screenshotImage = NSImage(data: pngData) else {
            return false
        }
        self.image = screenshotImage
        self.image_base64String = pngData.base64EncodedString()
        return true
    }

    func convertImageToLatex() {
        recognitionID += 1
        let currentID = recognitionID
        cancelPendingMathMLCopy()
        let base64String = self.image_base64String
        // Base64 每 4 个字符对应 3 个字节
        let imageKB = max(1, base64String.utf8.count / 4 * 3 / 1024)
        status.begin(step: .prepare, detail: "截图 \(imageKB) KB，正在生成请求…")
        DispatchQueue.global(qos: .userInitiated).async {
            let result = self.ocrFormulaToLatex(imageBase64: base64String) { detail in
                DispatchQueue.main.async {
                    guard currentID == self.recognitionID else { return }
                    self.status.advance(to: .model, detail: detail)
                }
            }
            DispatchQueue.main.async {
                // 期间又开始了新的识别：丢弃这个旧结果
                guard currentID == self.recognitionID else { return }
                self.finishRecognition(result)
            }
        }
    }

    /// 处理识别结果：成功时更新公式并按设置自动复制；失败时保留原公式和剪贴板，只显示原因
    private func finishRecognition(_ result: Result<String, RecognitionError>) {
        let latex: String
        switch result {
        case .failure(let error):
            // 清空旧公式，避免它和新截图对不上；剪贴板保持不变
            latexFormula = ""
            status.finish(.failed(error.step), detail: error.message)
            return
        case .success(let text):
            latex = text
        }
        let unchanged = latex == latexFormula
        latexFormula = latex
        let format = preferredCopyFormat()
        // LaTeX、PPT 直接复制；公式没变时 KaTeX 不会重新渲染，直接用已有的 MathML（为空即生成失败）
        guard format == "mathml", !unchanged else {
            finishAutoCopy(success: copyFormulaCode(copyFormula: format), format: format)
            return
        }
        // MathML 由 KaTeX 渲染新公式后回调生成，见 completeMathMLCopyIfNeeded()
        pendingMathMLCopy = true
        pendingCopyFeedback = false
        status.advance(to: .copy, detail: "正在生成 MathML…")
        scheduleMathMLTimeout()
    }

    private func finishAutoCopy(success: Bool, format: String) {
        guard success else {
            let reason = format == "mathml" ? "MathML 生成失败，可改用「复制LaTeX」" : "剪贴板写入失败"
            status.finish(.failed(.copy), detail: reason)
            return
        }
        status.finish(.succeeded, detail: "已复制 \(copyLabel(for: format)) 到剪贴板")
        // 复制到剪贴板后，图标跳动一下
        NSApp.requestUserAttention(.informationalRequest)
    }

    // 直接调用requestMathML函数并更新mathmlFormula变量
    func requestAndUpdateMathML(coordinator: KaTeXView.Coordinator) {
        coordinator.requestMathML()
        // 注意：实际的mathmlFormula更新是在KaTeXView的回调中完成的
        // 该方法只是触发了requestMathML的调用
    }

    /// KaTeX 回调 MathML 后调用：完成按钮或自动复制发起的 MathML 复制（MathML 为空表示生成失败）
    func completeMathMLCopyIfNeeded() {
        guard pendingMathMLCopy else { return }
        pendingMathMLCopy = false
        mathMLTimeoutWorkItem?.cancel()
        let success = !mathmlFormula.isEmpty && copyFormulaCode(copyFormula: "mathml")
        if pendingCopyFeedback {
            showCopyFeedback(success ? "已复制 MathML(word)" : "MathML 生成失败")
        }
        if status.phase == .running(.copy) {
            finishAutoCopy(success: success, format: "mathml")
        }
        pendingCopyFeedback = false
    }

    private func scheduleMathMLTimeout() {
        mathMLTimeoutWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            guard let self, self.pendingMathMLCopy else { return }
            let message = "MathML 生成超时（KaTeX 未加载？），可改用「复制LaTeX」"
            if self.pendingCopyFeedback {
                self.showCopyFeedback(message)
            }
            if self.status.phase == .running(.copy) {
                self.status.finish(.failed(.copy), detail: message)
            }
            self.pendingMathMLCopy = false
            self.pendingCopyFeedback = false
        }
        mathMLTimeoutWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 10, execute: workItem)
    }

    /// 是否有识别请求正在进行（等待截图不算）
    private var isRecognizing: Bool {
        switch status.phase {
        case .running(.prepare), .running(.model), .running(.copy): return true
        default: return false
        }
    }

    private func cancelPendingMathMLCopy() {
        mathMLTimeoutWorkItem?.cancel()
        pendingMathMLCopy = false
        pendingCopyFeedback = false
    }

    func showCopyFeedback(_ message: String) {
        copyFeedbackWorkItem?.cancel()
        copyFeedbackMessage = message
        let workItem = DispatchWorkItem { [weak self] in
            self?.copyFeedbackMessage = ""
        }
        copyFeedbackWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: workItem)
    }

    private func preferredCopyFormat() -> String {
        let format = UserDefaults.standard.string(forKey: "copyFormat")?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? "latex"
        return format.isEmpty ? "latex" : format
    }

    private func preferredWrapStyle() -> LatexWrapStyle {
        LatexWrapStyle(rawValue: UserDefaults.standard.string(forKey: "latexWrapStyle") ?? "") ?? .plain
    }

    /// 提示里的格式名称，例如“LaTeX（$...$）”“PPT 格式”
    private func copyLabel(for format: String) -> String {
        switch format {
        case "mathml": return "MathML(word)"
        case "ppt": return "PPT 格式"
        default:
            let style = preferredWrapStyle()
            return style == .plain ? "LaTeX" : "LaTeX（\(style.label)）"
        }
    }

    private func copyStringToPasteboard(_ content: String, isMathML: Bool) -> Bool {
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return false
        }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        let item = NSPasteboardItem()
        item.setString(trimmed, forType: .string)
        if isMathML {
            item.setString(trimmed, forType: NSPasteboard.PasteboardType("public.mathml"))
            let htmlString = "<html><body>\(trimmed)</body></html>"
            if let htmlData = htmlString.data(using: .utf8) {
                item.setData(htmlData, forType: .html)
            }
        }
        return pasteboard.writeObjects([item])
    }
}
