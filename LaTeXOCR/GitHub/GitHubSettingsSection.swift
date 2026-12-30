//
//  GitHubSettingsSection.swift
//  LaTeXOCR
//
//  设置页中的 GitHub 一栏：统计范围与账号。
//

import SwiftUI

struct GitHubSettingsSection: View {
    @ObservedObject var store: GitHubStore
    @AppStorage(ContributionRange.storageKey) private var range: ContributionRange = .default

    var body: some View {
        Section("GitHub 提交统计") {
            Picker("统计范围", selection: $range) {
                ForEach(ContributionRange.allCases) { range in
                    Text("近 \(range.label)").tag(range)
                }
            }
            .pickerStyle(.menu)
            if store.session == .signedIn {
                HStack {
                    Text("已登录：\(store.login ?? "…")")
                    Spacer()
                    Button("退出登录") { store.signOut() }
                }
            } else {
                GitHubLoginView(store: store)
                    .frame(maxWidth: .infinity)
            }
            Text("统计 GitHub 贡献，以及已推送、但还没合并的分支提交，所以数字可能大于 GitHub 主页。")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }
}
