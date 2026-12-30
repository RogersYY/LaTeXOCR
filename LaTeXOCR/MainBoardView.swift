//
//  MainBoardView.swift
//  LaTeXOCR
//
//  Created by 颜家俊 on 2025/4/14.
//

import SwiftUI
import WebKit

struct MainBoardView: View {
    //    @State private var image: NSImage? = nil
    //    @State private var latexFormula: String = ""
    //    @State private var savedImageURL: URL? // New state to store the URL of the saved image
    //    @State private var image_base64String: String = "" // 新增状态变量存储Base64编码字符串
    // 添加 IdentifyProcess 实例
    @StateObject private var identifyProcess = IdentifyProcess()
    @State private var mathMLRequestToken: Int = 0

    var body: some View {
        VStack(spacing: 12) {
            // 上：识别图片与公式预览。两栏等宽等高，标题和卡片顶端对齐，内容在卡片内居中
            HStack(alignment: .top, spacing: 16) {
                panel("识别图片") {
                    screenshotContent
                }
                panel("公式预览") {
                    previewContent
                }
            }
            .frame(minHeight: 150, maxHeight: 240)

            // 中：复制按钮与复制结果提示
            VStack(spacing: 4) {
                HStack(spacing: 12) {
                    Button("复制LaTeX") {
                        identifyProcess.copyWithFeedback(format: "latex")
                    }
                    .help("按设置中的「LaTeX 包裹符号」复制")
                    Button("复制MathML(word)") {
                        // MathML 还没生成时通知 KaTeX 生成，回调后自动复制
                        if identifyProcess.copyMathMLWithFeedback() {
                            mathMLRequestToken += 1
                        }
                    }
                    Button("复制PPT") {
                        identifyProcess.copyWithFeedback(format: "ppt")
                    }
                    .help("单行、用 $...$ 包裹，并转换 PowerPoint 不支持的环境（如 aligned）")
                }
                Text(identifyProcess.copyFeedbackMessage.isEmpty ? " " : identifyProcess.copyFeedbackMessage)
                    .font(.footnote)
                    .foregroundStyle(.green)
                    .frame(height: 16)
            }

            // LaTeX 源码，可直接编辑
            TextEditor(text: $identifyProcess.latexFormula)
                .font(.system(size: 14, weight: .regular, design: .monospaced))
                .scrollContentBackground(.hidden)
                .scrollDisabled(true)
                .padding(10)
                .frame(minHeight: 60, maxHeight: .infinity)
                .cardStyle()

            // 底部居中：识别进度与用时
            RecognitionStatusView(status: identifyProcess.status)
        }
        .padding(20)
        .frame(minWidth: 700, minHeight: 400)
        .onAppear {
            // 监听截图通知
            NotificationCenter.default.addObserver(
                forName: Notification.Name("TriggerScreenshot"),
                object: nil,
                queue: .main
            ) { _ in
                identifyProcess.startScreenshotProcess()
            }
        }
    }

    /// 左右两栏的统一样式：居中标题 + 撑满剩余高度的圆角卡片。
    private func panel<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 6) {
            Text(title)
                .font(.headline)
            content()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .cardStyle()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private var screenshotContent: some View {
        if let image = identifyProcess.image {
            Image(nsImage: image)
                .resizable()
                .scaledToFit()
                // 小截图按原尺寸显示，不放大发虚
                .frame(maxWidth: image.size.width, maxHeight: image.size.height)
                .padding(10)
        } else {
            placeholder("暂无截图", systemImage: "photo")
        }
    }

    private var previewContent: some View {
        KaTeXView(latexFormula: identifyProcess.latexFormula, requestToken: mathMLRequestToken) { mathML in
            identifyProcess.mathmlFormula = mathML
            identifyProcess.completeMathMLCopyIfNeeded()
        }
        .overlay {
            if identifyProcess.latexFormula.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                placeholder("暂无公式", systemImage: "function")
            }
        }
    }

    private func placeholder(_ text: String, systemImage: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: systemImage)
                .font(.title2)
            Text(text)
                .font(.callout)
        }
        .foregroundStyle(.secondary)
    }
}

private extension View {
    /// 卡片外观：文本背景色 + 圆角 + 细边框，深色模式自动适配。
    func cardStyle() -> some View {
        self
            .background(Color(nsColor: .textBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(Color(nsColor: .separatorColor))
            )
    }
}

#Preview {
    MainBoardView()
}
