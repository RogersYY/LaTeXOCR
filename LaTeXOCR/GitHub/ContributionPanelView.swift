//
//  ContributionPanelView.swift
//  LaTeXOCR
//
//  点击菜单栏图标后弹出的面板：今日贡献数、连续天数和热力图。
//

import SwiftUI

struct ContributionPanelView: View {
    @ObservedObject var store: GitHubStore
    @AppStorage(ContributionRange.storageKey) private var range: ContributionRange = .default
    @State private var hoveredDay: ContributionDay?

    var body: some View {
        Group {
            if store.session == .signedIn {
                statistics
            } else {
                GitHubLoginView(store: store)
                    .frame(width: 260)
            }
        }
        .padding(16)
        .fixedSize()
    }

    private var statistics: some View {
        VStack(spacing: 14) {
            HStack(alignment: .top, spacing: 36) {
                figure("今日", value: store.todayCount, color: todayColor)
                figure("连续", value: store.streak, unit: "天", color: .primary)
            }
            if let history = store.history {
                let today = store.today
                let days = store.days
                ContributionHeatmap(
                    weeks: history.weeks(in: range, today: today, using: days),
                    cell: range == .oneYear ? 8 : 12,
                    hoveredDay: $hoveredDay
                )
                Text(caption(total: history.total(in: range, today: today, using: days)))
                    .font(.callout)
                    .monospacedDigit()
            }
            footer
        }
        .frame(minWidth: 220)
    }

    /// 今天还没有贡献时用橙色提醒。
    private var todayColor: Color {
        guard let count = store.todayCount else { return .secondary }
        return count > 0 ? .readableGreen : .readableOrange
    }

    private func figure(_ title: String, value: Int?, unit: String = "次", color: Color) -> some View {
        VStack(spacing: 2) {
            Text(title)
                .font(.callout)
                .foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value.map(String.init) ?? "–")
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(color)
                Text(unit)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// 平时显示范围合计；鼠标停在某一天上时显示那天的次数。
    private func caption(total: Int) -> String {
        if let hoveredDay { return "\(hoveredDay.date)：\(hoveredDay.count) 次" }
        return "近 \(range.label) \(total) 次"
    }

    private var footer: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                Text(store.login ?? "")
                if let lastUpdated = store.lastUpdated {
                    Text("\(lastUpdated.formatted(date: .omitted, time: .shortened)) 更新")
                }
                Spacer()
                if store.isRefreshing {
                    ProgressView().controlSize(.mini)
                } else {
                    Button {
                        Task { await store.refresh() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .buttonStyle(.borderless)
                    .help("刷新")
                    .accessibilityLabel("刷新")
                }
            }
            .frame(height: 16)
            if let notice = store.notice {
                Text(notice)
                    .foregroundStyle(Color.readableOrange)
                    .frame(maxWidth: 220)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
    }
}

private extension Color {
    /// 系统的绿色和橙色在浅色背景上对比度不足，文字改用浅色模式更深、深色模式更亮的版本。
    static let readableGreen = adaptive(light: 0x1A7F37, dark: 0x6FDD8B)
    static let readableOrange = adaptive(light: 0xBC4C00, dark: 0xFFB77C)

    private static func adaptive(light: Int, dark: Int) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let hex = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(
                srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: 1
            )
        })
    }
}

/// 热力图：每列一周，从周日开始。
struct ContributionHeatmap: View {
    let weeks: [[ContributionDay?]]
    let cell: CGFloat
    @Binding var hoveredDay: ContributionDay?

    private var spacing: CGFloat { cell / 4 }

    var body: some View {
        HStack(spacing: spacing) {
            ForEach(weeks.indices, id: \.self) { week in
                VStack(spacing: spacing) {
                    ForEach(0..<7, id: \.self) { weekday in
                        square(weeks[week][weekday])
                    }
                }
            }
        }
        .onContinuousHover { phase in
            switch phase {
            case .active(let point): hoveredDay = day(at: point)
            case .ended: hoveredDay = nil
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("提交热力图")
    }

    private func square(_ day: ContributionDay?) -> some View {
        RoundedRectangle(cornerRadius: cell / 5)
            .fill(day.map { Self.color(level: $0.level) } ?? .clear)
            .frame(width: cell, height: cell)
    }

    private func day(at point: CGPoint) -> ContributionDay? {
        let week = Int(point.x / (cell + spacing))
        let weekday = Int(point.y / (cell + spacing))
        guard point.x >= 0, point.y >= 0, weeks.indices.contains(week), weekday < 7 else { return nil }
        return weeks[week][weekday]
    }

    /// 0 档用中性灰，其余由浅到深的绿色；半透明叠加，深浅色模式都适用。
    private static func color(level: Int) -> Color {
        level == 0 ? Color.primary.opacity(0.1) : Color.green.opacity([0.35, 0.55, 0.78, 1][level - 1])
    }
}
