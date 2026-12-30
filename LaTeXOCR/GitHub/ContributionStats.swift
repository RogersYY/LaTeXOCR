//
//  ContributionStats.swift
//  LaTeXOCR
//
//  GitHub 贡献数据的纯计算：合并、今日次数、连续天数、热力图分列。
//  日期统一用 "yyyy-MM-dd" 字符串表示，与 GitHub 接口一致，也可以直接比较大小。
//

import Foundation

/// 按指定时区换算日期。固定使用公历，不受系统日历设置（如佛历）影响。
struct DayCalendar {
    private let calendar: Calendar

    init(timeZone: TimeZone = .current) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        self.calendar = calendar
    }

    func day(of date: Date) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    func day(_ day: String, addingDays days: Int) -> String {
        shift(day, by: DateComponents(day: days))
    }

    func day(_ day: String, addingMonths months: Int) -> String {
        shift(day, by: DateComponents(month: months))
    }

    /// 星期几：0 为周日，6 为周六。
    func weekdayIndex(of day: String) -> Int {
        guard let date = noon(of: day) else { return 0 }
        return calendar.component(.weekday, from: date) - 1
    }

    private func shift(_ day: String, by components: DateComponents) -> String {
        guard let date = noon(of: day), let shifted = calendar.date(byAdding: components, to: date) else {
            return day
        }
        return self.day(of: shifted)
    }

    /// 用正午表示一天，避开夏令时切换时不存在的午夜。
    private func noon(of day: String) -> Date? {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12))
    }
}

/// 热力图的统计范围；rawValue 为月数，保存在 UserDefaults。
enum ContributionRange: Int, CaseIterable, Identifiable {
    case oneMonth = 1
    case twoMonths = 2
    case threeMonths = 3
    case sixMonths = 6
    case oneYear = 12

    static let `default`: ContributionRange = .twoMonths
    static let storageKey = "githubContributionRange"

    var id: Int { rawValue }

    var label: String {
        self == .oneYear ? "1 年" : "\(rawValue) 个月"
    }
}

/// 一个还没进入默认分支的提交。
struct UnmergedCommit: Equatable {
    let oid: String
    let authoredAt: Date
}

/// 热力图中的一天。
struct ContributionDay: Equatable {
    let date: String
    let count: Int

    /// 颜色档位：0、1–2、3–5、6–9、10 及以上。
    var level: Int {
        switch count {
        case ..<1: return 0
        case 1...2: return 1
        case 3...5: return 2
        case 6...9: return 3
        default: return 4
        }
    }
}

/// 近一年每天的贡献次数。
struct ContributionHistory: Equatable {
    let countsByDay: [String: Int]
    /// 数据截止到哪一天；之后的日期还没有数据。
    let lastDay: String

    /// 在 GitHub 贡献日历上加上未合并分支的提交，同一提交只算一次。
    static func merging(
        calendar counts: [String: Int],
        unmerged commits: [UnmergedCommit],
        today: String,
        using days: DayCalendar
    ) -> ContributionHistory {
        var merged = counts.filter { $0.key <= today }
        let firstDay = merged.keys.min() ?? today
        var seen = Set<String>()
        for commit in commits where seen.insert(commit.oid).inserted {
            let day = days.day(of: commit.authoredAt)
            guard day >= firstDay, day <= today else { continue }
            merged[day, default: 0] += 1
        }
        return ContributionHistory(countsByDay: merged, lastDay: today)
    }

    /// 某天的次数；数据还没覆盖到那一天时返回 nil。
    func count(on day: String) -> Int? {
        day > lastDay ? nil : countsByDay[day, default: 0]
    }

    /// 连续天数。今天还没有贡献时从昨天开始数；数据没有覆盖到昨天时返回 nil。
    func streak(today: String, using days: DayCalendar) -> Int? {
        let yesterday = days.day(today, addingDays: -1)
        guard lastDay >= yesterday else { return nil }

        var day = (count(on: today) ?? 0) > 0 ? today : yesterday
        var length = 0
        while countsByDay[day, default: 0] > 0 {
            length += 1
            day = days.day(day, addingDays: -1)
        }
        return length
    }

    func total(in range: ContributionRange, today: String, using days: DayCalendar) -> Int {
        let firstDay = days.day(today, addingMonths: -range.rawValue)
        return countsByDay.reduce(0) { sum, entry in
            entry.key >= firstDay && entry.key <= today ? sum + entry.value : sum
        }
    }

    /// 热力图的列：每列一周，周日在最上面；范围之外或还没有数据的格子为 nil。
    func weeks(in range: ContributionRange, today: String, using days: DayCalendar) -> [[ContributionDay?]] {
        let firstDay = days.day(today, addingMonths: -range.rawValue)
        var weekStart = days.day(firstDay, addingDays: -days.weekdayIndex(of: firstDay))
        var weeks: [[ContributionDay?]] = []
        while weekStart <= today {
            weeks.append((0..<7).map { offset in
                let day = days.day(weekStart, addingDays: offset)
                guard day >= firstDay, day <= today, let count = count(on: day) else { return nil }
                return ContributionDay(date: day, count: count)
            })
            weekStart = days.day(weekStart, addingDays: 7)
        }
        return weeks
    }
}
