//
//  SettingsView.swift
//  LaTeXOCR
//
//  Created by 颜家俊 on 2025/4/14.
//

import SwiftUI

struct SettingsView: View {
    let githubStore: GitHubStore
    @AppStorage("apiBaseURL") private var apiBaseURL: String = ""
    @AppStorage("apiKey") private var apiKey: String = ""
    @AppStorage("apiModel") private var apiModel: String = "gpt-5.2"
    @AppStorage("apiModelCustom") private var apiModelCustom: String = ""
    @AppStorage("apiFormat") private var apiFormat: String = "responses"
    @AppStorage("copyFormat") private var copyFormat: String = "latex"
    @AppStorage("disableThinking") private var disableThinking: Bool = true
    @AppStorage("latexWrapStyle") private var latexWrapStyle: LatexWrapStyle = .plain
    @State private var showApiKey: Bool = false
    
    private let availableModels = [
        "gpt-5.4",
        "gpt-5.2",
        "gpt-4.1-mini",
        "其他"
    ]
    
    var body: some View {
        Form {
            Section("OCR API") {
                TextField("API 地址", text: $apiBaseURL)
                    .textFieldStyle(.roundedBorder)
                HStack {
                    if showApiKey {
                        TextField("API Key", text: $apiKey)
                            .textFieldStyle(.roundedBorder)
                    } else {
                        SecureField("API Key", text: $apiKey)
                            .textFieldStyle(.roundedBorder)
                    }
                    Button {
                        showApiKey.toggle()
                    } label: {
                        Image(systemName: showApiKey ? "eye.slash" : "eye")
                    }
                    .buttonStyle(.borderless)
                    .help(showApiKey ? "隐藏 API Key" : "显示 API Key")
                }
                Picker("模型", selection: $apiModel) {
                    ForEach(availableModels, id: \.self) { model in
                        Text(model).tag(model)
                    }
                }
                .pickerStyle(.menu)
                if apiModel == "其他" {
                    TextField("模型名称", text: $apiModelCustom)
                        .textFieldStyle(.roundedBorder)
                }
                Picker("接口格式", selection: $apiFormat) {
                    Text("Response API").tag("responses")
                    Text("Chat Completion API").tag("chat")
                }
                .pickerStyle(.menu)
                Toggle("关闭深度思考（识别更快）", isOn: $disableThinking)
                Text("目前对 GLM 系列模型（Chat 格式）生效；复杂公式识别变差时可关闭此项。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Text("API地址请填写到 /v1 即可，例如: https://api.openai.com/v1")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Section("复制") {
                Picker("自动复制格式", selection: $copyFormat) {
                    Text("LaTeX").tag("latex")
                    Text("MathML(word)").tag("mathml")
                    Text("PPT（单行 $...$）").tag("ppt")
                }
                .pickerStyle(.menu)
                Picker("LaTeX 包裹符号", selection: $latexWrapStyle) {
                    ForEach(LatexWrapStyle.allCases) { style in
                        Text(style.label).tag(style)
                    }
                }
                .pickerStyle(.menu)
                Text("包裹符号作用于 LaTeX 格式（自动复制和「复制LaTeX」按钮）；PPT 格式固定为单行 $...$。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            GitHubSettingsSection(store: githubStore)
        }
        .padding(20)
        .frame(width: 420)
    }
}

#Preview {
    SettingsView(githubStore: GitHubStore())
}
