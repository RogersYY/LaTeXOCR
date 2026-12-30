//
//  ContributionStatsTests.swift
//  LaTeXOCRTests
//

import XCTest
@testable import LaTeXOCR

final class ContributionStatsTests: XCTestCase {

    private let shanghai = DayCalendar(timeZone: TimeZone(identifier: "Asia/Shanghai")!)

    private func date(_ iso: String) -> Date {
        ISO8601DateFormatter().date(from: iso)!
    }

    /// 从 lastDay 往前依次给出每天的次数。
    private func history(endingAt lastDay: String, countsBackwards counts: [Int]) -> ContributionHistory {
        var byDay: [String: Int] = [:]
        for (offset, count) in counts.enumerated() {
            byDay[shanghai.day(lastDay, addingDays: -offset)] = count
        }
        return ContributionHistory(countsByDay: byDay, lastDay: lastDay)
    }

    // MARK: 日期换算

    func testUTCCommitTimeIsBucketedIntoLocalDay() {
        XCTAssertEqual(shanghai.day(of: date("2026-12-17T15:59:59Z")), "2026-12-17")
        XCTAssertEqual(shanghai.day(of: date("2026-12-17T16:00:00Z")), "2026-12-18")
    }

    func testAddingDaysCrossesMonthYearAndDaylightSaving() {
        XCTAssertEqual(shanghai.day("2026-01-01", addingDays: -1), "2025-12-31")
        let newYork = DayCalendar(timeZone: TimeZone(identifier: "America/New_York")!)
        XCTAssertEqual(newYork.day("2026-03-08", addingDays: 1), "2026-03-09")
        XCTAssertEqual(newYork.day("2026-11-01", addingDays: 1), "2026-11-02")
    }

    // MARK: 合并

    func testUnmergedCommitsAreAddedOnceToTheirDay() {
        let commit = UnmergedCommit(oid: "a", authoredAt: date("2026-12-18T07:34:59Z"))
        let merged = ContributionHistory.merging(
            calendar: ["2026-12-17": 0, "2026-12-18": 2],
            unmerged: [commit, commit, UnmergedCommit(oid: "b", authoredAt: date("2026-12-17T16:30:00Z"))],
            today: "2026-12-18",
            using: shanghai
        )
        XCTAssertEqual(merged.countsByDay, ["2026-12-17": 0, "2026-12-18": 4])
    }

    func testUnmergedCommitsOutsideTheCalendarAreIgnored() {
        let merged = ContributionHistory.merging(
            calendar: ["2026-12-17": 1, "2026-12-18": 1],
            unmerged: [
                UnmergedCommit(oid: "old", authoredAt: date("2025-01-01T00:00:00Z")),
                UnmergedCommit(oid: "future", authoredAt: date("2027-01-01T00:00:00Z")),
            ],
            today: "2026-12-18",
            using: shanghai
        )
        XCTAssertEqual(merged.countsByDay, ["2026-12-17": 1, "2026-12-18": 1])
    }

    // MARK: 今日与连续天数

    func testTodayIsUnknownAfterMidnightUntilRefreshed() {
        let stats = history(endingAt: "2026-12-29", countsBackwards: [3, 1])
        XCTAssertEqual(stats.count(on: "2026-12-29"), 3)
        XCTAssertNil(stats.count(on: "2026-12-30"))
    }

    func testStreakIncludesToday() {
        let stats = history(endingAt: "2026-12-30", countsBackwards: [1, 2, 5, 0, 9])
        XCTAssertEqual(stats.streak(today: "2026-12-30", using: shanghai), 3)
    }

    func testStreakSurvivesUntilTodayIsOver() {
        let stats = history(endingAt: "2026-12-30", countsBackwards: [0, 2, 5, 0])
        XCTAssertEqual(stats.streak(today: "2026-12-30", using: shanghai), 2)
    }

    func testStreakIsZeroAfterAMissedDay() {
        let stats = history(endingAt: "2026-12-30", countsBackwards: [0, 0, 5])
        XCTAssertEqual(stats.streak(today: "2026-12-30", using: shanghai), 0)
    }

    func testStreakIsKeptJustAfterMidnightButUnknownWhenDataIsOlder() {
        let stats = history(endingAt: "2026-12-29", countsBackwards: [1, 1, 0])
        XCTAssertEqual(stats.streak(today: "2026-12-30", using: shanghai), 2)
        XCTAssertNil(stats.streak(today: "2026-12-31", using: shanghai))
    }

    // MARK: 热力图

    func testWeeksStartOnSundayAndHideDaysOutsideTheRange() {
        // 2026-12-30 是周三，往前 1 个月是 2026-11-30（周一）
        let stats = history(endingAt: "2026-12-30", countsBackwards: Array(repeating: 1, count: 60))
        let weeks = stats.weeks(in: .oneMonth, today: "2026-12-30", using: shanghai)

        XCTAssertEqual(weeks.count, 5)
        XCTAssertTrue(weeks.allSatisfy { $0.count == 7 })
        XCTAssertNil(weeks[0][0], "11-29 不在范围内")
        XCTAssertEqual(weeks[0][1], ContributionDay(date: "2026-11-30", count: 1))
        XCTAssertEqual(weeks[4][3], ContributionDay(date: "2026-12-30", count: 1))
        XCTAssertNil(weeks[4][4], "明天不显示")
    }

    func testDaysWithoutDataYetAreBlankInsteadOfZero() {
        let stats = history(endingAt: "2026-12-29", countsBackwards: [1])
        let weeks = stats.weeks(in: .oneMonth, today: "2026-12-30", using: shanghai)
        XCTAssertEqual(weeks[4][2], ContributionDay(date: "2026-12-29", count: 1))
        XCTAssertNil(weeks[4][3])
    }

    func testEveryRangeCoversExactlyItsMonths() {
        let stats = history(endingAt: "2026-12-30", countsBackwards: Array(repeating: 1, count: 366))
        let expected: [ContributionRange: Int] = [
            .oneMonth: 31, .twoMonths: 62, .threeMonths: 92, .sixMonths: 184, .oneYear: 366,
        ]
        for (range, days) in expected {
            let shown = stats.weeks(in: range, today: "2026-12-30", using: shanghai).joined().compactMap { $0 }
            XCTAssertEqual(shown.count, days, "\(range)")
            XCTAssertEqual(stats.total(in: range, today: "2026-12-30", using: shanghai), days, "\(range)")
        }
    }

    func testDefaultRangeIsTwoMonths() {
        XCTAssertEqual(ContributionRange.default, .twoMonths)
    }

    func testLevels() {
        XCTAssertEqual([0, 1, 2, 3, 5, 6, 9, 10, 50].map { ContributionDay(date: "", count: $0).level },
                       [0, 1, 1, 2, 2, 3, 3, 4, 4])
    }
}
