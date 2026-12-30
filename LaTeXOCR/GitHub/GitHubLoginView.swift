//
//  GitHubLoginView.swift
//  LaTeXOCR
//
//  GitHub 登录：显示验证码并等待用户在浏览器中确认。弹出面板和设置页共用。
//

import SwiftUI

struct GitHubLoginView: View {
    @ObservedObject var store: GitHubStore

    var body: some View {
        VStack(spacing: 10) {
            switch store.session {
            case .signedOut:
                Text("登录 GitHub 后显示提交统计")
                    .foregroundStyle(.secondary)
                Button("登录 GitHub") { store.signIn() }
            case .requestingCode:
                ProgressView("正在获取验证码…")
                    .controlSize(.small)
                cancelButton
            case .waitingForApproval(let code):
                Text(code.userCode)
                    .font(.system(size: 24, weight: .semibold, design: .monospaced))
                    .textSelection(.enabled)
                    .accessibilityLabel("验证码 \(code.userCode)")
                Button("复制验证码并打开 GitHub") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(code.userCode, forType: .string)
                    NSWorkspace.shared.open(DeviceCode.verificationURL)
                }
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("在网页中粘贴验证码并确认，这里会自动更新")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                cancelButton
            case .signedIn:
                EmptyView()
            }
            if let notice = store.notice {
                Text(notice)
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .multilineTextAlignment(.center)
    }

    private var cancelButton: some View {
        Button("取消") { store.cancelSignIn() }
            .buttonStyle(.link)
    }
}
